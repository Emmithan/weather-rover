local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local WarningInfo = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("WarningInfo"))
local MapData = require(script.Parent.MapData)
local Layout = require(script.Parent.Layout)

local WarningHUD = {}

-- Optional alert tone: paste a Toolbox asset id ("rbxassetid://9314830317") to hear it when a warning covers you.
-- Try searching the Audio tab for "emergency alert". Leave it blank for no sound.
local ALERT_SOUND_ID = "rbxassetid://9314830317"

local MAX_ROWS = 6
local REFRESH = 4 -- list updates per second
local ROW_HEIGHT = 22
local TAG_TEXT = { radar = "RADAR INDICATED", confirmed = "TORNADO CONFIRMED" }
local TAG_SHORT = { radar = "RADAR", confirmed = "CONFIRMED" }

local CYAN = Color3.fromRGB(0, 220, 255)
local DARK = Color3.fromRGB(15, 20, 28)

-- Makes an instance, sets its properties, and parents it
local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

local function formatTime(seconds: number): string
	seconds = math.max(math.floor(seconds), 0)
	return string.format("%d:%02d", seconds // 60, seconds % 60)
end

function WarningHUD.start()
	local gui = new("ScreenGui", { Name = "WarningHUD", ResetOnSpawn = false }, Players.LocalPlayer:WaitForChild("PlayerGui"))
	gui = Layout.root(gui)

	local sound = nil
	if ALERT_SOUND_ID ~= "" then
		sound = new("Sound", { Name = "AlertTone", SoundId = ALERT_SOUND_ID, Volume = 1 }, SoundService)
	end

	-- Banner: the most urgent alert that covers where you are
	local banner = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 104),
		Size = UDim2.fromOffset(520, 70),
		BorderSizePixel = 0,
		Visible = false,
	}, gui)
	Layout.dock(banner, 1, "top")
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, banner)

	local title = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 4),
		Size = UDim2.new(1, -24, 0, 24),
		Font = Enum.Font.GothamBold,
		TextSize = 20,
	}, banner)
	local subtitle = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 28),
		Size = UDim2.new(1, -24, 0, 18),
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
	}, banner)
	local detail = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 48),
		Size = UDim2.new(1, -24, 0, 18),
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
	}, banner)

	-- List: every alert in effect, with a color key and a countdown. Sits just above the minimap.
	local list = new("Frame", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -452),
		Size = UDim2.fromOffset(310, 30),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Visible = false,
	}, gui)
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, list)
	new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 6),
		Size = UDim2.new(1, -24, 0, 14),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = CYAN,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "ACTIVE ALERTS",
	}, list)

	local rows = {}
	for index = 1, MAX_ROWS do
		local y = 26 + (index - 1) * ROW_HEIGHT
		rows[index] = {
			swatch = new("Frame", {
				Position = UDim2.fromOffset(12, y + 5),
				Size = UDim2.fromOffset(12, 12),
				BorderSizePixel = 0,
				Visible = false,
			}, list),
			name = new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(30, y),
				Size = UDim2.new(1, -90, 0, ROW_HEIGHT),
				Font = Enum.Font.GothamBold,
				TextSize = 11,
				TextColor3 = Color3.new(1, 1, 1),
				TextXAlignment = Enum.TextXAlignment.Left,
				Visible = false,
			}, list),
			time = new("TextLabel", {
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -12, 0, y),
				Size = UDim2.fromOffset(50, ROW_HEIGHT),
				Font = Enum.Font.GothamMedium,
				TextSize = 12,
				TextColor3 = Color3.fromRGB(190, 200, 210),
				TextXAlignment = Enum.TextXAlignment.Right,
				Visible = false,
			}, list),
		}
	end

	local alerted = {}
	local bannerInfo = nil
	local bannerFlash = 0
	local timer = 0

	local function refresh()
		local position = MapData.playerPosition()

		local alerts = {}
		for _, warning in WarningInfo.get() do
			local info = WarningInfo.TYPES[warning.kind]
			if info then
				table.insert(alerts, { warning = warning, info = info })
			end
		end
		table.sort(alerts, function(a, b)
			return a.info.priority > b.info.priority
		end)

		-- The list
		local shown = math.min(#alerts, MAX_ROWS)
		list.Visible = shown > 0
		list.Size = UDim2.fromOffset(310, 32 + shown * ROW_HEIGHT)
		for index, row in rows do
			local alert = alerts[index]
			local visible = alert ~= nil and index <= shown
			row.swatch.Visible = visible
			row.name.Visible = visible
			row.time.Visible = visible
			if visible then
				row.swatch.BackgroundColor3 = alert.info.color
				local tag = alert.warning.tag
				local label = alert.info.name
				if alert.warning.kind == "tornado" then
					label = WarningInfo.THREAT[alert.warning.threat or 0].head
				end
				row.name.Text = if tag then label .. " (" .. TAG_SHORT[tag] .. ")" else label
				row.time.Text = formatTime(WarningInfo.remaining(alert.warning))
			end
		end

		-- The banner: the most urgent alert that covers you
		local covering = nil
		local count = 0
		for _, alert in alerts do
			if WarningInfo.contains(alert.warning, position.X, position.Z) then
				count += 1
				covering = covering or alert

				-- A tone the first time an alert covers you
				if alert.info.alert and not alerted[alert.warning.id] then
					alerted[alert.warning.id] = true
					if sound then
						sound:Play()
					end
				end
			end
		end

		banner.Visible = covering ~= nil
		if covering then
			local warning = covering.warning
			local isTornado = warning.kind == "tornado"
			local head, line = covering.info.name, "IN EFFECT FOR YOUR LOCATION"
			local fill = covering.info.color
			bannerFlash = 0

			if isTornado then
				head, line = WarningInfo.describe(warning)
				local threat = WarningInfo.THREAT[warning.threat or 0]
				fill = threat.color or fill
				bannerFlash = if (warning.threat or 0) >= 3 then 12 else 7
			end

			bannerInfo = covering.info
			banner.BackgroundColor3 = fill
			title.Text = head
			title.TextColor3 = covering.info.text
			subtitle.Text = line
			subtitle.TextColor3 = covering.info.text
			detail.TextColor3 = covering.info.text

			local parts = {}
			if isTornado and warning.vrot and warning.vrot >= 30 then
				table.insert(parts, string.format("ROTATION %d MPH", warning.vrot))
			end
			table.insert(parts, formatTime(WarningInfo.remaining(warning)) .. " LEFT")
			if count > 1 then
				table.insert(parts, string.format("+%d MORE", count - 1))
			end
			detail.Text = table.concat(parts, "  -  ")
		else
			bannerInfo = nil
		end
	end

	RunService.RenderStepped:Connect(function(dt)
		timer += dt
		if timer >= 1 / REFRESH then
			timer = 0
			refresh()
		end

		-- Tornado warnings flash
		if bannerInfo and banner.Visible and bannerFlash > 0 then
			local flash = math.floor(os.clock() * bannerFlash) % 2 == 0

			banner.BackgroundTransparency = if flash then 0 else 0.35
		else
			banner.BackgroundTransparency = 0
		end
	end)
end

return WarningHUD