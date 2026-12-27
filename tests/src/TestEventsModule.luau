--[[
	FastCastEventsModule used by the parallel functional tests.

	It runs inside each worker Actor VM and forwards events to a BindableEvent
	in ReplicatedStorage so the main thread can observe them.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local signal = ReplicatedStorage:WaitForChild("FastCast2TestSignal") :: BindableEvent

local function forward(name: string)
	return function(...)
		signal:Fire(name, ...)
	end
end

return {
	CastFire = forward("CastFire"),
	Hit = forward("Hit"),
	Pierced = forward("Pierced"),
	LengthChanged = forward("LengthChanged"),
	CastTerminating = forward("CastTerminating"),
	CanPierce = function(cast, result)
		local userData = cast.UserData
		return userData ~= nil
			and userData.PierceAll == true
			and result.Instance ~= userData.TerminalWall
	end,
	OnStep = function(cast, _deltaTime)
		local userData = cast.UserData
		if not userData
			or typeof(userData.OnStepVelocity) ~= "Vector3"
			or userData.OnStepApplied
		then
			return
		end

		userData.OnStepApplied = true
		local trajectory = cast.StateInfo.Trajectory
		trajectory.Origin = cast.CFrame.Position
		trajectory.InitialVelocity = userData.OnStepVelocity
		trajectory.Acceleration = Vector3.zero
		trajectory.StartTime = cast.StateInfo.TotalRuntime
	end,
}
