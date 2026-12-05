local RunService = game:GetService("RunService")

local Traction = {}

local DOWNFORCE = 0.6 -- extra push into the slope on the steepest ground, as a fraction of the rover's weight
local START_ANGLE = math.rad(8) -- tilt where the extra grip begins
local FULL_ANGLE = math.rad(40) -- tilt where it reaches full strength
local MIN_UP = 0.2 -- no downforce when tilted past about 78 degrees (on its side or flipped)
local PIVOT_RELEASE = 0.85 -- how much of the downforce is released while spinning on the spot (0 to 1)

-- Presses a rover into the ground on slopes. Call once per rover.
function Traction.attach(rover: Model)
	local chassis = rover.PrimaryPart
	local seat = rover:FindFirstChildOfClass("VehicleSeat")
	if not chassis or not seat then
		return
	end

	local attachment = Instance.new("Attachment")
	attachment.Name = "TractionAttachment"
	attachment.Parent = chassis

	-- Local -Y is "down" for the rover, which is into the slope it's driving on
	local force = Instance.new("VectorForce")
	force.Name = "Traction"
	force.Attachment0 = attachment
	force.RelativeTo = Enum.ActuatorRelativeTo.Attachment0
	force.ApplyAtCenterOfMass = true
	force.Force = Vector3.zero
	force.Parent = chassis

	local smooth = 0

	local connection = RunService.Heartbeat:Connect(function(dt)
		local up = chassis.CFrame.UpVector.Y
		local tilt = math.acos(math.clamp(up, -1, 1))
		local slope = math.clamp((tilt - START_ANGLE) / (FULL_ANGLE - START_ANGLE), 0, 1)
		if up < MIN_UP then
			slope = 0
		end

		-- Spinning on the spot scrubs the wheels sideways, so ease off the extra grip then
		local throttle = math.abs(seat.ThrottleFloat)
		local steer = math.abs(seat.SteerFloat)
		local pivot = steer * (1 - throttle)

		local target = slope * (1 - PIVOT_RELEASE * pivot)
		smooth += (target - smooth) * math.min(dt * 6, 1)

		-- Near a tornado the extra grip is released, so it can drag the rover
		local release = 1 - math.clamp(rover:GetAttribute("TornadoGrab") or 0, 0, 1)
		force.Force = Vector3.new(0, -DOWNFORCE * chassis.AssemblyMass * workspace.Gravity * smooth * release, 0)
	end)

	rover.Destroying:Connect(function()
		connection:Disconnect()
	end)
end

return Traction