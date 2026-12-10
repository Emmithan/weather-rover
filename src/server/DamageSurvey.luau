local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DamageTracks = require(ReplicatedStorage.Shared.DamageTracks)
local DamagePaths = require(script.Parent.DamagePaths)
local Progress = require(script.Parent.Progress)

local DamageSurvey = {}

local TICK = 0.25
local CP_RADIUS_MIN = 32 -- how close to a checkpoint your rover has to be (a wide path makes it larger)

-- What a completed survey pays, by the tornado's rating (EF0 to EF5), plus a little per checkpoint
local PAY = { [0] = 60, 100, 170, 280, 450, 720 }
local PER_CHECKPOINT = 6

function DamageSurvey.start()
	-- Tells players how their survey is going, and when it's done
	local report = Instance.new("RemoteEvent")
	report.Name = "SurveyReport"
	report.Parent = ReplicatedStorage

	local progress = {} -- player -> track id -> { visited = {}, count = 0, done = false }

	Players.PlayerRemoving:Connect(function(player)
		progress[player] = nil
	end)

	local function complete(player: Player, track, total: number)
		local credits = (PAY[track.ef] or PAY[0]) + PER_CHECKPOINT * total
		Progress.grant(player, credits)
		local length = DamageTracks.pathLength(track.pts)
		local entry = Progress.recordSurvey(player, track.ef, length, track.half * 2, track.mph, credits)

		report:FireClient(player, {
			kind = "complete",
			id = track.id,
			ef = track.ef,
			credits = credits,
			length = math.floor(DamageTracks.pathLength(track.pts) + 0.5),
			width = math.floor(track.half * 2 + 0.5),
			mph = if track.mph then math.floor(track.mph + 0.5) else nil,
			t = entry and entry.t or os.time(),
		})
		print(string.format("[DamageSurvey] %s completed the survey of an EF%d path (+%d credits)", player.Name, track.ef, credits))
	end

	local function step(player: Player)
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local seat = humanoid and humanoid.SeatPart
		if not (humanoid and humanoid.Health > 0 and seat and seat:IsA("VehicleSeat")) then
			return
		end

		-- Surveying is done from the rover
		local rover = seat.Parent
		local body = if rover and rover:IsA("Model") and rover.PrimaryPart then rover.PrimaryPart else seat
		local position = body.Position
		local now = workspace:GetServerTimeNow()

		local mine = progress[player]
		if not mine then
			mine = {}
			progress[player] = mine
		end

		for _, track in DamagePaths.tracks do
			if track.rated and not track.live and track.expires and track.expires > now then
				local checkpoints = DamageTracks.checkpointsOf(track.pts)
				if #checkpoints >= DamageTracks.MIN_CHECKPOINTS then
					local state = mine[track.id]
					if not state then
						state = { visited = {}, count = 0, done = false }
						mine[track.id] = state
					end

					if not state.done then
						local radius = math.max(CP_RADIUS_MIN, track.half)
						local changed = false

						for index, cp in checkpoints do
							if not state.visited[index] then
								local dx, dz = position.X - cp.x, position.Z - cp.z
								if dx * dx + dz * dz <= radius * radius then
									state.visited[index] = true
									state.count += 1
									changed = true
								end
							end
						end

						if changed then
							local list = {}
							for index in state.visited do
								table.insert(list, index)
							end
							report:FireClient(player, {
								kind = "progress",
								id = track.id,
								visited = list,
								total = #checkpoints,
								needed = DamageTracks.needed(#checkpoints),
							})

							if state.count >= DamageTracks.needed(#checkpoints) then
								state.done = true
								complete(player, track, #checkpoints)
							end
						end
					end
				end
			end
		end
	end

	task.spawn(function()
		local cleanup = 0
		while true do
			task.wait(TICK)

			for _, player in Players:GetPlayers() do
				local ok, err = pcall(step, player)
				if not ok then
					warn("[DamageSurvey] " .. player.Name .. ": " .. tostring(err))
				end
			end

			-- Forget surveys of paths that have disappeared
			cleanup += TICK
			if cleanup >= 10 then
				cleanup = 0
				local exists = {}
				for _, track in DamagePaths.tracks do
					exists[track.id] = true
				end
				for _, mine in progress do
					for id in mine do
						if not exists[id] then
							mine[id] = nil
						end
					end
				end
			end
		end
	end)
end

return DamageSurvey