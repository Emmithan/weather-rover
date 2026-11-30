local Weather = {}

local BASE_TEMP = 12 -- °C at ground level, averaged over the day
local DAILY_SWING = 9 -- how far temperature rises and falls over a day
local LAPSE_RATE = 0.12 -- °C lost per stud of altitude

local SEA_PRESSURE = 1013 -- hPa in settled weather
local BREWING_DROP = 14 -- hPa lost as a storm builds somewhere on the map
local STORM_DROP = 22 -- extra hPa lost when you're close to a storm

local BASE_WIND = 3 -- m/s breeze at ground level in settled weather
local ALTITUDE_WIND = 0.05 -- extra m/s per stud of altitude
local STORM_WIND = 24 -- extra m/s at the heart of a storm

-- Coldest at 4:00, warmest at 16:00
function Weather.temperatureAt(altitude: number, clockTime: number): number
	local dayCycle = math.sin((clockTime - 10) / 24 * 2 * math.pi)
	return BASE_TEMP + dayCycle * DAILY_SWING - altitude * LAPSE_RATE
end

-- Air pressure in hPa, adjusted to sea level like a real weather station reports it.
-- brewing: 0 to 1, how close the next storm is to forming
-- exposure: 0 to 1, how near you are to a storm
function Weather.pressure(brewing: number, exposure: number): number
	return SEA_PRESSURE - brewing * BREWING_DROP - exposure * STORM_DROP
end

-- Wind speed in m/s. Higher ground is windier, and storms add a lot.
function Weather.windSpeed(altitude: number, exposure: number): number
	return BASE_WIND + math.max(altitude, 0) * ALTITUDE_WIND + exposure * STORM_WIND
end

return Weather