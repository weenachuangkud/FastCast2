--[[
	- Author: Mawin CK
	- Date: 2026
]]

--!native
--!optimize 2

local RS = game:GetService("RunService")

local FastCastModule = script.Parent

local TypeDef = require(FastCastModule:WaitForChild("TypeDefinitions"))
local Config = require(FastCastModule.Parent:WaitForChild("Config"))

local DebugLogging = Config.DebugLogging
local CAST_TYPE_RAYCAST = 1
local CAST_TYPE_BLOCKCAST = 2
local CAST_TYPE_SPHERECAST = 3

local HIGH_FIDELITY_BEHAVIOR_AUTOMATIC = 2
local HIGH_FIDELITY_BEHAVIOR_ALWAYS = 3

local DEFAULT_MAX_DISTANCE = 1000
local FC_VIS_OBJ_NAME = "FastCastVisualizationObjects"

-- ============================================================================
-- Types
-- ============================================================================

type BlockcastVariant = {
	CastType: number,
	Size: Vector3
}

type SpherecastVariant = {
	CastType: number,
	Radius: number
}

type CastVariants = BlockcastVariant | SpherecastVariant

type RayVisualizerVariant = {
	castLength: number
}

type BlockVisualizerVariant = {
	size: Vector3
}

type SphereVisualizerVariant = {
	radius: number
}

type CastVisualizerVariants =
	RayVisualizerVariant
	| BlockVisualizerVariant
	| SphereVisualizerVariant

-- Event type constants (numeric IDs avoid string comparison in hot path)
local EVT_LENGTH_CHANGED = 1
local EVT_HIT = 2
local EVT_PIERCED = 3
local EVT_CAST_TERMINATING = 4
local EVT_ON_STEP = 5
local EVT_BATCH = 7
local EVT_CAST_REMOVED = 9

--[[
	Shoutout to DrSinek for some code
]]
local EPSILON = 1e-6
local RAY_SEARCH_OFFSET = 1e-4

type QueuedVisualizeCastData = {
	castStartCFrame: CFrame,
	sub: boolean
}

type QueuedVisualizeHitData = {
	atCF: CFrame,
	wasPierce: boolean,
	sub: boolean
}

type QueuedVis = { any }

-- ============================================================================
-- State
-- ============================================================================

-- Cast simulation state is stored together per cast (AoS). The ID array and
-- index map remain separate for compact iteration and O(1) removal.
type ParallelCastData = {
	TotalRunTime: number,
	DistanceCovered: number,
	HighFidelitySegmentSize: number,
	HighFidelityBehavior: number,
	IsActivelySimulatingPierce: boolean,
	IsActivelyResimulating: boolean,
	CancelHighResCast: boolean,
	Trajectory: TypeDef.CastTrajectory,
	FastCastEventsModuleConfig: TypeDef.FastCastEventsModuleConfig,
	FastCastEventsConfig: TypeDef.FastCastEventsConfig,
	VisualizeCasts: boolean,
	VisualizeCastSettings: TypeDef.VisualizeCastSettings,
	RayInfo: TypeDef.CastRayInfo | TypeDef.BlockCastRayInfo | TypeDef.SphereCastRayInfo,
	UserData: any,
	CFrame: CFrame,
	CastType: number,
	CastVariant: any,
	MaxDistance: number,
	MaxPiercesPerStep: number,
	StepPierceResults: { RaycastResult },
	ResimPierceResults: { RaycastResult },
	RayDisplacement: number?,
	ActiveMotor6Ds: Motor6D?,
	FastCastEvents: TypeDef.FastCastEvents?,
	HasCosmetic: boolean,
}
local casts_Data = {} :: { [number]: ParallelCastData }


local casts_ID = {} :: { number }
local casts_ID_Index = {} :: { [number]: number }


local castsWithCosmetics: number = 0

-- Packed metadata: f64 cast ID + u8 event type. Keep IDs lossless (no u32
-- wraparound); Roblox values stay in the reusable argument tables below.
-- Capacity doubles only at a new high-water mark, never during steady state.
local EVENT_STRIDE = 9
local eventCapacity = 256
local eventMetadata = buffer.create(eventCapacity * EVENT_STRIDE)
local queuedEventsCount: number = 0

-- Flat visualization queue: { castID, data }
-- Reused every frame via table.clear
local queuedVisualizes: { QueuedVis } = {}
local queuedVisCount: number = 0

local ActivesRef: any = nil
local BaseCastRef: any = nil
local CasterEventFlags: { [number]: { [number]: boolean } } = {}

local CurrentMovementMode: "BulkMoveTo" | "Motor6D" = "BulkMoveTo"
local MovementEnabled = false

-- ============================================================================
-- Math
-- ============================================================================

local function GetPositionAtTime(
	t: number,
	origin: Vector3,
	initialVelocity: Vector3,
	acceleration: Vector3
): Vector3
	return origin
		+ initialVelocity * t
		+ acceleration * (t * t * 0.5)
end

local function GetVelocityAtTime(
	t: number,
	initialVelocity: Vector3,
	acceleration: Vector3
): Vector3
	return initialVelocity + acceleration * t
end

-- ============================================================================
-- Cast handlers
-- ============================================================================

local castHandlers = {
	[CAST_TYPE_RAYCAST] = function(
		worldRoot: WorldRoot,
		origin: Vector3,
		direction: Vector3,
		params: RaycastParams
	)
		return worldRoot:Raycast(origin, direction, params)
	end,

	[CAST_TYPE_BLOCKCAST] = function(
		worldRoot: WorldRoot,
		origin: Vector3,
		direction: Vector3,
		params: RaycastParams,
		variant: BlockcastVariant
	)
		return worldRoot:Blockcast(
			CFrame.new(origin),
			variant.Size,
			direction,
			params
		)
	end,

	[CAST_TYPE_SPHERECAST] = function(
		worldRoot: WorldRoot,
		origin: Vector3,
		direction: Vector3,
		params: RaycastParams,
		variant: SpherecastVariant
	)
		return worldRoot:Spherecast(
			origin,
			variant.Radius,
			direction,
			params
		)
	end
}

-- ============================================================================
-- Visualization
-- ============================================================================

local function DebrisAdd(obj: Instance, lifetime: number)
	if lifetime <= 0 then
		obj:Destroy()
		return
	end

	task.delay(lifetime, function()
		if obj.Parent then
			obj:Destroy()
		end
	end)
end

local function GetVisualizationContainer(): Instance
	local container = workspace.Terrain:FindFirstChild(FC_VIS_OBJ_NAME)

	if container then
		return container
	end

	container = Instance.new("Folder")
	container.Name = FC_VIS_OBJ_NAME
	container.Archivable = false
	container.Parent = workspace.Terrain

	return container
end

local function DbgVisualizeRaySegment(
	startCFrame: CFrame,
	settings: TypeDef.VisualizeCastSettings,
	variant: RayVisualizerVariant
)
	local adornment = Instance.new("ConeHandleAdornment")

	adornment.Adornee = workspace.Terrain
	adornment.CFrame = startCFrame
	adornment.Height = variant.castLength
	adornment.Color3 = settings.Debug_SegmentColor
	adornment.Radius = settings.Debug_SegmentSize
	adornment.Transparency = settings.Debug_SegmentTransparency
	adornment.Parent = GetVisualizationContainer()

	DebrisAdd(adornment, settings.Debug_RayLifetime)
end

local function DbgVisualizeBlockSegment(
	startCFrame: CFrame,
	settings: TypeDef.VisualizeCastSettings,
	variant: BlockVisualizerVariant
)
	local adornment = Instance.new("BoxHandleAdornment")

	adornment.Adornee = workspace.Terrain
	adornment.CFrame = startCFrame
	adornment.Size = variant.size
	adornment.Color3 = settings.Debug_SegmentColor
	adornment.Transparency = settings.Debug_SegmentTransparency
	adornment.Parent = GetVisualizationContainer()

	DebrisAdd(adornment, settings.Debug_RayLifetime)
end

local function DbgVisualizeSphereSegment(
	startCFrame: CFrame,
	settings: TypeDef.VisualizeCastSettings,
	variant: SphereVisualizerVariant
)
	local adornment = Instance.new("SphereHandleAdornment")

	adornment.Adornee = workspace.Terrain
	adornment.CFrame = startCFrame
	adornment.Radius = variant.radius
	adornment.Color3 = settings.Debug_SegmentColor
	adornment.Transparency = settings.Debug_SegmentTransparency
	adornment.Parent = GetVisualizationContainer()

	DebrisAdd(adornment, settings.Debug_RayLifetime)
end

local function DbgVisualizeHit(
	atCFrame: CFrame,
	wasPierce: boolean,
	settings: TypeDef.VisualizeCastSettings
)
	local adornment = Instance.new("SphereHandleAdornment")

	adornment.Adornee = workspace.Terrain
	adornment.CFrame = atCFrame

	if wasPierce then
		adornment.Radius = settings.Debug_RayPierceSize
		adornment.Transparency = settings.Debug_RayPierceTransparency
		adornment.Color3 = settings.Debug_RayPierceColor
	else
		adornment.Radius = settings.Debug_HitSize
		adornment.Transparency = settings.Debug_HitTransparency
		adornment.Color3 = settings.Debug_HitColor
	end

	adornment.Parent = GetVisualizationContainer()

	DebrisAdd(adornment, settings.Debug_HitLifetime)
end

local Visualizers = {
	[CAST_TYPE_RAYCAST] = DbgVisualizeRaySegment,
	[CAST_TYPE_BLOCKCAST] = DbgVisualizeBlockSegment,
	[CAST_TYPE_SPHERECAST] = DbgVisualizeSphereSegment
}

-- ============================================================================
-- Pre-allocated pools (reused every frame, never freed)
-- ============================================================================

local argsPool: { { any } } = {}
local argsPoolCount: number = 0

local function GetArgs(): { any }
	argsPoolCount += 1
	if argsPoolCount > #argsPool then
		argsPool[argsPoolCount] = {}
	end
	return argsPool[argsPoolCount]
end

-- Pooled records for the worker -> main event batch.
-- Layout: { eventType, cast, args, argCount }
local batchPool: { { any } } = {}
local batchPoolCount: number = 0

local function GetBatchRecord(): { any }
	batchPoolCount += 1
	if batchPoolCount > #batchPool then
		batchPool[batchPoolCount] = { 0, false, false, 0 }
	end
	return batchPool[batchPoolCount]
end
local visPool: { QueuedVis } = {}
local visPoolCount: number = 0

local function GetVis(): QueuedVis
	visPoolCount += 1
	if visPoolCount > #visPool then
		visPool[visPoolCount] = { 0, nil }
	end
	return visPool[visPoolCount]
end

-- Pooled visualization data tables (avoids per-frame allocations)
-- Hit/pierce data layout: { atCF :: CFrame, wasPierce :: boolean, sub :: boolean }
-- Segment data layout: { castStartCFrame :: CFrame, sub :: boolean }
local hitVisPool: { { any } } = {}
local hitVisPoolCount: number = 0

local segVisPool: { { any } } = {}
local segVisPoolCount: number = 0

local function GetHitVisData(): { any }
	hitVisPoolCount += 1
	if hitVisPoolCount > #hitVisPool then
		-- NOTE: Do not change ":: any" I just hate annoying warning
		hitVisPool[hitVisPoolCount] = { nil :: any, false, false }
	end
	return hitVisPool[hitVisPoolCount]
end

local function GetSegVisData(): { any }
	segVisPoolCount += 1
	if segVisPoolCount > #segVisPool then
		-- NOTE: Do not change ":: any" I just hate annoying warning
		segVisPool[segVisPoolCount] = { nil :: any, false }
	end
	return segVisPool[segVisPoolCount]
end

local function ResetPools()
	argsPoolCount = 0
	batchPoolCount = 0
	visPoolCount = 0
	hitVisPoolCount = 0
	segVisPoolCount = 0
end

-- ============================================================================
-- Queued visualizations (flat, allocation-free)
-- ============================================================================

-- Hit/pierce visualization: pass fields directly, data table is pooled
local function QueueVisualizeHit(
	castID: number,
	atCF: CFrame,
	wasPierce: boolean,
	sub: boolean
)
	if not castData.VisualizeCasts then
		return
	end

	local data = GetHitVisData()
	data[1] = atCF
	data[2] = wasPierce
	data[3] = sub

	queuedVisCount += 1
	local entry = GetVis()
	entry[1] = castID
	entry[2] = data
	entry[3] = 1 -- tag: 1 = hit data
	queuedVisualizes[queuedVisCount] = entry
end

-- Segment visualization: pass fields directly, data table is pooled
local function QueueVisualizeSegment(
	castID: number,
	castStartCFrame: CFrame,
	sub: boolean
)
	if not castData.VisualizeCasts then
		return
	end

	local data = GetSegVisData()
	data[1] = castStartCFrame
	data[2] = sub

	queuedVisCount += 1
	local entry = GetVis()
	entry[1] = castID
	entry[2] = data
	entry[3] = 2 -- tag: 2 = segment data
	queuedVisualizes[queuedVisCount] = entry
end

-- Reusable variant table (consumed synchronously, safe to reuse)
local reusableVariant = {} :: CastVisualizerVariants

local function FireQueuedVisualizes()
	for i = 1, queuedVisCount do
		local entry = queuedVisualizes[i]
		local castID = entry[1] :: number
		local data = entry[2]
		local dataTag = entry[3] :: number

		local settings = castData.VisualizeCastSettings
		if not settings then
			continue
		end

		-- Hit visualization (tag 1)
		if dataTag == 1 then
			local atCF = data[1] :: CFrame
			local wasPierce = data[2] :: boolean
			local sub = data[3] :: boolean

			if DebugLogging.Hit
				and not wasPierce
				and not sub
			then
				print("Hit was successful. Terminating.")
			end

			if DebugLogging.Pierced
				and wasPierce
				and not sub
			then
				print("Piercing function returned TRUE to pierce this part.")
			end

			DbgVisualizeHit(
				atCF,
				wasPierce,
				settings
			)

			continue
		end

		-- Segment visualization (tag 2)
		local castStartCFrame = data[1] :: CFrame
		local sub = data[2] :: boolean

		if DebugLogging.Segment and sub then
			print("Subcast visualization")
		end

		local castType = castData.CastType
		local visualizer = Visualizers[castType]

		if not visualizer then
			continue
		end

		-- Reuse single variant table (consumed synchronously)
		if castType == CAST_TYPE_RAYCAST then
			reusableVariant.castLength = castData.RayDisplacement or 1
		elseif castType == CAST_TYPE_BLOCKCAST then
			reusableVariant.size = (castData.CastVariant :: BlockcastVariant).Size
		else
			reusableVariant.radius = (castData.CastVariant :: SpherecastVariant).Radius
		end

		visualizer(
			castStartCFrame,
			settings,
			reusableVariant
		)
	end
end

-- ============================================================================
-- Queued events (flat, allocation-free)
-- ============================================================================

-- Event signatures have at most five payload values. Assign all slots so
-- nil holes cannot leave stale references behind (the # operator is undefined
-- for sparse arrays), and avoid select/vararg loops in the hot path.
local function HasCasterEvent(casterId: number, eventType: number): boolean
	local eventFlags = CasterEventFlags[casterId]
	return eventFlags ~= nil and eventFlags[eventType] == true
end

local function HasCasterEventForCast(castID: number, eventType: number): boolean
	local cast = ActivesRef and ActivesRef[castID]
	return cast ~= nil and HasCasterEvent(cast.CasterId, eventType)
end

local PUBLIC_EVENT_CONFIG_NAMES = {
	[EVT_LENGTH_CHANGED] = "UseLengthChanged",
	[EVT_HIT] = "UseHit",
	[EVT_PIERCED] = "UsePierced",
	[EVT_CAST_TERMINATING] = "UseCastTerminating",
	[EVT_ON_STEP] = "UseOnStep",
}

local MODULE_EVENT_CONFIG_NAMES = {
	[EVT_LENGTH_CHANGED] = "UseLengthChanged",
	[EVT_HIT] = "UseHit",
	[EVT_PIERCED] = "UsePierced",
}

local MODULE_EVENT_NAMES = {
	[EVT_LENGTH_CHANGED] = "LengthChanged",
	[EVT_HIT] = "Hit",
	[EVT_PIERCED] = "Pierced",
}

local function ShouldQueueEvent(castID: number, eventType: number): boolean
	-- Terminating events also remove the cast from the main thread.
	if eventType == EVT_CAST_TERMINATING then
		return true
	end

	local castData = casts_Data[castID]
	if not castData then
		return false
	end

	local publicConfigName = PUBLIC_EVENT_CONFIG_NAMES[eventType]
	local publicConfig = castData.FastCastEventsConfig
	if publicConfigName
		and publicConfig
		and publicConfig[publicConfigName]
		and HasCasterEventForCast(castID, eventType)
	then
		return true
	end

	local moduleConfigName = MODULE_EVENT_CONFIG_NAMES[eventType]
	local moduleEventName = MODULE_EVENT_NAMES[eventType]
	local moduleConfig = castData.FastCastEventsModuleConfig
	local moduleEvents = castData.FastCastEvents

	return moduleConfigName ~= nil
		and moduleConfig ~= nil
		and moduleConfig[moduleConfigName] == true
		and moduleEventName ~= nil
		and moduleEvents ~= nil
		and type(moduleEvents[moduleEventName]) == "function"
end

local function QueueEvent(
	castID: number,
	eventType: number,
	arg1: any,
	arg2: any,
	arg3: any,
	arg4: any,
	arg5: any
)
	if not ShouldQueueEvent(castID, eventType) then
		return
	end

	local args = GetArgs()
	args[1] = arg1
	args[2] = arg2
	args[3] = arg3
	args[4] = arg4
	args[5] = arg5

	queuedEventsCount += 1
	if queuedEventsCount > eventCapacity then
		eventCapacity *= 2
		local expanded = buffer.create(eventCapacity * EVENT_STRIDE)
		buffer.copy(expanded, 0, eventMetadata)
		eventMetadata = expanded
	end
	local offset = (queuedEventsCount - 1) * EVENT_STRIDE
	buffer.writef64(eventMetadata, offset, castID)
	buffer.writeu8(eventMetadata, offset + 8, eventType)
end

local function FireQueuedEvents()
	-- Events are collected into a single per-frame batch so the worker only
	-- crosses the Actor boundary once per frame instead of once per event.
	local batch: { any } = {}
	local batchCount = 0

	for i = 1, queuedEventsCount do
		local offset = (i - 1) * EVENT_STRIDE
		local castID = buffer.readf64(eventMetadata, offset)
		local eventType = buffer.readu8(eventMetadata, offset + 8)
		local args = argsPool[i]

		local cast = ActivesRef[castID]
		local castData = casts_Data[castID]

		if not cast or not castData then
			continue
		end

		local moduleConfig = castData.FastCastEventsModuleConfig
		local eventConfig = castData.FastCastEventsConfig
		local fastCastEvents = castData.FastCastEvents

		if eventType == EVT_LENGTH_CHANGED then
			local lastPoint = args[1]
			local rayDirection = args[2]
			local displacement = args[3]
			local velocity = args[4]
			local cosmetic = args[5]

			if eventConfig
				and eventConfig.UseLengthChanged
				and HasCasterEventForCast(castID, EVT_LENGTH_CHANGED)
			then
				batchCount += 1
				local record = GetBatchRecord()
				record[1] = EVT_LENGTH_CHANGED
				record[2] = cast
				record[3] = args
				record[4] = 5
				batch[batchCount] = record
			end

			if moduleConfig
				and moduleConfig.UseLengthChanged
				and fastCastEvents
				and fastCastEvents.LengthChanged
			then
				fastCastEvents.LengthChanged(
					cast,
					lastPoint,
					rayDirection,
					displacement,
					velocity,
					cosmetic
				)
			end

		elseif eventType == EVT_HIT then
			local result = args[1]
			local velocity = args[2]
			local cosmetic = args[3]

			if eventConfig
				and eventConfig.UseHit
				and HasCasterEventForCast(castID, EVT_HIT)
			then
				batchCount += 1
				local record = GetBatchRecord()
				record[1] = EVT_HIT
				record[2] = cast
				record[3] = args
				record[4] = 3
				batch[batchCount] = record
			end

			if moduleConfig
				and moduleConfig.UseHit
				and fastCastEvents
				and fastCastEvents.Hit
			then
				fastCastEvents.Hit(
					cast,
					result,
					velocity,
					cosmetic
				)
			end

		elseif eventType == EVT_PIERCED then
			local result = args[1]
			local velocity = args[2]
			local cosmetic = args[3]

			if eventConfig
				and eventConfig.UsePierced
				and HasCasterEventForCast(castID, EVT_PIERCED)
			then
				batchCount += 1
				local record = GetBatchRecord()
				record[1] = EVT_PIERCED
				record[2] = cast
				record[3] = args
				record[4] = 3
				batch[batchCount] = record
			end

			if moduleConfig
				and moduleConfig.UsePierced
				and fastCastEvents
				and fastCastEvents.Pierced
			then
				fastCastEvents.Pierced(
					cast,
					result,
					velocity,
					cosmetic
				)
			end

		elseif eventType == EVT_ON_STEP then
			-- Public/main-thread OnStep notifications are dispatched after the
			-- movement batch. Worker-module OnStep runs synchronously before
			-- movement in UpdateCasts so it can steer the current simulation step.
			if eventConfig
				and eventConfig.UseOnStep
				and HasCasterEventForCast(castID, EVT_ON_STEP)
			then
				batchCount += 1
				local record = GetBatchRecord()
				record[1] = EVT_ON_STEP
				record[2] = cast
				record[3] = args
				record[4] = 1
				batch[batchCount] = record
			end

		elseif eventType == EVT_CAST_TERMINATING then
			local callback = args[1]

			if cast._Destroying then
				continue
			end

			cast._Destroying = true

			if eventConfig
				and eventConfig.UseCastTerminating
				and HasCasterEventForCast(castID, EVT_CAST_TERMINATING)
			then
				batchCount += 1
				local record = GetBatchRecord()
				record[1] = EVT_CAST_TERMINATING
				record[2] = cast
				record[3] = false
				record[4] = 0
				batch[batchCount] = record
			end

			if callback then
				callback(cast)
			end

			-- Always notify the main thread so its public cast snapshot can be released,
			-- even when CastTerminating signal delivery is disabled.
			batchCount += 1
			local removedRecord = GetBatchRecord()
			removedRecord[1] = EVT_CAST_REMOVED
			removedRecord[2] = cast
			removedRecord[3] = false
			removedRecord[4] = 0
			batch[batchCount] = removedRecord

			ActivesRef[castID] = nil
			ParallelSimulation_Unregister(castID)
		end
	end

	if batchCount > 0 then
		BaseCastRef.Output:Fire(EVT_BATCH, batch)
	end
end

-- ============================================================================
-- Movement
-- ============================================================================

-- Pre-allocated BulkMoveTo arrays (reused every frame)
local bulkParts: { BasePart } = {}
local bulkCframes: { CFrame } = {}
local bulkCount: number = 0
local previousBulkCount: number = 0
local cosmeticFrame: number = 0

-- Cosmetic parts can be pushed at a lower rate than the simulation. Moving
-- thousands of parts (and replicating their CFrames) is the single most
-- expensive per-frame cost once cosmetics exist.
local function ShouldUpdateCosmetics(): boolean
	local interval = Config.CosmeticUpdateInterval or 1
	if interval <= 1 then
		return true
	end

	cosmeticFrame += 1
	return cosmeticFrame % interval == 0
end

local function GetCosmeticCFrame(id: number): CFrame
	local baseCFrame = casts_Data[id].CFrame
	local cast = ActivesRef and ActivesRef[id]
	local offset = cast and cast.Offset

	if typeof(offset) == "CFrame" then
		return baseCFrame * offset
	end

	return baseCFrame
end

local function BulkMoveTo()
	if CurrentMovementMode ~= "BulkMoveTo"
		or not MovementEnabled
	then
		return
	end

	-- Instanceless casts have nothing to move. Skip the O(active casts)
	-- scan entirely, while still clearing any buffers left by the last cosmetic.
	if castsWithCosmetics == 0 then
		for i = 1, previousBulkCount do
			bulkParts[i] = nil
			bulkCframes[i] = nil
		end
		previousBulkCount = 0
		bulkCount = 0
		return
	end

	if not ShouldUpdateCosmetics() then
		return
	end

	bulkCount = 0

	for _, id in casts_ID do
		local rayInfo = casts_Data[id].RayInfo
		local cosmetic = rayInfo and rayInfo.CosmeticBulletObject

		if cosmetic and cosmetic.Parent then
			bulkCount += 1
			bulkParts[bulkCount] = cosmetic			
			bulkCframes[bulkCount] = GetCosmeticCFrame(id)
		end
	end

	-- These arrays are reused. Remove entries that belonged to casts from
	-- the previous update but were not collected this time.
	for i = bulkCount + 1, previousBulkCount do
		bulkParts[i] = nil
		bulkCframes[i] = nil
	end
	previousBulkCount = bulkCount

	if bulkCount > 0 then
		workspace:BulkMoveTo(
			bulkParts,
			bulkCframes,
			Enum.BulkMoveMode.FireCFrameChanged
		)
	end
end

local function UpdateMotor6Ds()
	if CurrentMovementMode ~= "Motor6D"
		or not MovementEnabled
	then
		return
	end

	if not ShouldUpdateCosmetics() then
		return
	end

	for _, id in casts_ID do
		local motor6d = casts_Data[id].ActiveMotor6Ds
		if motor6d and motor6d.Parent then
			motor6d.Transform = GetCosmeticCFrame(id)
		end
	end
end

-- ============================================================================
-- Event callback helpers
-- ============================================================================

local function GetEventCallbacks(id: number)
	local moduleConfig = casts_Data[id].FastCastEventsModuleConfig
	local events = casts_Data[id].FastCastEvents

	if not moduleConfig or not events then
		return nil, nil
	end

	local canPierce =
		moduleConfig.UseCanPierce
		and events.CanPierce
		or nil

	local terminating =
		moduleConfig.UseCastTerminating
		and events.CastTerminating
		or nil

	return canPierce, terminating
end

-- ============================================================================
-- Simulation helpers
-- ============================================================================

local function QueueHit(
	id: number,
	result: RaycastResult,
	velocity: Vector3,
	sub: boolean,
	castTerminatingfn: TypeDef.OnCastTerminatingFunction?
)
	QueueEvent(
		id,
		EVT_HIT,
		result,
		velocity,
		casts_Data[id].RayInfo.CosmeticBulletObject
	)

	QueueVisualizeHit(
		id,
		CFrame.new(result.Position),
		false,
		sub
	)

	QueueEvent(
		id,
		EVT_CAST_TERMINATING,
		castTerminatingfn
	)
end

local function QueuePierce(
	id: number,
	result: RaycastResult,
	velocity: Vector3,
	sub: boolean
)
	QueueEvent(
		id,
		EVT_PIERCED,
		result,
		velocity,
		casts_Data[id].RayInfo.CosmeticBulletObject
	)

	QueueVisualizeHit(
		id,
		CFrame.new(result.Position),
		true,
		sub
	)
end

local function ShouldPierce(
	id: number,
	result: RaycastResult,
	velocity: Vector3,
	canPierce: TypeDef.CanPierceFunction?
): boolean
	if not canPierce then
		return false
	end

	return canPierce(
		ActivesRef[id],
		result,
		velocity,
		casts_Data[id].RayInfo.CosmeticBulletObject
	)
end

-- Mirrors the serial CastSegment contract: a pierced result is retained as the
-- last result, but only a non-pierced collision sets didHit = true.
local function CastSegment(
	id: number,
	pierceResults: { RaycastResult },
	origin: Vector3,
	displacement: Vector3,
	velocity: Vector3,
	worldRoot: WorldRoot,
	castHandler: any,
	canPierce: TypeDef.CanPierceFunction?
): (RaycastResult?, boolean, number)
	table.clear(pierceResults)

	local endpoint = origin + displacement
	local direction = if displacement.Magnitude > EPSILON then displacement.Unit else Vector3.zero
	local rayOrigin = origin
	local lastResult: RaycastResult? = nil
	local rayInfo = casts_Data[id].RayInfo
	local variant = casts_Data[id].CastVariant

	for _ = 1, casts_Data[id].MaxPiercesPerStep do
		local remainingDisplacement = endpoint - rayOrigin
		if remainingDisplacement.Magnitude <= EPSILON then
			break
		end

		local result = castHandler(
			worldRoot,
			rayOrigin,
			remainingDisplacement,
			rayInfo.Parameters,
			variant
		)

		if not result then
			return nil, false, #pierceResults
		end

		lastResult = result

		if result.Instance == rayInfo.CosmeticBulletObject then
			return result, false, #pierceResults
		end

		if not ShouldPierce(id, result, velocity, canPierce) then
			return result, true, #pierceResults
		end

		table.insert(pierceResults, result)
		rayOrigin = result.Position + direction * RAY_SEARCH_OFFSET
	end

	return lastResult, false, #pierceResults
end

local function QueueSegmentPierces(
	id: number,
	pierceResults: { RaycastResult },
	velocity: Vector3,
	sub: boolean
): number
	local pierceCount = #pierceResults
	for index = 1, pierceCount do
		QueuePierce(id, pierceResults[index], velocity, sub)
	end
	return pierceCount
end

-- ============================================================================
-- Automatic high-fidelity resimulation
-- ============================================================================

local function ResimulateHit(
	id: number,
	delta: number,
	lastDelta: number,
	origin: Vector3,
	initialVelocity: Vector3,
	acceleration: Vector3,
	targetWorldRoot: WorldRoot,
	castHandler: any,
	canPierce: TypeDef.CanPierceFunction?,
	castTerminatingfn: TypeDef.OnCastTerminatingFunction?,
	fallbackResult: RaycastResult,
	fallbackVelocity: Vector3
): boolean

	casts_Data[id].IsActivelyResimulating = true

	local rayDisplacement = casts_Data[id].RayDisplacement

	local segmentCount = math.max(
		1,
		math.floor(
			rayDisplacement
				/ casts_Data[id].HighFidelitySegmentSize
		)
	)

	local timeIncrement = delta / segmentCount

	if DebugLogging.Calculation then
		print(
			"Performing subcast! Time increment: "
				.. timeIncrement
				.. ", num segments: "
				.. segmentCount
		)
	end

	local lastPierced = false

	for segmentIndex = 1, segmentCount do
		if casts_Data[id].CancelHighResCast then
			casts_Data[id].CancelHighResCast = false
			break
		end

		local subTime = lastDelta + timeIncrement * segmentIndex

		local subPosition = GetPositionAtTime(
			subTime,
			origin,
			initialVelocity,
			acceleration
		)

		local subVelocity = GetVelocityAtTime(
			subTime,
			initialVelocity,
			acceleration
		)

		local subDirection = subVelocity * timeIncrement

		-- Only offset after the previous subcast pierced.
		local subOrigin = if lastPierced
			then subPosition + subVelocity.Unit * RAY_SEARCH_OFFSET
			else subPosition
		lastPierced = false

		local subResult, subDidHit, subPierceCount = CastSegment(
			id,
			casts_Data[id].ResimPierceResults,
			subOrigin,
			subDirection,
			subVelocity,
			targetWorldRoot,
			castHandler,
			canPierce
		)

		if casts_Data[id].VisualizeCasts then
			QueueVisualizeSegment(
				id,
				CFrame.new(
					subPosition,
					subPosition + subVelocity
				),
				true
			)
		end

		QueueSegmentPierces(id, casts_Data[id].ResimPierceResults, subVelocity, true)
		lastPierced = subPierceCount > 0

		if not subResult or not subDidHit then
			continue
		end

		casts_Data[id].IsActivelyResimulating = false

		QueueHit(
			id,
			subResult,
			subVelocity,
			true,
			castTerminatingfn
		)

		return true
	end

	casts_Data[id].IsActivelyResimulating = false

	-- The original cast hit, but none of the
	-- high-resolution subcasts did.
	QueueHit(
		id,
		fallbackResult,
		fallbackVelocity,
		false,
		castTerminatingfn
	)

	return true
end

-- ============================================================================
-- Single simulation step
-- ============================================================================

local function SimulateCast(
	id: number,
	delta: number
): boolean
	if DebugLogging.Casting then
		print("Casting for frame - SimulateCast")
	end

	local cast = ActivesRef[id]
	local trajectory = casts_Data[id].Trajectory
	local rayInfo = casts_Data[id].RayInfo
	local variant = casts_Data[id].CastVariant

	local origin = trajectory.Origin
	local initialVelocity = trajectory.InitialVelocity
	local acceleration = trajectory.Acceleration

	local previousTime = casts_Data[id].TotalRunTime - trajectory.StartTime

	local lastPoint = GetPositionAtTime(
		previousTime,
		origin,
		initialVelocity,
		acceleration
	)

	casts_Data[id].TotalRunTime += delta

	local currentTime = casts_Data[id].TotalRunTime - trajectory.StartTime

	local velocity = GetVelocityAtTime(
		currentTime,
		initialVelocity,
		acceleration
	)

	-- p(t1)-p(t0) = (v0 + a*(t0+t1)/2)*(t1-t0).
	-- Avoid a second position evaluation and cancellation of large world
	-- coordinates. Use the actual elapsed interval after runtime rounding.
	local displacement = (initialVelocity + acceleration * ((previousTime + currentTime) * 0.5))
		* (currentTime - previousTime)
	local displacementMagnitude = displacement.Magnitude

	-- Never raycast beyond the cast's remaining MaxDistance.
	local remainingDistance = casts_Data[id].MaxDistance - casts_Data[id].DistanceCovered
	if remainingDistance <= 0 then
		local _, castTerminatingfn = GetEventCallbacks(id)
		QueueEvent(id, EVT_CAST_TERMINATING, castTerminatingfn)
		return true
	end

	if displacementMagnitude > remainingDistance then
		displacement = displacement.Unit * remainingDistance
		displacementMagnitude = remainingDistance
	end

	if displacementMagnitude <= EPSILON then
		casts_Data[id].DistanceCovered += displacementMagnitude
		return false
	end

	local unitDirection = displacement / displacementMagnitude
	local worldRoot = rayInfo.WorldRoot
	local handler = castHandlers[variant.CastType]

	local canPierce, castTerminatingfn = GetEventCallbacks(id)
	local result, didHit = CastSegment(
		id,
		casts_Data[id].StepPierceResults,
		lastPoint,
		displacement,
		velocity,
		worldRoot,
		handler,
		canPierce
	)

	local rayDisplacement = if result
		then (result.Position - lastPoint).Magnitude
		else displacementMagnitude

	casts_Data[id].RayDisplacement = rayDisplacement

	-- Build the midpoint transform directly instead of multiplying two
	-- CFrames. lookAlong avoids losing direction when origin + direction
	-- rounds back to origin at large world coordinates.
	casts_Data[id].CFrame = CFrame.lookAlong(
		lastPoint + unitDirection * (rayDisplacement * 0.5),
		unitDirection
	)

	local eventConfig = casts_Data[id].FastCastEventsConfig
	local moduleConfig = casts_Data[id].FastCastEventsModuleConfig
	local moduleEvents = casts_Data[id].FastCastEvents
	if (eventConfig and eventConfig.UseLengthChanged)
		or (
			moduleConfig
			and moduleConfig.UseLengthChanged
			and moduleEvents
			and moduleEvents.LengthChanged
		)
	then
		QueueEvent(
			id,
			EVT_LENGTH_CHANGED,
			lastPoint,
			unitDirection,
			rayDisplacement,
			velocity,
			rayInfo.CosmeticBulletObject
		)
	end

	casts_Data[id].DistanceCovered += rayDisplacement

	QueueSegmentPierces(id, casts_Data[id].StepPierceResults, velocity, false)

	if delta > 0 and casts_Data[id].VisualizeCasts then
		QueueVisualizeSegment(
			id,
			CFrame.lookAlong(lastPoint, unitDirection),
			false
		)
	end

	-- ------------------------------------------------------------------------
	-- No hit.
	-- ------------------------------------------------------------------------

	if not result then
		if casts_Data[id].DistanceCovered >= casts_Data[id].MaxDistance then
			local _, castTerminatingfn = GetEventCallbacks(id)
			QueueEvent(
				id,
				EVT_CAST_TERMINATING,
				castTerminatingfn
			)
			return true
		end

		return false
	end

	-- ------------------------------------------------------------------------
	-- Cosmetic bullet collision.
	-- ------------------------------------------------------------------------

	if result.Instance == rayInfo.CosmeticBulletObject then
		return false
	end

	if not didHit then
		return false
	end

	-- ------------------------------------------------------------------------
	-- Hit.
	-- ------------------------------------------------------------------------

	if casts_Data[id].HighFidelityBehavior
		== HIGH_FIDELITY_BEHAVIOR_AUTOMATIC
		and casts_Data[id].HighFidelitySegmentSize > 0
	then
		if casts_Data[id].IsActivelyResimulating then
			QueueEvent(
				id,
				EVT_CAST_TERMINATING,
				castTerminatingfn
			)

			warn(
				"Cascading cast lag encountered! "
					.. "The caster attempted to perform a high fidelity "
					.. "cast before the previous one completed. "
					.. "Consider increasing HighFidelitySegmentSize."
			)

			return true
		end

		local lastDelta = previousTime

		ResimulateHit(
			id,
			delta,
			lastDelta,
			origin,
			initialVelocity,
			acceleration,
			worldRoot,
			handler,
			canPierce,
			castTerminatingfn,
			result,
			velocity
		)

		return true
	end

	QueueHit(
		id,
		result,
		velocity,
		false,
		castTerminatingfn
	)

	return true
end

-- ============================================================================
-- Always high-fidelity simulation
-- ============================================================================

local function SimulateAlwaysHighFidelity(
	id: number,
	delta: number
)
	if casts_Data[id].IsActivelyResimulating then
		local _, terminating = GetEventCallbacks(id)

		QueueEvent(
			id,
			EVT_CAST_TERMINATING,
			terminating
		)

		warn(
			"Cascading cast lag encountered! "
				.. "The caster attempted to perform a high fidelity "
				.. "cast before the previous one completed. "
				.. "Consider increasing HighFidelitySegmentSize."
		)

		return
	end

	casts_Data[id].IsActivelyResimulating = true

	local trajectory = casts_Data[id].Trajectory
	local rayInfo = casts_Data[id].RayInfo
	local variant = casts_Data[id].CastVariant

	local origin = trajectory.Origin
	local initialVelocity = trajectory.InitialVelocity
	local acceleration = trajectory.Acceleration

	local currentTime = casts_Data[id].TotalRunTime - trajectory.StartTime

	local lastPoint = GetPositionAtTime(
		currentTime,
		origin,
		initialVelocity,
		acceleration
	)

	-- Temporarily advance time to determine
	-- the approximate distance for this frame.
	casts_Data[id].TotalRunTime += delta

	local nextTime = casts_Data[id].TotalRunTime - trajectory.StartTime

	local currentPoint = GetPositionAtTime(
		nextTime,
		origin,
		initialVelocity,
		acceleration
	)

	local currentVelocity = GetVelocityAtTime(
		nextTime,
		initialVelocity,
		acceleration
	)

	local totalDisplacement = currentPoint - lastPoint

	local direction =
		totalDisplacement.Unit
		* currentVelocity.Magnitude
		* delta

	local handler = castHandlers[variant.CastType]

	local resultOfCast = handler(
		rayInfo.WorldRoot,
		lastPoint,
		direction,
		rayInfo.Parameters,
		variant
	)

	local canPierce, castTerminatingfn = GetEventCallbacks(id)
	local eventConfig = casts_Data[id].FastCastEventsModuleConfig
	local canPierceEnabled =
		canPierce ~= nil
		and eventConfig ~= nil
		and eventConfig.UseCanPierce == true
	local endpoint =
		resultOfCast
		and resultOfCast.Position
		or currentPoint

	local distance = (endpoint - lastPoint).Magnitude

	casts_Data[id].TotalRunTime -= delta

	-- Ceiling guarantees each substep is no longer than the configured
	-- segment size; floor can leave long segments and undermine Always mode.
	local segmentCount = math.max(
		1,
		math.ceil(
			distance
				/ casts_Data[id].HighFidelitySegmentSize
		)
	)

	local timeIncrement = delta / segmentCount

	if DebugLogging.Calculation then
		print(
			"Performing subcast! Time increment: "
				.. timeIncrement
				.. ", num segments: "
				.. segmentCount
		)
	end

	local substepStopped = false
	for segmentIndex = 1, segmentCount do
		if casts_Data[id].CancelHighResCast then
			casts_Data[id].CancelHighResCast = false
			break
		end

		if not ActivesRef[id] then
			casts_Data[id].IsActivelyResimulating = false
			return
		end

		if DebugLogging.Segment then
			print(
				"["
					.. segmentIndex
					.. "] Subcast of time increment "
					.. timeIncrement
			)
		end

		-- Do not keep advancing substeps after this frame has hit something
		-- or reached MaxDistance; the termination event is processed later
		-- when the worker flushes its queued events.
		if SimulateCast(id, timeIncrement) then
			substepStopped = true
			break
		end
	end

	casts_Data[id].IsActivelyResimulating = false

	-- Preserve the coarse hit if no refined substep reported it, matching serial.
	if resultOfCast and not substepStopped and not canPierceEnabled then
		QueueHit(id, resultOfCast, currentVelocity, false, castTerminatingfn)
	end
end

-- ============================================================================
-- Registration
-- ============================================================================

function ParallelSimulation_Register(cast: any)
	local id = cast.ID
	casts_Data[id] = {} :: ParallelCastData

	casts_Data[id].TotalRunTime = cast.StateInfo.TotalRuntime or 0

	casts_Data[id].DistanceCovered = 0

	casts_Data[id].HighFidelitySegmentSize = cast.StateInfo.HighFidelitySegmentSize or 0.1

	casts_Data[id].HighFidelityBehavior = cast.StateInfo.HighFidelityBehavior or 0

	casts_Data[id].IsActivelySimulatingPierce = false
	casts_Data[id].IsActivelyResimulating = false
	casts_Data[id].CancelHighResCast = false

	casts_Data[id].Trajectory = cast.StateInfo.Trajectory

	casts_Data[id].FastCastEventsModuleConfig = cast.StateInfo.FastCastEventsModuleConfig

	casts_Data[id].FastCastEventsConfig = cast.StateInfo.FastCastEventsConfig

	casts_Data[id].VisualizeCasts = cast.StateInfo.VisualizeCasts

	casts_Data[id].VisualizeCastSettings = cast.StateInfo.VisualizeCastSettings

	casts_Data[id].RayInfo = cast.RayInfo
	casts_Data[id].UserData = cast.UserData

	casts_Data[id].CastType = cast.CastVariant.CastType

	casts_Data[id].CastVariant = cast.CastVariant

	casts_Data[id].MaxDistance =
		cast.RayInfo.MaxDistance
		or DEFAULT_MAX_DISTANCE
	casts_Data[id].MaxPiercesPerStep = cast.StateInfo.MaxPiercesPerStep or 1
	casts_Data[id].StepPierceResults = {}
	casts_Data[id].ResimPierceResults = {}

	table.insert(casts_ID, id)
	casts_ID_Index[id] = #casts_ID

	-- Load optional event module.
	local eventModule = cast.RayInfo.FastCastEventsModule

	if typeof(eventModule) == "Instance"
		and eventModule:IsA("ModuleScript")
	then
		casts_Data[id].FastCastEvents = require(eventModule)
	else
		casts_Data[id].FastCastEvents = nil
	end

	local hasCosmetic = cast.RayInfo.CosmeticBulletObject ~= nil
	casts_Data[id].HasCosmetic = hasCosmetic
	if hasCosmetic then
		castsWithCosmetics += 1
	end

	local trajectory = casts_Data[id].Trajectory

	local elapsed = casts_Data[id].TotalRunTime - trajectory.StartTime
	local position = GetPositionAtTime(
		elapsed,
		trajectory.Origin,
		trajectory.InitialVelocity,
		trajectory.Acceleration
	)
	local velocity = GetVelocityAtTime(
		elapsed,
		trajectory.InitialVelocity,
		trajectory.Acceleration
	)

	cast.Position = position
	cast.Velocity = velocity
	cast.Acceleration = trajectory.Acceleration
	cast._LastPosition = position
	cast._LastVelocity = velocity
	cast._LastAcceleration = trajectory.Acceleration
	cast._LastOffset = cast.Offset
	cast._LastUserData = cast.UserData
	casts_Data[id].CFrame = CFrame.new(position)
	cast.CFrame = casts_Data[id].CFrame * (cast.Offset or CFrame.identity)

	if CurrentMovementMode == "Motor6D"
		and MovementEnabled
	then
		local cosmetic = casts_Data[id].RayInfo.CosmeticBulletObject

		if cosmetic
			and BaseCastRef
			and BaseCastRef._GetMotor6D
		then
			casts_Data[id].ActiveMotor6Ds =
				BaseCastRef:_GetMotor6D(cosmetic)
		end
	end
end

function ParallelSimulation_Unregister(castID: number)
	local castData = casts_Data[castID]
	if not castData then
		return
	end

	if castData.HasCosmetic then
		castsWithCosmetics -= 1
	end

	if castData.ActiveMotor6Ds
		and BaseCastRef
		and BaseCastRef._ReturnMotor6D
	then
		BaseCastRef:_ReturnMotor6D(castData.ActiveMotor6Ds)
	end

	local index = casts_ID_Index[castID]
	if index then
		local lastID = casts_ID[#casts_ID]
		casts_ID[index] = lastID
		casts_ID_Index[lastID] = index
		table.remove(casts_ID, #casts_ID)
		casts_ID_Index[castID] = nil
	end

	-- Dropping the record releases its raycast, event, visualization, and pool references.
	casts_Data[castID] = nil
end

-- ============================================================================
-- Movement configuration
-- ============================================================================

local function SetMovementModeEnabled(
	enabled: boolean,
	mode: "BulkMoveTo" | "Motor6D"
)
	local oldMode = CurrentMovementMode

	-- BulkMoveTo buffers retain references to their previous parts. Release
	-- them when this mode is left or disabled so finished cosmetics aren't
	-- kept alive just because the simulator switched to Motor6D.
	if oldMode == "BulkMoveTo"
		and (mode ~= "BulkMoveTo" or not enabled)
	then
		table.clear(bulkParts)
		table.clear(bulkCframes)
		bulkCount = 0
		previousBulkCount = 0
	end

	CurrentMovementMode = mode
	MovementEnabled = enabled

	if oldMode == "Motor6D"
		and mode ~= "Motor6D"
	then
		for _, id in casts_ID do
			local motor6d = casts_Data[id].ActiveMotor6Ds
			if motor6d and BaseCastRef
				and BaseCastRef._ReturnMotor6D
			then
				BaseCastRef:_ReturnMotor6D(motor6d)
			end

			casts_Data[id].ActiveMotor6Ds = nil
		end
	end

	if mode == "Motor6D"
		and enabled
		and oldMode ~= "Motor6D"
	then
		for _, id in casts_ID do
			if casts_Data[id].ActiveMotor6Ds then
				continue
			end

			local cosmetic =
				casts_Data[id].RayInfo.CosmeticBulletObject

			if cosmetic
				and BaseCastRef
				and BaseCastRef._GetMotor6D
			then
				casts_Data[id].ActiveMotor6Ds =
					BaseCastRef:_GetMotor6D(cosmetic)
			end
		end
	end
end

-- ============================================================================
-- Main update
-- ============================================================================

local function UpdateCasts(delta: number)
	for _, id in casts_ID do
		local cast = ActivesRef[id]

		if cast and cast._Destroying then
			continue
		end

		if not cast or not casts_Data[id].Trajectory then
			continue
		end

		-- Lifetime is simulation time, so paused casts do not age.
		-- Check at the update boundary before OnStep or movement.
		local maxLifetime = cast.StateInfo.MaxLifetime
		if maxLifetime ~= nil and casts_Data[id].TotalRunTime >= maxLifetime then
			QueueEvent(id, EVT_CAST_TERMINATING)
			continue
		end

		if cast.StateInfo.IsPaused then
			continue
		end

		if casts_Data[id].HighFidelitySegmentSize <= 0 then
			casts_Data[id].HighFidelitySegmentSize = 0.1
		end

		-- Public compatibility with serial ActiveCast: this is the position at
		-- the start of the current simulation update, before movement is applied.
		local trajectory = casts_Data[id].Trajectory
		local elapsed = casts_Data[id].TotalRunTime - trajectory.StartTime
		cast.PreviousPosition = GetPositionAtTime(
			elapsed,
			trajectory.Origin,
			trajectory.InitialVelocity,
			trajectory.Acceleration
		)
		cast.Position = cast.PreviousPosition
		cast.Velocity = GetVelocityAtTime(
			elapsed,
			trajectory.InitialVelocity,
			trajectory.Acceleration
		)
		cast.Acceleration = trajectory.Acceleration
		cast._LastPosition = cast.Position
		cast._LastVelocity = cast.Velocity
		cast._LastAcceleration = cast.Acceleration
		cast._LastOffset = cast.Offset
		cast._LastUserData = cast.UserData

		local eventConfig = casts_Data[id].FastCastEventsConfig
		local moduleConfig = casts_Data[id].FastCastEventsModuleConfig
		local moduleEvents = casts_Data[id].FastCastEvents

		-- Worker-module OnStep is synchronous and precedes movement so a module
		-- can modify the active trajectory for this update. Do not queue it for
		-- post-movement dispatch, which would steer only the next step.
		if moduleConfig
			and moduleConfig.UseOnStep
			and moduleEvents
			and type(moduleEvents.OnStep) == "function"
		then
			moduleEvents.OnStep(cast, delta)

			-- Worker callbacks can edit the public trajectory properties directly.
			local currentTrajectory = casts_Data[id].Trajectory
			local currentElapsed = casts_Data[id].TotalRunTime - currentTrajectory.StartTime
			local currentPosition = GetPositionAtTime(
				currentElapsed,
				currentTrajectory.Origin,
				currentTrajectory.InitialVelocity,
				currentTrajectory.Acceleration
			)
			local currentVelocity = GetVelocityAtTime(
				currentElapsed,
				currentTrajectory.InitialVelocity,
				currentTrajectory.Acceleration
			)

			if cast.Position ~= currentPosition
				or cast.Velocity ~= currentVelocity
				or cast.Acceleration ~= currentTrajectory.Acceleration
			then
				currentTrajectory = {
					StartTime = casts_Data[id].TotalRunTime,
					EndTime = -1,
					Origin = cast.Position,
					InitialVelocity = cast.Velocity,
					Acceleration = cast.Acceleration,
				}
				cast.StateInfo.Trajectory = currentTrajectory
				casts_Data[id].Trajectory = currentTrajectory
				cast.StateInfo.CancelHighResCast = true
			end

			if cast.StateInfo.CancelHighResCast then
				if casts_Data[id].IsActivelyResimulating then
					casts_Data[id].CancelHighResCast = true
				end
				cast.StateInfo.CancelHighResCast = false
			end

			cast._LastPosition = cast.Position
			cast._LastVelocity = cast.Velocity
			cast._LastAcceleration = cast.Acceleration
		end

		-- Retain the separate public OnStep notification path, if configured.
		if eventConfig and eventConfig.UseOnStep then
			QueueEvent(id, EVT_ON_STEP, delta)
		end

		if not ActivesRef[id] or cast._Destroying or cast.StateInfo.IsPaused then
			continue
		end

		local behavior = casts_Data[id].HighFidelityBehavior

		if behavior == HIGH_FIDELITY_BEHAVIOR_ALWAYS then
			SimulateAlwaysHighFidelity(
				id,
				delta
			)
		else
			SimulateCast(
				id,
				delta
			)
		end

		-- Worker event callbacks such as CanPierce may also edit direct properties.
		if cast and (
			cast.Position ~= cast._LastPosition
			or cast.Velocity ~= cast._LastVelocity
			or cast.Acceleration ~= cast._LastAcceleration
		) then
			local previousTrajectory = casts_Data[id].Trajectory
			local elapsed = casts_Data[id].TotalRunTime - previousTrajectory.StartTime
			local currentPosition = GetPositionAtTime(
				elapsed,
				previousTrajectory.Origin,
				previousTrajectory.InitialVelocity,
				previousTrajectory.Acceleration
			)
			local currentVelocity = GetVelocityAtTime(
				elapsed,
				previousTrajectory.InitialVelocity,
				previousTrajectory.Acceleration
			)
			local position = if cast.Position ~= cast._LastPosition then cast.Position else currentPosition
			local velocity = if cast.Velocity ~= cast._LastVelocity then cast.Velocity else currentVelocity
			local acceleration = if cast.Acceleration ~= cast._LastAcceleration
				then cast.Acceleration
				else previousTrajectory.Acceleration

			local changedTrajectory = {
				StartTime = casts_Data[id].TotalRunTime,
				EndTime = -1,
				Origin = position,
				InitialVelocity = velocity,
				Acceleration = acceleration,
			}
			cast.StateInfo.Trajectory = changedTrajectory
			casts_Data[id].Trajectory = changedTrajectory
			cast.Position = position
			cast.Velocity = velocity
			cast.Acceleration = acceleration
			cast.StateInfo.CancelHighResCast = true
		end

		-- Write-back cast record -> ActiveCast (merged to avoid a second iteration)
		if cast then
			cast.StateInfo.TotalRuntime = casts_Data[id].TotalRunTime
			cast.StateInfo.DistanceCovered = casts_Data[id].DistanceCovered

			local currentTrajectory = casts_Data[id].Trajectory
			local currentElapsed = casts_Data[id].TotalRunTime - currentTrajectory.StartTime
			cast.Position = GetPositionAtTime(
				currentElapsed,
				currentTrajectory.Origin,
				currentTrajectory.InitialVelocity,
				currentTrajectory.Acceleration
			)
			cast.Velocity = GetVelocityAtTime(
				currentElapsed,
				currentTrajectory.InitialVelocity,
				currentTrajectory.Acceleration
			)
			cast.Acceleration = currentTrajectory.Acceleration
			cast._LastPosition = cast.Position
			cast._LastVelocity = cast.Velocity
			cast._LastAcceleration = cast.Acceleration
			cast._LastOffset = cast.Offset
			cast._LastUserData = cast.UserData
			cast.CFrame = casts_Data[id].CFrame * (cast.Offset or CFrame.identity)
		end
	end

	-- =========================================================================
	-- Synchronize back to the main thread.
	-- =========================================================================

	task.synchronize()

	-- =========================================================================
	-- Main-thread-only work.
	-- =========================================================================

	UpdateMotor6Ds()
	BulkMoveTo()

	FireQueuedVisualizes()
	FireQueuedEvents()

	-- Reset pool counters (reuse tables next frame)
	ResetPools()
	queuedEventsCount = 0
	queuedVisCount = 0
end

-- ============================================================================
-- Public API
-- ============================================================================

local ParallelSimulation = {}

ParallelSimulation.Connection = nil :: RBXScriptConnection?

function ParallelSimulation.Init(baseCastRef: any)
	if ActivesRef ~= nil then
		warn(
			"[FastCast2] ParallelSimulation already initialized. Skipping."
		)

		return
	end

	BaseCastRef = baseCastRef
	ActivesRef = baseCastRef.Actives

	-- Stagger each worker's cosmetic update phase so the workers do not all
	-- call BulkMoveTo on the same frame (which produces heavy spikes).
	local interval = Config.CosmeticUpdateInterval or 1
	if interval > 1 and baseCastRef.Actor then
		local workerIndex = baseCastRef.Actor:GetAttribute("FastCastWorkerIndex")

		if type(workerIndex) == "number" then
			cosmeticFrame = workerIndex % interval
		end
	end
end

function ParallelSimulation.Register(cast: any)
	ParallelSimulation_Register(cast)
end

function ParallelSimulation.SetCasterEvents(casterId: number, eventFlags: { [number]: boolean })
	CasterEventFlags[casterId] = table.clone(eventFlags)
end

function ParallelSimulation.HasCasterEvent(casterId: number, eventType: number): boolean
	return HasCasterEvent(casterId, eventType)
end

function ParallelSimulation.UnregisterCaster(casterId: number)
	CasterEventFlags[casterId] = nil
end

function ParallelSimulation.Unregister(castID: number)
	ParallelSimulation_Unregister(castID)
end

-- Refresh worker-side caches after mutable cast fields have been copied.
function ParallelSimulation.SyncCast(
	cast: any,
	previousCosmetic: Instance?,
	previousEventModule: ModuleScript?,
	changedFields: { [string]: boolean }?
)
	local id = cast.ID
	local castData = casts_Data[id]
	if not castData or not castData.Trajectory then
		return
	end

	if changedFields then
		local trajectory = casts_Data[id].Trajectory
		local elapsed = casts_Data[id].TotalRunTime - trajectory.StartTime
		local currentPosition = GetPositionAtTime(
			elapsed,
			trajectory.Origin,
			trajectory.InitialVelocity,
			trajectory.Acceleration
		)
		local currentVelocity = GetVelocityAtTime(
			elapsed,
			trajectory.InitialVelocity,
			trajectory.Acceleration
		)
		local position = if changedFields.Position then cast.Position else currentPosition
		local velocity = if changedFields.Velocity then cast.Velocity else currentVelocity
		local acceleration = if changedFields.Acceleration then cast.Acceleration else trajectory.Acceleration

		trajectory = {
			StartTime = casts_Data[id].TotalRunTime,
			EndTime = -1,
			Origin = position,
			InitialVelocity = velocity,
			Acceleration = acceleration,
		}
		cast.StateInfo.Trajectory = trajectory
		casts_Data[id].Trajectory = trajectory
		cast.Position = position
		cast.Velocity = velocity
		cast.Acceleration = acceleration
		cast._LastPosition = position
		cast._LastVelocity = velocity
		cast._LastAcceleration = acceleration
		casts_Data[id].CFrame = CFrame.new(position)
	end

	local stateInfo = cast.StateInfo
	local rayInfo = cast.RayInfo
	local variant = cast.CastVariant

	casts_Data[id].Trajectory = stateInfo.Trajectory
	casts_Data[id].UserData = cast.UserData
	casts_Data[id].HighFidelitySegmentSize = stateInfo.HighFidelitySegmentSize or 0.1
	casts_Data[id].HighFidelityBehavior = stateInfo.HighFidelityBehavior or 0
	casts_Data[id].FastCastEventsModuleConfig = stateInfo.FastCastEventsModuleConfig
	casts_Data[id].FastCastEventsConfig = stateInfo.FastCastEventsConfig
	casts_Data[id].VisualizeCasts = stateInfo.VisualizeCasts
	casts_Data[id].VisualizeCastSettings = stateInfo.VisualizeCastSettings
	casts_Data[id].RayInfo = rayInfo
	casts_Data[id].CastType = variant.CastType
	casts_Data[id].CastVariant = variant
	casts_Data[id].MaxDistance = rayInfo.MaxDistance or DEFAULT_MAX_DISTANCE
	casts_Data[id].MaxPiercesPerStep = stateInfo.MaxPiercesPerStep or 1

	local eventModule = rayInfo.FastCastEventsModule
	if previousEventModule ~= eventModule then
		if typeof(eventModule) == "Instance" and eventModule:IsA("ModuleScript") then
			casts_Data[id].FastCastEvents = require(eventModule)
		else
			casts_Data[id].FastCastEvents = nil
		end
	end

	local cosmetic = rayInfo.CosmeticBulletObject
	local hasCosmetic = cosmetic ~= nil
	if casts_Data[id].HasCosmetic ~= hasCosmetic then
		castsWithCosmetics += if hasCosmetic then 1 else -1
		casts_Data[id].HasCosmetic = hasCosmetic
	end

	if previousCosmetic ~= cosmetic and casts_Data[id].ActiveMotor6Ds then
		if BaseCastRef and BaseCastRef._ReturnMotor6D then
			BaseCastRef:_ReturnMotor6D(casts_Data[id].ActiveMotor6Ds)
		end
		casts_Data[id].ActiveMotor6Ds = nil
	end

	if CurrentMovementMode == "Motor6D"
		and MovementEnabled
		and cosmetic
		and not casts_Data[id].ActiveMotor6Ds
		and BaseCastRef
		and BaseCastRef._GetMotor6D
	then
		casts_Data[id].ActiveMotor6Ds = BaseCastRef:_GetMotor6D(cosmetic)
	end
end

function ParallelSimulation.CancelHighResCast(castID: number)
	local castData = casts_Data[castID]
	if castData and castData.CancelHighResCast ~= nil then
		castData.CancelHighResCast = true
	end
end

function ParallelSimulation.SetMovementModeEnabled(
	enabled: boolean,
	mode: "BulkMoveTo" | "Motor6D"
)
	SetMovementModeEnabled(enabled, mode)
end

function ParallelSimulation.Start()
	if ParallelSimulation.Connection then
		warn("[FastCast2] ParallelSimulation already started.")
		return
	end

	if Config.SimulationMode == "Fixed" then
		-- Fixed timestep: the engine may run several steps per frame to keep
		-- up at this frequency, which multiplies work when the FPS is low.
		ParallelSimulation.Connection = RS:BindToSimulation(function(dt)
			task.desynchronize()
			UpdateCasts(dt)
		end, Config.FixedSimulationFrequency)
	else
		-- One step per frame. `UpdateCasts` synchronizes before main-thread work.
		if RS:IsClient() then
			ParallelSimulation.Connection =
				RS.PreSimulation:ConnectParallel(UpdateCasts)
		else
			ParallelSimulation.Connection =
				RS.Heartbeat:ConnectParallel(UpdateCasts)
		end
	end
end

function ParallelSimulation.Stop()
	if ParallelSimulation.Connection then
		ParallelSimulation.Connection:Disconnect()
		ParallelSimulation.Connection = nil
	end
end

return ParallelSimulation
