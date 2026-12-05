local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MapData = {}

MapData.size = 512
MapData.detail = 0
MapData.heights = {} -- 0 to 1 for each cell, row by row
MapData.ready = false
MapData.sites = {} -- { id, x, z }
MapData.sitesReady = false
MapData.collected = {} -- [siteId] = true once you've surveyed it
MapData.loaded = Instance.new("BindableEvent")

local function headingOf(look: Vector3): number
	return math.deg(math.atan2(look.X, -look.Z)) % 360
end

-- Where the player is on the map (the rover's position while driving)
function MapData.playerPosition(): Vector3
	local character = Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root then
		return root.Position
	end
	return workspace.CurrentCamera.CFrame.Position
end

-- Direction the camera is looking: 0 = north (-Z), 90 = east (+X)
function MapData.cameraHeading(): number
	return headingOf(workspace.CurrentCamera.CFrame.LookVector)
end

-- Direction the rover (or the character, on foot) is facing
function MapData.roverHeading(): number
	local character = Players.LocalPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local seat = humanoid and humanoid.SeatPart
	if seat and seat:IsA("VehicleSeat") then
		return headingOf(seat.CFrame.LookVector)
	end
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root then
		return headingOf(root.CFrame.LookVector)
	end
	return MapData.cameraHeading()
end

-- Compass bearing in degrees from one point to another
function MapData.bearing(from: Vector3, to: Vector3): number
	return math.deg(math.atan2(to.X - from.X, -(to.Z - from.Z))) % 360
end

-- Turns any angle into the range -180 to 180
function MapData.wrap(angle: number): number
	return (angle + 180) % 360 - 180
end

function MapData.flatDistance(a: Vector3, b: Vector3): number
	return Vector2.new(a.X - b.X, a.Z - b.Z).Magnitude
end

-- Starts loading everything. Doesn't block, so call it first.
function MapData.start()
	-- Terrain heightmap from the server
	task.spawn(function()
		local data = ReplicatedStorage:GetAttribute("MapData")
		while not data or data == "" do
			ReplicatedStorage:GetAttributeChangedSignal("MapData"):Wait()
			data = ReplicatedStorage:GetAttribute("MapData")
		end

		MapData.size = ReplicatedStorage:GetAttribute("MapSize") or 512
		MapData.detail = ReplicatedStorage:GetAttribute("MapDetail") or 40
		for i = 1, #data do
			MapData.heights[i] = (string.byte(data, i) - 35) / 89
		end

		MapData.ready = true
		MapData.loaded:Fire()
	end)

	-- Where the beacons are
	task.spawn(function()
		local folder = workspace:WaitForChild("Sites")
		for _, beacon in folder:GetChildren() do
			local id = tonumber(string.match(beacon.Name, "^Site_(%d+)$"))
			if id and beacon:IsA("BasePart") then
				table.insert(MapData.sites, { id = id, x = beacon.Position.X, z = beacon.Position.Z })
			end
		end
		MapData.sitesReady = true
	end)

	-- Which sites you've already surveyed
	task.spawn(function()
		local event = ReplicatedStorage:WaitForChild("ReadingCollected")
		event.OnClientEvent:Connect(function(reading)
			MapData.collected[reading.siteId] = true
		end)
	end)
end

return MapData