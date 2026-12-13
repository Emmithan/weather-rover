local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local WorldGen = require(Shared:WaitForChild("WorldGen"))
local MapData = require(script.Parent.MapData)
local Minimap = require(script.Parent.Minimap)
local Layers = require(script.Parent.MapLayers)

local BalloonMap = {}

local CYAN = Color3.fromRGB(0, 220, 255)
local WHITE = Color3.new(1, 1, 1)
local AMBER = Color3.fromRGB(255, 180, 50)
local OUTLINE = Color3.fromRGB(10, 14, 20)

local STATION_EAST = 9 -- must match OFFSET_X in Stations.luau
local ICON_NUDGE = 7 -- pixels the icon is shifted east of the beacon, so the two never sit on top of each other
local SCAN_EVERY = 0.25

local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

function BalloonMap.start()
	task.spawn(function()
		-- The minimap builds its map layer when it starts
		while not Minimap.content do
			task.wait(0.25)
		end
		local content = Minimap.content
		local size = WorldGen.SIZE
		local half = size / 2
		local localPlayer = Players.LocalPlayer

		local function at(x: number, z: number): UDim2
			return UDim2.fromScale((x + half) / size, (z + half) / size)
		end

		local icons = {} -- site id -> icon
		local builtIcons = false
		local live = {} -- balloon model -> its markers
		local stationFolder: Instance? = nil
		local scanTimer = SCAN_EVERY

		-- A small square with an antenna for every weather station
		local function buildIcons()
			builtIcons = true
			for _, site in MapData.sites do
				local icon = new("Frame", {
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.new((site.x + STATION_EAST + half) / size, ICON_NUDGE, (site.z + half) / size, 0),
					Size = UDim2.fromOffset(7, 7),
					BackgroundColor3 = WHITE,
					BorderSizePixel = 0,
					ZIndex = 5,
				}, content)
				new("UIStroke", { Color = CYAN, Thickness = 1.5 }, icon)
				new("Frame", {
					AnchorPoint = Vector2.new(0.5, 1),
					Position = UDim2.new(0.5, 0, 0, 0),
					Size = UDim2.fromOffset(1, 4),
					BackgroundColor3 = WHITE,
					BorderSizePixel = 0,
					ZIndex = 5,
				}, icon)
				icons[site.id] = icon
			end
		end

		-- A dot for a balloon, a line trailing back to where it launched, and your own balloons show their height
		local function makeMarkers(model: Model)
			local part = model.PrimaryPart :: BasePart
			local mine = model:GetAttribute("OwnerUserId") == localPlayer.UserId
			local color = part.Color

			local line = new("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				BackgroundColor3 = color,
				BackgroundTransparency = if mine then 0.2 else 0.65,
				BorderSizePixel = 0,
				ZIndex = 3,
			}, content)

			local diameter = if mine then 10 else 7
			local dot = new("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Size = UDim2.fromOffset(diameter, diameter),
				BackgroundColor3 = color,
				BorderSizePixel = 0,
				ZIndex = 7,
			}, content)
			new("UICorner", { CornerRadius = UDim.new(1, 0) }, dot)
			new("UIStroke", { Color = if mine then WHITE else OUTLINE, Thickness = if mine then 2 else 1 }, dot)

			local label = nil
			if mine then
				label = new("TextLabel", {
					AnchorPoint = Vector2.new(0.5, 1),
					Position = UDim2.new(0.5, 0, 0, -3),
					Size = UDim2.fromOffset(50, 12),
					BackgroundTransparency = 1,
					Font = Enum.Font.GothamBold,
					TextSize = 10,
					TextColor3 = WHITE,
					TextStrokeTransparency = 0.2,
					Text = "",
					ZIndex = 8,
				}, dot)
			end

			return { line = line, dot = dot, label = label, part = part, model = model }
		end

		local function destroyMarkers(entry)
			entry.line:Destroy()
			entry.dot:Destroy()
		end

		RunService.RenderStepped:Connect(function(dt)
			if not builtIcons and MapData.sitesReady then
				buildIcons()
			end

			for _, icon in icons do icon.Visible = Layers.get("stations") end

			-- Look for balloons (and the stations' amber "balloon aloft" state) a few times a second
			scanTimer += dt
			if scanTimer >= SCAN_EVERY then
				scanTimer = 0

				for _, child in workspace:GetChildren() do
					if child.Name == "WeatherBalloon" and child:IsA("Model") and child.PrimaryPart and not live[child] then
						live[child] = makeMarkers(child)
					end
				end

				stationFolder = stationFolder or workspace:FindFirstChild("Stations")
				if stationFolder then
					for id, icon in icons do
						local station = stationFolder:FindFirstChild("Station_" .. id)
						local aloft = station and station:GetAttribute("Aloft") or 0
						icon.BackgroundColor3 = if aloft > 0 then AMBER else WHITE
					end
				end
			end

			-- Move every balloon marker to where its balloon is right now
			for model, entry in live do
				if not model.Parent or not entry.part.Parent then
					destroyMarkers(entry)
					live[model] = nil
				else
					local pos = entry.part.Position
					local launch = model:GetAttribute("Launch") or pos
					local dx, dz = pos.X - launch.X, pos.Z - launch.Z

					entry.dot.Visible = Layers.get("balloons")
					entry.line.Visible = Layers.get("balloons")
					entry.dot.Position = at(pos.X, pos.Z)
					entry.line.Position = at((pos.X + launch.X) / 2, (pos.Z + launch.Z) / 2)
					entry.line.Size = UDim2.new(math.sqrt(dx * dx + dz * dz) / size, 0, 0, 2)
					entry.line.Rotation = math.deg(math.atan2(dz, dx))
					if entry.label then
						entry.label.Text = tostring(math.max(math.floor(pos.Y - launch.Y + 0.5), 0))
					end
				end
			end
		end)
	end)
end

return BalloonMap