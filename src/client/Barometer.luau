local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StormInfo = require(Shared:WaitForChild("StormInfo"))
local Weather = require(Shared:WaitForChild("Weather"))
local Upgrades = require(Shared:WaitForChild("Upgrades"))
local BiomeVisuals = require(script.Parent.BiomeVisuals)
local Layout = require(script.Parent.Layout)
local Fronts = require(ReplicatedStorage.Shared.Fronts)

local Barometer = {}

local SAMPLE_EVERY = 2 -- seconds between graph points
local HISTORY = 60 -- graph points kept (2 minutes)
local TREND_SAMPLES = 8 -- trend compares now with this many points ago (16 seconds)
local GRAPH_MIN = 970 -- hPa at the bottom of the graph
local GRAPH_MAX = 1016 -- hPa at the top

local CALM = Color3.fromRGB(120, 220, 150)
local WATCH = Color3.fromRGB(255, 190, 60)
local DANGER = Color3.fromRGB(255, 90, 80)
local NEUTRAL = Color3.fromRGB(180, 190, 200)

local function makeLabel(
	parent: Instance,
	text: string,
	y: number,
	size: number,
	color: Color3,
	alignment: Enum.TextXAlignment
): TextLabel
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Position = UDim2.fromOffset(12, y)
	label.Size = UDim2.new(1, -24, 0, size + 4)
	label.Font = Enum.Font.GothamMedium
	label.TextSize = size
	label.TextColor3 = color
	label.TextXAlignment = alignment
	label.Text = text
	label.Parent = parent
	return label
end

-- The pressure the player's instrument measures where they are
local function measure(position: Vector3): number
	local storm = StormInfo.get()
	-- Pressure reacts to a storm well before it reaches you
	local level = Players.LocalPlayer:GetAttribute("BarometerLevel") or 0
	local wide = StormInfo.widen(storm, Upgrades.barometerRange(level))
	local exposure = StormInfo.intensityAt(position, wide)
	local brewing = ReplicatedStorage:GetAttribute("StormBrewing") or 0

	-- A little natural wobble so the needle never looks frozen
	local wobble = math.noise(os.clock() * 0.1, 2.5) * 0.8
	return Weather.pressure(brewing, exposure) + wobble + Fronts.pressureOffset(position.X, position.Z)
end

function Barometer.start()
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local camera = workspace.CurrentCamera

	local gui = Instance.new("ScreenGui")
	gui.Name = "Barometer"
	gui.ResetOnSpawn = false
	gui.Parent = playerGui
	gui = Layout.root(gui)

	-- Sits just above the Weather Watch panel, bottom right
	local panel = Instance.new("Frame")
	panel.AnchorPoint = Vector2.new(1, 1)
	panel.Position = UDim2.new(1, -16, 1, -128)
	panel.Size = UDim2.fromOffset(300, 116)
	panel.BackgroundColor3 = Color3.fromRGB(15, 20, 28)
	panel.BackgroundTransparency = 0.2
	panel.BorderSizePixel = 0
	panel.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = panel

	makeLabel(panel, "BAROMETER", 8, 13, Color3.fromRGB(0, 220, 255), Enum.TextXAlignment.Left)
	local climateLabel = makeLabel(panel, "", 8, 12, Color3.fromRGB(190, 200, 210), Enum.TextXAlignment.Right)
	local pressureLabel = makeLabel(panel, "-- hPa", 26, 22, Color3.new(1, 1, 1), Enum.TextXAlignment.Left)
	local trendLabel = makeLabel(panel, "Calibrating...", 54, 14, NEUTRAL, Enum.TextXAlignment.Left)

	-- Graph of the last two minutes, newest on the right
	local graph = Instance.new("Frame")
	graph.Position = UDim2.fromOffset(12, 78)
	graph.Size = UDim2.new(1, -24, 0, 30)
	graph.BackgroundColor3 = Color3.fromRGB(40, 48, 60)
	graph.BackgroundTransparency = 0.4
	graph.BorderSizePixel = 0
	graph.Parent = panel

	local bars = {}
	for i = 1, HISTORY do
		local bar = Instance.new("Frame")
		bar.AnchorPoint = Vector2.new(0, 1)
		bar.Position = UDim2.new((i - 1) / HISTORY, 0, 1, 0)
		bar.Size = UDim2.new(1 / HISTORY, -1, 0, 0)
		bar.BackgroundColor3 = Color3.fromRGB(0, 220, 255)
		bar.BackgroundTransparency = 0.2
		bar.BorderSizePixel = 0
		bar.Visible = false
		bar.Parent = graph
		bars[i] = bar
	end

	local samples = {}
	local displayed = measure(camera.CFrame.Position)
	local timer = 0

	-- Works out whether pressure is rising or falling and how quickly
	local function trend(): (string, Color3)
		if #samples <= TREND_SAMPLES then
			return "Calibrating...", NEUTRAL
		end
		local change = samples[#samples] - samples[#samples - TREND_SAMPLES]
		local perMinute = change / (TREND_SAMPLES * SAMPLE_EVERY) * 60

		if perMinute < -9 then
			return string.format("FALLING FAST (%.0f/min) - storm likely", perMinute), DANGER
		elseif perMinute < -3 then
			return string.format("Falling (%.0f/min) - weather changing", perMinute), WATCH
		elseif perMinute > 9 then
			return string.format("Rising fast (+%.0f/min) - storm clearing", perMinute), CALM
		elseif perMinute > 3 then
			return string.format("Rising (+%.0f/min)", perMinute), CALM
		end
		return "Steady", CALM
	end

	local function redraw()
		for i, bar in bars do
			local index = #samples - (HISTORY - i)
			local value = samples[index]
			if value then
				local height = math.clamp((value - GRAPH_MIN) / (GRAPH_MAX - GRAPH_MIN), 0.04, 1)
				bar.Size = UDim2.new(1 / HISTORY, -1, height, 0)
				bar.Visible = true
			else
				bar.Visible = false
			end
		end
	end

	RunService.RenderStepped:Connect(function(dt)
		local target = measure(camera.CFrame.Position)
		displayed = displayed + (target - displayed) * math.min(dt * 3, 1)
		pressureLabel.Text = string.format("%.1f hPa", displayed)
		climateLabel.Text = BiomeVisuals.state.summary

		timer += dt
		if timer >= SAMPLE_EVERY then
			timer = 0
			table.insert(samples, displayed)
			if #samples > HISTORY then
				table.remove(samples, 1)
			end

			local text, color = trend()
			trendLabel.Text = text
			trendLabel.TextColor3 = color
			pressureLabel.TextColor3 = if color == NEUTRAL then Color3.new(1, 1, 1) else color
			redraw()
		end
	end)
end

return Barometer