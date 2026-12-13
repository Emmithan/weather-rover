local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Climate = require(Shared:WaitForChild("Climate"))
local GlobalWind = require(Shared:WaitForChild("GlobalWind"))
local Sky = require(Shared:WaitForChild("Sky"))
local Layout = require(script.Parent.Layout)

local SkyClouds = {}

local DENSITY = 1 -- scales how many clouds exist (lower it for weaker devices)
local UPDATE_RATE = 20 -- cloud moves per second
local REGIME_EVERY = 0.5 -- seconds between re-reading the weather around you
local CHANGE_RATE = 0.35 -- how fast the sky changes as the weather does (higher = faster)
local WIND_SCALE = 0.35 -- studs per second of cloud drift for each m/s of wind
local REACH = 2200 -- studs between the nine places the sky is sampled

local TONE_COLORS = {
	fair = Color3.fromRGB(120, 220, 150),
	change = Color3.fromRGB(255, 210, 70),
	watch = Color3.fromRGB(255, 150, 50),
	danger = Color3.fromRGB(255, 80, 70),
}

-- Each layer: y is the height of its base, span is the size of the repeating field around you, count is how many
-- cloud units it holds, trans is how see-through its clouds are at full strength, windAt is the height (meters) whose wind carries it
local LAYERS = {
	{ key = "cirrus", kind = "cirrus", y = 680, span = 6400, count = 26, trans = 0.8, color = Color3.fromRGB(244, 247, 252), windAt = 6600, align = true },
	{ key = "altocumulus", kind = "alto", y = 450, span = 3800, count = 28, trans = 0.3, color = Color3.fromRGB(232, 236, 242), windAt = 4100, align = true },
	{ key = "stratus", kind = "stratus", y = 170, span = 3200, count = 26, trans = 0.35, color = Color3.fromRGB(176, 182, 192), windAt = 1300 },
	{ key = "stratocumulus", kind = "stcu", y = 200, span = 3400, count = 18, trans = 0.18, color = Color3.fromRGB(200, 205, 214), windAt = 1800 },
	{ key = "humilis", kind = "humilis", y = 240, span = 3400, count = 34, trans = 0.05, color = Color3.fromRGB(252, 252, 255), windAt = 2200 },
	{ key = "congestus", kind = "congestus", y = 235, span = 3800, count = 16, trans = 0.05, color = Color3.fromRGB(250, 250, 253), windAt = 2400 },
	{ key = "towering", kind = "tower", y = 232, span = 4400, count = 10, trans = 0.04, color = Color3.fromRGB(246, 247, 252), windAt = 2600 },
}

-- What one cloud is made of: a list of puffs. ox/oy/oz are offsets from the cloud's base, sx/sy/sz are sizes,
-- and shade is how lit it is (1 = bright, lower = a darker underside).
local function puff(ox: number, oy: number, oz: number, sx: number, sy: number, sz: number, shade: number)
	return { ox = ox, oy = oy, oz = oz, sx = sx, sy = sy, sz = sz, shade = shade }
end

local BUILD = {
	cirrus = function(rng: Random)
		local subs = {}
		for _ = 1, 2 do
			subs[#subs + 1] = puff(rng:NextNumber(-120, 120), rng:NextNumber(-6, 6), rng:NextNumber(-60, 60), rng:NextNumber(500, 900), 3, rng:NextNumber(35, 70), 1)
		end
		return subs
	end,
	alto = function(rng: Random)
		local subs = {}
		for gx = -1, 1 do
			for gz = 0, 1 do
				subs[#subs + 1] = puff(gx * 60 + rng:NextNumber(-12, 12), 0, gz * 55 - 27 + rng:NextNumber(-10, 10), rng:NextNumber(34, 50), 11, rng:NextNumber(26, 40), 0.9)
			end
		end
		return subs
	end,
	stratus = function(rng: Random)
		return { puff(0, 0, 0, rng:NextNumber(520, 760), 16, rng:NextNumber(420, 620), 0.7) }
	end,
	stcu = function(rng: Random)
		local subs = {}
		for _ = 1, 4 do
			subs[#subs + 1] = puff(rng:NextNumber(-160, 160), 0, rng:NextNumber(-160, 160), rng:NextNumber(150, 220), 30, rng:NextNumber(120, 170), 0.75)
		end
		return subs
	end,
	humilis = function(rng: Random)
		local subs = {}
		local w = rng:NextNumber(55, 85)
		for i = 1, 3 do
			local s = if i == 1 then w else w * rng:NextNumber(0.5, 0.75)
			local jx, jz = if i == 1 then 0 else rng:NextNumber(-0.6, 0.6) * w, if i == 1 then 0 else rng:NextNumber(-0.6, 0.6) * w
			subs[#subs + 1] = puff(jx, s * 0.25, jz, s, s * 0.5, s * rng:NextNumber(0.8, 1), 0.85)
		end
		return subs
	end,
	congestus = function(rng: Random)
		local subs = {}
		local w, height = rng:NextNumber(90, 130), rng:NextNumber(100, 140)
		for i = 0, 4 do
			local t = i / 4
			local s = w * (1 - 0.35 * t)
			subs[#subs + 1] = puff(rng:NextNumber(-0.15, 0.15) * w, s * 0.4 + t * height, rng:NextNumber(-0.15, 0.15) * w, s, s * 0.8, s, 0.55 + 0.45 * t)
		end
		return subs
	end,
	tower = function(rng: Random)
		local subs = {}
		local w, height = rng:NextNumber(120, 170), rng:NextNumber(260, 340)
		for i = 0, 6 do
			local t = i / 6
			local s = w * (1 - 0.45 * t)
			subs[#subs + 1] = puff(rng:NextNumber(-0.18, 0.18) * w, s * 0.35 + t * height, rng:NextNumber(-0.18, 0.18) * w, s, s * 0.85, s, 0.45 + 0.55 * t)
		end
		subs[#subs + 1] = puff(0, height + w * 0.45, 0, w * 1.8, w * 0.22, w * 1.5, 1) -- the flat cap
		return subs
	end,
}

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

local function bump(clock: number, center: number, halfWidth: number): number
	local d = math.abs((clock - center + 12) % 24 - 12)
	return smooth(1 - d / halfWidth)
end

-- The color of a puff: bright by day, dark at night, warm at sunrise and sunset, and shaded underneath
local NIGHT = Color3.fromRGB(34, 42, 62)
local WARM = Color3.fromRGB(255, 176, 120)
local DARK = Color3.fromRGB(70, 78, 96)

local function tone(base: Color3, shade: number, sun: number, warm: number): Color3
	local c = NIGHT:Lerp(base, math.clamp(sun * 1.4 + 0.12, 0, 1))
	c = c:Lerp(WARM, warm * 0.5)
	return c:Lerp(DARK, (1 - shade) * 0.8)
end

local function newPart(folder: Folder): Part
	local part = Instance.new("Part")
	part.Name = "SkyPuff"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Transparency = 1
	part.Size = Vector3.one
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Parent = part
	part.Parent = folder
	return part
end

function SkyClouds.start()
	local player = Players.LocalPlayer
	local camera = workspace.CurrentCamera
	local terrain = workspace.Terrain

	local folder = Instance.new("Folder")
	folder.Name = "SkyClouds"
	folder.Parent = workspace

	-- The overcast deck is Roblox's own cloud layer, which has no visible edge
	local deck = terrain:FindFirstChildOfClass("Clouds") or Instance.new("Clouds")
	deck.Enabled = true
	deck.Cover = 0
	deck.Density = 0.5
	deck.Parent = terrain

	-- The nine places the sky is sampled around you
	local samples = {}
	for i = 1, 9 do
		local cur, tar = {}, {}
		for _, key in Sky.GENERA do
			cur[key], tar[key] = 0, 0
		end
		samples[i] = { cur = cur, tar = tar }
	end
	local originX, originZ = camera.CFrame.Position.X, camera.CFrame.Position.Z

	local function coverAt(key: string, x: number, z: number): number
		local gx = math.clamp((x - originX) / REACH, -1, 1) + 1
		local gz = math.clamp((z - originZ) / REACH, -1, 1) + 1
		local ix, iz = math.min(math.floor(gx), 1), math.min(math.floor(gz), 1)
		local fx, fz = gx - ix, gz - iz
		local a = samples[iz * 3 + ix + 1].cur[key]
		local b = samples[iz * 3 + ix + 2].cur[key]
		local c = samples[(iz + 1) * 3 + ix + 1].cur[key]
		local d = samples[(iz + 1) * 3 + ix + 2].cur[key]
		return (a + (b - a) * fx) * (1 - fz) + (c + (d - c) * fx) * fz
	end

	-- Build every cloud once
	local units = {}
	for layerIndex, L in LAYERS do
		L.off = Vector3.zero
		L.yaw = 0
		L.seed = layerIndex * 7.7
		local rng = Random.new(layerIndex * 1013)
		for _ = 1, math.max(math.floor(L.count * DENSITY), 1) do
			local subs = BUILD[L.kind](rng)
			local unit = {
				layer = L,
				bx = rng:NextNumber(0, L.span),
				bz = rng:NextNumber(0, L.span),
				phase = rng:NextNumber(0, math.pi * 2),
				yaw = rng:NextNumber(0, math.pi * 2),
				jitter = rng:NextNumber(-0.25, 0.25),
				subs = {},
				p = 0,
				lastP = -1,
				shown = false,
			}
			local cluster = math.clamp(0.5 + 1.3 * math.noise(unit.bx / 1100 + 0.37, unit.bz / 1100 + 0.71, L.seed), 0, 1)
			unit.h = 0.55 * cluster + 0.45 * rng:NextNumber()
			for _, s in subs do
				s.part = newPart(folder)
				table.insert(unit.subs, s)
			end
			table.insert(units, unit)
		end
	end

	-- A label that appears when you look up
	local gui = Instance.new("ScreenGui")
	gui.Name = "SkyHint"
	gui.ResetOnSpawn = false
	gui.Parent = player:WaitForChild("PlayerGui")
	local root = Layout.root(gui)
	local chip = Instance.new("Frame")
	chip.AnchorPoint = Vector2.new(1, 1)
	chip.Position = UDim2.new(0.5, -166, 1, -14)
	chip.Size = UDim2.fromOffset(340, 56)
	chip.BackgroundColor3 = Color3.fromRGB(15, 20, 28)
	chip.BackgroundTransparency = 1
	chip.BorderSizePixel = 0
	chip.Parent = root
	Instance.new("UICorner", chip).CornerRadius = UDim.new(0, 8)

	local nameLabel = Instance.new("TextLabel")
	nameLabel.BackgroundTransparency = 1
	nameLabel.Position = UDim2.fromOffset(12, 5)
	nameLabel.Size = UDim2.new(1, -24, 0, 16)
	nameLabel.Font = Enum.Font.GothamBold
	nameLabel.TextSize = 13
	nameLabel.TextXAlignment = Enum.TextXAlignment.Left
	nameLabel.TextTransparency = 1
	nameLabel.Parent = chip

	local textLabel = Instance.new("TextLabel")
	textLabel.BackgroundTransparency = 1
	textLabel.Position = UDim2.fromOffset(12, 22)
	textLabel.Size = UDim2.new(1, -24, 0, 30)
	textLabel.Font = Enum.Font.Gotham
	textLabel.TextSize = 11
	textLabel.TextColor3 = Color3.fromRGB(205, 212, 222)
	textLabel.TextWrapped = true
	textLabel.TextXAlignment = Enum.TextXAlignment.Left
	textLabel.TextYAlignment = Enum.TextYAlignment.Top
	textLabel.TextTransparency = 1
	textLabel.Parent = chip

	local hintKey = nil
	local visibility = 0

	local sun, warm = 1, 0

	-- Re-reads the weather around you and eases the sky toward it
	local function sample()
		local position = camera.CFrame.Position
		originX, originZ = position.X, position.Z
		local t, clock = Climate.time(), Lighting.ClockTime
		sun = math.clamp(math.sin((clock - 6) / 12 * math.pi), 0, 1)
		warm = math.max(bump(clock, 6.2, 1.6), bump(clock, 17.8, 1.6))

		local force = ReplicatedStorage:GetAttribute("SkyForce") -- a testing helper, e.g. "towering"
		for iz = -1, 1 do
			for ix = -1, 1 do
				local s = samples[(iz + 1) * 3 + ix + 2]
				local r
				if type(force) == "string" and s.tar[force] ~= nil then
					r = {}
					for _, key in Sky.GENERA do
						r[key] = if key == force then 1 else 0
					end
				else
					r = Sky.regimeAt(position.X + ix * REACH, position.Z + iz * REACH, t, clock)
				end
				for _, key in Sky.GENERA do
					s.tar[key] = r[key]
				end
			end
		end

		-- The overcast deck follows the thin and sheet-like clouds overhead
		local c = samples[5].cur
		local overcast = math.max(c.cirrostratus * 0.55, c.altostratus, c.stratus * 0.4)
		deck.Cover = 0.12 + 0.8 * overcast
		deck.Density = 0.25 + 0.65 * overcast
		deck.Color = Color3.fromRGB(235, 238, 244):Lerp(Color3.fromRGB(120, 126, 138), overcast * 0.7):Lerp(NIGHT, 1 - math.clamp(sun * 1.4 + 0.12, 0, 1))

		hintKey = Sky.dominant(c)

		-- Recolor the clouds that are showing
		for _, u in units do
			if u.shown then
				for _, s in u.subs do
					s.part.Color = tone(u.layer.color, s.shade, sun, warm)
				end
			end
		end
	end

	local sampleTimer, moveTimer = REGIME_EVERY, 0
	local parts, frames = {}, {}

	RunService.RenderStepped:Connect(function(dt)
		local position = camera.CFrame.Position

		sampleTimer += dt
		if sampleTimer >= REGIME_EVERY then
			sampleTimer = 0
			local ok, err = pcall(sample)
			if not ok then
				warn("[SkyClouds] " .. tostring(err))
			end
		end

		-- Ease each sample toward its target
		local k = math.min(dt * CHANGE_RATE, 1)
		for _, s in samples do
			for _, key in Sky.GENERA do
				s.cur[key] += (s.tar[key] - s.cur[key]) * k
			end
		end

		-- Each layer drifts with the wind at its own height
		for _, L in LAYERS do
			local east, north = GlobalWind.profile(L.windAt)
			L.off += Vector3.new(east, 0, -north) * WIND_SCALE * dt
			if L.align then
				L.yaw = math.atan2(north, east)
			end
		end

		-- The hint label
		local looking = camera.CFrame.LookVector.Y > 0.3 and hintKey ~= nil
		visibility += ((if looking then 1 else 0) - visibility) * math.min(dt * 4, 1)
		local guide = hintKey and Sky.GUIDE[hintKey]
		if guide then
			nameLabel.Text = guide.name
			nameLabel.TextColor3 = TONE_COLORS[guide.tone]
			textLabel.Text = guide.text
		end
		chip.BackgroundTransparency = 1 - 0.8 * visibility
		nameLabel.TextTransparency = 1 - visibility
		textLabel.TextTransparency = 1 - visibility

		-- Move the clouds
		moveTimer += dt
		if moveTimer < 1 / UPDATE_RATE then
			return
		end
		local step = moveTimer
		moveTimer = 0
		local t = os.clock()
		local n = 0
		table.clear(parts)
		table.clear(frames)

		for _, u in units do
			local L = u.layer
			local half = L.span / 2
			local wx = (u.bx + L.off.X - position.X + half) % L.span - half
			local wz = (u.bz + L.off.Z - position.Z + half) % L.span - half
			local x, z = position.X + wx, position.Z + wz

			-- Fade near the edge of the field, so clouds never pop in or out
			local edge = 1 - smooth((math.max(math.abs(wx), math.abs(wz)) / half - 0.65) / 0.35)

			-- Clouds slowly form and dissolve on their own
			local h = u.h + 0.07 * math.sin(t * 0.02 + u.phase)
			local p = smooth((coverAt(L.key, x, z) * 1.15 - h) / 0.2) * edge
			u.p = p

			if p > 0.02 then
				local scale = 0.3 + 0.7 * p
				local fade = 1 - (1 - L.trans) * p
				local yaw = if L.align then L.yaw + u.jitter else u.yaw
				local base = CFrame.new(x, L.y, z) * CFrame.Angles(0, yaw, 0)

				local changed = math.abs(p - u.lastP) > 0.01 or not u.shown
				for _, s in u.subs do
					if changed then
						s.part.Size = Vector3.new(s.sx * scale, s.sy * scale, s.sz * scale)
						s.part.Transparency = fade
					end
					if not u.shown then
						s.part.Color = tone(L.color, s.shade, sun, warm)
					end
					n += 1
					parts[n] = s.part
					frames[n] = base * CFrame.new(s.ox * scale, s.oy * scale, s.oz * scale)
				end
				if changed then
					u.lastP = p
				end
				u.shown = true
			elseif u.shown then
				u.shown, u.lastP = false, -1
				for _, s in u.subs do
					s.part.Transparency = 1
				end
			end
		end

		if n > 0 then
			workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
		end
	end)
end

return SkyClouds