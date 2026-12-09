local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Recovery = {}

local FLIPPED_UP = 0.3 -- how tilted counts as "flipped" for auto-recovery (0 = on its side, -1 = upside down)
local MANUAL_UP = 0.6 -- the R key works whenever the rover is tilted this much or more
local AUTO_DELAY = 5 -- seconds stuck flipped before the server rights it
local STUCK_SPEED = 10 -- the rover must be moving slower than this to count as stuck
local COOLDOWN = 3 -- seconds between recoveries
local LIFT = 6 -- how high the rover is dropped from when righted

-- The client asks for a recovery through this
local rightEvent = Instance.new("RemoteEvent")
rightEvent.Name = "RightRover"
rightEvent.Parent = ReplicatedStorage

local function rightRover(rover: Model)

	if rover:GetAttribute("Captured") then
		return -- you can't right a rover that a tornado is carrying
	end

	local chassis = rover.PrimaryPart
	if not chassis then
		return
	end

	if os.clock() - (rover:GetAttribute("LastRighted") or -100) < COOLDOWN then
		return
	end
	rover:SetAttribute("LastRighted", os.clock())

	-- Keep facing the same way: use the direction the nose points, flattened to the ground
	local cf = chassis.CFrame
	local flat = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
	if flat.Magnitude < 0.1 then
		flat = Vector3.new(cf.UpVector.X, 0, cf.UpVector.Z)
	end
	if flat.Magnitude < 0.1 then
		flat = Vector3.new(0, 0, -1)
	end
	local yaw = math.atan2(-flat.X, -flat.Z)

	-- The driver's client controls the physics, so the server takes over for a moment
	pcall(function()
		chassis:SetNetworkOwner(nil)
	end)

	rover:PivotTo(CFrame.new(chassis.Position + Vector3.new(0, LIFT, 0)) * CFrame.Angles(0, yaw, 0))

	-- Hand control back to the driver shortly after
	task.delay(0.25, function()
		if chassis.Parent then
			pcall(function()
				chassis:SetNetworkOwnershipAuto()
			end)
		end
	end)
	-- Stop any leftover spinning or sliding
	for _, part in rover:GetDescendants() do
		if part:IsA("BasePart") then
			part.AssemblyLinearVelocity = Vector3.zero
			part.AssemblyAngularVelocity = Vector3.zero
		end
	end
end

-- Watches a rover and rights it automatically if it stays flipped. Call once per rover.
function Recovery.attach(rover: Model)
	local chassis = rover.PrimaryPart :: BasePart
	local flippedTime = 0

	local connection = RunService.Heartbeat:Connect(function(dt)
		local flipped = chassis.CFrame.UpVector.Y < FLIPPED_UP
		local slow = chassis.AssemblyLinearVelocity.Magnitude < STUCK_SPEED

		if flipped and slow then
			flippedTime += dt
			if flippedTime >= AUTO_DELAY then
				flippedTime = 0
				rightRover(rover)
			end
		else
			flippedTime = 0
		end
	end)

	rover.Destroying:Connect(function()
		connection:Disconnect()
	end)
end

-- Manual recovery: the player presses R (or taps the prompt) while driving
rightEvent.OnServerEvent:Connect(function(player: Player)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	if not (seat and seat:IsA("VehicleSeat")) then
		return
	end

	local rover = seat.Parent :: Model
	local chassis = rover.PrimaryPart
	if chassis and chassis.CFrame.UpVector.Y < MANUAL_UP then
		rightRover(rover)
	end
end)

return Recovery