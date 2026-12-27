--[[
	FastCast2 functional tests.

	These cover the checklist in TESTS.md: initialization, the three cast
	variants, every public event, movement modes, cast manipulation,
	high-fidelity behavior, and trajectory updates.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local FastCast = require(ReplicatedStorage:WaitForChild("FastCast2"))

local Framework = require(script.Parent.Framework)
local TestEventsModule = script.Parent:WaitForChild("TestEventsModule")

local CAST_TYPES = { "Raycast", "Blockcast", "Spherecast" }
local HIT_TIMEOUT = 5
local VISUALIZE_CASTS = true

local arenaCounter = 0
local runtimeInitialized = false
local parallelRuntimeInitialized = false

local function initializeParallelRuntime()
	if parallelRuntimeInitialized then
		return
	end

	if runtimeInitialized then
		FastCast.DeInit()
		runtimeInitialized = false
	end

	FastCast.InitParallel(2, "BulkMoveTo")
	parallelRuntimeInitialized = true
end

local function initializeRuntime()
	if runtimeInitialized then
		return
	end

	FastCast.Init("BulkMoveTo")
	runtimeInitialized = true
end

local function createArena(expect: any?): Folder
	arenaCounter += 1
	local arena = Instance.new("Folder")
	arena.Name = "FastCast2TestArena" .. arenaCounter
	arena.Parent = workspace
	if expect then
		expect.cleanup(function()
			if arena.Parent then
				arena:Destroy()
			end
		end)
	end
	return arena
end

local function createWall(parent: Instance, position: Vector3, size: Vector3): Part
	local wall = Instance.new("Part")
	wall.Name = "Wall"
	wall.Anchored = true
	wall.CanCollide = true
	wall.CanQuery = true
	wall.Size = size
	wall.Position = position
	wall.Parent = parent
	return wall
end

local function newCaster(expect: any): any
	local caster = FastCast.new()
	expect.cleanup(function()
		caster:Destroy()
	end)
	return caster
end

local function createContainer(parent: Instance): Folder
	local container = Instance.new("Folder")
	container.Name = "Projectiles"
	container.Parent = parent
	return container
end

local function makeBehavior(container: Instance): any
	local behavior = FastCast.newBehavior()
	behavior.MaxDistance = 1e6
	behavior.Acceleration = Vector3.zero
	behavior.VisualizeCasts = VISUALIZE_CASTS
	behavior.CosmeticBulletContainer = container

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = true
	params.FilterDescendantsInstances = { container }
	behavior.RaycastParams = params

	return behavior
end

-- Use the matching WorldRoot query to verify test geometry is ready
-- before involving a parallel worker.
local function queryDirect(
	castType: string,
	origin: Vector3,
	direction: Vector3,
	params: RaycastParams
): RaycastResult?
	local displacement = direction.Unit * 20
	if castType == "Blockcast" then
		return workspace:Blockcast(CFrame.new(origin), Vector3.one, displacement, params)
	elseif castType == "Spherecast" then
		return workspace:Spherecast(origin, 0.5, displacement, params)
	end
	return workspace:Raycast(origin, displacement, params)
end

local function createParallelCaster(events: { [string]: any }?, expect: any?): any
	initializeParallelRuntime()
	local caster = FastCast.new()

	for name, fn in events or {} do
		caster[name] = fn
	end

	if expect then
		expect.cleanup(function()
			if caster.CasterId ~= nil and not caster._destroying then
				caster:Destroy()
			end
		end)
	end

	return caster
end

local function fire(caster: any, castType: string, origin: Vector3, direction: Vector3, velocity: number, behavior: any)
	if castType == "Blockcast" then
		caster:BlockcastFire(origin, Vector3.one, direction, velocity, behavior)
	elseif castType == "Spherecast" then
		caster:SpherecastFire(origin, 0.5, direction, velocity, behavior)
	else
		caster:RaycastFire(origin, direction, velocity, behavior)
	end
end

-- IMPORTANT: Keep this helper for tests known to be unreliable/intermittent.
-- Its purpose is to reduce false failures caused by timing, frame scheduling, or
-- Roblox spatial-query behavior; do not remove retries or replace them with a
-- single attempt just to make the test look deterministic. Keep attempts bounded,
-- and make each attempt create and clean up its own scene/caster so retries don't
-- reuse stale state or leak active casts. A failure after all attempts should
-- still fail the test and include useful diagnostics.
local function retry(attempts: number, delayBetweenAttempts: number, runAttempt: (number) -> boolean): boolean
	for attempt = 1, attempts do
		if runAttempt(attempt) then
			return true
		end

		if attempt < attempts then
			task.wait(delayBetweenAttempts)
		end
	end

	return false
end

local function registerSerialCastTypes(test: (string, any) -> ())
	for _, castType in CAST_TYPES do
		test("Serial " .. castType .. " reaches a wall", function(expect)
			local MAX_ATTEMPTS = 3
			local ATTEMPT_TIMEOUT = 1.5
			local lastFailure = "no attempt ran"

			initializeRuntime()

			local didHit = retry(MAX_ATTEMPTS, 0.1, function()
				-- Build a fresh scene and caster for every attempt. A failed cast
				-- keeps moving past the wall, so it cannot be reused for a retry.
				local arena = createArena(expect)
				local wall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				behavior.MaxLifetime = 3
				behavior.HighFidelitySegmentSize = 0.25
				behavior.UserData = { TestTag = castType }

				local hitInstance = nil
				local terminated = false
				local stepCount = 0
				local castData = nil
				local caster = newCaster(expect)
				caster.CastFire = function(cast)
					castData = cast
				end
				caster.OnStep = function()
					stepCount += 1
				end
				caster.Hit = function(_, result)
					hitInstance = result.Instance
				end
				caster.CastTerminating = function()
					terminated = true
				end

				-- Allow newly-created parts to enter the spatial-query data before
				-- attempting the cast, but still retry if the engine misses it.
				task.wait()
				fire(caster, castType, Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)

				expect.truthy(castData, castType .. " did not expose its cast through CastFire")
				expect.equal(castData.Type, FastCast.CastType[castType], castType .. " cast type was wrong")
				expect.equal(castData.ID, nil, castType .. " should not expose an individual cast ID")
				expect.equal(castData.CasterId, caster.CasterId, castType .. " CasterId was wrong")
				expect.equal(castData.CFrame.Position, Vector3.zero, castType .. " initial CFrame was wrong")
				expect.equal(castData.StateInfo.Trajectory.Origin, Vector3.zero, castType .. " trajectory origin was wrong")
				expect.equal(
					castData.StateInfo.Trajectory.InitialVelocity,
					Vector3.new(0, 0, -120),
					castType .. " initial velocity was wrong"
				)
				expect.equal(castData.StateInfo.Trajectory.Acceleration, behavior.Acceleration, castType .. " acceleration was wrong")
				expect.equal(castData.StateInfo.MaxLifetime, behavior.MaxLifetime, castType .. " MaxLifetime was not copied")
				expect.equal(castData.StateInfo.HighFidelitySegmentSize, 0.25, castType .. " segment size was not copied")
				expect.equal(castData.UserData.TestTag, castType, castType .. " UserData was not copied")
				expect.equal(castData.RayInfo.WorldRoot, workspace, castType .. " WorldRoot was wrong")
				expect.equal(castData.RayInfo.MaxDistance, behavior.MaxDistance, castType .. " MaxDistance was wrong")
				expect.equal(typeof(castData.RayInfo.Parameters), "RaycastParams", castType .. " RaycastParams was missing")
				if castType == "Blockcast" then
					expect.equal(castData.RayInfo.Size, Vector3.one, "Blockcast size was not exposed")
				elseif castType == "Spherecast" then
					expect.equal(castData.RayInfo.Radius, 0.5, "Spherecast radius was not exposed")
				end

				local hitObserved = Framework.waitFor(function()
					return hitInstance ~= nil
				end, ATTEMPT_TIMEOUT)

				if not hitObserved then
					local stateInfo = castData and castData.StateInfo
					lastFailure = string.format(
						"attempt missed (OnStep: %d, runtime: %s, distance: %s, active: %s)",
						stepCount,
						if stateInfo then tostring(stateInfo.TotalRuntime) else "unavailable",
						if stateInfo then tostring(stateInfo.DistanceCovered) else "unavailable",
						tostring(stateInfo ~= nil and not castData._Destroying)
					)
					caster:Destroy()
					arena:Destroy()
					return false
				end

				expect.equal(hitInstance, wall, castType .. " hit the wrong instance")
				expect.truthy(
					Framework.waitFor(function()
						return terminated
					end, ATTEMPT_TIMEOUT),
					castType .. " never terminated after the hit"
				)

				caster:Destroy()
				arena:Destroy()
				return true
			end)

			expect.truthy(
				didHit,
				string.format("%s never registered a hit after %d attempts (%s)", castType, MAX_ATTEMPTS, lastFailure)
			)

		end)
	end
end

-- IMPORTANT: Keep bounded retries for tests that depend on Roblox's spatial
-- query/frame scheduling. These tests can be intermittent even with correct
-- code; do not remove the retry policy or collapse it to one attempt. Every
-- attempt must use a fresh scene and caster, clean them up, and still fail after
-- all attempts if the expected behavior is never observed.
local function retryParallel(
	attempts: number,
	delayBetweenAttempts: number,
	runAttempt: (number) -> boolean
): (boolean, string)
	local lastFailure = "no attempt ran"
	for attempt = 1, attempts do
		local succeeded, failure = runAttempt(attempt)
		if succeeded then
			return true, failure or lastFailure
		end
		lastFailure = failure or ("attempt " .. tostring(attempt) .. " failed")
		if attempt < attempts then
			task.wait(delayBetweenAttempts)
		end
	end
	return false, lastFailure
end

local function registerParallelCastTypes(test: (string, any) -> ())
	for _, castType in CAST_TYPES do
		test(castType .. " reaches a wall", function(expect)
			-- Spatial-query readiness can be frame-dependent in Studio. Retry
			-- with a fresh scene/caster, but first prove the matching direct query
			-- can hit this attempt's wall. This keeps a missing FastCast hit
			-- distinguishable from geometry that is not queryable yet.
			local succeeded, lastFailure = retryParallel(3, 0.1, function(attempt)
				local arena = createArena()
				local wall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				behavior.HighFidelityBehavior = FastCast.HighFidelityBehavior.Always
				behavior.HighFidelitySegmentSize = 1

				local directResult = nil
				local directReady = Framework.waitFor(function()
					directResult = queryDirect(
						castType,
						Vector3.zero,
						Vector3.new(0, 0, -1),
						behavior.RaycastParams
					)
					return directResult ~= nil and directResult.Instance == wall
				end, 1.5)

				if not directReady then
					local detail = string.format(
						"attempt %d: direct %s query did not hit setup wall (instance=%s)",
						attempt,
						castType,
						tostring(directResult and directResult.Instance)
					)
					arena:Destroy()
					return false, detail
				end

				local hitInstance = nil
				local terminated = false
				local caster = createParallelCaster({
					Hit = function(_, result)
						hitInstance = result.Instance
					end,
					CastTerminating = function()
						terminated = true
					end,
				})

				fire(caster, castType, Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)

				local hitObserved = Framework.waitFor(function()
					return hitInstance ~= nil
				end, 1.5)
				local terminationObserved = hitObserved and Framework.waitFor(function()
					return terminated
				end, 1.5)

				local correctHit = hitObserved and hitInstance == wall
				local detail = string.format(
					"attempt %d: direct query=wall, FastCast hit=%s, terminated=%s",
					attempt,
					tostring(hitInstance),
					tostring(terminated)
				)

				caster:Destroy()
				Framework.waitFor(function()
					return caster.CasterId == nil
				end, 1)
				arena:Destroy()

				if not correctHit or not terminationObserved then
					return false, detail
				end
				return true, detail
			end)

			expect.truthy(
				succeeded,
				castType .. " did not hit and terminate after 3 fresh attempts (" .. lastFailure .. ")"
			)
		end)
	end
end


return function()
	return {
		Framework.describe("FastCastBehavior", function(test)
			test("newBehavior returns the documented defaults", function(expect)
				local behavior = FastCast.newBehavior()

				expect.equal(behavior.MaxDistance, 1000, "MaxDistance default changed")
				expect.equal(behavior.MaxLifetime, nil, "MaxLifetime should be unlimited by default")
				expect.equal(behavior.MaxPiercesPerStep, 1, "MaxPiercesPerStep default changed")
				expect.near(behavior.Acceleration, Vector3.zero, 1e-6, "Acceleration default changed")
				expect.equal(
					behavior.HighFidelityBehavior,
					FastCast.HighFidelityBehavior.Default,
					"HighFidelityBehavior default changed"
				)
				expect.equal(behavior.HighFidelitySegmentSize, 0.5, "HighFidelitySegmentSize default changed")
				expect.equal(behavior.CosmeticBulletTemplate, nil, "CosmeticBulletTemplate default changed")
				expect.equal(behavior.CosmeticBulletContainer, nil, "CosmeticBulletContainer default changed")
				expect.equal(behavior.AutoIgnoreContainer, true, "AutoIgnoreContainer default changed")
				expect.equal(behavior.CloneTemplate, true, "CloneTemplate should be enabled by default")
				expect.equal(behavior.VisualizeCasts, false, "VisualizeCasts should be disabled by default")
				expect.equal(type(behavior.VisualizeCastSettings), "table", "visualization settings are missing")
			end)

			test("newBehavior returns independent nested configuration", function(expect)
				local first = FastCast.newBehavior()
				local second = FastCast.newBehavior()

				first.VisualizeCastSettings.Debug_SegmentSize = 99

				expect.truthy(
					second.VisualizeCastSettings.Debug_SegmentSize ~= 99,
					"visualization settings were shared between behaviors"
				)
			end)
		end),

		Framework.describe("FastCastSignal", function(test)
			test("Once, Wait, and DisconnectAll behave as expected", function(expect)
				local caster = newCaster(expect)
				local signal = caster.Hit
				local onceValue = nil
				local waitValue = nil
				local disconnectedCount = 0

				signal:Once(function(value)
					onceValue = value
				end)
				signal:Fire("first")
				signal:Fire("second")
				expect.equal(onceValue, "first", "Once listener fired more than once or missed the first value")

				task.spawn(function()
					waitValue = signal:Wait()
				end)
				task.wait()
				signal:Fire("waited")
				expect.truthy(
					Framework.waitFor(function()
						return waitValue ~= nil
					end, HIT_TIMEOUT),
					"Wait did not resume when the signal fired"
				)
				expect.equal(waitValue, "waited", "Wait returned the wrong value")

				signal:Connect(function()
					disconnectedCount += 1
				end)
				signal:DisconnectAll()
				signal:Fire("after disconnect")
				expect.equal(disconnectedCount, 0, "DisconnectAll left a listener connected")
				caster:Destroy()
			end)
		end),

		Framework.describe("FastCastSerial", function(test)
			test("initializes and destroys", function(expect)
				local caster = newCaster(expect)
				initializeRuntime()

				expect.equal(type(caster.CasterId), "number", "caster did not receive a numeric ID")

				caster:Destroy()
				expect.equal(getmetatable(caster), nil, "destroy did not clear the metatable")
			end)

			test("Stop pauses simulation and Init resumes it", function(expect)
				local arena = createArena(expect)
				local wall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
				local container = createContainer(arena)
				local behavior = makeBehavior(container)

				local hitInstance = nil
				local stepCount = 0
				local lengthChangedCount = 0
				local terminating = false
				local stepRuntime = nil
				local stepDistance = nil
				local castData = nil
				local caster = newCaster(expect)
				caster.CastFire = function(cast)
					castData = cast
				end
				caster.Hit = function(_, result)
					hitInstance = result.Instance
				end
				caster.OnStep = function(cast)
					stepCount += 1
					if cast and cast.StateInfo then
						stepRuntime = cast.StateInfo.TotalRuntime
						stepDistance = cast.StateInfo.DistanceCovered
					end
				end
				caster.LengthChanged = function()
					lengthChangedCount += 1
				end
				caster.CastTerminating = function()
					terminating = true
				end
				initializeRuntime()

				FastCast.Stop()
				-- Keep a failed assertion from leaving the singleton runtime stopped
				-- and causing unrelated tests to fail afterward.
				expect.cleanup(function()
					FastCast.Init()
				end)

				task.wait(0.1)
				fire(caster, "Raycast", Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)
				task.wait(0.1)
				expect.equal(stepCount, 0, "cast advanced while simulation was stopped")
				expect.equal(hitInstance, nil, "cast hit while simulation was stopped")

				FastCast.Init()
				local resumed = Framework.waitFor(function()
					return stepCount > 0
				end, HIT_TIMEOUT)
				expect.truthy(resumed, "simulation did not resume after Init (no OnStep callback)")

				local hitObserved = Framework.waitFor(function()
					return hitInstance ~= nil
				end, HIT_TIMEOUT)
				local probeResult = workspace:Raycast(
					Vector3.zero,
					Vector3.new(0, 0, -30),
					behavior.RaycastParams
				)
				local activeCast = castData and castData.StateInfo and castData
				local stateInfo = activeCast and activeCast.StateInfo
				expect.truthy(
					hitObserved,
					string.format(
						"simulation resumed but cast did not register a hit (steps: %d; last step runtime: %s; last step distance: %s; LengthChanged: %d; terminating: %s; active cast: %s; active runtime: %s; active distance: %s; direct raycast: %s)",
						stepCount,
						tostring(stepRuntime),
						tostring(stepDistance),
						lengthChangedCount,
						tostring(terminating),
						tostring(activeCast ~= nil),
						tostring(stateInfo and stateInfo.TotalRuntime),
						tostring(stateInfo and stateInfo.DistanceCovered),
						if probeResult then probeResult.Instance:GetFullName() else "<no hit>"
					)
				)
				if hitObserved then
					expect.equal(hitInstance, wall, "resumed cast hit the wrong instance")
				end

				caster:Destroy()
				arena:Destroy()
			end)
			test("RaycastFire fires CastFire synchronously", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)

				local firedCast = nil
				local caster = newCaster(expect)
				caster.CastFire = function(cast)
					firedCast = cast
				end
				initializeRuntime()

				fire(caster, "Raycast", Vector3.new(0, 0, 0), Vector3.new(0, 0, -1), 60, behavior)

				expect.truthy(firedCast, "CastFire did not run")
				expect.equal(firedCast.Type, FastCast.CastType.Raycast, "wrong cast type")
				expect.equal(firedCast.CFrame.Position, Vector3.new(0, 0, 0), "cast origin is wrong")

				FastCast.TerminateCast(firedCast)
				caster:Destroy()
				arena:Destroy()
			end)

			registerSerialCastTypes(test)

			test("event callbacks assigned after Init still fire", function(expect)
				local arena = createArena(expect)
				-- Keep this test focused on late Signal connections. A thick wall
				-- avoids making it depend on high-fidelity substep behavior.
				local wall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 10))
				local container = createContainer(arena)
				local behavior = makeBehavior(container)

				local caster = newCaster(expect)
				initializeRuntime()

				local hitInstance = nil
				caster.Hit:Connect(function(_, result)
					hitInstance = result.Instance
				end)

				task.wait() -- Allow newly-created parts to enter spatial query data.
				fire(caster, "Raycast", Vector3.new(0, 0, 0), Vector3.new(0, 0, -1), 120, behavior)

				expect.truthy(
					Framework.waitFor(function()
						return hitInstance ~= nil
					end, HIT_TIMEOUT),
					"Hit Signal connected after Init never fired"
				)
				expect.equal(hitInstance, wall, "Hit callback fired for the wrong instance")

				caster:Destroy()
				arena:Destroy()
			end)

			test("events are Signals that support multiple listeners and Disconnect", function(expect)
				local arena = createArena(expect)
				-- This test exercises Signal listener behavior, not thin-wall raycast
				-- precision. Keep the wall thicker than a typical frame's displacement
				-- so a fast cast cannot skip it at a segment boundary.
				local wall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 10))
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				-- This test verifies Signal listener semantics, not ordinary-step
				-- collision timing. Always mode substeps the cast and prevents a
				-- fast cast from skipping the wall between simulation frames.
				behavior.HighFidelityBehavior = FastCast.HighFidelityBehavior.Always
				behavior.HighFidelitySegmentSize = 1

				local firstCount = 0
				local secondCount = 0
				local anyHitCount = 0
				local anyHitInstance = nil
				local stepCount = 0
				local terminated = false
				local castData = nil
				local latestPosition = nil
				local latestRuntime = nil
				local latestDistance = nil

				local caster = newCaster(expect)
				caster.CastFire = function(cast)
					castData = cast
				end
				local firstConnection = caster.Hit:Connect(function(_, result)
					if result.Instance == wall then
						firstCount += 1
					end
				end)
				caster.Hit:Connect(function(_, result)
					anyHitCount += 1
					anyHitInstance = result.Instance
					if result.Instance == wall then
						secondCount += 1
					end
				end)
				caster.OnStep = function(cast)
					stepCount += 1
					latestPosition = cast.Position
					latestRuntime = cast.StateInfo.TotalRuntime
					latestDistance = cast.StateInfo.DistanceCovered
				end
				caster.CastTerminating = function()
					terminated = true
				end
				initializeRuntime()

				-- A disconnected listener must not receive the event.
				firstConnection:Disconnect()

				task.wait() -- Allow newly-created parts to enter spatial query data.
				local directResult = workspace:Raycast(
					Vector3.zero,
					Vector3.new(0, 0, -20),
					behavior.RaycastParams
				)
				expect.equal(
					directResult and directResult.Instance,
					wall,
					"direct raycast in the Signal test did not hit its wall"
				)

				fire(caster, "Raycast", Vector3.new(0, 0, 0), Vector3.new(0, 0, -1), 120, behavior)
				local clonedParamsResult = workspace:Raycast(
					Vector3.zero,
					Vector3.new(0, 0, -20),
					castData.RayInfo.Parameters
				)
				expect.equal(
					clonedParamsResult and clonedParamsResult.Instance,
					wall,
					"FastCast cast's cloned RaycastParams did not hit the Signal test wall"
				)

				local hitOrTerminationObserved = Framework.waitFor(function()
					return anyHitCount > 0 or terminated
				end, HIT_TIMEOUT)
				expect.truthy(
					hitOrTerminationObserved,
					string.format(
						"cast neither delivered Hit nor terminated (OnStep callbacks: %d, latest position: %s, runtime: %s, distance: %s, any hit: %s, active: %s)",
						stepCount,
						tostring(latestPosition),
						tostring(latestRuntime),
						tostring(latestDistance),
						tostring(anyHitInstance),
						tostring(castData ~= nil and castData.StateInfo ~= nil and not castData._Destroying)
					)
				)
				expect.truthy(
					secondCount > 0,
					string.format(
						"cast terminated or hit without reaching the connected wall listener (OnStep callbacks: %d, hit instance: %s)",
						stepCount,
						tostring(anyHitInstance)
					)
				)
				expect.equal(firstCount, 0, "disconnected Signal listener still fired")

				caster:Destroy()
				arena:Destroy()
			end)

			test("Active casts expose and update PreviousPosition", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				local origin = Vector3.new(0, 1000, 0)

				local caster = newCaster(expect)
				initializeRuntime()

				local cast = caster:RaycastFire(origin, Vector3.xAxis, 60, behavior)
				expect.equal(cast.PreviousPosition, origin, "PreviousPosition should start at the cast origin")

				expect.truthy(
					Framework.waitFor(function()
						return cast.PreviousPosition.X > origin.X
					end, HIT_TIMEOUT),
					"PreviousPosition did not advance with the simulated cast"
				)

				FastCast.TerminateCast(cast)
				caster:Destroy()
				arena:Destroy()
			end)

			test("ActiveCast uses plain writable trajectory properties", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				local caster = newCaster(expect)
				initializeRuntime()

				local cast = caster:RaycastFire(Vector3.zero, Vector3.xAxis, 60, behavior)
				expect.equal(getmetatable(cast), nil, "ActiveCast should not use a metatable")

				local position = Vector3.new(5, 10, 15)
				local velocity = Vector3.new(20, 30, 40)
				local acceleration = Vector3.new(0, -workspace.Gravity, 0)

				cast.Position = position
				cast.Velocity = velocity
				cast.Acceleration = acceleration

				local applied = Framework.waitFor(function()
					local trajectory = cast.StateInfo and cast.StateInfo.Trajectory
					return trajectory
						and trajectory.Origin == position
						and trajectory.InitialVelocity == velocity
						and trajectory.Acceleration == acceleration
				end, HIT_TIMEOUT)

				expect.truthy(applied, "direct ActiveCast property assignments were not applied")
				expect.equal(typeof(cast.Position), "Vector3", "Position should remain readable")
				expect.equal(typeof(cast.Velocity), "Vector3", "Velocity should remain readable")
				expect.equal(cast.Acceleration, acceleration, "Acceleration should remain readable")

				FastCast.TerminateCast(cast)
				caster:Destroy()
				arena:Destroy()
			end)

			test("MaxPiercesPerStep checks multiple hits in one movement segment", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local firstWall = createWall(arena, Vector3.new(0, 0, -5), Vector3.new(50, 50, 1))
				local secondWall = createWall(arena, Vector3.new(0, 0, -10), Vector3.new(50, 50, 1))
				local finalWall = createWall(arena, Vector3.new(0, 0, -15), Vector3.new(50, 50, 1))
				local behavior = makeBehavior(container)
				behavior.MaxPiercesPerStep = 3
				behavior.HighFidelityBehavior = FastCast.HighFidelityBehavior.Default

				local stepCount = 0
				local piercedSteps = {}
				local eventOrder = {}
				local hitInstance = nil
				local hitStep = nil
				local caster = newCaster(expect)
				caster.OnStep = function()
					stepCount += 1
				end
				caster.CanPierce = function(_, result)
					return result.Instance == firstWall or result.Instance == secondWall
				end
				caster.Pierced = function()
					table.insert(piercedSteps, stepCount)
					table.insert(eventOrder, "Pierced")
				end
				caster.Hit = function(_, result)
					hitInstance = result.Instance
					hitStep = stepCount
					table.insert(eventOrder, "Hit")
				end
				initializeRuntime()

				task.wait() -- Allow newly-created parts to enter spatial query data.
				caster:RaycastFire(Vector3.zero, Vector3.new(0, 0, -1), 100000, behavior)

				expect.truthy(
					Framework.waitFor(function()
						return hitInstance ~= nil
					end, HIT_TIMEOUT),
					"MaxPiercesPerStep did not continue to the final wall"
				)
				expect.equal(#piercedSteps, 2, "expected exactly two pierce events")
				expect.equal(hitInstance, finalWall, "cast stopped at the wrong wall")
				expect.equal(piercedSteps[1], piercedSteps[2], "pierces occurred in different simulation steps")
				expect.equal(hitStep, piercedSteps[1], "final hit occurred in a different simulation step")
				expect.equal(table.concat(eventOrder, ","), "Hit,Pierced,Pierced", "callbacks did not follow the configured Hit-before-Pierced dispatch order")

				caster:Destroy()
				arena:Destroy()
			end)

			test("CanPierce passes through a thick wall and hits the next wall", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local thickWall = createWall(arena, Vector3.new(0, 0, -10), Vector3.new(50, 50, 20))
				local finalWall = createWall(arena, Vector3.new(0, 0, -25), Vector3.new(50, 50, 1))
				local behavior = makeBehavior(container)
				behavior.MaxPiercesPerStep = 2
				behavior.HighFidelityBehavior = FastCast.HighFidelityBehavior.Default

				local stepCount = 0
				local piercedStep = nil
				local hitStep = nil
				local hitInstance = nil
				local caster = newCaster(expect)
				caster.OnStep = function()
					stepCount += 1
				end
				caster.CanPierce = function(_, result)
					return result.Instance == thickWall
				end
				caster.Pierced = function(_, result)
					if result.Instance == thickWall then
						piercedStep = stepCount
					end
				end
				caster.Hit = function(_, result)
					hitInstance = result.Instance
					hitStep = stepCount
				end
				initializeRuntime()

				task.wait() -- Allow newly-created parts to enter spatial query data.
				caster:RaycastFire(Vector3.new(0, 0, 10), Vector3.new(0, 0, -1), 100000, behavior)

				expect.truthy(
					Framework.waitFor(function()
						return hitInstance ~= nil
					end, HIT_TIMEOUT),
					"cast did not hit the wall behind the thick pierceable wall"
				)
				expect.equal(piercedStep, hitStep, "thick wall pierce and next-wall hit should occur in the same simulation step")
				expect.equal(hitInstance, finalWall, "cast should hit the wall behind the thick pierceable wall")

				caster:Destroy()
				arena:Destroy()
			end)

			test("Pierced and CanPierce run when a cast is allowed through", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				behavior.MaxDistance = 80

				createWall(arena, Vector3.new(0, 0, -20), Vector3.new(50, 50, 2))

				local canPierceCount = 0
				local canPierceInstances = {}
				local piercedCount = 0
				local piercedInstances = {}
				local hitInstances = {}
				local terminated = false
				local castData = nil

				local caster = newCaster(expect)
				caster.CastFire = function(cast)
					castData = cast
				end
				caster.CanPierce = function(_, result)
					canPierceCount += 1
					table.insert(canPierceInstances, result.Instance:GetFullName())
					return true
				end
				caster.Pierced = function(_, result)
					piercedCount += 1
					table.insert(piercedInstances, result.Instance:GetFullName())
				end
				caster.Hit = function(_, result)
					table.insert(hitInstances, result.Instance:GetFullName())
				end
				caster.CastTerminating = function()
					terminated = true
				end
				initializeRuntime()

				task.wait() -- Allow newly-created parts to enter spatial query data.
				local probeResult = workspace:Raycast(
					Vector3.zero,
					Vector3.new(0, 0, -80),
					behavior.RaycastParams
				)
				fire(caster, "Raycast", Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)

				local terminatedObserved = Framework.waitFor(function()
					return terminated
				end, HIT_TIMEOUT)
				expect.truthy(
					terminatedObserved,
					string.format(
						"cast never terminated (CanPierce calls: %d; Pierced events: %d; Hit events: %d; direct raycast: %s)",
						canPierceCount,
						piercedCount,
						#hitInstances,
						if probeResult then probeResult.Instance:GetFullName() else "<no hit>"
					)
				)
				expect.truthy(
					piercedCount > 0,
					string.format(
						"cast terminated without a Pierced event (CanPierce calls: %d; instances passed to CanPierce: [%s]; Pierced events: %d [%s]; Hit events: [%s]; direct raycast: %s; MaxPiercesPerStep: %s)",
						canPierceCount,
						table.concat(canPierceInstances, ", "),
						piercedCount,
						table.concat(piercedInstances, ", "),
						table.concat(hitInstances, ", "),
						if probeResult then probeResult.Instance:GetFullName() else "<no hit>",
						tostring(behavior.MaxPiercesPerStep or 1)
					)
				)

				caster:Destroy()
				arena:Destroy()
			end)			test("LengthChanged runs when enabled", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)

				local lengthChanges = 0
				local caster = newCaster(expect)
				caster.LengthChanged = function()
					lengthChanges += 1
				end
				initializeRuntime()

				fire(caster, "Raycast", Vector3.new(0, 0, 0), Vector3.new(0, 0, -1), 120, behavior)
				Framework.waitFor(function()
					return lengthChanges > 0
				end, HIT_TIMEOUT)

				expect.greaterThan(lengthChanges, 0, "LengthChanged never fired")

				caster:Destroy()
				arena:Destroy()
			end)

			test("terminating from OnStep preserves the queued termination event", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)

				local stepCount = 0
				local terminationCount = 0
				local caster = newCaster(expect)
				caster.OnStep:Connect(function(cast)
					stepCount += 1
					FastCast.TerminateCast(cast)
				end)
				caster.CastTerminating:Connect(function()
					terminationCount += 1
				end)
				initializeRuntime()

				local cast = caster:RaycastFire(Vector3.new(0, 1000, 0), Vector3.xAxis, 60, behavior)
				expect.truthy(
					Framework.waitFor(function()
						return terminationCount > 0
					end, HIT_TIMEOUT),
					"termination queued by OnStep was lost"
				)
				expect.equal(stepCount, 1, "OnStep fired again after requesting termination")
				expect.equal(terminationCount, 1, "CastTerminating fired more than once")
				expect.equal(cast.StateInfo, nil, "terminated cast was not cleared")
				caster:Destroy()
				arena:Destroy()
			end)

			test("terminating from LengthChanged preserves the queued termination event", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)

				local lengthChangedCount = 0
				local lengthChangesAtTermination = 0
				local terminationCount = 0
				local caster = newCaster(expect)
				caster.LengthChanged:Connect(function(cast)
					lengthChangedCount += 1
					FastCast.TerminateCast(cast)
				end)
				caster.CastTerminating:Connect(function()
					terminationCount += 1
					lengthChangesAtTermination = lengthChangedCount
				end)
				initializeRuntime()

				local cast = caster:RaycastFire(Vector3.new(0, 1000, 0), Vector3.xAxis, 60, behavior)
				expect.truthy(
					Framework.waitFor(function()
						return terminationCount > 0
					end, HIT_TIMEOUT),
					"termination queued by LengthChanged was lost"
				)
				expect.greaterThan(lengthChangedCount, 0, "LengthChanged never fired")
				expect.equal(lengthChangedCount, lengthChangesAtTermination, "LengthChanged fired after termination completed")
				expect.equal(terminationCount, 1, "CastTerminating fired more than once")
				expect.equal(cast.StateInfo, nil, "terminated cast was not cleared")
				caster:Destroy()
				arena:Destroy()
			end)

			test("terminating from Pierced preserves the queued termination event", function(expect)
				local arena = createArena(expect)
				local wall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				behavior.MaxDistance = 100

				local canPierceCount = 0
				local piercedCount = 0
				local terminationCount = 0
				local hitCount = 0
				local lastCanPierceInstance = nil
				local lastCanPierceResult = nil
				local lastStepRuntime = nil
				local lastStepDistance = nil
				local castData = nil
				local caster = newCaster(expect)
				caster.CanPierce = function(_, result)
					canPierceCount += 1
					lastCanPierceInstance = result.Instance:GetFullName()
					lastCanPierceResult = result
					return result.Instance == wall
				end
				caster.CastFire = function(cast)
					castData = cast
				end
				caster.OnStep = function(cast)
					lastStepRuntime = cast.StateInfo.TotalRuntime
					lastStepDistance = cast.StateInfo.DistanceCovered
				end
				caster.Hit:Connect(function()
					hitCount += 1
				end)
				caster.Pierced:Connect(function(cast)
					piercedCount += 1
					FastCast.TerminateCast(cast)
				end)
				caster.CastTerminating:Connect(function()
					terminationCount += 1
				end)
				initializeRuntime()

				task.wait() -- Allow newly-created parts to enter spatial query data.
				local cast = caster:RaycastFire(Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)
				local terminated = Framework.waitFor(function()
					return terminationCount > 0
				end, HIT_TIMEOUT)
				local probeResult = workspace:Raycast(
					Vector3.zero,
					Vector3.new(0, 0, -30),
					behavior.RaycastParams
				)
				local directHit = if probeResult then probeResult.Instance:GetFullName() else "<no hit>"
				local canPierceResult = if lastCanPierceResult then lastCanPierceResult.Instance:GetFullName() else "<not called>"
				expect.truthy(
					terminated,
					string.format(
						"CastTerminating never fired (CanPierce: %d; last CanPierce instance: %s; Pierced: %d; Hit: %d; OnStep runtime: %s; OnStep distance: %s; direct raycast: %s)",
						canPierceCount,
						tostring(lastCanPierceInstance),
						piercedCount,
						hitCount,
						tostring(lastStepRuntime),
						tostring(lastStepDistance),
						directHit
					)
				)
				expect.greaterThan(
					piercedCount,
					0,
					string.format(
						"Pierced never fired (CanPierce calls: %d; last result: %s; Hit events: %d; direct raycast: %s)",
						canPierceCount,
						canPierceResult,
						hitCount,
						directHit
					)
				)
				expect.equal(terminationCount, 1, "CastTerminating fired more than once")
				expect.equal(cast.StateInfo, nil, "terminated cast was not cleared")
				caster:Destroy()
				arena:Destroy()
			end)
			test("fire methods return their active cast", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				local caster = newCaster(expect)
				initializeRuntime()

				local cast = caster:RaycastFire(Vector3.zero, Vector3.new(0, 0, -1), 60, behavior)
				expect.truthy(cast, "RaycastFire did not return a cast")
				expect.equal(cast.Type, FastCast.CastType.Raycast, "RaycastFire returned the wrong cast")

				FastCast.TerminateCast(cast)
				caster:Destroy()
				arena:Destroy()
			end)

			test("direct velocity and acceleration changes preserve cast position and runtime", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				local caster = newCaster(expect)
				initializeRuntime()

				local cast = caster:RaycastFire(Vector3.zero, Vector3.new(0, 0, -1), 60, behavior)
				local runtime = cast.StateInfo.TotalRuntime
				local position = cast.Position

				cast.Velocity = Vector3.new(10, 0, 0)
				expect.equal(cast.Position, position, "changing velocity changed the current position")
				expect.equal(cast.StateInfo.TotalRuntime, runtime, "changing velocity changed runtime")
				expect.equal(cast.Velocity, Vector3.new(10, 0, 0), "direct velocity assignment did not update velocity")

				cast.Acceleration = Vector3.new(0, -workspace.Gravity, 0)
				expect.equal(cast.Position, position, "changing acceleration changed the current position")
				expect.equal(cast.StateInfo.TotalRuntime, runtime, "changing acceleration changed runtime")
				expect.equal(cast.Acceleration, Vector3.new(0, -workspace.Gravity, 0), "direct acceleration assignment did not update acceleration")

				FastCast.TerminateCast(cast)
				caster:Destroy()
				arena:Destroy()
			end)

			test("OnStep changes trajectory for subsequent movement", function(expect)
				local arena = createArena(expect)
				local wall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
				local container = createContainer(arena)
				local behavior = makeBehavior(container)

				local hitInstance = nil
				local stepCount = 0
				local firstStepPosition = nil
				local velocityAfterRedirect = nil
				local latestPosition = nil
				local stateInfo = nil
				local castTerminated = false
				local caster = newCaster(expect)
				caster.CastFire = function(cast)
					stateInfo = cast.StateInfo
				end
				caster.CastTerminating = function()
					castTerminated = true
				end
				caster.OnStep = function(cast, deltaTime)
					stepCount += 1
					latestPosition = cast.Position
					if stepCount == 1 then
						firstStepPosition = latestPosition
						if deltaTime > 0 then
							cast.Velocity = Vector3.new(0, 0, -120)
							velocityAfterRedirect = cast.Velocity
						end
					end
				end
				caster.Hit = function(_, result)
					hitInstance = result.Instance
				end
				initializeRuntime()

				-- Let newly-created geometry enter the spatial query data before firing.
				task.wait()

				-- Start along +Y; OnStep redirects the cast toward the wall on -Z.
				fire(caster, "Raycast", Vector3.zero, Vector3.new(0, 1, 0), 120, behavior)

				local hitObserved = Framework.waitFor(function()
					return hitInstance ~= nil
				end, HIT_TIMEOUT)
				-- StateInfo may be cleared during termination, so keep diagnostics guarded.
				expect.truthy(
					hitObserved,
					string.format(
						"OnStep trajectory change did not affect movement (steps: %d, first position: %s, latest position: %s, velocity after redirect: %s, runtime: %s, distance: %s, terminated: %s)",
						stepCount,
						tostring(firstStepPosition),
						tostring(latestPosition),
						tostring(velocityAfterRedirect),
						if stateInfo then tostring(stateInfo.TotalRuntime) else "unavailable",
						if stateInfo then tostring(stateInfo.DistanceCovered) else "unavailable",
						tostring(castTerminated)
					)
				)
				expect.equal(hitInstance, wall, "OnStep-directed cast hit the wrong instance")

				caster:Destroy()
				arena:Destroy()
			end)

			test("paused casts freeze runtime and resume without catching up", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)

				local firedCast = nil
				local stepCount = 0
				local lengthChangedCount = 0
				local terminated = false

				local caster = newCaster(expect)
				caster.CastFire = function(cast)
					firedCast = cast
				end
				caster.OnStep = function()
					stepCount += 1
				end
				caster.LengthChanged = function()
					lengthChangedCount += 1
				end
				caster.CastTerminating = function()
					terminated = true
				end
				initializeRuntime()

				fire(caster, "Raycast", Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)
				expect.truthy(firedCast, "CastFire did not provide the active cast")

				local cast = firedCast :: any
				FastCast.PauseCast(cast)
				local pausedPosition = cast.Position
				local pausedRuntime = cast.StateInfo.TotalRuntime

				task.wait(0.15)
				expect.equal(cast.StateInfo.IsPaused, true, "cast did not enter paused state")
				expect.equal(cast.Position, pausedPosition, "paused cast position changed")
				expect.equal(cast.StateInfo.TotalRuntime, pausedRuntime, "paused cast runtime advanced")
				expect.equal(stepCount, 0, "OnStep fired while cast was paused")
				expect.equal(lengthChangedCount, 0, "LengthChanged fired while cast was paused")

				FastCast.ResumeCast(cast)
				expect.truthy(
					Framework.waitFor(function()
						return stepCount > 0 and cast.Position ~= pausedPosition
					end, HIT_TIMEOUT),
					"cast did not resume moving"
				)
				expect.equal(cast.StateInfo.IsPaused, false, "cast remained paused after ResumeCast")

				FastCast.PauseCast(cast)
				FastCast.TerminateCast(cast)
				expect.truthy(
					Framework.waitFor(function()
						return terminated
					end, HIT_TIMEOUT),
					"terminating a paused cast did not fire CastTerminating"
				)

				-- The termination event clears the cast table. Reusing the stale
				-- reference must not enqueue an event with a missing cast ID.
				FastCast.TerminateCast(cast)

				caster:Destroy()
				arena:Destroy()
			end)

			test("MaxLifetime expires casts at simulation update boundaries", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				behavior.MaxLifetime = 0.1

				local firedCast = nil
				local stepCount = 0
				local terminated = false
				local terminatedRuntime = nil
				local caster = newCaster(expect)
				caster.CastFire = function(cast)
					firedCast = cast
				end
				caster.OnStep = function()
					stepCount += 1
				end
				caster.CastTerminating = function(cast)
					terminatedRuntime = cast.StateInfo.TotalRuntime
					terminated = true
				end
				initializeRuntime()

				fire(caster, "Raycast", Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)
				expect.truthy(firedCast, "CastFire did not provide the active cast")
				expect.truthy(
					Framework.waitFor(function()
						return terminated
					end, HIT_TIMEOUT),
					"cast did not terminate when MaxLifetime expired"
				)
				expect.truthy(
					terminatedRuntime ~= nil and terminatedRuntime >= behavior.MaxLifetime,
					"cast expired before reaching MaxLifetime"
				)
				expect.truthy(stepCount > 0, "cast never simulated before expiration")
				caster:Destroy()
				arena:Destroy()
			end)

			test("MaxLifetime zero terminates without simulating", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				behavior.MaxLifetime = 0

				local firedCast = nil
				local stepCount = 0
				local terminated = false
				local caster = newCaster(expect)
				caster.CastFire = function(cast)
					firedCast = cast
				end
				caster.OnStep = function()
					stepCount += 1
				end
				caster.CastTerminating = function()
					terminated = true
				end
				initializeRuntime()

				fire(caster, "Raycast", Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)
				expect.truthy(firedCast, "CastFire did not provide the active cast")
				expect.truthy(
					Framework.waitFor(function()
						return terminated
					end, HIT_TIMEOUT),
					"zero-lifetime cast did not terminate"
				)
				expect.equal(stepCount, 0, "zero-lifetime cast fired OnStep")
				caster:Destroy()
				arena:Destroy()
			end)

			test("movement mode is configured on the shared FastCast runtime", function(expect)
				local caster = newCaster(expect)
				initializeRuntime()

				FastCast.SetMovementModeEnabled(true, "Motor6D")
				expect.equal(caster.MovementMode, nil, "movement mode should not be stored per caster")

				FastCast.SetMovementModeEnabled(true, "BulkMoveTo")
				expect.equal(caster.MovementMode, nil, "switching the shared movement mode should not add per-caster state")

				caster:Destroy()
			end)

			test("cast velocity, acceleration and position can be manipulated", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)

				local firedCast = nil
				local caster = newCaster(expect)
				caster.CastFire = function(cast)
					firedCast = cast
				end
				initializeRuntime()

				fire(caster, "Raycast", Vector3.new(0, 0, 0), Vector3.new(0, 1, 0), 60, behavior)
				expect.truthy(firedCast, "CastFire did not run")

				local cast = firedCast :: any
				cast.Velocity = Vector3.new(0, 0, -100)
				expect.near(cast.Velocity, Vector3.new(0, 0, -100), 1e-3, "velocity was not set")

				cast.Velocity += Vector3.new(10, 0, 0)
				expect.near(cast.Velocity, Vector3.new(10, 0, -100), 1e-3, "velocity was not added")

				cast.Acceleration = Vector3.new(0, -10, 0)
				expect.near(cast.Acceleration, Vector3.new(0, -10, 0), 1e-3, "acceleration was not set")

				cast.Acceleration += Vector3.new(0, -5, 0)
				expect.near(cast.Acceleration, Vector3.new(0, -15, 0), 1e-3, "acceleration was not added")

				cast.Position = Vector3.new(5, 5, 5)
				expect.near(cast.Position, Vector3.new(5, 5, 5), 1e-3, "position was not set")

				cast.Position += Vector3.new(1, 0, 0)
				expect.near(cast.Position, Vector3.new(6, 5, 5), 1e-3, "position was not added")

				FastCast.TerminateCast(cast)
				caster:Destroy()
				arena:Destroy()
			end)


			test("RaycastParams filters the first wall and hits the next", function(expect)
				local arena = createArena(expect)
				local excludedWall = createWall(arena, Vector3.new(0, 0, -5), Vector3.new(50, 50, 2))
				local wall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				local params = RaycastParams.new()
				params.FilterType = Enum.RaycastFilterType.Exclude
				params.FilterDescendantsInstances = { container, excludedWall }
				behavior.RaycastParams = params

				initializeRuntime()
				-- The direct query is synchronous; yield one frame so newly created
				-- parts are present in the world's spatial query data first.
				task.wait()

				local directResult = workspace:Raycast(
					Vector3.zero,
					Vector3.new(0, 0, -20),
					params
				)
				expect.equal(
					directResult and directResult.Instance,
					wall,
					"direct raycast did not hit the target wall after excluding the first wall"
				)

				local hitInstance = nil
				local stepCount = 0
				local terminated = false
				local castData = nil
				local caster = newCaster(expect)
				caster.CastFire = function(cast)
					castData = cast
				end
				caster.OnStep = function()
					stepCount += 1
				end
				caster.Hit = function(_, result)
					hitInstance = result.Instance
				end
				caster.CastTerminating = function()
					terminated = true
				end
				fire(caster, "Raycast", Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)

				local castParamsResult = castData and castData.RayInfo
					and workspace:Raycast(Vector3.zero, Vector3.new(0, 0, -20), castData.RayInfo.Parameters)
				expect.equal(
					castParamsResult and castParamsResult.Instance,
					wall,
					"FastCast's cloned RaycastParams did not exclude the first wall and hit the next"
				)

				local hitObserved = Framework.waitFor(function()
					return hitInstance ~= nil
				end, HIT_TIMEOUT)
				local stateInfo = castData and castData.StateInfo
				expect.truthy(
					hitObserved,
					string.format(
						"FastCast filtered raycast never registered a hit (OnStep callbacks: %d, terminated: %s, runtime: %s, distance: %s, cast active: %s)",
						stepCount,
					 tostring(terminated),
						if stateInfo then tostring(stateInfo.TotalRuntime) else "unavailable",
						if stateInfo then tostring(stateInfo.DistanceCovered) else "unavailable",
						tostring(stateInfo ~= nil and castData ~= nil and not castData._Destroying)
					)
				)
				expect.equal(hitInstance, wall, "FastCast filtered raycast hit the wrong instance")

				caster:Destroy()
				arena:Destroy()
			end)

			test("MaxDistance terminates a cast without reporting a hit", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				behavior.MaxDistance = 15

				local hitCount = 0
				local terminationCount = 0
				local caster = newCaster(expect)
				caster.Hit = function()
					hitCount += 1
				end
				caster.CastTerminating = function()
					terminationCount += 1
				end
				initializeRuntime()
				fire(caster, "Raycast", Vector3.new(0, 100, 0), Vector3.yAxis, 120, behavior)

				expect.truthy(
					Framework.waitFor(function()
						return terminationCount > 0
					end, HIT_TIMEOUT),
					"MaxDistance did not terminate the cast"
				)
				expect.equal(hitCount, 0, "MaxDistance termination incorrectly reported a hit")
				expect.equal(terminationCount, 1, "MaxDistance termination fired more than once")

				caster:Destroy()
				arena:Destroy()
			end)

			test("cosmetic template is cloned into its container and ignored by its own cast", function(expect)
				local arena = createArena(expect)
				local wall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
				local container = createContainer(arena)
				local template = Instance.new("Part")
				template.Name = "ProjectileTemplate"
				template.Anchored = true
				template.CanCollide = false
				template.CanQuery = true
				template.Size = Vector3.one
				template.Position = Vector3.new(1000, 1000, 1000)
				template.Parent = arena

				local behavior = makeBehavior(container)
				behavior.CosmeticBulletTemplate = template
				behavior.CosmeticBulletContainer = container
				behavior.RaycastParams = RaycastParams.new()
				behavior.RaycastParams.FilterType = Enum.RaycastFilterType.Exclude
				behavior.RaycastParams.FilterDescendantsInstances = {}
				behavior.AutoIgnoreContainer = true
				behavior.CloneTemplate = true

				local castData = nil
				local cosmetic = nil
				local castParams = nil
				local filterInstances = {}
				local hitInstance = nil
				local caster = newCaster(expect)
				caster.CastFire = function(cast)
					castData = cast
					cosmetic = cast.RayInfo.CosmeticBulletObject
					-- Active cast data is cleared on termination; capture its
					-- query parameters while CastFire still has the live cast.
					castParams = cast.RayInfo.Parameters
					filterInstances = table.clone(castParams.FilterDescendantsInstances)
				end
				caster.Hit = function(_, result)
					hitInstance = result.Instance
				end
				initializeRuntime()
				task.wait() -- Allow newly-created parts to enter spatial-query data.
				fire(caster, "Raycast", Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)

				expect.truthy(castData, "CastFire did not expose the created cast")
				expect.truthy(cosmetic, "cast did not create a cosmetic projectile")
				expect.truthy(cosmetic ~= template, "CloneTemplate did not clone the template")
				expect.equal(cosmetic.Parent, container, "cloned cosmetic was parented to the wrong container")
				expect.equal(template.Parent, arena, "cloning changed the original template's parent")
				expect.truthy(castParams, "CastFire did not capture the cast RaycastParams")

				local filteredResult = workspace:Raycast(
					Vector3.new(0, 0, 2),
					Vector3.new(0, 0, -30),
					castParams
				)
				local unfilteredResult = workspace:Raycast(
					Vector3.new(0, 0, 2),
					Vector3.new(0, 0, -30),
					behavior.RaycastParams
				)
				local filterNames = {}
				for _, instance in filterInstances do
					table.insert(filterNames, instance:GetFullName())
				end

				expect.truthy(
					table.find(filterInstances, container) ~= nil,
					"AutoIgnoreContainer did not add the cosmetic container to the raycast filter"
				)
				local hitObserved = Framework.waitFor(function()
					return hitInstance ~= nil
				end, HIT_TIMEOUT)
				expect.truthy(
					hitObserved,
					string.format(
						"cast did not report a hit (filtered probe: %s; unfiltered probe: %s; filter type: %s; filter instances: [%s]; container: %s; cosmetic parent: %s; cosmetic CanQuery: %s; cosmetic position: %s; wall: %s)",
						if filteredResult then filteredResult.Instance:GetFullName() else "<no hit>",
						if unfilteredResult then unfilteredResult.Instance:GetFullName() else "<no hit>",
						tostring(castParams.FilterType),
						table.concat(filterNames, ", "),
						container:GetFullName(),
						if cosmetic.Parent then cosmetic.Parent:GetFullName() else "<no parent>",
						tostring(cosmetic.CanQuery),
						tostring(cosmetic.Position),
						wall:GetFullName()
					)
				)
				expect.equal(hitInstance, wall, "cast hit the wrong instance")
				expect.truthy(cosmetic.Parent ~= nil, "FastCast unexpectedly cleaned up the cosmetic")
				cosmetic:Destroy()
				template:Destroy()
				caster:Destroy()
				arena:Destroy()
			end)

			test("CloneTemplate false uses the supplied cosmetic instance", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local template = Instance.new("Part")
				template.Anchored = true
				template.CanCollide = false
				template.Parent = arena

				local behavior = makeBehavior(container)
				behavior.CosmeticBulletTemplate = template
				behavior.CosmeticBulletContainer = container
				behavior.CloneTemplate = false

				local castData = nil
				local caster = newCaster(expect)
				caster.CastFire = function(cast)
					castData = cast
				end
				initializeRuntime()
				fire(caster, "Raycast", Vector3.zero, Vector3.yAxis, 60, behavior)

				expect.truthy(castData, "CastFire did not expose the active cast")
				expect.equal(castData.RayInfo.CosmeticBulletObject, template, "CloneTemplate=false did not use the original instance")
				expect.equal(template.Parent, container, "original cosmetic was not parented to the configured container")

				FastCast.TerminateCast(castData)
				template:Destroy()
				caster:Destroy()
				arena:Destroy()
			end)

			test("Signals report whether listeners are connected", function(expect)
				local caster = newCaster(expect)
				local signal = caster.Hit

				expect.equal(signal:HasListeners(), false, "new Signal should have no listeners")

				local connection = signal:Connect(function() end)
				expect.equal(signal:HasListeners(), true, "Signal should report a connected listener")

				connection:Disconnect()
				expect.equal(signal:HasListeners(), false, "Signal should report no listeners after disconnect")

				caster:Destroy()
			end)

			test("InitialOffset initializes a writable cosmetic cast Offset", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				local initialOffset = CFrame.new(0, 0, -2) * CFrame.Angles(0, math.rad(90), 0)
				behavior.InitialOffset = initialOffset
				behavior.CosmeticBulletTemplate = Instance.new("Part")
				behavior.CosmeticBulletTemplate.Anchored = true
				behavior.CosmeticBulletTemplate.Parent = arena

				local castData = nil
				local caster = newCaster(expect)
				caster.CastFire = function(cast)
					castData = cast
				end
				initializeRuntime()
				fire(caster, "Raycast", Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)

				expect.truthy(castData, "CastFire did not expose the cast")
				expect.equal(castData.Offset, initialOffset, "InitialOffset was not copied to cast.Offset")
				local cosmetic = castData.RayInfo.CosmeticBulletObject
				expect.truthy(cosmetic, "cosmetic bullet was not created")
				expect.equal(cosmetic.CFrame, castData.CFrame, "initial cosmetic CFrame did not include Offset")

				local previousCosmeticPosition = cosmetic.Position
				castData.Offset = CFrame.new(100, 0, 0)
				expect.truthy(
					Framework.waitFor(function()
						return (cosmetic.Position - previousCosmeticPosition).Magnitude > 50
					end, HIT_TIMEOUT),
					"runtime Offset was not applied to the cosmetic bullet"
				)
				expect.equal(cosmetic.CFrame, castData.CFrame, "cast.CFrame did not reflect the cosmetic offset")
			end)

			test("HighFidelity modes all resolve hits", function(expect)
				local modes = {
					{ Name = "Default", Value = FastCast.HighFidelityBehavior.Default, SegmentSize = 0.5 },
					{ Name = "Automatic", Value = FastCast.HighFidelityBehavior.Automatic, SegmentSize = 0.25 },
					{ Name = "Always", Value = FastCast.HighFidelityBehavior.Always, SegmentSize = 1 },
				}

				initializeRuntime()

				for _, mode in modes do
					local arena = createArena(expect)
					local wall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
					local container = createContainer(arena)
					local behavior = makeBehavior(container)
					behavior.HighFidelityBehavior = mode.Value
					behavior.HighFidelitySegmentSize = mode.SegmentSize
					behavior.MaxLifetime = 3

					local hitInstance = nil
					local stepCount = 0
					local lengthChangedCount = 0
					local lastSegment = "not observed"
					local crossingSegment = "not observed"
					local castData = nil

					local caster = newCaster(expect)
					caster.CastFire = function(cast)
						castData = cast
					end
					caster.OnStep = function()
						stepCount += 1
					end
					caster.LengthChanged = function(_, origin, direction, length)
						lengthChangedCount += 1
						local params = castData and castData.RayInfo and castData.RayInfo.Parameters
							or behavior.RaycastParams
						local directResult = workspace:Raycast(origin, direction * length, params)
						local resultName = directResult and directResult.Instance:GetFullName() or "nil"
						lastSegment = string.format(
							"origin=%s direction=%s length=%.3f direct=%s",
							tostring(origin),
							tostring(direction),
							length,
							resultName
						)

						local wallFrontZ = wall.Position.Z + wall.Size.Z * 0.5
						local endpoint = origin + direction * length
						if origin.Z >= wallFrontZ and endpoint.Z <= wallFrontZ then
							crossingSegment = lastSegment
						end
					end
					caster.Hit = function(_, result)
						hitInstance = result.Instance
					end

					-- Wait until the new wall is present in the spatial query data.
					-- A single scheduler yield is not sufficient on every Studio run.
					local wallQueryable = Framework.waitFor(function()
						local result = workspace:Raycast(
							Vector3.zero,
							Vector3.new(0, 0, -20),
							behavior.RaycastParams
						)
						return result ~= nil and result.Instance == wall
					end, HIT_TIMEOUT)
					expect.truthy(wallQueryable, mode.Name .. " high-fidelity test wall was not queryable before firing")
					fire(caster, "Raycast", Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)
					local clonedParamsResult = castData
						and workspace:Raycast(
							Vector3.zero,
							Vector3.new(0, 0, -20),
							castData.RayInfo.Parameters
						)
					local clonedParamsHitTarget = clonedParamsResult ~= nil
						and clonedParamsResult.Instance == wall

					local hitObserved = Framework.waitFor(function()
						return hitInstance ~= nil
					end, HIT_TIMEOUT)
					expect.truthy(
						hitObserved,
						string.format(
							"%s high-fidelity mode did not hit the wall (OnStep: %d, LengthChanged: %d, cloned params hit target: %s, runtime: %s, distance: %s, cast active: %s, last segment: %s, crossing segment: %s)",
							mode.Name,
							stepCount,
							lengthChangedCount,
							tostring(clonedParamsHitTarget),
							if castData and castData.StateInfo then tostring(castData.StateInfo.TotalRuntime) else if castData then "cast state unavailable" else "no CastFire",
							if castData and castData.StateInfo then tostring(castData.StateInfo.DistanceCovered) else "n/a",
							tostring(castData ~= nil and not castData._Destroying),
							lastSegment,
							crossingSegment
						)
					)
					
					expect.equal(hitInstance, wall, mode.Name .. " high-fidelity mode hit the wrong instance")

					caster:Destroy()
					arena:Destroy()
				end
			end)
		end),

		Framework.describe("FastCast — Parallel-specific coverage", function(test)
			-- Mark the start of tests that cover Parallel-specific behavior.
			print("FASTCAST2 PARALLEL-ONLY TESTS")
			registerParallelCastTypes(test)

			test("CastFire exposes documented data for all cast variants", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				behavior.MaxLifetime = 3
				behavior.HighFidelitySegmentSize = 0.25
				behavior.UserData = { TestTag = "parallel" }

				local received = {}
				local caster = createParallelCaster({
					CastFire = function(cast)
						received[cast.Type] = cast
					end,
				}, expect)
				for _, castType in CAST_TYPES do
					fire(caster, castType, Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)
				end

				expect.truthy(
					Framework.waitFor(function()
						return received[FastCast.CastType.Raycast]
							and received[FastCast.CastType.Blockcast]
							and received[FastCast.CastType.Spherecast]
					end, HIT_TIMEOUT),
					"CastFire did not expose all three cast variants"
				)

				for _, castType in CAST_TYPES do
					local cast = received[FastCast.CastType[castType]]
					expect.truthy(cast, castType .. " cast data was missing")
					expect.equal(cast.CasterId, caster.CasterId, castType .. " CasterId was wrong")
					expect.equal(cast.Type, FastCast.CastType[castType], castType .. " type was wrong")
					expect.equal(type(cast.ID), "number", castType .. " cast ID was not numeric")
					expect.equal(cast.StateInfo.Trajectory.Origin, Vector3.zero, castType .. " origin was wrong")
					expect.equal(
						cast.StateInfo.Trajectory.InitialVelocity,
						Vector3.new(0, 0, -120),
						castType .. " initial velocity was wrong"
					)
					expect.equal(cast.StateInfo.Trajectory.Acceleration, behavior.Acceleration, castType .. " acceleration was wrong")
					expect.equal(cast.StateInfo.MaxLifetime, behavior.MaxLifetime, castType .. " MaxLifetime was not copied")
					expect.equal(cast.StateInfo.HighFidelitySegmentSize, 0.25, castType .. " segment size was not copied")
					expect.equal(cast.UserData.TestTag, "parallel", castType .. " UserData was not copied")
					expect.equal(cast.RayInfo.WorldRoot, workspace, castType .. " WorldRoot was wrong")
					expect.equal(cast.RayInfo.MaxDistance, behavior.MaxDistance, castType .. " MaxDistance was wrong")
					expect.equal(typeof(cast.RayInfo.Parameters), "RaycastParams", castType .. " RaycastParams was missing")
					if castType == "Blockcast" then
						expect.equal(cast.RayInfo.Size, Vector3.one, "Blockcast size was not exposed")
					elseif castType == "Spherecast" then
						expect.equal(cast.RayInfo.Radius, 0.5, "Spherecast radius was not exposed")
					end
					FastCast.TerminateCast(cast)
				end

				caster:Destroy()
				arena:Destroy()
			end)

			test("one caster can fire again after its first shot terminates", function(expect)
				local arena = createArena(expect)
				local wall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
				local container = createContainer(arena)
				local behavior = makeBehavior(container)

				local castFireCount = 0
				local hitCount = 0
				local caster = createParallelCaster({
					CastFire = function()
						castFireCount += 1
					end,
					Hit = function(_, result)
						if result.Instance == wall then
							hitCount += 1
						end
					end,
				}, expect)

				-- Let the first shot finish before queueing more shots on the same caster.
				caster:RaycastFire(Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)
				expect.truthy(
					Framework.waitFor(function()
						return castFireCount == 1 and hitCount == 1
					end, HIT_TIMEOUT),
					"the first shot did not fire and hit"
				)

				-- Fire repeatedly after a completed cast, including several requests in one frame.
				for _ = 2, 5 do
					caster:RaycastFire(Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)
				end

				expect.truthy(
					Framework.waitFor(function()
						return castFireCount == 5 and hitCount == 5
					end, HIT_TIMEOUT),
					"subsequent shots were not all dispatched and hit the wall"
				)
				expect.equal(castFireCount, 5, "the same caster did not dispatch all five shots")
				expect.equal(hitCount, 5, "the same caster did not register all five hits")

				caster:Destroy()
				arena:Destroy()
			end)

			test("multiple casters share runtime and route events by CasterId", function(expect)
				local casterAId = nil
				local casterBId = nil
				local casterA = createParallelCaster({
					CastFire = function(cast)
						casterAId = cast.CasterId
					end,
				}, expect)
				local casterB = createParallelCaster({
					CastFire = function(cast)
						casterBId = cast.CasterId
					end,
				}, expect)

				local behavior = FastCast.newBehavior()
				casterA:RaycastFire(Vector3.zero, Vector3.yAxis, 50, behavior)
				casterB:RaycastFire(Vector3.zero, Vector3.xAxis, 50, behavior)

				expect.truthy(Framework.waitFor(function()
					return casterAId ~= nil and casterBId ~= nil
				end, HIT_TIMEOUT), "CastFire events were not routed to both casters")
				expect.equal(casterAId, casterA.CasterId, "caster A received another caster's event")
				expect.equal(casterBId, casterB.CasterId, "caster B received another caster's event")
				expect.truthy(casterA.CasterId ~= casterB.CasterId, "casters shared the same numeric ID")

				casterA:Destroy()
				expect.truthy(Framework.waitFor(function()
					return casterA.CasterId == nil
				end, HIT_TIMEOUT), "destroying caster A did not finish")

				casterBId = nil
				casterB:RaycastFire(Vector3.zero, Vector3.zAxis, 50, behavior)
				expect.truthy(Framework.waitFor(function()
					return casterBId ~= nil
				end, HIT_TIMEOUT), "destroying caster A stopped the shared runtime")
				expect.equal(casterBId, casterB.CasterId, "caster B stopped receiving its own events")

				casterB:Destroy()
			end)


			test("PauseCast and ResumeCast freeze and resume worker simulation", function(expect)
				local arena = createArena(expect)
				local wall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				local firedCast = nil
				local hitInstance = nil
				local terminationCount = 0
				local stepRuntime = nil

				local caster = createParallelCaster({
					OnStep = function(cast)
						stepRuntime = cast.StateInfo.TotalRuntime
					end,
					CastFire = function(cast)
						firedCast = cast
						FastCast.PauseCast(cast)
					end,
					Hit = function(_, result)
						hitInstance = result.Instance
					end,
					CastTerminating = function()
						terminationCount += 1
					end,
				}, expect)

				fire(caster, "Raycast", Vector3.zero, Vector3.new(0, 0, -1), 120, behavior)
				expect.truthy(
					Framework.waitFor(function()
						return firedCast ~= nil
					end, HIT_TIMEOUT),
					"CastFire did not provide an active cast"
				)

				local runtimeAtPause = firedCast.StateInfo.TotalRuntime
				task.wait(0.25)
				expect.equal(hitInstance, nil, "paused cast continued to hit")
				expect.equal(terminationCount, 0, "paused cast terminated while paused")
				expect.equal(firedCast.StateInfo.TotalRuntime, runtimeAtPause, "paused cast runtime advanced")

				FastCast.ResumeCast(firedCast)
				expect.truthy(
					Framework.waitFor(function()
						return hitInstance ~= nil
					end, HIT_TIMEOUT),
					"cast did not resume after ResumeCast"
				)
				expect.equal(hitInstance, wall, "resumed cast hit the wrong instance")

				caster:Destroy()
				arena:Destroy()
			end)

			test("worker OnStep runs before movement and can steer a cast", function(expect)
				local arena = createArena(expect)
				local wall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				behavior.UserData = {
					OnStepVelocity = Vector3.new(0, 0, -120),
				}

				local hitInstance = nil
				local caster = createParallelCaster({
					Hit = function(_, result)
						hitInstance = result.Instance
					end,
				}, expect)
				caster:SetFastCastEventsModule(TestEventsModule)
				task.wait(0.25)

				fire(caster, "Raycast", Vector3.zero, Vector3.yAxis, 120, behavior)

				expect.truthy(
					Framework.waitFor(function()
						return hitInstance ~= nil
					end, HIT_TIMEOUT),
					"worker OnStep did not steer the cast into the wall"
				)
				expect.equal(hitInstance, wall, "OnStep steered the cast to the wrong instance")

				caster:Destroy()
				arena:Destroy()
			end)

			test("UserData changes are synchronized to worker OnStep", function(expect)
				local arena = createArena(expect)
				local wall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				behavior.UserData = {
					OnStepVelocity = Vector3.yAxis * 120,
				}

				local hitInstance = nil
				local firedCast = nil
				local caster = createParallelCaster({
					CastFire = function(cast)
						firedCast = cast
						FastCast.PauseCast(cast)
					end,
					Hit = function(_, result)
						hitInstance = result.Instance
					end,
				}, expect)

				caster:SetFastCastEventsModule(TestEventsModule)
				task.wait(0.25)

				fire(caster, "Raycast", Vector3.zero, Vector3.yAxis, 120, behavior)
				expect.truthy(Framework.waitFor(function()
					return firedCast ~= nil
				end, HIT_TIMEOUT), "CastFire did not provide the paused cast")

				firedCast.UserData = {
					OnStepVelocity = Vector3.new(0, 0, -120),
				}
				-- Wait for automatic PreSimulation sync before resuming.
				task.wait()
				FastCast.ResumeCast(firedCast)

				expect.truthy(
					Framework.waitFor(function()
						return hitInstance ~= nil
					end, HIT_TIMEOUT),
					"worker OnStep did not receive the updated UserData"
				)
				expect.equal(hitInstance, wall, "updated UserData did not steer the cast to the wall")

				caster:Destroy()
				arena:Destroy()
			end)

			test("SetFastCastEventsModule forwards module events", function(expect)
				local arena = createArena(expect)
				createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				behavior.HighFidelityBehavior = FastCast.HighFidelityBehavior.Always
				behavior.HighFidelitySegmentSize = 1

				local signal = ReplicatedStorage:WaitForChild("FastCast2TestSignal") :: BindableEvent
				local received = {}

				local connection = signal.Event:Connect(function(name)
					received[name] = true
				end)

				local caster = createParallelCaster(nil, expect)
				caster:SetFastCastEventsModule(TestEventsModule)

				-- Let the worker VMs receive the new events module.
				task.wait(0.25)

				-- Ensure the wall is visible to spatial queries before starting
				-- the worker cast, so this test isolates module-event forwarding.
				expect.truthy(
					Framework.waitFor(function()
						local result = workspace:Raycast(
							Vector3.zero,
							Vector3.new(0, 0, -20),
							behavior.RaycastParams
						)
						return result ~= nil and result.Instance:IsDescendantOf(arena)
					end, HIT_TIMEOUT),
					"events-module test wall never became queryable"
				)

				fire(caster, "Raycast", Vector3.new(0, 0, 0), Vector3.new(0, 0, -1), 120, behavior)

				expect.truthy(
					Framework.waitFor(function()
						return received.Hit == true
					end, HIT_TIMEOUT),
					"events module Hit never fired"
				)

				connection:Disconnect()
				caster:Destroy()
				arena:Destroy()
			end)

			test("direct trajectory changes preserve worker-owned runtime and trajectory references", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				local firedCast = nil
				local caster = createParallelCaster({
					CastFire = function(cast)
						firedCast = cast
					end,
				}, expect)

				fire(caster, "Raycast", Vector3.zero, Vector3.yAxis, 60, behavior)
				expect.truthy(Framework.waitFor(function()
					return firedCast ~= nil
				end, HIT_TIMEOUT), "parallel CastFire never ran")

				local cast = firedCast :: any
				local trajectory = cast.StateInfo.Trajectory
				local totalRuntime = cast.StateInfo.TotalRuntime
				local distanceCovered = cast.StateInfo.DistanceCovered

				cast.Velocity = Vector3.new(0, 0, -100)
								task.wait(0.1)

				expect.equal(cast.StateInfo.Trajectory, trajectory, "trajectory table reference changed")
				expect.equal(cast.StateInfo.TotalRuntime, totalRuntime, "automatic sync overwrote worker-owned runtime")
				expect.equal(cast.StateInfo.DistanceCovered, distanceCovered, "automatic sync overwrote worker-owned distance")
				expect.near(cast.Velocity, Vector3.new(0, 0, -100), 1e-3, "automatic trajectory sync was not applied")

				FastCast.TerminateCast(cast)
				caster:Destroy()
				arena:Destroy()
			end)

			test("RayInfo changes are synchronized to worker MaxDistance", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)

				local firedCast = nil
				local terminationCount = 0
				local caster = createParallelCaster({
					CastFire = function(cast)
						firedCast = cast
						FastCast.PauseCast(cast)
					end,
					CastTerminating = function()
						terminationCount += 1
					end,
				}, expect)

				fire(caster, "Raycast", Vector3.zero, Vector3.yAxis, 120, behavior)
				expect.truthy(
					Framework.waitFor(function()
						return firedCast ~= nil
					end, HIT_TIMEOUT),
					"parallel CastFire never ran"
				)

				local cast = firedCast :: any
				cast.RayInfo.MaxDistance = 1
								-- A tracked UserData change also sends the current RayInfo snapshot.
				cast.UserData = {}
				task.wait()
				FastCast.ResumeCast(cast)

				expect.truthy(
					Framework.waitFor(function()
						return terminationCount == 1
					end, HIT_TIMEOUT),
					"worker did not use the automatically synchronized MaxDistance"
				)

				caster:Destroy()
				arena:Destroy()
			end)

			test("MaxPiercesPerStep changes are synchronized to the worker", function(expect)
				local arena = createArena(expect)
				local firstWall = createWall(arena, Vector3.new(0, 0, -5), Vector3.new(50, 50, 2))
				local targetWall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				behavior.MaxPiercesPerStep = 1
				behavior.UserData = {
					PierceAll = true,
					TerminalWall = targetWall,
				}

				local hitInstance = nil
				local pierceCount = 0
				local signal = ReplicatedStorage:WaitForChild("FastCast2TestSignal") :: BindableEvent
				local connection = signal.Event:Connect(function(name, _cast, result)
					if name == "Pierced" and typeof(result) == "RaycastResult" then
						pierceCount += 1
					elseif name == "Hit" and typeof(result) == "RaycastResult" then
						hitInstance = result.Instance
					end
				end)

				local firedCast = nil
				local caster = createParallelCaster({
					CastFire = function(cast)
						firedCast = cast
						FastCast.PauseCast(cast)
					end,
				}, expect)
				caster:SetFastCastEventsModule(TestEventsModule)
				task.wait(0.25)

				fire(caster, "Raycast", Vector3.zero, Vector3.new(0, 0, -1), 0, behavior)
				expect.truthy(Framework.waitFor(function()
					return firedCast ~= nil
				end, HIT_TIMEOUT), "CastFire did not provide the paused cast")

				firedCast.StateInfo.MaxPiercesPerStep = 2
				firedCast.Velocity = Vector3.new(0, 0, -1200)
				-- Velocity is tracked; the worker snapshot also includes MaxPiercesPerStep.
				task.wait()
				FastCast.ResumeCast(firedCast)

				expect.truthy(
					Framework.waitFor(function()
						return hitInstance ~= nil
					end, HIT_TIMEOUT),
					"worker did not apply the automatically synchronized MaxPiercesPerStep"
				)
				expect.equal(hitInstance, targetWall, "updated pierce limit hit the wrong wall")
				expect.equal(pierceCount, 1, "updated pierce limit did not report exactly one pierced wall")

				connection:Disconnect()
				caster:Destroy()
				arena:Destroy()
			end)

			test("parallel event batches preserve arguments for multiple casts", function(expect)
				local arena = createArena(expect)
				local firstWall = createWall(arena, Vector3.new(0, 0, -12), Vector3.new(50, 50, 2))
				local secondWall = createWall(arena, Vector3.new(100, 0, -12), Vector3.new(50, 50, 2))
				local container = createContainer(arena)
				local firstBehavior = makeBehavior(container)
				firstBehavior.UserData = { Tag = "first" }
				local secondBehavior = makeBehavior(container)
				secondBehavior.UserData = { Tag = "second" }

				local received = {}
				local caster = createParallelCaster(nil, expect)
				local connection = caster.Hit:Connect(function(cast, result)
					received[cast.UserData.Tag] = result.Instance
				end)

				-- Queue both requests back-to-back so their output records can share
				-- the worker's pooled event batch.
				fire(caster, "Raycast", Vector3.zero, Vector3.new(0, 0, -1), 120, firstBehavior)
				fire(caster, "Raycast", Vector3.new(100, 0, 0), Vector3.new(0, 0, -1), 120, secondBehavior)

				expect.truthy(
					Framework.waitFor(function()
						return received.first ~= nil and received.second ~= nil
					end, HIT_TIMEOUT),
					"both casts did not deliver Hit events"
				)
				expect.equal(received.first, firstWall, "first cast received another cast's event arguments")
				expect.equal(received.second, secondWall, "second cast received another cast's event arguments")

				connection:Disconnect()
				caster:Destroy()
				arena:Destroy()
			end)

			test("Destroying a caster preserves cast data for CastTerminating listeners", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)
				local firedCast = nil
				local terminatingCast = nil

				local caster = createParallelCaster({
					CastFire = function(cast)
						firedCast = cast
						FastCast.PauseCast(cast)
					end,
					CastTerminating = function(cast)
						terminatingCast = cast
					end,
				}, expect)

				fire(caster, "Raycast", Vector3.zero, Vector3.yAxis, 0, behavior)
				expect.truthy(
					Framework.waitFor(function()
						return firedCast ~= nil
					end, HIT_TIMEOUT),
					"parallel CastFire never ran"
				)

				caster:Destroy()
				expect.truthy(
					Framework.waitFor(function()
						return terminatingCast ~= nil
					end, HIT_TIMEOUT),
					"Destroying the caster did not dispatch CastTerminating"
				)
				expect.equal(terminatingCast.ID, firedCast.ID, "CastTerminating received the wrong cast")
				expect.truthy(terminatingCast.RayInfo ~= nil, "CastTerminating received a cleared cast table")
				expect.truthy(terminatingCast.StateInfo ~= nil, "CastTerminating lost cast state before dispatch")

				arena:Destroy()
			end)

			test("direct position changes are synchronized to the worker", function(expect)
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = makeBehavior(container)

				local firedCast = nil
				local caster = createParallelCaster({
					CastFire = function(cast)
						firedCast = cast
					end,
				}, expect)

				fire(caster, "Raycast", Vector3.new(0, 0, 0), Vector3.new(0, 1, 0), 60, behavior)
				expect.truthy(
					Framework.waitFor(function()
						return firedCast ~= nil
					end, HIT_TIMEOUT),
					"parallel CastFire never ran"
				)

				local cast = firedCast :: any
				cast.Position = Vector3.new(10, 10, 10)
								task.wait(0.1)

				expect.near(cast.Position, Vector3.new(10, 10, 10), 1e-3, "automatic synchronization changed the local cast")

				FastCast.TerminateCast(cast)
				caster:Destroy()
				arena:Destroy()
			end)

			test("DestroyVMs tears down workers and Init recreates the runtime", function(expect)
				local caster = createParallelCaster({
					CastFire = function()
					end,
				}, expect)
				local behavior = FastCast.newBehavior()
				behavior.VisualizeCasts = true
				behavior.VisualizeCastSettings.Debug_RayLifetime = 60
				behavior.VisualizeCastSettings.Debug_HitLifetime = 60

				-- Start from an empty folder so this test can prove the active cast
				-- creates adornments that DestroyVMs must remove.
				local visualizationFolder = workspace.Terrain:FindFirstChild("FastCastVisualizationObjects")
				if visualizationFolder then
					visualizationFolder:Destroy()
				end

				caster:RaycastFire(Vector3.zero, Vector3.yAxis, 60, behavior)
				expect.truthy(Framework.waitFor(function()
					local folder = workspace.Terrain:FindFirstChild("FastCastVisualizationObjects")
					return folder ~= nil and #folder:GetChildren() > 0
				end, HIT_TIMEOUT), "active cast did not create debug visualization adornments")

				FastCast.DeInit()
				parallelRuntimeInitialized = false
				expect.equal(
					workspace.Terrain:FindFirstChild("FastCastVisualizationObjects"),
					nil,
					"DestroyVMs did not remove debug visualization adornments"
				)
				expect.equal(caster.CasterId ~= nil, true, "DestroyVMs destroyed the caster object")

				local ok = pcall(function()
					caster:RaycastFire(Vector3.zero, Vector3.yAxis, 60, behavior)
				end)
				expect.equal(ok, false, "casts should require Init after DestroyVMs")

				FastCast.InitParallel(2, "BulkMoveTo")
				parallelRuntimeInitialized = true
				local receivedCast = nil
				caster.CastFire:Connect(function(cast)
					receivedCast = cast
				end)
				caster:RaycastFire(Vector3.zero, Vector3.yAxis, 60, behavior)
				expect.truthy(Framework.waitFor(function()
					return receivedCast ~= nil
				end, HIT_TIMEOUT), "existing caster could not fire after runtime reinitialization")

				caster:Destroy()
			end)
			test("initializes and synchronizes direct cast properties", function(expect)
				expect.cleanup(function()
					FastCast.DeInit()
					parallelRuntimeInitialized = false
					FastCast.Init()
					runtimeInitialized = true
				end)
				initializeParallelRuntime()
				local arena = createArena(expect)
				local container = createContainer(arena)
				local behavior = FastCast.newBehavior()
				behavior.MaxDistance = 100000
				behavior.Acceleration = Vector3.zero
				behavior.CosmeticBulletContainer = container

				local castData = nil
				local observedTrajectory = false
				local caster = FastCast.new()
				expect.cleanup(function()
					caster:Destroy()
				end)

				caster.CastFire = function(cast)
					castData = cast
					cast.Position = Vector3.new(5, 10, 15)
					cast.Velocity = Vector3.new(20, 30, 40)
					cast.Acceleration = Vector3.new(0, -workspace.Gravity, 0)
				end
				caster.OnStep = function(cast)
					local trajectory = cast.StateInfo and cast.StateInfo.Trajectory
					if trajectory
						and trajectory.Origin == Vector3.new(5, 10, 15)
						and trajectory.InitialVelocity == Vector3.new(20, 30, 40)
						and trajectory.Acceleration == Vector3.new(0, -workspace.Gravity, 0)
					then
						observedTrajectory = true
					end
				end

				caster:RaycastFire(Vector3.zero, Vector3.xAxis, 60, behavior)

				expect.truthy(
					Framework.waitFor(function()
						return observedTrajectory
					end, HIT_TIMEOUT),
					"parallel direct property changes were not synchronized to the owning worker"
				)
				expect.truthy(castData, "parallel CastFire did not expose the active cast")
				expect.equal(getmetatable(castData), nil, "parallel ActiveCast should be a plain table")
				expect.equal(castData.Mode, "Parallel", "parallel ActiveCast mode was not identified")

				caster:Destroy()
				arena:Destroy()
			end)
		end),

	}
end
