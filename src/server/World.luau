local ReplicatedStorage = game:GetService("ReplicatedStorage")

local WorldGen = require(ReplicatedStorage.Shared.WorldGen)

local World = {}

local SIZE = WorldGen.SIZE
local CELL = WorldGen.CELL
local FLOOR = WorldGen.FLOOR

local CHUNK = 32 -- terrain columns per chunk side (32 columns = 128 studs)
local SLICE = 0.08 -- seconds of work before the server takes a breath
local DEEP_MATERIAL = Enum.Material.Rock -- what lies far below the surface

-- Ground height and biome at any point. Other scripts use these.
function World.heightAt(x: number, z: number): number
	return WorldGen.heightAt(x, z)
end

function World.biomeAt(x: number, z: number): number
	return WorldGen.biomeAt(x, z)
end

-- Builds the whole terrain, a chunk at a time
function World.generate()
	local started = os.clock()
	print("[World] seed " .. WorldGen.SEED .. ", size " .. SIZE)
	WorldGen.report()

	ReplicatedStorage:SetAttribute("MapSize", SIZE)
	ReplicatedStorage:SetAttribute("WorldProgress", 0)
	ReplicatedStorage:SetAttribute("WorldReady", false)

	-- Remove the default baseplate if it's there
	local baseplate = workspace:FindFirstChild("Baseplate")
	if baseplate then
		baseplate:Destroy()
	end

	-- The start point, just above the plains at the middle of the map
	local spawn = Instance.new("SpawnLocation")
	spawn.Anchored = true
	spawn.Neutral = true
	spawn.Transparency = 1
	spawn.CanCollide = false
	spawn.Size = Vector3.new(6, 1, 6)
	spawn.Position = Vector3.new(0, WorldGen.heightAt(0, 0) + 12, 0)
	spawn.Parent = workspace

	local terrain = workspace.Terrain
	terrain:Clear()

	local half = SIZE / 2
	local chunks = SIZE / CELL / CHUNK
	local width = CHUNK + 2 -- each chunk samples one extra column all around, to measure slopes
	local sliceStart = os.clock()
	local done = 0

	-- Position in the flat height arrays for column (a, b), where -1 and CHUNK are the margins
	local function index(a: number, b: number): number
		return (a + 1) * width + (b + 1) + 1
	end

	for ci = 0, chunks - 1 do
		for cj = 0, chunks - 1 do
			local x0 = -half + ci * CHUNK * CELL
			local z0 = -half + cj * CHUNK * CELL

			-- Sample the ground
			local heights, biomes = {}, {}
			local lowest, highest = math.huge, -math.huge
			for a = -1, CHUNK do
				for b = -1, CHUNK do
					local height, biome = WorldGen.sample(x0 + (a + 0.5) * CELL, z0 + (b + 0.5) * CELL)
					heights[index(a, b)] = height
					biomes[index(a, b)] = biome
					if a >= 0 and a < CHUNK and b >= 0 and b < CHUNK then
						lowest = math.min(lowest, height)
						highest = math.max(highest, height)
					end
				end
			end

			-- Only the band around the surface is written voxel by voxel. Everything below is one solid block.
			local yMin = math.max(math.floor((lowest - 10) / CELL) * CELL, FLOOR)
			local yMax = math.ceil((highest + CELL) / CELL) * CELL + CELL
			local layers = (yMax - yMin) / CELL

			if yMin > FLOOR then
				terrain:FillBlock(
					CFrame.new(x0 + CHUNK * CELL / 2, (FLOOR + yMin) / 2, z0 + CHUNK * CELL / 2),
					Vector3.new(CHUNK * CELL, yMin - FLOOR, CHUNK * CELL),
					DEEP_MATERIAL
				)
			end

			-- materials[x][y][z] and occupancy[x][y][z]: what each voxel is made of and how full it is
			local materials, occupancy = table.create(CHUNK), table.create(CHUNK)
			for a = 1, CHUNK do
				local mx, ox = table.create(layers), table.create(layers)
				for y = 1, layers do
					mx[y] = table.create(CHUNK, Enum.Material.Air)
					ox[y] = table.create(CHUNK, 0)
				end
				materials[a], occupancy[a] = mx, ox
			end

			for a = 0, CHUNK - 1 do
				local mx, ox = materials[a + 1], occupancy[a + 1]
				for b = 0, CHUNK - 1 do
					local height = heights[index(a, b)]
					local sx = (heights[index(a + 1, b)] - heights[index(a - 1, b)]) / (2 * CELL)
					local sz = (heights[index(a, b + 1)] - heights[index(a, b - 1)]) / (2 * CELL)
					local material = WorldGen.materialFor(
						height,
						biomes[index(a, b)],
						math.sqrt(sx * sx + sz * sz),
						x0 + (a + 0.5) * CELL,
						z0 + (b + 0.5) * CELL
					)

					-- Full voxels up to the surface, and one partly filled voxel on top for a smooth finish
					local filled = (height - yMin) / CELL
					local full = math.min(math.floor(filled), layers)
					for y = 1, full do
						mx[y][b + 1] = material
						ox[y][b + 1] = 1
					end
					local partial = filled - full
					if partial > 0.02 and full < layers then
						mx[full + 1][b + 1] = material
						ox[full + 1][b + 1] = partial
					end
				end
			end

			terrain:WriteVoxels(
				Region3.new(
					Vector3.new(x0, yMin, z0),
					Vector3.new(x0 + CHUNK * CELL, yMax, z0 + CHUNK * CELL)
				),
				CELL,
				materials,
				occupancy
			)

			done += 1
			if os.clock() - sliceStart > SLICE then
				ReplicatedStorage:SetAttribute("WorldProgress", done / (chunks * chunks))
				task.wait()
				sliceStart = os.clock()
			end
		end
	end

	ReplicatedStorage:SetAttribute("WorldProgress", 1)
	print(string.format("[World] terrain built in %.1f seconds", os.clock() - started))
end

-- Kept so older calls still work: the minimap now draws from WorldGen directly
function World.publishMap()
	ReplicatedStorage:SetAttribute("MapSize", SIZE)
end

return World