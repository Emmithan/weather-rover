local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local EFScale = require(ReplicatedStorage.Shared.EFScale)
local Storm = require(script.Parent.Storm)

local DamagePaths = {}

local STEP = 9 -- studs of travel between marks
local TICK = 0.25
local MIN_STRENGTH = 0.5 -- the funnel has to be this far formed to leave a mark
local SWATH = 1.5 -- scar half-width, as a multiple of the funnel's radius
local SWATH_PAD = 6 -- ...plus this many studs
local MAX_PARTS = 700 -- the oldest marks vanish first when there are more than this
local LIFETIME = 240 -- seconds a mark lasts (scaled up for stronger tornadoes)
local FADE_TIME = 18 -- seconds a mark takes to fade out at the end
local FADE_LEVELS = { 0.3, 0.6, 0.85 }

-- The path tracks the minimap draws and surveyors follow
local TRACK_STEP = 30 -- studs between points along a track
local MAX_TRACKS = 6 -- the oldest path is dropped when there are more
local MAX_TRACK_POINTS = 60 -- longest a path can be, in points
local STALE_AFTER = 25 -- seconds without the tornado before an unfinished track is closed anyway
local PUBLISH_EVERY = 1 -- how often changes are shared with the players

local folder: Folder
local entries = {}

-- Every tornado path on the map: { id, sid, ef, mph, half, pts, live, rated, expires, lastSeen }
DamagePaths.tracks = {}
local tracks = DamagePaths.tracks
local nextTrackId = 1
local trackDirty = true
local lastPublish = 0

local function publishTracks()
	local out = table.create(#tracks)
	for _, t in tracks do
		table.insert(out, {
			id = t.id,
			sid = t.sid,
			w = math.floor(t.half + 0.5),
			p = t.pts,
			live = if t.live then true else nil,
			ef = if t.rated then t.ef else nil, -- the rating stays secret until the tornado has lifted
			ex = if t.expires then math.floor(t.expires * 10 + 0.5) / 10 else nil,
		})
	end
	ReplicatedStorage:SetAttribute("DamageTracks", HttpService:JSONEncode(out))
end

function DamagePaths.clear()
	for _, entry in entries do
		entry.part:Destroy()
	end
	table.clear(entries)
	table.clear(tracks)
	trackDirty = true
end

-- A finished tornado's path is rated and starts its countdown to disappearing
local function finalize(t, s)
	if not t.live then
		return
	end
	t.live = false
	t.rated = true

	if s then
		t.ef = math.clamp(math.floor(s.ef or t.ef), 0, 5)
		t.mph = s.peakMph or t.mph

		-- Close the line at the point where the tornado lifted
		local n = #t.pts
		if s.rotPos and n >= 2 and #t.pts // 2 < MAX_TRACK_POINTS then
			local x, z = math.floor(s.rotPos.X + 0.5), math.floor(s.rotPos.Z + 0.5)
			local dx, dz = x - t.pts[n - 1], z - t.pts[n]
			if dx * dx + dz * dz >= 64 then
				table.insert(t.pts, x)
				table.insert(t.pts, z)
			end
		end
	end

	local ef = EFScale.get(t.ef)
	t.expires = workspace:GetServerTimeNow() + LIFETIME * (0.6 + 0.8 * ef.power) * 0.9
	trackDirty = true
	print(string.format("[DamagePaths] EF%d path closed: %d points", t.ef, #t.pts // 2))
end

function DamagePaths.start()
	folder = Instance.new("Folder")
	folder.Name = "DamagePaths"
	folder.Parent = workspace

	local rng = Random.new()

	-- Only the terrain counts as ground
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Include
	rayParams.FilterDescendantsInstances = { workspace.Terrain }

	local function ground(x: number, z: number): RaycastResult?
		local hit = workspace:Raycast(Vector3.new(x, 500, z), Vector3.new(0, -700, 0), rayParams)
		if hit and hit.Normal.Y > 0.6 then
			return hit
		end
		return nil
	end

	local function add(part: Part, life: number)
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Parent = folder
		table.insert(entries, { part = part, dieAt = os.clock() + life * rng:NextNumber(0.85, 1.15), stage = 0 })

		while #entries > MAX_PARTS do
			table.remove(entries, 1).part:Destroy()
		end
	end

	-- The color of scarred ground, matched to what was there before
	local function scarColor(material: Enum.Material): Color3
		local d = rng:NextInteger(-10, 10)
		local r, g, b = 78, 60, 44
		if material == Enum.Material.Sand or material == Enum.Material.Salt or material == Enum.Material.Sandstone then
			r, g, b = 150, 126, 92
		elseif material == Enum.Material.Snow then
			r, g, b = 120, 112, 104
		elseif material == Enum.Material.Rock or material == Enum.Material.Slate or material == Enum.Material.Limestone then
			r, g, b = 104, 98, 92
		end
		return Color3.fromRGB(r + d, g + d, b + d)
	end

	-- Marks one stretch of the path
	local function stamp(center: Vector3, forward: Vector3, ef, rating: number)
		local halfWidth = ef.radius * SWATH + SWATH_PAD
		local side = Vector3.new(-forward.Z, 0, forward.X)
		local life = LIFETIME * (0.6 + 0.8 * ef.power)

		for _ = 1, math.ceil(halfWidth * 2 / 9) do
			-- Most marks near the middle of the path, fewer at the edges
			local across = (rng:NextNumber() + rng:NextNumber() - 1) * halfWidth
			local along = rng:NextNumber(-STEP / 2, STEP / 2) * 1.2
			local x = center.X + side.X * across + forward.X * along
			local z = center.Z + side.Z * across + forward.Z * along

			local hit = ground(x, z)
			if hit then
				local diameter = rng:NextNumber(5, 11) * (1 - 0.35 * math.abs(across) / halfWidth)
				local up = hit.Normal
				local reference = if math.abs(up.Y) > 0.98 then Vector3.xAxis else Vector3.yAxis
				local frame = CFrame.fromMatrix(hit.Position + up * rng:NextNumber(0.06, 0.2), reference:Cross(up).Unit, up)

				local scar = Instance.new("Part")
				scar.Name = "Scar"
				scar.Shape = Enum.PartType.Cylinder
				scar.Material = Enum.Material.Ground
				scar.Color = scarColor(hit.Material)
				scar.Size = Vector3.new(0.3, diameter, diameter)
				scar.CFrame = frame * CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0) * CFrame.Angles(0, 0, math.pi / 2)
				add(scar, life)
			end
		end

		-- Rubble: planks and chips scattered through (and just beyond) the path
		for _ = 1, rating + 1 do
			local across = rng:NextNumber(-1, 1) * halfWidth * 1.15
			local along = rng:NextNumber(-STEP / 2, STEP / 2)
			local hit = ground(center.X + side.X * across + forward.X * along, center.Z + side.Z * across + forward.Z * along)
			if hit then
				local piece = Instance.new("Part")
				piece.Name = "Rubble"
				piece.Size = Vector3.new(rng:NextNumber(1.2, 3.6), rng:NextNumber(0.4, 1), rng:NextNumber(0.8, 4.5))
				piece.Material = if rng:NextNumber() < 0.6 then Enum.Material.Wood else Enum.Material.Slate
				piece.Color = Color3.fromRGB(rng:NextInteger(70, 115), rng:NextInteger(54, 88), rng:NextInteger(38, 66))
				piece.CFrame = CFrame.new(hit.Position + hit.Normal * 0.25)
					* CFrame.Angles(rng:NextNumber(-0.5, 0.5), rng:NextNumber(0, math.pi * 2), rng:NextNumber(-0.5, 0.5))
				add(piece, life)
			end
		end
	end

	-- The track for a tornado: started the first time it's on the ground, then extended as it travels
	local function trackFor(s)
		for _, t in tracks do
			if t.live and t.sid == s.id then
				return t
			end
		end

		local ef = EFScale.get(s.ef)
		local t = {
			id = nextTrackId,
			sid = s.id,
			ef = math.clamp(math.floor(s.ef or 0), 0, 5),
			mph = s.peakMph,
			half = ef.radius * SWATH + SWATH_PAD,
			pts = {},
			live = true,
			rated = false,
			expires = nil,
			lastSeen = os.clock(),
		}
		nextTrackId += 1
		table.insert(tracks, t)
		while #tracks > MAX_TRACKS do
			table.remove(tracks, 1)
		end
		trackDirty = true
		return t
	end

	local function extend(t, x: number, z: number)
		local n = #t.pts
		if n >= MAX_TRACK_POINTS * 2 then
			return
		end

		local rx, rz = math.floor(x + 0.5), math.floor(z + 0.5)
		if n > 0 then
			local dx, dz = rx - t.pts[n - 1], rz - t.pts[n]
			if dx * dx + dz * dz < TRACK_STEP * TRACK_STEP then
				return
			end
		end
		table.insert(t.pts, rx)
		table.insert(t.pts, rz)
		trackDirty = true
	end

	-- A tornado that lifts is rated, and its path is finished
	Storm.Rated.Event:Connect(function(s)
		for _, t in tracks do
			if t.live and t.sid == s.id then
				finalize(t, s)
			end
		end
	end)

	publishTracks()

	local last: Vector3? = nil
	local lastId = 0

	task.spawn(function()
		while true do
			task.wait(TICK)
			local now = os.clock()

			-- Mark the ground while a tornado is on it
			local s = Storm.tornadoStorm()
			if s and s.tornadoStrength >= MIN_STRENGTH then
				local position = Vector3.new(s.rotPos.X, 0, s.rotPos.Z)
				if lastId ~= s.id then
					last, lastId = nil, s.id
				end

				-- The line for the minimap
				local track = trackFor(s)
				track.lastSeen = now
				extend(track, position.X, position.Z)

				-- The scars and rubble on the ground
				if last then
					local distance = (position - last).Magnitude
					if distance >= STEP then
						local forward = (position - last).Unit
						local ef = EFScale.get(s.ef)
						local steps = math.min(math.floor(distance / STEP), 6)
						for i = 1, steps do
							stamp(last:Lerp(position, i / steps), forward, ef, math.clamp(math.floor(s.ef or 0), 0, 5))
						end
						last = position
					end
				else
					last = position
				end
			else
				last = nil
			end

			-- Marks fade out at the end of their lives
			for index = #entries, 1, -1 do
				local entry = entries[index]
				local remaining = entry.dieAt - now
				if remaining <= 0 then
					entry.part:Destroy()
					table.remove(entries, index)
				elseif remaining <= FADE_TIME then
					local stage = math.clamp(math.floor((1 - remaining / FADE_TIME) * 3) + 1, 1, 3)
					if stage ~= entry.stage then
						entry.stage = stage
						entry.part.Transparency = FADE_LEVELS[stage]
					end
				end
			end

			-- Paths: close any that were left unfinished, drop the ones that have run out, and share changes
			local serverNow = workspace:GetServerTimeNow()
			for index = #tracks, 1, -1 do
				local t = tracks[index]
				if t.live and now - t.lastSeen > STALE_AFTER then
					finalize(t, nil)
				end
				if t.expires and serverNow >= t.expires then
					table.remove(tracks, index)
					trackDirty = true
				end
			end

			if trackDirty and now - lastPublish >= PUBLISH_EVERY then
				trackDirty = false
				lastPublish = now
				publishTracks()
			end
		end
	end)
end

return DamagePaths