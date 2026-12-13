local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Outlook = require(Shared:WaitForChild("Outlook"))
local WorldGen = require(Shared:WaitForChild("WorldGen"))
local Minimap = require(script.Parent.Minimap)
local Layers = require(script.Parent.MapLayers)

local OutlookMap = {}

OutlookMap.enabled = true -- the overlay is on unless the player turns it off
local FINE = 2 -- overlay cells per outlook cell, each way (bilinear, so the categories blur smoothly)
local apply: (() -> ())? = nil

function OutlookMap.setEnabled(on: boolean)
    OutlookMap.enabled = on
    Layers.set("outlook", on)
end

function OutlookMap.start()
	task.spawn(function()
		while not Minimap.content do
			task.wait(0.25)
		end
		local content = Minimap.content
		local clip = content.Parent
		local size = WorldGen.SIZE
		Layers.onChange(function(key, on) if key == "outlook" then OutlookMap.enabled = on if apply then apply() end end end)
		local half = size / 2

		local frames, levels = {}, {}
		local grid = nil
		local fineN = 0

		-- Legend, top right of the minimap
		local legend = Instance.new("Frame")
		legend.AnchorPoint = Vector2.new(1, 0)
		legend.Position = UDim2.new(1, -4, 0, 4)
		legend.Size = UDim2.fromOffset(52, 70)
		legend.BackgroundTransparency = 1
		legend.Visible = false
		legend.ZIndex = 8
		legend.Parent = clip

		local title = Instance.new("TextLabel")
		title.BackgroundTransparency = 1
		title.Size = UDim2.fromOffset(52, 11)
		title.Font = Enum.Font.GothamBold
		title.TextSize = 9
		title.TextColor3 = Color3.new(1, 1, 1)
		title.TextStrokeTransparency = 0.3
		title.TextXAlignment = Enum.TextXAlignment.Right
		title.Text = "OUTLOOK"
		title.ZIndex = 8
		title.Parent = legend

		for level = 5, 1, -1 do
			local y = 12 + (5 - level) * 11
			local info = Outlook.LEVELS[level]
			local swatch = Instance.new("Frame")
			swatch.Position = UDim2.fromOffset(42, y)
			swatch.Size = UDim2.fromOffset(10, 9)
			swatch.BackgroundColor3 = info.color
			swatch.BorderSizePixel = 0
			swatch.ZIndex = 8
			swatch.Parent = legend

			local name = Instance.new("TextLabel")
			name.BackgroundTransparency = 1
			name.Position = UDim2.fromOffset(0, y - 1)
			name.Size = UDim2.fromOffset(40, 11)
			name.Font = Enum.Font.GothamBold
			name.TextSize = 9
			name.TextColor3 = Color3.new(1, 1, 1)
			name.TextStrokeTransparency = 0.3
			name.TextXAlignment = Enum.TextXAlignment.Right
			name.Text = info.short
			name.ZIndex = 8
			name.Parent = legend
		end

		local function build(n: number, e: number)
			for _, f in frames do
				f:Destroy()
			end
			table.clear(frames)

			fineN = FINE * (n - 1) + 1
			local fineStep = 2 * e / (n - 1) / FINE
			local scale = fineStep / size * 1.08
			for fa = 0, fineN - 1 do
				for fb = 0, fineN - 1 do
					local x, z = -e + fa * fineStep, -e + fb * fineStep
					local f = Instance.new("Frame")
					f.AnchorPoint = Vector2.new(0.5, 0.5)
					f.Position = UDim2.fromScale((x + half) / size, (z + half) / size)
					f.Size = UDim2.fromScale(scale, scale)
					f.BorderSizePixel = 0
					f.Visible = false
					f.ZIndex = 2 -- above the terrain, below the radar
					f.Parent = content
					frames[fa * fineN + fb + 1] = f
				end
			end
		end

		local function paint()
			local show = OutlookMap.enabled and grid ~= nil
			legend.Visible = show
			for i, f in frames do
				local level = if show then levels[i] or 0 else 0
				f.Visible = level > 0
				if level > 0 then
					f.BackgroundColor3 = Outlook.LEVELS[level].color
					f.BackgroundTransparency = 0.5 - 0.06 * level
				end
			end
		end
		apply = paint

		local function refresh()
			local raw = ReplicatedStorage:GetAttribute("OutlookGrid")
			if type(raw) ~= "string" or raw == "" then
				return
			end
			local ok, data = pcall(function()
				return HttpService:JSONDecode(raw)
			end)
			if not ok or type(data) ~= "table" or type(data.i) ~= "table" then
				return
			end

			local n = data.n
			if not grid or grid.n ~= n then
				build(n, data.e)
			end
			grid = { n = n }

			-- Smooth the coarse risk index across the finer overlay cells
			local function at(a: number, b: number): number
				return (data.i[a * n + b + 1] or 0) / 10
			end
			table.clear(levels)
			for fa = 0, fineN - 1 do
				local u = fa / FINE
				local a0 = math.min(math.floor(u), n - 2)
				local fu = u - a0
				for fb = 0, fineN - 1 do
					local v = fb / FINE
					local b0 = math.min(math.floor(v), n - 2)
					local fv = v - b0
					local top = at(a0, b0) * (1 - fu) + at(a0 + 1, b0) * fu
					local bottom = at(a0, b0 + 1) * (1 - fu) + at(a0 + 1, b0 + 1) * fu
					levels[fa * fineN + fb + 1] = Outlook.levelOf(top * (1 - fv) + bottom * fv)
				end
			end
			paint()
		end

		ReplicatedStorage:GetAttributeChangedSignal("OutlookGrid"):Connect(refresh)
		refresh()
	end)
end

return OutlookMap