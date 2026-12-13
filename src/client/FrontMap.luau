local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Fronts = require(Shared:WaitForChild("Fronts"))
local WorldGen = require(Shared:WaitForChild("WorldGen"))
local MapData = require(script.Parent.MapData)
local Minimap = require(script.Parent.Minimap)
local Layers = require(script.Parent.MapLayers)

local FrontMap = {}

local PIPS = 56
local BLUE = Color3.fromRGB(70, 150, 255)
local ORANGE = Color3.fromRGB(255, 170, 60)
local REFRESH = 4

local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

function FrontMap.start()
	task.spawn(function()
		while not Minimap.content do
			task.wait(0.25)
		end
		local content = Minimap.content
		local size = WorldGen.SIZE
		local half = size / 2
		local drawn = {}
		local timer = 0

		local function at(x: number, z: number): UDim2
			return UDim2.fromScale((x + half) / size, (z + half) / size)
		end

		-- A boundary is a long line with a row of symbols along it: diamonds for a cold front, dots for a dryline
		local function make(front)
			local cold = front.kind == "cold"
			local color = if cold then BLUE else ORANGE
			local container = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 4 }, content)
			local line = new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), BackgroundColor3 = color, BorderSizePixel = 0, ZIndex = 4 }, container)

			local pips = {}
			for i = 1, PIPS do
				local pip = new("Frame", {
					AnchorPoint = Vector2.new(0.5, 0.5),
					Size = UDim2.fromOffset(7, 7),
					Rotation = if cold then 45 else 0,
					BackgroundColor3 = color,
					BorderSizePixel = 0,
					Visible = false,
					ZIndex = 4,
				}, container)
				if not cold then
					new("UICorner", { CornerRadius = UDim.new(1, 0) }, pip)
				end
				pips[i] = pip
			end

			local label = new("TextLabel", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Size = UDim2.fromOffset(80, 12),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamBold,
				TextSize = 9,
				TextColor3 = color,
				TextStrokeTransparency = 0.2,
				Text = front.name,
				ZIndex = 5,
			}, container)
			return { container = container, line = line, pips = pips, label = label }
		end

		RunService.RenderStepped:Connect(function(dt)
			timer += dt
			if timer < 1 / REFRESH then
				return
			end
			timer = 0

			local px = math.max(content.Size.X.Offset / size, 0.001) -- screen pixels per stud
			local spacing = math.clamp(26 / px, 60, 900)
			local ahead = 8 / px -- the symbols sit a few pixels ahead of the line
			local player = MapData.playerPosition()
			local seen = {}

			for _, front in Fronts.list() do
				seen[front.id] = true
				local entry = drawn[front.id]
				if not entry then
					entry = make(front)
					drawn[front.id] = entry
				end
				entry.container.Visible = Layers.get("fronts")

				local c0 = front.normal * front.d
				local transparency = 0.15 + 0.75 * (1 - front.fade)

				entry.line.Position = at(c0.X, c0.Z)
				entry.line.Size = UDim2.new(6200 / size, 0, 0, 3)
				entry.line.Rotation = math.deg(math.atan2(front.tangent.Z, front.tangent.X))
				entry.line.BackgroundTransparency = transparency

				-- The symbols are laid out around the point on the line closest to you
				local along = (Vector3.new(player.X, 0, player.Z) - c0):Dot(front.tangent)
				local base = math.floor(along / spacing + 0.5) * spacing
				for i, pip in entry.pips do
					local p = c0 + front.tangent * (base + (i - PIPS / 2) * spacing) + front.normal * ahead
					local inside = math.abs(p.X) < half and math.abs(p.Z) < half
					pip.Visible = inside
					if inside then
						pip.Position = at(p.X, p.Z)
						pip.BackgroundTransparency = transparency
					end
				end

				local labelAt = c0 + front.tangent * math.clamp(along, -1800, 1800) - front.normal * ahead * 2.2
				entry.label.Position = at(labelAt.X, labelAt.Z)
				entry.label.TextTransparency = transparency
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

return FrontMap