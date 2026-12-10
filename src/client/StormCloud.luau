local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("StormInfo"))
local EFScale = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("EFScale"))

local StormCloud = {}

local SEVERE_BASE = 240 -- height of a severe storm's underside, in studs
local SHOWER_BASE = 190 -- showers sit lower
local SHAFT_BOTTOM = -90 -- rain columns reach below the terrain so they never end in mid-air
local CULL_DISTANCE = 3200 -- a storm farther than this beyond its own edge isn't drawn
local MAX_PART = 1900 -- Roblox parts can't be bigger than 2048 studs, so a long blanket is made of several

-- Shower look
local DECK_THICKNESS = 30 -- how thick the main cloud sheet is, in studs
local LIGHT_RAIN_TRANSPARENCY = 0.955 -- see-through-ness of the broad light rain (higher = fainter)
local HEAVY_RAIN_TRANSPARENCY = 0.86 -- ...and of the heavy rain cells

-- How fast a supercell's cloud turns, in radians per second (counterclockwise seen from above).
-- base is its idle turn, meso grows as the mesocyclone builds, and rot grows with radar rotation.
local SPIN_TOWER = { base = 0.05, meso = 0.25, rot = 0.35 } -- the main tower, and the cloud base near it
local SPIN_MESO = { base = 0.12, meso = 0.7, rot = 1.6 } -- the cloud sagging underneath it
local SPIN_WALL = { base = 0.2, rot = 2.2, tornado = 0.6 } -- the wall cloud

local TONE_FORMING = Color3.fromRGB(150, 156, 166)
local FLASH_COLOR = Color3.fromRGB(190, 205, 255)

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

function StormCloud.start()
	local entries = {}

	-- Builds the cloud for one storm (once, when the storm appears)
	local function build(storm)
		local info = StormInfo.TYPES[storm.kind]
		local severe = info.severe
		local base = if severe then SEVERE_BASE else SHOWER_BASE
		local shaftTop = base + 8

		local layout = StormInfo.layout(storm)
		local R, S = storm.radius, storm.stretch
		local L = R * S
		local k = math.clamp(R / 120, 0.8, 2.4)
		local ks = math.sqrt(k)
		local rng = Random.new(storm.seed)

		-- A supercell turns about its updraft
		local axis = if #layout.updraft > 0 then layout.updraft[1] else nil
		-- A stronger tornado grows a bigger mesocyclone and wall cloud (a storm with no tornado is built like an EF1)
		local efScale = math.clamp(EFScale.get(storm.ef or 1).radius / 9, 0.45, 2.7) ^ 0.55

		local folder = Instance.new("Folder")
		folder.Name = "Storm_" .. storm.id

		local puffs, shafts = {}, {}

		local function newPart(): Part
			local part = Instance.new("Part")
			part.Anchored = true
			part.CanCollide = false
			part.CanQuery = false
			part.CanTouch = false
			part.CastShadow = false
			part.TopSurface = Enum.SurfaceType.Smooth
			part.BottomSurface = Enum.SurfaceType.Smooth
			part.Parent = folder
			return part
		end

		-- r is to the storm's right and f is along its path, both in studs
		local function addPuff(group: string, r: number, f: number, height: number, width: number, thickness: number, depth: number, shade: number, yaw: number?)
			local part = newPart()
			part.Name = "Puff_" .. group
			part.Material = Enum.Material.SmoothPlastic

			local mesh = Instance.new("SpecialMesh")
			mesh.MeshType = Enum.MeshType.Sphere
			mesh.Parent = part

			local puff = {
				part = part,
				group = group,
				r = r,
				f = f,
				h = height,
				size = Vector3.new(width, thickness, depth),
				color = Color3.fromRGB(shade, shade + 4, shade + 14),
				yaw = yaw or 0,
				phase = rng:NextNumber(0, math.pi * 2),
				flash = 0,
				lit = false,
				deck = false, -- part of the main cloud sheet (it stretches with the footprint)
				lump = false, -- a texture puff on a shower blanket (it stretches along the blanket)
				noFlash = false,
				rot = nil, -- how it turns: "tower", "belly", "meso" or "wall"
				swirl = 1, -- how strongly a belly puff is swept round
				lower = 0, -- how far it comes down with the wall cloud (1 = all the way)
			}
			table.insert(puffs, puff)
			return puff
		end

		if severe then
			-- Underbelly over the whole footprint. Puffs near the updraft are swept round by its rotation.
			local bellyWidth = 65 * k
			local bellyCount = math.clamp(math.floor(math.pi * R * L / (bellyWidth * bellyWidth * 0.6)), 16, 60)
			for _ = 1, bellyCount do
				local r, f = StormInfo.randomPoint(storm, rng, 0.9)
				local width = rng:NextNumber(50, 85) * k
				local puff = addPuff("belly", r, f, base + rng:NextNumber(0, 18), width, rng:NextNumber(18, 28) * ks, width * rng:NextNumber(0.8, 1.15), rng:NextNumber(50, 62))

				if axis then
					local d = math.sqrt((r - axis.r) ^ 2 + (f - axis.f) ^ 2)
					local weight = math.clamp(1 - d / (R * 0.7), 0, 1)
					if weight > 0.05 then
						puff.rot, puff.swirl = "belly", weight
					end
				end
			end
		else
			-- A rain blanket: a few huge, flat lenses overlap into one continuous overcast sheet
			local shadeLow = if info.thunder then 50 else 76
			local shadeHigh = if info.thunder then 64 else 88
			local power = info.power
			local total = 2 * L * 0.96
			local count = math.max(math.ceil(total * 1.7 / MAX_PART), 1)
			local step = total / count

			-- Two layers: a darker underside, and a lighter, thinner sheet on top that overlaps its seams.
			-- Every lens is trimmed to stay inside the footprint, so none can stick out past the ends.
			local limit = L * 0.98

			local function addLens(layer: number, rc: number, width: number)
				-- Trim the lens to the footprint, then re-center it on what's left
				local a = math.max(rc - width / 2, -limit)
				local b = math.min(rc + width / 2, limit)
				if b - a < R * 0.2 then
					return
				end
				rc, width = (a + b) / 2, b - a

				local u = math.min(math.abs(rc) / limit, 0.98)
				local depth = 2 * R * 0.95 * (1 - u ^ power) ^ (1 / power) * (if layer == 1 then 1 else 0.85)
				local thickness = DECK_THICKNESS * (if layer == 1 then 1 else 0.7) * rng:NextNumber(0.9, 1.15)
				local shade = rng:NextNumber(shadeLow, shadeHigh) + (if layer == 2 then 8 else 0)

				local puff = addPuff("deck", rc, 0, base + (if layer == 1 then 6 else 22), width, thickness, math.max(depth, R * 0.5), shade)
				puff.deck = true
				puff.noFlash = true
			end

			-- Layer 1: lenses spread along the whole blanket
			for i = 0, count - 1 do
				addLens(1, -0.96 * L + (i + 0.5) * step, if count == 1 then total else step * 1.7)
			end

			-- Layer 2: lenses over the seams between layer 1's, or one in the middle if there are no seams
			if count == 1 then
				addLens(2, 0, total * 0.6)
			else
				for i = 1, count - 1 do
					addLens(2, -0.96 * L + i * step, step * 1.5)
				end
			end

			-- Lumps on the underside and top give the sheet some texture
			local lumpCount = math.clamp(math.floor(math.pi * R * L / ((R * 0.15) ^ 2 * 1.3)), 30, 70)
			for _ = 1, lumpCount do
				local r, f = StormInfo.randomPoint(storm, rng, 0.95)
				local width = rng:NextNumber(R * 0.10, R * 0.22)
				local puff = addPuff(
					"belly",
					r,
					f,
					base - 4 + rng:NextNumber(-6, 30),
					width,
					rng:NextNumber(14, 28) * ks,
					width * rng:NextNumber(0.8, 1.2),
					rng:NextNumber(shadeLow, shadeHigh)
				)
				puff.lump = true
			end
		end

		-- Towers: rings of puffs that get narrower and brighter toward the top (a supercell's tower turns with the storm)
		local topHeight = 0
		for _, tower in layout.towers do
			topHeight = math.max(topHeight, tower.height)
			local step = tower.height / math.max(tower.levels - 1, 1)
			local perLevel = if tower.levels <= 3 then 3 else 4

			for level = 0, tower.levels - 1 do
				local t = if tower.levels > 1 then level / (tower.levels - 1) else 0
				local height = base + 20 + t * tower.height
				local ring = tower.rad * (1.6 - 0.85 * t)
				local width = tower.rad * (2.4 - 1.0 * t)
				local thickness = math.min(step * 1.15, tower.rad * 1.6) + tower.rad * 0.25

				for i = 1, perLevel do
					local angle = (i / perLevel + level * 0.17) * math.pi * 2 + rng:NextNumber(-0.3, 0.3)
					local puff = addPuff(
						"tower",
						tower.r + math.sin(angle) * ring,
						tower.f + tower.lean * t + math.cos(angle) * ring,
						height + rng:NextNumber(-4, 4),
						width,
						thickness,
						width * rng:NextNumber(0.85, 1.1),
						62 + t * 56 + rng:NextNumber(-4, 4)
					)
					if axis then
						puff.rot = "tower"
					end
				end
			end

			if tower.dome then
				for _ = 1, 2 do
					local puff = addPuff(
						"tower",
						tower.r + rng:NextNumber(-0.12, 0.12) * tower.rad,
						tower.f + tower.lean + tower.rad * 0.5 + rng:NextNumber(-0.12, 0.12) * tower.rad,
						base + 20 + tower.height + 26,
						tower.rad * 0.55,
						tower.rad * 0.45,
						tower.rad * 0.55,
						128
					)
					if axis then
						puff.rot = "tower"
					end
				end
			end
		end

		-- Anvil: pale and flat, spreading out ahead of the towers
		local anvilHeight = base + 20 + topHeight * 0.95
		for _, a in layout.anvil do
			addPuff("anvil", a.r, a.f, anvilHeight + rng:NextNumber(-8, 8), a.w, rng:NextNumber(10, 16) * ks, a.w * rng:NextNumber(0.8, 1.1), rng:NextNumber(108, 128))
		end

		-- A supercell's rotation: a mesocyclone sagging underneath the updraft, then a wall cloud lowering from it
		if layout.wall and layout.wall.cloud and axis then
			local wall = layout.wall

			-- The meso: a ring of dark, rotating cloud under the updraft
			for i = 1, 7 do
				local angle = (i / 7 + rng:NextNumber(-0.05, 0.05)) * math.pi * 2
				local ring = R * 0.16 * efScale
				local width = math.min(rng:NextNumber(0.15, 0.22) * R * efScale, R * 0.55)
				local puff = addPuff(
					"meso",
					axis.r + math.cos(angle) * ring,
					axis.f + math.sin(angle) * ring,
					base - 8 + rng:NextNumber(-4, 4),
					width,
					rng:NextNumber(14, 20) * ks * math.sqrt(efScale),
					width * rng:NextNumber(0.8, 1.1),
					rng:NextNumber(44, 56)
				)
				puff.rot, puff.lower = "meso", 0.7
			end

			-- A collar of cloud joins the meso to the wall cloud, so the funnel never hangs from empty sky
			for i = 1, 4 do
				local angle = (i / 4 + rng:NextNumber(-0.06, 0.06)) * math.pi * 2
				local ring = R * 0.09 * efScale
				local width = math.min(rng:NextNumber(0.14, 0.2) * R * efScale, R * 0.5)
				local puff = addPuff(
					"wall",
					(axis.r + wall.r) / 2 + math.cos(angle) * ring,
					(axis.f + wall.f) / 2 + math.sin(angle) * ring,
					base - 22 + rng:NextNumber(-3, 3),
					width,
					rng:NextNumber(14, 20) * ks,
					width * rng:NextNumber(0.85, 1.1),
					rng:NextNumber(34, 46)
				)
				puff.rot, puff.lower = "wall", 0.75
			end

			-- The wall cloud: a rotating ring of puffs with one in the middle, hanging lowest of all
			for i = 0, 7 do
				local center = i == 0
				local angle = (i / 7 + rng:NextNumber(-0.04, 0.04)) * math.pi * 2
				local ring = if center then 0 else R * 0.06 * efScale
				local width = math.min(rng:NextNumber(26, 38) * k * (if center then 1.2 else 0.8) * efScale, 170)
				local puff = addPuff(
					"wall",
					wall.r + math.cos(angle) * ring,
					wall.f + math.sin(angle) * ring,
					base - 30 + rng:NextNumber(0, 8),
					width,
					rng:NextNumber(14, 20) * ks,
					width * rng:NextNumber(0.85, 1.1),
					rng:NextNumber(32, 44)
				)
				puff.rot, puff.lower = "wall", 1
			end
		end

		-- Shelf cloud: long horizontal puffs along the gust front
		for _, s in layout.shelf do
			addPuff("shelf", s.r, s.f, base - 8 + rng:NextNumber(0, 8), s.len, 15 * ks, s.len * 0.45, rng:NextNumber(74, 84), s.yaw)
		end

		-- Rain veils. Each one is a few nested ovals, so its edges fade out softly instead of ending in a hard line.
		-- total is how see-through the middle is, and each layer gets the same share of it.
		local function addVeil(r: number, f: number, dr: number, df: number, color: Color3, total: number, layers: number)
			local each = total ^ (1 / layers)
			for j = 1, layers do
				local factor = 1 - (j - 1) / layers * 0.55
				local part = newPart()
				part.Name = "RainShaft"
				part.Shape = Enum.PartType.Cylinder
				part.Material = Enum.Material.SmoothPlastic
				part.Color = color
				part.Transparency = 1
				part.Size = Vector3.new(shaftTop - SHAFT_BOTTOM, dr * factor, df * factor)
				table.insert(shafts, { part = part, r = r, f = f, dr = dr * factor, df = df * factor, base = each, soft = not severe })
			end
		end

		if severe then
			for _ = 1, 3 do
				local r, f = StormInfo.randomPoint(storm, rng, 0.7)
				local d = rng:NextNumber(36, 60) * k
				addVeil(r, f, d, d, Color3.fromRGB(150, 165, 185), 0.94, 1)
			end
			for _, c in layout.rain do
				addVeil(c.r, c.f, c.rad * 2 * 1.1, c.rad * 2 * 1.1, Color3.fromRGB(105, 118, 138), 0.9, 1)
				if c.heavy then
					addVeil(c.r, c.f, c.rad * 2 * 0.65, c.rad * 2 * 0.65, Color3.fromRGB(80, 92, 112), 0.8, 1)
				end
			end
		else
			-- Broad, oval curtains of steady rain spread across the whole blanket
			local veilCount = math.clamp(math.floor(math.pi * R * L / (R * R * 0.3)), 6, 16)
			for _ = 1, veilCount do
				local r, f = StormInfo.randomPoint(storm, rng, 0.8)
				local df = R * rng:NextNumber(0.4, 0.7)
				local dr = df * rng:NextNumber(1.2, 1.9)
				addVeil(r, f, dr, df, Color3.fromRGB(150, 165, 185), LIGHT_RAIN_TRANSPARENCY, 2)
			end
			-- Heavy rain cells: darker, denser veils with three soft layers
			for _, c in layout.rain do
				addVeil(c.r, c.f, c.rad * 2 * 1.25, c.rad * 2 * 1.1, Color3.fromRGB(105, 118, 138), HEAVY_RAIN_TRANSPARENCY, 3)
			end
		end

		for _, c in layout.hail do
			addVeil(c.r, c.f, c.rad * 2 * 0.7, c.rad * 2 * 0.7, Color3.fromRGB(208, 232, 226), 0.8, 1)
		end

		local parts = {}
		for _, puff in puffs do
			table.insert(parts, puff.part)
		end
		for _, shaft in shafts do
			table.insert(parts, shaft.part)
		end

		return {
			folder = folder,
			puffs = puffs,
			shafts = shafts,
			parts = parts,
			frames = table.create(#parts),
			base = base,
			shaftTop = shaftTop,
			severe = severe,
			invStretch = 1 / math.max(storm.stretch, 1),
			axis = axis,
			wall = layout.wall,
			phi = { tower = 0, meso = 0, wall = 0 }, -- how far each turning part has turned so far
			center = nil,
			shown = false,
			lastIntensity = -1,
			lastRotation = -1,
		}
	end

	-- Moves and recolors one storm's cloud
	local function update(entry, storm, dt: number)
		local intensity = storm.intensity
		local puffs, shafts, frames = entry.puffs, entry.shafts, entry.frames
		local base, shaftTop = entry.base, entry.shaftTop

		-- Glide toward the storm's published position (it updates 10 times a second)
		local target = Vector3.new(storm.center.X, 0, storm.center.Z)
		entry.center = if entry.center then entry.center:Lerp(target, math.min(dt * 3, 1)) else target

		-- The whole cloud faces the way the storm is travelling
		local yaw = math.atan2(-storm.direction.X, -storm.direction.Z)
		local stormFrame = CFrame.new(entry.center) * CFrame.Angles(0, yaw, 0)

		local time = os.clock()
		local growth = intensity ^ 0.6
		local spread = 0.4 + 0.6 * growth
		local heightScale = 0.3 + 0.7 * growth
		local sizeScale = 0.2 + 0.8 * growth
		local thickScale = 0.3 + 0.7 * growth
		local anvilGrowth = math.clamp((intensity - 0.5) / 0.5, 0, 1)

		-- A supercell's stages: the storm turns, a meso builds under it, the wall cloud lowers and spins up
		local rotation = storm.rotation or 0
		local tornadoStrength = storm.tornadoStrength or 0
		local mesoAmount = math.clamp((intensity - 0.35) / 0.4, 0, 1)
		local wallGrowth = math.max(math.clamp((intensity - 0.4) / 0.4, 0, 1), rotation)
		local dropHeight = StormInfo.wallDropHeight(storm)
		local phi = entry.phi
		if entry.axis then
			phi.tower += dt * (SPIN_TOWER.base + SPIN_TOWER.meso * mesoAmount + SPIN_TOWER.rot * rotation)
			phi.meso += dt * (SPIN_MESO.base + SPIN_MESO.meso * mesoAmount + SPIN_MESO.rot * rotation)
			phi.wall += dt * (SPIN_WALL.base + SPIN_WALL.rot * rotation + SPIN_WALL.tornado * tornadoStrength)
		end

		-- Showers start as a compact patch and stretch into a long blanket as they form
		local rs, fs, elongX = spread, spread, 1
		if not entry.severe then
			local e = smooth((growth - 0.15) / 0.85)
			rs = spread * (entry.invStretch + (1 - entry.invStretch) * e)
			elongX = 1 + (math.min(storm.stretch, 2.2) - 1) * e
		end

		local changed = false
		if math.abs(intensity - entry.lastIntensity) > 0.001 or math.abs(rotation - entry.lastRotation) > 0.005 then
			changed = true
			entry.lastIntensity = intensity
			entry.lastRotation = rotation
		end

		for index, puff in puffs do
			local height = base + (puff.h - base) * heightScale + math.sin(time * 0.3 + puff.phase) * 2.5
			if puff.lower > 0 then
				height -= dropHeight * puff.lower
			end

			-- Turning parts swing around their axis (counterclockwise, the way real storms rotate)
			local pr, pf, pyaw = puff.r, puff.f, puff.yaw
			if puff.rot then
				local angle, cr, cf
				if puff.rot == "wall" then
					angle, cr, cf = phi.wall, entry.wall.r, entry.wall.f
				elseif puff.rot == "meso" then
					angle, cr, cf = phi.meso, entry.axis.r, entry.axis.f
				elseif puff.rot == "belly" then
					angle, cr, cf = phi.meso * 0.5 * puff.swirl, entry.axis.r, entry.axis.f
				else
					angle, cr, cf = phi.tower, entry.axis.r, entry.axis.f
				end

				local c, s = math.cos(angle), math.sin(angle)
				local dr, df = pr - cr, pf - cf
				pr = cr + dr * c - df * s
				pf = cf + dr * s + df * c
				pyaw += angle
			end

			frames[index] = stormFrame * CFrame.new(pr * rs, height, -pf * fs) * CFrame.Angles(0, pyaw, 0)

			if changed then
				if puff.deck then
					puff.part.Size = Vector3.new(math.max(puff.size.X * rs, 1), puff.size.Y * thickScale, math.max(puff.size.Z * fs, 1))
				else
					local scale = sizeScale
					if puff.group == "anvil" then
						scale *= math.max(anvilGrowth, 0.02)
					elseif puff.group == "wall" then
						scale *= math.max(wallGrowth, 0.02)
					elseif puff.group == "meso" then
						scale *= math.max(mesoAmount, 0.02)
					end
					local size = puff.size * scale
					if puff.lump then
						size = Vector3.new(size.X * elongX, size.Y, size.Z)
					end
					puff.part.Size = size
				end
			end

			-- Color: lighter while forming, darker at full strength, brightened by lightning
			if puff.flash > 0.01 then
				puff.flash = math.max(puff.flash - dt * 3.5, 0)
				local tone = puff.color:Lerp(TONE_FORMING, (1 - intensity) * 0.7)
				puff.part.Color = tone:Lerp(FLASH_COLOR, puff.flash)

				local glowing = puff.flash > 0.5
				if glowing ~= puff.lit then
					puff.lit = glowing
					puff.part.Material = if glowing then Enum.Material.Neon else Enum.Material.SmoothPlastic
				end
			elseif changed or puff.lit then
				puff.lit = false
				puff.part.Material = Enum.Material.SmoothPlastic
				puff.part.Color = puff.color:Lerp(TONE_FORMING, (1 - intensity) * 0.7)
			end
		end

		-- Rain veils fade in as the storm builds (and, on showers, stretch with the blanket)
		local fade = math.clamp((intensity - 0.3) / 0.4, 0, 1)
		for index, shaft in shafts do
			frames[#puffs + index] = stormFrame
				* CFrame.new(shaft.r * rs, (shaftTop + SHAFT_BOTTOM) / 2, -shaft.f * fs)
				* CFrame.Angles(0, 0, math.pi / 2)

			if shaft.soft and changed then
				shaft.part.Size = Vector3.new(shaftTop - SHAFT_BOTTOM, math.max(shaft.dr * rs, 1), math.max(shaft.df * fs, 1))
			end
			shaft.part.Transparency = 1 - (1 - shaft.base) * fade
		end

		workspace:BulkMoveTo(entry.parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
	end

	-- A lightning strike lights up the puffs near it, in whichever storm they belong to
	task.spawn(function()
		local strikeEvent = ReplicatedStorage:WaitForChild("LightningStrike")
		strikeEvent.OnClientEvent:Connect(function(ground: Vector3)
			for _, entry in entries do
				if entry.shown then
					for _, puff in entry.puffs do
						if not puff.noFlash then
							local position = puff.part.Position
							local distance = Vector2.new(position.X - ground.X, position.Z - ground.Z).Magnitude
							local strength = math.clamp(1 - distance / 160, 0, 1)
							puff.flash = math.max(puff.flash, strength, 0.2)
						end
					end
				end
			end
		end)
	end)

	RunService.RenderStepped:Connect(function(dt)
		local cameraPosition = workspace.CurrentCamera.CFrame.Position
		local seen = {}

		for _, storm in StormInfo.list() do
			seen[storm.id] = true

			local entry = entries[storm.id]
			if not entry then
				entry = build(storm)
				entries[storm.id] = entry
			end

			local reach = storm.radius * math.max(storm.stretch, 1) + CULL_DISTANCE
			local near = Vector2.new(cameraPosition.X - storm.center.X, cameraPosition.Z - storm.center.Z).Magnitude < reach
			local visible = storm.intensity > 0.02 and near

			if visible ~= entry.shown then
				entry.shown = visible
				entry.folder.Parent = if visible then workspace else nil
			end

			if visible then
				update(entry, storm, dt)
			else
				entry.center = nil
			end
		end

		-- Clouds of storms that no longer exist
		for id, entry in entries do
			if not seen[id] then
				entry.folder:Destroy()
				entries[id] = nil
			end
		end
	end)
end

return StormCloud