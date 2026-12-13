local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local WarningInfo = require(Shared:WaitForChild("WarningInfo"))
local WorldGen = require(Shared:WaitForChild("WorldGen"))
local Minimap = require(script.Parent.Minimap)
local Layers = require(script.Parent.MapLayers)

local WarningPolygons = {}

local SLICES = 8 -- how many strips the shading is made of
local REFRESH = 4 -- list updates per second
local BLINK_SECONDS = 10 -- the outline blinks when an alert has this little time left
local FADE_TIME = { cancelled = 9, expired = 2.5 } -- seconds an ended alert takes to fade out
local GRAY = Color3.fromRGB(150, 156, 164)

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

	local strips = {}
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
			strip.Size = UDim2.new((hi - lo) / size, 2, sliceLength * 1.4 / size, 0)
			strip.Rotation = angle
			strip.BackgroundColor3 = info.color
			strip.BackgroundTransparency = info.fill
			strip.BorderSizePixel = 0
			strip.Parent = container
			table.insert(strips, strip)
		end
	end

	local edges = {}
	for i = 1, count do
		local ax, az = points[i * 2 - 1], points[i * 2]
		local next = i % count + 1
		local bx, bz = points[next * 2 - 1], points[next * 2]
		local dx, dz = bx - ax, bz - az

		local line = Instance.new("Frame")
		line.AnchorPoint = Vector2.new(0.5, 0.5)
		line.Position = UDim2.fromScale(((ax + bx) / 2 + half) / size, ((az + bz) / 2 + half) / size)
		line.Size = UDim2.new(math.sqrt(dx * dx + dz * dz) / size, info.thickness, 0, info.thickness)
		line.Rotation = math.deg(math.atan2(dz, dx))
		line.BackgroundColor3 = info.color
		line.BorderSizePixel = 0
		line.Parent = container
		table.insert(edges, line)
	end

	return { container = container, strips = strips, edges = edges, info = info, endedAt = nil, how = nil }
end

function WarningPolygons.start()
	task.spawn(function()
		while not Minimap.content do
			task.wait(0.25)
		end
		local content = Minimap.content

		local drawn = {}
		local timer = 0

		RunService.RenderStepped:Connect(function(dt)
			local now = workspace:GetServerTimeNow()

			local layerOn = Layers.get("warnings")
			for _, entry in drawn do
				entry.container.Visible = layerOn
			end

			timer += dt
			if timer >= 1 / REFRESH then
				timer = 0
				local seen = {}

				for _, warning in WarningInfo.get() do
					local info = WarningInfo.TYPES[warning.kind]
					if info then
						seen[warning.id] = true
						local entry = drawn[warning.id]
						if not entry then
							entry = draw(content, warning, info)
							drawn[warning.id] = entry
						end

						-- The outline blinks as an alert runs out
						local blinking = WarningInfo.remaining(warning) < BLINK_SECONDS and math.floor(os.clock() * 3) % 2 == 0
						for _, line in entry.edges do
							line.BackgroundTransparency = if blinking then 0.8 else 0
						end
					end
				end

				-- Alerts that just ended keep their shape and fade out
				for _, warning in WarningInfo.fading() do
					local info = WarningInfo.TYPES[warning.kind]
					if info then
						seen[warning.id] = true
						local entry = drawn[warning.id]
						if not entry then
							entry = draw(content, warning, info)
							drawn[warning.id] = entry
						end
						entry.endedAt = warning.ended
						entry.how = warning.how
					end
				end

				-- Anything else was replaced by a newer alert, so it just goes
				for id, entry in drawn do
					if not seen[id] then
						entry.container:Destroy()
						drawn[id] = nil
					end
				end
			end

			-- Fade the ended ones, every frame so it's smooth
			for _, entry in drawn do
				if entry.endedAt then
					local length = FADE_TIME[entry.how] or FADE_TIME.cancelled
					local t = math.clamp((now - entry.endedAt) / length, 0, 1)
					local color = entry.info.color:Lerp(GRAY, math.min(t * 1.5, 0.7))

					for _, strip in entry.strips do
						strip.BackgroundColor3 = color
						strip.BackgroundTransparency = entry.info.fill + (1 - entry.info.fill) * t
					end
					for _, line in entry.edges do
						line.BackgroundColor3 = color
						line.BackgroundTransparency = t
					end
				end
			end
		end)
	end)
end

return WarningPolygons