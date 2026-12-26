---
sidebar_position: 2
---

# FastCast2 Cheat Sheet

## Runtime lifecycle

Choose one backend when initializing the runtime:

```lua
-- Initialize the Serial backend
FastCast2.Init("BulkMoveTo")

-- Initialize the Parallel backend instead
FastCast2.InitParallel(4, "BulkMoveTo")
```

To pause and resume the Serial backend, use:

```lua
FastCast2.Stop()
FastCast2.Init() -- Resume the Serial backend
```

To pause and resume the Parallel backend, use:

```lua
FastCast2.Stop()
FastCast2.InitParallel(4) -- Resume the Parallel backend
```

To switch from the Serial backend to the Parallel backend, use:

```lua
FastCast2.DeInit() -- Shut down the Serial backend
FastCast2.InitParallel(4) -- Initialize the Parallel backend
```

To switch from the Parallel backend to the Serial backend, use:

```lua
FastCast2.DeInit() -- Shut down the Parallel backend
FastCast2.Init() -- Initialize the Serial backend
```

Only one backend can be active at a time. Call `DeInit()` before switching between backends.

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

Call `FastCast2.Init()` for the Serial backend or `FastCast2.InitParallel(workerCount)` for the Parallel backend before creating casters or else it wont works.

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

### Event configuration (Parallel)

Parallel mode has two event delivery paths. Configure each path independently on the behavior.

`FastCastEventsConfig` controls events delivered to the caster on the main thread:

```lua
behavior.FastCastEventsConfig = {
    UseLengthChanged = true,
    UseHit = true,
    UsePierced = true,
    UseCastTerminating = true,
    UseCanPierce = true,
    UseCastFire = true,
    UseOnStep = true,
}
```

`FastCastEventsModuleConfig` controls callbacks executed inside the worker Actor through your `FastCastEventsModule`:

```lua
behavior.FastCastEventsModuleConfig = {
    UseLengthChanged = true,
    UseHit = true,
    UsePierced = true,
    UseCastTerminating = true,
    UseCanPierce = true,
    UseCastFire = true,
    UseOnStep = true,
}
```

These flags are per-event opt-ins; `OnStep` is only one of the available events. They correspond to:

- `UseLengthChanged` — projectile movement/length update.
- `UseHit` — a cast hits and does not pierce.
- `UsePierced` — a cast pierces an instance.
- `UseCastTerminating` — a cast is about to terminate.
- `UseCanPierce` — the callback that decides whether a hit can be pierced.
- `UseCastFire` — a cast is initially fired.
- `UseOnStep` — called before the cast's movement is simulated for that step.

The first configuration routes events to the main-thread caster signals/callbacks. The second routes them to worker-side functions in the FastCastEventsModule. Enable only the events your game needs.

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
