local PuddleView = {}

-- Every puddle part the server has made (they're invisible until they hold water)
PuddleView.list = {}

local started = false

function PuddleView.start()
	if started then
		return
	end
	started = true

	task.spawn(function()
		local folder = workspace:WaitForChild("Puddles")
		for _, child in folder:GetChildren() do
			if child:IsA("BasePart") then
				table.insert(PuddleView.list, child)
			end
		end
		folder.ChildAdded:Connect(function(child)
			if child:IsA("BasePart") then
				table.insert(PuddleView.list, child)
			end
		end)
	end)
end

-- Is the puddle frozen over? (the server sets this attribute)
function PuddleView.frozen(puddle: BasePart): boolean
	return puddle:GetAttribute("Frozen") == true
end

-- How full a puddle is (0 to 1), worked out from its transparency. A frozen puddle holds no splashable water.
function PuddleView.level(puddle: BasePart): number
	if puddle:GetAttribute("Frozen") then
		return 0
	end
	return math.clamp((0.5 - puddle.Transparency) / 0.3, 0, 1)
end

-- Is a point over the water? reachAbove is how far above the puddle the point may be.
function PuddleView.contains(puddle: BasePart, point: Vector3, reachAbove: number): boolean
	-- The puddle is a cylinder lying on its side: local X is up, Y and Z are the oval's two axes
	local p = puddle.CFrame:PointToObjectSpace(point)
	if p.X > reachAbove or p.X < -2.5 then
		return false
	end

	local a = puddle.Size.Y / 2
	local b = puddle.Size.Z / 2
	if a < 0.1 or b < 0.1 then
		return false
	end
	return (p.Y / a) ^ 2 + (p.Z / b) ^ 2 <= 1
end

return PuddleView