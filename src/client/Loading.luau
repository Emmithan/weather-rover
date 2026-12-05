local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Loading = {}

local CYAN = Color3.fromRGB(0, 220, 255)

function Loading.start()
	if ReplicatedStorage:GetAttribute("WorldReady") == true then
		return
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "Loading"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 100
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

	local cover = Instance.new("CanvasGroup")
	cover.Size = UDim2.fromScale(1, 1)
	cover.BackgroundColor3 = Color3.fromRGB(12, 16, 22)
	cover.BorderSizePixel = 0
	cover.Parent = gui

	local title = Instance.new("TextLabel")
	title.AnchorPoint = Vector2.new(0.5, 0.5)
	title.Position = UDim2.new(0.5, 0, 0.5, -44)
	title.Size = UDim2.fromOffset(500, 40)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextSize = 28
	title.TextColor3 = CYAN
	title.Text = "GENERATING WORLD"
	title.Parent = cover

	local barBack = Instance.new("Frame")
	barBack.AnchorPoint = Vector2.new(0.5, 0.5)
	barBack.Position = UDim2.fromScale(0.5, 0.5)
	barBack.Size = UDim2.fromOffset(380, 10)
	barBack.BackgroundColor3 = Color3.fromRGB(40, 48, 60)
	barBack.BorderSizePixel = 0
	barBack.Parent = cover

	local barFill = Instance.new("Frame")
	barFill.Size = UDim2.fromScale(0, 1)
	barFill.BackgroundColor3 = CYAN
	barFill.BorderSizePixel = 0
	barFill.Parent = barBack

	local percent = Instance.new("TextLabel")
	percent.AnchorPoint = Vector2.new(0.5, 0.5)
	percent.Position = UDim2.new(0.5, 0, 0.5, 30)
	percent.Size = UDim2.fromOffset(300, 24)
	percent.BackgroundTransparency = 1
	percent.Font = Enum.Font.GothamMedium
	percent.TextSize = 16
	percent.TextColor3 = Color3.new(1, 1, 1)
	percent.Text = "0%"
	percent.Parent = cover

	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function()
		local progress = ReplicatedStorage:GetAttribute("WorldProgress") or 0
		barFill.Size = UDim2.fromScale(progress, 1)
		percent.Text = string.format("%d%%", math.floor(progress * 100))

		if ReplicatedStorage:GetAttribute("WorldReady") == true then
			connection:Disconnect()
			local fade = TweenService:Create(cover, TweenInfo.new(1), { GroupTransparency = 1 })
			fade.Completed:Once(function()
				gui:Destroy()
			end)
			fade:Play()
		end
	end)
end

return Loading