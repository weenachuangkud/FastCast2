---
sidebar_position: 2
---

# FastCast2 Cheat Sheet

## Runtime lifecycle

```lua
-- Serial
FastCast2.Init("BulkMoveTo")

-- Or Parallel (choose one backend)
FastCast2.InitParallel(4, "BulkMoveTo")

-- Pause and resume Serial mode
FastCast2.Stop()
FastCast2.Init() -- Resumes Serial

-- Or, if Parallel mode was initialized:
FastCast2.Stop()
FastCast2.InitParallel(4) -- Resumes Parallel

-- To switch from one backend to the other:
FastCast2.DeInit()
FastCast2.InitParallel(4) -- Start Parallel after Serial
-- Or use FastCast2.Init() to start Serial after Parallel
```

Only one backend can be active at a time. Call `DeInit()` before switching between Serial and Parallel.

## Create a caster

```lua
local behavior = FastCast2.newBehavior()
local caster = FastCast2.new()

caster.Hit = function(cast, result, velocity, cosmeticBullet)
    print("Hit:", result.Instance)
end

caster.Pierced:Connect(function(cast, result, velocity, cosmeticBullet)
    print("Pierced:", result.Instance)
end)

caster:RaycastFire(origin, direction, 500, behavior)
caster:BlockcastFire(origin, Vector3.new(2, 2, 2), direction, 500, behavior)
caster:SpherecastFire(origin, 2, direction, 500, behavior)
```

Call `FastCast2.Init()` for Serial or `FastCast2.InitParallel(workerCount)` for Parallel before creating casters.

## FastCastBehavior

```lua
local behavior = FastCast2.newBehavior()

behavior.RaycastParams = RaycastParams.new()
behavior.MaxDistance = 1000
behavior.MaxLifetime = 5
behavior.MaxPiercesPerStep = 2
behavior.Acceleration = Vector3.new(0, -workspace.Gravity, 0)
behavior.HighFidelityBehavior = FastCast2.HighFidelityBehavior.Automatic
behavior.HighFidelitySegmentSize = 0.5
behavior.CosmeticBulletTemplate = projectileTemplate
behavior.CosmeticBulletContainer = workspace.Projectiles
behavior.AutoIgnoreContainer = true
behavior.VisualizeCasts = false
```

Parallel-only event configuration:

```lua
behavior.FastCastEventsConfig.UseOnStep = true
behavior.FastCastEventsModuleConfig.UseOnStep = true
```

The first enables the main-thread caster `OnStep` signal. The second enables the worker-side `OnStep` callback in a FastCastEventsModule.

## ActiveCast

Trajectory values are plain writable properties:

```lua
local position = cast.Position
local velocity = cast.Velocity
local acceleration = cast.Acceleration

cast.Position = newPosition
cast.Velocity = newVelocity
cast.Acceleration = newAcceleration

FastCast2.PauseCast(cast)
FastCast2.ResumeCast(cast)
FastCast2.TerminateCast(cast)
```

Parallel direct-property changes are synchronized to the owning Actor automatically. Serial Fire methods return the active cast; parallel casts are exposed through caster events such as `CastFire`.

## Movement modes

```lua
FastCast2.SetMovementModeEnabled(true, "BulkMoveTo")
FastCast2.SetMovementModeEnabled(true, "Motor6D")
```

Movement mode applies to the active shared runtime.
