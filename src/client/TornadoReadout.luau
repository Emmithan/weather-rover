local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local EFScale = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("EFScale"))
local Layout = require(script.Parent.Layout)

local TornadoReadout = {}

local CYAN = Color3.fromRGB(0, 220, 255)
local DARK = Color3.fromRGB(15, 20, 28)
local AMBER = Color3.fromRGB(255, 190, 60)
local MUTED = Color3.fromRGB(170, 180, 192)
local GREEN = Color3.fromRGB(120, 220, 150)
local TOP_WIND = 260 -- mph at the top of the wind bar

-- Makes an instance, sets its properties, and parents it
local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

-- The color for a wind speed (white below EF0 strength)
local function windColor(mph: number): Color3
	local rating = EFScale.ratingFromMph(mph)
	return if rating then EFScale.get(rating).color else Color3.fromRGB(220, 226, 232)
end

local function strengthText(mph: number): string
	local rating = EFScale.ratingFromMph(mph)
	return if rating then "EF" .. rating .. "-strength" else "below EF0"
end

function TornadoReadout.start()
	local player = Players.LocalPlayer
	local gui = new("ScreenGui", { Name = "TornadoReadout", ResetOnSpawn = false }, player:WaitForChild("PlayerGui"))
	gui = Layout.root(gui)

	-- Live instrument panel: just above the credits button on the left
	local panel = new("Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 16, 0.5, -30),
		Size = UDim2.fromOffset(260, 104),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		Visible = false,
	}, gui)
	Layout.dock(panel, 2, "side")
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, panel)
	new("UIStroke", { Color = AMBER, Transparency = 0.4, Thickness = 1.5 }, panel)

	new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 6),
		Size = UDim2.new(1, -24, 0, 14),
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = AMBER,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "TORNADO INTERCEPT",
	}, panel)
	local windLabel = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 20),
		Size = UDim2.new(1, -24, 0, 34),
		Font = Enum.Font.GothamBold,
		TextSize = 30,
		TextColor3 = Color3.new(1, 1, 1),
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "0 mph",
	}, panel)
	local peakLabel = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 54),
		Size = UDim2.new(1, -24, 0, 16),
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = MUTED,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "Peak 0 mph",
	}, panel)
	new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 70),
		Size = UDim2.new(1, -24, 0, 14),
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextColor3 = AMBER,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "Get clear to transmit your data",
	}, panel)

	local barBack = new("Frame", {
		Position = UDim2.fromOffset(12, 90),
		Size = UDim2.new(1, -24, 0, 6),
		BackgroundColor3 = Color3.fromRGB(40, 48, 60),
		BorderSizePixel = 0,
	}, panel)
	local barFill = new("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = GREEN, BorderSizePixel = 0 }, barBack)
	local peakMark = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(2, 12),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
	}, barBack)

	-- Result card: shown when your data has been sent
	local card = new("CanvasGroup", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.2, 0),
		Size = UDim2.fromOffset(480, 120),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		GroupTransparency = 1,
		Visible = false,
	}, Layout.modal())
	new("UICorner", { CornerRadius = UDim.new(0, 10) }, card)
	local cardBar = new("Frame", { Size = UDim2.new(0, 7, 1, 0), BorderSizePixel = 0 }, card)
	local cardTitle = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(22, 10),
		Size = UDim2.new(1, -34, 0, 28),
		Font = Enum.Font.GothamBold,
		TextSize = 22,
		TextColor3 = Color3.new(1, 1, 1),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, card)
	local cardLine = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(22, 42),
		Size = UDim2.new(1, -34, 0, 20),
		Font = Enum.Font.GothamMedium,
		TextSize = 15,
		TextColor3 = Color3.fromRGB(200, 208, 218),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, card)
	local cardExtra = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(22, 64),
		Size = UDim2.new(1, -34, 0, 20),
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = GREEN,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, card)
	local cardCredits = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(22, 86),
		Size = UDim2.new(1, -34, 0, 26),
		Font = Enum.Font.GothamBold,
		TextSize = 22,
		TextColor3 = CYAN,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, card)

	local cardId = 0
	local function showCard(title: string, color: Color3, line: string, extra: string, credits: string, seconds: number)
		cardId += 1
		local mine = cardId
		cardBar.BackgroundColor3 = color
		cardTitle.Text = title
		cardLine.Text = line
		cardExtra.Text = extra
		cardCredits.Text = credits
		card.Visible = true
		TweenService:Create(card, TweenInfo.new(0.3), { GroupTransparency = 0 }):Play()

		task.delay(seconds, function()
			if cardId == mine then
				local fade = TweenService:Create(card, TweenInfo.new(0.6), { GroupTransparency = 1 })
				fade.Completed:Once(function()
					if cardId == mine then
						card.Visible = false
					end
				end)
				fade:Play()
			end
		end)
	end

	-- Rating announcement: a line of text for everyone when a tornado lifts
	local ratedLabel = new("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.12, 0),
		Size = UDim2.fromOffset(640, 30),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 22,
		TextStrokeTransparency = 0.4,
		TextTransparency = 1,
		TextStrokeColor3 = Color3.new(0, 0, 0),
	}, gui)
	Layout.dock(ratedLabel, 5, "top")
	local ratedId = 0

	task.spawn(function()
		local report = ReplicatedStorage:WaitForChild("TornadoReport")
		report.OnClientEvent:Connect(function(r)
			if r.kind == "rated" then
				ratedId += 1
				local mine = ratedId
				local info = EFScale.get(r.ef)
				ratedLabel.TextColor3 = info.color
				ratedLabel.Text = string.format("TORNADO RATED %s - PEAK WINDS %d MPH", info.name, r.mph)
				ratedLabel.TextTransparency = 0
				ratedLabel.TextStrokeTransparency = 0.4
				task.delay(9, function()
					if ratedId == mine then
						TweenService:Create(ratedLabel, TweenInfo.new(1), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
					end
				end)
			elseif r.kind == "transmitted" or r.kind == "recovered" then
				local lost = r.kind == "recovered"
				local info = EFScale.get(r.measured or 0)
				showCard(
					if lost then "TELEMETRY RECOVERED" else "TORNADO DATA TRANSMITTED",
					if lost then AMBER else windColor(r.peak),
					string.format("Peak wind recorded: %d mph (%s)", math.floor(r.peak + 0.5), strengthText(r.peak)),
					if lost then "Your rover was lost, so only part of the data got through" elseif r.confirmed then "RATING CONFIRMED: you recorded its peak winds (+25%)" else "Get closer to the core to confirm a tornado's rating",
					string.format("+%d credits", r.credits),
					if lost then 8 else 10
				)
				if info then
					cardCredits.TextColor3 = if lost then AMBER else CYAN
				end
			end
		end)
	end)

	-- The live panel follows the numbers the server keeps on the player
	local shownWind = 0
	RunService.RenderStepped:Connect(function(dt)
		local peak = player:GetAttribute("TornadoPeak")
		panel.Visible = peak ~= nil
		if peak == nil then
			shownWind = 0
			return
		end

		local wind = player:GetAttribute("TornadoWind") or 0
		shownWind += (wind - shownWind) * math.min(dt * 6, 1)

		windLabel.Text = string.format("%d mph", math.floor(shownWind + 0.5))
		windLabel.TextColor3 = windColor(shownWind)
		peakLabel.Text = string.format("Peak %d mph - %s", peak, strengthText(peak))
		barFill.Size = UDim2.fromScale(math.clamp(shownWind / TOP_WIND, 0, 1), 1)
		barFill.BackgroundColor3 = windColor(shownWind)
		peakMark.Position = UDim2.fromScale(math.clamp(peak / TOP_WIND, 0, 1), 0.5)
	end)
end

return TornadoReadout