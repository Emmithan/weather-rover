local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Watches = {}

local DURATION = 600 -- seconds a watch lasts (a new pass over the same area renews it)
local TOR_STP = 1.5 -- an ENHANCED cell with at least this much STP gets a Tornado Watch

local MAX_LIFE = 900 -- a watch can be renewed for at most this long in total
local COOLDOWN = 600 -- after one ends, nothing new goes up over the same area for this long
local recent = {} -- watches that just ended

local list = {} -- { id, kind, name, x1, z1, x2, z2, ex (server time) }
local nextId = 1
local issued: RemoteEvent

local function flood(cells, n: number, test)
	local seen, out = {}, {}
	for i = 1, n * n do
		if not seen[i] and cells[i] and test(cells[i]) then
			local stack, region = { i }, {}
			seen[i] = true
			while #stack > 0 do
				local c = table.remove(stack)
				table.insert(region, cells[c])
				local a, b = (c - 1) // n + 1, (c - 1) % n + 1
				for da = -1, 1 do
					for db = -1, 1 do
						local na, nb = a + da, b + db
						if na >= 1 and na <= n and nb >= 1 and nb <= n then
							local k = (na - 1) * n + nb
							if not seen[k] and cells[k] and test(cells[k]) then
								seen[k] = true
								table.insert(stack, k)
							end
						end
					end
				end
			end
			table.insert(out, region)
		end
	end
	return out
end

local function boxOf(region, pad: number)
	local x1, z1, x2, z2 = math.huge, math.huge, -math.huge, -math.huge
	for _, c in region do
		x1, z1 = math.min(x1, c.x), math.min(z1, c.z)
		x2, z2 = math.max(x2, c.x), math.max(z2, c.z)
	end
	return x1 - pad, z1 - pad, x2 + pad, z2 + pad
end

local function overlaps(w, x1, z1, x2, z2): boolean
	return w.x1 < x2 and w.x2 > x1 and w.z1 < z2 and w.z2 > z1
end

local function publish()
	local out = {}
	for _, w in list do
		table.insert(out, { id = w.id, k = w.kind, x1 = math.floor(w.x1), z1 = math.floor(w.z1), x2 = math.floor(w.x2), z2 = math.floor(w.z2), ex = w.ex })
	end
	ReplicatedStorage:SetAttribute("Watches", HttpService:JSONEncode(out))
end

local function place(kind: string, x1, z1, x2, z2)
	local now = workspace:GetServerTimeNow()

	for _, w in list do
		if w.kind == kind and overlaps(w, x1, z1, x2, z2) then
			local cap = w.born + MAX_LIFE
			if now < cap then -- renewed, but never past its cap
				w.x1, w.z1, w.x2, w.z2 = x1, z1, x2, z2
				w.ex = math.min(now + DURATION, cap)
			end
			return
		end
	end

	for i = #recent, 1, -1 do
		local r = recent[i]
		if r.free <= now then
			table.remove(recent, i)
		elseif r.kind == kind and overlaps(r, x1, z1, x2, z2) then
			return -- too soon after the last one
		end
	end

	local w = {
		id = nextId, kind = kind, name = if kind == "tor" then "TORNADO WATCH" else "SEVERE T-STORM WATCH",
		x1 = x1, z1 = z1, x2 = x2, z2 = z2, born = now, ex = now + DURATION,
	}
	nextId += 1
	table.insert(list, w)
	print(string.format("[Watches] %s #%d issued", w.name, w.id))
	issued:FireAllClients({ id = w.id, kind = kind })
end

-- Called after each pass of the outlook grid
function Watches.update(cells, n: number, step: number)
	local pad = step * 0.75
	local torBoxes = {}

	for _, region in flood(cells, n, function(c)
		return c.level >= 4 or (c.level >= 3 and c.env.stp >= TOR_STP)
	end) do
		local x1, z1, x2, z2 = boxOf(region, pad)
		table.insert(torBoxes, { x1, z1, x2, z2 })
		place("tor", x1, z1, x2, z2)
	end

	for _, region in flood(cells, n, function(c)
		return c.level >= 3
	end) do
		local x1, z1, x2, z2 = boxOf(region, pad)
		local cx, cz = (x1 + x2) / 2, (z1 + z2) / 2
		local covered = false
		for _, t in torBoxes do
			if cx > t[1] and cx < t[3] and cz > t[2] and cz < t[4] then
				covered = true
			end
		end
		if not covered then
			place("svr", x1, z1, x2, z2)
		end
	end
	publish()
end

-- Active watches, with the seconds left on each
function Watches.list()
	local now = workspace:GetServerTimeNow()
	local out = {}
	for _, w in list do
		table.insert(out, { name = w.name, kind = w.kind, x1 = w.x1, z1 = w.z1, x2 = w.x2, z2 = w.z2, left = w.ex - now })
	end
	return out
end

function Watches.start()
	issued = Instance.new("RemoteEvent")
	issued.Name = "WatchIssued"
	issued.Parent = ReplicatedStorage
	publish()

	task.spawn(function()
		while true do
			task.wait(5)
			local now, changed = workspace:GetServerTimeNow(), false
			for i = #list, 1, -1 do
				if list[i].ex <= now then
					local w = table.remove(list, i)
					table.insert(recent, { kind = w.kind, x1 = w.x1, z1 = w.z1, x2 = w.x2, z2 = w.z2, free = now + COOLDOWN })
					changed = true
				end
			end
			if changed then
				publish()
			end
		end
	end)
end

return Watches