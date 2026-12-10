local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Sounding = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Sounding"))

local StationFX = {}

local RANGE = 170 -- stations closer than this to the camera are animated
local SCREEN_RANGE = 70 -- ...and their screens update inside this distance
local SCAN_EVERY = 0.5
local SAMPLE_EVERY = 0.4 -- how often a station re-reads the weather
local TEXT_EVERY = 0.5

local GREEN = Color3.fromRGB(80, 230, 130)
local AMBER = Color3.fromRGB(255, 180, 50)
local DIM = Color3.fromRGB(70, 90, 80)

-- Finds the moving parts of a station (they only exist on this client while you're near it)
local function bind(model: Model, data): boolean
	local spinHub = model:FindFirstChild("SpinHub")
	local spin = spinHub and spinHub:FindFirstChild("SpinMotor")
	local vaneHub = model:FindFirstChild("VaneHub")
	local vane = vaneHub and vaneHub:FindFirstChild("VaneMotor")
	if not (spin and vane) then
		return false
	end

	data.spin, data.spinBase = spin, spin.C0
	data.vane, data.vaneBase = vane, vane.C0

	local lamp = model:FindFirstChild("Lamp")
	data.lamp = lamp
	data.light = lamp and lamp:FindFirstChild("LampLight")

	local cabinet = model:FindFirstChild("Cabinet")
	local screen = cabinet and cabinet:FindFirstChild("Screen")
	data.panel = screen and screen:FindFirstChild("Panel")
	return true
end

function StationFX.start()
	task.spawn(function()
		local folder = workspace:WaitForChild("Stations")
		local camera = workspace.CurrentCamera
		local near = {}
		local scanTimer, sampleTimer, textTimer = SCAN_EVERY, SAMPLE_EVERY, TEXT_EVERY

		RunService.RenderStepped:Connect(function(dt)
			scanTimer += dt
			sampleTimer += dt
			textTimer += dt
			local cameraPosition = camera.CFrame.Position
			local now = os.clock()

			-- Which stations are close enough to bother with?
			if scanTimer >= SCAN_EVERY then
				scanTimer = 0
				local wanted = {}
				for _, model in folder:GetChildren() do
					local origin = model:GetAttribute("Origin")
					if origin and (origin - cameraPosition).Magnitude < RANGE then
						wanted[model] = true
						if not near[model] then
							near[model] = { origin = origin, bound = false, wind = 0, yaw = 0, targetYaw = 0, angle = 0, lit = nil, sample = nil }
						end
					end
				end
				for model in near do
					if not wanted[model] then
						near[model] = nil
					end
				end
			end

			local resample = sampleTimer >= SAMPLE_EVERY
			if resample then
				sampleTimer = 0
			end
			local retext = textTimer >= TEXT_EVERY
			if retext then
				textTimer = 0
			end

			for model, data in near do
				if not data.bound then
					data.bound = bind(model, data)
				end

				if data.bound and data.spin.Parent then
					-- Read the weather at the station (a few times a second)
					if resample or not data.sample then
						data.sample = Sounding.sample(data.origin + Vector3.new(0, 3, 0), data.origin.Y, Lighting.ClockTime)
						data.targetYaw = math.atan2(data.sample.vx, data.sample.vz)
					end
					local s = data.sample

					-- The anemometer spins faster in stronger wind, and the vane points into the wind
					data.angle += (0.4 + 0.33 * s.w) * dt
					data.spin.C0 = data.spinBase * CFrame.Angles(0, data.angle, 0)

					local diff = (data.targetYaw - data.yaw + math.pi) % (math.pi * 2) - math.pi
					data.yaw += diff * math.min(dt * 2.5, 1)
					local flutter = math.sin(now * 3 + data.origin.X) * 0.04 * math.min(s.w / 25, 1)
					data.vane.C0 = data.vaneBase * CFrame.Angles(0, data.yaw + flutter, 0)

					-- The lamp: slow green when ready, blinking amber while a balloon is aloft
					local aloft = model:GetAttribute("Aloft") or 0
					if data.lamp then
						local lit, color
						if aloft > 0 then
							lit, color = math.floor(now * 3) % 2 == 0, AMBER
						else
							lit, color = true, GREEN
						end
						local key = (if lit then 1 else 0) + (if aloft > 0 then 2 else 0)
						if key ~= data.lit then
							data.lit = key
							data.lamp.Color = if lit then color else DIM
							data.lamp.Material = if lit then Enum.Material.Neon else Enum.Material.SmoothPlastic
							if data.light then
								data.light.Color = color
								data.light.Enabled = lit
							end
						end
					end

					-- The screen
					if retext and data.panel and (data.origin - cameraPosition).Magnitude < SCREEN_RANGE then
						local panel = data.panel
						local function set(name: string, text: string, color: Color3?)
							local l = panel:FindFirstChild(name)
							if l then
								l.Text = text
								if color then
									l.TextColor3 = color
								end
							end
						end
						set("Temp", string.format("TEMP  %.1f °C", s.t))
						set("Pres", string.format("PRES  %.1f hPa", s.p))
						set("Wind", string.format("WIND  %d mph %s", math.floor(s.w + 0.5), Sounding.compass(s.d)))
						set("Humid", string.format("HUMID  %d %%", math.floor(s.rh + 0.5)))
						set(
							"Status",
							if aloft > 0 then string.format("BALLOON ALOFT x%d", aloft) else "BALLOON READY",
							if aloft > 0 then AMBER else GREEN
						)
					end
				end
			end
		end)
	end)
end

return StationFX