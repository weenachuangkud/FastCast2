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

การพัฒนาต่อแบบไม่เป็นทางการของ FastCast Roblox

**เวอร์ชันต่อยอดจาก [FastCast](https://etithespir.it/FastCastAPIDocs/)** ที่เพิ่ม extension และ static typing โดยเน้นการจำลองแบบ Serial <br /> ไลบรารีสำหรับทำ **projectile สมัยใหม่ที่ทรงพลัง**

</div>

<div align="center">

![GitHub release](https://img.shields.io/github/v/release/weenachuangkud/FastCast2?style=for-the-badge)
[![DevForum](https://img.shields.io/badge/discuss-DevForum-orange?style=for-the-badge&logo=roblox)](https://devforum.roblox.com/t/fastcast2-an-improved-version-of-fastcast-with-parallel-scripting-more-extensions-and-statically-typed/4093890)

[English](https://github.com/weenachuangkud/FastCast2/blob/main/README.md) |
[ภาษาไทย](https://github.com/weenachuangkud/FastCast2/blob/main/README.th.md)

</div>


<br />

**FastCast2** เป็น **ไลบรารี projectile สำหรับ Roblox** ที่ออกแบบมาเพื่อจำลอง projectile ได้เป็น **หลักพัน** โดยไม่ต้องพึ่งการ replicate physics <br />
เนื่องจาก FastCast ไม่ได้รับการดูแลอย่างต่อเนื่องจาก [EtiTheSpirit](https://github.com/EtiTheSpirit) แล้ว repo นี้จึงสานต่อโปรเจกต์นี้ด้วยการอัปเดตและปรับปรุงต่างๆ

FastCast2 รวมระบบจำลองทั้งแบบ Serial และ Parallel ไว้ใน repo เดียวกัน โดยเลือกโหมดตอนเริ่มต้น runtime

---

# ข้อดีของการใช้ FastCast2

- ปรับแต่งได้หลากหลาย
- ไลบรารี projectile ที่ยืดหยุ่น
- จำลอง projectile แบบ Serial บน main thread
- จำลอง projectile แบบ Parallel ผ่าน Actor workers
- ใช้งานง่าย ผสานเข้ากับโปรเจกต์ได้สะดวก
- รองรับ Raycast, Blockcast และ Spherecast
- รองรับ BulkMoveTo/Motor6D
- มี castVisualization ในตัว
- มีระบบควบคุม HighFidelitySegment ในตัว
- ออกแบบมาให้ยืดหยุ่นและต่อยอดได้ง่าย
- ช่วยเพิ่มประสิทธิภาพในการพัฒนา
- ประสิทธิภาพสูง
- ใช้งานได้ฟรีทั้งหมด

FastCast2 เป็นโปรเจกต์ open-source และยินดีรับ contribution จากคอมมูนิตี้ <br />
อ่านเพิ่มเติมได้ที่ [FastCast2 devforum](https://devforum.roblox.com/t/fastcast2-an-improved-version-of-fastcast-with-parallel-scripting-more-extensions-and-statically-typed/4093890)

---
# วิธีติดตั้ง

1. ไปที่ [Releases](https://github.com/weenachuangkud/FastCast2/releases) แล้วติดตั้งไฟล์ `.rbxm` จาก release ล่าสุด
2. เปิด Roblox Studio และเปิดโปรเจกต์ของคุณ
3. ไปที่ **File → Import Roblox Model** แล้ว import ไฟล์ `.rbxm`
4. หลังจาก import แล้ว **FastCast2** จะปรากฏใน Workspace ของคุณ
5. ลาก **FastCast2** ไปไว้ใน **ReplicatedStorage**
6. สร้าง Part ขึ้นมาแล้วตั้งค่า:
   - Size เป็น `1, 1, 1`
   - `CanTouch` = false  
   - `CanCollide` = false  
   - `CanQuery` = false  
7. เสร็จแล้ว — พร้อมใช้งาน FastCast2

---

## ติดตั้งด้วย [Wally](https://wally.run/)

1. ตรวจสอบว่าติดตั้ง Wally แล้ว: https://wally.run/install
2. หลังติดตั้ง Wally เรียบร้อย ให้รัน `wally init`
3. จากนั้นในไฟล์ `wally.toml` ใต้หัวข้อ `[dependencies]` ให้คัดลอกและวาง `FastCast2 = "weenachuangkud/fastcast2@0.1.4"`
4. รัน `wally install` แล้วก็พร้อมใช้งานได้เลย

หมายเหตุ: ขั้นตอนนี้ไม่รวมการตั้งค่า rojo

---

## การใช้งาน Parallel mode

เรียก `InitParallel` เพื่อจำลอง projectile ผ่าน Actor workers โดยระบบจะสร้าง worker scripts ให้อัตโนมัติ

```lua
local FastCast2 = require(ReplicatedStorage.FastCast2)

FastCast2.InitParallel(4, "BulkMoveTo")

local behavior = FastCast2.newBehavior()
local caster = FastCast2.new()

caster.Hit = function(cast, result)
	print("Hit:", result.Instance)
end

caster:RaycastFire(origin, direction, speed, behavior)

FastCast2.Stop()   -- หยุด simulation แต่เก็บ worker pool ไว้
FastCast2.InitParallel(4) -- เริ่มทำงานต่อ
FastCast2.DeInit() -- ปิดและทำลาย worker pool
```

กำหนดจำนวน worker เป็น argument แรก และสามารถใช้ Raycast, Blockcast, Spherecast, FastCastEventsModule, BulkMoveTo และ Motor6D ได้

เลือกใช้งานได้ครั้งละหนึ่ง backend เท่านั้น ควร Destroy caster เดิมและเรียก `DeInit()` ก่อนเปลี่ยนระหว่าง Serial และ Parallel Direct property ของ cast ได้แก่ `Position`, `Velocity` และ `Acceleration` จะถูก sync ไปยัง worker อัตโนมัติ โดย cast ที่ได้รับจาก event ใน Parallel เป็น snapshot ซึ่งจะอัปเดตเมื่อมี event ถัดไป

---

# ตัวอย่างโค้ด

การยิง projectile จากหัวตัวละคร (โหมด Serial - ใช้งานง่าย รันบน main thread):

```lua
-- Services
local Rep = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

-- Requires
local FastCast2 = require(Rep:WaitForChild("FastCast2"))

-- CONSTANTS
local SPEED = 500

-- Variables
local player = Players.LocalPlayer
local character = player.Character or player.CharacterAdded:Wait()
local Head = character:WaitForChild("Head")
local Mouse = player:GetMouse()

local ProjectileContainer = workspace:WaitForChild("Projectiles")
local ProjectileTemplate = Rep:WaitForChild("Projectile")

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


-- Serial Caster (รันบน main thread ใช้งานง่ายกว่า)
local Caster = FastCast2.new()
FastCast2.Init("BulkMoveTo") -- movementMode

-- Events (ตั้งค่าได้ก่อน Init)
Caster.Hit = function(cast, result, velocity, bullet)
	print("Hit: " .. result.Instance.Name)
end

-- Fire
local function fire()
	local origin = Head.Position
	local direction = (Mouse.Hit.Position - origin).Unit
	Caster:RaycastFire(origin, direction, SPEED, behavior)
end

-- Input
game:GetService("UserInputService").InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then return end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		fire()
	end
end)
```

### Blockcast & Spherecast

เปลี่ยนจาก `RaycastFire` เป็น `BlockcastFire` หรือ `SpherecastFire` เพื่อเปลี่ยนรูปแบบการ cast:

```lua
-- Blockcast: ส่งค่า Vector3 size ต่อจาก origin
Caster:BlockcastFire(origin, Vector3.new(2, 4, 2), direction, SPEED, behavior)

-- Spherecast: ส่งค่า radius (number) ต่อจาก origin
Caster:SpherecastFire(origin, 3, direction, SPEED, behavior)
```

### Cosmetic bullet

FastCast2 ไม่มี ObjectCache ในตัวแล้ว คุณสามารถจัดการ cosmetic bullet ด้วยระบบของคุณเอง และกำหนดผ่าน `behavior.CosmeticBulletTemplate` กับ `behavior.CosmeticBulletContainer` ได้

FastCast2 จะไม่ลบหรือคืน cosmetic bullet ให้อัตโนมัติเมื่อ cast จบ ทำให้คุณควบคุม lifecycle ของ projectile visual ได้เอง

### โหมดการเคลื่อนที่แบบ Motor6D

โหมด Motor6D ใช้ `Motor6D.Transform` เพื่อประสิทธิภาพที่ดีกว่าแทนการใช้ `BulkMoveTo`:

```lua
local Caster = FastCast2.new()
FastCast2.Init("Motor6D") -- movementMode = "Motor6D"
```

ทุก cast ที่ active จะได้รับการเชื่อมต่อ Motor6D โดยอัตโนมัติเมื่อลงทะเบียน และตัดการเชื่อมต่อเมื่อ cleanup
สามารถสลับโหมดได้ระหว่าง runtime:

```lua
FastCast2.SetMovementModeEnabled(true, "Motor6D")   -- เปิดใช้งาน Motor6D สำหรับ runtime ที่ใช้ร่วมกัน
FastCast2.SetMovementModeEnabled(true, "BulkMoveTo") -- สลับกลับไปใช้ BulkMoveTo
```

### การตั้งค่าการจำลอง

สามารถตั้งค่ารูปแบบการจำลองได้ที่ `src/Config.luau`:

```lua
Config.SimulationMode = "PerFrame" -- หรือ "Fixed"
Config.FixedSimulationFrequency = Enum.StepFrequency.Hz60
Config.CosmeticUpdateInterval = 3
```

`PerFrame` ใช้ `PreSimulation` บน client และ `Heartbeat` บน server ส่วน `Fixed` ใช้ `RunService:BindToSimulation()` ตามความถี่ที่กำหนด `CosmeticUpdateInterval` กำหนดว่าจะอัปเดตการเคลื่อนที่ของ cosmetic bullet ทุกกี่ simulation frames โดยการตรวจจับการชนยังทำงานทุก simulation step

### การจัดการ Cast

สามารถอ่านและแก้ไข cast ที่กำลังทำงานอยู่ผ่าน property ของ cast ได้โดยตรง:

```lua
-- อ่านค่าสถานะ
local pos = cast.Position
local vel = cast.Velocity
local accel = cast.Acceleration

-- แก้ไขสถานะ (trajectory จะอัปเดตใน simulation update ถัดไป)
cast.Position = Vector3.new(0, 50, 0)
cast.Velocity = Vector3.new(0, 100, 0)
cast.Acceleration = Vector3.new(0, -workspace.Gravity, 0)

-- การเปลี่ยนแปลงแบบสัมพัทธ์
cast.Position += Vector3.new(0, 10, 0)
cast.Velocity += Vector3.new(0, 20, 0)
cast.Acceleration += Vector3.new(0, -50, 0)

-- ยกเลิก cast ก่อนเวลา (จะยิง event CastTerminating และ cleanup ให้)
FastCast2.TerminateCast(cast)
```


### -> เริ่มต้นใช้งานได้ที่ [เอกสาร FastCast2](https://weenachuangkud.github.io/FastCast2/docs/api-reference)

---

# ผู้อยู่เบื้องหลัง FastCast2 (Contributors)
- [CK06](https://github.com/weenachuangkud): นักพัฒนาหลัก, ผู้ดูแลโปรเจกต์, นักออกแบบกราฟิก
- [Naymmmm](https://github.com/Naymmmm): ผู้ดูแลโปรเจกต์ (ไม่ได้ใช้งานแล้ว)
- [EtiTheSpirit](https://github.com/EtiTheSpirit): ผู้พัฒนาต้นฉบับ
- [Per2iako](https://github.com/Per2iako): ผู้ดูแลโปรเจกต์

# ขอบคุณเป็นพิเศษ

### ขอบคุณเป็นพิเศษแก่ผู้คนต่อไปนี้จาก [เซิร์ฟเวอร์ Discord ของ Suphi Kaner](https://youtube.com/@5uphi?si=gWWZ6RNqaEYx26az):

- @avibah — ที่ช่วยสร้าง VMDispatcher
- @ace9b472eeec4f53ba9e8d91bo87c636 — สำหรับคำแนะนำ ฟีดแบ็ก และไอเดียต่างๆ
- @23sinek345 — สำหรับการรีวิวโค้ด การพูดคุยเรื่อง benchmark และข้อเสนอแนะในการปรับปรุง

และขอบคุณทุกคนในเซิร์ฟเวอร์ที่ช่วยเหลือกันมาตลอด

โดยรวมแล้ว ฟีดแบ็กจากคอมมูนิตี้มีส่วนสำคัญอย่างมากต่อการมีอยู่และพัฒนาการของ FastCast2 ไอเดีย บทสนทนา และแรงบันดาลใจหลายอย่างมาจากการพูดคุยกันในเซิร์ฟเวอร์ Discord ของ Suphi Kaner FastCast2 คงไม่มีวันนี้ได้เลยหากไม่ได้รับการสนับสนุน ฟีดแบ็ก และความช่วยเหลือจากคอมมูนิตี้นี้

### ขอบคุณเป็นพิเศษแก่ผู้คนต่อไปนี้จาก [The Revolutionary Computer Union](https://www.roblox.com/communities/336090209/TRCU-The-Revolutionary-Computer-Union#!/about):
- [@nerd0ne](https://github.com/nerd0ne) — ที่ชี้ให้เห็นปัญหา Wally setup
