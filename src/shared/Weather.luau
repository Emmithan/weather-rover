local Weather = {}

local BASE_TEMP = 12 -- °C at ground level, averaged over the day
local DAILY_SWING = 9 -- how far temperature rises and falls over a day
local LAPSE_RATE = 0.12 -- °C lost per stud of altitude

-- Coldest at 4:00, warmest at 16:00
function Weather.temperatureAt(altitude: number, clockTime: number): number
	local dayCycle = math.sin((clockTime - 10) / 24 * 2 * math.pi)
	return BASE_TEMP + dayCycle * DAILY_SWING - altitude * LAPSE_RATE
end

return Weather