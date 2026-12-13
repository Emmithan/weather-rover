local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")

local EFScale = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("EFScale"))
local SoundingTab = require(script.Parent.SoundingTab)
local Layout = require(script.Parent.Layout)

local Journal = {}

local COLORS = {
	settled = Color3.fromRGB(120, 220, 150),
	unsettled = Color3.fromRGB(255, 190, 60),
	storm = Color3.fromRGB(255, 90, 80),
}
local ORDER = { "settled", "unsettled", "storm" }
local NAMES = { settled = "Settled", unsettled = "Unsettled", storm = "Storm" }

local CYAN = Color3.fromRGB(0, 220, 255)
local DARK = Color3.fromRGB(15, 20, 28)
local ROW = Color3.fromRGB(30, 38, 50)
local MUTED = Color3.fromRGB(150, 160, 175)

local GRAPH_MIN = 970 -- hPa at the bottom of the pressure graph
local GRAPH_MAX = 1016 -- hPa at the top
local GRAPH_COUNT = 40 -- readings shown in the graph

-- Makes an instance, sets its properties, and parents it
local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

local function clockText(clock: number): string
	local hours = math.floor(clock) % 24
	local minutes = math.floor((clock - math.floor(clock)) * 60)
	return string.format("%02d:%02d", hours, minutes)
end

-- Turns a saved time (seconds since 1970, UTC) into a date in the player's own time zone
local function dateText(t: number): string
	if t <= 0 then
		return "date unknown"
	end
	local ok, text = pcall(function()
		return os.date("%b %d, %Y", t)
	end)
	return if ok and text then text else "date unknown"
end

function Journal.start()
	local player = Players.LocalPlayer
	local getJournal = ReplicatedStorage:WaitForChild("GetJournal")
	local readingEvent = ReplicatedStorage:WaitForChild("ReadingCollected")

	local entries = {}
	local surveys = {}
	local tab = "log"
	local stale = true

	local gui = new("ScreenGui", { Name = "Journal", ResetOnSpawn = false }, player:WaitForChild("PlayerGui"))
	gui = Layout.root(gui, 10)

	-- Button under the credits chip
	local chip = new("TextButton", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 16, 0.5, 52),
		Size = UDim2.fromOffset(190, 44),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextColor3 = CYAN,
		Text = "JOURNAL [J]",
	}, gui)
	Layout.dock(chip, 4, "side")
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, chip)

	local window = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(540, 450),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		Visible = false,
	}, gui)
	new("UICorner", { CornerRadius = UDim.new(0, 10) }, window)

	new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 14),
		Size = UDim2.new(1, -40, 0, 24),
		Font = Enum.Font.GothamBold,
		TextSize = 20,
		TextColor3 = CYAN,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "SURVEY JOURNAL",
	}, window)

	local countLabel = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 14),
		Size = UDim2.new(1, -40, 0, 24),
		Font = Enum.Font.GothamMedium,
		TextSize = 16,
		TextColor3 = Color3.new(1, 1, 1),
		TextXAlignment = Enum.TextXAlignment.Right,
		Text = "0 readings",
	}, window)

	-- Tab buttons
	local logTab = new("TextButton", {
		Position = UDim2.fromOffset(20, 48),
		Size = UDim2.fromOffset(112, 30),
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = Color3.new(1, 1, 1),
		Text = "LOG",
	}, window)
	new("UICorner", { CornerRadius = UDim.new(0, 6) }, logTab)

	local surveysTab = new("TextButton", {
		Position = UDim2.fromOffset(120, 48),
		Size = UDim2.fromOffset(112, 30),
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = Color3.new(1, 1, 1),
		Text = "SURVEYS",
	}, window)
	new("UICorner", { CornerRadius = UDim.new(0, 6) }, surveysTab)

	local soundingsTab = new("TextButton", {
		Position = UDim2.fromOffset(220, 48),
		Size = UDim2.fromOffset(112, 30),
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = Color3.new(1, 1, 1),
		Text = "SOUNDINGS",
	}, window)
	new("UICorner", { CornerRadius = UDim.new(0, 6) }, soundingsTab)

	local forecastsTab = new("TextButton", {
		Position = UDim2.fromOffset(420, 48),
		Size = UDim2.fromOffset(96, 30),
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Color3.new(1, 1, 1),
		Text = "FORECASTS",
	}, window)
	new("UICorner", { CornerRadius = UDim.new(0, 6) }, forecastsTab)

	local patternsTab = new("TextButton", {
		Position = UDim2.fromOffset(320, 48),
		Size = UDim2.fromOffset(112, 30),
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = Color3.new(1, 1, 1),
		Text = "PATTERNS",
	}, window)
	new("UICorner", { CornerRadius = UDim.new(0, 6) }, patternsTab)

	-- Content area (rebuilt whenever the tab or the data changes)
	local content = new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 90),
		Size = UDim2.new(1, -40, 1, -128),
	}, window)

	new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 20, 1, -30),
		Size = UDim2.new(1, -40, 0, 18),
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = MUTED,
		Text = "Every survey reading is saved here. Press J to close.",
	}, window)

	local function clearContent()
		for _, child in content:GetChildren() do
			child:Destroy()
		end
	end

	local function buildLog()
		if #entries == 0 then
			new("TextLabel", {
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 1),
				Font = Enum.Font.GothamMedium,
				TextSize = 16,
				TextColor3 = MUTED,
				TextWrapped = true,
				Text = "No readings yet.\nDrive to a glowing beacon to take your first one.",
			}, content)
			return
		end

		local list = new("ScrollingFrame", {
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			BorderSizePixel = 0,
			ScrollBarThickness = 6,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
		}, content)
		new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, list)

		for i = #entries, 1, -1 do
			local entry = entries[i]
			local row = new("Frame", {
				LayoutOrder = #entries - i,
				Size = UDim2.new(1, -10, 0, 52),
				BackgroundColor3 = ROW,
				BorderSizePixel = 0,
			}, list)
			new("UICorner", { CornerRadius = UDim.new(0, 6) }, row)

			new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(12, 6),
				Size = UDim2.fromOffset(300, 18),
				Font = Enum.Font.GothamBold,
				TextSize = 14,
				TextColor3 = Color3.new(1, 1, 1),
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = if entry.ef
					then string.format("EF%d TORNADO  -  %d mph  -  %s", entry.ef, entry.mph or 0, clockText(entry.clock))
					else string.format(
						"%s  -  %s%s",
						if entry.fld then "Field launch" else "Site " .. entry.site,
						clockText(entry.clock),
						if entry.bal then "  -  BALLOON " .. entry.bal.top .. " studs" else ""
					),
			}, row)

			new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(12, 28),
				Size = UDim2.new(1, -24, 0, 18),
				Font = Enum.Font.Gotham,
				TextSize = 13,
				TextColor3 = Color3.fromRGB(190, 200, 210),
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = string.format(
					"%.1f °C   |   %.1f hPa   |   %.1f m/s   |   %d studs",
					entry.temp,
					entry.pres,
					entry.wind,
					entry.alt
				),
			}, row)

			new("TextLabel", {
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -12, 0, 6),
				Size = UDim2.fromOffset(120, 18),
				Font = Enum.Font.GothamBold,
				TextSize = 13,
				TextColor3 = COLORS[entry.cond],
				TextXAlignment = Enum.TextXAlignment.Right,
				Text = string.upper(NAMES[entry.cond]),
			}, row)
		end
	end

	local function buildSurveys()
		if #surveys == 0 then
			new("TextLabel", {
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 1),
				Font = Enum.Font.GothamMedium,
				TextSize = 16,
				TextColor3 = MUTED,
				TextWrapped = true,
				Text = "No surveys yet.\nAfter a tornado lifts, drive along its path to survey the damage.",
			}, content)
			return
		end

		-- A summary of everything you've surveyed
		local total, strongest = 0, -1
		for _, entry in surveys do
			total += entry.pay
			strongest = math.max(strongest, entry.ef)
		end
		new("TextLabel", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 20),
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextColor3 = CYAN,
			TextXAlignment = Enum.TextXAlignment.Left,
			Text = string.format("%d surveys  -  %d credits earned  -  strongest: EF%d", #surveys, total, strongest),
		}, content)

		local list = new("ScrollingFrame", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 26),
			Size = UDim2.new(1, 0, 1, -26),
			BorderSizePixel = 0,
			ScrollBarThickness = 6,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
		}, content)
		new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, list)

		for i = #surveys, 1, -1 do
			local entry = surveys[i]
			local info = EFScale.get(entry.ef)

			local row = new("Frame", {
				LayoutOrder = #surveys - i,
				Size = UDim2.new(1, -10, 0, 52),
				BackgroundColor3 = ROW,
				BorderSizePixel = 0,
			}, list)
			new("UICorner", { CornerRadius = UDim.new(0, 6) }, row)
			new("Frame", { Size = UDim2.new(0, 5, 1, 0), BackgroundColor3 = info.color, BorderSizePixel = 0 }, row)

			new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(16, 6),
				Size = UDim2.fromOffset(300, 18),
				Font = Enum.Font.GothamBold,
				TextSize = 14,
				TextColor3 = info.color,
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = info.name .. " TORNADO SURVEY",
			}, row)
			new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(16, 28),
				Size = UDim2.new(1, -150, 0, 18),
				Font = Enum.Font.Gotham,
				TextSize = 13,
				TextColor3 = Color3.fromRGB(190, 200, 210),
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = string.format(
					"%d studs long  |  %d wide%s",
					entry.len,
					entry.w,
					if entry.mph then string.format("  |  %d mph", math.floor(entry.mph + 0.5)) else ""
				),
			}, row)
			new("TextLabel", {
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -12, 0, 6),
				Size = UDim2.fromOffset(130, 18),
				Font = Enum.Font.GothamBold,
				TextSize = 13,
				TextColor3 = CYAN,
				TextXAlignment = Enum.TextXAlignment.Right,
				Text = string.format("+%d credits", entry.pay),
			}, row)
			new("TextLabel", {
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -12, 0, 28),
				Size = UDim2.fromOffset(130, 18),
				Font = Enum.Font.Gotham,
				TextSize = 12,
				TextColor3 = MUTED,
				TextXAlignment = Enum.TextXAlignment.Right,
				Text = dateText(entry.t),
			}, row)
		end
	end

	local function buildPatterns()
		if #entries == 0 then
			new("TextLabel", {
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 1),
				Font = Enum.Font.GothamMedium,
				TextSize = 16,
				TextColor3 = MUTED,
				TextWrapped = true,
				Text = "Patterns appear once you've taken some readings.\nTry surveying in calm weather and near storms.",
			}, content)
			return
		end

		-- Averages for each kind of weather
		local stats = {}
		for _, cond in ORDER do
			stats[cond] = { n = 0, temp = 0, pres = 0, wind = 0 }
		end
		for _, entry in entries do
			local s = stats[entry.cond]
			s.n += 1
			s.temp += entry.temp
			s.pres += entry.pres
			s.wind += entry.wind
		end

		for index, cond in ORDER do
			local s = stats[cond]
			local row = new("Frame", {
				Position = UDim2.fromOffset(0, (index - 1) * 58),
				Size = UDim2.new(1, 0, 0, 52),
				BackgroundColor3 = ROW,
				BorderSizePixel = 0,
			}, content)
			new("UICorner", { CornerRadius = UDim.new(0, 6) }, row)

			new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(12, 6),
				Size = UDim2.new(1, -24, 0, 18),
				Font = Enum.Font.GothamBold,
				TextSize = 14,
				TextColor3 = COLORS[cond],
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = string.format("%s  (%d reading%s)", NAMES[cond], s.n, if s.n == 1 then "" else "s"),
			}, row)

			new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(12, 28),
				Size = UDim2.new(1, -24, 0, 18),
				Font = Enum.Font.Gotham,
				TextSize = 13,
				TextColor3 = Color3.fromRGB(190, 200, 210),
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = if s.n > 0
					then string.format(
						"avg  %.1f °C   |   %.1f hPa   |   %.1f m/s",
						s.temp / s.n,
						s.pres / s.n,
						s.wind / s.n
					)
					else "no readings yet",
			}, row)
		end

		-- Something the data says
		local insight = "Take readings in different weather to reveal patterns."
		if stats.settled.n > 0 and stats.storm.n > 0 then
			local drop = stats.settled.pres / stats.settled.n - stats.storm.pres / stats.storm.n
			insight = string.format("Your storm readings average %.0f hPa lower than settled ones.", drop)
		elseif stats.settled.n > 0 and stats.unsettled.n > 0 then
			local drop = stats.settled.pres / stats.settled.n - stats.unsettled.pres / stats.unsettled.n
			insight = string.format("Unsettled weather reads about %.0f hPa lower than settled. Watch for the drop.", drop)
		end

		new("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 178),
			Size = UDim2.new(1, 0, 0, 20),
			Font = Enum.Font.GothamMedium,
			TextSize = 14,
			TextColor3 = CYAN,
			TextXAlignment = Enum.TextXAlignment.Left,
			Text = insight,
		}, content)

		-- Pressure graph of the most recent readings, colored by conditions
		local shown = math.min(#entries, GRAPH_COUNT)
		new("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 206),
			Size = UDim2.new(1, 0, 0, 16),
			Font = Enum.Font.Gotham,
			TextSize = 12,
			TextColor3 = MUTED,
			TextXAlignment = Enum.TextXAlignment.Left,
			Text = string.format("Pressure at your last %d readings (oldest to newest)", shown),
		}, content)

		local graph = new("Frame", {
			Position = UDim2.fromOffset(0, 226),
			Size = UDim2.new(1, 0, 0, 80),
			BackgroundColor3 = Color3.fromRGB(40, 48, 60),
			BackgroundTransparency = 0.4,
			BorderSizePixel = 0,
		}, content)

		for i = 1, shown do
			local entry = entries[#entries - shown + i]
			local height = math.clamp((entry.pres - GRAPH_MIN) / (GRAPH_MAX - GRAPH_MIN), 0.04, 1)
			new("Frame", {
				AnchorPoint = Vector2.new(0, 1),
				Position = UDim2.new((i - 1) / shown, 0, 1, 0),
				Size = UDim2.new(1 / shown, -2, height, 0),
				BackgroundColor3 = COLORS[entry.cond],
				BorderSizePixel = 0,
			}, graph)
		end
	end

	local function buildForecasts()
		local days = {}
		local raw = ReplicatedStorage:GetAttribute("ForecastVerification")
		if type(raw) == "string" and raw ~= "" then
			local ok, data = pcall(function()
				return HttpService:JSONDecode(raw)
			end)
			if ok and type(data) == "table" then
				days = data
			end
		end

		if #days == 0 then
			new("TextLabel", {
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 1),
				Font = Enum.Font.GothamMedium,
				TextSize = 16,
				TextColor3 = MUTED,
				TextWrapped = true,
				Text = "No forecast has been scored yet.\nAt 6:00 each day the outlook is compared with the storms and tornadoes that happened.",
			}, content)
			return
		end

		local list = new("ScrollingFrame", {
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			BorderSizePixel = 0,
			ScrollBarThickness = 6,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
		}, content)
		new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, list)

		local gradeColor = {
			A = Color3.fromRGB(120, 220, 150), B = Color3.fromRGB(170, 225, 110), C = Color3.fromRGB(255, 205, 60),
			D = Color3.fromRGB(255, 150, 50), F = Color3.fromRGB(255, 90, 80),
		}
		for i = #days, 1, -1 do
			local d = days[i]
			local row = new("Frame", { LayoutOrder = #days - i, Size = UDim2.new(1, -10, 0, 52), BackgroundColor3 = ROW, BorderSizePixel = 0 }, list)
			new("UICorner", { CornerRadius = UDim.new(0, 6) }, row)
			new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(12, 0),
				Size = UDim2.fromOffset(50, 52),
				Font = Enum.Font.GothamBold,
				TextSize = 30,
				TextColor3 = gradeColor[d.grade],
				Text = d.grade,
			}, row)
			new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(70, 6),
				Size = UDim2.new(1, -80, 0, 18),
				Font = Enum.Font.GothamBold,
				TextSize = 14,
				TextColor3 = Color3.new(1, 1, 1),
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = string.format("DAY %d  -  SCORE %d", d.day, d.score),
			}, row)
			new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(70, 28),
				Size = UDim2.new(1, -80, 0, 18),
				Font = Enum.Font.Gotham,
				TextSize = 12,
				TextColor3 = Color3.fromRGB(190, 200, 210),
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = string.format(
					"%d events%s  |  %d%% caught  |  %d%% of elevated areas had nothing",
					d.events,
					if d.maxEF then string.format(" (%d tornado%s, up to EF%d)", d.tornadoes, if d.tornadoes == 1 then "" else "es", d.maxEF) else "",
					d.pod,
					d.far
				),
			}, row)
		end
	end

	local function refresh()
		stale = false
		countLabel.Text = if tab == "surveys"
			then string.format("%d survey%s", #surveys, if #surveys == 1 then "" else "s")
			elseif tab == "soundings" then SoundingTab.summary()
			elseif tab == "forecasts" then "forecast scores"
			else string.format("%d reading%s", #entries, if #entries == 1 then "" else "s")
			
		local active = Color3.fromRGB(0, 150, 190)
		local idle = Color3.fromRGB(45, 55, 70)
		logTab.BackgroundColor3 = if tab == "log" then active else idle
		surveysTab.BackgroundColor3 = if tab == "surveys" then active else idle
		soundingsTab.BackgroundColor3 = if tab == "soundings" then active else idle
		patternsTab.BackgroundColor3 = if tab == "patterns" then active else idle
		forecastsTab.BackgroundColor3 = if tab == "forecasts" then active else idle

		clearContent()
		if tab == "log" then
			buildLog()
		elseif tab == "surveys" then
			buildSurveys()
		elseif tab == "soundings" then
			SoundingTab.build(content, refresh)
		elseif tab == "forecasts" then 
			buildForecasts()
		else
			buildPatterns()
		end
	end

	local function toggle()
		window.Visible = not window.Visible
		if window.Visible and stale then
			refresh()
		end
	end

	logTab.Activated:Connect(function()
		tab = "log"
		refresh()
	end)
	surveysTab.Activated:Connect(function()
		tab = "surveys"
		refresh()
	end)
	soundingsTab.Activated:Connect(function()
		tab = "soundings"
		SoundingTab.reset()
		refresh()
	end)
	patternsTab.Activated:Connect(function()
		tab = "patterns"
		refresh()
	end)
	forecastsTab.Activated:Connect(function()
		tab = "forecasts"
		refresh()
	end)
	ReplicatedStorage:GetAttributeChangedSignal("ForecastVerification"):Connect(function()
		if window.Visible and tab == "forecasts" then
			refresh()
		end
	end)
	chip.Activated:Connect(toggle)
	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.J then
			toggle()
		end
	end)

	-- New readings are added as they happen
	readingEvent.OnClientEvent:Connect(function(reading)
		table.insert(entries, {
			t = reading.time or os.time(),
			site = reading.siteId,
			temp = reading.temperature,
			pres = reading.pressure,
			wind = reading.wind,
			alt = math.floor(reading.altitude + 0.5),
			cond = reading.conditions,
			clock = reading.clock or 0,
			bal = if reading.balloon then { top = math.floor(reading.balloon.top + 0.5) } else nil,
			fld = reading.field,
		})
		stale = true
		if window.Visible then
			refresh()
		end
	end)

	-- Load the saved log (the server answers nothing until the player's data has loaded)
	task.spawn(function()
		for _ = 1, 30 do
			local ok, saved = pcall(function()
				return getJournal:InvokeServer()
			end)
			if ok and saved then
				-- Readings taken while we were loading stay at the end
				local fresh = entries
				entries = saved
				for _, entry in fresh do
					table.insert(entries, entry)
				end
				stale = true
				if window.Visible then
					refresh()
				end
				return
			end
			task.wait(1)
		end
	end)

	-- Tornado intercepts show up in the log as soon as they're transmitted
	task.spawn(function()
		local tornadoReport = ReplicatedStorage:WaitForChild("TornadoReport")
		tornadoReport.OnClientEvent:Connect(function(r)
			if r.kind == "transmitted" or r.kind == "recovered" then
				table.insert(entries, {
					t = os.time(),
					site = 0,
					temp = r.temp or 0,
					pres = r.pres or 1000,
					wind = r.peak * 0.44704,
					alt = math.floor((r.alt or 0) + 0.5),
					cond = "storm",
					clock = r.clock or 0,
					ef = r.ef,
					mph = r.peak,
				})
				stale = true
				if window.Visible then
					refresh()
				end
			end
		end)
	end)

		-- A completed survey shows up as soon as it's paid
	task.spawn(function()
		local surveyReport = ReplicatedStorage:WaitForChild("SurveyReport")
		surveyReport.OnClientEvent:Connect(function(r)
			if r.kind == "complete" then
				table.insert(surveys, {
					t = r.t or os.time(),
					ef = r.ef,
					len = r.length,
					w = r.width,
					mph = r.mph,
					pay = r.credits,
				})
				stale = true
				if window.Visible then
					refresh()
				end
			end
		end)
	end)

	-- Load the saved surveys (the server answers nothing until the player's data has loaded)
	task.spawn(function()
		local getSurveys = ReplicatedStorage:WaitForChild("GetSurveys")
		for _ = 1, 30 do
			local ok, saved = pcall(function()
				return getSurveys:InvokeServer()
			end)
			if ok and saved then
				-- Surveys finished while we were loading stay at the end
				local fresh = surveys
				surveys = saved
				for _, entry in fresh do
					table.insert(surveys, entry)
				end
				stale = true
				if window.Visible then
					refresh()
				end
				return
			end
			task.wait(1)
		end
	end)

	-- Balloon soundings: the saved ones load at start, and each new flight is added as it arrives
	SoundingTab.start(function()
		if window.Visible and tab == "soundings" then
			refresh()
		end
	end)

	refresh()
end

return Journal