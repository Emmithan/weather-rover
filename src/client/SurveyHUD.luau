local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DamageTracks = require(Shared:WaitForChild("DamageTracks"))
local EFScale = require(Shared:WaitForChild("EFScale"))
local MapData = require(script.Parent.MapData)
local Layout = require(script.Parent.Layout)

local SurveyHUD = {}

local SHOW_RANGE = 240 -- the survey panel appears when you're this close to a path you can survey
local CHECK_EVERY = 0.2

local DARK = Color3.fromRGB(15, 20, 28)
local CYAN = Color3.fromRGB(0, 220, 255)
local MUTED = Color3.fromRGB(170, 180, 192)
local GREEN = Color3.fromRGB(90, 220, 120)

local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

function SurveyHUD.start()
	local player = Players.LocalPlayer
	local gui = new("ScreenGui", { Name = "SurveyHUD", ResetOnSpawn = false }, player:WaitForChild("PlayerGui"))
	gui = Layout.root(gui)

	-- Progress panel: on the left, under the Upgrades and Journal buttons
	local panel = new("Frame", {
		Position = UDim2.new(0, 16, 0.5, 86),
		Size = UDim2.fromOffset(260, 92),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		Visible = false,
	}, gui)
	Layout.dock(panel, 5, "side")
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, panel)
	local stroke = new("UIStroke", { Color = CYAN, Transparency = 0.4, Thickness = 1.5 }, panel)

	new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 6),
		Size = UDim2.new(1, -24, 0, 12),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = CYAN,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "DAMAGE SURVEY",
	}, panel)
	local nameLabel = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 20),
		Size = UDim2.new(1, -24, 0, 22),
		Font = Enum.Font.GothamBold,
		TextSize = 19,
		TextColor3 = Color3.new(1, 1, 1),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)
	local countLabel = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 44),
		Size = UDim2.new(1, -24, 0, 16),
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = MUTED,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)
	local barBack = new("Frame", {
		Position = UDim2.fromOffset(12, 66),
		Size = UDim2.new(1, -24, 0, 6),
		BackgroundColor3 = Color3.fromRGB(40, 48, 60),
		BorderSizePixel = 0,
	}, panel)
	local barFill = new("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = GREEN, BorderSizePixel = 0 }, barBack)
	new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(12, 75),
		Size = UDim2.new(1, -24, 0, 14),
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextColor3 = MUTED,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "Drive through the dots on the map",
	}, panel)

	-- Result card
	local card = new("CanvasGroup", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.3, 0),
		Size = UDim2.fromOffset(500, 120),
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
		Text = "DAMAGE SURVEY COMPLETE",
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
	local cardWinds = new("TextLabel", {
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
	local function showCard(r)
		local info = EFScale.get(r.ef)
		cardId += 1
		local mine = cardId

		cardBar.BackgroundColor3 = info.color
		cardLine.Text = string.format("%s tornado - path %d studs long, up to %d studs wide", info.name, r.length, r.width)
		cardWinds.Text = if r.mph then string.format("Estimated peak winds: %d mph", r.mph) else ""
		cardCredits.Text = string.format("+%d credits", r.credits)

		card.Visible = true
		TweenService:Create(card, TweenInfo.new(0.3), { GroupTransparency = 0 }):Play()
		task.delay(10, function()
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

	-- What the server tells us about the survey
	task.spawn(function()
		local report = ReplicatedStorage:WaitForChild("SurveyReport")
		report.OnClientEvent:Connect(function(r)
			if r.kind == "progress" then
				local set = {}
				for _, index in r.visited do
					set[index] = true
				end
				DamageTracks.visited[r.id] = set
			elseif r.kind == "complete" then
				DamageTracks.done[r.id] = true
				showCard(r)
			end
		end)
	end)

	-- The panel shows the nearest path you can still survey
	local timer = CHECK_EVERY
	RunService.RenderStepped:Connect(function(dt)
		timer += dt
		if timer < CHECK_EVERY then
			return
		end
		timer = 0

		local position = MapData.playerPosition()
		local best, bestDistance, bestTotal = nil, math.huge, 0

		for _, track in DamageTracks.get() do
			if DamageTracks.surveyable(track) and not DamageTracks.done[track.id] and DamageTracks.remaining(track) > 0 then
				local checkpoints = DamageTracks.checkpointsOf(track.p)
				local nearest = math.huge
				for _, cp in checkpoints do
					nearest = math.min(nearest, Vector2.new(position.X - cp.x, position.Z - cp.z).Magnitude)
				end
				if nearest < bestDistance then
					best, bestDistance, bestTotal = track, nearest, #checkpoints
				end
			end
		end

		local count = 0
		if best then
			for _ in DamageTracks.visited[best.id] or {} do
				count += 1
			end
		end

		if best and (bestDistance < SHOW_RANGE or count > 0) then
			local info = EFScale.get(best.ef)
			local needed = DamageTracks.needed(bestTotal)

			panel.Visible = true
			stroke.Color = info.color
			nameLabel.Text = info.name .. " TORNADO PATH"
			nameLabel.TextColor3 = info.color
			countLabel.Text = string.format("Checkpoints %d / %d  (%d needed)", count, bestTotal, needed)
			barFill.Size = UDim2.fromScale(math.clamp(count / bestTotal, 0, 1), 1)
		else
			panel.Visible = false
		end
	end)
end

return SurveyHUD