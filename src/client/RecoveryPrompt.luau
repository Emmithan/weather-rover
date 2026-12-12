local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Layout = require(script.Parent.Layout)

local RecoveryPrompt = {}

local SHOW_AFTER = 1.5 -- seconds tilted before the prompt appears
local TILT_LIMIT = 0.6 -- same as the server's manual threshold

function RecoveryPrompt.start()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")
	local rightEvent = ReplicatedStorage:WaitForChild("RightRover")

	local gui = Instance.new("ScreenGui")
	gui.Name = "RecoveryPrompt"
	gui.ResetOnSpawn = false
	gui.Parent = playerGui
	gui = Layout.root(gui)

	local button = Instance.new("TextButton")
	button.AnchorPoint = Vector2.new(0.5, 1)
	button.Position = UDim2.new(0.5, 0, 1, -130)
	button.Size = UDim2.fromOffset(360, 48)
	button.BackgroundColor3 = Color3.fromRGB(15, 20, 28)
	button.BackgroundTransparency = 0.15
	button.BorderSizePixel = 0
	button.Font = Enum.Font.GothamBold
	button.TextSize = 18
	button.TextColor3 = Color3.fromRGB(255, 190, 60)
	button.Text = "ROVER FLIPPED | 'R' TO UNFLIP"
	button.AutoButtonColor = true
	button.Visible = false
	button.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = button

	-- The rover the player is driving, if any
	local function drivenSeat(): VehicleSeat?
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local seat = humanoid and humanoid.SeatPart
		if seat and seat:IsA("VehicleSeat") then
			return seat
		end
		return nil
	end

	local tiltedTime = 0

	RunService.RenderStepped:Connect(function(dt)
		local seat = drivenSeat()
		if seat and seat.CFrame.UpVector.Y < TILT_LIMIT then
			tiltedTime += dt
		else
			tiltedTime = 0
		end
		button.Visible = tiltedTime >= SHOW_AFTER
	end)

	-- Tap or click the prompt
	button.Activated:Connect(function()
		rightEvent:FireServer()
	end)

	-- Or press R
	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if input.KeyCode == Enum.KeyCode.R and drivenSeat() then
			rightEvent:FireServer()
		end
	end)
end

return RecoveryPrompt