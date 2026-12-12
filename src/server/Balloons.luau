local Debris = game:GetService("Debris")
local HttpService = game:GetService("HttpService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Sounding = require(ReplicatedStorage.Shared.Sounding)
local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local Stations = require(script.Parent.Stations)
local Storm = require(script.Parent.Storm)

local Balloons = {}

-- Flight
local INFLATE = 3 -- seconds spent filling at the launch point
local SAMPLE_EVERY = 0.2 -- seconds between measurements of the wind it's drifting in
local DRIFT = 0.22 -- how far a balloon drifts for each mph of wind, per second (studs)
local MAX_AGE = 150 -- a balloon that hasn't burst by now is brought down
local MAX_FLIGHTS = 12 -- balloons in the air at once, across all players
local MAX_FIELD_PER_PLAYER = 3 -- field balloons one player can have up at once
local START_SIZE = 6
local END_SIZE = 13 -- balloons expand as they rise

Balloons.MAX_FIELD = MAX_FIELD_PER_PLAYER

-- Hazards (an armored balloon shrugs off hail and lightning, but not a tornado)
local TORNADO_KILL = 75 -- a tornado this close (studs) destroys a balloon
local HAIL_POP = 0.45 -- a balloon is shredded in a hail core this strong...
local HAIL_MIN_HEIGHT = 140 -- ...once it's this high up
local STRIKE_RADIUS = 45 -- lightning this close can take out a balloon
local STRIKE_CHANCE = 0.5

local COLORS = {
	Color3.fromRGB(255, 214, 64),
	Color3.fromRGB(255, 120, 120),
	Color3.fromRGB(110, 210, 255),
	Color3.fromRGB(150, 255, 160),
	Color3.fromRGB(230, 150, 255),
	Color3.fromRGB(255, 170, 90),
}
local ARMOR_COLOR = Color3.fromRGB(198, 204, 214)

local flights = {}
local remote: RemoteEvent? = nil
local rng = Random.new()

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

local function flatDistance(a: Vector3, b: Vector3): number
	return Vector2.new(a.X - b.X, a.Z - b.Z).Magnitude
end

-- Ends a flight: the balloon bursts (or is destroyed), and whatever it recorded is handed back
local function burst(f, reason: string)
	if f.done then
		return
	end
	f.done = true
	local complete = reason == "top"
	local at = f.pos
	local color = f.balloon.Color

	-- The payload falls, and the balloon comes apart
	local falling = f.payload:Clone()
	falling.Anchored = false
	falling.CanCollide = true
	falling.Parent = workspace
	Debris:AddItem(falling, 12)
	f.model:Destroy()

	for _ = 1, 7 do
		local piece = Instance.new("Part")
		piece.Size = Vector3.new(rng:NextNumber(1.2, 2.6), 0.15, rng:NextNumber(1.2, 2.6))
		piece.Color = color
		piece.Material = Enum.Material.SmoothPlastic
		piece.CanCollide = false
		piece.CanQuery = false
		piece.CanTouch = false
		piece.CFrame = CFrame.new(at) * CFrame.Angles(rng:NextNumber(0, 6), rng:NextNumber(0, 6), rng:NextNumber(0, 6))
		piece.Parent = workspace
		piece.AssemblyLinearVelocity = Vector3.new(rng:NextNumber(-18, 18), rng:NextNumber(-4, 14), rng:NextNumber(-18, 18))
		Debris:AddItem(piece, 6)
	end

	if f.siteId > 0 then
		Stations.setAloft(f.siteId, -1)
	end

	-- Make sure there's at least one observation to report
	if #f.samples == 0 then
		table.insert(f.samples, Sounding.sample(f.pos, f.groundY, Lighting.ClockTime))
	end

	local result = {
		summary = Sounding.summarize(f.samples, Sounding.TOP, complete, reason),
		profile = Sounding.pack(f.samples),
	}
	print(string.format(
		"[Balloons] %s balloon %s at %d studs",
		if f.siteId > 0 then "site " .. f.siteId else (if f.armored then "armored field" else "field"),
		if complete then "reached the top" else "lost (" .. reason .. ")",
		math.floor(f.h)
	))
	f.onDone(result)
end

-- One step of one balloon's flight
local function step(f, dt: number)
	local clock = Lighting.ClockTime
	local t = os.clock()

	-- Filling at the launch point
	if f.age < INFLATE then
		local fill = smooth(f.age / INFLATE)
		f.balloon.Size = Vector3.one * (START_SIZE * (0.3 + 0.7 * fill))
		f.model:PivotTo(CFrame.new(f.pos) * CFrame.Angles(math.sin(t * 2 + f.phase) * 0.03, 0, 0))
		return
	end

	f.h = math.max(f.pos.Y - f.groundY, 0)

	-- Measure the air around the balloon (5 times a second), and record an observation every STEP studs
	f.timer += dt
	if not f.last or f.timer >= SAMPLE_EVERY then
		f.timer = 0
		local s = Sounding.sample(f.pos, f.groundY, clock)
		f.last = s
		if s.h >= f.nextH then
			table.insert(f.samples, s)
			f.nextH += Sounding.STEP
		end
	end

	-- Rise, and drift with the wind (the higher it is, the more it's carried)
	f.pos += Vector3.new(
		f.last.vx * DRIFT * smooth(f.h / 120),
		Sounding.RISE * (0.92 + 0.08 * math.sin(t * 0.7 + f.phase)),
		f.last.vz * DRIFT * smooth(f.h / 120)
	) * dt

	-- Expand as the air thins, and sway under the balloon
	local size = START_SIZE + (END_SIZE - START_SIZE) * math.clamp(f.h / Sounding.TOP, 0, 1)
	f.balloon.Size = Vector3.one * size
	f.model:PivotTo(CFrame.new(f.pos) * CFrame.Angles(math.sin(t * 1.3 + f.phase) * 0.05, 0, math.cos(t * 1.1 + f.phase) * 0.05))

	-- How the flight ends
	local pop = ReplicatedStorage:GetAttribute("BalloonPopAt") -- a testing helper: pops every balloon at this height
	local tornado = StormInfo.tornado()
	if f.h >= Sounding.TOP then
		burst(f, "top")
	elseif pop and f.h >= pop then
		burst(f, "test")
	elseif tornado.strength > 0.3 and flatDistance(f.pos, tornado.position) < TORNADO_KILL then
		burst(f, "tornado")
	elseif f.last.hail > HAIL_POP and f.pos.Y > HAIL_MIN_HEIGHT and not f.armored then
		burst(f, "hail")
	elseif f.struck then
		burst(f, "lightning")
	elseif f.age > MAX_AGE then
		burst(f, "timeout")
	end
end

-- Starts a balloon. spec = { siteId (0 for a field launch), start (where it launches from), groundY, armored }.
-- onDone(result) runs when it bursts.
local function spawn(player: Player, spec, onDone: (any) -> ()): (boolean, string?)
	if #flights >= MAX_FLIGHTS then
		return false, "Too many balloons are aloft right now"
	end

	local model = Instance.new("Model")
	model.Name = "WeatherBalloon"
	local start: Vector3 = spec.start

	local function part(name: string, shape: Enum.PartType, size: Vector3, offset: Vector3, color: Color3, material: Enum.Material): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Shape = shape
		p.Size = size
		p.CFrame = CFrame.new(start + offset)
		p.Color = color
		p.Material = material
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Parent = model
		return p
	end

	local color = if spec.armored then ARMOR_COLOR else COLORS[player.UserId % #COLORS + 1]
	local balloon = part(
		"Balloon",
		Enum.PartType.Ball,
		Vector3.one * START_SIZE * 0.3,
		Vector3.zero,
		color,
		if spec.armored then Enum.Material.Metal else Enum.Material.SmoothPlastic
	)
	if spec.armored then
		balloon.Reflectance = 0.2
	end
	part("String", Enum.PartType.Block, Vector3.new(0.12, 10, 0.12), Vector3.new(0, -8, 0), Color3.fromRGB(235, 235, 235), Enum.Material.SmoothPlastic)
	local payload = part("Payload", Enum.PartType.Block, Vector3.new(1.1, 0.9, 1.1), Vector3.new(0, -13.8, 0), Color3.fromRGB(236, 238, 240), Enum.Material.SmoothPlastic)
	part("Beacon", Enum.PartType.Ball, Vector3.one * 0.35, Vector3.new(0, -14.4, 0), Color3.fromRGB(255, 170, 40), Enum.Material.Neon)
	model.PrimaryPart = balloon

	-- The minimap reads these to draw the balloon
	model:SetAttribute("OwnerUserId", player.UserId)
	model:SetAttribute("SiteId", spec.siteId)
	model:SetAttribute("Launch", start)
	model:SetAttribute("Armored", spec.armored)
	model.Parent = workspace

	table.insert(flights, {
		player = player,
		siteId = spec.siteId,
		armored = spec.armored,
		model = model,
		balloon = balloon,
		payload = payload,
		onDone = onDone,
		pos = start,
		groundY = spec.groundY,
		h = 0,
		age = 0,
		timer = 0,
		nextH = 0,
		samples = {},
		last = nil,
		struck = false,
		done = false,
		phase = rng:NextNumber(0, math.pi * 2),
	})

	if remote then
		remote:FireClient(player, {
			kind = "launch",
			siteId = spec.siteId,
			top = Sounding.TOP,
			field = spec.siteId == 0,
			armored = spec.armored,
		})
	end
	return true, nil
end

-- How many field balloons a player has in the air
function Balloons.fieldAloft(player: Player): number
	local count = 0
	for _, f in flights do
		if f.player == player and f.siteId == 0 and not f.done then
			count += 1
		end
	end
	return count
end

-- A balloon from a site's weather station
function Balloons.launch(player: Player, site, onDone: (any) -> ()): (boolean, string?)
	local station = Stations.get(site.id)
	if not station then
		return false, "No station"
	end

	local ok, message = spawn(player, { siteId = site.id, start = station.launch, groundY = station.ground, armored = false }, onDone)
	if ok then
		Stations.setAloft(site.id, 1)
	end
	return ok, message
end

-- A balloon from anywhere (a field kit)
function Balloons.launchField(player: Player, armored: boolean, position: Vector3, groundY: number, onDone: (any) -> ()): (boolean, string?)
	if Balloons.fieldAloft(player) >= MAX_FIELD_PER_PLAYER then
		return false, string.format("You already have %d field balloons up", MAX_FIELD_PER_PLAYER)
	end
	return spawn(player, { siteId = 0, start = position, groundY = groundY, armored = armored }, onDone)
end

function Balloons.start()
	local event = Instance.new("RemoteEvent")
	event.Name = "BalloonEvent"
	event.Parent = ReplicatedStorage
	remote = event

	-- Lightning near a balloon high in the air may take it out (armored balloons are protected)
	Storm.Struck.Event:Connect(function(position: Vector3)
		for _, f in flights do
			if
				not f.done
				and not f.armored
				and f.h > 100
				and flatDistance(f.pos, position) < STRIKE_RADIUS
				and rng:NextNumber() < STRIKE_CHANCE
			then
				f.struck = true
			end
		end
	end)

	local published = {} -- player -> the last list they were told about
	local publishTimer = 0

	RunService.Heartbeat:Connect(function(dt)
		for index = #flights, 1, -1 do
			local f = flights[index]
			f.age += dt

			local ok, err = pcall(step, f, dt)
			if not ok then
				warn("[Balloons] " .. tostring(err))
				if not f.done then
					pcall(burst, f, "error")
				end
				f.done = true
			end
			if f.done then
				table.remove(flights, index)
			end
		end

		-- Tell each player how their balloons are doing (twice a second)
		publishTimer += dt
		if publishTimer >= 0.5 then
			publishTimer = 0
			for _, player in Players:GetPlayers() do
				local list = {}
				for _, f in flights do
					if f.player == player and not f.done then
						table.insert(list, {
							s = f.siteId,
							a = math.floor(f.h),
							t = Sounding.TOP,
							f = if f.siteId == 0 then 1 else nil,
							ar = if f.armored then 1 else nil,
						})
					end
				end

				local text = if #list > 0 then HttpService:JSONEncode(list) else ""
				if published[player] ~= text then
					published[player] = text
					player:SetAttribute("Balloons", text)
				end
			end
		end
	end)

	Players.PlayerRemoving:Connect(function(player)
		published[player] = nil
	end)
end

return Balloons