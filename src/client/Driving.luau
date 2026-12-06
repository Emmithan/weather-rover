local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Drive = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Drive"))
local Upgrades = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Upgrades"))

local Driving = {}

-- Finds the wheel motors on a rover's chassis, split into left and right sides
local function findMotors(chassis: BasePart)
	local motors = { left = {}, right = {} }
	for _, child in chassis:GetChildren() do
		if child:IsA("HingeConstraint") and child.ActuatorType == Enum.ActuatorType.Motor then
			if string.find(child.Name, "Left") then
				table.insert(motors.left, child)
			elseif string.find(child.Name, "Right") then
				table.insert(motors.right, child)
			end
		end
	end
	return motors
end

function Driving.start()
	local player = Players.LocalPlayer
	local connection: RBXScriptConnection? = nil
	local activeMotors = nil

	-- Stop driving and let the wheels brake
	local function stop()
		if connection then
			connection:Disconnect()
			connection = nil
		end
		if activeMotors then
			for _, motor in activeMotors.left do
				motor.AngularVelocity = 0
			end
			for _, motor in activeMotors.right do
				motor.AngularVelocity = 0
			end
			activeMotors = nil
		end
	end

	local function begin(seat: VehicleSeat)
		stop()

		local rover = seat.Parent
		local chassis = rover and rover:IsA("Model") and rover.PrimaryPart
		if not chassis then
			return
		end

		local motors = findMotors(chassis)
		if #motors.left == 0 or #motors.right == 0 then
			return
		end

		activeMotors = motors
		local state = Drive.newState()

		connection = RunService.Heartbeat:Connect(function(dt)
			-- The rover was destroyed or removed while we were driving it
			if not seat:IsDescendantOf(workspace) then
				stop()
				return
			end

			local scale = Upgrades.speedMultiplier(player:GetAttribute("SpeedLevel") or 0)
			local leftSpeed, rightSpeed =
				Drive.step(state, dt, seat.ThrottleFloat, seat.SteerFloat, chassis.CFrame.LookVector.Y, scale)

			for _, motor in motors.left do
				motor.AngularVelocity = -leftSpeed
			end
			for _, motor in motors.right do
				motor.AngularVelocity = -rightSpeed
			end
		end)
	end

	local function watch(character: Model)
		local humanoid = character:WaitForChild("Humanoid") :: Humanoid
		humanoid.Seated:Connect(function(active: boolean, seatPart: Seat | VehicleSeat?)
			if active and seatPart and seatPart:IsA("VehicleSeat") then
				begin(seatPart)
			else
				stop()
			end
		end)
		humanoid.Died:Connect(stop)
	end

	player.CharacterAdded:Connect(watch)
	if player.Character then
		task.spawn(watch, player.Character)
	end
end

return Driving