# Roblox Troll Hug Tower (v3.0)

Cross-platform (**Computer**, **Mobile**, and **Gamepad**) script hub engineered from scratch for **TROLL Hug Tower** (*Hugging The Trolling Tower* / *Jail Hug Tower*), supporting **R6** and **R15** avatars. Runs in both **Roblox Executors (`loadstring`)** and **Roblox Studio (`LocalScript`)**.

---

## Quick Loadstring (Executor)

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/reizure87-create/roblox-troll-tower-hug/main/TrollHugTower.lua"))()
```

*(Backup path [`src/Standalone/TrollTowerHug_Standalone.client.lua`](src/Standalone/TrollTowerHug_Standalone.client.lua) is synced identically with `TrollHugTower.lua`.)*

---

## Features (5-Tab Hub: `TROLL` / `MOVE` / `TOWER` / `VISUAL` / `MISC`)

### 1. `TROLL` (Core *TROLL Hug Tower* OP Tools)
- **Infinite-Range Target Lock:** `NEXT`, `NEAREST`, `TP TO`, and `VIEW` (Spectate) with live target distance banner.
- **Auto-Hug / Grab Aura:** Automatically triggers nearby player `ProximityPrompt`s (`<= 22` studs) and equips/activates `hug`/`grab`/`carry`/`slap`/`glove`/`troll`/`push` tools.
- **Instant Prompts:** Sets `HoldDuration = 0`, `RequiresLineOfSight = false`, and `MaxActivationDistance >= 25` on all current & newly spawned prompts (restores originals when toggled off).
- **Auto-Escape (Anti-Grab):** Detects welds/constraints or `PlatformStand`/`Sit` grabs and breaks free using jump/velocity burst + `Escape` prompt/GUI activation.
- **Attach / Hug Cling (5 Modes):** `Front`, `Back`, `HeadRide`, `Orbit` (adjustable `Orbit Speed`), and `UpsideDown` — works at any range by snapping onto the locked target with R6/R15 procedural `Motor6D.Transform` override in `PreSimulation`.
- **Fling Target / Walk Fling / Fling All:** Velocity-predicted sweep fling with safe ledge snap-back, smooth `PreSimulation`/`PostSimulation` Walk Fling touch aura, and full-server Fling All loop.
- **Void Edge Drop:** Drops held targets near the abyss/edge, activates throw/drop prompts/tools, and snaps you right back to safety.

### 2. `MOVE` (PC + Mobile Flight & Obby Survival)
- **3D Camera Fly:** Built on Context7 `LinearVelocity` + `AlignOrientation` using `Humanoid.MoveDirection` (works identically with PC `WASD` + `Space`/`Ctrl` and Mobile thumbstick + floating `▲`/`▼` touch buttons).
- **WalkSpeed & JumpPower Lock:** Enforced in `PreSimulation`; handles both `Humanoid.UseJumpPower = true` and `false` (`JumpHeight`).
- **Infinite Jump**, **NoClip** (clean restore), **Auto Void-Save** (grounded ledge snap-back), and **Air Freeze** (anti-push anchor).

### 3. `TOWER` (Smart Map Scanner & Teleports)
- **Workspace Tower Scanner:** Automatically indexes Win/Top pads, ascending Checkpoints, and Collectibles/Gear giver pads (`RESCAN MAP`).
- **TP to Top**, **Auto-Win / Auto-Climb** (configurable delay), **Prev / Next / Touch All Checkpoints**, **Grab All Collectibles / Gear Pads**, and **3 Custom Waypoints**.

### 4. `VISUAL` & `MISC`
- **Player ESP** (`Highlight` + `BillboardGui` with Name, Distance, and `▲/▼` height delta), **X-Ray Tower Walls**, **Fullbright**, and **Camera FOV** (`70–120`).
- **Anti-Lava / Anti-Killbricks** (`CanTouch = false` with full restore), **Anti-AFK** (`VirtualUser`), **Character Spin**, **Rejoin Server** (`TeleportToPlaceInstance`), and **Unload Hub** (`_G.TrollHugTowerV3_Unload`).

---

## Controls
- **PC:** Drag the `HUG` pill or press `RightShift` / `K` to toggle the hub; `T` cycles Hug Mode; `WASD` + `Space` / `Ctrl` while Flying.
- **Mobile:** Tap/drag the floating `HUG` toggle pill; drag header inside safe screen bounds; use the Mobile thumbstick + floating `▲`/`▼` touch buttons while Flying.

---

## Studio / Rojo Option
This repo also keeps the original 3-file Studio Server+Client system under `src/Shared`, `src/Server`, and `src/Client` (mapped by `default.project.json`) if you are building your own Troll Tower place in Roblox Studio.
