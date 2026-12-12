local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Sounding = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Sounding"))
local SoundingViewer = require(script.Parent.SoundingViewer)

local SoundingTab = {}

local MAX_SAVED = 12
local MAX_UNSAVED = 6 -- this session's flights that stay listed until they're saved
local REPLAY_SECONDS = 9
local MESSAGE_SECONDS = 4

local CYAN = Color3.fromRGB(0, 220, 255)
local ROW = Color3.fromRGB(30, 38, 50)
local PANEL = Color3.fromRGB(26, 32, 42)
local MUTED = Color3.fromRGB(150, 160, 175)
local AMBER = Color3.fromRGB(255, 190, 60)
local GREEN = Color3.fromRGB(120, 220, 150)
local RED = Color3.fromRGB(255, 100, 90)
local CLOUD = Color3.fromRGB(190, 200, 214)
local ORANGE = Color3.fromRGB(255, 140, 50)
local BUTTON = Color3.fromRGB(45, 55, 70)
local SAVE = Color3.fromRGB(0, 150, 190)

-- A flight: { t, site, field, sum (what it found), prof (the whole profile), saved, recent }
local items = {}
local viewing = nil
local message, messageAt = "", 0
local changed: (() -> ())? = nil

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
	return new("TextLabel", props, parent)
end

-- A thin line between two points, in pixels
local function line(parent: Instance, x1: number, y1: number, x2: number, y2: number, color: Color3, thickness: number): Frame
	local dx, dy = x2 - x1, y2 - y1
	return new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2),
		Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 1, thickness),
		Rotation = math.deg(math.atan2(dy, dx)),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
	}, parent)
end

local function windColor(mph: number): Color3
	return Color3.fromRGB(80, 170, 255):Lerp(Color3.fromRGB(255, 140, 50), math.clamp(mph / 60, 0, 1))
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

-- What a flight found, as colored chips
local function findingsOf(sum)
	local list = {}
	if sum.inversion then
		table.insert(list, { "TEMPERATURE INVERSION", AMBER, string.format("warming from %d studs", math.floor((sum.inversionBase or 0) + 0.5)) })
	end
	if sum.cloudBase then
		table.insert(list, { "CLOUD LAYER", CLOUD, string.format("%d - %d studs", math.floor(sum.cloudBase + 0.5), math.floor((sum.cloudTop or sum.cloudBase) + 0.5)) })
	end
	if sum.jet then
		table.insert(list, { "LOW-LEVEL JET", ORANGE, string.format("%d mph at %d studs", math.floor((sum.jetWind or sum.maxWind)+ 0.5), math.floor((sum.jetH or sum.maxWindH) + 0.5)) })
	elseif sum.shearFlag then
		table.insert(list, { "STRONG WIND SHEAR", ORANGE, "winds change fast with height" })
	end
	if sum.storm then
		table.insert(list, { "STORM COLUMN", RED, "flew through a severe storm" })
	end
	return list
end

local function shortFindings(sum): string
	local parts = {}
	if sum.inversion then
		table.insert(parts, "inversion")
	end
	if sum.cloudBase then
		table.insert(parts, "cloud")
	end
	if sum.jet then
		table.insert(parts, "jet")
	elseif sum.shearFlag then
		table.insert(parts, "shear")
	end
	if sum.storm then
		table.insert(parts, "storm")
	end
	return if #parts > 0 then table.concat(parts, ", ") else "quiet"
end

-- Adds this session's flight to the list (it stays until it's saved or pushed out by newer ones)
function SoundingTab.add(reading)
	if not (reading.balloon and reading.profile and reading.time) then
		return
	end
	for _, item in items do
		if item.t == reading.time then
			return
		end
	end

	table.insert(items, {
		t = reading.time,
		site = reading.siteId or 0,
		field = reading.field == true,
		sum = reading.balloon,
		prof = reading.profile,
		saved = false,
		recent = true,
	})

	-- Only the newest few unsaved flights are kept
	table.sort(items, function(a, b)
		return a.t > b.t
	end)
	local unsaved = 0
	for index = #items, 1, -1 do
		local item = items[index]
		if not item.saved then
			unsaved += 1
		end
	end
	for index = #items, 1, -1 do
		if unsaved <= MAX_UNSAVED then
			break
		end
		if not items[index].saved and items[index] ~= viewing then
			table.remove(items, index)
			unsaved -= 1
		end
	end
end

-- Asks the server to keep a flight's profile
function SoundingTab.save(t: number): (boolean, string)
	local remote = ReplicatedStorage:WaitForChild("SaveSounding", 5)
	if not remote then
		return false, "Saving isn't available"
	end

	local ok, success, msg = pcall(function()
		return remote:InvokeServer(t)
	end)
	if not ok then
		return false, "Couldn't reach the server"
	end

	if success then
		for _, item in items do
			if item.t == t then
				item.saved = true
			end
		end
	end
	return success, msg or ""
end

function SoundingTab.unsave(t: number): boolean
	local remote = ReplicatedStorage:WaitForChild("DeleteSounding", 5)
	if not remote then
		return false
	end

	local ok, success = pcall(function()
		return remote:InvokeServer(t)
	end)
	if not (ok and success) then
		return false
	end

	for index, item in items do
		if item.t == t then
			item.saved = false
			if not item.recent then
				table.remove(items, index)
			end
			break
		end
	end
	return true
end

function SoundingTab.summary(): string
	local saved = 0
	for _, item in items do
		if item.saved then
			saved += 1
		end
	end
	return string.format("%d saved", saved)
end

-- Back to the list the next time the tab opens
function SoundingTab.reset()
	viewing = nil
end

-- Loads the saved flights and listens for new ones. callback runs whenever the tab should redraw.
function SoundingTab.start(callback: () -> ())
	changed = callback

	task.spawn(function()
		local getSoundings = ReplicatedStorage:WaitForChild("GetSoundings")
		for _ = 1, 30 do
			local ok, saved = pcall(function()
				return getSoundings:InvokeServer()
			end)
			if ok and saved then
				for _, record in saved do
					local known = false
					for _, item in items do
						if item.t == record.t then
							item.saved = true
							known = true
						end
					end
					if not known then
						table.insert(items, {
							t = record.t,
							site = record.site or 0,
							field = record.fld == true,
							sum = record.sum,
							prof = record.p,
							saved = true,
							recent = false,
						})
					end
				end
				if changed then
					changed()
				end
				return
			end
			task.wait(1)
		end
	end)

	task.spawn(function()
		local readingEvent = ReplicatedStorage:WaitForChild("ReadingCollected")
		readingEvent.OnClientEvent:Connect(function(reading)
			SoundingTab.add(reading)
			if changed then
				changed()
			end
		end)
	end)
end

-- Saves or removes a flight from the list, then redraws
local function toggle(item, refresh: () -> ())
	task.spawn(function()
		if item.saved then
			if not SoundingTab.unsave(item.t) then
				message, messageAt = "Couldn't remove it", os.clock()
			end
		else
			local ok, msg = SoundingTab.save(item.t)
			if not ok then
				message, messageAt = msg, os.clock()
			end
		end
		refresh()
	end)
end

-- The list of flights
local function buildList(content: Frame, refresh: () -> ())
	table.sort(items, function(a, b)
		return a.t > b.t
	end)

	local saved = 0
	for _, item in items do
		if item.saved then
			saved += 1
		end
	end

	text(content, {
		Size = UDim2.new(1, 0, 0, 18),
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = CYAN,
		Text = string.format("%d / %d saved  -  click a flight to replay it", saved, MAX_SAVED),
	})
	if message ~= "" and os.clock() - messageAt < MESSAGE_SECONDS then
		text(content, {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 0, 0, 0),
			Size = UDim2.fromOffset(300, 18),
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = AMBER,
			TextXAlignment = Enum.TextXAlignment.Right,
			Text = message,
		})
	end

	if #items == 0 then
		text(content, {
			Size = UDim2.fromScale(1, 1),
			TextSize = 16,
			TextColor3 = MUTED,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Center,
			Text = "No soundings yet.\nLaunch a balloon from a weather station, then keep its profile to replay it here.",
		})
		return
	end

	local list = new("ScrollingFrame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 24),
		Size = UDim2.new(1, 0, 1, -24),
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
	}, content)
	new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, list)

	for order, item in items do
		local sum = item.sum
		local row = new("TextButton", {
			LayoutOrder = order,
			Size = UDim2.new(1, -10, 0, 52),
			BackgroundColor3 = ROW,
			BorderSizePixel = 0,
			AutoButtonColor = true,
			Text = "",
		}, list)
		new("UICorner", { CornerRadius = UDim.new(0, 6) }, row)
		new("Frame", { Size = UDim2.new(0, 5, 1, 0), BackgroundColor3 = if sum.complete then CYAN else AMBER, BorderSizePixel = 0 }, row)

		text(row, {
			Position = UDim2.fromOffset(16, 6),
			Size = UDim2.new(1, -150, 0, 18),
			Font = Enum.Font.GothamBold,
			TextSize = 14,
			TextColor3 = Color3.new(1, 1, 1),
			Text = (if item.field then "FIELD BALLOON" else "SITE " .. item.site .. " SOUNDING") .. (if sum.complete then "" else "  (lost)"),
		})
		text(row, {
			Position = UDim2.fromOffset(16, 28),
			Size = UDim2.new(1, -150, 0, 18),
			TextSize = 13,
			TextColor3 = Color3.fromRGB(190, 200, 210),
			Text = string.format("%d studs  |  %s", math.floor(sum.top + 0.5), shortFindings(sum)),
		})
		text(row, {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -12, 0, 5),
			Size = UDim2.fromOffset(120, 16),
			TextSize = 12,
			TextColor3 = MUTED,
			TextXAlignment = Enum.TextXAlignment.Right,
			Text = dateText(item.t),
		})

		local keep = new("TextButton", {
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.new(1, -10, 1, -5),
			Size = UDim2.fromOffset(74, 20),
			BackgroundColor3 = if item.saved then Color3.fromRGB(60, 120, 80) else SAVE,
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextColor3 = Color3.new(1, 1, 1),
			Text = if item.saved then "SAVED" else "SAVE",
			ZIndex = 2,
		}, row)
		new("UICorner", { CornerRadius = UDim.new(0, 4) }, keep)
		keep.Activated:Connect(function()
			toggle(item, refresh)
		end)

		row.Activated:Connect(function()
			SoundingViewer.open(item)
		end)
	end
end

-- A flight replayed: the profile draws upward as a simulated balloon climbs, and you can drag to scrub
local function buildReplay(content: Frame, item, refresh: () -> ())
	local sum, prof = item.sum, item.prof
	local n = #prof.h

	local back = new("TextButton", {
		Size = UDim2.fromOffset(72, 22),
		BackgroundColor3 = BUTTON,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Color3.new(1, 1, 1),
		Text = "< BACK",
	}, content)
	new("UICorner", { CornerRadius = UDim.new(0, 5) }, back)
	back.Activated:Connect(function()
		viewing = nil
		refresh()
	end)

	text(content, {
		Position = UDim2.fromOffset(82, 0),
		Size = UDim2.new(1, -82, 0, 22),
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = if sum.complete then Color3.new(1, 1, 1) else AMBER,
		Text = string.format(
			"%s  -  %s%s",
			if item.field then "FIELD BALLOON" else "SITE " .. item.site,
			dateText(item.t),
			if sum.complete then "" else "  (lost)"
		),
	})

	if n < 2 then
		text(content, {
			Position = UDim2.fromOffset(0, 40),
			Size = UDim2.new(1, 0, 0, 40),
			TextSize = 14,
			TextColor3 = MUTED,
			TextWrapped = true,
			Text = "This balloon was lost before it recorded a profile.",
		})
		return
	end

	local CW, CH, WW = 200, 176, 96
	local top = math.max(prof.h[n], 40)
	local tmin, tmax, wmax = math.huge, -math.huge, 10
	for i = 1, n do
		tmin = math.min(tmin, prof.t[i])
		tmax = math.max(tmax, prof.t[i])
		wmax = math.max(wmax, prof.w[i])
	end
	tmin -= 2
	tmax += 2

	local function px(t: number): number
		return (t - tmin) / (tmax - tmin) * CW
	end
	local function py(h: number): number
		return CH - h / top * CH
	end

	-- Temperature chart: height up the side, temperature across
	local chart = new("Frame", {
		Position = UDim2.fromOffset(0, 30),
		Size = UDim2.fromOffset(CW, CH),
		BackgroundColor3 = PANEL,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Active = true,
	}, content)

	if sum.cloudBase and sum.cloudTop then
		local y1, y2 = py(math.min(sum.cloudTop, top)), py(sum.cloudBase)
		new("Frame", {
			Position = UDim2.fromOffset(0, y1),
			Size = UDim2.fromOffset(CW, math.max(y2 - y1, 4)),
			BackgroundColor3 = CLOUD,
			BackgroundTransparency = 0.7,
			BorderSizePixel = 0,
		}, chart)
		text(chart, { Position = UDim2.fromOffset(4, y1 + 1), Size = UDim2.fromOffset(60, 12), Font = Enum.Font.GothamBold, TextSize = 10, TextColor3 = CLOUD, Text = "CLOUD" })
	end
	if tmin < 0 and tmax > 0 then
		line(chart, px(0), 0, px(0), CH, CYAN, 1)
		text(chart, { Position = UDim2.fromOffset(px(0) + 3, CH - 14), Size = UDim2.fromOffset(40, 12), TextSize = 10, TextColor3 = CYAN, Text = "0 °C" })
	end

	local segments = {}
	for i = 1, n - 1 do
		segments[i] = line(chart, px(prof.t[i]), py(prof.h[i]), px(prof.t[i + 1]), py(prof.h[i + 1]), AMBER, 3)
	end

	text(chart, { Position = UDim2.fromOffset(4, 2), Size = UDim2.fromOffset(100, 12), TextSize = 10, TextColor3 = MUTED, Text = string.format("%d studs", top) })

	local cursorLine = new("Frame", { Size = UDim2.fromOffset(CW, 1), BackgroundColor3 = Color3.new(1, 1, 1), BackgroundTransparency = 0.35, BorderSizePixel = 0, ZIndex = 5 }, chart)
	local marker = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(10, 10),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		ZIndex = 6,
	}, chart)
	new("UICorner", { CornerRadius = UDim.new(1, 0) }, marker)
	new("UIStroke", { Color = AMBER, Thickness = 2 }, marker)

	text(content, { Position = UDim2.fromOffset(0, 208), Size = UDim2.fromOffset(100, 12), TextSize = 10, TextColor3 = MUTED, Text = string.format("%d °C", math.floor(tmin + 0.5)) })
	text(content, { Position = UDim2.fromOffset(CW - 100, 208), Size = UDim2.fromOffset(100, 12), TextSize = 10, TextColor3 = MUTED, TextXAlignment = Enum.TextXAlignment.Right, Text = string.format("%d °C", math.floor(tmax + 0.5)) })

	-- Wind chart: one bar per observation
	local windChart = new("Frame", {
		Position = UDim2.fromOffset(208, 30),
		Size = UDim2.fromOffset(WW, CH),
		BackgroundColor3 = PANEL,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Active = true,
	}, content)
	local bars = {}
	local barHeight = math.max(CH / n - 1, 2)
	for i = 1, n do
		bars[i] = new("Frame", {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromOffset(0, py(prof.h[i])),
			Size = UDim2.fromOffset(math.max(prof.w[i] / wmax * WW, 2), barHeight),
			BackgroundColor3 = windColor(prof.w[i]),
			BorderSizePixel = 0,
		}, windChart)
	end
	local windCursor = new("Frame", { Size = UDim2.fromOffset(WW, 1), BackgroundColor3 = Color3.new(1, 1, 1), BackgroundTransparency = 0.35, BorderSizePixel = 0, ZIndex = 5 }, windChart)
	text(content, { Position = UDim2.fromOffset(208, 208), Size = UDim2.fromOffset(WW, 12), TextSize = 10, TextColor3 = MUTED, Text = string.format("wind 0 - %d mph", math.floor(wmax + 0.5)) })

	-- What the balloon read at the cursor
	local readout = new("Frame", {
		Position = UDim2.fromOffset(312, 30),
		Size = UDim2.fromOffset(188, CH),
		BackgroundColor3 = PANEL,
		BorderSizePixel = 0,
	}, content)
	local names = { "ALTITUDE", "TEMPERATURE", "PRESSURE", "WIND", "HUMIDITY" }
	local values = {}
	for i, name in names do
		text(readout, { Position = UDim2.fromOffset(10, 8 + (i - 1) * 30), Size = UDim2.new(1, -20, 0, 12), Font = Enum.Font.GothamBold, TextSize = 10, TextColor3 = MUTED, Text = name })
		values[i] = text(readout, { Position = UDim2.fromOffset(10, 20 + (i - 1) * 30), Size = UDim2.new(1, -20, 0, 16), Font = Enum.Font.GothamBold, TextSize = 15, TextColor3 = Color3.new(1, 1, 1), Text = "" })
	end
	local status = text(readout, { Position = UDim2.fromOffset(10, 157), Size = UDim2.new(1, -20, 0, 14), Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = CLOUD, Text = "" })

	local function valueAt(list, alt: number): number
		if alt <= prof.h[1] then
			return list[1]
		end
		for i = 1, n - 1 do
			if alt <= prof.h[i + 1] then
				local span = prof.h[i + 1] - prof.h[i]
				local f = if span > 0 then (alt - prof.h[i]) / span else 0
				return list[i] + (list[i + 1] - list[i]) * f
			end
		end
		return list[n]
	end

	local function nearest(alt: number): number
		local best, distance = 1, math.huge
		for i = 1, n do
			local d = math.abs(prof.h[i] - alt)
			if d < distance then
				best, distance = i, d
			end
		end
		return best
	end

	local cur = top
	local playing = false
	local playButton

	local function setCursor(alt: number)
		cur = math.clamp(alt, 0, top)
		local y = py(cur)
		cursorLine.Position = UDim2.fromOffset(0, y)
		windCursor.Position = UDim2.fromOffset(0, y)

		for i, segment in segments do
			segment.Visible = prof.h[i + 1] <= cur
		end
		for i, bar in bars do
			bar.Visible = prof.h[i] <= cur
		end

		local t = valueAt(prof.t, cur)
		marker.Position = UDim2.fromOffset(px(t), y)

		local index = nearest(cur)
		values[1].Text = string.format("%d studs", math.floor(cur + 0.5))
		values[2].Text = string.format("%.1f °C", t)
		values[3].Text = string.format("%.1f hPa", valueAt(prof.p, cur))
		values[4].Text = string.format("%d mph from the %s", math.floor(valueAt(prof.w, cur) + 0.5), Sounding.compass(prof.d[index]))
		values[5].Text = string.format("%d %%", math.floor(valueAt(prof.rh, cur) + 0.5))

		local note = ""
		if sum.cloudBase and sum.cloudTop and cur >= sum.cloudBase and cur <= sum.cloudTop then
			note = "INSIDE CLOUD"
		elseif sum.jet and math.abs(cur - sum.maxWindH) < 40 then
			note = "LOW-LEVEL JET"
		elseif sum.inversion and sum.inversionBase and cur >= sum.inversionBase and cur <= sum.inversionBase + 40 then
			note = "INVERSION LAYER"
		end
		status.Text = note
	end

	-- Drag on either chart to scrub through the flight
	local dragging = false
	local function fromInput(input: InputObject)
		local y = input.Position.Y - chart.AbsolutePosition.Y
		playing = false
		if playButton then
			playButton.Text = "REPLAY"
		end
		setCursor((1 - math.clamp(y / chart.AbsoluteSize.Y, 0, 1)) * top)
	end
	for _, frame in { chart, windChart } do
		frame.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				fromInput(input)
			end
		end)
		frame.InputChanged:Connect(function(input)
			if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
				fromInput(input)
			end
		end)
		frame.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = false
			end
		end)
	end

	playButton = new("TextButton", {
		Position = UDim2.fromOffset(0, 224),
		Size = UDim2.fromOffset(100, 24),
		BackgroundColor3 = SAVE,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Color3.new(1, 1, 1),
		Text = "REPLAY",
	}, content)
	new("UICorner", { CornerRadius = UDim.new(0, 5) }, playButton)
	playButton.Activated:Connect(function()
		cur = 0
		playing = true
		playButton.Text = "PLAYING..."
		setCursor(0)
	end)
	text(content, { Position = UDim2.fromOffset(110, 224), Size = UDim2.fromOffset(390, 24), TextSize = 12, TextColor3 = MUTED, Text = "Press replay to watch the balloon climb, or drag on a chart to scrub." })

	-- What it found
	local findings = findingsOf(sum)
	if #findings == 0 then
		findings = { { "NOTHING UNUSUAL", GREEN, "a quiet atmosphere" } }
	end
	local chips = new("Frame", { Position = UDim2.fromOffset(0, 254), Size = UDim2.new(1, 0, 0, 68), BackgroundTransparency = 1 }, content)
	new("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Wraps = true, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, chips)
	for index, f in findings do
		local chip = new("Frame", { LayoutOrder = index, Size = UDim2.fromOffset(160, 30), BackgroundColor3 = ROW, BorderSizePixel = 0 }, chips)
		new("UICorner", { CornerRadius = UDim.new(0, 5) }, chip)
		new("Frame", { Size = UDim2.new(0, 4, 1, 0), BackgroundColor3 = f[2], BorderSizePixel = 0 }, chip)
		text(chip, { Position = UDim2.fromOffset(10, 2), Size = UDim2.new(1, -14, 0, 14), Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = f[2], Text = f[1] })
		text(chip, { Position = UDim2.fromOffset(10, 16), Size = UDim2.new(1, -14, 0, 12), TextSize = 10, TextColor3 = MUTED, Text = f[3] })
	end

	setCursor(top)

	-- The replay climbs at a steady rate; this connection removes itself when the tab is redrawn
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function(dt)
		if not chart.Parent then
			connection:Disconnect()
			return
		end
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
	end)
end

-- Draws the SOUNDINGS tab into the Journal's content area
function SoundingTab.build(content: Frame, refresh: () -> ())
	if viewing then
		buildReplay(content, viewing, refresh)
	else
		buildList(content, refresh)
	end
end

return SoundingTab