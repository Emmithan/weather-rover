local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DamageTracks = {}

DamageTracks.CP_EVERY = 2 -- every second point along a path is a survey checkpoint (the points are 30 studs apart)
DamageTracks.MIN_CHECKPOINTS = 3 -- a path needs at least this many checkpoints to be worth surveying
DamageTracks.FINISH_SHARE = 0.85 -- visit this share of the checkpoints to finish a survey

-- Survey progress as this client knows it (the survey HUD fills these in from what the server reports)
DamageTracks.visited = {} -- track id -> { [checkpoint number] = true }
DamageTracks.done = {} -- track id -> true once you've completed the survey

local cache = { text = nil, list = {} }

-- The paths on the map. Each is { id, w (half-width), p = { x1, z1, x2, z2, ... }, live, ef (once rated), ex (expiry time) }.
function DamageTracks.get()
	local text = ReplicatedStorage:GetAttribute("DamageTracks") or ""
	if text ~= cache.text then
		cache.text = text
		cache.list = {}
		if text ~= "" then
			local ok, decoded = pcall(function()
				return HttpService:JSONDecode(text)
			end)
			if ok and type(decoded) == "table" then
				cache.list = decoded
			end
		end
	end
	return cache.list
end

-- Seconds before a path disappears from the map (math.huge while it has no expiry yet)
function DamageTracks.remaining(track): number
	if not track.ex then
		return math.huge
	end
	return track.ex - workspace:GetServerTimeNow()
end

-- The survey checkpoints along a path, from its flat list of points { x1, z1, x2, z2, ... }
function DamageTracks.checkpointsOf(points)
	local out = {}
	local count = #points // 2
	for i = 1, count, DamageTracks.CP_EVERY do
		table.insert(out, { x = points[i * 2 - 1], z = points[i * 2] })
	end
	if count > 0 and (count - 1) % DamageTracks.CP_EVERY ~= 0 then
		table.insert(out, { x = points[count * 2 - 1], z = points[count * 2] })
	end
	return out
end

-- How many checkpoints you need to visit to finish a survey
function DamageTracks.needed(total: number): number
	return math.max(math.min(total, DamageTracks.MIN_CHECKPOINTS), math.floor(total * DamageTracks.FINISH_SHARE))
end

-- Length of a path in studs
function DamageTracks.pathLength(points): number
	local length = 0
	for i = 2, #points // 2 do
		local dx = points[i * 2 - 1] - points[i * 2 - 3]
		local dz = points[i * 2] - points[i * 2 - 2]
		length += math.sqrt(dx * dx + dz * dz)
	end
	return length
end

-- Can this path be surveyed? It has to be finished and rated, and long enough.
function DamageTracks.surveyable(track): boolean
	return not track.live and track.ef ~= nil and #DamageTracks.checkpointsOf(track.p) >= DamageTracks.MIN_CHECKPOINTS
end

return DamageTracks