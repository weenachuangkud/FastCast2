--[[
	- Author : Mawin_CK
	- Date : 2025
	
]]

--!strict

-- Requires

local TypeDefinitions = require(script.Parent.TypeDefinitions)

-- Defaults

local HIGH_FIDELITY_BEHAVIOR_DEFAULT = 1

local Defaults = {}

Defaults.VisualizationFolderName = "FastCastVisualizationObjects"

-- Behavior

Defaults.FastCastBehavior = {
	RaycastParams = nil,
	Acceleration = Vector3.new(),
	InitialOffset = CFrame.identity,
	MaxDistance = 1000,
	MaxPiercesPerStep = 1,
	MaxLifetime = nil,
	HighFidelityBehavior = HIGH_FIDELITY_BEHAVIOR_DEFAULT,
	HighFidelitySegmentSize = 0.5,

	CosmeticBulletTemplate = nil,
	CosmeticBulletContainer = nil,

	AutoIgnoreContainer = true,

	-- Debug
	VisualizeCasts = false,
	VisualizeCastSettings = {
		-- Segment
		Debug_SegmentColor = Color3.new(),
		Debug_SegmentTransparency = 0.75,
		Debug_SegmentSize = 0.10,

		-- Hit
		Debug_HitColor = Color3.new(0.2, 1, 0.5),
		Debug_HitTransparency = 0.5,
		Debug_HitSize = 0.25,

		-- Raypierce 
		Debug_RayPierceColor = Color3.new(1, 0.2, 0.2),
		Debug_RayPierceTransparency = 0.25,
		Debug_RayPierceSize = 0.4,

		-- Lifetime
		Debug_RayLifetime = 1, 
		Debug_HitLifetime = 1
	},

	FastCastEventsModuleConfig = {
		UseLengthChanged = false,
		UseHit = true,
		UsePierced = true,
		UseCastTerminating = true,
		UseCanPierce = true,
		UseCastFire = true,
		UseOnStep = false
	},

	CloneTemplate = true,

	FastCastEventsConfig = {
		UseLengthChanged = false,
		UseHit = true,
		UsePierced = true,
		UseCastTerminating = true,
		UseCanPierce = true,
		UseCastFire = true,
		UseOnStep = false
	}
} :: TypeDefinitions.FastCastBehavior

return Defaults
