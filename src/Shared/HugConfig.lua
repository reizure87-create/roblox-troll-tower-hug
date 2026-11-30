--!strict
-- ReplicatedStorage/HugConfig.lua
-- Shared v2.0 OP Troll Tower Hug configuration & Server/Client contract.
-- Supports R6 + R15, PC + Mobile + Gamepad, Players + tagged Workspace NPCs.

export type HugMode = "Front" | "Back" | "HeadRide" | "Orbit" | "UpsideDown" | "Carry"
export type VFXEffect = "Shockwave" | "SuplexSlam" | "SwapBlink" | "VoidSave" | "ShieldToggle"
export type NotifyKind = "Info" | "Warn" | "Success"
export type PreferredInputKind = "Touch" | "Gamepad" | "KeyboardAndMouse"
export type PoseKind = "Hug" | "Carry"

-- Canonical mode order (exact cycle sequence shared by Server and Client)
local MODE_ORDER: { HugMode } = table.freeze({
	"Front",
	"Back",
	"HeadRide",
	"Orbit",
	"UpsideDown",
	"Carry",
} :: { HugMode })

local VALID_MODE_SET: { [string]: boolean } = table.freeze({
	Front = true,
	Back = true,
	HeadRide = true,
	Orbit = true,
	UpsideDown = true,
	Carry = true,
})

-- Shared numeric baselines so flat constants and structured tables stay 100% in sync
local ORBIT_RADIUS = 3.2
local ORBIT_HEIGHT = 0.35
local ORBIT_SPEED = 4.2

local MEGA_YEET_SPEED = 95
local MEGA_YEET_UPWARD = 42
local YEET_TUMBLE_DURATION = 1.15
local HUGGER_RECOIL_BACK = 18
local HUGGER_RECOIL_UP = 22

local SLAM_LIFT_HEIGHT = 36
local SLAM_DOWN_VELOCITY = 115

local VOID_SAVE_Y_THRESHOLD = 85
local VOID_SAVE_FALL_VELOCITY = -52
local VOID_SAVE_BOOST_UPWARD = 74

local SHIELD_COOLDOWN = 2.0

-- Verified Roblox right-handed local space (-Z = forward, +Z = backward, +Y = up, +X = right).
-- Non-Carry modes: Weld.Part0 = targetHRP, Weld.Part1 = huggerHRP, Weld.C1 = CFrame.identity.
-- Carry & SuplexHold: Weld.Part0 = huggerHRP, Weld.Part1 = targetHRP, Weld.C1 = CFrame.identity.
local CARRY_OFFSET = CFrame.new(0, 2.75, -0.45) * CFrame.Angles(0, 0, math.rad(90))
local FRONT_OFFSET = CFrame.new(0, 0, -1.15) * CFrame.Angles(0, math.pi, 0)
local BACK_OFFSET = CFrame.new(0, 0.15, 1.1)
local HEAD_RIDE_OFFSET = CFrame.new(0, 3.35, 0.1)
local ORBIT_INITIAL_OFFSET = CFrame.lookAt(Vector3.new(ORBIT_RADIUS, ORBIT_HEIGHT, 0), Vector3.new(0, ORBIT_HEIGHT, 0))
-- UpsideDown: in front of target (-Z), inverted (+Y -> -Y) and facing target (-Z -> +Z) via Rx(pi) == Ry(pi)*Rz(pi).
local UPSIDE_DOWN_OFFSET = CFrame.new(0, 0.35, -1.25) * CFrame.Angles(0, math.pi, math.pi)
-- SuplexHold: victim lifted overhead/front of hugger, inverted head-down facing hugger.
local SUPLEX_HOLD_OFFSET = CFrame.new(0, 1.5, -1.3) * CFrame.Angles(math.pi, 0, 0)

local MODE_OFFSETS = table.freeze({
	Front = FRONT_OFFSET,
	Back = BACK_OFFSET,
	HeadRide = HEAD_RIDE_OFFSET,
	Orbit = ORBIT_INITIAL_OFFSET,
	UpsideDown = UPSIDE_DOWN_OFFSET,
	Carry = CARRY_OFFSET,
	SuplexHold = SUPLEX_HOLD_OFFSET,
})

--// Pure Shared Helpers (safe on both Server and Client)

local function readScaleValue(humanoid: Humanoid?, valueName: string): number
	if not humanoid then
		return 1
	end
	local valObj = humanoid:FindFirstChild(valueName)
	if valObj and valObj:IsA("NumberValue") then
		return math.clamp(valObj.Value, 0.75, 1.8)
	end
	return 1
end

local function isValidMode(mode: any): boolean
	return typeof(mode) == "string" and VALID_MODE_SET[mode] == true
end

local function getNextMode(currentMode: HugMode): HugMode
	local index = table.find(MODE_ORDER, currentMode)
	if not index then
		return MODE_ORDER[1]
	end
	local nextIndex = (index % #MODE_ORDER) + 1
	return MODE_ORDER[nextIndex]
end

-- Computes scale-aware attachment CFrame so R15/Rthro avatars never clip or float.
-- Default 1.0x R6/R15 rigs receive the exact static ModeOffsets[mode].
local function getScaledOffset(mode: HugMode, targetHumanoid: Humanoid?, huggerHumanoid: Humanoid?): CFrame
	local offsetsByName: { [string]: CFrame } = MODE_OFFSETS :: any
	local baseOffset = offsetsByName[mode] or FRONT_OFFSET
	local tDepth = readScaleValue(targetHumanoid, "BodyDepthScale")
	local tHeight = readScaleValue(targetHumanoid, "BodyHeightScale")
	local hDepth = readScaleValue(huggerHumanoid, "BodyDepthScale")
	local hHeight = readScaleValue(huggerHumanoid, "BodyHeightScale")

	if tDepth == 1 and tHeight == 1 and hDepth == 1 and hHeight == 1 then
		return baseOffset
	end

	local pos = baseOffset.Position
	local rot = baseOffset.Rotation

	if mode == "Carry" then
		return CFrame.new(pos.X, pos.Y * hHeight, pos.Z * hDepth) * rot
	elseif mode == "HeadRide" then
		local scaledY = pos.Y * tHeight + (hHeight - 1) * 0.35
		return CFrame.new(pos.X, scaledY, pos.Z * tDepth) * rot
	elseif mode == "Orbit" then
		local avgDepth = math.max(1, (tDepth + hDepth) * 0.5)
		return CFrame.new(pos.X * avgDepth, pos.Y * tHeight, pos.Z * avgDepth) * rot
	else
		local avgDepth = (tDepth + hDepth) * 0.5
		return CFrame.new(pos.X, pos.Y * tHeight, pos.Z * avgDepth) * rot
	end
end

-- Modern cross-platform input detection using UserInputService.PreferredInput
-- with safe fallback so touchscreen Windows laptops are not misclassified as Touch.
local function getPreferredInput(userInputService: UserInputService): PreferredInputKind
	local ok, preferred = pcall(function()
		return (userInputService :: any).PreferredInput
	end)
	if ok and typeof(preferred) == "EnumItem" then
		local name = preferred.Name
		if name == "Touch" then
			return "Touch"
		elseif name == "Gamepad" then
			return "Gamepad"
		elseif name == "KeyboardAndMouse" then
			return "KeyboardAndMouse"
		end
	end

	if userInputService.GamepadEnabled and not userInputService.KeyboardEnabled then
		return "Gamepad"
	end
	if userInputService.TouchEnabled and not userInputService.KeyboardEnabled and not userInputService.MouseEnabled then
		return "Touch"
	end
	return "KeyboardAndMouse"
end

local HugConfig = {
	Version = "2.0.0",

	--// Networking Identifiers (single source of truth for Server & Client)
	RemotesFolderName = "HugRemotes",
	Remotes = table.freeze({
		RequestHug = "RequestHug",
		SwitchHugMode = "SwitchHugMode",
		TrollAction = "TrollAction",
		TrollYeet = "TrollYeet",
		SuplexSlam = "SuplexSlam",
		LedgeSwap = "LedgeSwap",
		ToggleShield = "ToggleShield",
		ToggleVoidSave = "ToggleVoidSave",
		HugStateChanged = "HugStateChanged",
	}),

	--// Replicated Instance Attributes
	Attributes = table.freeze({
		HugShield = "HugShield", -- boolean on Player & Character Model
		IsHugging = "IsHugging", -- boolean on Hugger Character Model (drives client PreSimulation poses)
		HugMode = "HugMode", -- HugMode string on Hugger Character Model
		HugTargetUserId = "HugTargetUserId", -- number (0 for NPC) on Hugger Character Model
		LastYeetedByUserId = "LastYeetedByUserId", -- number on Victim Character Model for void-KO credit
		LastYeetedAt = "LastYeetedAt", -- workspace:GetServerTimeNow() timestamp on Victim Character Model
	}),

	--// CollectionService Tags
	Tags = table.freeze({
		HuggableNPC = "HuggableNPC", -- Opt-in tag for workspace NPCs (in addition to players)
		SafeZone = "SafeZone", -- Tagged Parts/Models where offensive hugs/yeets are blocked
	}),

	--// PhysicsService Collision Groups (prevents Humanoid CanCollide resets & ledge snagging)
	CollisionGroups = table.freeze({
		Hugger = "TrollTowerHugger",
		Target = "TrollTowerTarget",
		Default = "Default",
	}),

	--// Ranges & Spatial Validation
	MaxHugDistance = 11, -- Max studs to initiate hug/carry
	MaxLockDistance = 32, -- Client target preview/lock range
	MaxESPRange = 120, -- Client ESP distance tag range
	MaxVerticalHugDelta = 6.5, -- Max vertical studs difference to prevent floor-clip stage skips

	--// Cooldowns (seconds)
	HugCooldown = 0.75, -- Between initiating hugs
	ActionCooldown = 0.35, -- Rate limit for mode switching & general rapid actions
	SwitchModeCooldown = 0.35, -- Rate limit on SwitchHugMode remote
	YeetCooldown = 1.5, -- Between Mega Yeets
	SuplexCooldown = 2.5, -- Between Suplex Slams
	SwapCooldown = 2.5, -- Between Ledge Bait Swaps
	ShieldCooldown = SHIELD_COOLDOWN, -- Between Hug Shield toggles
	ShieldToggleCooldown = SHIELD_COOLDOWN, -- Spec alias
	VoidSaveCooldown = 1.5, -- Between Auto Void-Save triggers
	MinHoldBeforeYeet = 0.25, -- Blocks 1-frame instant hug->yeet macros

	--// Anti-Grief & Physics Integrity Limits
	MaxHuggersPerTarget = 3, -- Prevents stacking crashes
	MaxChainDepth = 4, -- Fail-closed cycle/chain guard
	DetachCollisionGrace = 0.25, -- Post-detach CollisionGroup grace window to prevent overlap flings
	YeetCreditWindow = 6.0, -- Seconds after yeet/suplex to attribute void-fall KO
	ServerAuthorityYeetDuration = 0.4, -- Seconds server holds target ownership for anti-exploit yeet

	--// Modes & Offsets
	ModeOrder = MODE_ORDER,
	ModeOffsets = MODE_OFFSETS,
	FrontHugOffset = FRONT_OFFSET,
	BackHugOffset = BACK_OFFSET,
	CarryOffset = CARRY_OFFSET,

	--// Orbit Parameters
	OrbitRadius = ORBIT_RADIUS,
	OrbitSpeed = ORBIT_SPEED,
	Orbit = table.freeze({
		Radius = ORBIT_RADIUS,
		Height = ORBIT_HEIGHT,
		AngularSpeed = ORBIT_SPEED,
	}),

	--// Carry & Assembly Dominance Rules
	Carry = table.freeze({
		HuggerRootPriority = 127, -- Max priority guarantees hugger remains dominant assembly root
		VictimRootPriority = -127, -- Min priority prevents victim Humanoid fighting carry assembly
		WalkSpeedMultiplier = 1.0, -- Full speed OP carry
	}),
	Physics = table.freeze({
		HuggerRootPriority = -127, -- Non-Carry hugger yields assembly dominance to target
		DominantRootPriority = 127,
		DetachCollisionGrace = 0.25,
	}),

	--// OP Action 1: Camera-Aimed Mega Yeet
	-- Local-space fallback impulse (+Y lifts upward, -Z launches forward)
	FlingImpulse = Vector3.new(0, MEGA_YEET_UPWARD, -MEGA_YEET_SPEED),
	MegaYeetSpeed = MEGA_YEET_SPEED,
	MegaYeetUpward = MEGA_YEET_UPWARD,
	YeetTumbleDuration = YEET_TUMBLE_DURATION,
	-- Local-space hugger hop back (+Y up, +Z backward)
	HuggerRecoilVelocity = Vector3.new(0, HUGGER_RECOIL_UP, HUGGER_RECOIL_BACK),
	MegaYeet = table.freeze({
		Power = MEGA_YEET_SPEED,
		UpwardLift = MEGA_YEET_UPWARD,
		MinUpward = 28, -- Floor clamp so downward aim clears railings
		MaxUpward = 90, -- Ceiling clamp against extreme sky launch
		MaxTotalSpeed = 140, -- Server anti-exploit velocity magnitude cap
		TumbleSpinSpeed = 16, -- Somersault pitch angular velocity (rad/s)
		TumbleYawSpeed = 10, -- Twist angular velocity (rad/s)
		TumbleDuration = YEET_TUMBLE_DURATION,
		HuggerRecoilBack = HUGGER_RECOIL_BACK,
		HuggerRecoilUp = HUGGER_RECOIL_UP,
	}),

	--// OP Action 2: Suplex Slam Drop
	SlamLiftHeight = SLAM_LIFT_HEIGHT,
	SlamDownVelocity = SLAM_DOWN_VELOCITY,
	Suplex = table.freeze({
		WindupDuration = 0.28, -- Seconds of airborne inverted suplex arc
		WindupHopUp = SLAM_LIFT_HEIGHT, -- Upward hop on hugger during windup
		SlamDownSpeed = SLAM_DOWN_VELOCITY, -- Downward slam speed applied to victim
		SlamForwardSpeed = 28, -- Forward push along aim/facing direction
		TumbleSpinSpeed = 20, -- Heavy flip angular velocity on slam
		TumbleDuration = 1.35, -- Seconds victim tumbles after slam
		HuggerSafeBack = 16, -- Safe backward hop for hugger on release
		HuggerSafeUp = 34, -- Safe upward hop for hugger on release
	}),

	--// OP Action 3: Ledge Bait Swap
	LedgeSwap = table.freeze({
		MinSeparation = 1.6, -- Minimum horizontal spacing if HRPs are too close
		HuggerSettleUp = 0.5, -- Vertical clearance offset on hugger destination
		VictimNudgeSpeed = 14, -- Outward shove applied to victim after swap
		VictimNudgeUp = 8, -- Slight upward pop to break floor friction
		VictimStaggerDuration = 0.25,
	}),

	--// OP Action 4: Server Auto Void-Save
	VoidSaveYThreshold = VOID_SAVE_Y_THRESHOLD,
	VoidSaveFallVelocity = VOID_SAVE_FALL_VELOCITY,
	VoidSaveBoostVelocity = Vector3.new(0, VOID_SAVE_BOOST_UPWARD, 0),
	VoidSave = table.freeze({
		DefaultEnabled = true,
		FallenHeightBuffer = VOID_SAVE_Y_THRESHOLD, -- Triggers when Y <= FallenPartsDestroyHeight + buffer
		TriggerFallSpeed = VOID_SAVE_FALL_VELOCITY, -- Downward velocity threshold (studs/s)
		GroundCheckDistance = 65, -- Downward raycast distance to confirm open abyss
		MaxDropFromSafeY = 28, -- Max drop below last grounded Y while falling (< -25 Y vel)
		BoostUpward = VOID_SAVE_BOOST_UPWARD, -- Upward rocket boost for hugger
		BoostTowardSafe = 30, -- Max horizontal velocity steered toward last safe ledge
		SafeSampleInterval = 0.15, -- Seconds between safe-ledge raycast samples
	}),

	--// OP Action 5: Hug Shield
	AllowHugShield = true,
	Shield = table.freeze({
		DefaultEnabled = false,
		BlocksOutgoingHugs = false, -- OP default: shielded player can still hug others
		BreakFreePushSpeed = 26, -- Knockback applied to huggers detached by activating Shield
		BreakFreePushUp = 18,
	}),

	--// Keybinds (PC Keyboard + Gamepad — zero overlap with Roblox defaults)
	Keybinds = table.freeze({
		-- PC Keyboard
		ToggleHug = Enum.KeyCode.E,
		SwitchMode = Enum.KeyCode.T,
		TrollYeet = Enum.KeyCode.F,
		SuplexSlam = Enum.KeyCode.G,
		BaitSwap = Enum.KeyCode.R,
		ToggleShield = Enum.KeyCode.V,
		TogglePlayerList = Enum.KeyCode.P,
		ToggleVoidSave = Enum.KeyCode.X,
		ToggleCollapse = Enum.KeyCode.H,
		ToggleESP = Enum.KeyCode.B,
		-- Console / Gamepad
		GamepadHug = Enum.KeyCode.ButtonX,
		GamepadMode = Enum.KeyCode.ButtonY,
		GamepadYeet = Enum.KeyCode.ButtonB,
		GamepadSuplex = Enum.KeyCode.DPadDown,
		GamepadSwap = Enum.KeyCode.DPadRight,
		GamepadShield = Enum.KeyCode.ButtonL1,
		GamepadVoidSave = Enum.KeyCode.DPadUp,
		GamepadPlayerList = Enum.KeyCode.DPadLeft,
	}),

	--// Procedural Motor6D Transform Poses (applied client-side in RunService.PreSimulation)
	-- Keyed by PoseKind ("Hug" | "Carry") -> RigType ("R6" | "R15") -> JointKey.
	PoseAngles = table.freeze({
		Hug = table.freeze({
			R6 = table.freeze({
				RightShoulder = CFrame.Angles(0, math.rad(35), 0) * CFrame.Angles(0, 0, math.rad(85)),
				LeftShoulder = CFrame.Angles(0, math.rad(-35), 0) * CFrame.Angles(0, 0, math.rad(-85)),
			}),
			R15 = table.freeze({
				RightShoulder = CFrame.Angles(0, math.rad(28), 0) * CFrame.Angles(math.rad(75), 0, 0),
				LeftShoulder = CFrame.Angles(0, math.rad(-28), 0) * CFrame.Angles(math.rad(75), 0, 0),
				RightElbow = CFrame.Angles(math.rad(15), 0, math.rad(-45)),
				LeftElbow = CFrame.Angles(math.rad(15), 0, math.rad(45)),
			}),
		}),
		Carry = table.freeze({
			R6 = table.freeze({
				RightShoulder = CFrame.Angles(0, 0, math.rad(165)),
				LeftShoulder = CFrame.Angles(0, 0, math.rad(-165)),
			}),
			R15 = table.freeze({
				RightShoulder = CFrame.Angles(math.rad(165), 0, math.rad(10)),
				LeftShoulder = CFrame.Angles(math.rad(165), 0, math.rad(-10)),
				RightElbow = CFrame.Angles(math.rad(12), 0, 0),
				LeftElbow = CFrame.Angles(math.rad(12), 0, 0),
			}),
		}),
	}),

	-- Maps PoseAngles joint keys to exact Roblox Motor6D instance names
	MotorNameMap = table.freeze({
		R6 = table.freeze({
			RightShoulder = "Right Shoulder",
			LeftShoulder = "Left Shoulder",
		}),
		R15 = table.freeze({
			RightShoulder = "RightShoulder",
			LeftShoulder = "LeftShoulder",
			RightElbow = "RightElbow",
			LeftElbow = "LeftElbow",
		}),
	}),

	--// Client-Side VFX Palette & Timings
	VFX = table.freeze({
		Shockwave = table.freeze({
			PrimaryColor = Color3.fromRGB(255, 95, 55),
			SecondaryColor = Color3.fromRGB(255, 210, 80),
			Duration = 0.45,
			StartRadius = 1.5,
			EndRadius = 14,
			CameraShakeRange = 38,
			CameraShakeIntensity = 0.65,
		}),
		SuplexSlam = table.freeze({
			PrimaryColor = Color3.fromRGB(235, 45, 95),
			SecondaryColor = Color3.fromRGB(255, 165, 45),
			Duration = 0.60,
			StartRadius = 2.0,
			EndRadius = 18,
			PillarHeight = 14,
			CameraShakeRange = 45,
			CameraShakeIntensity = 1.15,
		}),
		SwapBlink = table.freeze({
			PrimaryColor = Color3.fromRGB(55, 225, 255),
			SecondaryColor = Color3.fromRGB(215, 75, 255),
			Duration = 0.40,
			RingRadius = 7.5,
			BeamWidth = 0.65,
		}),
		VoidSave = table.freeze({
			PrimaryColor = Color3.fromRGB(65, 255, 185),
			SecondaryColor = Color3.fromRGB(255, 225, 95),
			Duration = 0.55,
			RingRadius = 10,
			RiseHeight = 12,
		}),
		ShieldToggle = table.freeze({
			PrimaryColor = Color3.fromRGB(70, 175, 255),
			OutlineColor = Color3.fromRGB(165, 230, 255),
			FillTransparency = 0.78,
			OutlineTransparency = 0.15,
			Duration = 0.35,
		}),
		ESP = table.freeze({
			LockedColor = Color3.fromRGB(255, 210, 65),
			InRangeColor = Color3.fromRGB(75, 240, 165),
			OutOfRangeColor = Color3.fromRGB(145, 160, 185),
			ShieldedColor = Color3.fromRGB(80, 185, 255),
		}),
	}),

	--// Shared Pure Helpers
	IsValidMode = isValidMode,
	GetNextMode = getNextMode,
	GetScaledOffset = getScaledOffset,
	GetPreferredInput = getPreferredInput,
}

return table.freeze(HugConfig)
