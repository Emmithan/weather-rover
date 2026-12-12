local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Analysis = require(Shared:WaitForChild("SoundingAnalysis"))
local Atmosphere = require(Shared:WaitForChild("Atmosphere"))
local Layout = require(script.Parent.Layout)

local SoundingViewer = {}

local KT = Analysis.KT
local interp = Analysis.interp
local REPLAY_SECONDS = 9

local DARK = Color3.fromRGB(12, 16, 22)
local PANEL = Color3.fromRGB(20, 26, 36)
local CYAN = Color3.fromRGB(0, 220, 255)
local MUTED = Color3.fromRGB(150, 160, 175)
local WHITE = Color3.new(1, 1, 1)
local RED = Color3.fromRGB(235, 60, 50)
local GREEN = Color3.fromRGB(70, 215, 90)
local YELLOW = Color3.fromRGB(245, 220, 70)
local ORANGE = Color3.fromRGB(255, 150, 50)
local BLUE = Color3.fromRGB(70, 150, 255)
local GRID = Color3.fromRGB(46, 56, 70)
local TAB_ON = Color3.fromRGB(0, 150, 190)
local TAB_OFF = Color3.fromRGB(45, 55, 70)

local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

local function text(parent: Instance, props)
	props.BackgroundTransparency = 1
	props.Font = props.Font or Enum.Font.GothamMedium
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.TextSize = props.TextSize or 13
	props.TextColor3 = props.TextColor3 or WHITE
	return new("TextLabel", props, parent)
end

-- A thin line between two points, in pixels
local function line(parent: Instance, x1: number, y1: number, x2: number, y2: number, color: Color3, thickness: number, z: number?): Frame
	local dx, dy = x2 - x1, y2 - y1
	return new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2),
		Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 1, thickness),
		Rotation = math.deg(math.atan2(dy, dx)),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		ZIndex = z or 1,
	}, parent)
end

local function polyline(parent: Instance, pts, color: Color3, thickness: number, z: number?)
	local out = {}
	for i = 1, #pts - 1 do
		out[i] = line(parent, pts[i][1], pts[i][2], pts[i + 1][1], pts[i + 1][2], color, thickness, z)
	end
	return out
end

local function dateText(t: number): string
	if t <= 0 then
		return "date unknown"
	end
	local ok, result = pcall(function()
		return os.date("%b %d, %Y", t)
	end)
	return if ok and result then result else "date unknown"
end

-- A wind barb: the staff points toward where the wind comes from, with flags for 50 kt, long barbs for 10 and short for 5
local function barb(parent: Instance, cx: number, cy: number, knots: number, from: number, color: Color3)
	local rounded = math.floor(knots / 5 + 0.5) * 5
	if rounded <= 0 then
		local ring = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(cx, cy),
			Size = UDim2.fromOffset(7, 7),
			BackgroundTransparency = 1,
			ZIndex = 5,
		}, parent)
		new("UICorner", { CornerRadius = UDim.new(1, 0) }, ring)
		new("UIStroke", { Color = color, Thickness = 1 }, ring)
		return
	end

	local dx, dy = math.sin(math.rad(from)), -math.cos(math.rad(from))
	local length = 26
	line(parent, cx, cy, cx + dx * length, cy + dy * length, color, 1, 5)

	local px, py = -dy, dx -- the clockwise side of the staff
	local along = length
	local function tick(size: number, thickness: number)
		local sx, sy = cx + dx * along, cy + dy * along
		line(parent, sx, sy, sx + (px * 0.8 + dx * 0.45) * size, sy + (py * 0.8 + dy * 0.45) * size, color, thickness, 5)
		along -= 4
	end

	local rest = rounded
	while rest >= 50 do
		tick(11, 3)
		rest -= 50
	end
	while rest >= 10 do
		tick(11, 1)
		rest -= 10
	end
	if rest >= 5 then
		if along == length then
			along -= 4
		end
		tick(5, 1)
	end
end

local function dirSpeed(vec): string
	if not vec then
		return "--"
	end
	local from = math.deg(math.atan2(-vec[1], -vec[2])) % 360
	return string.format("%03d/%d kt", math.floor(from + 0.5) % 360, math.floor(math.sqrt(vec[1] ^ 2 + vec[2] ^ 2) * KT + 0.5))
end

local function fmtM(h: number?): string
	return if h then string.format("%d m", math.floor(h + 0.5)) else "--"
end

local function fmt(value: number?, pattern: string): string
	return if value then string.format(pattern, value) else "--"
end

-- A titled list of name and value rows. Returns the y below it.
local function section(parent: Instance, x: number, y: number, w: number, title: string, rows): number
	text(parent, { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, 16), Text = title, TextColor3 = CYAN, Font = Enum.Font.GothamBold, TextSize = 12 })
	y += 20
	for _, r in rows do
		text(parent, { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w * 0.6, 18), Text = r[1], TextColor3 = MUTED, TextSize = 12 })
		text(parent, {
			Position = UDim2.fromOffset(x + w * 0.4, y),
			Size = UDim2.fromOffset(w * 0.6, 18),
			Text = r[2],
			TextColor3 = r[3] or WHITE,
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextXAlignment = Enum.TextXAlignment.Right,
		})
		y += 19
	end
	return y
end

-- ============================== SKEW-T ==============================

local function drawSkewT(content: Frame, st)
	local a, prof = st.a, st.item.prof
	local n = a.n
	local top = prof.h[n]

	local PW, PH, OX, OY = 400, 396, 46, 6
	local PBOT = 1050
	local PTOP = math.max(100, math.floor((a.p[n] - 15) / 50) * 50)
	local lnB, lnT = math.log(PBOT), math.log(PTOP)
	local TMIN, KX = -30, 5 -- the coldest temperature at the bottom left, and pixels per degree

	local function yOf(p: number): number
		return PH * (math.log(p) - lnT) / (lnB - lnT)
	end
	local function xOf(t: number, y: number): number
		return (t - TMIN) * KX + (PH - y) -- warmer to the right, and skewed so isotherms climb at 45 degrees
	end
	local function pt(t: number, p: number)
		local y = yOf(p)
		return { xOf(t, y), y }
	end

	local chart = new("Frame", { Size = UDim2.fromOffset(OX + PW + 58, OY + PH + 30), BackgroundTransparency = 1 }, content)
	local plot = new("Frame", {
		Position = UDim2.fromOffset(OX, OY),
		Size = UDim2.fromOffset(PW, PH),
		BackgroundColor3 = Color3.fromRGB(4, 6, 10),
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Active = true,
	}, chart)

	-- Grid: isotherms, dry adiabats, isobars
	for t = -140, 50, 10 do
		local xb = xOf(t, PH)
		if xb < PW and xb + PH > 0 then
			line(plot, xb, PH, xb + PH, 0, if t == 0 then Color3.fromRGB(0, 120, 150) else Color3.fromRGB(32, 40, 52), 1, 1)
		end
	end
	for theta = 250, 450, 20 do
		local pts = {}
		for k = 0, 12 do
			local p = PBOT * (PTOP / PBOT) ^ (k / 12)
			table.insert(pts, pt(theta * (p / 1000) ^ Atmosphere.KAPPA - 273.15, p))
		end
		polyline(plot, pts, Color3.fromRGB(34, 62, 44), 1, 1)
	end
	for _, p in { 1000, 850, 700, 500, 400, 300, 250, 200, 150, 100 } do
		if p <= PBOT and p >= PTOP then
			local y = yOf(p)
			line(plot, 0, y, PW, y, GRID, 1, 1)
			text(chart, {
				Position = UDim2.fromOffset(2, OY + y - 7),
				Size = UDim2.fromOffset(OX - 8, 14),
				Text = tostring(p),
				TextColor3 = MUTED,
				TextSize = 11,
				TextXAlignment = Enum.TextXAlignment.Right,
			})
		end
	end
	for t = -30, 50, 10 do
		text(chart, {
			Position = UDim2.fromOffset(OX + (t - TMIN) * KX - 15, OY + PH + 3),
			Size = UDim2.fromOffset(30, 14),
			Text = tostring(t),
			TextColor3 = MUTED,
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Center,
		})
	end

	-- Moist adiabats: the path a saturated parcel follows as it rises (dim blue)
	for t0 = -8, 32, 8 do
		local pts = { pt(t0, 1000) }
		local t, p = t0, 1000
		while p - 50 >= PTOP do
			t += Atmosphere.moistStep(t, p, p - 50)
			p -= 50
			table.insert(pts, pt(t, p))
		end
		polyline(plot, pts, Color3.fromRGB(30, 54, 96), 1, 1)
	end

	-- Height markers down the left side
	for _, km in { 1, 3, 6, 9, 12 } do
		if km * 1000 <= a.hm[n] then
			local y = yOf(interp(a.hm, prof.p, km * 1000))
			text(plot, { Position = UDim2.fromOffset(3, y - 7), Size = UDim2.fromOffset(40, 14), Text = km .. " km", TextColor3 = RED, Font = Enum.Font.GothamBold, TextSize = 11, ZIndex = 5 })
		end
	end

	-- The lifted parcel: its path, and the area between it and the surroundings (red for CAPE, blue for CIN)
	local pcl = a.parcels[st.parcel]
	if pcl.lfcIdx then
		for i = pcl.start, n - 1 do
			local avg = (pcl.buoy[i] + pcl.buoy[i + 1]) / 2
			local kind = nil
			if i + 1 <= pcl.lfcIdx then
				if avg < 0 then
					kind = "cin"
				end
			elseif i < (pcl.elIdx or n) and avg > 0 then
				kind = "cape"
			end

			if kind then
				local y1, y2 = yOf(prof.p[i]), yOf(prof.p[i + 1])
				local ym = (y1 + y2) / 2
				local xe = xOf((prof.t[i] + prof.t[i + 1]) / 2, ym)
				local xp = xOf((pcl.trace[i] + pcl.trace[i + 1]) / 2, ym)
				new("Frame", {
					Position = UDim2.fromOffset(math.min(xe, xp), math.min(y1, y2)),
					Size = UDim2.fromOffset(math.max(math.abs(xp - xe), 1), math.abs(y1 - y2) + 1),
					BackgroundColor3 = if kind == "cape" then Color3.fromRGB(200, 40, 40) else Color3.fromRGB(50, 90, 220),
					BackgroundTransparency = 0.55,
					BorderSizePixel = 0,
					ZIndex = 2,
				}, plot)
			end
		end
	end
	local parcelPts = {}
	for i = pcl.start, n do
		table.insert(parcelPts, pt(pcl.trace[i], prof.p[i]))
	end
	polyline(plot, parcelPts, YELLOW, 2, 3)

	-- Temperature and dewpoint (these draw in as the balloon climbs during a replay)
	local reveal = {}
	local function addTrace(values, color: Color3)
		local pts = {}
		for i = 1, n do
			pts[i] = pt(values[i], prof.p[i])
		end
		for i, frame in polyline(plot, pts, color, 3, 4) do
			table.insert(reveal, { frame = frame, h = prof.h[i + 1] })
		end
	end
	addTrace(prof.t, RED)
	addTrace(a.td, GREEN)

	-- Wet-bulb temperature in the lowest 6 km (light blue)
	do
		local wbPts = {}
		for i = 1, n do
			if a.hm[i] <= 6000 then
				table.insert(wbPts, pt(a.wb[i], prof.p[i]))
			end
		end
		if #wbPts >= 2 then
			for i, frame in polyline(plot, wbPts, Color3.fromRGB(90, 200, 255), 2, 4) do
				table.insert(reveal, { frame = frame, h = prof.h[i + 1] })
			end
		end
	end

	text(content, {
		Position = UDim2.fromOffset(OX, OY + PH + 30),
		Size = UDim2.fromOffset(PW, 14),
		RichText = true,
		TextSize = 11,
		TextColor3 = MUTED,
		Text = '<font color="#EB3C32">temperature</font>   <font color="#46D75A">dewpoint</font>   <font color="#5AC8FF">wet-bulb</font>   <font color="#F5DC46">parcel</font>   <font color="#3A6AC0">moist adiabats</font>',
	})

	-- LCL, LFC and EL
	for _, m in { { "LCL", pcl.lclH, YELLOW }, { "LFC", pcl.lfcH, ORANGE }, { "EL", pcl.elH, RED } } do
		local h = m[2]
		if h and h <= a.hm[n] then
			local y = yOf(interp(a.hm, prof.p, h))
			line(plot, PW - 120, y, PW, y, m[3], 1, 5)
			text(plot, {
				Position = UDim2.fromOffset(PW - 150, y - 14),
				Size = UDim2.fromOffset(146, 12),
				Text = string.format("%s %d m", m[1], math.floor(h + 0.5)),
				TextColor3 = m[3],
				Font = Enum.Font.GothamBold,
				TextSize = 10,
				TextXAlignment = Enum.TextXAlignment.Right,
				ZIndex = 5,
			})
		end
	end

	-- Wind barbs down the right edge, one every 500 m
	local barbX = OX + PW + 30
	text(chart, { Position = UDim2.fromOffset(barbX - 20, OY + PH + 3), Size = UDim2.fromOffset(40, 14), Text = "WIND", TextColor3 = MUTED, TextSize = 10, TextXAlignment = Enum.TextXAlignment.Center })
	local z = 0
	while z <= a.hm[n] do
		local u, v = interp(a.hm, a.u, z), interp(a.hm, a.v, z)
		local y = OY + yOf(interp(a.hm, prof.p, z))
		barb(chart, barbX, y, math.sqrt(u * u + v * v) * KT, math.deg(math.atan2(-u, -v)) % 360, WHITE)
		z += 500
	end

	-- The panel on the right
	local side = new("Frame", { Position = UDim2.fromOffset(520, 0), Size = UDim2.fromOffset(320, 396), BackgroundColor3 = PANEL, BorderSizePixel = 0 }, content)
	local values = {}
	for i, name in { "ALTITUDE", "PRESSURE", "TEMPERATURE", "DEWPOINT", "HUMIDITY", "WIND" } do
		text(side, { Position = UDim2.fromOffset(12, 6 + (i - 1) * 30), Size = UDim2.fromOffset(150, 12), Text = name, TextColor3 = MUTED, Font = Enum.Font.GothamBold, TextSize = 10 })
		values[i] = text(side, { Position = UDim2.fromOffset(12, 17 + (i - 1) * 30), Size = UDim2.fromOffset(296, 16), Font = Enum.Font.GothamBold, TextSize = 15 })
	end

	text(side, { Position = UDim2.fromOffset(12, 186), Size = UDim2.fromOffset(200, 12), Text = "LIFTED PARCEL", TextColor3 = MUTED, Font = Enum.Font.GothamBold, TextSize = 10 })
	for i, key in { "sfc", "ml", "mu" } do
		local b = new("TextButton", {
			Position = UDim2.fromOffset(12 + (i - 1) * 100, 200),
			Size = UDim2.fromOffset(94, 24),
			BackgroundColor3 = if key == st.parcel then TAB_ON else TAB_OFF,
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = WHITE,
			Text = string.upper(key),
		}, side)
		new("UICorner", { CornerRadius = UDim.new(0, 5) }, b)
		b.Activated:Connect(function()
			st.parcel = key
			st.render()
		end)
	end

	local info = {
		{ "CAPE", string.format("%d J/kg", math.floor(pcl.cape + 0.5)) },
		{ "CINH", string.format("-%d J/kg", math.floor(pcl.cinh + 0.5)) },
		{ "LCL", fmtM(pcl.lclH) },
		{ "LFC", fmtM(pcl.lfcH) },
		{ "EL", fmtM(pcl.elH) .. (if pcl.elOpen then " (top)" else "") },
		{ "LIFTED INDEX", fmt(pcl.li, "%.1f C") },
	}
	for i, r in info do
		text(side, { Position = UDim2.fromOffset(12, 232 + (i - 1) * 17), Size = UDim2.fromOffset(140, 16), Text = r[1], TextColor3 = MUTED, TextSize = 12 })
		text(side, { Position = UDim2.fromOffset(152, 232 + (i - 1) * 17), Size = UDim2.fromOffset(156, 16), Text = r[2], Font = Enum.Font.GothamBold, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Right })
	end

	-- The cursor, and replaying the climb
	local cursorLine = new("Frame", { AnchorPoint = Vector2.new(0, 0.5), Size = UDim2.fromOffset(PW, 1), BackgroundColor3 = WHITE, BackgroundTransparency = 0.3, BorderSizePixel = 0, ZIndex = 6 }, plot)
	local function dot(color: Color3): Frame
		local d = new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(9, 9), BackgroundColor3 = color, BorderSizePixel = 0, ZIndex = 7 }, plot)
		new("UICorner", { CornerRadius = UDim.new(1, 0) }, d)
		new("UIStroke", { Color = WHITE, Thickness = 1 }, d)
		return d
	end
	local dotT, dotD = dot(RED), dot(GREEN)

	local cur = top
	local playing = false
	local playButton

	local function setCursor(alt: number)
		cur = math.clamp(alt, 0, top)
		local p = interp(prof.h, prof.p, cur)
		local y = yOf(p)
		local t, td = interp(prof.h, prof.t, cur), interp(prof.h, a.td, cur)
		cursorLine.Position = UDim2.fromOffset(0, y)
		dotT.Position = UDim2.fromOffset(xOf(t, y), y)
		dotD.Position = UDim2.fromOffset(xOf(td, y), y)

		local u, v = interp(a.hm, a.u, cur * 10), interp(a.hm, a.v, cur * 10)
		values[1].Text = string.format("%d m  (%d studs)", math.floor(cur * 10 + 0.5), math.floor(cur + 0.5))
		values[2].Text = string.format("%.1f hPa", p)
		values[3].Text = string.format("%.1f C", t)
		values[4].Text = string.format("%.1f C", td)
		values[5].Text = string.format("%d %%", math.floor(interp(prof.h, prof.rh, cur) + 0.5))
		values[6].Text = dirSpeed({ u, v })

		for _, r in reveal do
			r.frame.Visible = (not playing) or r.h <= cur
		end
	end

	local function altAtP(p: number): number
		for i = 1, n - 1 do
			if p >= prof.p[i + 1] then
				local d = math.log(prof.p[i] / prof.p[i + 1])
				local f = if d > 0 then math.log(prof.p[i] / p) / d else 0
				return prof.h[i] + (prof.h[i + 1] - prof.h[i]) * math.clamp(f, 0, 1)
			end
		end
		return prof.h[n]
	end

	-- Drag on the chart to scrub up and down the sounding
	local dragging = false
	local function scrub(input: InputObject)
		playing = false
		playButton.Text = "REPLAY"
		local frac = math.clamp((input.Position.Y - plot.AbsolutePosition.Y) / plot.AbsoluteSize.Y, 0, 1)
		setCursor(altAtP(math.exp(lnT + frac * (lnB - lnT))))
	end
	plot.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			scrub(input)
		end
	end)
	plot.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			scrub(input)
		end
	end)
	plot.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)

	playButton = new("TextButton", {
		Position = UDim2.fromOffset(12, 348),
		Size = UDim2.fromOffset(120, 28),
		BackgroundColor3 = TAB_ON,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = WHITE,
		Text = "REPLAY",
	}, side)
	new("UICorner", { CornerRadius = UDim.new(0, 5) }, playButton)
	playButton.Activated:Connect(function()
		playing = true
		playButton.Text = "PLAYING..."
		setCursor(0)
	end)
	text(side, { Position = UDim2.fromOffset(142, 348), Size = UDim2.fromOffset(170, 28), Text = "or drag on the chart to scrub", TextColor3 = MUTED, TextSize = 11, TextWrapped = true })

	table.insert(st.conns, RunService.RenderStepped:Connect(function(dt)
		if playing then
			local nextAlt = cur + top / REPLAY_SECONDS * dt
			if nextAlt >= top then
				playing = false
				playButton.Text = "REPLAY"
				setCursor(top)
			else
				setCursor(nextAlt)
			end
		end
	end))

	setCursor(top)
end

-- ============================== HODOGRAPH ==============================

local function drawHodograph(content: Frame, st)
	local a = st.a
	if not a.rm then
		text(content, {
			Size = UDim2.fromScale(1, 1),
			Text = "The hodograph needs a sounding that reached 6 km.",
			TextColor3 = MUTED,
			TextSize = 16,
			TextXAlignment = Enum.TextXAlignment.Center,
		})
		return
	end

	local SIZE = 400
	local CX, CY = SIZE / 2, SIZE / 2

	-- In the storm-relative view the origin is the storm's own motion, so what you see is the wind the storm feels
	local ox, oy = 0, 0
	if st.sr then
		ox, oy = a.rm[1], a.rm[2]
	end

	local maxKt = 0
	for i = 1, a.n do
		maxKt = math.max(maxKt, math.sqrt((a.u[i] - ox) ^ 2 + (a.v[i] - oy) ^ 2) * KT)
	end
	for _, vec in { a.rm, a.lm } do
		maxKt = math.max(maxKt, math.sqrt((vec[1] - ox) ^ 2 + (vec[2] - oy) ^ 2) * KT)
	end
	local ringMax = math.max(40, math.ceil(maxKt * 1.05 / 20) * 20)
	local scale = (SIZE / 2 - 8) / ringMax

	local plot = new("Frame", { Size = UDim2.fromOffset(SIZE, SIZE), BackgroundColor3 = Color3.fromRGB(4, 6, 10), BorderSizePixel = 0, ClipsDescendants = true }, content)
	line(plot, 0, CY, SIZE, CY, GRID, 1, 1)
	line(plot, CX, 0, CX, SIZE, GRID, 1, 1)
	for kt = 20, ringMax, 20 do
		local d = kt * scale * 2
		local ring = new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(CX, CY), Size = UDim2.fromOffset(d, d), BackgroundTransparency = 1 }, plot)
		new("UICorner", { CornerRadius = UDim.new(1, 0) }, ring)
		new("UIStroke", { Color = GRID, Thickness = 1 }, ring)
		text(plot, { Position = UDim2.fromOffset(CX + kt * scale - 14, CY + 2), Size = UDim2.fromOffset(28, 12), Text = tostring(kt), TextColor3 = MUTED, TextSize = 10, TextXAlignment = Enum.TextXAlignment.Center })
	end
	text(plot, { Position = UDim2.fromOffset(CX + 4, 2), Size = UDim2.fromOffset(20, 12), Text = "N", TextColor3 = MUTED, Font = Enum.Font.GothamBold, TextSize = 10 })

	local function pos(u: number, v: number): (number, number)
		return CX + (u - ox) * KT * scale, CY - (v - oy) * KT * scale
	end

	-- The wind through the depth of the atmosphere, colored by height
	local zTop = a.hm[a.n]
	local function bandColor(z: number): Color3
		return if z <= 3000 then RED elseif z <= 6000 then YELLOW elseif z <= 9000 then GREEN else CYAN
	end

	local px, py
	local z = 0
	while z <= zTop do
		local x, y = pos(interp(a.hm, a.u, z), interp(a.hm, a.v, z))
		if px then
			line(plot, px, py, x, y, bandColor(z), 3, 3)
		end
		px, py = x, y
		z += 100
	end
	for km = 0, 12 do
		if km * 1000 <= zTop then
			local x, y = pos(interp(a.hm, a.u, km * 1000), interp(a.hm, a.v, km * 1000))
			local d = new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(6, 6), BackgroundColor3 = WHITE, BorderSizePixel = 0, ZIndex = 5 }, plot)
			new("UICorner", { CornerRadius = UDim.new(1, 0) }, d)
			if km % 2 == 1 or km == 0 then
				text(plot, { Position = UDim2.fromOffset(x + 5, y - 14), Size = UDim2.fromOffset(30, 12), Text = tostring(km), TextSize = 10, Font = Enum.Font.GothamBold, ZIndex = 5 })
			end
		end
	end

	-- Storm motions
	local function mark(vec, label: string, color: Color3)
		local x, y = pos(vec[1], vec[2])
		local m = new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(9, 9), Rotation = 45, BackgroundColor3 = color, BorderSizePixel = 0, ZIndex = 6 }, plot)
		new("UIStroke", { Color = WHITE, Thickness = 1 }, m)
		text(plot, { Position = UDim2.fromOffset(x + 7, y - 6), Size = UDim2.fromOffset(30, 12), Text = label, TextColor3 = color, Font = Enum.Font.GothamBold, TextSize = 11, ZIndex = 6 })
	end
	mark(a.rm, "RM", RED)
	mark(a.lm, "LM", BLUE)
	mark(a.mean, "MW", WHITE)

	-- Switch between the ground's view and the storm's
	local toggle = new("TextButton", {
		Position = UDim2.fromOffset(0, SIZE + 10),
		Size = UDim2.fromOffset(250, 26),
		BackgroundColor3 = TAB_ON,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = WHITE,
		Text = if st.sr then "VIEW: STORM-RELATIVE  (click for ground)" else "VIEW: GROUND-RELATIVE  (click for storm)",
	}, content)
	new("UICorner", { CornerRadius = UDim.new(0, 5) }, toggle)
	toggle.Activated:Connect(function()
		st.sr = not st.sr
		st.render()
	end)
	text(content, {
		Position = UDim2.fromOffset(260, SIZE + 6),
		Size = UDim2.fromOffset(150, 34),
		Text = "Dots are kilometers. Red 0-3, yellow 3-6, green 6-9, cyan above.",
		TextColor3 = MUTED,
		TextSize = 10,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
	})

	-- The numbers beside it
	local function srMean(z0: number, z1: number): number?
		if zTop < z1 then
			return nil
		end
		local su, sv, c = 0, 0, 0
		local zz = z0
		while zz <= z1 + 0.01 do
			su += interp(a.hm, a.u, zz)
			sv += interp(a.hm, a.v, zz)
			c += 1
			zz += 100
		end
		return math.sqrt((su / c - a.rm[1]) ^ 2 + (sv / c - a.rm[2]) ^ 2) * KT
	end

	local x = 420
	local y = section(content, x, 0, 210, "STORM MOTION", {
		{ "RIGHT-MOVER", dirSpeed(a.rm), RED },
		{ "LEFT-MOVER", dirSpeed(a.lm), BLUE },
		{ "MEAN 0-6 km", dirSpeed(a.mean) },
	})
	y = section(content, x, y + 8, 210, "BULK SHEAR", {
		{ "0-1 km", fmt(a.shear1 and a.shear1 * KT, "%d kt") },
		{ "0-3 km", fmt(a.shear3 and a.shear3 * KT, "%d kt") },
		{ "0-6 km", fmt(a.shear6 and a.shear6 * KT, "%d kt") },
		{ "0-8 km", fmt(a.shear8 and a.shear8 * KT, "%d kt") },
	})
	y = section(content, x, y + 8, 210, "HELICITY (RIGHT-MOVER)", {
		{ "SRH 0-1 km", fmt(a.srh1, "%d m2/s2") },
		{ "SRH 0-3 km", fmt(a.srh3, "%d m2/s2") },
	})
	section(content, x, y + 8, 210, "STORM-RELATIVE WIND", {
		{ "0-500 m", fmt(srMean(0, 500), "%d kt") },
		{ "4-6 km", fmt(srMean(4000, 6000), "%d kt") },
		{ "9-11 km", fmt(srMean(9000, 11000), "%d kt") },
	})

	-- The storm-relative wind at each height, from the ground up
	local bw, bh = 200, SIZE
	local back = new("Frame", { Position = UDim2.fromOffset(640, 0), Size = UDim2.fromOffset(bw, bh), BackgroundColor3 = PANEL, BorderSizePixel = 0 }, content)
	text(back, { Position = UDim2.fromOffset(8, 6), Size = UDim2.fromOffset(bw - 16, 12), Text = "STORM-RELATIVE WIND (kt)", TextColor3 = CYAN, Font = Enum.Font.GothamBold, TextSize = 10 })

	local values, maxSR = {}, 40
	for i = 0, 24 do
		if i * 500 <= zTop then
			local zz = i * 500
			local kt = math.sqrt((interp(a.hm, a.u, zz) - a.rm[1]) ^ 2 + (interp(a.hm, a.v, zz) - a.rm[2]) ^ 2) * KT
			values[i] = kt
			maxSR = math.max(maxSR, kt)
		end
	end
	maxSR = math.ceil(maxSR / 10) * 10

	local rowH = (bh - 44) / 25
	for i = 0, 24 do
		local kt = values[i]
		if kt then
			local yy = bh - 22 - (i + 1) * rowH
			new("Frame", {
				Position = UDim2.fromOffset(28, yy),
				Size = UDim2.fromOffset(math.max(kt / maxSR * (bw - 40), 2), math.max(rowH - 1, 2)),
				BackgroundColor3 = bandColor(i * 500),
				BorderSizePixel = 0,
			}, back)
			if i % 4 == 0 then
				text(back, { Position = UDim2.fromOffset(2, yy - 1), Size = UDim2.fromOffset(24, 12), Text = (i / 2) .. "", TextColor3 = MUTED, TextSize = 10, TextXAlignment = Enum.TextXAlignment.Right })
			end
		end
	end
	text(back, { Position = UDim2.fromOffset(8, bh - 18), Size = UDim2.fromOffset(bw - 16, 12), Text = string.format("0 - %d kt, height in km", maxSR), TextColor3 = MUTED, TextSize = 10 })
end

-- ============================== PARAMETERS ==============================

local function drawParameters(content: Frame, st)
	local a = st.a

	-- Parcel table across the top
	local xs = { 0, 110, 215, 320, 440, 560, 680 }
	for i, head in { "PARCEL", "CAPE J/kg", "CINH J/kg", "LCL", "LFC", "EL", "LI (C)" } do
		text(content, { Position = UDim2.fromOffset(xs[i], 0), Size = UDim2.fromOffset(110, 18), Text = head, TextColor3 = CYAN, Font = Enum.Font.GothamBold, TextSize = 12 })
	end
	for r, def in { { "SFC", a.parcels.sfc }, { "ML", a.parcels.ml }, { "MU", a.parcels.mu } } do
		local pc = def[2]
		local capeColor = if pc.cape >= 2500 then RED elseif pc.cape >= 1000 then ORANGE elseif pc.cape >= 250 then YELLOW else WHITE
		local cells = {
			def[1],
			tostring(math.floor(pc.cape + 0.5)),
			tostring(-math.floor(pc.cinh + 0.5)),
			fmtM(pc.lclH),
			fmtM(pc.lfcH),
			fmtM(pc.elH),
			fmt(pc.li, "%.1f"),
		}
		for i, value in cells do
			text(content, { Position = UDim2.fromOffset(xs[i], 20 + (r - 1) * 22), Size = UDim2.fromOffset(110, 20), Text = value, Font = Enum.Font.GothamBold, TextSize = 14, TextColor3 = if i == 2 then capeColor else WHITE })
		end
	end
	line(content, 0, 92, 840, 92, GRID, 1, 1)

	local dgz = a.dgz
	section(content, 0, 104, 262, "THERMODYNAMICS", {
		{ "PRECIPITABLE WATER", fmt(a.pw, "%.2f in") },
		{ "FREEZING LEVEL", fmtM(a.freezeH) },
		{ "WET-BULB ZERO", fmtM(a.wbzH) },
		{ "MEAN RH SFC-700 hPa", fmt(a.lowRH, "%d %%") },
		{ "MEAN RH 700-500 hPa", fmt(a.midRH, "%d %%") },
		{ "LAPSE RATE 0-3 km", fmt(a.lr03, "%.1f C/km") },
		{ "LAPSE RATE 3-6 km", fmt(a.lr36, "%.1f C/km") },
		{ "LAPSE RATE 850-500", fmt(a.lr850500, "%.1f C/km") },
		{ "LAPSE RATE 700-500", fmt(a.lr700500, "%.1f C/km") },
		{ "GROWTH ZONE DEPTH", if dgz then fmtM(dgz.top - dgz.base) else "--" },
		{ "GROWTH ZONE MEAN RH", if dgz and dgz.rh then string.format("%d %%", math.floor(dgz.rh + 0.5)) else "--" },
	})

	section(content, 289, 104, 262, "KINEMATICS", {
		{ "SHEAR 0-1 km", fmt(a.shear1 and a.shear1 * KT, "%d kt") },
		{ "SHEAR 0-3 km", fmt(a.shear3 and a.shear3 * KT, "%d kt") },
		{ "SHEAR 0-6 km", fmt(a.shear6 and a.shear6 * KT, "%d kt") },
		{ "SHEAR 0-8 km", fmt(a.shear8 and a.shear8 * KT, "%d kt") },
		{ "MEAN WIND 0-6 km", dirSpeed(a.mean) },
		{ "BUNKERS RIGHT", dirSpeed(a.rm), RED },
		{ "BUNKERS LEFT", dirSpeed(a.lm), BLUE },
		{ "SRH 0-1 km", fmt(a.srh1, "%d m2/s2") },
		{ "SRH 0-3 km", fmt(a.srh3, "%d m2/s2") },
	})

	local hazardColor = if a.hazard == "NONE" then MUTED elseif string.find(a.hazard, "TORNADO") then Color3.fromRGB(230, 70, 230) elseif a.hazard == "SUPERCELL" then RED else ORANGE
	local y = section(content, 578, 104, 262, "COMPOSITES", {
		{ "SIG TORNADO PARAMETER", fmt(a.stp, "%.1f") },
		{ "SUPERCELL COMPOSITE", fmt(a.scp, "%.1f") },
		{ "EHI 0-1 km", fmt(a.ehi1, "%.1f") },
		{ "EHI 0-3 km", fmt(a.ehi3, "%.1f") },
		{ "SIG SEVERE", fmt(a.sigsvr, "%d m3/s3") },
	})
	text(content, { Position = UDim2.fromOffset(578, y + 12), Size = UDim2.fromOffset(262, 14), Text = "PROBABLE HAZARD", TextColor3 = CYAN, Font = Enum.Font.GothamBold, TextSize = 12 })
	text(content, { Position = UDim2.fromOffset(578, y + 30), Size = UDim2.fromOffset(262, 24), Text = a.hazard, TextColor3 = hazardColor, Font = Enum.Font.GothamBold, TextSize = 18 })
	text(content, { Position = UDim2.fromOffset(578, y + 66), Size = UDim2.fromOffset(262, 14), Text = "BEST GUESS PRECIP TYPE", TextColor3 = CYAN, Font = Enum.Font.GothamBold, TextSize = 12 })
	text(content, { Position = UDim2.fromOffset(578, y + 84), Size = UDim2.fromOffset(262, 22), Text = a.precip, Font = Enum.Font.GothamBold, TextSize = 16 })
end

-- ============================== DATA ==============================

local function drawData(content: Frame, st)
	local a, prof = st.a, st.item.prof
	local pattern = "  %5s    %7s    %6s    %6s    %4s    %3s    %3s"
	text(content, {
		Size = UDim2.fromOffset(840, 20),
		Text = string.format(pattern, "ALT m", "PRES", "TEMP", "DEWPT", "RH %", "DIR", "KT"),
		Font = Enum.Font.Code,
		TextSize = 14,
		TextColor3 = CYAN,
	})

	local list = new("ScrollingFrame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 24),
		Size = UDim2.new(1, 0, 1, -24),
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
	}, content)
	new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }, list)

	for i = a.n, 1, -1 do -- the top of the sounding first, like a printout
		text(list, {
			LayoutOrder = a.n - i,
			Size = UDim2.new(1, -10, 0, 19),
			Font = Enum.Font.Code,
			TextSize = 14,
			Text = string.format(
				"  %5d    %7.1f    %6.1f    %6.1f    %4d    %03d    %3d",
				math.floor(a.hm[i] + 0.5),
				prof.p[i],
				prof.t[i],
				a.td[i],
				math.floor(prof.rh[i] + 0.5),
				math.floor(prof.d[i] + 0.5) % 360,
				math.floor(prof.w[i] * 0.868976 + 0.5)
			),
		})
	end
end

-- ============================== THE WINDOW ==============================

local TABS = { "SKEW-T", "HODOGRAPH", "PARAMETERS", "DATA" }
local BUILDERS = { drawSkewT, drawHodograph, drawParameters, drawData }

local gui, window, content, titleLabel
local tabButtons = {}
local state = nil

local function clearContent()
	if state then
		for _, connection in state.conns do
			connection:Disconnect()
		end
		state.conns = {}
	end
	if content then
		for _, child in content:GetChildren() do
			child:Destroy()
		end
	end
end

local function render()
	if not state then
		return
	end
	clearContent()
	for i, button in tabButtons do
		button.BackgroundColor3 = if i == state.tab then TAB_ON else TAB_OFF
	end

	if not state.a then
		text(content, {
			Size = UDim2.fromScale(1, 1),
			Text = "This balloon didn't record enough data to analyze.",
			TextColor3 = MUTED,
			TextSize = 16,
			TextXAlignment = Enum.TextXAlignment.Center,
		})
		return
	end
	BUILDERS[state.tab](content, state)
end

local function close()
	if window then
		window.Visible = false
	end
	clearContent()
	state = nil
end

local function ensure()
	if gui then
		return
	end

	gui = new("ScreenGui", { Name = "SoundingViewer", ResetOnSpawn = false }, Players.LocalPlayer:WaitForChild("PlayerGui"))
	local root = Layout.root(gui, 40)

	window = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(880, 586),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.03,
		BorderSizePixel = 0,
		Visible = false,
	}, root)
	new("UICorner", { CornerRadius = UDim.new(0, 10) }, window)
	new("UIStroke", { Color = CYAN, Transparency = 0.6, Thickness = 1.5 }, window)

	titleLabel = text(window, { Position = UDim2.fromOffset(20, 12), Size = UDim2.new(1, -80, 0, 26), Font = Enum.Font.GothamBold, TextSize = 19, TextColor3 = CYAN })

	local closeButton = new("TextButton", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 10),
		Size = UDim2.fromOffset(30, 30),
		BackgroundColor3 = TAB_OFF,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 18,
		TextColor3 = WHITE,
		Text = "X",
	}, window)
	new("UICorner", { CornerRadius = UDim.new(0, 6) }, closeButton)
	closeButton.Activated:Connect(close)

	for i, name in TABS do
		local button = new("TextButton", {
			Position = UDim2.fromOffset(20 + (i - 1) * 130, 48),
			Size = UDim2.fromOffset(124, 28),
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextColor3 = WHITE,
			Text = name,
		}, window)
		new("UICorner", { CornerRadius = UDim.new(0, 6) }, button)
		button.Activated:Connect(function()
			if state then
				state.tab = i
				render()
			end
		end)
		tabButtons[i] = button
	end

	content = new("Frame", { Position = UDim2.fromOffset(20, 88), Size = UDim2.fromOffset(840, 482), BackgroundTransparency = 1 }, window)

	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and window.Visible and input.KeyCode == Enum.KeyCode.X then
			close()
		end
	end)
end

-- Opens a flight: item is { t, site, field, sum, prof }
function SoundingViewer.open(item)
	ensure()
	state = { item = item, a = Analysis.run(item.prof), tab = 1, parcel = "ml", conns = {}, render = render }
	titleLabel.Text = item.label
		or string.format(
			"SOUNDING  -  %s  -  %s%s",
			if item.field then "FIELD BALLOON" else "SITE " .. (item.site or 0),
			dateText(item.t or 0),
			if item.sum and item.sum.complete == false then "  (lost)" else ""
		)
	window.Visible = true
	render()
end

function SoundingViewer.start()
	ensure()
end

return SoundingViewer