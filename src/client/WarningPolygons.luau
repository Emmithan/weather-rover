local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local WarningInfo = require(Shared:WaitForChild("WarningInfo"))
local WorldGen = require(Shared:WaitForChild("WorldGen"))
local Minimap = require(script.Parent.Minimap)

local WarningPolygons = {}

local SLICES = 8 -- how many strips the shading is made of
local REFRESH = 4 -- updates per second
local BLINK_SECONDS = 10 -- the outline blinks when an alert has this little time left

-- Draws one alert on the map layer. The layer is as big as the whole map, so positions are fractions of it.
local function draw(content: Frame, warning, info)
	local size = WorldGen.SIZE
	local half = size / 2
	local points = warning.points
	local count = #points / 2

	local container = Instance.new("Frame")
	container.Name = "Alert_" .. warning.id
	container.BackgroundTransparency = 1
	container.BorderSizePixel = 0
	container.Size = UDim2.fromScale(1, 1)
	container.ZIndex = 4
	container.Parent = content

	-- Work in the polygon's own frame: f along its path, r to its right
	local fx, fz = warning.dx, warning.dz
	local rx, rz = -fz, fx
	local cx, cz = 0, 0
	for i = 1, count do
		cx += points[i * 2 - 1]
		cz += points[i * 2]
	end
	cx /= count
	cz /= count

	local vertices = {}
	local fMin, fMax = math.huge, -math.huge
	for i = 1, count do
		local ox, oz = points[i * 2 - 1] - cx, points[i * 2] - cz
		local r = ox * rx + oz * rz
		local f = ox * fx + oz * fz
		vertices[i] = { r = r, f = f }
		fMin = math.min(fMin, f)
		fMax = math.max(fMax, f)
	end

	-- Shading: strips across the polygon, each as wide as the polygon is at that point
	local sliceLength = (fMax - fMin) / SLICES
	local angle = math.deg(math.atan2(rz, rx))
	for s = 1, SLICES do
		local fc = fMin + (s - 0.5) * sliceLength
		local lo, hi = math.huge, -math.huge

		for i = 1, count do
			local a, b = vertices[i], vertices[i % count + 1]
			if (a.f - fc) * (b.f - fc) <= 0 and a.f ~= b.f then
				local t = (fc - a.f) / (b.f - a.f)
				local r = a.r + (b.r - a.r) * t
				lo = math.min(lo, r)
				hi = math.max(hi, r)
			end
		end

		if hi > lo then
			local mid = (lo + hi) / 2
			local x = cx + rx * mid + fx * fc
			local z = cz + rz * mid + fz * fc

			local strip = Instance.new("Frame")
			strip.AnchorPoint = Vector2.new(0.5, 0.5)
			strip.Position = UDim2.fromScale((x + half) / size, (z + half) / size)
			strip.Size = UDim2.fromScale((hi - lo) / size, sliceLength * 1.25 / size)
			strip.Rotation = angle
			strip.BackgroundColor3 = info.color
			strip.BackgroundTransparency = info.fill
			strip.BorderSizePixel = 0
			strip.Parent = container
		end
	end

	-- Outline: one thin rotated frame per side
	local edges = {}
	for i = 1, count do
		local ax, az = points[i * 2 - 1], points[i * 2]
		local next = i % count + 1
		local bx, bz = points[next * 2 - 1], points[next * 2]
		local dx, dz = bx - ax, bz - az

		local line = Instance.new("Frame")
		line.AnchorPoint = Vector2.new(0.5, 0.5)
		line.Position = UDim2.fromScale(((ax + bx) / 2 + half) / size, ((az + bz) / 2 + half) / size)
		line.Size = UDim2.new(math.sqrt(dx * dx + dz * dz) / size, 0, 0, info.thickness)
		line.Rotation = math.deg(math.atan2(dz, dx))
		line.BackgroundColor3 = info.color
		line.BorderSizePixel = 0
		line.Parent = container
		table.insert(edges, line)
	end

	return { container = container, edges = edges }
end

function WarningPolygons.start()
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
			for _, warning in WarningInfo.get() do
				local info = WarningInfo.TYPES[warning.kind]
				if info then
					seen[warning.id] = true
					if not drawn[warning.id] then
						drawn[warning.id] = draw(content, warning, info)
					end

					-- The outline blinks as an alert runs out
					local blinking = WarningInfo.remaining(warning) < BLINK_SECONDS and math.floor(os.clock() * 3) % 2 == 0
					for _, line in drawn[warning.id].edges do
						line.BackgroundTransparency = if blinking then 0.8 else 0
					end
				end
			end

			for id, entry in drawn do
				if not seen[id] then
					entry.container:Destroy()
					drawn[id] = nil
				end
			end
		end)
	end)
end

return WarningPolygons