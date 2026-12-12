local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Sounding = require(Shared:WaitForChild("Sounding"))
local MapData = require(script.Parent.MapData)
local SoundingTab = require(script.Parent.SoundingTab)
local Layout = require(script.Parent.Layout)
local SoundingViewer = require(script.Parent.SoundingViewer)

local BalloonHUD = {}

local DARK = Color3.fromRGB(15, 20, 28)
local CYAN = Color3.fromRGB(0, 220, 255)
local AMBER = Color3.fromRGB(255, 190, 60)
local GREEN = Color3.fromRGB(120, 220, 150)
local RED = Color3.fromRGB(255, 100, 90)
local MUTED = Color3.fromRGB(170, 180, 192)
local GRAY = Color3.fromRGB(110, 118, 128)

local CARD_TIME = 10 -- seconds the result card stays up
local CW, CH = 260, 180 -- size of the temperature chart
local WW = 120 -- width of the wind chart

local REASONS = {
	hail = "shredded by hail",
	tornado = "swallowed by a tornado",
	lightning = "struck by lightning",
	timeout = "drifted too long",
	test = "popped for testing",
	error = "lost",
}

local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

-- A thin line between two points, in pixels
local function line(parent: Instance, x1: number, y1: number, x2: number, y2: number, color: Color3, thickness: number)
	local dx, dy = x2 - x1, y2 - y1
	new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2),
		Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 1, thickness),
		Rotation = math.deg(math.atan2(dy, dx)),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
	}, parent)
end

local function text(parent: Instance, props)
	props.BackgroundTransparency = 1
	props.Font = props.Font or Enum.Font.GothamMedium
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return new("TextLabel", props, parent)
end

-- Blue for light winds up to orange for strong ones
local function windColor(mph: number): Color3
	return Color3.fromRGB(80, 170, 255):Lerp(Color3.fromRGB(255, 140, 50), math.clamp(mph / 60, 0, 1))
end

function BalloonHUD.start()
	local player = Players.LocalPlayer
	local gui = new("ScreenGui", { Name = "BalloonHUD", ResetOnSpawn = false }, player:WaitForChild("PlayerGui"))
	gui = Layout.root(gui)

	-- Progress panel: balloons you have in the air (left side, under the survey panel)
	local panel = new("Frame", {
		Position = UDim2.new(0, 16, 0.5, 190),
		Size = UDim2.fromOffset(260, 40),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		Visible = false,
	}, gui)
	Layout.dock(panel, 6, "side")
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, panel)
	new("UIStroke", { Color = CYAN, Transparency = 0.5, Thickness = 1.5 }, panel)
	text(panel, {
		Position = UDim2.fromOffset(12, 6),
		Size = UDim2.new(1, -24, 0, 12),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = CYAN,
		Text = "WEATHER BALLOONS",
	})

	local rows = {}
	for index = 1, 3 do
		local y = 22 + (index - 1) * 30
		local label = text(panel, {
			Position = UDim2.fromOffset(12, y),
			Size = UDim2.new(1, -24, 0, 14),
			TextSize = 12,
			TextColor3 = Color3.new(1, 1, 1),
			Visible = false,
		})
		local back = new("Frame", {
			Position = UDim2.fromOffset(12, y + 16),
			Size = UDim2.new(1, -24, 0, 5),
			BackgroundColor3 = Color3.fromRGB(40, 48, 60),
			BorderSizePixel = 0,
			Visible = false,
		}, panel)
		local fill = new("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = CYAN, BorderSizePixel = 0 }, back)
		rows[index] = { label = label, back = back, fill = fill }
	end

	local function refreshPanel()
		local raw = player:GetAttribute("Balloons")
		local list = {}
		if type(raw) == "string" and raw ~= "" then
			local ok, decoded = pcall(function()
				return HttpService:JSONDecode(raw)
			end)
			if ok and type(decoded) == "table" then
				list = decoded
			end
		end

		panel.Visible = #list > 0
		panel.Size = UDim2.fromOffset(260, 28 + math.min(#list, 3) * 30)
		for index, row in rows do
			local b = list[index]
			row.label.Visible = b ~= nil
			row.back.Visible = b ~= nil
			if b then
				local name = if b.f then (if b.ar then "ARMORED" else "FIELD") else "SITE " .. b.s
				row.label.Text = string.format("%s   %d / %d studs", name, b.a, b.t)
				row.fill.Size = UDim2.fromScale(math.clamp(b.a / b.t, 0, 1), 1)
			end
		end
	end
	player:GetAttributeChangedSignal("Balloons"):Connect(refreshPanel)
	refreshPanel()

	-- Launch notice (top center)
	local toast = text(gui, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 108),
		Size = UDim2.fromOffset(520, 28),
		Font = Enum.Font.GothamBold,
		TextSize = 20,
		TextColor3 = CYAN,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextStrokeTransparency = 1,
		TextTransparency = 1,
	})
	Layout.dock(toast, 4, "top")
	local toastId = 0

	-- The sounding card
	local card: CanvasGroup? = nil
	local cardId = 0

	-- Closes the sounding card (the close button and the X key both do this)
	local function closeCard()
		local current = card
		if not current then
			return
		end
		card = nil
		cardId += 1 -- cancels the card's own timer

		local fade = TweenService:Create(current, TweenInfo.new(0.2), { GroupTransparency = 1 })
		fade.Completed:Once(function()
			current:Destroy()
		end)
		fade:Play()
	end

	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.X then
			closeCard()
		end
	end)

	local function showCard(r)
		local sum, prof = r.balloon, r.profile
		if card then
			card:Destroy()
		end
		cardId += 1
		local mine = cardId

		local c = new("CanvasGroup", {
			Size = UDim2.fromOffset(620, 376),
			BackgroundColor3 = DARK,
			BackgroundTransparency = 0.06,
			BorderSizePixel = 0,
			GroupTransparency = 1,
		}, Layout.modal())
		new("UICorner", { CornerRadius = UDim.new(0, 10) }, c)
		new("Frame", { Size = UDim2.new(0, 7, 1, 0), BackgroundColor3 = if sum.complete then CYAN else AMBER, BorderSizePixel = 0 }, c)
		card = c

		-- Close button, top right
		local close = new("TextButton", {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -12, 0, 10),
			Size = UDim2.fromOffset(30, 30),
			BackgroundColor3 = Color3.fromRGB(45, 55, 70),
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBold,
			TextSize = 18,
			TextColor3 = Color3.new(1, 1, 1),
			Text = "X",
			ZIndex = 5,
		}, c)
		new("UICorner", { CornerRadius = UDim.new(0, 6) }, close)
		close.Activated:Connect(closeCard)

		text(c, {
			Position = UDim2.fromOffset(22, 10),
			Size = UDim2.new(1, -76, 0, 28),
			Font = Enum.Font.GothamBold,
			TextSize = 21,
			TextColor3 = if sum.complete then Color3.new(1, 1, 1) else AMBER,
			Text = if sum.complete
				then string.format("SOUNDING COMPLETE - %s", if r.field then "FIELD LAUNCH" else "SITE " .. r.siteId)
				else string.format("BALLOON LOST - %s (%s)", if r.field then "FIELD LAUNCH" else "SITE " .. r.siteId, REASONS[sum.reason or "error"] or "lost"),
		})

		local n = #prof.h
		if n >= 2 then
			local top = math.max(prof.h[n], 40)
			local tmin, tmax, wmax = math.huge, -math.huge, 10
			for i = 1, n do
				tmin = math.min(tmin, prof.t[i])
				tmax = math.max(tmax, prof.t[i])
				wmax = math.max(wmax, prof.w[i])
			end
			tmin -= 2
			tmax += 2

			-- Temperature profile: height up the side, temperature across
			local chart = new("Frame", {
				Position = UDim2.fromOffset(22, 46),
				Size = UDim2.fromOffset(CW, CH),
				BackgroundColor3 = Color3.fromRGB(26, 32, 42),
				BorderSizePixel = 0,
				ClipsDescendants = true,
			}, c)

			local function px(t: number): number
				return (t - tmin) / (tmax - tmin) * CW
			end
			local function py(h: number): number
				return CH - h / top * CH
			end

			if sum.cloudBase and sum.cloudTop then
				local y1, y2 = py(math.min(sum.cloudTop, top)), py(sum.cloudBase)
				new("Frame", {
					Position = UDim2.fromOffset(0, y1),
					Size = UDim2.fromOffset(CW, math.max(y2 - y1, 4)),
					BackgroundColor3 = Color3.fromRGB(190, 200, 214),
					BackgroundTransparency = 0.7,
					BorderSizePixel = 0,
				}, chart)
				text(chart, { Position = UDim2.fromOffset(4, y1 + 1), Size = UDim2.fromOffset(60, 12), Font = Enum.Font.GothamBold, TextSize = 10, TextColor3 = Color3.fromRGB(215, 222, 232), Text = "CLOUD" })
			end

			if tmin < 0 and tmax > 0 then
				line(chart, px(0), 0, px(0), CH, Color3.fromRGB(0, 200, 255), 1)
				text(chart, { Position = UDim2.fromOffset(px(0) + 3, CH - 14), Size = UDim2.fromOffset(40, 12), TextSize = 10, TextColor3 = CYAN, Text = "0 °C" })
			end
			for i = 1, n - 1 do
				line(chart, px(prof.t[i]), py(prof.h[i]), px(prof.t[i + 1]), py(prof.h[i + 1]), AMBER, 3)
			end

			text(c, { Position = UDim2.fromOffset(22, 228), Size = UDim2.fromOffset(120, 14), TextSize = 11, TextColor3 = MUTED, Text = string.format("%d °C", math.floor(tmin + 0.5)) })
			text(c, { Position = UDim2.fromOffset(22 + CW - 120, 228), Size = UDim2.fromOffset(120, 14), TextSize = 11, TextColor3 = MUTED, TextXAlignment = Enum.TextXAlignment.Right, Text = string.format("%d °C", math.floor(tmax + 0.5)) })
			text(c, { Position = UDim2.fromOffset(26, 48), Size = UDim2.fromOffset(100, 12), TextSize = 10, TextColor3 = MUTED, Text = string.format("%d studs", top) })

			-- Wind profile: one bar per observation
			local wind = new("Frame", {
				Position = UDim2.fromOffset(300, 46),
				Size = UDim2.fromOffset(WW, CH),
				BackgroundColor3 = Color3.fromRGB(26, 32, 42),
				BorderSizePixel = 0,
				ClipsDescendants = true,
			}, c)
			local barHeight = math.max(CH / n - 1, 2)
			for i = 1, n do
				new("Frame", {
					AnchorPoint = Vector2.new(0, 0.5),
					Position = UDim2.fromOffset(0, py(prof.h[i])),
					Size = UDim2.fromOffset(math.max(prof.w[i] / wmax * WW, 2), barHeight),
					BackgroundColor3 = windColor(prof.w[i]),
					BorderSizePixel = 0,
				}, wind)
			end
			text(c, { Position = UDim2.fromOffset(300, 228), Size = UDim2.fromOffset(WW, 14), TextSize = 11, TextColor3 = MUTED, Text = string.format("wind 0 - %d mph", math.floor(wmax + 0.5)) })
		else
			text(c, { Position = UDim2.fromOffset(22, 90), Size = UDim2.fromOffset(400, 40), TextSize = 15, TextColor3 = MUTED, TextWrapped = true, Text = "The balloon was lost before it could record a profile." })
		end

		-- What the balloon found
		local findings = {}
		if sum.inversion then
			table.insert(findings, { "TEMPERATURE INVERSION", AMBER, string.format("warming from %d studs", math.floor((sum.inversionBase or 0) + 0.5)) })
		end
		if sum.cloudBase then
			table.insert(findings, { "CLOUD LAYER", Color3.fromRGB(190, 200, 214), string.format("%d - %d studs", math.floor(sum.cloudBase + 0.5), math.floor((sum.cloudTop or sum.cloudBase) + 0.5)) })
		end
		if sum.jet then
			table.insert(findings, { "LOW-LEVEL JET", Color3.fromRGB(255, 140, 50), string.format("%d mph at %d studs", math.floor((sum.jetWind or sum.maxWind) + 0.5), math.floor((sum.jetH or sum.maxWindH) + 0.5)) })
		elseif sum.shearFlag then
			table.insert(findings, { "STRONG WIND SHEAR", Color3.fromRGB(255, 140, 50), "winds change fast with height" })
		end
		if sum.storm then
			table.insert(findings, { "STORM COLUMN", RED, "flew through a severe storm" })
		end
		if #findings == 0 then
			table.insert(findings, { "NOTHING UNUSUAL", GREEN, "a quiet atmosphere" })
		end

		local column = new("Frame", { Position = UDim2.fromOffset(436, 46), Size = UDim2.fromOffset(170, CH), BackgroundTransparency = 1 }, c)
		new("UIListLayout", { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder }, column)
		for index, f in findings do
			local chip = new("Frame", { LayoutOrder = index, Size = UDim2.new(1, 0, 0, 36), BackgroundColor3 = Color3.fromRGB(30, 38, 50), BorderSizePixel = 0 }, column)
			new("UICorner", { CornerRadius = UDim.new(0, 6) }, chip)
			new("Frame", { Size = UDim2.new(0, 4, 1, 0), BackgroundColor3 = f[2], BorderSizePixel = 0 }, chip)
			text(chip, { Position = UDim2.fromOffset(12, 3), Size = UDim2.new(1, -16, 0, 15), Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = f[2], Text = f[1] })
			text(chip, { Position = UDim2.fromOffset(12, 19), Size = UDim2.new(1, -16, 0, 13), TextSize = 11, TextColor3 = MUTED, Text = f[3] })
		end

		-- Summary lines
		text(c, {
			Position = UDim2.fromOffset(22, 258),
			Size = UDim2.new(1, -34, 0, 18),
			TextSize = 14,
			TextColor3 = Color3.fromRGB(200, 208, 218),
			Text = string.format(
				"Reached %d studs (%d%% of the profile)   |   %.1f °C at the surface, %.1f °C aloft",
				math.floor(sum.top + 0.5),
				math.floor(sum.fraction * 100 + 0.5),
				sum.surfaceTemp,
				sum.topTemp
			),
		})
		text(c, {
			Position = UDim2.fromOffset(22, 280),
			Size = UDim2.new(1, -34, 0, 18),
			TextSize = 14,
			TextColor3 = Color3.fromRGB(200, 208, 218),
			Text = string.format(
				"Pressure %.0f hPa falling to %.0f hPa   |   strongest wind %d mph from the %s at %d studs",
				sum.surfacePres,
				sum.topPres,
				math.floor(sum.maxWind + 0.5),
				Sounding.compass(sum.maxWindDir),
				math.floor(sum.maxWindH + 0.5)
			),
		})
		text(c, {
			Position = UDim2.fromOffset(22, 318),
			Size = UDim2.new(1, -190, 0, 30),
			Font = Enum.Font.GothamBold,
			TextSize = 20,
			TextColor3 = CYAN,
			Text = string.format("+%d credits   (balloon bonus x%.2f)", r.points or 0, r.balloonBonus or 1),
		})
		if r.parts and r.parts > 0 then
			text(c, {
				Position = UDim2.fromOffset(22, 348),
				Size = UDim2.new(1, -34, 0, 16),
				TextSize = 12,
				TextColor3 = MUTED,
				Text = string.format("+%d sonde parts   -   press C to craft field balloon kits", r.parts),
			})
		end

		-- Keep this flight's whole profile in the Journal's SOUNDINGS tab
		if r.time and #prof.h >= 2 then
			local keep = new("TextButton", {
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -14, 0, 318),
				Size = UDim2.fromOffset(150, 30),
				BackgroundColor3 = Color3.fromRGB(0, 150, 190),
				BorderSizePixel = 0,
				Font = Enum.Font.GothamBold,
				TextSize = 14,
				TextColor3 = Color3.new(1, 1, 1),
				Text = "SAVE PROFILE",
			}, c)
			new("UICorner", { CornerRadius = UDim.new(0, 6) }, keep)
			keep.Activated:Connect(function()
				keep.Text = "SAVING..."
				task.spawn(function()
					local ok = SoundingTab.save(r.time)
					keep.Text = if ok then "SAVED" else "NOT SAVED"
					keep.BackgroundColor3 = if ok then Color3.fromRGB(60, 120, 80) else Color3.fromRGB(110, 70, 70)
				end)
			end)
		end

		-- Open the full sounding viewer
		if #prof.h >= 3 then
			local view = new("TextButton", {
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -14, 0, 350),
				Size = UDim2.fromOffset(150, 22),
				BackgroundColor3 = Color3.fromRGB(45, 55, 70),
				BorderSizePixel = 0,
				Font = Enum.Font.GothamBold,
				TextSize = 12,
				TextColor3 = Color3.new(1, 1, 1),
				Text = "OPEN VIEWER",
			}, c)
			new("UICorner", { CornerRadius = UDim.new(0, 5) }, view)
			view.Activated:Connect(function()
				SoundingViewer.open({ t = r.time, site = r.siteId, field = r.field, sum = sum, prof = prof })
			end)
		end

		TweenService:Create(c, TweenInfo.new(0.3), { GroupTransparency = 0 }):Play()
		task.delay(CARD_TIME, function()
			if cardId == mine and c.Parent then
				local fade = TweenService:Create(c, TweenInfo.new(0.6), { GroupTransparency = 1 })
				fade.Completed:Once(function()
					if cardId == mine then
						c:Destroy()
					end
				end)
				fade:Play()
			end
		end)
	end

	task.spawn(function()
		-- A balloon went up: the site counts as surveyed, so the beacon dims and the compass moves on
		local launchEvent = ReplicatedStorage:WaitForChild("BalloonEvent")
		launchEvent.OnClientEvent:Connect(function(r)
			if r.kind ~= "launch" then
				return
			end

			MapData.collected[r.siteId] = true
			local sites = workspace:FindFirstChild("Sites")
			local beacon = sites and sites:FindFirstChild("Site_" .. r.siteId)
			if beacon then
				beacon.Color = GRAY
				local light = beacon:FindFirstChildOfClass("PointLight")
				if light then
					light.Enabled = false
				end
			end

			toastId += 1
			local id = toastId
			toast.Text = if r.field
				then (if r.armored then "ARMORED BALLOON LAUNCHED" else "FIELD BALLOON LAUNCHED")
				else string.format("BALLOON LAUNCHED - SITE %d", r.siteId)
			toast.TextTransparency = 0
			task.delay(3, function()
				if toastId == id then
					TweenService:Create(toast, TweenInfo.new(0.8), { TextTransparency = 1 }):Play()
				end
			end)
		end)

		-- The sounding arrives with the reading when the balloon bursts
		local readingEvent = ReplicatedStorage:WaitForChild("ReadingCollected")
		readingEvent.OnClientEvent:Connect(function(r)
			if r.balloon and r.profile then
				showCard(r)
			end
		end)
	end)
end

return BalloonHUD