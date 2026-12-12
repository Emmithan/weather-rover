local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Layout = require(script.Parent.Layout)

local HullDisplay = {}

local GOOD = Color3.fromRGB(120, 220, 150)
local WARN = Color3.fromRGB(255, 190, 60)
local BAD = Color3.fromRGB(255, 90, 80)

local function makeLabel(parent: Instance, text: string, size: number, color: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamMedium
	label.TextSize = size
	label.TextColor3 = color
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = text
	label.Parent = parent
	return label
end

function HullDisplay.start()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")

	local gui = Instance.new("ScreenGui")
	gui.Name = "HullDisplay"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.Parent = playerGui
	gui = Layout.root(gui)

	-- Red flash when the rover takes a hit
	local flash = Instance.new("Frame")
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundColor3 = Color3.fromRGB(255, 40, 30)
	flash.BackgroundTransparency = 1
	flash.BorderSizePixel = 0
	flash.Parent = gui

	-- Hull panel, bottom left, above the field survey panel
	local panel = Instance.new("Frame")
	panel.AnchorPoint = Vector2.new(0, 1)
	panel.Position = UDim2.new(0, 16, 1, -108)
	panel.Size = UDim2.fromOffset(300, 56)
	panel.BackgroundColor3 = Color3.fromRGB(15, 20, 28)
	panel.BackgroundTransparency = 0.2
	panel.BorderSizePixel = 0
	panel.Visible = false
	panel.Parent = gui
	Layout.dock(panel, 0, "side")

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = panel

	local titleHolder = Instance.new("Frame")
	titleHolder.BackgroundTransparency = 1
	titleHolder.Position = UDim2.fromOffset(12, 8)
	titleHolder.Size = UDim2.new(1, -24, 0, 16)
	titleHolder.Parent = panel
	local title = makeLabel(titleHolder, "ROVER HULL", 13, Color3.fromRGB(0, 220, 255))

	local percentHolder = Instance.new("Frame")
	percentHolder.BackgroundTransparency = 1
	percentHolder.Position = UDim2.fromOffset(12, 8)
	percentHolder.Size = UDim2.new(1, -24, 0, 16)
	percentHolder.Parent = panel
	local percent = makeLabel(percentHolder, "100%", 13, Color3.new(1, 1, 1))
	percent.TextXAlignment = Enum.TextXAlignment.Right

	local barBack = Instance.new("Frame")
	barBack.Position = UDim2.fromOffset(12, 32)
	barBack.Size = UDim2.new(1, -24, 0, 12)
	barBack.BackgroundColor3 = Color3.fromRGB(40, 48, 60)
	barBack.BorderSizePixel = 0
	barBack.Parent = panel

	local barFill = Instance.new("Frame")
	barFill.Size = UDim2.fromScale(1, 1)
	barFill.BackgroundColor3 = GOOD
	barFill.BorderSizePixel = 0
	barFill.Parent = barBack

	-- "Rover lost" message, center of the screen
	local lost = Instance.new("TextLabel")
	lost.AnchorPoint = Vector2.new(0.5, 0.5)
	lost.Position = UDim2.fromScale(0.5, 0.4)
	lost.Size = UDim2.fromOffset(500, 90)
	lost.BackgroundTransparency = 1
	lost.Font = Enum.Font.GothamBold
	lost.TextSize = 30
	lost.TextColor3 = BAD
	lost.TextStrokeTransparency = 0.4
	lost.TextWrapped = true
	lost.Visible = false
	lost.Parent = gui

	-- Find the rover the player is currently driving
	local function drivenRover(): Model?
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local seat = humanoid and humanoid.SeatPart
		if seat and seat:IsA("VehicleSeat") then
			return seat.Parent :: Model
		end
		return nil
	end

	local lastHull: number? = nil

	RunService.RenderStepped:Connect(function()
		local rover = drivenRover()
		local maxHull = rover and rover:GetAttribute("MaxHull")
		if not rover or not maxHull then
			panel.Visible = false
			lastHull = nil
			return
		end

		panel.Visible = true
		local hull = rover:GetAttribute("Hull") or 0
		local fraction = math.clamp(hull / maxHull, 0, 1)

		barFill.Size = UDim2.fromScale(fraction, 1)
		percent.Text = string.format("%d%%", math.floor(fraction * 100 + 0.5))

		if fraction < 0.25 then
			barFill.BackgroundColor3 = BAD
			title.Text = "ROVER HULL - CRITICAL"
			title.TextColor3 = BAD
		elseif fraction < 0.55 then
			barFill.BackgroundColor3 = WARN
			title.Text = "ROVER HULL - DAMAGED"
			title.TextColor3 = WARN
		else
			barFill.BackgroundColor3 = GOOD
			title.Text = "ROVER HULL"
			title.TextColor3 = Color3.fromRGB(0, 220, 255)
		end

		-- Flash red on a sudden drop (a lightning strike), not on slow storm damage
		if lastHull and hull < lastHull - 4 then
			flash.BackgroundTransparency = 0.55
			TweenService:Create(flash, TweenInfo.new(0.5), { BackgroundTransparency = 1 }):Play()
		end
		lastHull = hull
	end)

	-- Rover destroyed: show a countdown
	task.spawn(function()
		local destroyedEvent = ReplicatedStorage:WaitForChild("RoverDestroyed")
		destroyedEvent.OnClientEvent:Connect(function(delay: number)
			flash.BackgroundTransparency = 0.3
			TweenService:Create(flash, TweenInfo.new(1.2), { BackgroundTransparency = 1 }):Play()

			lost.Visible = true
			for remaining = math.ceil(delay), 1, -1 do
				lost.Text = string.format("ROVER LOST\nNew rover in %d...", remaining)
				task.wait(1)
			end
			lost.Visible = false
		end)
	end)
end

return HullDisplay