--[[
	- Author : Mawin CK
	- Date : 2025
]]

local FastCastModule = script.Parent
local TypeDef = require(FastCastModule:WaitForChild("TypeDefinitions"))

local DEFAULT_MAX_DISTANCE = 1000

local CAST_TYPE_RAYCAST = 1
local CAST_TYPE_BLOCKCAST = 2
local CAST_TYPE_SPHERECAST = 3

type CastVariant = { CastType: number, Size: Vector3?, Radius: number? }

type BlockcastVariant = { CastType: number, Size: Vector3}
type SpherecastVariant = { CastType: number, Radius: number }
type RaycastVariant = { CastType: number }
type CastVariants = RaycastVariant | BlockcastVariant | SpherecastVariant

type ParallelCastData = {
	ID: number,
	FastCastEventsModule: ModuleScript?
}


--[[local CastVariantTypes = {
	[CAST_TYPE_RAYCAST] = "Raycast",
	[CAST_TYPE_BLOCKCAST] = "Blockcast",
	[CAST_TYPE_SPHERECAST] = "Spherecast"
}]]

local ActiveCast = {}

local function CloneCastParams(params: RaycastParams): RaycastParams
	local clone: RaycastParams = RaycastParams.new()
	clone.CollisionGroup = params.CollisionGroup
	clone.FilterType = params.FilterType
	clone.FilterDescendantsInstances = {table.unpack(params.FilterDescendantsInstances)}
	clone.IgnoreWater = params.IgnoreWater
	clone.RespectCanCollide = params.RespectCanCollide
	return clone
end

function ActiveCast.createCastData(
	BaseCast: any,
	origin: Vector3,
	direction: Vector3,
	velocity: Vector3 | number,
	behavior: TypeDef.FastCastBehavior,
	variant: CastVariants,
	parallelData: ParallelCastData?
): any
	local initialVelocity = if typeof(velocity) == "number" then direction * velocity else velocity
	local initialOffset = behavior.InitialOffset or CFrame.identity

	local cast = {
		Caster = BaseCast,
		Position = origin,
		Velocity = initialVelocity,
		Acceleration = behavior.Acceleration,
		_LastPosition = origin,
		_LastVelocity = initialVelocity,
		_LastAcceleration = behavior.Acceleration,
		PreviousPosition = origin,
		_LastOffset = parallelData and initialOffset or nil,
		_LastUserData = parallelData and behavior.UserData or nil,
		StateInfo = {
			IsPaused = false,
			TotalRuntime = 0,
			MaxPiercesPerStep = behavior.MaxPiercesPerStep or 1,
			MaxLifetime = behavior.MaxLifetime,
			DistanceCovered = 0,
			HighFidelitySegmentSize = behavior.HighFidelitySegmentSize,
			HighFidelityBehavior = behavior.HighFidelityBehavior,
			IsActivelyResimulating = false,
			CancelHighResCast = false,
			FastCastEventsConfig = parallelData and {
				UseLengthChanged = behavior.FastCastEventsConfig.UseLengthChanged,
				UseHit = behavior.FastCastEventsConfig.UseHit,
				UsePierced = behavior.FastCastEventsConfig.UsePierced,
				UseCastTerminating = behavior.FastCastEventsConfig.UseCastTerminating,
				UseCanPierce = behavior.FastCastEventsConfig.UseCanPierce,
				UseOnStep = behavior.FastCastEventsConfig.UseOnStep
			} or nil,
			FastCastEventsModuleConfig = parallelData and {
				UseLengthChanged = behavior.FastCastEventsModuleConfig.UseLengthChanged,
				UseHit = behavior.FastCastEventsModuleConfig.UseHit,
				UsePierced = behavior.FastCastEventsModuleConfig.UsePierced,
				UseCastTerminating = behavior.FastCastEventsModuleConfig.UseCastTerminating,
				UseCanPierce = behavior.FastCastEventsModuleConfig.UseCanPierce,
				UseOnStep = behavior.FastCastEventsModuleConfig.UseOnStep
			} or nil,
			Trajectory = {
				StartTime = 0,
				EndTime = -1,
				Origin = origin,
				InitialVelocity = initialVelocity,
				Acceleration = behavior.Acceleration,
			},


			VisualizeCasts = behavior.VisualizeCasts,
			VisualizeCastSettings = behavior.VisualizeCastSettings,
		},

		RayInfo = {
			Parameters = behavior.RaycastParams and CloneCastParams(behavior.RaycastParams) or RaycastParams.new(),
			WorldRoot = workspace,
			MaxDistance = behavior.MaxDistance or DEFAULT_MAX_DISTANCE,
			CosmeticBulletObject = behavior.CosmeticBulletTemplate,
			FastCastEventsModule = parallelData and parallelData.FastCastEventsModule or nil,
		},

		_Destroying = false,
		_TerminationQueued = false,
		Type = variant.CastType,
		CastVariant = variant,
		CFrame = CFrame.new(origin),
		Offset = initialOffset,
		ID = parallelData and parallelData.ID or nil,
		Mode = parallelData and "Parallel" or nil,
	}

	if variant.CastType == CAST_TYPE_BLOCKCAST then
		cast.RayInfo.Size = (variant :: BlockcastVariant).Size
	elseif variant.CastType == CAST_TYPE_SPHERECAST then
		cast.RayInfo.Radius = (variant :: SpherecastVariant).Radius
	end

	if behavior.UserData then
		cast.UserData = behavior.UserData
	end

	local targetContainer: Instance?
	
	if cast.RayInfo.CosmeticBulletObject ~= nil then
		local basePart = cast.RayInfo.CosmeticBulletObject
		if behavior.CloneTemplate == true then
			basePart = basePart:Clone()
		end
		local initialCFrame = if direction ~= Vector3.new() then CFrame.new(origin, origin + direction) else CFrame.new(origin)
		basePart.CFrame = initialCFrame * cast.Offset
		cast.CFrame = initialCFrame * cast.Offset
		basePart.Parent = behavior.CosmeticBulletContainer

		cast.RayInfo.CosmeticBulletObject = basePart
	end

	if behavior.CosmeticBulletContainer then
		targetContainer = behavior.CosmeticBulletContainer
	end

	if behavior.AutoIgnoreContainer == true then
		local ignoreList = cast.RayInfo.Parameters.FilterDescendantsInstances
		local changed = false

		-- Exclude the container so every descendant cosmetic is ignored, and
		-- explicitly exclude this cosmetic as well. The direct entry protects
		-- the cast if the cosmetic is reparented out of the configured container.
		if targetContainer ~= nil and not table.find(ignoreList, targetContainer) then
			table.insert(ignoreList, targetContainer)
			changed = true
		end

		local cosmetic = cast.RayInfo.CosmeticBulletObject
		if cosmetic ~= nil and not table.find(ignoreList, cosmetic) then
			table.insert(ignoreList, cosmetic)
			changed = true
		end

		if changed then
			cast.RayInfo.Parameters.FilterDescendantsInstances = ignoreList
		end
	end

	return cast
end

return ActiveCast
