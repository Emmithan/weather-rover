local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local WorldGen = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("WorldGen"))
local Layout = require(script.Parent.Layout)
local MapData = require(script.Parent.MapData)
local Minimap = require(script.Parent.Minimap)
local Layers = require(script.Parent.MapLayers)

local WatchMap = {}

local RED = Color3.fromRGB(255, 70, 70)
local YELLOW = Color3.fromRGB(255, 205, 60)

function WatchMap.start()
	local gui = Instance.new("ScreenGui")
	gui.Name = "WatchToast"
	gui.ResetOnSpawn = false
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	Layout.root(gui)

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextSize = 19
	label.TextTransparency = 1
	label.TextStrokeTransparency = 1
	label.Text = ""
	Layout.dock(label, 3.6, "top")

	local toastId = 0
	local function toast(text: string, color: Color3)
		toastId += 1
		local mine = toastId
		label.Text, label.TextColor3 = text, color
		label.TextTransparency, label.TextStrokeTransparency = 0, 0.4
		task.delay(7, function()
			if toastId == mine then
				TweenService:Create(label, TweenInfo.new(1), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
			end
		end)
	end

	local watches = {}
	local function read()
		local raw = ReplicatedStorage:GetAttribute("Watches")
		if type(raw) ~= "string" or raw == "" then
			return {}
		end
		local ok, data = pcall(function()
			return HttpService:JSONDecode(raw)
		end)
		return if ok and type(data) == "table" then data else {}
	end

	task.spawn(function()
		while not Minimap.content do
			task.wait(0.25)
		end
		local content = Minimap.content
		local size = WorldGen.SIZE
		local half = size / 2
		local drawn = {}

		local function redraw()
			watches = read()
			for _, d in drawn do
				d.box:Destroy()
			end
			table.clear(drawn)

			for _, w in watches do
				local color = if w.k == "tor" then RED else YELLOW
				local box = Instance.new("Frame")
				box.Visible = Layers.get("watches")
				box.Position = UDim2.fromScale((w.x1 + half) / size, (w.z1 + half) / size)
				box.Size = UDim2.fromScale((w.x2 - w.x1) / size, (w.z2 - w.z1) / size)
				box.BackgroundColor3 = color
				box.BackgroundTransparency = 0.88
				box.BorderSizePixel = 0
				box.ZIndex = 3
				box.Parent = content

				local stroke = Instance.new("UIStroke")
				stroke.Color, stroke.Thickness = color, 2
				stroke.Parent = box

				local tag = Instance.new("TextLabel")
				tag.BackgroundTransparency = 1
				tag.Size = UDim2.fromOffset(70, 10)
				tag.Font = Enum.Font.GothamBold
				tag.TextSize = 9
				tag.TextColor3 = color
				tag.TextStrokeTransparency = 0.2
				tag.TextXAlignment = Enum.TextXAlignment.Left
				tag.Text = (if w.k == "tor" then "TOR WATCH #" else "SVR WATCH #") .. w.id
				tag.ZIndex = 4
				tag.Parent = box
				table.insert(drawn, { box = box, tag = tag, w = w })
			end
		end

		ReplicatedStorage:GetAttributeChangedSignal("Watches"):Connect(redraw)
		redraw()

		Layers.onChange(function(key) if key == "watches" then redraw() end end)

		while true do
			task.wait(1)
			local now = workspace:GetServerTimeNow()
			for _, d in drawn do
				local left = math.max(math.floor(d.w.ex - now), 0)
				d.tag.Text = string.format("%s #%d  %d:%02d", if d.w.k == "tor" then "TOR WATCH" else "SVR WATCH", d.w.id, left // 60, left % 60)
			end
		end

	end)

	task.spawn(function()
		local event = ReplicatedStorage:WaitForChild("WatchIssued")
		event.OnClientEvent:Connect(function(info)
			task.wait(0.3) -- let the new list arrive
			local p = MapData.playerPosition()
			for _, w in read() do
				if w.id == info.id and p.X >= w.x1 and p.X <= w.x2 and p.Z >= w.z1 and p.Z <= w.z2 then
					toast(
						if w.k == "tor" then "TORNADO WATCH ISSUED FOR YOUR AREA" else "SEVERE THUNDERSTORM WATCH ISSUED FOR YOUR AREA",
						if w.k == "tor" then RED else YELLOW
					)
				end
			end
		end)
	end)
end

return WatchMap