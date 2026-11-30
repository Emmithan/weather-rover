local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StormInfo = {}

-- Reads the current storm from values the server publishes
function StormInfo.get()
	return {
		phase = ReplicatedStorage:GetAttribute("StormPhase") or "calm",
		center = Vector3.new(
			ReplicatedStorage:GetAttribute("StormX") or 0,
			0,
			ReplicatedStorage:GetAttribute("StormZ") or 0
		),
		direction = Vector3.new(
			ReplicatedStorage:GetAttribute("StormDirX") or 0,
			0,
			ReplicatedStorage:GetAttribute("StormDirZ") or 1
		),
		radius = ReplicatedStorage:GetAttribute("StormRadius") or 120,
		intensity = ReplicatedStorage:GetAttribute("StormIntensity") or 0,
	}
end

-- How hard the storm hits a given spot: 0 = clear, 1 = dead center at full strength
function StormInfo.intensityAt(position: Vector3, storm)
	storm = storm or StormInfo.get()
	if storm.intensity <= 0 then
		return 0
	end

	local offset = Vector3.new(position.X - storm.center.X, 0, position.Z - storm.center.Z)
	local falloff = math.clamp(1 - offset.Magnitude / storm.radius, 0, 1)
	return falloff * falloff * (3 - 2 * falloff) * storm.intensity
end

return StormInfo