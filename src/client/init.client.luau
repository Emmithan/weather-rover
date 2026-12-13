-- Every client module, in the order they should start.
-- Each one gets its own thread and its own error trap, so a module that has to wait for something,
-- or that breaks, can't hold up or take down any of the others.
local MODULES = {
	"Loading", -- first, so the loading screen covers everything right away
	"MapData", -- before the minimap, which reads the sites it collects
	"StormWarning",
	"StormVisuals", -- before BiomeVisuals, which adds to the fog and tint it sets
	"BiomeVisuals",
	"StormCloud",
	"SkyClouds",
	"StormSound",
	"WetGround",
	"Ripples",
	"WheelSpray",
	"RoverSound",
	"Tornado",
	"TornadoReadout",
	"LightningFX",
	"HullDisplay",
	"RecoveryPrompt",
	"Barometer",
	"Driving",
	"Shop",
	"HornInput",
	"Journal",
	"Minimap", -- the polygons, paths, balloons and survey panels below all draw on its map layer
	"OutlookMap",
	"WatchMap",
	"FrontMap",
	"FrontPassage",
	"WarningPolygons",
	"DamageTrackMap",
	"SurveyHUD",
	"StationFX",
	"BalloonHUD",
	"BalloonMap",
	"FieldKit",
	"SoundingViewer",
	"ForecastPanel",
	"DiscussionPanel",
	"MapSettings",
	"SteeringReadout",
	"WarningHUD",
	"WarningNotices",
	"Sirens",
	"DishTracker",
	"Compass",
	"HUD",
	"AmbientSound",
	"TreeSway",
}

local SLOW_START = 8 -- a start() that takes longer than this many seconds is reported

local function launch(name: string)
	task.spawn(function()
		local container = script:FindFirstChild(name)
		if not container then
			warn(string.format("[Client] module '%s' not found (is it in src/client, and is the name spelled the same?)", name))
			return
		end

		local loaded, module = pcall(require, container)
		if not loaded then
			warn(string.format("[Client] %s failed to load: %s", name, tostring(module)))
			return
		end
		if type(module) ~= "table" or type(module.start) ~= "function" then
			warn(string.format("[Client] %s has no start() function", name))
			return
		end

		local began = os.clock()
		local ok, err = pcall(module.start)
		if not ok then
			warn(string.format("[Client] %s.start() failed: %s", name, tostring(err)))
		end

		-- If a module had to wait on something, this says which one (and for how long)
		local took = os.clock() - began
		if took > SLOW_START then
			warn(string.format("[Client] %s.start() was blocked for %.1f seconds (it was waiting on something)", name, took))
		end
	end)
end

for _, name in MODULES do
	launch(name)
end