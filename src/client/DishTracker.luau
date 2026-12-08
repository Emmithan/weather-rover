local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("StormInfo"))

local DishTracker = {}

local RANGE = 400 -- only rovers this close to the camera are animated
local TURN_RATE = math.rad(95) -- fastest the dish can swing (radians per second)
local EASE = 5 -- how quickly it settles onto its target (higher = snappier)
local MIN_ELEVATION = math.rad(5) -- never aims lower than this above the horizon
local MAX_ELEVATION = math.rad(82)
local STORM_HEIGHT = 300 -- height of the point it aims at on a storm
local TORNADO_HEIGHT = 60 -- height above the rover of the point it aims at on a tornado
local TRACK_ABOVE = 0.04 -- storm strength needed before the dish tracks it
local SWAY = math.rad(1.8) -- a slight wobble while locked on

local STOW = Vector3.new(0, 0.9, -0.43).Unit -- resting direction, in the rover's own frame

local started = false

-- A frame whose up direction points along aim (the dish disc faces along it)
local function aimFrame(aim: Vector3): CFrame
	local reference = if math.abs(aim.Y) > 0.98 then Vector3.xAxis else Vector3.yAxis
	return CFrame.fromMatrix(Vector3.zero, reference:Cross(aim).Unit, aim)
end

-- Swings one direction toward another, easing in and never faster than TURN_RATE
local function turn(current: Vector3, target: Vector3, dt: number): Vector3
	local angle = math.acos(math.clamp(current:Dot(target), -1, 1))
	if angle < 0.0005 then
		return target
	end

	local step = math.min(angle * math.min(dt * EASE, 1), TURN_RATE * dt)
	local mixed = current:Lerp(target, math.min(step / angle, 1))
	if mixed.Magnitude < 0.01 then
		return target
	end
	return mixed.Unit
end

function DishTracker.start()
	if started then
		return
	end
	started = true

	local tracked = {}
	local scanTimer = 0

	-- Finds the invisible head and its motor on a rover
	local function findDish(rover: Model)
		local body = rover:FindFirstChild("Body")
		local head = body and body:FindFirstChild("DishHead")
		local motor = head and head:FindFirstChild("DishMotor")
		if head and motor and motor:IsA("Motor6D") then
			return head, motor
		end
		return nil, nil
	end

	RunService.RenderStepped:Connect(function(dt)
		-- Look for new rovers a couple of times a second
		scanTimer += dt
		if scanTimer >= 0.5 then
			scanTimer = 0
			for _, rover in workspace:GetChildren() do
				if rover.Name == "Rover" and rover:IsA("Model") and not tracked[rover] then
					local head, motor = findDish(rover)
					if head and motor then
						tracked[rover] = { head = head, motor = motor, base = motor.C0, aim = STOW }
					end
				end
			end
		end

		local cameraPosition = workspace.CurrentCamera.CFrame.Position
		local storm = StormInfo.get()
		local tornado = StormInfo.tornado()
		local tracking = storm.phase ~= "calm" and storm.intensity > TRACK_ABOVE

		-- The towers are the parts of the storm worth looking at (worked out once per frame)
		local towers = {}
		if tracking then
			for _, s in StormInfo.list() do
				if s.intensity > 0.04 and StormInfo.TYPES[s.kind].severe then
					for _, tower in StormInfo.layout(s).towers do
						table.insert(towers, StormInfo.toWorld(s, tower.r, tower.f))
					end
				end
			end
		end

		local time = os.clock()

		for rover, data in tracked do
			local chassis = rover.PrimaryPart
			if not rover:IsDescendantOf(workspace) or not chassis or not data.head.Parent then
				tracked[rover] = nil
				continue
			end

			local origin = data.head.Position
			if (origin - cameraPosition).Magnitude > RANGE then
				continue
			end

			-- Where should it point? At a tornado if there is one, otherwise at the nearest tower. Tucked away when flipped.
			local goal = STOW
			if tracking and chassis.CFrame.UpVector.Y > 0.25 then
				local target: Vector3? = nil

				if tornado.strength > 0.1 then
					target = Vector3.new(tornado.position.X, origin.Y + TORNADO_HEIGHT, tornado.position.Z)
				else
					local best = math.huge
					for _, point in towers do
						local distance = Vector2.new(point.X - origin.X, point.Z - origin.Z).Magnitude
						if distance < best then
							best = distance
							target = Vector3.new(point.X, STORM_HEIGHT, point.Z)
						end
					end
				end

				if target then
					local toTarget = target - origin
					local flat = Vector3.new(toTarget.X, 0, toTarget.Z)
					if flat.Magnitude > 1 then
						-- Keep it above the horizon whatever the rover's doing, then convert to the rover's own frame
						local elevation = math.clamp(math.atan2(toTarget.Y, flat.Magnitude), MIN_ELEVATION, MAX_ELEVATION)
						local sway = math.noise(time * 0.8, 3.1) * SWAY
						local direction = flat.Unit * math.cos(elevation + sway) + Vector3.yAxis * math.sin(elevation + sway)
						goal = chassis.CFrame:VectorToObjectSpace(direction).Unit
					end
				end
			end

			data.aim = turn(data.aim, goal, dt)
			data.motor.C0 = data.base * aimFrame(data.aim)
		end
	end)
end

return DishTracker