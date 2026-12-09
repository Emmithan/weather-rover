local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Climate = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Climate"))
local BiomeVisuals = require(script.Parent.BiomeVisuals)

local TreeSway = {}

local CHUNK = 128 -- must match CHUNK in Vegetation.luau

-- Which plants move, and how much (1 = a normal tree). Keep these kinds in step with SWAYS in Vegetation.luau.
local SWAY = { pine = 0.8, snowpine = 0.7, oak = 1.0, willow = 1.5, bush = 0.7, juniper = 0.5, reeds = 2.0 }
local TRUNKS = { pine = true, snowpine = true, oak = true, willow = true } -- plants whose first part is a wooden trunk

local SWAY_RADIUS = 110 -- plants closer than this to the camera move
local MAX_PLANTS = 140 -- most plants animated at once (the nearest ones)
local SCAN_EVERY = 0.5 -- how often to look for plants coming into or leaving range

-- How far plants move (lower these for a calmer forest)
local LEAN = math.rad(3.2) -- how far the wind pushes a normal tree over at full strength
local OSC = math.rad(1.1) -- how far it rocks back and forth around that
local MAX_ANGLE = math.rad(12) -- the most any plant can tilt
local FLUTTER = 0.14 -- how far leaves flutter, in studs (growing with height)
local FADE_IN = 1.5 -- seconds a plant takes to ease into swaying

-- How quickly things follow the wind (per second). Lower = smoother and lazier.
local WIND_RESPONSE = 0.7 -- how fast the wind reading itself is smoothed
local PLANT_RESPONSE = 2.2 -- how fast each plant eases toward where the wind wants it

local FROST_LEAF = Color3.fromRGB(232, 240, 248)
local FROST_AMOUNT = 0.55 -- how white foliage gets in a hard frost
local TRUNK_FROST = 0.15 -- ...and wooden trunks

-- Gust waves always travel in this direction, so changes in the wind can't shuffle them
local GUST_DIR = Climate.WIND.Unit

local tracked = {}
local chunkCenters = setmetatable({}, { __mode = "k" })
local vegFolder: Instance? = nil

-- The wind as plants see it: smoothed, so flickers in the raw wind never reach the trees
local smoothDir = GUST_DIR
local smoothStrength = 0
local windReady = false

local function chunkCenter(chunk: Instance): Vector2?
	local cached = chunkCenters[chunk]
	if cached == nil then
		local cx, cz = string.match(chunk.Name, "^Chunk_(-?%d+)_(-?%d+)$")
		if cx and cz then
			cached = Vector2.new((tonumber(cx) + 0.5) * CHUNK, (tonumber(cz) + 0.5) * CHUNK)
		else
			cached = false
		end
		chunkCenters[chunk] = cached
	end
	return cached or nil
end

-- Whitens a plant's foliage for frost
local function tint(entry, frost: number)
	entry.frost = frost
	for i, part in entry.parts do
		if part.Parent then
			local weight = if i == entry.primaryIndex and entry.trunk then TRUNK_FROST else FROST_AMOUNT
			part.Color = entry.colors[i]:Lerp(FROST_LEAF, frost * weight)
		end
	end
end

-- Starts animating a plant: remembers where each of its parts belongs
local function register(model: Model, base: Vector3, amp: number)
	local parts, orig, colors = {}, {}, {}
	local primary = model.PrimaryPart
	local primaryIndex = nil

	for _, child in model:GetChildren() do
		if child:IsA("BasePart") then
			table.insert(parts, child)
			table.insert(orig, child.CFrame)
			table.insert(colors, child.Color)
			if child == primary then
				primaryIndex = #parts
			end
		end
	end
	if #parts == 0 then
		return nil
	end

	local entry = {
		model = model,
		parts = parts,
		orig = orig,
		colors = colors,
		base = base,
		amp = amp,
		primaryIndex = primaryIndex,
		trunk = TRUNKS[model.Name] == true,
		phase = (base.X * 0.37 + base.Z * 0.73) % (math.pi * 2),
		age = 0,
		frost = 0,
		angle = 0, -- the lean it's showing right now (eases toward the target)
	}
	tracked[model] = entry
	return entry
end

-- Stops animating a plant, putting everything back where it was
local function release(entry, restore: boolean)
	tracked[entry.model] = nil
	if restore then
		for i, part in entry.parts do
			if part.Parent then
				part.CFrame = entry.orig[i]
				part.Color = entry.colors[i]
			end
		end
	end
end

-- Chooses which plants around the camera should move (the nearest ones)
local function scan(camPos: Vector3)
	vegFolder = workspace:FindFirstChild("Vegetation")
	if not vegFolder then
		return
	end

	local here = Vector2.new(camPos.X, camPos.Z)
	local frost = BiomeVisuals.state.frost
	local candidates, count = {}, 0

	for _, chunk in vegFolder:GetChildren() do
		local center = chunkCenter(chunk)
		if center and (center - here).Magnitude < SWAY_RADIUS + 12 + CHUNK * 0.71 then
			for _, model in chunk:GetChildren() do
				local amp = SWAY[model.Name]
				local base = amp and model:GetAttribute("Base")
				if base then
					local dx, dz = base.X - camPos.X, base.Z - camPos.Z
					local d2 = dx * dx + dz * dz
					-- A plant that's already moving stays in a little longer, so it doesn't flicker at the edge
					local limit = if tracked[model] then SWAY_RADIUS + 12 else SWAY_RADIUS
					if d2 < limit * limit then
						count += 1
						candidates[count] = { model = model, d2 = d2, base = base, amp = amp }
					end
				end
			end
		end
	end

	table.sort(candidates, function(a, b)
		return a.d2 < b.d2
	end)

	local wanted = {}
	for i = 1, math.min(count, MAX_PLANTS) do
		local c = candidates[i]
		wanted[c.model] = true

		local entry = tracked[c.model] or register(c.model, c.base, c.amp)
		if entry and math.abs(frost - entry.frost) > 0.03 then
			tint(entry, frost)
		end
	end

	for model, entry in tracked do
		if not wanted[model] then
			release(entry, true)
		end
	end
end

-- One animation step (runs every frame)
local function sway(dt: number)
	-- Smooth the wind first: strength and direction both ease toward what the wind is doing
	local wind = workspace.GlobalWind
	local flat = Vector3.new(wind.X, 0, wind.Z)
	local targetStrength = math.clamp(0.12 + wind.Magnitude / 40, 0, 1.4)
	local targetDir = if flat.Magnitude > 0.3 then flat.Unit else smoothDir

	local windK = if windReady then 1 - math.exp(-dt * WIND_RESPONSE) else 1
	windReady = true
	smoothStrength += (targetStrength - smoothStrength) * windK
	local mixed = smoothDir:Lerp(targetDir, windK)
	if mixed.Magnitude > 0.05 then
		smoothDir = mixed.Unit
	end

	local t = os.clock()
	local dir = smoothDir
	local strength = smoothStrength
	local axis = Vector3.yAxis:Cross(dir)
	local state = BiomeVisuals.state
	local damp = (1 - 0.35 * state.snow) * (1 - 0.2 * state.frost) -- snow and frost weigh branches down
	local rockSpeed = 0.7 + 0.8 * strength -- how fast trees rock back and forth (radians per second)
	local flutterSpeed = 1.3 + 0.7 * strength
	local plantK = 1 - math.exp(-dt * PLANT_RESPONSE)

	local moveParts, moveFrames, n = {}, {}, 0

	for model, entry in tracked do
		local parent = model.Parent
		if not parent or parent.Parent ~= vegFolder then
			-- Gone, or torn out of the ground by a tornado: the server has it now, so leave it alone
			tracked[model] = nil
		else
			entry.age += dt
			local blend = math.min(entry.age / FADE_IN, 1)
			local base = entry.base

			-- Gusts travel across the land along a fixed direction, so neighbouring plants don't move together
			local gust = math.noise(base.X * 0.012 - GUST_DIR.X * t * 0.35, base.Z * 0.012 - GUST_DIR.Z * t * 0.35, 11.3)
			local wave = math.clamp(0.5 + gust * 1.3, 0, 1)

			local target = entry.amp
				* damp
				* blend
				* (LEAN * strength * (0.35 + 0.65 * wave) + OSC * (0.25 + 0.75 * strength) * math.sin(t * rockSpeed + entry.phase))
			target = math.clamp(target, -MAX_ANGLE, MAX_ANGLE)

			-- Ease toward the target, so nothing can ever snap
			entry.angle += (target - entry.angle) * plantK

			-- Lean the whole plant about its base, so it stays planted in the ground
			local pivot = CFrame.new(base) * CFrame.fromAxisAngle(axis, entry.angle) * CFrame.new(-base)
			local flutter = FLUTTER * strength * entry.amp * damp * blend

			for i, part in entry.parts do
				local cf = pivot * entry.orig[i]
				if i ~= entry.primaryIndex then
					local height = math.clamp((entry.orig[i].Position.Y - base.Y) / 10, 0, 1.3)
					local f = flutter * height * math.sin(t * flutterSpeed + entry.phase + i * 1.9)
					cf = cf + dir * f
				end
				n += 1
				moveParts[n] = part
				moveFrames[n] = cf
			end
		end
	end

	if n > 0 then
		workspace:BulkMoveTo(moveParts, moveFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

function TreeSway.start()
	local camera = workspace.CurrentCamera
	local scanTimer = SCAN_EVERY
	local warned = false

	-- Runs after BiomeVisuals, so it reads this frame's final wind
	RunService:BindToRenderStep("TreeSway", Enum.RenderPriority.Camera.Value + 4, function(dt)
		scanTimer += dt
		if scanTimer >= SCAN_EVERY then
			scanTimer = 0
			local ok, err = pcall(scan, camera.CFrame.Position)
			if not ok and not warned then
				warned = true
				warn("[TreeSway] " .. tostring(err))
			end
		end

		sway(dt)
	end)
end

return TreeSway