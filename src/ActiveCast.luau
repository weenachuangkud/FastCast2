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


--[[local CastVariantTypes = {
	[CAST_TYPE_RAYCAST] = "Raycast",
	[CAST_TYPE_BLOCKCAST] = "Blockcast",
	[CAST_TYPE_SPHERECAST] = "Spherecast"
}]]

local ActiveCast = {}

local function GetPosition(cast: any): Vector3
	local state = cast.StateInfo
	local trajectory = state.Trajectory
	local elapsed = state.TotalRuntime - trajectory.StartTime
	local timeSquared = elapsed * elapsed
	local acceleration = trajectory.Acceleration

	return trajectory.Origin
		+ trajectory.InitialVelocity * elapsed
		+ Vector3.new(
			(acceleration.X * timeSquared) / 2,
			(acceleration.Y * timeSquared) / 2,
			(acceleration.Z * timeSquared) / 2
		)
end

local function GetVelocity(cast: any): Vector3
	local state = cast.StateInfo
	local trajectory = state.Trajectory
	return trajectory.InitialVelocity + trajectory.Acceleration * (state.TotalRuntime - trajectory.StartTime)
end

local function ModifyTransformation(
	cast: any,
	velocity: Vector3?,
	acceleration: Vector3?,
	position: Vector3?
)
	local state = cast.StateInfo
	local trajectory = state.Trajectory
	local currentPosition = GetPosition(cast)
	local currentVelocity = GetVelocity(cast)

	trajectory.Origin = position or currentPosition
	trajectory.InitialVelocity = velocity or currentVelocity
	trajectory.Acceleration = acceleration or trajectory.Acceleration
	trajectory.StartTime = state.TotalRuntime
	state.CancelHighResCast = true
	BaseCast.CancelHighResResimulation(cast)
end

local ActiveCastMetatable = {
	__index = function(cast, key)
		if key == "Position" then
			return GetPosition(cast)
		elseif key == "Velocity" then
			return GetVelocity(cast)
		elseif key == "Acceleration" then
			return cast.StateInfo.Trajectory.Acceleration
		end

		return nil
	end,

	__newindex = function(cast, key, value)
		if key == "Position" then
			ModifyTransformation(cast, nil, nil, value)
		elseif key == "Velocity" then
			ModifyTransformation(cast, value, nil, nil)
		elseif key == "Acceleration" then
			ModifyTransformation(cast, nil, value, nil)
		else
			rawset(cast, key, value)
		end
	end,
}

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
	variant: CastVariants
): any
	local cast = {
		Caster = BaseCast,
		PreviousPosition = origin,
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
			Trajectory = {
				StartTime = 0,
				EndTime = -1,
				Origin = origin,
				InitialVelocity = if typeof(velocity) == "number" then direction * velocity else velocity,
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
		},

		_Destroying = false,
		_TerminationQueued = false,
		Type = variant.CastType,
		CastVariant = variant,
		CFrame = CFrame.new(origin),
		Offset = behavior.InitialOffset or CFrame.identity,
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

	setmetatable(cast, ActiveCastMetatable)
	return cast
end

return ActiveCast
