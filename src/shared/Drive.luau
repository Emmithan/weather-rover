local Drive = {}

Drive.MAX_SPEED = 20 -- hard cap for any single wheel
Drive.CRUISE_SPEED = 16 -- wheel speed at full throttle in a straight line
Drive.MOVING_TURN_SPEED = 8 -- how hard you can steer while driving
Drive.PIVOT_SPEED = 10 -- how fast you spin when parked

Drive.CLIMB_START_ANGLE = math.rad(15) -- slope where the rover starts slowing down
Drive.CLIMB_FULL_ANGLE = math.rad(40) -- slope where it reaches its slowest crawl
Drive.CLIMB_MIN_SPEED = 0.6 -- fraction of forward speed left at the steepest slope

function Drive.newState()
	return { throttle = 0, steer = 0, pitch = 0, gear = 1 }
end

-- Turns player input into left and right wheel speeds.
-- lookY is the Y part of the chassis' LookVector (how far the nose points up or down).
function Drive.step(state, dt: number, throttleInput: number, steerInput: number, lookY: number, speedScale: number?)
	local scale = speedScale or 1
	-- Ease inputs in and out so the rover feels weighty, not twitchy
	local blend = math.min(dt * 6, 1)
	state.throttle += (throttleInput - state.throttle) * blend
	state.steer += (steerInput - state.steer) * blend

	-- Slope along the direction of travel only (ignores sideways roll and small bumps)
	local pitch = math.abs(math.asin(math.clamp(lookY, -1, 1)))
	state.pitch += (pitch - state.pitch) * math.min(dt * 2, 1)

	local steepness = math.clamp(
		(state.pitch - Drive.CLIMB_START_ANGLE) / (Drive.CLIMB_FULL_ANGLE - Drive.CLIMB_START_ANGLE),
		0,
		1
	)
	local targetGear = 1 - steepness * (1 - Drive.CLIMB_MIN_SPEED)
	state.gear += (targetGear - state.gear) * math.min(dt * 2, 1)

	-- The gear only limits forward speed, so turning always stays responsive
	local forward = state.throttle * Drive.CRUISE_SPEED * scale * state.gear

	-- Turn rate is strong when parked, gentler when moving
	local moving = math.clamp(math.abs(state.throttle), 0, 1)
	local turnRate = Drive.PIVOT_SPEED + (Drive.MOVING_TURN_SPEED - Drive.PIVOT_SPEED) * moving
	local turn = state.steer * turnRate

	-- Outside wheels speed up while inside wheels slow down
	local top = Drive.MAX_SPEED * scale
	local leftSpeed = math.clamp(forward + turn, -top, top)
	local rightSpeed = math.clamp(forward - turn, -top, top)
	return leftSpeed, rightSpeed
end

return Drive