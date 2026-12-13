local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DamageTracks = require(Shared:WaitForChild("DamageTracks"))
local EFScale = require(Shared:WaitForChild("EFScale"))
local WorldGen = require(Shared:WaitForChild("WorldGen"))
local Minimap = require(script.Parent.Minimap)
local Layers = require(script.Parent.MapLayers)

local DamageTrackMap = {}

local LINE_COLOR = Color3.fromRGB(150, 96, 54) -- the brown line
local THICKNESS = 3 -- pixels
local FADE_TIME = 45 -- seconds before a path expires when it starts fading out
local REFRESH = 4 -- updates per second
local OUTLINE = Color3.fromRGB(10, 14, 20)
local DOT_UNVISITED = Color3.fromRGB(215, 215, 215)
local DOT_VISITED = Color3.fromRGB(90, 220, 120)

local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

-- Draws one path: a line of thin segments, a start dot, an end label once it's rated, and survey checkpoints
local function draw(content: Frame, track)
	local size = WorldGen.SIZE
	local half = size / 2
	local pts = track.p
	local count = #pts // 2

	local container = new("Frame", {
		Name = "Path_" .. track.id,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 4,
	}, content)

	local function at(x: number, z: number): UDim2
		return UDim2.fromScale((x + half) / size, (z + half) / size)
	end

	local lines = {}
	for i = 1, count - 1 do
		local ax, az = pts[i * 2 - 1], pts[i * 2]
		local bx, bz = pts[i * 2 + 1], pts[i * 2 + 2]
		local dx, dz = bx - ax, bz - az

		table.insert(
			lines,
			new("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = at((ax + bx) / 2, (az + bz) / 2),
				Size = UDim2.new(math.sqrt(dx * dx + dz * dz) / size, 0, 0, THICKNESS),
				Rotation = math.deg(math.atan2(dz, dx)),
				BackgroundColor3 = LINE_COLOR,
				BorderSizePixel = 0,
				ZIndex = 1,
			}, container)
		)
	end

	-- Where it started
	local dots = {}
	if count >= 1 then
		local start = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = at(pts[1], pts[2]),
			Size = UDim2.fromOffset(5, 5),
			BackgroundColor3 = LINE_COLOR,
			BorderSizePixel = 0,
			ZIndex = 2,
		}, container)
		new("UICorner", { CornerRadius = UDim.new(1, 0) }, start)
		table.insert(dots, start)
	end

	-- Where it ended, with its rating, once the tornado has lifted
	if track.ef ~= nil and count >= 2 then
		local info = EFScale.get(track.ef)
		local mark = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = at(pts[count * 2 - 1], pts[count * 2]),
			Size = UDim2.fromOffset(9, 9),
			BackgroundColor3 = info.color,
			BorderSizePixel = 0,
			ZIndex = 2,
		}, container)
		new("UICorner", { CornerRadius = UDim.new(1, 0) }, mark)
		new("UIStroke", { Color = OUTLINE, Thickness = 1 }, mark)
		new("TextLabel", {
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 0, -2),
			Size = UDim2.fromOffset(30, 11),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamBold,
			TextSize = 10,
			TextColor3 = info.color,
			TextStrokeTransparency = 0.2,
			Text = info.name,
			ZIndex = 3,
		}, mark)
	end

	-- Survey checkpoints (only on a finished path that can be surveyed)
	local checkpoints = {}
	if DamageTracks.surveyable(track) then
		for index, cp in DamageTracks.checkpointsOf(pts) do
			local dot = new("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = at(cp.x, cp.z),
				Size = UDim2.fromOffset(6, 6),
				BackgroundColor3 = DOT_UNVISITED,
				BorderSizePixel = 0,
				ZIndex = 3,
			}, container)
			new("UICorner", { CornerRadius = UDim.new(1, 0) }, dot)
			new("UIStroke", { Color = OUTLINE, Thickness = 1 }, dot)
			checkpoints[index] = dot
		end
	end

	return { container = container, lines = lines, dots = dots, checkpoints = checkpoints }
end

function DamageTrackMap.start()
	task.spawn(function()
		-- The minimap builds its map layer when it starts
		while not Minimap.content do
			task.wait(0.25)
		end
		local content = Minimap.content

		local drawn = {}
		local timer = 0

		RunService.RenderStepped:Connect(function(dt)
			timer += dt
			if timer < 1 / REFRESH then
				return
			end
			timer = 0

			local seen = {}
			for _, track in DamageTracks.get() do
				seen[track.id] = true

				-- Redraw a path whenever it grows, is rated, or becomes surveyable
				local key = string.format("%d:%d:%s:%s", track.id, #track.p, tostring(track.ef), tostring(track.live))
				local entry = drawn[track.id]
				if not entry or entry.key ~= key then
					if entry then
						entry.container:Destroy()
					end
					entry = draw(content, track)
					entry.key = key
					drawn[track.id] = entry
				end

				entry.container.Visible = Layers.get("paths")

				-- Fade the line out as the path runs out
				local remaining = DamageTracks.remaining(track)
				local fade = if remaining < FADE_TIME then 1 - math.max(remaining, 0) / FADE_TIME else 0
				local transparency = 0.1 + 0.9 * fade
				for _, line in entry.lines do
					line.BackgroundTransparency = transparency
				end
				for _, dot in entry.dots do
					dot.BackgroundTransparency = transparency
				end

				-- Checkpoints turn green as they're surveyed
				local visited = DamageTracks.visited[track.id]
				local done = DamageTracks.done[track.id]
				for index, dot in entry.checkpoints do
					dot.BackgroundColor3 = if done or (visited and visited[index]) then DOT_VISITED else DOT_UNVISITED
					dot.BackgroundTransparency = fade
				end
			end

			-- Paths that are gone
			for id, entry in drawn do
				if not seen[id] then
					entry.container:Destroy()
					drawn[id] = nil
				end
			end
		end)
	end)
end

return DamageTrackMap