# Roblox Troll Tower Hug (v2.0)

Cross-platform (**Computer**, **Mobile**, and **Gamepad**) Luau hug, carry, and troll-action system built for Roblox Troll Tower / Obby games. Supports both **R6** and **R15** rigs (including scaled Rthro avatars), players, and test NPCs.

---

## Project Structure

```text
roblox-troll-tower-hug/
├── default.project.json                        # Rojo 7 project (Server+Client v2.0 only)
├── .gitignore
├── README.md
└── src/
    ├── Shared/
    │   └── HugConfig.lua                       # ReplicatedStorage.HugConfig (ModuleScript)
    ├── Server/
    │   └── HugServer.server.lua                # ServerScriptService.HugServer (Script)
    ├── Client/
    │   └── HugController.client.lua            # StarterPlayerScripts.HugController (LocalScript)
    └── Standalone/
        └── TrollTowerHug_Standalone.client.lua # Single-file drop-in LocalScript (excluded from Rojo)
```

> **Important:** `default.project.json` intentionally maps **only** the Server+Client architecture (`HugConfig`, `HugServer`, `HugController`) and excludes `src/Standalone/TrollTowerHug_Standalone.client.lua` so Rojo never double-loads both client controllers simultaneously.

---

## Features Comparison: Server+Client v2.0 vs Standalone v2.0

| Feature | Server+Client v2.0 (`HugConfig` + `HugServer` + `HugController`) | Standalone v2.0 (`TrollTowerHug_Standalone.client.lua`) |
| :--- | :--- | :--- |
| **Setup Footprint** | 3 scripts (`ReplicatedStorage`, `ServerScriptService`, `StarterPlayerScripts`) | 1 single `LocalScript` (zero dependencies) |
| **Attachment Physics** | Server-authoritative `Weld` (`C0`/`C1`) + `CollisionGroup` isolation (replicates cleanly to all clients) | Client-owned `CFrame` tracking (`PreSimulation`) replicated via character network ownership |
| **6 Hug / Carry Modes** | All 6 modes (`Front`, `Back`, `HeadRide`, `Orbit`, `UpsideDown`, **OP `Carry`**) | Client-tracked hug modes (`Front`, `Back`, `HeadRide`, `Orbit`, `UpsideDown`; no server-owned Carry weld) |
| **OP Troll Tower Actions** | Camera-Aimed **Mega Yeet**, **Suplex Slam Drop**, **Ledge Bait Swap**, **Auto Void-Save**, **Hug Shield** | **Spin Push / Collider Bump**, **Auto Void-Save**, client-side ledge trolling |
| **Procedural Arm Poses** | R6 & R15 (`Hug` & `Carry` poses) synced via replicated character attributes | Local R6 & R15 procedural arm poses |
| **Anti-Grief & Validation** | Server range, vertical delta, cycle/chain depth (`MaxChainDepth = 4`), max huggers (`3`), `SafeZone` tag, cooldowns, void-KO credit | Local range & alive checks |
| **Cross-Platform HUD & ESP** | Responsive PC / Mobile / Gamepad dock, collapsible HUD, Player List quick-select, distance/shield ESP, VFX & camera shake | Draggable & responsive PC / Mobile / Gamepad HUD, 3D tap/click target lock, Highlight indicator |
| **NPC Test Rig Support** | Players + Workspace NPC rigs (`HuggableNPC` CollectionService tag & top-level rigs) | Players + top-level Workspace NPC rigs |
| **Recommended For** | Production Troll Tower games & full multiplayer replication | Instant drop-in testing or single-LocalScript sandboxes |

---

## Hug & Carry Modes (6 Modes)

Cycle modes at any time using **T** (PC), **MODE** button (Mobile), or **ButtonY** (Gamepad). All offsets auto-scale for R15/Rthro `BodyHeightScale` and `BodyDepthScale` values.

| # | Mode | Behavior |
| :-: | :--- | :--- |
| 1 | **`Front`** | Classic face-to-face front hug locked tightly to the target's torso (`-1.15` studs forward). |
| 2 | **`Back`** | Piggyback / backpack cling behind the target (`+1.1` studs back, `+0.15` studs up). |
| 3 | **`HeadRide`** | Perches on top of the target's head (`+3.35` studs up) for tower rides and view blocking. |
| 4 | **`Orbit`** | High-speed continuous circular orbit around the target (`3.2` stud radius, `4.2 rad/s`). |
| 5 | **`UpsideDown`** | Inverted Spider-Man hang directly in front of the target (`Rx(π)` inverted orientation). |
| 6 | **`Carry`** | **OP Dominant Carry** *(Server+Client)* — flips `RootPriority` (`Hugger = 127`, `Victim = -127`) so the hugger retains full `1.0×` walk/jump control while hoisting the victim overhead to walk them straight off tower ledges. |

---

## OP Troll Tower Actions

Configured in `src/Shared/HugConfig.lua`:

- **Camera-Aimed Mega Yeet (`1.5s` CD):** Launches your held target along your aim direction (`95` studs/s speed, `42` upward lift clamped `[28, 90]`, `140` max speed cap) with `1.15s` mid-air tumble spin, `0.4s` server-authoritative velocity ownership, `6.0s` void-fall KO credit (`LastYeetedByUserId`), a safe recoil hop for the hugger, and a radial **Shockwave** VFX + camera shake.
- **Suplex Slam Drop (`2.5s` CD):** Hoists the target into an inverted airborne `SuplexHold` windup (`0.28s`, `+36` lift), then slams them downward (`115` down / `28` forward, `1.35s` heavy tumble) while safely hopping the hugger back and up (`16` back / `34` up) with **SuplexSlam** VFX.
- **Ledge Bait Swap (`2.5s` CD):** Instantly teleports and swaps positions between you and your target—settling you safely (`+0.5` studs clearance) while nudging the victim outward (`14` push / `8` pop, `0.25s` stagger) with a **SwapBlink** ring & beam effect.
- **Auto Void-Save (`1.5s` CD, default ON):** Continuously samples safe grounded ledges (`0.15s` interval) and detects abyss falls (`Y <= FallenPartsDestroyHeight + 85`, falling `< -52` studs/s over open void, or dropping `> 28` studs below last safe Y). Automatically rocket-boosts you upward (`+74` studs/s) and steers horizontally (`30` studs/s) back toward safety with **VoidSave** VFX.
- **Hug Shield (`2.0s` CD, default OFF):** Sets the replicated `HugShield` attribute to block incoming hugs and immediately blast off any attached huggers (`26` outward / `18` upward knockback) while still letting you initiate outgoing hugs (`BlocksOutgoingHugs = false`).
- **Safe Zones & Anti-Abuse:** Tag any lobby/spawn part or model with the CollectionService tag **`SafeZone`** to block offensive hugs and throws inside safe areas.

---

## Controls

| Action | Computer (KB + Mouse) | Mobile (Touch) | Gamepad (Xbox / PS) |
| :--- | :--- | :--- | :--- |
| **Hug / Release** | `E` *(or `Space` to detach)* | Tap **HUG / RELEASE** *(or Jump)* | `ButtonX` *(or `ButtonA` to detach)* |
| **Switch Mode (1–6)** | `T` | Tap **MODE** button | `ButtonY` |
| **Mega Yeet** *(Standalone: Spin Push)* | `F` | Tap **YEET** *(or **SPIN**)* | `ButtonB` |
| **Suplex Slam Drop** | `G` | Tap **SLAM** button | `DPadDown` |
| **Ledge Bait Swap** | `R` | Tap **SWAP** button | `DPadRight` |
| **Toggle Hug Shield** | `V` | Tap **SHIELD** button | `ButtonL1` (`LB` / `L1`) |
| **Toggle Auto Void-Save** | `X` | Tap **AUTO-SAVE** button | `DPadUp` |
| **Player List / Quick-Select** | `P` | Tap **LIST** button | `DPadLeft` |
| **Cycle Next Target** | `Q` | Tap **NEXT** button | `ButtonR1` (`RB` / `R1`) |
| **Toggle Target ESP** *(Standalone: Snap-Back)* | `B` | Tap **ESP** *(or **SNAP**)* | HUD button *(Standalone: `ButtonL1`)* |
| **Collapse / Expand HUD** | `H` | Tap HUD `–` / `+` button | HUD button |
| **Manual Target Lock** | `Left Click` on player/NPC | `Tap` on player/NPC in world | Auto-nearest or Player List |

---

## Setup Instructions

### Option A: Rojo 7 Sync (Recommended — Server+Client v2.0)

1. Install [Rojo 7](https://rojo.space/docs/v7/) CLI and the Rojo Studio plugin.
2. From the repository root, start the Rojo live sync server:
   ```bash
   rojo serve default.project.json
   ```
   *(Or build a ready-to-open place file directly with `rojo build default.project.json -o troll-tower-hug.rbxl`.)*
3. In Roblox Studio, open the **Rojo** plugin and click **Connect** (`localhost:34872`).
4. Verify the synced instances in the Explorer:
   - `ReplicatedStorage` → `HugConfig` (`ModuleScript`)
   - `ServerScriptService` → `HugServer` (`Script`)
   - `StarterPlayer` → `StarterPlayerScripts` → `HugController` (`LocalScript`)

### Option B: Manual Roblox Studio Setup (Server+Client v2.0)

1. In **ReplicatedStorage**, create a `ModuleScript` named `HugConfig` and paste `src/Shared/HugConfig.lua`.
2. In **ServerScriptService**, create a `Script` named `HugServer` and paste `src/Server/HugServer.server.lua`.
3. In **StarterPlayer → StarterPlayerScripts**, create a `LocalScript` named `HugController` and paste `src/Client/HugController.client.lua`.
4. *(Optional)* Tag lobby platforms with `SafeZone` and test NPCs with `HuggableNPC` via Studio's **Tag Editor**.

### Option C: Standalone Drop-In (Single LocalScript Only)

Use this **instead of** Option A/B (do not run `HugController` and `TrollTowerHug_Standalone` at the same time):

1. In **StarterPlayer → StarterPlayerScripts**, create a `LocalScript` named `TrollTowerHug_Standalone`.
2. Paste the contents of `src/Standalone/TrollTowerHug_Standalone.client.lua`.
3. Press **Play** — the draggable HUD appears immediately with zero server scripts or remotes required.

---

## Fast `< 1 Min` Studio Test Checklist

Verify everything works in under a minute across all three Roblox Studio test modes:

### 1. Solo NPC Rig Test (~15 sec)
- [ ] In **Avatar → Rig Builder**, insert an **R15** or **R6** Rig into `Workspace` (ensure its `HumanoidRootPart.Anchored = false`).
- [ ] Press **Play (`F5`)** and walk within `11` studs of the Rig — confirm the green highlight/tag appears.
- [ ] Press **`E`** to hug, **`T`** to cycle all 6 modes (`Front` → `Back` → `HeadRide` → `Orbit` → `UpsideDown` → `Carry`), then **`F`** (Mega Yeet) or **`G`** (Suplex Slam) and verify the Rig launches cleanly.
- [ ] Press **`Space`** while hugging to confirm instant detach with restored walk/collision state.

### 2. 2-Player Local Server Test (~25 sec)
- [ ] Open the **Test** tab → set **Clients and Servers** to **Local Server** + **2 Players** → click **Start**.
- [ ] On Player 1, hug Player 2 (`E`), switch to **`Carry`** (`T`), walk/jump around, and test **Ledge Bait Swap (`R`)** and **Mega Yeet (`F`)** — verify replication on both client windows.
- [ ] On Player 2, press **`V`** (Hug Shield) while being hugged — verify Player 1 is immediately knocked free and cannot re-hug while Shield is active.
- [ ] Jump off a high ledge with **Auto Void-Save (`X` = ON)** and verify the upward recovery boost fires automatically before death.

### 3. Mobile Device Emulator Test (~15 sec)
- [ ] In **Test → Device**, switch to a phone preset (e.g., **iPhone 14** or **Samsung Galaxy**).
- [ ] Press **Play** and confirm the action dock sits cleanly above Roblox's bottom-right mobile Jump button without overlap.
- [ ] Tap directly on a target in 3D space to lock onto it, tap **HUG**, **MODE**, and **YEET/SUPLEX/SWAP**, and tap the mobile Jump button to detach cleanly.
