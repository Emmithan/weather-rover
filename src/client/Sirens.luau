local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local WarningInfo = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("WarningInfo"))

local Sirens = {}

-- Paste a looping siren asset id ("rbxassetid://123456789"). Try searching the Audio tab for "tornado siren".
-- Blank = the towers still spin and flash, but make no sound.
local SIREN_SOUND_ID = "rbxassetid://6343787402"

local VOLUME = 1
local HEARING = 750 -- studs: how far away a siren can be heard
local RANGE = 950 -- towers closer than this to the camera get a sound
local DROP_RANGE = 1100 -- ...and lose it again beyond this
local BUFFER = 220 -- a tower sounds when it's this close to a Tornado Warning (or inside it)
local CHECK_EVERY = 0.25 -- how often the towers re-check the warnings
local SPOOL_UP = 5 -- seconds for a siren to wind up
local SPOOL_DOWN = 14 -- ...and to wind down again
local SPIN_RATE = math.rad(80) -- how fast the head turns at full speed (radians per second)

function Sirens.start()
	if SIREN_SOUND_ID == "" then
		warn("[Sirens] No siren sound set. Paste an asset id into SIREN_SOUND_ID in Sirens.luau")
	end

	task.spawn(function()
		local folder = workspace:WaitForChild("Sirens")
		local rng = Random.new()
		local towers = {}
		local byModel = {}

		-- This client's own sound emitters, so sound works even when a far tower's parts aren't streamed in
		local emitters = Instance.new("Folder")
		emitters.Name = "SirenSounds"
		emitters.Parent = workspace

		local function add(model: Instance)
			if byModel[model] or not model:IsA("Model") then
				return
			end
			local x, y, z = model:GetAttribute("SirenX"), model:GetAttribute("SirenY"), model:GetAttribute("SirenZ")
			if not (x and y and z) then
				return
			end

			local tower = {
				model = model,
				position = Vector3.new(x, y, z),
				level = 0, -- 0 = silent and still, 1 = fully wound up
				wanted = false,
				angle = rng:NextNumber(0, math.pi * 2),
				phase = rng:NextNumber(0, 2),
				pitch = rng:NextNumber(0.96, 1.04),
				lit = false,
			}
			byModel[model] = tower
			table.insert(towers, tower)
		end

		for _, model in folder:GetChildren() do
			add(model)
		end
		folder.ChildAdded:Connect(add)
		folder.ChildRemoved:Connect(function(model)
			local tower = byModel[model]
			if tower then
				byModel[model] = nil
				table.remove(towers, table.find(towers, tower))
				if tower.anchor then
					tower.anchor:Destroy()
				end
			end
		end)

		-- The head only exists on this client while you're near the tower
		local function findHead(tower): boolean
			local head = tower.model:FindFirstChild("Head")
			local motor = head and head:FindFirstChild("SirenMotor")
			if head and motor then
				if tower.motor ~= motor then
					tower.head, tower.motor = head, motor
					tower.baseC0 = motor.C0
					tower.strobe = head:FindFirstChild("Strobe")
					tower.light = tower.strobe and tower.strobe:FindFirstChildOfClass("PointLight")
					tower.lit = false
				end
				return true
			end
			tower.head, tower.motor, tower.strobe, tower.light = nil, nil, nil, nil
			return false
		end

		local camera = workspace.CurrentCamera
		local timer = 0
		print("[Sirens] client knows about " .. #towers .. " towers")

		RunService.RenderStepped:Connect(function(dt)
			-- Which towers should be sounding? Those inside (or close to) a Tornado Warning.
			timer += dt
			if timer >= CHECK_EVERY then
				timer = 0

				local tornado = {}
				for _, warning in WarningInfo.get() do
					if warning.kind == "tornado" then
						table.insert(tornado, warning)
					end
				end

				for _, tower in towers do
					local wanted = false
					for _, warning in tornado do
						if WarningInfo.distanceTo(warning, tower.position.X, tower.position.Z) <= BUFFER then
							wanted = true
							break
						end
					end
					tower.wanted = wanted
				end
			end

			local cameraPosition = camera.CFrame.Position
			local now = os.clock()

			for _, tower in towers do
				-- Wind up quickly, wind down slowly
				if tower.wanted then
					tower.level = math.min(tower.level + dt / SPOOL_UP, 1)
				else
					tower.level = math.max(tower.level - dt / SPOOL_DOWN, 0)
				end

				local distance = (tower.position - cameraPosition).Magnitude
				local close = tower.level > 0 and distance < (if tower.anchor then DROP_RANGE else RANGE)

				if close then
					-- Turn the head and flash the strobe, if they're loaded
					if findHead(tower) then
						tower.angle += SPIN_RATE * tower.level * dt
						tower.motor.C0 = tower.baseC0 * CFrame.Angles(0, tower.angle, 0)

						if tower.strobe then
							local lit = tower.level > 0.15 and math.floor(now * 2 + tower.phase) % 2 == 0
							if lit ~= tower.lit then
								tower.lit = lit
								tower.strobe.Material = if lit then Enum.Material.Neon else Enum.Material.SmoothPlastic
								if tower.light then
									tower.light.Enabled = lit
								end
							end
						end
					end

					-- The sound comes from this client's own emitter at the tower's position
					if SIREN_SOUND_ID ~= "" then
						if not tower.anchor then
							local anchor = Instance.new("Part")
							anchor.Name = "SirenEmitter"
							anchor.Anchored = true
							anchor.CanCollide = false
							anchor.CanQuery = false
							anchor.CanTouch = false
							anchor.Transparency = 1
							anchor.Size = Vector3.one
							anchor.Position = tower.position
							anchor.Parent = emitters

							local sound = Instance.new("Sound")
							sound.SoundId = SIREN_SOUND_ID
							sound.Looped = true
							sound.Volume = 0
							sound.RollOffMode = Enum.RollOffMode.InverseTapered
							sound.RollOffMinDistance = 40
							sound.RollOffMaxDistance = HEARING
							sound.Parent = anchor
							sound:Play()

							tower.anchor, tower.sound = anchor, sound
						end
						tower.sound.Volume = VOLUME * tower.level ^ 0.7
						tower.sound.PlaybackSpeed = (0.55 + 0.45 * tower.level) * tower.pitch
					end
				else
					if tower.lit then
						tower.lit = false
						if tower.strobe then
							tower.strobe.Material = Enum.Material.SmoothPlastic
						end
						if tower.light then
							tower.light.Enabled = false
						end
					end
					if tower.anchor then
						tower.anchor:Destroy()
						tower.anchor, tower.sound = nil, nil
					end
				end
			end
		end)
	end)
end

return Sirens