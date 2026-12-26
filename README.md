<div style={{ textAlign: "center", marginBottom: 32 }}>
  <img
    src="https://github.com/user-attachments/assets/b4697a13-5701-491b-8e8e-7c12696baceb"
    alt="FastCast2 Cover"
    style={{
      width: "100%",
      maxHeight: "360px",
      objectFit: "contain"
    }}
  />
</div>

<div align="center">

Unofficial continuation of FastCast for Roblox

**A Community-Maintained Continuation of [FastCast](https://etithespir.it/FastCastAPIDocs/)**

</div>

<div align="center">

![GitHub release](https://img.shields.io/github/v/release/weenachuangkud/FastCast2?style=for-the-badge)
[![DevForum](https://img.shields.io/badge/discuss-DevForum-orange?style=for-the-badge&logo=roblox)](https://devforum.roblox.com/t/fastcast2-an-improved-version-of-fastcast-with-parallel-scripting-more-extensions-and-statically-typed/4093890)

[English](https://github.com/weenachuangkud/FastCast2/blob/main/README.md) |
[ภาษาไทย](https://github.com/weenachuangkud/FastCast2/blob/main/README.th.md)

</div>


<br />

**FastCast2** It's a **Roblox projectile library**, designed to simulate **thousands** of projectiles without relying on physics replication. <br />
Because FastCast is no longer actively maintained by [EtiTheSpirit](https://github.com/EtiTheSpirit), this repository continues the project with updates and adaptations.

FastCast2 includes both serial and parallel simulation backends. Select the backend once when initializing the shared runtime.

---

# Features

- Highly customizable
- Versatile projectile library
- Parallel luau support
- Easy to use and integrate
- Raycast and Blockcast, Spherecast support
- BulkMoveTo/Motor6D support
- Built-in castVisualization
- Built-in HighFidelitySegment control
- Flexible, extensible
- High Performance

FastCast2 is an open-source project, and contributions from the community are welcome — see [Contributing](#contributing) below.

---
## Installation guide


### 1. Model file (.rbxm)
 
1. Go to [Releases](https://github.com/weenachuangkud/FastCast2/releases) and download the `.rbxm` file from the latest release.
2. Open Roblox Studio and open any project.
3. Go to **File → Import Roblox Model** and import the `.rbxm` file.
4. After importing, **FastCast2** will appear in your Workspace.
5. Drag **FastCast2** into **ReplicatedStorage**.
6. Done — you're ready to use FastCast2.

### 2. Install with [Wally](https://wally.run/)
 
1. Make sure you have [Wally installed](https://wally.run/install).
2. Run `wally init` if you haven't already.
3. Add FastCast2 under `[dependencies]` in your `wally.toml`:
```toml
   FastCast2 = "weenachuangkud/fastcast2@0.1.4"
```
 
4. Run `wally install` and you're ready to use it.
> **Note:** This does not include a Rojo setup, you'll need your own `default.project.json` to sync `Packages` into your place.

---

### Runtime trajectory control

Fire methods return the active cast so you can adjust its trajectory while it is flying:

```lua
local cast = caster:RaycastFire(origin, direction, speed, behavior)

-- Read the current trajectory.
local position = cast.Position
local velocity = cast.Velocity
local acceleration = cast.Acceleration

-- Change the trajectory during flight.
cast.Velocity = newVelocity
cast.Acceleration = newAcceleration
cast.Position += Vector3.new(0, 10, 0)
```

Direct property changes are detected on the next simulation update. The cast's current simulation runtime and distance already covered are preserved. This is useful for guided or homing projectiles.

## Runtime lifecycle

`FastCast2.Init(movementMode?)` initializes the shared runtime on the first call and starts simulation. The optional `movementMode` is `"BulkMoveTo"` or `"Motor6D"`; if omitted, the default movement mode is used. **Call `Init` with dot syntax**, not colon syntax, because it is a module-level function.

Calling `Init()` again while running is safe. After `Stop()`, calling `Init()` resumes simulation without recreating the shared runtime. Passing a movement mode to `Init(movementMode)` on an already initialized runtime enables that mode.

```lua
FastCast2.Init("BulkMoveTo") -- Initialize with a movement mode
FastCast2.Stop()             -- Stop simulation updates
FastCast2.Init()             -- Resume the existing runtime
-- Or switch modes on an initialized runtime:
FastCast2.Init("Motor6D")
```

`Stop()` disconnects the simulation update loop. It does not destroy active casts or reset the shared runtime; existing casts resume when simulation starts again. Parallel mode retains its worker pool as well.

If you change `Config.SimulationMode` while stopped, the next `Init()` starts the simulation using the updated mode. Configure simulation settings before resuming. You can also change the movement mode directly on an initialized runtime with `FastCast2.SetMovementModeEnabled(true, mode)`. This setter uses dot syntax and expects both `enabled` and `mode`.

### Parallel mode

Use `InitParallel` to run casts on Actor workers. The worker scripts are cloned into the appropriate script container automatically.

```lua
local FastCast2 = require(ReplicatedStorage.FastCast2)

FastCast2.InitParallel(4, "BulkMoveTo")

local behavior = FastCast2.newBehavior()
local caster = FastCast2.new()

caster.Hit = function(cast, result, velocity, cosmetic)
	print("Hit:", result.Instance)
end

caster:RaycastFire(origin, direction, speed, behavior)

-- Stop simulation but keep the worker pool:
FastCast2.Stop()
FastCast2.InitParallel(4)

-- Release the worker pool:
FastCast2.DeInit()
```

The first argument to `InitParallel()` is the number of workers. Parallel mode supports Raycast, Blockcast, and Spherecast. It also supports `FastCastEventsModule` callbacks on workers, `BulkMoveTo`, and Motor6D movement.

Call `FastCast2.new()` after `FastCast2.InitParallel()` to create a parallel caster. Call `FastCast2.newBehavior()` to create its behavior. FastCast2 selects the correct behavior for the active mode.

Only one mode can run at a time. Destroy all casters and call `FastCast2.DeInit()` before switching between `FastCast2.Init()` and `FastCast2.InitParallel()`.

You can change a parallel cast's `Position`, `Velocity`, and `Acceleration` directly. FastCast2 sends these changes to the worker automatically.

Parallel event callbacks receive a copy of the cast data. The copy updates when the next event fires.

## Quick start
 
Shooting projectiles from your head (Serial mode, simpler, runs on the main thread):
 
```lua
-- Services
local Rep = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
 
-- Requires
local FastCast2 = require(Rep:WaitForChild("FastCast2"))
 
-- CONSTANTS
local SPEED = 500
local FIRE_COOLDOWN = 0.05
 
-- Variables
local player = Players.LocalPlayer
local character = player.Character or player.CharacterAdded:Wait()
local Head = character:WaitForChild("Head")
local Mouse = player:GetMouse()
 
local ProjectileContainer = workspace:WaitForChild("Projectiles")
local ProjectileTemplate = Rep:WaitForChild("Projectile")

local IsCooldown = false
 
-- CastParams
local CastParams = RaycastParams.new()
CastParams.FilterDescendantsInstances = {character}
CastParams.FilterType = Enum.RaycastFilterType.Exclude
CastParams.IgnoreWater = true
 
-- Behavior (FastCastBehavior)
local behavior = FastCast2.newBehavior()
behavior.MaxDistance = 1000
behavior.RaycastParams = CastParams
behavior.HighFidelityBehavior = FastCast2.HighFidelityBehavior.Default
behavior.HighFidelitySegmentSize = 1
behavior.Acceleration = Vector3.new(0, -workspace.Gravity/2.3, 0)
behavior.CosmeticBulletContainer = ProjectileContainer
behavior.CosmeticBulletTemplate = ProjectileTemplate
 
local Caster = FastCast2.new()
FastCast2.Init("BulkMoveTo") -- movementMode
 
-- Events (can be set before Init)
Caster.Hit = function(cast, result, velocity, bullet)
	print("Hit:", result.Instance.Name)
end

-- Clean up cosmetics whether the cast hits or reaches MaxDistance.
Caster.CastTerminating = function(cast)
	local obj = cast.RayInfo.CosmeticBulletObject
	if obj and obj.Parent then
		obj:Destroy()
	end
end
 
-- Fire
local function fire()
	local origin = Head.Position
	local direction = (Mouse.Hit.Position - origin).Unit
	Caster:RaycastFire(origin, direction, SPEED, behavior)
end

Caster.CastFire = function(cast)
	print("Cast created:", cast)
end

-- Input
UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then return end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		if IsCooldown then return end
		IsCooldown = true
		task.delay(FIRE_COOLDOWN, function()
			fire()
			IsCooldown = false
		end)
	end
end)
```

### Blockcast & Spherecast
 
Swap `RaycastFire` for `BlockcastFire` or `SpherecastFire` to change the cast type:
 
```lua
-- Blockcast: pass a Vector3 size after origin
Caster:BlockcastFire(origin, Vector3.new(2, 4, 2), direction, SPEED, behavior)
 
-- Spherecast: pass a number radius after origin
Caster:SpherecastFire(origin, 3, direction, SPEED, behavior)
```

### Cosmetic bullets

FastCast2 no longer includes a built-in ObjectCache. Manage cosmetic bullet instances yourself and provide them through `behavior.CosmeticBulletTemplate` and `behavior.CosmeticBulletContainer`.

FastCast2 also does not automatically destroy or return cosmetic bullets when a cast terminates, so the caller controls their lifecycle.

### Motor6D movement mode

Motor6D mode uses `Motor6D.Transform` for more performance instead of `BulkMoveTo`:

```lua
local Caster = FastCast2.new()
FastCast2.Init("Motor6D") -- movementMode = "Motor6D"
```

All active casts automatically get a Motor6D connection on registration and disconnection on cleanup.
You can switch modes at runtime:

```lua
FastCast2.SetMovementModeEnabled(true, "Motor6D")   -- enable Motor6D for the shared runtime
FastCast2.SetMovementModeEnabled(true, "BulkMoveTo") -- switch back
```

### Simulation configuration

Simulation behavior can be configured in `src/Config.luau`:

```lua
Config.SimulationMode = "PerFrame" -- or "Fixed"
Config.FixedSimulationFrequency = Enum.StepFrequency.Hz60
Config.CosmeticUpdateInterval = 3
```

`PerFrame` uses `PreSimulation` on the client and `Heartbeat` on the server. `Fixed` uses `RunService:BindToSimulation()` at the configured step frequency. `CosmeticUpdateInterval` controls how often cosmetic bullet movement is applied; hit detection still runs every simulation step.

### Per-step cast control

Connect to `OnStep` to run a synchronous callback before each active cast's movement is simulated:

```lua
caster.OnStep = function(cast, deltaTime)
    -- Adjust the cast before the next movement step.
    local velocity = cast.Velocity
    cast.Velocity = newVelocity
    -- Use cast.UserData for per-projectile state, e.g. a homing target.
end
```

`OnStep` runs once per active cast per simulation update when it has listeners. Use it for homing, steering, or other custom trajectory logic. `LengthChanged` remains a movement notification intended for cosmetic updates and trails.



### Cast lifetime

Set `MaxLifetime` to automatically terminate a cast after a maximum amount of simulation time. It is optional; `nil` means the cast has no lifetime limit. A value of `0` terminates the cast at the first simulation update, after the normal cast-fire event.

```lua
local behavior = FastCast2.newBehavior()
behavior.MaxLifetime = 5 -- seconds of simulation time

local cast = caster:RaycastFire(origin, direction, velocity, behavior)
```

Lifetime advances only while the cast is simulating, so it pauses with `PauseCast` and continues after `ResumeCast`. Expiration is checked at the simulation update boundary before `OnStep` and movement, including for High Fidelity casts. The normal termination event and cleanup path is used.


### Pause and resume casts

Pause an active cast without changing its current position, velocity, acceleration, or simulation runtime. While paused, it does not raycast or fire `OnStep` / `LengthChanged`. Resume continues from the same simulation time, without catching up for the time spent paused.

```lua
FastCast2.PauseCast(cast)

-- Later:
FastCast2.ResumeCast(cast)

-- A paused cast can still be terminated.
FastCast2.TerminateCast(cast)
```

Calling `PauseCast` or `ResumeCast` repeatedly is safe. Resuming a terminated cast has no effect. If a cast is paused inside `OnStep`, that simulation step is skipped as well.


### Cast manipulation

Read and modify an active cast through its properties:

```lua
-- Read state
local pos = cast.Position
local vel = cast.Velocity
local accel = cast.Acceleration

-- Modify state (trajectory is updated on the next simulation update)
cast.Position = Vector3.new(0, 50, 0)
cast.Velocity = Vector3.new(0, 100, 0)
cast.Acceleration = Vector3.new(0, -workspace.Gravity, 0)

-- Relative changes
cast.Position += Vector3.new(0, 10, 0)
cast.Velocity += Vector3.new(0, 20, 0)
cast.Acceleration += Vector3.new(0, -50, 0)

-- Terminate a cast early (fires CastTerminating and cleans up)
FastCast2.TerminateCast(cast)
```


### -> Get started with the [FastCast2 documentation](https://weenachuangkud.github.io/FastCast2/docs/api-reference)

---
 
## Contributing
 
FastCast2 is community-driven, and contributions of all kinds are welcome, code, documentation, bug reports, examples, or ideas.
 
1. Found a bug or have an idea? Open an [Issue](https://github.com/weenachuangkud/FastCast2/issues) first.
2. Want to submit code or docs? Fork the repo, branch off `main`, make your changes, and open a Pull Request.
See [`CONTRIBUTING.md`](CONTRIBUTING.md) for the full guide and [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md) for community expectations.

<br>


## Benchmarks

FastCast2 includes repeatable client and server benchmarks for raycasts, blockcasts, and spherecasts, measuring creation/cleanup throughput and simulation frame-time percentiles for the serial implementation. See the [benchmark guide](benchmarks/README.md) for controls and the ready-to-sync Rojo project.

## Tests

The automated suite runs the functional tests and the three-case benchmark matrix inside Roblox Studio, prints a Markdown results table, and uploads the report to [paste.shellworks.dev](https://paste.shellworks.dev). Run it with `npm test` (or `lune run tests/run.luau`). See the [test guide](tests/README.md) for prerequisites and flags.


---

# People behind FastCast2(Contributors)
- [CK06](https://github.com/weenachuangkud): Main developer, Maintainer, Graphic designer
- [Naymmmm](https://github.com/Naymmmm): Maintainer
- [EtiTheSpirit](https://github.com/EtiTheSpirit): Original developer
- [Per2iako](https://github.com/Per2iako): Maintainer

# Special Thanks

### Special thanks to the following people from the [the Suphi Kaner Discord Server](https://youtube.com/@5uphi?si=gWWZ6RNqaEYx26az):

- @avibah — For helping me create VMDispatcher
- @ace9b472eeec4f53ba9e8d91bo87c636 — For advice, feedback, and ideas
- @23sinek345 — For code reviews, benchmark discussions, and improvement suggestions

And thanks to everyone else in the server who helped along the way.

More broadly, this community feedback has played a significant role in FastCast2's existence and development. Many ideas, discussions, and sources of motivation came from conversations within the Suphi Kaner Discord server. FastCast2 would not exist today without the contributions, feedback, and support of this community.

### Special thanks to the following people from [The Revolutionary Computer Union](https://www.roblox.com/communities/336090209/TRCU-The-Revolutionary-Computer-Union#!/about), [The Glorious Robot Army](https://www.roblox.com/communities/35956498/TRCU-The-Glorious-Robot-Army#!/about):

- [nerd0ne](https://github.com/nerd0ne) — Pointing out a broken Wally setup
- [90gq31](https://computerunion.miraheze.org/90gq31) — Giving me the opportunity to be part of the community
