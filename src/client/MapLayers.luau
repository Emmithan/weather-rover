local MapLayers = {}

MapLayers.LIST = {
	{ "radar", "Radar and tornado ring" },
	{ "outlook", "Outlook risk zones" },
	{ "watches", "Watch boxes" },
	{ "warnings", "Warning polygons" },
	{ "fronts", "Fronts and drylines" },
	{ "detect", "Rotation markers (MESO / TVS)" },
	{ "paths", "Tornado paths and survey dots" },
	{ "sites", "Survey beacons" },
	{ "stations", "Weather stations" },
	{ "balloons", "Balloon tracks" },
	{ "players", "Other players" },
	{ "pointer", "Off-map storm pointer" },
}

local state = {}
local listeners = {}

-- Everything is on unless it's been switched off
function MapLayers.get(key: string): boolean
	return state[key] ~= false
end

function MapLayers.set(key: string, on: boolean)
	state[key] = on
	for _, fn in listeners do
		fn(key, on)
	end
end

function MapLayers.onChange(fn)
	table.insert(listeners, fn)
end

return MapLayers