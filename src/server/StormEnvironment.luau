local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Analysis = require(ReplicatedStorage.Shared.SoundingAnalysis)
local Sounding = require(ReplicatedStorage.Shared.Sounding)
local World = require(script.Parent.World)

local StormEnvironment = {}

local CELL = 300 -- spots in the same square this big share an analysis
local TTL = 45 -- seconds an analysis is reused
local MAX_CACHE = 160

local cache, count = {}, 0

-- Used when a sounding can't be analyzed
local NEUTRAL = {
	cape = 0, mucape = 300, cinh = 100, lcl = 1500, shear = 14, shearKt = 27,
	srh1 = 60, srh3 = 100, stp = 0, scp = 0, inst = 0.12, org = 0.2, hazard = "NONE",
}

local function summarize(a)
	local ml, mu = a.parcels.ml, a.parcels.mu
	local shear = a.shear6 or 14 -- m/s
	return {
		cape = ml.cape,
		mucape = mu.cape,
		cinh = ml.cinh,
		lcl = ml.lclH or 3000,
		shear = shear,
		shearKt = shear * Analysis.KT,
		srh1 = a.srh1 or 0,
		srh3 = a.srh3 or 0,
		stp = a.stp or 0,
		scp = a.scp or 0,
		inst = math.clamp(mu.cape / 2500, 0, 1), -- how unstable the air is, 0 to 1
		org = math.clamp((shear - 10) / 20, 0, 1), -- how organized the winds make storms, 0 to 1
		hazard = a.hazard,
	}
end

StormEnvironment.summarize = summarize

-- The analyzed air over a spot (ignore y). Soundings are slow to run, so the results are kept for a while.
function StormEnvironment.at(x: number, z: number)
	local key = math.floor(x / CELL) * 100000 + math.floor(z / CELL)
	local now = os.clock()
	local hit = cache[key]
	if hit and now - hit.t < TTL then
		return hit.v
	end

	local ok, value = pcall(function()
		local ground = World.heightAt(x, z)
		local profile = Sounding.profileAt(Vector3.new(x, ground, z), ground, Lighting.ClockTime)
		local a = Analysis.run(profile)
		if a then
			return summarize(a)
		end
		return NEUTRAL
	end)
	if not ok then
		warn("[StormEnvironment] " .. tostring(value))
		value = NEUTRAL
	end

	if count >= MAX_CACHE then
		table.clear(cache)
		count = 0
	end
	if not cache[key] then
		count += 1
	end
	cache[key] = { t = now, v = value }
	return value
end

-- How good a place is to start a storm of a group ("severe" or "shower")
function StormEnvironment.favor(env, group: string): number
	if group == "shower" then
		return 0.6 + 0.8 * (1 - env.inst * 0.5)
	end
	return 0.1 + 2.4 * env.inst * (0.35 + 0.65 * env.org)
end

-- How much more or less likely each kind of storm is in this air (a multiplier on its normal weight)
local KINDS = {
	supercell = function(e)
		return 0.1 + 3.2 * math.min(e.inst, e.org) + 0.6 * math.clamp(e.srh3 / 250, 0, 1)
	end,
	squall = function(e)
		return 0.3 + 2.0 * e.org * math.clamp(e.inst * 1.6, 0, 1)
	end,
	multicell = function(e)
		return 0.3 + 2.2 * e.inst * (1 - 0.7 * e.org)
	end,
	pulse = function(e)
		return 0.2 + 2.0 * e.inst * (1 - e.org) ^ 2
	end,
	thundershower = function(e)
		return 0.4 + 1.6 * e.inst
	end,
	shower = function(e)
		return 1.6 - 1.2 * e.inst
	end,
}

function StormEnvironment.kindFactor(kind: string, env): number
	local f = KINDS[kind]
	return if f then math.max(f(env), 0.02) else 1
end

-- Tornado chance multiplier (the supercell's own chance is multiplied by this)
function StormEnvironment.tornadoFactor(env): number
	return math.clamp(0.2 + 0.8 * env.stp + 0.3 * math.clamp(env.srh1 / 150, 0, 1), 0.15, 2.2)
end

-- Stronger tornado environments shift the rating odds upward (and weak ones downward)
function StormEnvironment.efWeights(base, env)
	local bias = math.clamp(0.6 * (env.stp - 1), -1, 1.5)
	local out = {}
	for rating = 0, 5 do
		out[rating] = (base[rating] or 0) * math.exp(bias * 0.45 * (rating - 2))
	end
	return out
end

function StormEnvironment.sizeFactor(env): number
	return 0.85 + 0.3 * env.inst
end

function StormEnvironment.lifeFactor(env): number
	return 0.75 + 0.5 * env.org
end

function StormEnvironment.describe(env): string
	return string.format(
		"MUCAPE %d | MLCAPE %d | CIN %d | shear %d kt | SRH 0-1 %d | SRH 0-3 %d | STP %.1f | %s",
		math.floor(env.mucape + 0.5),
		math.floor(env.cape + 0.5),
		math.floor(env.cinh + 0.5),
		math.floor(env.shearKt + 0.5),
		math.floor(env.srh1 + 0.5),
		math.floor(env.srh3 + 0.5),
		env.stp,
		env.hazard
	)
end

return StormEnvironment