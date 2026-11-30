--!strict
-- StarterPlayer/StarterPlayerScripts/TrollTowerHug_Standalone.client.lua
-- v2.0 OP Troll Tower Hug (Single-File, Zero-Dependency LocalScript)
-- Cross-platform: PC + Mobile + Gamepad (PreferredInput), R6 + R15, PreSimulation / PostSimulation scheduler.
-- Features:
--   - 5 Hug Modes: Front, Back, HeadRide, Orbit, UpsideDown
--   - 3-Tier Spin / Fling Push: OFF -> NORMAL -> TURBO -> HYPER (mode-aware overlap & burst)
--   - Auto Void-Save Ledge Snap-Back + Manual Instant Snap-Back [B]
--   - Auto-Hug Magnet Toggle, Target Cycle [Q], Transparent-Barrier-Safe 3D Tap/Click Lock
--   - Collapsible + Screen-Clamped Draggable HUD + Sorted Player Picker Drawer + Optional ESP Tags
--   - Procedural R6/R15 Arm Wrap + Procedural Shockwave & Spark VFX + Haptic Feedback

local HapticService = game:GetService("HapticService")
local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui

--// Types
type InputMode = "Touch" | "Gamepad" | "KeyboardAndMouse"
type HugMode = "Front" | "Back" | "HeadRide" | "Orbit" | "UpsideDown"
type SpinTier = "OFF" | "NORMAL" | "TURBO" | "HYPER"

type SpinTierConfig = {
	Label: string,
	Speed: number,
	Overlap: number,
	AngularBurst: number,
	LinearBurst: number,
	Color: Color3,
}

type CandidateInfo = {
	Model: Model,
	HRP: BasePart,
	Head: BasePart?,
	Distance: number,
	DisplayName: string,
}

type SavedMotor = {
	Motor: Motor6D,
	OriginalC0: CFrame,
}

type SavedPartCollision = {
	Part: BasePart,
	CanCollide: boolean,
	CollisionGroup: string,
	IsHRP: boolean,
}

--// Configuration
local CONFIG = {
	MaxLockRange = 36,
	HugRange = 12,
	AutoHugCooldown = 1.15,
	VoidY = -28,
	VoidDropVelocity = -55,
	OrbitRadius = 2.35,
	OrbitSpeed = 4.2,
	RaycastMaxDistance = 140,
	RaycastMaxPierces = 10,
	TouchTapForgivenessPx = 48,
	MouseClickForgivenessPx = 28,
	HudRefreshInterval = 0.08,
	DrawerRefreshInterval = 0.25,
	EspRefreshInterval = 0.15,
	SafeLedgeSampleInterval = 0.15,
	PreferredCollisionGroup = "Hugger",
	FrontOffset = CFrame.new(0, 0, -1.15) * CFrame.Angles(0, math.pi, 0),
	BackOffset = CFrame.new(0, 0.2, 1.1),
	HeadRideOffset = CFrame.new(0, 3.15, 0.15),
	UpsideDownOffset = CFrame.new(0, 0.35, -1.15) * CFrame.Angles(0, math.pi, math.pi),
	Keybinds = {
		ToggleHug = Enum.KeyCode.E,
		SwitchMode = Enum.KeyCode.T,
		SpinPush = Enum.KeyCode.F,
		SnapBack = Enum.KeyCode.B,
		CycleTarget = Enum.KeyCode.Q,
		GamepadHug = Enum.KeyCode.ButtonX,
		GamepadMode = Enum.KeyCode.ButtonY,
		GamepadSpin = Enum.KeyCode.ButtonB,
		GamepadSnap = Enum.KeyCode.ButtonL1,
		GamepadCycle = Enum.KeyCode.ButtonR1,
	},
}

local HUG_MODES: { HugMode } = { "Front", "Back", "HeadRide", "Orbit", "UpsideDown" }
local HUG_MODE_LABELS: { [HugMode]: string } = {
	Front = "FRONT",
	Back = "BACK",
	HeadRide = "HEAD",
	Orbit = "ORBIT",
	UpsideDown = "INVERT",
}

local SPIN_TIERS: { SpinTier } = { "OFF", "NORMAL", "TURBO", "HYPER" }
local SPIN_TIER_CONFIG: { [SpinTier]: SpinTierConfig } = {
	OFF = {
		Label = "OFF",
		Speed = 0,
		Overlap = 0,
		AngularBurst = 0,
		LinearBurst = 0,
		Color = Color3.fromRGB(82, 64, 140),
	},
	NORMAL = {
		Label = "NORMAL",
		Speed = 48,
		Overlap = 0.35,
		AngularBurst = 62,
		LinearBurst = 14,
		Color = Color3.fromRGB(230, 145, 24),
	},
	TURBO = {
		Label = "TURBO",
		Speed = 96,
		Overlap = 0.22,
		AngularBurst = 145,
		LinearBurst = 34,
		Color = Color3.fromRGB(235, 76, 30),
	},
	HYPER = {
		Label = "HYPER",
		Speed = 168,
		Overlap = 0.10,
		AngularBurst = 265,
		LinearBurst = 60,
		Color = Color3.fromRGB(224, 26, 114),
	},
}

local POSE_ANGLES = {
	R6 = {
		RightShoulder = CFrame.Angles(0, math.rad(35), 0) * CFrame.Angles(0, 0, math.rad(85)),
		LeftShoulder = CFrame.Angles(0, math.rad(-35), 0) * CFrame.Angles(0, 0, math.rad(-85)),
	},
	R15 = {
		RightShoulder = CFrame.Angles(0, math.rad(28), 0) * CFrame.Angles(math.rad(75), 0, 0),
		LeftShoulder = CFrame.Angles(0, math.rad(-28), 0) * CFrame.Angles(math.rad(75), 0, 0),
		RightElbow = CFrame.Angles(math.rad(15), 0, math.rad(-45)),
		LeftElbow = CFrame.Angles(math.rad(15), 0, math.rad(45)),
	},
}

local ARM_JOINT_NAMES: { [string]: boolean } = {
	["Right Shoulder"] = true,
	["Left Shoulder"] = true,
	["RightShoulder"] = true,
	["LeftShoulder"] = true,
	["RightElbow"] = true,
	["LeftElbow"] = true,
}

--// Runtime State
local currentModeIndex = 1
local currentMode: HugMode = HUG_MODES[currentModeIndex]
local spinTierIndex = 1
local spinTier: SpinTier = SPIN_TIERS[spinTierIndex]

local isHugging = false
local voidSaveEnabled = true
local autoHugEnabled = false
local espEnabled = false
local isMinimized = false
local isDrawerOpen = false

local spinAngle = 0
local orbitAngle = 0
local lastReleaseClock = 0

local hugTarget: Model? = nil
local lockedTarget: Model? = nil
local lastSafeCFrame: CFrame? = nil

local activeHuggerChar: Model? = nil
local activeHuggerHum: Humanoid? = nil
local activeHuggerHRP: BasePart? = nil
local savedAutoRotate: boolean? = nil
local savedMotors: { SavedMotor } = {}
local savedParts: { SavedPartCollision } = {}
local hugConnections: { RBXScriptConnection } = {}

-- Cached arm Motor6Ds & Animator for local character (avoids GetDescendants() per frame)
local cachedChar: Model? = nil
local cachedArmMotors: { Motor6D } = {}
local cachedAnimator: Animator? = nil
local charCacheConns: { RBXScriptConnection } = {}

-- Workspace NPC / Rig candidates (supports models nested inside Folders)
local workspaceCandidates: { [Model]: boolean } = {}

local function registerHumanoidCandidate(inst: Instance)
	if inst:IsA("Humanoid") then
		local parent = inst.Parent
		if parent and parent:IsA("Model") then
			workspaceCandidates[parent] = true
		end
	end
end

for _, desc in Workspace:GetDescendants() do
	registerHumanoidCandidate(desc)
end

Workspace.DescendantAdded:Connect(function(desc: Instance)
	if desc:IsA("Humanoid") then
		registerHumanoidCandidate(desc)
	end
end)

Workspace.DescendantRemoving:Connect(function(desc: Instance)
	if desc:IsA("Model") then
		workspaceCandidates[desc] = nil
	elseif desc:IsA("Humanoid") then
		local parent = desc.Parent
		if parent and parent:IsA("Model") then
			workspaceCandidates[parent] = nil
		end
	end
end)

--// Cross-Platform Input Mode Detection (PreferredInput with Legacy Fallback)
local function getPreferredInputMode(): InputMode
	local ok, mode = pcall(function(): InputMode?
		local preferredEnum = (Enum :: any).PreferredInput
		if not preferredEnum then
			return nil
		end
		local preferred = (UserInputService :: any).PreferredInput
		if preferred == preferredEnum.Touch then
			return "Touch"
		elseif preferred == preferredEnum.Gamepad then
			return "Gamepad"
		elseif preferred == preferredEnum.KeyboardAndMouse then
			return "KeyboardAndMouse"
		end
		return nil
	end)
	if ok and (mode == "Touch" or mode == "Gamepad" or mode == "KeyboardAndMouse") then
		return mode
	end

	if UserInputService.GamepadEnabled and not UserInputService.KeyboardEnabled then
		return "Gamepad"
	elseif UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled and not UserInputService.MouseEnabled then
		return "Touch"
	end
	return "KeyboardAndMouse"
end

local currentInputMode: InputMode = getPreferredInputMode()

local function getHint(action: "Hug" | "Mode" | "Spin" | "Snap" | "Cycle"): string
	if currentInputMode == "Touch" then
		return ""
	elseif currentInputMode == "Gamepad" then
		if action == "Hug" then
			return " [X]"
		elseif action == "Mode" then
			return " [Y]"
		elseif action == "Spin" then
			return " [B]"
		elseif action == "Snap" then
			return " [L1]"
		else
			return " [R1]"
		end
	else
		if action == "Hug" then
			return " [E]"
		elseif action == "Mode" then
			return " [T]"
		elseif action == "Spin" then
			return " [F]"
		elseif action == "Snap" then
			return " [B]"
		else
			return " [Q]"
		end
	end
end

--// Haptic Feedback Helper
local function triggerHaptic(intensity: number, duration: number)
	task.spawn(function()
		local ok, supported = pcall(function()
			return HapticService:IsVibrationSupported(Enum.UserInputType.Gamepad1)
		end)
		if ok and supported then
			pcall(function()
				HapticService:SetMotor(Enum.UserInputType.Gamepad1, Enum.VibrationMotor.Small, intensity)
			end)
			task.wait(duration)
			pcall(function()
				HapticService:SetMotor(Enum.UserInputType.Gamepad1, Enum.VibrationMotor.Small, 0)
			end)
		end
	end)
end

--// Procedural Shockwave Ring & Spark VFX (Client-Local, Zero Assets)
local function spawnRingVFX(worldPos: Vector3, color: Color3, maxRadius: number, sparkCount: number)
	local container: Instance = Workspace.CurrentCamera or Workspace

	local ring = Instance.new("Part")
	ring.Name = "HugVFXRing"
	ring.Shape = Enum.PartType.Cylinder
	ring.Material = Enum.Material.Neon
	ring.Color = color
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanTouch = false
	ring.CanQuery = false
	ring.CastShadow = false
	ring.Transparency = 0.15
	ring.Size = Vector3.new(0.16, 1.1, 1.1)
	ring.CFrame = CFrame.new(worldPos) * CFrame.Angles(0, 0, math.pi / 2)
	ring.Parent = container

	local ringTween = TweenService:Create(
		ring,
		TweenInfo.new(0.38, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{
			Size = Vector3.new(0.05, maxRadius * 2, maxRadius * 2),
			Transparency = 1,
		}
	)
	ringTween:Play()

	local spawned: { Instance } = { ring }
	for i = 1, sparkCount do
		local angle = (math.pi * 2 * (i - 1)) / math.max(1, sparkCount) + math.random() * 0.35
		local dir = Vector3.new(math.cos(angle), 0.35 + math.random() * 0.55, math.sin(angle)).Unit
		local dist = maxRadius * (0.65 + math.random() * 0.6)

		local spark = Instance.new("Part")
		spark.Name = "HugVFXSpark"
		spark.Material = Enum.Material.Neon
		spark.Color = color
		spark.Anchored = true
		spark.CanCollide = false
		spark.CanTouch = false
		spark.CanQuery = false
		spark.CastShadow = false
		spark.Transparency = 0.08
		spark.Size = Vector3.new(0.24, 0.24, 0.24)
		spark.CFrame = CFrame.new(worldPos) * CFrame.Angles(math.random() * 6, math.random() * 6, 0)
		spark.Parent = container
		table.insert(spawned, spark)

		local sparkTween = TweenService:Create(
			spark,
			TweenInfo.new(0.32 + math.random() * 0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{
				CFrame = CFrame.new(worldPos + dir * dist) * CFrame.Angles(math.random() * 6, math.random() * 6, 0),
				Size = Vector3.new(0.04, 0.04, 0.04),
				Transparency = 1,
			}
		)
		sparkTween:Play()
	end

	task.delay(0.48, function()
		for _, inst in spawned do
			if inst.Parent then
				inst:Destroy()
			end
		end
	end)
end

--// Clean Up Any Previous HUD / Legacy Highlights on Re-Run
local oldGui = playerGui:FindFirstChild("TrollTowerHugStandaloneHUD")
if oldGui then
	oldGui:Destroy()
end
local oldHighlight = playerGui:FindFirstChild("StandaloneHugHighlight")
if oldHighlight then
	oldHighlight:Destroy()
end

--// HUD Construction (Parent All World Indicators Inside ScreenGui for Clean Lifecycle)
local screenGui = Instance.new("ScreenGui")
screenGui.Name = "TrollTowerHugStandaloneHUD"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = playerGui

local targetHighlight = Instance.new("Highlight")
targetHighlight.Name = "StandaloneHugHighlight"
targetHighlight.FillColor = Color3.fromRGB(0, 230, 170)
targetHighlight.OutlineColor = Color3.fromRGB(255, 255, 255)
targetHighlight.FillTransparency = 0.72
targetHighlight.OutlineTransparency = 0
targetHighlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
targetHighlight.Enabled = false
targetHighlight.Parent = screenGui

local targetBillboard = Instance.new("BillboardGui")
targetBillboard.Name = "StandaloneTargetTag"
targetBillboard.Size = UDim2.fromOffset(186, 34)
targetBillboard.StudsOffset = Vector3.new(0, 3.35, 0)
targetBillboard.MaxDistance = 60
targetBillboard.AlwaysOnTop = true
targetBillboard.Enabled = false
targetBillboard.Parent = screenGui

local tagPill = Instance.new("TextLabel")
tagPill.Name = "TagPill"
tagPill.Size = UDim2.fromScale(1, 1)
tagPill.BackgroundColor3 = Color3.fromRGB(14, 18, 26)
tagPill.BackgroundTransparency = 0.14
tagPill.Font = Enum.Font.GothamBold
tagPill.TextSize = 13
tagPill.TextTruncate = Enum.TextTruncate.AtEnd
tagPill.TextColor3 = Color3.fromRGB(242, 248, 255)
tagPill.Text = ""
tagPill.Parent = targetBillboard

local tagPadding = Instance.new("UIPadding")
tagPadding.PaddingLeft = UDim.new(0, 10)
tagPadding.PaddingRight = UDim.new(0, 10)
tagPadding.Parent = tagPill

local tagCorner = Instance.new("UICorner")
tagCorner.CornerRadius = UDim.new(1, 0)
tagCorner.Parent = tagPill

local tagStroke = Instance.new("UIStroke")
tagStroke.Color = Color3.fromRGB(0, 230, 170)
tagStroke.Thickness = 1.6
tagStroke.Parent = tagPill

local espFolder = Instance.new("Folder")
espFolder.Name = "ESPTags"
espFolder.Parent = screenGui

-- Floating Toast Banner (Top-Center)
local toastFrame = Instance.new("Frame")
toastFrame.Name = "ToastBanner"
toastFrame.AnchorPoint = Vector2.new(0.5, 0)
toastFrame.Position = UDim2.new(0.5, 0, 0, 14)
toastFrame.AutomaticSize = Enum.AutomaticSize.X
toastFrame.Size = UDim2.fromOffset(0, 34)
toastFrame.BackgroundColor3 = Color3.fromRGB(14, 18, 28)
toastFrame.BackgroundTransparency = 1
toastFrame.BorderSizePixel = 0
toastFrame.Visible = false
toastFrame.ZIndex = 20
toastFrame.Parent = screenGui

local toastCorner = Instance.new("UICorner")
toastCorner.CornerRadius = UDim.new(1, 0)
toastCorner.Parent = toastFrame

local toastStroke = Instance.new("UIStroke")
toastStroke.Color = Color3.fromRGB(0, 230, 170)
toastStroke.Thickness = 1.5
toastStroke.Transparency = 1
toastStroke.Parent = toastFrame

local toastPadding = Instance.new("UIPadding")
toastPadding.PaddingLeft = UDim.new(0, 16)
toastPadding.PaddingRight = UDim.new(0, 16)
toastPadding.Parent = toastFrame

local toastLabel = Instance.new("TextLabel")
toastLabel.Name = "ToastLabel"
toastLabel.AutomaticSize = Enum.AutomaticSize.X
toastLabel.Size = UDim2.new(0, 0, 1, 0)
toastLabel.BackgroundTransparency = 1
toastLabel.Font = Enum.Font.GothamBlack
toastLabel.TextSize = 13
toastLabel.TextColor3 = Color3.fromRGB(245, 252, 255)
toastLabel.TextTransparency = 1
toastLabel.Text = ""
toastLabel.ZIndex = 21
toastLabel.Parent = toastFrame

local toastVersion = 0
local toastActiveTweens: { Tween } = {}

local function showToast(message: string, accentColor: Color3?)
	toastVersion += 1
	local myVersion = toastVersion

	for _, tw in toastActiveTweens do
		tw:Cancel()
	end
	toastActiveTweens = {}

	local accent = accentColor or Color3.fromRGB(0, 230, 170)
	toastStroke.Color = accent
	toastLabel.Text = message
	toastFrame.Visible = true
	toastFrame.Position = UDim2.new(0.5, 0, 0, 6)

	local infoIn = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local twFrame = TweenService:Create(toastFrame, infoIn, {
		BackgroundTransparency = 0.1,
		Position = UDim2.new(0.5, 0, 0, 14),
	})
	local twStroke = TweenService:Create(toastStroke, infoIn, { Transparency = 0.1 })
	local twLabel = TweenService:Create(toastLabel, infoIn, { TextTransparency = 0 })
	table.insert(toastActiveTweens, twFrame)
	table.insert(toastActiveTweens, twStroke)
	table.insert(toastActiveTweens, twLabel)
	twFrame:Play()
	twStroke:Play()
	twLabel:Play()

	task.delay(1.65, function()
		if toastVersion ~= myVersion then
			return
		end
		local infoOut = TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		local outFrame = TweenService:Create(toastFrame, infoOut, {
			BackgroundTransparency = 1,
			Position = UDim2.new(0.5, 0, 0, 8),
		})
		local outStroke = TweenService:Create(toastStroke, infoOut, { Transparency = 1 })
		local outLabel = TweenService:Create(toastLabel, infoOut, { TextTransparency = 1 })
		table.insert(toastActiveTweens, outFrame)
		table.insert(toastActiveTweens, outStroke)
		table.insert(toastActiveTweens, outLabel)
		outFrame:Play()
		outStroke:Play()
		outLabel:Play()
		outFrame.Completed:Connect(function()
			if toastVersion == myVersion then
				toastFrame.Visible = false
			end
		end)
	end)
end

-- Main Draggable Collapsible Dock
local dockFrame = Instance.new("Frame")
dockFrame.Name = "HugDock"
dockFrame.AnchorPoint = Vector2.new(1, 1)
dockFrame.AutomaticSize = Enum.AutomaticSize.Y
dockFrame.Size = UDim2.fromOffset(228, 0)
dockFrame.BackgroundColor3 = Color3.fromRGB(13, 16, 24)
dockFrame.BackgroundTransparency = 0.12
dockFrame.BorderSizePixel = 0
dockFrame.Parent = screenGui

local dockScale = Instance.new("UIScale")
dockScale.Parent = dockFrame

local dockCorner = Instance.new("UICorner")
dockCorner.CornerRadius = UDim.new(0, 14)
dockCorner.Parent = dockFrame

local dockStroke = Instance.new("UIStroke")
dockStroke.Color = Color3.fromRGB(64, 82, 114)
dockStroke.Thickness = 1.5
dockStroke.Parent = dockFrame

local dockPadding = Instance.new("UIPadding")
dockPadding.PaddingTop = UDim.new(0, 8)
dockPadding.PaddingBottom = UDim.new(0, 8)
dockPadding.PaddingLeft = UDim.new(0, 8)
dockPadding.PaddingRight = UDim.new(0, 8)
dockPadding.Parent = dockFrame

local dockLayout = Instance.new("UIListLayout")
dockLayout.FillDirection = Enum.FillDirection.Vertical
dockLayout.SortOrder = Enum.SortOrder.LayoutOrder
dockLayout.Padding = UDim.new(0, 6)
dockLayout.Parent = dockFrame

-- Header Row: Drag Handle (TextButton) + Player List Toggle + Minimize Toggle
local headerRow = Instance.new("Frame")
headerRow.Name = "HeaderRow"
headerRow.LayoutOrder = 1
headerRow.Size = UDim2.new(1, 0, 0, 28)
headerRow.BackgroundTransparency = 1
headerRow.Parent = dockFrame

local headerLayout = Instance.new("UIListLayout")
headerLayout.FillDirection = Enum.FillDirection.Horizontal
headerLayout.SortOrder = Enum.SortOrder.LayoutOrder
headerLayout.Padding = UDim.new(0, 5)
headerLayout.Parent = headerRow

local dragHandle = Instance.new("TextButton")
dragHandle.Name = "DragHandle"
dragHandle.LayoutOrder = 1
dragHandle.Size = UDim2.new(1, -82, 1, 0)
dragHandle.BackgroundColor3 = Color3.fromRGB(24, 31, 46)
dragHandle.BorderSizePixel = 0
dragHandle.AutoButtonColor = false
dragHandle.Font = Enum.Font.GothamBlack
dragHandle.TextSize = 11
dragHandle.TextTruncate = Enum.TextTruncate.AtEnd
dragHandle.TextColor3 = Color3.fromRGB(145, 200, 255)
dragHandle.Text = ":: HUG v2.0 ::"
dragHandle.Parent = headerRow

local dragCorner = Instance.new("UICorner")
dragCorner.CornerRadius = UDim.new(0, 8)
dragCorner.Parent = dragHandle

local drawerToggleBtn = Instance.new("TextButton")
drawerToggleBtn.Name = "DrawerToggle"
drawerToggleBtn.LayoutOrder = 2
drawerToggleBtn.Size = UDim2.new(0, 44, 1, 0)
drawerToggleBtn.BackgroundColor3 = Color3.fromRGB(30, 39, 58)
drawerToggleBtn.BorderSizePixel = 0
drawerToggleBtn.AutoButtonColor = true
drawerToggleBtn.Font = Enum.Font.GothamBlack
drawerToggleBtn.TextSize = 11
drawerToggleBtn.TextColor3 = Color3.fromRGB(190, 215, 250)
drawerToggleBtn.Text = "LIST"
drawerToggleBtn.Parent = headerRow

local drawerBtnCorner = Instance.new("UICorner")
drawerBtnCorner.CornerRadius = UDim.new(0, 8)
drawerBtnCorner.Parent = drawerToggleBtn

local minimizeBtn = Instance.new("TextButton")
minimizeBtn.Name = "MinimizeButton"
minimizeBtn.LayoutOrder = 3
minimizeBtn.Size = UDim2.new(0, 28, 1, 0)
minimizeBtn.BackgroundColor3 = Color3.fromRGB(30, 39, 58)
minimizeBtn.BorderSizePixel = 0
minimizeBtn.AutoButtonColor = true
minimizeBtn.Font = Enum.Font.GothamBlack
minimizeBtn.TextSize = 15
minimizeBtn.TextColor3 = Color3.fromRGB(220, 232, 250)
minimizeBtn.Text = "-"
minimizeBtn.Parent = headerRow

local minBtnCorner = Instance.new("UICorner")
minBtnCorner.CornerRadius = UDim.new(0, 8)
minBtnCorner.Parent = minimizeBtn

-- Body Container (Hidden When Minimized)
local bodyContainer = Instance.new("Frame")
bodyContainer.Name = "BodyContainer"
bodyContainer.LayoutOrder = 2
bodyContainer.AutomaticSize = Enum.AutomaticSize.Y
bodyContainer.Size = UDim2.new(1, 0, 0, 0)
bodyContainer.BackgroundTransparency = 1
bodyContainer.Parent = dockFrame

local bodyLayout = Instance.new("UIListLayout")
bodyLayout.FillDirection = Enum.FillDirection.Vertical
bodyLayout.SortOrder = Enum.SortOrder.LayoutOrder
bodyLayout.Padding = UDim.new(0, 6)
bodyLayout.Parent = bodyContainer

-- Status Row (Dot + Target Text + Quick Unlock Button)
local statusRow = Instance.new("Frame")
statusRow.Name = "StatusRow"
statusRow.LayoutOrder = 1
statusRow.Size = UDim2.new(1, 0, 0, 22)
statusRow.BackgroundTransparency = 1
statusRow.Parent = bodyContainer

local statusDot = Instance.new("Frame")
statusDot.Name = "StatusDot"
statusDot.AnchorPoint = Vector2.new(0, 0.5)
statusDot.Position = UDim2.new(0, 2, 0.5, 0)
statusDot.Size = UDim2.fromOffset(8, 8)
statusDot.BackgroundColor3 = Color3.fromRGB(130, 145, 170)
statusDot.BorderSizePixel = 0
statusDot.Parent = statusRow

local dotCorner = Instance.new("UICorner")
dotCorner.CornerRadius = UDim.new(1, 0)
dotCorner.Parent = statusDot

local statusLabel = Instance.new("TextLabel")
statusLabel.Name = "StatusLabel"
statusLabel.Position = UDim2.new(0, 15, 0, 0)
statusLabel.Size = UDim2.new(1, -15, 1, 0)
statusLabel.BackgroundTransparency = 1
statusLabel.Font = Enum.Font.GothamBold
statusLabel.TextSize = 12
statusLabel.TextXAlignment = Enum.TextXAlignment.Left
statusLabel.TextTruncate = Enum.TextTruncate.AtEnd
statusLabel.TextColor3 = Color3.fromRGB(175, 190, 215)
statusLabel.Text = "SCANNING..."
statusLabel.Parent = statusRow

local unlockBtn = Instance.new("TextButton")
unlockBtn.Name = "UnlockButton"
unlockBtn.AnchorPoint = Vector2.new(1, 0.5)
unlockBtn.Position = UDim2.new(1, 0, 0.5, 0)
unlockBtn.Size = UDim2.fromOffset(58, 22)
unlockBtn.BackgroundColor3 = Color3.fromRGB(175, 52, 66)
unlockBtn.BorderSizePixel = 0
unlockBtn.AutoButtonColor = true
unlockBtn.Font = Enum.Font.GothamBlack
unlockBtn.TextSize = 10
unlockBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
unlockBtn.Text = "UNLOCK"
unlockBtn.Visible = false
unlockBtn.Parent = statusRow

local unlockCorner = Instance.new("UICorner")
unlockCorner.CornerRadius = UDim.new(0, 6)
unlockCorner.Parent = unlockBtn

-- Button Builders
local function createStyledButton(
	parent: Instance,
	name: string,
	order: number,
	size: UDim2,
	label: string,
	color: Color3,
	textSize: number
): TextButton
	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.LayoutOrder = order
	btn.Size = size
	btn.BackgroundColor3 = color
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = true
	btn.Font = Enum.Font.GothamBlack
	btn.TextSize = textSize
	btn.TextTruncate = Enum.TextTruncate.AtEnd
	btn.TextColor3 = Color3.fromRGB(255, 255, 255)
	btn.Text = label
	btn.Parent = parent

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 9)
	corner.Parent = btn

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(255, 255, 255)
	stroke.Transparency = 0.84
	stroke.Thickness = 1
	stroke.Parent = btn

	return btn
end

local function createRowContainer(name: string, order: number, height: number): Frame
	local row = Instance.new("Frame")
	row.Name = name
	row.LayoutOrder = order
	row.Size = UDim2.new(1, 0, 0, height)
	row.BackgroundTransparency = 1
	row.Parent = bodyContainer

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 5)
	layout.Parent = row

	return row
end

-- Primary Hug CTA
local hugButton = createStyledButton(
	bodyContainer,
	"HugButton",
	2,
	UDim2.new(1, 0, 0, 38),
	"HUG",
	Color3.fromRGB(0, 175, 130),
	14
)

-- Row 1: Mode + Spin Push
local rowPrimary = createRowContainer("RowPrimary", 3, 34)
local modeButton = createStyledButton(
	rowPrimary,
	"ModeButton",
	1,
	UDim2.new(0.5, -3, 1, 0),
	"MODE: FRONT",
	Color3.fromRGB(46, 94, 194),
	11
)
local spinButton = createStyledButton(
	rowPrimary,
	"SpinButton",
	2,
	UDim2.new(0.5, -2, 1, 0),
	"SPIN: OFF",
	Color3.fromRGB(56, 62, 76),
	11
)

-- Row 2: Snap-Back + Void Save
local rowSafety = createRowContainer("RowSafety", 4, 32)
local snapButton = createStyledButton(
	rowSafety,
	"SnapButton",
	1,
	UDim2.new(0.5, -3, 1, 0),
	"SNAP BACK",
	Color3.fromRGB(56, 62, 76),
	11
)
local voidSaveButton = createStyledButton(
	rowSafety,
	"VoidSaveButton",
	2,
	UDim2.new(0.5, -2, 1, 0),
	"VOID SAVE: ON",
	Color3.fromRGB(16, 140, 165),
	11
)

-- Row 3: Auto-Hug + ESP + Cycle Target
local rowUtility = createRowContainer("RowUtility", 5, 30)
local autoHugButton = createStyledButton(
	rowUtility,
	"AutoHugButton",
	1,
	UDim2.new(0.333, -4, 1, 0),
	"AUTO: OFF",
	Color3.fromRGB(46, 52, 68),
	10
)
local espButton = createStyledButton(
	rowUtility,
	"EspButton",
	2,
	UDim2.new(0.333, -3, 1, 0),
	"ESP: OFF",
	Color3.fromRGB(46, 52, 68),
	10
)
local cycleButton = createStyledButton(
	rowUtility,
	"CycleButton",
	3,
	UDim2.new(0.334, -3, 1, 0),
	"NEXT",
	Color3.fromRGB(52, 74, 118),
	10
)

-- Collapsible Player Picker Drawer (Inside Dock so Clamping Keeps It Always On-Screen)
local playerDrawerFrame = Instance.new("Frame")
playerDrawerFrame.Name = "PlayerDrawer"
playerDrawerFrame.LayoutOrder = 6
playerDrawerFrame.Size = UDim2.new(1, 0, 0, 134)
playerDrawerFrame.BackgroundColor3 = Color3.fromRGB(18, 23, 34)
playerDrawerFrame.BorderSizePixel = 0
playerDrawerFrame.Visible = false
playerDrawerFrame.Parent = bodyContainer

local drawerCorner = Instance.new("UICorner")
drawerCorner.CornerRadius = UDim.new(0, 9)
drawerCorner.Parent = playerDrawerFrame

local drawerStroke = Instance.new("UIStroke")
drawerStroke.Color = Color3.fromRGB(54, 70, 98)
drawerStroke.Thickness = 1
drawerStroke.Parent = playerDrawerFrame

local drawerHeader = Instance.new("TextLabel")
drawerHeader.Name = "DrawerHeader"
drawerHeader.Position = UDim2.fromOffset(8, 4)
drawerHeader.Size = UDim2.new(1, -16, 0, 16)
drawerHeader.BackgroundTransparency = 1
drawerHeader.Font = Enum.Font.GothamBlack
drawerHeader.TextSize = 10
drawerHeader.TextXAlignment = Enum.TextXAlignment.Left
drawerHeader.TextColor3 = Color3.fromRGB(140, 175, 225)
drawerHeader.Text = "TARGETS (TAP TO LOCK / UNLOCK)"
drawerHeader.Parent = playerDrawerFrame

local playerScroll = Instance.new("ScrollingFrame")
playerScroll.Name = "PlayerScroll"
playerScroll.Position = UDim2.fromOffset(6, 22)
playerScroll.Size = UDim2.new(1, -12, 1, -28)
playerScroll.BackgroundTransparency = 1
playerScroll.BorderSizePixel = 0
playerScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
playerScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
playerScroll.ScrollBarThickness = 4
playerScroll.ScrollBarImageColor3 = Color3.fromRGB(95, 130, 185)
playerScroll.Parent = playerDrawerFrame

local scrollLayout = Instance.new("UIListLayout")
scrollLayout.FillDirection = Enum.FillDirection.Vertical
scrollLayout.SortOrder = Enum.SortOrder.LayoutOrder
scrollLayout.Padding = UDim.new(0, 4)
scrollLayout.Parent = playerScroll

-- Safe Non-Leaking Button Pulse
local activeButtonTweens: { [GuiObject]: Tween } = {}

local function pulseButton(btn: TextButton)
	local existing = activeButtonTweens[btn]
	if existing then
		existing:Cancel()
	end
	local tweenUp = TweenService:Create(
		btn,
		TweenInfo.new(0.07, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ TextTransparency = 0.3 }
	)
	activeButtonTweens[btn] = tweenUp
	tweenUp:Play()
	tweenUp.Completed:Connect(function(state: Enum.PlaybackState)
		if state ~= Enum.PlaybackState.Completed or activeButtonTweens[btn] ~= tweenUp then
			return
		end
		local tweenDown = TweenService:Create(
			btn,
			TweenInfo.new(0.11, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ TextTransparency = 0 }
		)
		activeButtonTweens[btn] = tweenDown
		tweenDown:Play()
	end)
end

--// Responsive Sizing, Clamping & Safe Dragging
local hasUserDragged = false
local isApplyingClamp = false
local activeCamViewportConn: RBXScriptConnection? = nil

local function getScreenDimensions(): Vector2
	local abs = screenGui.AbsoluteSize
	if abs.X > 10 and abs.Y > 10 then
		return abs
	end
	local cam = Workspace.CurrentCamera
	return if cam then cam.ViewportSize else Vector2.new(1280, 720)
end

local function clampDockPosition(rawX: number?, rawY: number?)
	if isApplyingClamp then
		return
	end
	isApplyingClamp = true

	local screenSize = getScreenDimensions()
	local dockSize = dockFrame.AbsoluteSize
	local margin = 8

	local targetX: number
	local targetY: number
	if rawX ~= nil and rawY ~= nil then
		targetX = rawX
		targetY = rawY
	else
		local screenOrigin = screenGui.AbsolutePosition
		targetX = (dockFrame.AbsolutePosition.X - screenOrigin.X) + dockSize.X
		targetY = (dockFrame.AbsolutePosition.Y - screenOrigin.Y) + dockSize.Y
	end

	local minX = dockSize.X + margin
	local maxX = math.max(minX, screenSize.X - margin)
	local minY = dockSize.Y + margin
	local maxY = math.max(minY, screenSize.Y - margin)

	local clampedX = math.clamp(targetX, minX, maxX)
	local clampedY = math.clamp(targetY, minY, maxY)
	dockFrame.Position = UDim2.fromOffset(math.floor(clampedX + 0.5), math.floor(clampedY + 0.5))

	isApplyingClamp = false
end

local function applyResponsiveLayout()
	local isTouch = currentInputMode == "Touch"
	local screenSize = getScreenDimensions()

	-- Ergonomic touch target heights (>= 44px on mobile) vs sleek desktop density
	local dockWidth = if isTouch then 246 else 228
	dockFrame.Size = UDim2.fromOffset(dockWidth, 0)

	local headerH = if isTouch then 34 else 28
	local drawerBtnW = if isTouch then 62 else 56
	local minBtnW = if isTouch then 34 else 28
	headerRow.Size = UDim2.new(1, 0, 0, headerH)
	drawerToggleBtn.Size = UDim2.new(0, drawerBtnW, 1, 0)
	drawerToggleBtn.TextSize = if isTouch then 11 else 10
	minimizeBtn.Size = UDim2.new(0, minBtnW, 1, 0)
	dragHandle.Size = UDim2.new(1, -(drawerBtnW + minBtnW + 10), 1, 0)

	hugButton.Size = UDim2.new(1, 0, 0, if isTouch then 48 else 38)
	rowPrimary.Size = UDim2.new(1, 0, 0, if isTouch then 44 else 34)
	rowSafety.Size = UDim2.new(1, 0, 0, if isTouch then 44 else 32)
	rowUtility.Size = UDim2.new(1, 0, 0, if isTouch then 42 else 30)
	statusRow.Size = UDim2.new(1, 0, 0, if isTouch then 30 else 22)
	unlockBtn.Size = UDim2.fromOffset(if isTouch then 68 else 58, if isTouch then 28 else 22)

	-- Keep touch buttons comfortably tappable even on compact landscape phones
	if isTouch then
		if screenSize.Y < 430 then
			dockScale.Scale = 0.92
		elseif screenSize.Y < 620 then
			dockScale.Scale = 0.96
		else
			dockScale.Scale = 1.0
		end
	else
		if screenSize.Y < 540 then
			dockScale.Scale = 0.88
		elseif screenSize.Y < 720 then
			dockScale.Scale = 0.95
		else
			dockScale.Scale = 1.0
		end
	end

	if hasUserDragged then
		clampDockPosition()
		return
	end

	-- Position cleanly above Roblox's dynamically sized Mobile Jump button
	if isTouch then
		local minAxis = math.min(screenSize.X, screenSize.Y)
		local jumpClearance = if minAxis <= 500 then 118 elseif minAxis <= 800 then 156 else 178
		clampDockPosition(screenSize.X - 14, screenSize.Y - jumpClearance)
	else
		clampDockPosition(screenSize.X - 22, screenSize.Y - 22)
	end
end

local function bindCameraViewport()
	if activeCamViewportConn then
		activeCamViewportConn:Disconnect()
		activeCamViewportConn = nil
	end
	local cam = Workspace.CurrentCamera
	if cam then
		activeCamViewportConn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(applyResponsiveLayout)
	end
	applyResponsiveLayout()
end

bindCameraViewport()
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCameraViewport)
screenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(applyResponsiveLayout)
dockFrame:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
	if not isApplyingClamp then
		if hasUserDragged then
			clampDockPosition()
		else
			applyResponsiveLayout()
		end
	end
end)

-- Subscribe to PreferredInput changes (with LastInputTypeChanged fallback)
local function onInputModeMaybeChanged()
	local nextMode = getPreferredInputMode()
	if nextMode ~= currentInputMode then
		currentInputMode = nextMode
		applyResponsiveLayout()
	end
end

pcall(function()
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(onInputModeMaybeChanged)
end)
UserInputService.LastInputTypeChanged:Connect(onInputModeMaybeChanged)

-- Safe Multi-Touch-Proof Dragging + Double-Tap Reset Corner
do
	local dragging = false
	local dragTouchInput: InputObject? = nil
	local dragStartPos = Vector3.zero
	local dragStartAnchor = Vector2.zero
	local dragMoved = false
	local lastHeaderTapTime = 0

	dragHandle.InputBegan:Connect(function(input: InputObject)
		if dragging then
			return
		end
		if
			input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch
		then
			dragging = true
			dragMoved = false
			dragTouchInput = if input.UserInputType == Enum.UserInputType.Touch then input else nil
			dragStartPos = input.Position

			local screenOrigin = screenGui.AbsolutePosition
			local dockSize = dockFrame.AbsoluteSize
			dragStartAnchor = Vector2.new(
				(dockFrame.AbsolutePosition.X - screenOrigin.X) + dockSize.X,
				(dockFrame.AbsolutePosition.Y - screenOrigin.Y) + dockSize.Y
			)

			local endConn: RBXScriptConnection
			endConn = input.Changed:Connect(function()
				if
					input.UserInputState == Enum.UserInputState.End
					or input.UserInputState == Enum.UserInputState.Cancel
				then
					dragging = false
					dragTouchInput = nil
					endConn:Disconnect()

					if not dragMoved then
						local now = os.clock()
						if (now - lastHeaderTapTime) <= 0.35 then
							lastHeaderTapTime = 0
							hasUserDragged = false
							applyResponsiveLayout()
							showToast("HUD POSITION RESET", Color3.fromRGB(110, 195, 255))
						else
							lastHeaderTapTime = now
						end
					end
				end
			end)
		end
	end)

	UserInputService.InputChanged:Connect(function(input: InputObject)
		if not dragging then
			return
		end
		local isTrackedMouse = input.UserInputType == Enum.UserInputType.MouseMovement and dragTouchInput == nil
		local isTrackedTouch = dragTouchInput ~= nil and input == dragTouchInput
		if isTrackedMouse or isTrackedTouch then
			local delta = input.Position - dragStartPos
			if not dragMoved and Vector2.new(delta.X, delta.Y).Magnitude >= 6 then
				dragMoved = true
				hasUserDragged = true
			end
			if dragMoved then
				clampDockPosition(dragStartAnchor.X + delta.X, dragStartAnchor.Y + delta.Y)
			end
		end
	end)
end

--// Character Cache (Motor6Ds + Animator, Zero Per-Frame GetDescendants)
local function clearCharacterCache()
	for _, conn in charCacheConns do
		conn:Disconnect()
	end
	charCacheConns = {}
	cachedChar = nil
	cachedArmMotors = {}
	cachedAnimator = nil
end

local function rebuildCharacterCache(char: Model)
	clearCharacterCache()
	cachedChar = char

	local function inspect(desc: Instance)
		if desc:IsA("Motor6D") and ARM_JOINT_NAMES[desc.Name] then
			if not table.find(cachedArmMotors, desc) then
				table.insert(cachedArmMotors, desc)
			end
		elseif desc:IsA("Animator") then
			cachedAnimator = desc
		end
	end

	for _, desc in char:GetDescendants() do
		inspect(desc)
	end

	table.insert(
		charCacheConns,
		char.DescendantAdded:Connect(function(desc: Instance)
			inspect(desc)
		end)
	)
	table.insert(
		charCacheConns,
		char.DescendantRemoving:Connect(function(desc: Instance)
			if desc:IsA("Motor6D") then
				local idx = table.find(cachedArmMotors, desc)
				if idx then
					table.remove(cachedArmMotors, idx)
				end
			elseif desc == cachedAnimator then
				cachedAnimator = nil
			end
		end)
	)
end

if localPlayer.Character then
	rebuildCharacterCache(localPlayer.Character)
end

--// Character, Pose & Collision Helpers
local function getCharacterParts(model: Model?): (Humanoid?, BasePart?)
	if not model or not model:IsDescendantOf(Workspace) then
		return nil, nil
	end
	local hum = model:FindFirstChildOfClass("Humanoid")
	local hrp = model:FindFirstChild("HumanoidRootPart")
	if hum and hrp and hrp:IsA("BasePart") then
		return hum, hrp
	end
	return nil, nil
end

local function getDisplayName(model: Model): string
	local plr = Players:GetPlayerFromCharacter(model)
	if plr then
		return plr.DisplayName
	end
	return model.Name
end

local function applyProceduralPose(char: Model, hum: Humanoid)
	savedMotors = {}

	local function applyJoint(inst: Instance?, offset: CFrame)
		if inst and inst:IsA("Motor6D") then
			table.insert(savedMotors, {
				Motor = inst,
				OriginalC0 = inst.C0,
			})
			inst.C0 = inst.C0 * offset
		end
	end

	if hum.RigType == Enum.HumanoidRigType.R6 then
		local torso = char:FindFirstChild("Torso")
		if torso then
			applyJoint(torso:FindFirstChild("Right Shoulder"), POSE_ANGLES.R6.RightShoulder)
			applyJoint(torso:FindFirstChild("Left Shoulder"), POSE_ANGLES.R6.LeftShoulder)
		end
	else
		local rightUpper = char:FindFirstChild("RightUpperArm")
		local leftUpper = char:FindFirstChild("LeftUpperArm")
		local rightLower = char:FindFirstChild("RightLowerArm")
		local leftLower = char:FindFirstChild("LeftLowerArm")

		if rightUpper then
			applyJoint(rightUpper:FindFirstChild("RightShoulder"), POSE_ANGLES.R15.RightShoulder)
		end
		if leftUpper then
			applyJoint(leftUpper:FindFirstChild("LeftShoulder"), POSE_ANGLES.R15.LeftShoulder)
		end
		if rightLower then
			applyJoint(rightLower:FindFirstChild("RightElbow"), POSE_ANGLES.R15.RightElbow)
		end
		if leftLower then
			applyJoint(leftLower:FindFirstChild("LeftElbow"), POSE_ANGLES.R15.LeftElbow)
		end
	end
end

local function restoreProceduralPose()
	for _, entry in savedMotors do
		if entry.Motor and entry.Motor.Parent then
			entry.Motor.C0 = entry.OriginalC0
		end
	end
	savedMotors = {}
end

local function isPreferredCollisionGroupAvailable(): boolean
	local ok, registered = pcall(function()
		return PhysicsService:IsCollisionGroupRegistered(CONFIG.PreferredCollisionGroup)
	end)
	return ok and registered == true
end

local function saveCharCollisions(char: Model)
	savedParts = {}
	for _, desc in char:GetDescendants() do
		if desc:IsA("BasePart") and not desc:FindFirstAncestorOfClass("Accessory") then
			table.insert(savedParts, {
				Part = desc,
				CanCollide = desc.CanCollide,
				CollisionGroup = desc.CollisionGroup,
				IsHRP = desc.Name == "HumanoidRootPart",
			})
		end
	end
end

local function applyPassiveHugCollisions()
	local hasGroup = isPreferredCollisionGroupAvailable()
	for _, entry in savedParts do
		if entry.Part and entry.Part.Parent then
			if hasGroup then
				pcall(function()
					entry.Part.CollisionGroup = CONFIG.PreferredCollisionGroup
				end)
			end
			if not entry.IsHRP then
				entry.Part.CanCollide = false
			end
		end
	end
end

local function applySpinHugCollisions()
	for _, entry in savedParts do
		if entry.Part and entry.Part.Parent then
			pcall(function()
				entry.Part.CollisionGroup = entry.CollisionGroup
			end)
			-- Restore saved CanCollide (never blindly forcing HumanoidRootPart.CanCollide = true)
			entry.Part.CanCollide = entry.CanCollide
		end
	end
end

local function restoreLocalCharCollision()
	for _, entry in savedParts do
		if entry.Part and entry.Part.Parent then
			pcall(function()
				entry.Part.CollisionGroup = entry.CollisionGroup
			end)
			entry.Part.CanCollide = entry.CanCollide
		end
	end
	savedParts = {}
end

--// Core Hug Lifecycle
local function clearHugConnections()
	for _, conn in hugConnections do
		conn:Disconnect()
	end
	hugConnections = {}
end

local function stopHug(fromManualOrEscape: boolean?)
	if not isHugging then
		return
	end
	isHugging = false
	spinTierIndex = 1
	spinTier = "OFF"
	spinAngle = 0
	orbitAngle = 0
	hugTarget = nil

	if fromManualOrEscape ~= false then
		lastReleaseClock = os.clock()
	end

	clearHugConnections()
	restoreProceduralPose()
	restoreLocalCharCollision()

	-- Restore AutoRotate & velocities ONLY on the captured hugger character (fast-respawn safe)
	if activeHuggerHum and activeHuggerHum.Parent and savedAutoRotate ~= nil then
		activeHuggerHum.AutoRotate = savedAutoRotate
	end
	savedAutoRotate = nil

	if activeHuggerHRP and activeHuggerHRP.Parent then
		activeHuggerHRP.AssemblyLinearVelocity = Vector3.zero
		activeHuggerHRP.AssemblyAngularVelocity = Vector3.zero
	end

	activeHuggerChar = nil
	activeHuggerHum = nil
	activeHuggerHRP = nil
end

local function startHug(targetModel: Model, isAuto: boolean?)
	local localChar = localPlayer.Character
	local localHum, localHRP = getCharacterParts(localChar)
	local targetHum, targetHRP = getCharacterParts(targetModel)

	if not localChar or not localHum or not localHRP or not targetHum or not targetHRP then
		return
	end
	if localHum.Health <= 0 or targetHum.Health <= 0 or targetHRP.Anchored then
		return
	end
	if (localHRP.Position - targetHRP.Position).Magnitude > CONFIG.HugRange then
		return
	end

	stopHug(false)

	hugTarget = targetModel
	isHugging = true
	spinTierIndex = 1
	spinTier = "OFF"
	spinAngle = 0
	orbitAngle = 0

	activeHuggerChar = localChar
	activeHuggerHum = localHum
	activeHuggerHRP = localHRP
	savedAutoRotate = localHum.AutoRotate
	localHum.AutoRotate = false

	if cachedChar ~= localChar then
		rebuildCharacterCache(localChar)
	end

	saveCharCollisions(localChar)
	applyPassiveHugCollisions()
	applyProceduralPose(localChar, localHum)

	-- Full ghost-target & respawn lifecycle guards
	table.insert(
		hugConnections,
		targetHum.Died:Connect(function()
			stopHug(false)
		end)
	)
	table.insert(
		hugConnections,
		targetModel.AncestryChanged:Connect(function(_, parent: Instance?)
			if not parent or not targetModel:IsDescendantOf(Workspace) then
				stopHug(false)
			end
		end)
	)
	table.insert(
		hugConnections,
		targetModel.Destroying:Connect(function()
			stopHug(false)
		end)
	)
	table.insert(
		hugConnections,
		localHum.Died:Connect(function()
			stopHug(false)
		end)
	)
	table.insert(
		hugConnections,
		localChar.AncestryChanged:Connect(function(_, parent: Instance?)
			if not parent or not localChar:IsDescendantOf(Workspace) then
				stopHug(false)
			end
		end)
	)

	spawnRingVFX(targetHRP.Position, Color3.fromRGB(0, 235, 175), 4.2, 8)
	triggerHaptic(0.4, 0.08)
	if isAuto then
		showToast("AUTO-HUG: " .. getDisplayName(targetModel), Color3.fromRGB(0, 235, 175))
	end
end

--// Auto Void-Save & Manual Snap-Back
local function teleportToSafeLedge(toastText: string, vfxColor: Color3)
	local localChar = localPlayer.Character
	local localHum, localHRP = getCharacterParts(localChar)
	if not localHum or not localHRP or localHum.Health <= 0 then
		return
	end

	local originPos = localHRP.Position
	if isHugging then
		stopHug(true)
	end

	localHRP.AssemblyLinearVelocity = Vector3.zero
	localHRP.AssemblyAngularVelocity = Vector3.zero

	if lastSafeCFrame then
		local safeDest = lastSafeCFrame * CFrame.new(0, 1.5, 0)
		localHRP.CFrame = safeDest
		localHRP.AssemblyLinearVelocity = Vector3.zero
		localHRP.AssemblyAngularVelocity = Vector3.zero
		spawnRingVFX(originPos, vfxColor, 4.5, 8)
		spawnRingVFX(safeDest.Position, vfxColor, 5.4, 12)
		triggerHaptic(0.75, 0.14)
		showToast(toastText, vfxColor)
	else
		-- Emergency upward rescue hop if no grounded ledge was sampled yet
		localHum:ChangeState(Enum.HumanoidStateType.Freefall)
		localHRP.AssemblyLinearVelocity = Vector3.new(0, 52, 0)
		spawnRingVFX(originPos, vfxColor, 4.5, 10)
		triggerHaptic(0.6, 0.12)
		showToast(toastText .. " (HOP)", vfxColor)
	end
end

--// Target Scanning, Sorting & Transparent-Barrier-Safe 3D Raycast
local function isValidCandidate(model: Model?): (boolean, BasePart?, number?)
	if not model or not model:IsDescendantOf(Workspace) then
		return false, nil, nil
	end
	if model == localPlayer.Character then
		return false, nil, nil
	end

	local hum, hrp = getCharacterParts(model)
	local _, localHRP = getCharacterParts(localPlayer.Character)
	if not hum or not hrp or not localHRP or hum.Health <= 0 or hrp.Anchored then
		return false, nil, nil
	end

	local dist = (localHRP.Position - hrp.Position).Magnitude
	return true, hrp, dist
end

local function collectAllCandidates(maxRange: number?): { CandidateInfo }
	local results: { CandidateInfo } = {}
	local seen: { [Model]: boolean } = {}

	local function evaluate(model: Model?)
		if not model or seen[model] then
			return
		end
		seen[model] = true
		local ok, hrp, dist = isValidCandidate(model)
		if ok and hrp and dist then
			if maxRange == nil or dist <= maxRange then
				local headInst = model:FindFirstChild("Head")
				local headPart: BasePart? = if headInst and headInst:IsA("BasePart") then headInst else nil
				table.insert(results, {
					Model = model,
					HRP = hrp,
					Head = headPart,
					Distance = dist,
					DisplayName = getDisplayName(model),
				})
			end
		end
	end

	for _, plr in Players:GetPlayers() do
		if plr ~= localPlayer then
			evaluate(plr.Character)
		end
	end

	for npcModel, _ in workspaceCandidates do
		if npcModel.Parent and npcModel:IsDescendantOf(Workspace) then
			if not Players:GetPlayerFromCharacter(npcModel) then
				evaluate(npcModel)
			end
		else
			workspaceCandidates[npcModel] = nil
		end
	end

	table.sort(results, function(a: CandidateInfo, b: CandidateInfo): boolean
		return a.Distance < b.Distance
	end)

	return results
end

local function findNearestInRangeTarget(): (Model?, BasePart?, number?)
	local list = collectAllCandidates(CONFIG.HugRange)
	if #list > 0 then
		return list[1].Model, list[1].HRP, list[1].Distance
	end
	return nil, nil, nil
end

local function findBestTarget(): (Model?, BasePart?, number?)
	if isHugging and hugTarget then
		local ok, hrp, dist = isValidCandidate(hugTarget)
		if ok then
			return hugTarget, hrp, dist
		end
	end

	if lockedTarget then
		local ok, hrp, dist = isValidCandidate(lockedTarget)
		if ok and dist and dist <= CONFIG.MaxLockRange * 1.6 then
			return lockedTarget, hrp, dist
		else
			lockedTarget = nil
		end
	end

	local list = collectAllCandidates(CONFIG.MaxLockRange)
	if #list > 0 then
		return list[1].Model, list[1].HRP, list[1].Distance
	end
	return nil, nil, nil
end

local function findAncestorCharacter(inst: Instance): Model?
	local cursor: Instance? = inst
	while cursor and cursor ~= Workspace do
		if cursor:IsA("Model") and cursor:FindFirstChildOfClass("Humanoid") then
			return cursor
		end
		cursor = cursor.Parent
	end
	return nil
end

local function hasClearPiercingLineOfSight(origin: Vector3, targetPos: Vector3, targetModel: Model): boolean
	local direction = targetPos - origin
	local ignoreList: { Instance } = {}
	if localPlayer.Character then
		table.insert(ignoreList, localPlayer.Character)
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = true

	for _ = 1, CONFIG.RaycastMaxPierces do
		params.FilterDescendantsInstances = ignoreList
		local result = Workspace:Raycast(origin, direction, params)
		if not result or not result.Instance then
			return true
		end

		local hitPart = result.Instance
		local hitChar = findAncestorCharacter(hitPart)
		if hitChar == targetModel then
			return true
		end
		if hitChar then
			table.insert(ignoreList, hitChar)
		elseif hitPart:IsA("BasePart") and (hitPart.Transparency >= 0.9 or not hitPart.CanCollide or not hitPart.CanTouch) then
			table.insert(ignoreList, hitPart)
		else
			return false
		end
	end

	return true
end

local function trySelectAtScreenPos(screenPos: Vector2, isTouchInput: boolean)
	if isHugging then
		return
	end
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end

	-- Use ScreenPointToRay to match GUI-inset coordinates from InputObject.Position / TouchTapInWorld
	local ray = cam:ScreenPointToRay(screenPos.X, screenPos.Y)
	local ignoreList: { Instance } = {}
	if localPlayer.Character then
		table.insert(ignoreList, localPlayer.Character)
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = true

	local hitModel: Model? = nil
	for _ = 1, CONFIG.RaycastMaxPierces do
		params.FilterDescendantsInstances = ignoreList
		local result = Workspace:Raycast(ray.Origin, ray.Direction * CONFIG.RaycastMaxDistance, params)
		if not result or not result.Instance then
			break
		end

		local hitInst = result.Instance
		local charModel = findAncestorCharacter(hitInst)
		if charModel then
			-- Pierce through invisible oversized accessories
			local accessory = hitInst:FindFirstAncestorOfClass("Accessory")
			if accessory and hitInst:IsA("BasePart") and hitInst.Transparency >= 0.95 then
				table.insert(ignoreList, hitInst)
			elseif isValidCandidate(charModel) then
				hitModel = charModel
				break
			else
				table.insert(ignoreList, charModel)
			end
		elseif hitInst:IsA("BasePart") and (hitInst.Transparency >= 0.9 or not hitInst.CanCollide or not hitInst.CanTouch) then
			table.insert(ignoreList, hitInst)
		else
			-- Hit opaque solid geometry
			break
		end
	end

	-- Tap-forgiveness cone / screen-space nearest fallback for fast-moving avatars
	if not hitModel then
		local forgiveness = if isTouchInput then CONFIG.TouchTapForgivenessPx else CONFIG.MouseClickForgivenessPx
		local bestScreenDist = forgiveness
		local candidates = collectAllCandidates(CONFIG.MaxLockRange * 1.5)
		for _, info in candidates do
			local aimPos = info.HRP.Position + Vector3.new(0, 0.6, 0)
			local sp, onScreen = cam:WorldToScreenPoint(aimPos)
			if onScreen and sp.Z > 0 then
				local pxDist = (Vector2.new(sp.X, sp.Y) - screenPos).Magnitude
				if pxDist < bestScreenDist and hasClearPiercingLineOfSight(cam.CFrame.Position, aimPos, info.Model) then
					bestScreenDist = pxDist
					hitModel = info.Model
				end
			end
		end
	end

	-- Never clear lockedTarget on stray clicks of empty ground; only toggle or switch on real hits
	if hitModel then
		if lockedTarget == hitModel then
			lockedTarget = nil
			showToast("TARGET UNLOCKED", Color3.fromRGB(220, 175, 95))
		else
			lockedTarget = hitModel
			showToast("LOCKED: " .. getDisplayName(hitModel), Color3.fromRGB(255, 196, 48))
		end
		triggerHaptic(0.3, 0.06)
	end
end

--// Actions
local function toggleHug()
	if isHugging then
		pulseButton(hugButton)
		stopHug(true)
		return
	end

	-- If locked target is in range, hug them; otherwise auto-fallback to nearest in-range candidate
	if lockedTarget then
		local ok, _, dist = isValidCandidate(lockedTarget)
		if ok and dist and dist <= CONFIG.HugRange then
			pulseButton(hugButton)
			startHug(lockedTarget, false)
			return
		end
	end

	local nearModel, _, nearDist = findNearestInRangeTarget()
	if nearModel and nearDist and nearDist <= CONFIG.HugRange then
		pulseButton(hugButton)
		startHug(nearModel, false)
	end
end

local function switchMode()
	pulseButton(modeButton)
	currentModeIndex = (currentModeIndex % #HUG_MODES) + 1
	currentMode = HUG_MODES[currentModeIndex]
	triggerHaptic(0.2, 0.04)
	showToast("MODE: " .. HUG_MODE_LABELS[currentMode], Color3.fromRGB(90, 165, 255))
end

local function cycleSpinTier()
	if not isHugging then
		return
	end
	pulseButton(spinButton)
	spinTierIndex = (spinTierIndex % #SPIN_TIERS) + 1
	spinTier = SPIN_TIERS[spinTierIndex]
	local cfg = SPIN_TIER_CONFIG[spinTier]

	if spinTier == "OFF" then
		applyPassiveHugCollisions()
		if activeHuggerHRP and activeHuggerHRP.Parent then
			activeHuggerHRP.AssemblyAngularVelocity = Vector3.zero
		end
		showToast("SPIN PUSH: OFF", Color3.fromRGB(165, 175, 200))
	else
		applySpinHugCollisions()
		if activeHuggerHRP and activeHuggerHRP.Parent then
			spawnRingVFX(activeHuggerHRP.Position, cfg.Color, 3.6 + spinTierIndex * 0.7, 6 + spinTierIndex * 2)
		end
		triggerHaptic(0.35 + spinTierIndex * 0.15, 0.08)
		showToast("SPIN: " .. cfg.Label .. "!", cfg.Color)
	end
end

local function triggerManualSnapBack()
	if not lastSafeCFrame then
		showToast("NO SAFE LEDGE SAVED YET", Color3.fromRGB(220, 150, 95))
		return
	end
	pulseButton(snapButton)
	teleportToSafeLedge("SNAPPED TO SAFE LEDGE!", Color3.fromRGB(56, 195, 255))
end

local function toggleVoidSave()
	pulseButton(voidSaveButton)
	voidSaveEnabled = not voidSaveEnabled
	showToast(
		if voidSaveEnabled then "AUTO VOID-SAVE: ON" else "AUTO VOID-SAVE: OFF",
		if voidSaveEnabled then Color3.fromRGB(30, 215, 235) else Color3.fromRGB(165, 175, 195)
	)
end

local function toggleAutoHug()
	pulseButton(autoHugButton)
	autoHugEnabled = not autoHugEnabled
	showToast(
		if autoHugEnabled then "AUTO-HUG MAGNET: ON" else "AUTO-HUG MAGNET: OFF",
		if autoHugEnabled then Color3.fromRGB(0, 235, 175) else Color3.fromRGB(165, 175, 195)
	)
end

local espBillboards: { [Model]: BillboardGui } = {}

local function clearAllESP()
	for model, bb in espBillboards do
		if bb.Parent then
			bb:Destroy()
		end
		espBillboards[model] = nil
	end
end

local function toggleESP()
	pulseButton(espButton)
	espEnabled = not espEnabled
	if not espEnabled then
		clearAllESP()
	end
	showToast(
		if espEnabled then "TOWER ESP: ON" else "TOWER ESP: OFF",
		if espEnabled then Color3.fromRGB(145, 195, 255) else Color3.fromRGB(165, 175, 195)
	)
end

local function cycleNextTarget()
	pulseButton(cycleButton)
	local candidates = collectAllCandidates(CONFIG.MaxLockRange * 1.4)
	if #candidates == 0 then
		showToast("NO TARGETS NEARBY", Color3.fromRGB(175, 185, 205))
		return
	end

	local nextIdx = 1
	if lockedTarget then
		for i, info in candidates do
			if info.Model == lockedTarget then
				nextIdx = (i % #candidates) + 1
				break
			end
		end
	end

	lockedTarget = candidates[nextIdx].Model
	triggerHaptic(0.25, 0.05)
	showToast("LOCKED: " .. candidates[nextIdx].DisplayName, Color3.fromRGB(255, 196, 48))
end

local function unlockCurrentTarget()
	if lockedTarget then
		lockedTarget = nil
		pulseButton(unlockBtn)
		showToast("TARGET UNLOCKED", Color3.fromRGB(220, 175, 95))
	end
end

local function toggleMinimize()
	isMinimized = not isMinimized
	bodyContainer.Visible = not isMinimized
	minimizeBtn.Text = if isMinimized then "+" else "-"
	task.defer(function()
		if hasUserDragged then
			clampDockPosition()
		else
			applyResponsiveLayout()
		end
	end)
end

local function toggleDrawer()
	if isMinimized then
		isMinimized = false
		bodyContainer.Visible = true
		minimizeBtn.Text = "-"
	end
	isDrawerOpen = not isDrawerOpen
	playerDrawerFrame.Visible = isDrawerOpen
	drawerToggleBtn.BackgroundColor3 = if isDrawerOpen
		then Color3.fromRGB(48, 102, 200)
		else Color3.fromRGB(30, 39, 58)
	task.defer(function()
		if hasUserDragged then
			clampDockPosition()
		else
			applyResponsiveLayout()
		end
	end)
end

-- Button Connections
hugButton.Activated:Connect(toggleHug)
modeButton.Activated:Connect(switchMode)
spinButton.Activated:Connect(cycleSpinTier)
snapButton.Activated:Connect(triggerManualSnapBack)
voidSaveButton.Activated:Connect(toggleVoidSave)
autoHugButton.Activated:Connect(toggleAutoHug)
espButton.Activated:Connect(toggleESP)
cycleButton.Activated:Connect(cycleNextTarget)
unlockBtn.Activated:Connect(unlockCurrentTarget)
minimizeBtn.Activated:Connect(toggleMinimize)
drawerToggleBtn.Activated:Connect(toggleDrawer)

--// Input Bindings (Touch Tap, Clean Mouse Click Without Camera-Drag Interference, Keyboard, Gamepad, Jump)
UserInputService.TouchTapInWorld:Connect(function(pos: Vector2, processedByUI: boolean)
	if not processedByUI then
		trySelectAtScreenPos(pos, true)
	end
end)

local mouseDownPos: Vector2? = nil
local mouseDownClock = 0

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end

	if input.KeyCode == CONFIG.Keybinds.ToggleHug or input.KeyCode == CONFIG.Keybinds.GamepadHug then
		toggleHug()
	elseif input.KeyCode == CONFIG.Keybinds.SwitchMode or input.KeyCode == CONFIG.Keybinds.GamepadMode then
		switchMode()
	elseif input.KeyCode == CONFIG.Keybinds.SpinPush or input.KeyCode == CONFIG.Keybinds.GamepadSpin then
		cycleSpinTier()
	elseif input.KeyCode == CONFIG.Keybinds.SnapBack or input.KeyCode == CONFIG.Keybinds.GamepadSnap then
		triggerManualSnapBack()
	elseif input.KeyCode == CONFIG.Keybinds.CycleTarget or input.KeyCode == CONFIG.Keybinds.GamepadCycle then
		cycleNextTarget()
	elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
		mouseDownPos = Vector2.new(input.Position.X, input.Position.Y)
		mouseDownClock = os.clock()
	end
end)

UserInputService.InputEnded:Connect(function(input: InputObject, gameProcessed: boolean)
	if input.UserInputType == Enum.UserInputType.MouseButton1 and mouseDownPos ~= nil then
		local startPos = mouseDownPos
		mouseDownPos = nil
		if gameProcessed then
			return
		end
		local endPos = Vector2.new(input.Position.X, input.Position.Y)
		if (endPos - startPos).Magnitude < 8 and (os.clock() - mouseDownClock) <= 0.35 then
			trySelectAtScreenPos(endPos, false)
		end
	end
end)

UserInputService.JumpRequest:Connect(function()
	if isHugging then
		stopHug(true)
	end
end)

--// Respawn Lifecycle Cleanup
localPlayer.CharacterAdded:Connect(function(char: Model)
	rebuildCharacterCache(char)
end)

localPlayer.CharacterRemoving:Connect(function()
	stopHug(false)
	lockedTarget = nil
	lastSafeCFrame = nil
	targetHighlight.Enabled = false
	targetHighlight.Adornee = nil
	targetBillboard.Enabled = false
	targetBillboard.Adornee = nil
	clearCharacterCache()
end)

--// ESP & Player Picker Drawer Updaters
local function createESPTag(model: Model): BillboardGui
	local bb = Instance.new("BillboardGui")
	bb.Name = "ESPTag_" .. model.Name
	bb.Size = UDim2.fromOffset(148, 24)
	bb.StudsOffset = Vector3.new(0, 3.15, 0)
	bb.MaxDistance = 180
	bb.AlwaysOnTop = true
	bb.Parent = espFolder

	local pill = Instance.new("TextLabel")
	pill.Name = "Label"
	pill.Size = UDim2.fromScale(1, 1)
	pill.BackgroundColor3 = Color3.fromRGB(12, 16, 24)
	pill.BackgroundTransparency = 0.28
	pill.Font = Enum.Font.GothamBold
	pill.TextSize = 11
	pill.TextTruncate = Enum.TextTruncate.AtEnd
	pill.TextColor3 = Color3.fromRGB(235, 244, 255)
	pill.Text = ""
	pill.Parent = bb

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 8)
	pad.Parent = pill

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = pill

	local stroke = Instance.new("UIStroke")
	stroke.Name = "Stroke"
	stroke.Color = Color3.fromRGB(90, 165, 255)
	stroke.Thickness = 1.2
	stroke.Parent = pill

	return bb
end

local function updateESPTags(focusedTarget: Model?)
	if not espEnabled then
		return
	end

	local candidates = collectAllCandidates(nil)
	local activeSet: { [Model]: boolean } = {}

	for _, info in candidates do
		-- Avoid overlapping tag on the currently focused targetBillboard model
		if info.Model ~= focusedTarget and info.Model ~= hugTarget then
			activeSet[info.Model] = true
			local bb = espBillboards[info.Model]
			if not bb or not bb.Parent then
				bb = createESPTag(info.Model)
				espBillboards[info.Model] = bb
			end

			local adornee: BasePart = info.Head or info.HRP
			if bb.Adornee ~= adornee then
				bb.Adornee = adornee
			end
			bb.Enabled = true

			local pill = bb:FindFirstChild("Label")
			if pill and pill:IsA("TextLabel") then
				local newText = string.format("%s | %.0fm", info.DisplayName, info.Distance)
				if pill.Text ~= newText then
					pill.Text = newText
				end
				local stroke = pill:FindFirstChild("Stroke")
				if stroke and stroke:IsA("UIStroke") then
					local color = if info.Model == lockedTarget
						then Color3.fromRGB(255, 196, 48)
						elseif info.Distance <= CONFIG.HugRange then Color3.fromRGB(0, 230, 170)
						elseif info.Distance <= CONFIG.MaxLockRange then Color3.fromRGB(90, 165, 255)
						else Color3.fromRGB(130, 145, 170)
					if stroke.Color ~= color then
						stroke.Color = color
					end
				end
			end
		end
	end

	for model, bb in espBillboards do
		if not activeSet[model] then
			if bb.Parent then
				bb:Destroy()
			end
			espBillboards[model] = nil
		end
	end
end

local drawerRows: { TextButton } = {}

local function refreshPlayerDrawer()
	local candidates = collectAllCandidates(nil)

	-- Update header badge count
	local countText = if #candidates > 0 then string.format("LIST(%d)", #candidates) else "LIST"
	if drawerToggleBtn.Text ~= countText then
		drawerToggleBtn.Text = countText
	end

	if not isDrawerOpen then
		return
	end

	for _, row in drawerRows do
		row:Destroy()
	end
	drawerRows = {}

	local rowHeight = if currentInputMode == "Touch" then 36 else 28
	if #candidates == 0 then
		local emptyBtn = Instance.new("TextButton")
		emptyBtn.Name = "EmptyRow"
		emptyBtn.Size = UDim2.new(1, -6, 0, rowHeight)
		emptyBtn.BackgroundColor3 = Color3.fromRGB(26, 32, 46)
		emptyBtn.BorderSizePixel = 0
		emptyBtn.AutoButtonColor = false
		emptyBtn.Font = Enum.Font.GothamBold
		emptyBtn.TextSize = 11
		emptyBtn.TextColor3 = Color3.fromRGB(145, 160, 185)
		emptyBtn.Text = "No other players or rigs found"
		emptyBtn.Parent = playerScroll

		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 7)
		c.Parent = emptyBtn

		table.insert(drawerRows, emptyBtn)
		return
	end

	for idx, info in candidates do
		local isLocked = info.Model == lockedTarget
		local inRange = info.Distance <= CONFIG.HugRange

		local rowBtn = Instance.new("TextButton")
		rowBtn.Name = "Row_" .. tostring(idx)
		rowBtn.LayoutOrder = idx
		rowBtn.Size = UDim2.new(1, -6, 0, rowHeight)
		rowBtn.BackgroundColor3 = if isLocked
			then Color3.fromRGB(115, 86, 22)
			elseif inRange then Color3.fromRGB(18, 72, 62)
			else Color3.fromRGB(26, 33, 48)
		rowBtn.BorderSizePixel = 0
		rowBtn.AutoButtonColor = true
		rowBtn.Font = Enum.Font.GothamBold
		rowBtn.TextSize = 11
		rowBtn.TextXAlignment = Enum.TextXAlignment.Left
		rowBtn.TextTruncate = Enum.TextTruncate.AtEnd
		rowBtn.TextColor3 = if isLocked
			then Color3.fromRGB(255, 232, 150)
			elseif inRange then Color3.fromRGB(165, 255, 225)
			else Color3.fromRGB(220, 230, 245)
		local prefix = if isLocked then "[LOCK] " elseif inRange then "[IN] " else ""
		rowBtn.Text = string.format("%s%s (%.0fm)", prefix, info.DisplayName, info.Distance)
		rowBtn.Parent = playerScroll

		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 8)
		pad.PaddingRight = UDim.new(0, 8)
		pad.Parent = rowBtn

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 7)
		corner.Parent = rowBtn

		local modelRef = info.Model
		local nameRef = info.DisplayName
		rowBtn.Activated:Connect(function()
			if lockedTarget == modelRef then
				lockedTarget = nil
				showToast("UNLOCKED: " .. nameRef, Color3.fromRGB(220, 175, 95))
			else
				lockedTarget = modelRef
				showToast("LOCKED: " .. nameRef, Color3.fromRGB(255, 196, 48))
			end
			triggerHaptic(0.25, 0.05)
			refreshPlayerDrawer()
		end)

		table.insert(drawerRows, rowBtn)
	end
end

--// Safe Grounded Ledge Sampler (Ignores Other Players' Heads)
local function sampleSafeLedge()
	if isHugging then
		return
	end
	local localChar = localPlayer.Character
	local localHum, localHRP = getCharacterParts(localChar)
	if not localChar or not localHum or not localHRP or localHum.Health <= 0 then
		return
	end
	if localHum.FloorMaterial == Enum.Material.Air then
		return
	end
	if math.abs(localHRP.AssemblyLinearVelocity.Y) > 6 then
		return
	end

	local effectiveVoidY = math.max(CONFIG.VoidY, Workspace.FallenPartsDestroyHeight + 25)
	if localHRP.Position.Y <= effectiveVoidY + 8 then
		return
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { localChar }
	params.IgnoreWater = true

	local downResult = Workspace:Raycast(localHRP.Position, Vector3.new(0, -6.5, 0), params)
	if downResult and downResult.Instance then
		if not findAncestorCharacter(downResult.Instance) then
			lastSafeCFrame = localHRP.CFrame
		end
	end
end

--// Helper: Mode-Aware Hug CFrame & Spin Overlap
local function computeHugCFrame(targetCF: CFrame, dt: number): CFrame
	if currentMode == "Front" then
		return targetCF * CONFIG.FrontOffset
	elseif currentMode == "Back" then
		return targetCF * CONFIG.BackOffset
	elseif currentMode == "HeadRide" then
		return targetCF * CONFIG.HeadRideOffset
	elseif currentMode == "Orbit" then
		orbitAngle = (orbitAngle + CONFIG.OrbitSpeed * dt) % (math.pi * 2)
		local relPos = Vector3.new(math.cos(orbitAngle) * CONFIG.OrbitRadius, 0.25, math.sin(orbitAngle) * CONFIG.OrbitRadius)
		return targetCF * CFrame.lookAt(relPos, Vector3.new(0, 0.25, 0))
	else
		-- UpsideDown
		return targetCF * CONFIG.UpsideDownOffset
	end
end

local function computeSpinCFrame(targetCF: CFrame, overlap: number, dt: number): CFrame
	local offsetVec: Vector3
	if currentMode == "Back" then
		offsetVec = Vector3.new(0, 0, overlap)
	elseif currentMode == "HeadRide" then
		offsetVec = Vector3.new(0, 1.55, 0)
	elseif currentMode == "Orbit" then
		orbitAngle = (orbitAngle + CONFIG.OrbitSpeed * 1.85 * dt) % (math.pi * 2)
		local r = math.max(overlap, 0.24)
		offsetVec = Vector3.new(math.cos(orbitAngle) * r, 0, math.sin(orbitAngle) * r)
	elseif currentMode == "UpsideDown" then
		offsetVec = Vector3.new(0, 0.15, -overlap)
	else
		-- Front
		offsetVec = Vector3.new(0, 0, -overlap)
	end

	if currentMode == "UpsideDown" then
		return targetCF * CFrame.new(offsetVec) * CFrame.Angles(0, spinAngle, math.pi)
	end
	return targetCF * CFrame.new(offsetVec) * CFrame.Angles(0, spinAngle, 0)
end

--// PreSimulation Loop: Motor6D.Transform + Physics + Collision + Void-Save Guard
RunService.PreSimulation:Connect(function(dt: number)
	if not isHugging then
		return
	end

	local localChar = localPlayer.Character
	local localHum, localHRP = getCharacterParts(localChar)
	local targetHum, targetHRP = getCharacterParts(hugTarget)

	if
		not localChar
		or localChar ~= activeHuggerChar
		or not localHum
		or not localHRP
		or not targetHum
		or not targetHRP
		or localHum.Health <= 0
		or targetHum.Health <= 0
	then
		stopHug(false)
		return
	end

	-- Pre-physics Auto Void-Save (triggers BEFORE we ever follow a falling target into the void)
	if voidSaveEnabled then
		local effectiveVoidY = math.max(CONFIG.VoidY, Workspace.FallenPartsDestroyHeight + 25)
		if targetHRP.Position.Y <= effectiveVoidY or targetHRP.AssemblyLinearVelocity.Y <= CONFIG.VoidDropVelocity then
			teleportToSafeLedge("VOID SAVED!", Color3.fromRGB(0, 240, 255))
			return
		end
	end

	-- Override Animator's Motor6D.Transform on cached arm joints (guarded by EvaluationThrottled)
	local throttled = false
	if cachedAnimator and cachedAnimator.Parent then
		local ok, isThrottled = pcall(function()
			return (cachedAnimator :: any).EvaluationThrottled
		end)
		if ok and isThrottled == true then
			throttled = true
		end
	end

	if not throttled then
		for _, motor in cachedArmMotors do
			if motor.Parent then
				motor.Transform = CFrame.new()
			end
		end
	end

	-- Enforce non-HRP collision disable when not spinning (prevents Humanoid re-enabling Torso/Head collision)
	if spinTier == "OFF" then
		for _, entry in savedParts do
			if not entry.IsHRP and entry.Part and entry.Part.Parent and entry.Part.CanCollide then
				entry.Part.CanCollide = false
			end
		end
	end

	-- Suppress local locomotion fighting while attached
	localHum.AutoRotate = false
	localHum:Move(Vector3.zero)

	local clampedDt = math.min(dt, 0.05)
	local targetCF = targetHRP.CFrame
	local targetVel = targetHRP.AssemblyLinearVelocity
	-- Cancel 1-step gravity sag cleanly over PreSimulation -> physics step
	local antiGrav = Vector3.new(0, Workspace.Gravity * clampedDt * 0.5, 0)

	if spinTier ~= "OFF" then
		local tierCfg = SPIN_TIER_CONFIG[spinTier]
		spinAngle = (spinAngle + tierCfg.Speed * clampedDt) % (math.pi * 2)

		local bumpDir = Vector3.new(math.cos(spinAngle), 0.16, math.sin(spinAngle))
		localHRP.CFrame = computeSpinCFrame(targetCF, tierCfg.Overlap, clampedDt)
		localHRP.AssemblyLinearVelocity = targetVel + antiGrav + bumpDir * tierCfg.LinearBurst

		if spinTier == "HYPER" then
			localHRP.AssemblyAngularVelocity = Vector3.new(
				tierCfg.AngularBurst * 0.25,
				tierCfg.AngularBurst,
				tierCfg.AngularBurst * 0.25
			)
		else
			localHRP.AssemblyAngularVelocity = Vector3.new(0, tierCfg.AngularBurst, 0)
		end
	else
		localHRP.CFrame = computeHugCFrame(targetCF, clampedDt)
		localHRP.AssemblyLinearVelocity = targetVel + antiGrav
		localHRP.AssemblyAngularVelocity = Vector3.zero
	end
end)

--// PostSimulation Loop: Safe Ledge Sampling, Auto-Hug, State-Diffed HUD, ESP & Player Drawer
local lastHudRefresh = 0
local lastDrawerRefresh = 0
local lastEspRefresh = 0
local lastLedgeSample = 0
local lastFocusedCandidate: Model? = nil

-- State diff cache to prevent redundant GUI writes
local uiCache = {
	modeText = "",
	modeColor = Color3.new(),
	statusText = "",
	statusColor = Color3.new(),
	dotColor = Color3.new(),
	unlockVisible = false,
	unlockTouchMode = false,
	hugText = "",
	hugColor = Color3.new(),
	hugAutoColor = true,
	spinText = "",
	spinColor = Color3.new(),
	spinAutoColor = false,
	snapText = "",
	snapColor = Color3.new(),
	snapAutoColor = false,
	voidText = "",
	voidColor = Color3.new(),
	autoText = "",
	autoColor = Color3.new(),
	espText = "",
	espColor = Color3.new(),
	cycleText = "",
}

local function setButtonState(
	btn: TextButton,
	textKey: string,
	colorKey: string,
	autoKey: string?,
	textVal: string,
	colorVal: Color3,
	autoVal: boolean?
)
	if (uiCache :: any)[textKey] ~= textVal then
		(uiCache :: any)[textKey] = textVal
		btn.Text = textVal
	end
	if (uiCache :: any)[colorKey] ~= colorVal then
		(uiCache :: any)[colorKey] = colorVal
		btn.BackgroundColor3 = colorVal
	end
	if autoKey ~= nil and autoVal ~= nil and (uiCache :: any)[autoKey] ~= autoVal then
		(uiCache :: any)[autoKey] = autoVal
		btn.AutoButtonColor = autoVal
	end
end

RunService.PostSimulation:Connect(function()
	local now = os.clock()

	-- 1. Sample safe grounded ledge continuously when not hugging
	if (now - lastLedgeSample) >= CONFIG.SafeLedgeSampleInterval then
		lastLedgeSample = now
		sampleSafeLedge()
	end

	-- 2. Auto-Hug Magnet check + Throttled HUD & World Indicator Refresh
	if (now - lastHudRefresh) >= CONFIG.HudRefreshInterval then
		lastHudRefresh = now

		local hugHint = getHint("Hug")
		local modeHint = getHint("Mode")
		local spinHint = getHint("Spin")
		local snapHint = getHint("Snap")
		local cycleHint = getHint("Cycle")

		-- Auto-Hug trigger (respects grace period after manual release/jump)
		if autoHugEnabled and not isHugging and (now - lastReleaseClock) >= CONFIG.AutoHugCooldown then
			local autoTarget: Model? = nil
			if lockedTarget then
				local ok, _, dist = isValidCandidate(lockedTarget)
				if ok and dist and dist <= CONFIG.HugRange then
					autoTarget = lockedTarget
				end
			end
			if not autoTarget then
				local nearModel, _, nearDist = findNearestInRangeTarget()
				if nearModel and nearDist and nearDist <= CONFIG.HugRange then
					autoTarget = nearModel
				end
			end
			if autoTarget then
				startHug(autoTarget, true)
			end
		end

		-- Static/Toggle buttons
		local modeText = string.format("%s%s", HUG_MODE_LABELS[currentMode], modeHint)
		setButtonState(modeButton, "modeText", "modeColor", nil, "MODE: " .. modeText, Color3.fromRGB(46, 94, 194))

		local hasSafeLedge = lastSafeCFrame ~= nil
		setButtonState(
			snapButton,
			"snapText",
			"snapColor",
			"snapAutoColor",
			"SNAP" .. snapHint,
			if hasSafeLedge then Color3.fromRGB(34, 132, 204) else Color3.fromRGB(50, 56, 70),
			hasSafeLedge
		)

		setButtonState(
			voidSaveButton,
			"voidText",
			"voidColor",
			nil,
			if voidSaveEnabled then "VOID: ON" else "VOID: OFF",
			if voidSaveEnabled then Color3.fromRGB(16, 148, 172) else Color3.fromRGB(56, 62, 76)
		)

		setButtonState(
			autoHugButton,
			"autoText",
			"autoColor",
			nil,
			if autoHugEnabled then "AUTO: ON" else "AUTO: OFF",
			if autoHugEnabled then Color3.fromRGB(0, 162, 118) else Color3.fromRGB(46, 52, 68)
		)

		setButtonState(
			espButton,
			"espText",
			"espColor",
			nil,
			if espEnabled then "ESP: ON" else "ESP: OFF",
			if espEnabled then Color3.fromRGB(58, 108, 198) else Color3.fromRGB(46, 52, 68)
		)

		local nextCycleText = "NEXT" .. cycleHint
		if uiCache.cycleText ~= nextCycleText then
			uiCache.cycleText = nextCycleText
			cycleButton.Text = nextCycleText
		end

		local showUnlock = lockedTarget ~= nil and not isHugging
		local isTouch = currentInputMode == "Touch"
		if uiCache.unlockVisible ~= showUnlock or uiCache.unlockTouchMode ~= isTouch then
			uiCache.unlockVisible = showUnlock
			uiCache.unlockTouchMode = isTouch
			unlockBtn.Visible = showUnlock
			local rightReserve = if isTouch then 90 else 80
			statusLabel.Size = if showUnlock then UDim2.new(1, -rightReserve, 1, 0) else UDim2.new(1, -15, 1, 0)
		end

		-- Active Hug vs Targeting States
		if isHugging and hugTarget then
			lastFocusedCandidate = nil
			local displayName = getDisplayName(hugTarget)
			local newStatus = "HUGGING: " .. displayName
			local statusCol = Color3.fromRGB(110, 255, 195)
			if uiCache.statusText ~= newStatus then
				uiCache.statusText = newStatus
				statusLabel.Text = newStatus
			end
			if uiCache.statusColor ~= statusCol then
				uiCache.statusColor = statusCol
				statusLabel.TextColor3 = statusCol
			end
			if uiCache.dotColor ~= statusCol then
				uiCache.dotColor = statusCol
				statusDot.BackgroundColor3 = statusCol
			end

			setButtonState(
				hugButton,
				"hugText",
				"hugColor",
				"hugAutoColor",
				"RELEASE" .. hugHint,
				Color3.fromRGB(215, 58, 72),
				true
			)

			local tierCfg = SPIN_TIER_CONFIG[spinTier]
			setButtonState(
				spinButton,
				"spinText",
				"spinColor",
				"spinAutoColor",
				"SPIN: " .. tierCfg.Label .. spinHint,
				tierCfg.Color,
				true
			)

			if targetHighlight.Enabled then
				targetHighlight.Enabled = false
				targetHighlight.Adornee = nil
			end
			if targetBillboard.Enabled then
				targetBillboard.Enabled = false
				targetBillboard.Adornee = nil
			end
		else
			local candidate, _, dist = findBestTarget()
			lastFocusedCandidate = candidate

			-- Check if another closer target is in hug range while locked target is far
			local fallbackNearModel: Model? = nil
			if candidate and dist and dist > CONFIG.HugRange and lockedTarget == candidate then
				local nearModel = findNearestInRangeTarget()
				fallbackNearModel = nearModel
			end

			setButtonState(
				spinButton,
				"spinText",
				"spinColor",
				"spinAutoColor",
				"SPIN: OFF" .. spinHint,
				Color3.fromRGB(50, 56, 70),
				false
			)

			if candidate and dist then
				local inRange = dist <= CONFIG.HugRange
				local isLocked = lockedTarget == candidate
				local prefix = if isLocked then "LOCK: " else "NEAR: "
				local newStatus = string.format("%s%s (%.1fm)", prefix, getDisplayName(candidate), dist)
				local statusCol = if isLocked
					then Color3.fromRGB(255, 214, 96)
					elseif inRange then Color3.fromRGB(145, 250, 215)
					else Color3.fromRGB(225, 195, 130)

				if uiCache.statusText ~= newStatus then
					uiCache.statusText = newStatus
					statusLabel.Text = newStatus
				end
				if uiCache.statusColor ~= statusCol then
					uiCache.statusColor = statusCol
					statusLabel.TextColor3 = statusCol
				end
				if uiCache.dotColor ~= statusCol then
					uiCache.dotColor = statusCol
					statusDot.BackgroundColor3 = statusCol
				end

				if inRange then
					setButtonState(
						hugButton,
						"hugText",
						"hugColor",
						"hugAutoColor",
						"HUG" .. hugHint,
						Color3.fromRGB(0, 178, 132),
						true
					)
				elseif fallbackNearModel then
					setButtonState(
						hugButton,
						"hugText",
						"hugColor",
						"hugAutoColor",
						"HUG NEAREST" .. hugHint,
						Color3.fromRGB(0, 158, 138),
						true
					)
				else
					setButtonState(
						hugButton,
						"hugText",
						"hugColor",
						"hugAutoColor",
						"MOVE CLOSER",
						Color3.fromRGB(64, 70, 86),
						false
					)
				end

				-- Update World Highlight + Overhead Billboard Tag
				local accent = if isLocked
					then Color3.fromRGB(255, 196, 48)
					elseif inRange then Color3.fromRGB(0, 232, 172)
					else Color3.fromRGB(145, 162, 190)

				if targetHighlight.Adornee ~= candidate then
					targetHighlight.Adornee = candidate
				end
				if targetHighlight.FillColor ~= accent then
					targetHighlight.FillColor = accent
				end
				if not targetHighlight.Enabled then
					targetHighlight.Enabled = true
				end

				local headInst = candidate:FindFirstChild("Head") or candidate:FindFirstChild("HumanoidRootPart")
				if headInst and headInst:IsA("BasePart") then
					if targetBillboard.Adornee ~= headInst then
						targetBillboard.Adornee = headInst
					end
					if tagStroke.Color ~= accent then
						tagStroke.Color = accent
					end
					local badge = if isLocked then "[LOCKED] " else ""
					local pillText = string.format("%s%s • %.1fm", badge, getDisplayName(candidate), dist)
					if tagPill.Text ~= pillText then
						tagPill.Text = pillText
					end
					if not targetBillboard.Enabled then
						targetBillboard.Enabled = true
					end
				else
					targetBillboard.Enabled = false
				end
			else
				local idleMsg = if currentInputMode == "Touch" then "TAP PLAYER TO LOCK" else "NO TARGET IN RANGE"
				local idleCol = Color3.fromRGB(145, 160, 185)
				if uiCache.statusText ~= idleMsg then
					uiCache.statusText = idleMsg
					statusLabel.Text = idleMsg
				end
				if uiCache.statusColor ~= idleCol then
					uiCache.statusColor = idleCol
					statusLabel.TextColor3 = idleCol
				end
				if uiCache.dotColor ~= idleCol then
					uiCache.dotColor = idleCol
					statusDot.BackgroundColor3 = idleCol
				end

				setButtonState(
					hugButton,
					"hugText",
					"hugColor",
					"hugAutoColor",
					"HUG" .. hugHint,
					Color3.fromRGB(50, 56, 70),
					false
				)

				if targetHighlight.Enabled then
					targetHighlight.Enabled = false
					targetHighlight.Adornee = nil
				end
				if targetBillboard.Enabled then
					targetBillboard.Enabled = false
					targetBillboard.Adornee = nil
				end
			end
		end
	end

	-- 3. Throttled ESP Refresh
	if espEnabled and (now - lastEspRefresh) >= CONFIG.EspRefreshInterval then
		lastEspRefresh = now
		updateESPTags(lastFocusedCandidate)
	end

	-- 4. Throttled Player Picker Drawer & Count Refresh
	if (now - lastDrawerRefresh) >= CONFIG.DrawerRefreshInterval then
		lastDrawerRefresh = now
		refreshPlayerDrawer()
	end
end)
