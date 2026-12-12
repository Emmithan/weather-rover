local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local WarningInfo = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("WarningInfo"))
local Layout = require(script.Parent.Layout)

local WarningNotices = {}

-- Optional "all clear" chime: paste a Toolbox asset id ("rbxassetid://123456789"). Blank = no sound.
local CLEAR_SOUND_ID = ""

local SHOW_COVERED = 9 -- seconds a notice stays up when it applies to your location
local SHOW_OTHER = 5 -- ...and when it doesn't
local MAX_NOTICES = 4
local TOP = 178 -- sits just under the warning banner

local DARK = Color3.fromRGB(15, 20, 28)
local ACTION_WORD = { cancelled = "CANCELLED", expired = "EXPIRED" }

-- Notices for these alerts always show. Watches and statements only show to players they covered.
local ALWAYS_SHOW = { tornado = true, svr = true, ffw = true }

-- Makes an instance, sets its properties, and parents it
local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

function WarningNotices.start()
	local gui = new("ScreenGui", { Name = "WarningNotices", ResetOnSpawn = false }, Players.LocalPlayer:WaitForChild("PlayerGui"))
	gui = Layout.root(gui)

	local stack = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, TOP),
		Size = UDim2.fromOffset(440, 10),
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.Y,
	}, gui)
	Layout.dock(stack, 2, "top")
	new("UIListLayout", {
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
	}, stack)

	local chime = nil
	if CLEAR_SOUND_ID ~= "" then
		chime = new("Sound", { Name = "AllClear", SoundId = CLEAR_SOUND_ID, Volume = 0.6 }, SoundService)
	end

	local counter = 0

	local function show(notice)
		local info = WarningInfo.TYPES[notice.kind]
		if not info then
			return
		end
		if not notice.covered and not ALWAYS_SHOW[notice.kind] then
			return
		end

		counter += 1
		local covered = notice.covered
		local height = if covered then 56 else 34

		-- Newest on top. A CanvasGroup lets the whole notice fade as one piece.
		local toast = new("CanvasGroup", {
			LayoutOrder = -counter,
			Size = UDim2.fromOffset(440, height),
			BackgroundColor3 = DARK,
			BackgroundTransparency = 0.1,
			BorderSizePixel = 0,
			GroupTransparency = 1,
		}, stack)
		new("UICorner", { CornerRadius = UDim.new(0, 8) }, toast)
		new("Frame", { Size = UDim2.new(0, 6, 1, 0), BackgroundColor3 = info.color, BorderSizePixel = 0 }, toast)

		local title
		if notice.action == "confirmed" then
			title = "TORNADO CONFIRMED"
		elseif notice.action == "upgraded" then
			local threat = WarningInfo.THREAT[notice.threat or 0]
			title = if (notice.threat or 0) >= 3 then threat.head else threat.head .. " UPGRADED"
		else
			title = info.name .. " " .. (ACTION_WORD[notice.action] or "ENDED")
		end

		new("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(18, if covered then 6 else 0),
			Size = UDim2.new(1, -30, 0, if covered then 24 else height),
			Font = Enum.Font.GothamBold,
			TextSize = if covered then 18 else 14,
			TextColor3 = if covered then Color3.new(1, 1, 1) else Color3.fromRGB(200, 208, 218),
			TextXAlignment = Enum.TextXAlignment.Left,
			Text = title,
		}, toast)

		if covered then
			new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(18, 31),
				Size = UDim2.new(1, -30, 0, 18),
				Font = Enum.Font.GothamMedium,
				TextSize = 13,
				TextColor3 = Color3.fromRGB(190, 200, 210),
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = (if notice.action == "upgraded" then "" else "Your area: ") .. notice.text,
			}, toast)
		end

		-- Keep the stack short: the oldest notice goes first
		local toasts = {}
		for _, child in stack:GetChildren() do
			if child:IsA("CanvasGroup") then
				table.insert(toasts, child)
			end
		end
		if #toasts > MAX_NOTICES then
			table.sort(toasts, function(a, b)
				return a.LayoutOrder > b.LayoutOrder
			end)
			toasts[1]:Destroy()
		end

		TweenService:Create(toast, TweenInfo.new(0.3), { GroupTransparency = 0 }):Play()
		task.delay(if covered then SHOW_COVERED else SHOW_OTHER, function()
			if toast.Parent then
				local fade = TweenService:Create(toast, TweenInfo.new(0.6), { GroupTransparency = 1 })
				fade.Completed:Once(function()
					toast:Destroy()
				end)
				fade:Play()
			end
		end)

		if chime and covered and notice.action ~= "confirmed" then
			chime:Play()
		end
	end

	-- The server creates this channel once the warning system starts
	task.spawn(function()
		local event = ReplicatedStorage:WaitForChild("WarningNotice")
		event.OnClientEvent:Connect(show)
	end)
end

return WarningNotices