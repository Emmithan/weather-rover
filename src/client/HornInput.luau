local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local HornInput = {}

function HornInput.start()
	local player = Players.LocalPlayer

	task.spawn(function()
		local honk = ReplicatedStorage:WaitForChild("HonkHorn")

		UserInputService.InputBegan:Connect(function(input, processed)
			if processed or input.KeyCode ~= Enum.KeyCode.H then
				return
			end

			local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
			local seat = humanoid and humanoid.SeatPart
			if seat and seat:IsA("VehicleSeat") then
				honk:FireServer()
			end
		end)
	end)
end

return HornInput