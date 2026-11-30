local World = {}

local SIZE = 512 -- map width and length in studs
local CELL = 4 -- terrain column size (4 matches Roblox's terrain voxels)
local FLOOR = -80 -- bottom of the terrain
local BASE_HEIGHT = 10 -- average ground level
local AMPLITUDE = 40 -- how tall the hills get
local SCALE = 120 -- hill width: bigger = broader, gentler hills
local SEED = 7.31 -- change this number for a different map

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
		return Enum.Material.Sand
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
	spawn.Position = Vector3.new(0, 80, 0)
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

return World