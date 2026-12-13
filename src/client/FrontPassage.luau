local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Fronts = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Fronts"))
local Layout = require(script.Parent.Layout)
local MapData = require(script.Parent.MapData)

local FrontPassage = {}

local BLUE = Color3.fromRGB(110, 175, 255)
local ORANGE = Color3.fromRGB(255, 180, 70)

function FrontPassage.start()
	local gui = Instance.new("ScreenGui")
	gui.Name = "FrontPassage"
	gui.ResetOnSpawn = false
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	Layout.root(gui)

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextSize = 19
	label.TextStrokeColor3 = Color3.new(0, 0, 0)
	label.TextTransparency = 1
	label.TextStrokeTransparency = 1
	label.Text = ""
	Layout.dock(label, 3.5, "top")

	local shownId = 0
	local function show(text: string, color: Color3)
		shownId += 1
		local mine = shownId
		label.Text = text
		label.TextColor3 = color
		label.TextTransparency = 0
		label.TextStrokeTransparency = 0.4
		task.delay(6, function()
			if shownId == mine then
				TweenService:Create(label, TweenInfo.new(1), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
			end
		end)
	end

	local last = {} -- boundary id -> which side of it you were on
	while true do
		task.wait(0.5)
		local p = MapData.playerPosition()
		local seen = {}

		for _, f in Fronts.list() do
			if f.fade > 0.4 then
				seen[f.id] = true
				local s = Fronts.signed(f, p.X, p.Z)
				local before = last[f.id]
				last[f.id] = s

				if before and (before > 0) ~= (s > 0) and math.abs(before - s) < 300 then
					local passing = before > 0 -- the boundary overtook you (or you drove through it)
					if f.kind == "cold" then
						if passing then
							show("COLD FRONT PASSAGE - temperature falling, pressure rising, winds veering", BLUE)
						else
							show("BACK IN THE WARM SECTOR - temperature rising, winds backing", ORANGE)
						end
					elseif passing then
						show("DRYLINE CROSSED - hot, dry air, humidity falling", ORANGE)
					else
						show("MOIST AIR - humidity rising, storms favor this side", BLUE)
					end
				end
			end
		end

		for id in last do
			if not seen[id] then
				last[id] = nil
			end
		end
	end
end

return FrontPassage