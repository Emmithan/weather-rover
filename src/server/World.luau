local World = {}

local SIZE = 1024 -- map width and length in studs --original = 512
local CELL = 4 -- terrain column size (4 matches Roblox's terrain voxels)
local FLOOR = -80 -- bottom of the terrain
local BASE_HEIGHT = 10 -- average ground level
local AMPLITUDE = 60 -- how tall the hills get --original = 40
local SCALE = 120 -- hill width: bigger = broader, gentler hills
local SEED = 7.32 -- change this number for a different map
print("The current map seed:"..SEED.."")

-- Ground height at any point. Other scripts can use this too.
function World.heightAt(x: number, z: number): number
	local broad = math.noise(x / SCALE, z / SCALE, SEED)
	local detail = math.noise(x / (SCALE / 4), z / (SCALE / 4), SEED + 100) * 0.25
	local height = BASE_HEIGHT + (broad + detail) * AMPLITUDE
	return math.max(height, FLOOR + 8)
end

local function materialAt(height: number): Enum.Material
	if height > BASE_HEIGHT + 14 then
		return Enum.Material.Rock
	elseif height < BASE_HEIGHT - 8 then
		return Enum.Material.Ground
	end
	return Enum.Material.Grass
end

function World.generate()
	-- Remove the default baseplate if it's there
	local baseplate = workspace:FindFirstChild("Baseplate")
	if baseplate then
		baseplate:Destroy()
	end

	-- A spawn pad high above the map so players land on the terrain once it exists
	local spawn = Instance.new("SpawnLocation")
	spawn.Anchored = true
	spawn.Neutral = true
	spawn.Transparency = 1
	spawn.CanCollide = false
	spawn.Size = Vector3.new(6, 1, 6)
	spawn.Position = Vector3.new(0, 150, 0)
	spawn.Parent = workspace

	local terrain = workspace.Terrain
	terrain:Clear()

	local half = SIZE / 2
	local rows = 0

	for x = -half, half - CELL, CELL do
		for z = -half, half - CELL, CELL do
			local cx = x + CELL / 2
			local cz = z + CELL / 2
			local top = World.heightAt(cx, cz)

			terrain:FillBlock(
				CFrame.new(cx, (top + FLOOR) / 2, cz),
				Vector3.new(CELL, top - FLOOR, CELL),
				materialAt(top)
			)
		end

		-- Take a short break now and then so the server doesn't freeze
		rows += 1
		if rows % 8 == 0 then
			task.wait()
		end
	end
end

local MAP_DETAIL = 40 -- minimap resolution: cells per side (lower is faster, higher is sharper)

-- Publishes a coarse heightmap so players' minimaps can draw the terrain
function World.publishMap()
	local cell = SIZE / MAP_DETAIL
	local half = SIZE / 2
	local samples = {}
	local lowest, highest = math.huge, -math.huge

	for row = 1, MAP_DETAIL do
		for col = 1, MAP_DETAIL do
			local x = -half + (col - 0.5) * cell
			local z = -half + (row - 0.5) * cell
			local height = World.heightAt(x, z)
			table.insert(samples, height)
			lowest = math.min(lowest, height)
			highest = math.max(highest, height)
		end
	end

	-- One character per cell: 90 height levels
	local span = math.max(highest - lowest, 1)
	local characters = {}
	for _, height in samples do
		table.insert(characters, string.char(35 + math.floor((height - lowest) / span * 89 + 0.5)))
	end

	local storage = game:GetService("ReplicatedStorage")
	storage:SetAttribute("MapSize", SIZE)
	storage:SetAttribute("MapDetail", MAP_DETAIL)
	storage:SetAttribute("MapData", table.concat(characters))
end

return World