--!strict
-- StarterPlayer/StarterPlayerScripts/HugController.client.lua
-- v2.0 OP Troll Tower Hug Client Controller (R6 + R15, PC + Mobile + Gamepad).
-- 100% synced with ReplicatedStorage/HugConfig.lua.

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local HapticService = game:GetService("HapticService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui

local HugConfig = require(ReplicatedStorage:WaitForChild("HugConfig") :: ModuleScript)
type HugMode = "Front" | "Back" | "HeadRide" | "Orbit" | "UpsideDown" | "Carry"
type NotifyKind = "Info" | "Warn" | "Success"
type PreferredInputKind = "Touch" | "Gamepad" | "KeyboardAndMouse"
type PoseKind = "Hug" | "Carry"

--// Remotes (exact names from HugConfig.Remotes)
local remotesFolder = ReplicatedStorage:WaitForChild(HugConfig.RemotesFolderName)
local RequestHugRemote = remotesFolder:WaitForChild(HugConfig.Remotes.RequestHug) :: RemoteEvent
local SwitchHugModeRemote = remotesFolder:WaitForChild(HugConfig.Remotes.SwitchHugMode) :: RemoteEvent
local TrollYeetRemote = remotesFolder:WaitForChild(HugConfig.Remotes.TrollYeet) :: RemoteEvent
local SuplexSlamRemote = remotesFolder:WaitForChild(HugConfig.Remotes.SuplexSlam) :: RemoteEvent
local LedgeSwapRemote = remotesFolder:WaitForChild(HugConfig.Remotes.LedgeSwap) :: RemoteEvent
local ToggleShieldRemote = remotesFolder:WaitForChild(HugConfig.Remotes.ToggleShield) :: RemoteEvent
local ToggleVoidSaveRemote = remotesFolder:WaitForChild(HugConfig.Remotes.ToggleVoidSave) :: RemoteEvent
local HugStateChangedRemote = remotesFolder:WaitForChild(HugConfig.Remotes.HugStateChanged) :: RemoteEvent

--// Constants
local DOCK_MARGIN = 8
local DOUBLE_TAP_WINDOW = 0.35
local CLICK_MAX_DISTANCE = 8
local CLICK_MAX_DURATION = 0.35
local RAYCAST_MAX_DISTANCE = 150
local RAYCAST_MAX_PASSES = 8
local DRAWER_REFRESH_INTERVAL = 0.25
local ESP_REFRESH_INTERVAL = 0.2

local COLOR_BG_DOCK = Color3.fromRGB(14, 17, 25)
local COLOR_BG_HEADER = Color3.fromRGB(22, 27, 40)
local COLOR_BG_DISABLED = Color3.fromRGB(54, 60, 74)
local COLOR_HUG_READY = Color3.fromRGB(0, 178, 132)
local COLOR_HUG_RELEASE = Color3.fromRGB(218, 56, 72)
local COLOR_MODE = Color3.fromRGB(52, 102, 208)
local COLOR_YEET_ACTIVE = Color3.fromRGB(242, 122, 28)
local COLOR_SLAM_ACTIVE = Color3.fromRGB(224, 46, 106)
local COLOR_SWAP_ACTIVE = Color3.fromRGB(48, 192, 224)
local COLOR_SHIELD_ON = Color3.fromRGB(56, 152, 245)
local COLOR_VOIDSAVE_ON = Color3.fromRGB(36, 172, 126)
local COLOR_AUTOHUG_ON = Color3.fromRGB(168, 88, 245)
local COLOR_ESP_ON = Color3.fromRGB(224, 172, 36)

--// Client Runtime State
local currentMode: HugMode = HugConfig.ModeOrder[1]
local currentInputMode: PreferredInputKind = HugConfig.GetPreferredInput(UserInputService)

local isHugging = false
local isCarrying = false
local isVictim = false
local isCarriedVictim = false
local victimHuggerChar: Model? = nil
local activeTarget: Model? = nil
local lockedTarget: Model? = nil
local displayedCandidate: Model? = nil

local shieldEnabled: boolean = HugConfig.Shield.DefaultEnabled
local voidSaveEnabled: boolean = HugConfig.VoidSave.DefaultEnabled
local autoHugEnabled = false
local espEnabled = false
local isMinimized = false
local isDrawerOpen = false

-- Cooldown & debounce timestamps (os.clock)
local hugStartedAt = 0
local lastHugRequestAt = -10
local lastModeSwitchAt = -10
local lastYeetAt = -10
local lastSuplexAt = -10
local lastSwapAt = -10
local lastShieldToggleAt = -10
local lastVoidSaveToggleAt = -10
local lastJumpDetachAt = -10
local lastAutoHugAttemptAt = -10
local lastDetachAt = -10

-- Physics & VFX auxiliary state
local tumbleToken = 0
local pendingImpulseVelocity: Vector3? = nil
local pendingImpulseAngular: Vector3? = nil
local pendingImpulseFrames = 0
local cameraShakeEndAt = 0
local cameraShakeDuration = 0.001
local cameraShakeIntensity = 0
local cameraShakeApplied = false

-- Drag & responsive layout state
local hasUserDragged = false
local isDragging = false
local activeDragInput: InputObject? = nil
local dragEndConn: RBXScriptConnection? = nil
local dragStartMouse = Vector2.zero
local dragStartPos = Vector2.zero
local lastHeaderTapAt = 0

-- Mouse click-vs-drag tracker
local mouseDownPos: Vector2? = nil
local mouseDownAt = 0

-- Throttling timers
local lastDrawerRefreshAt = 0
local lastESPRefreshAt = 0

--// Candidate Tracking (Players + Tagged HuggableNPCs + Top-Level Workspace Rigs)
local workspaceCandidates: { [Model]: boolean } = {}
local taggedNPCs: { [Model]: boolean } = {}

local function trackWorkspaceCandidate(inst: Instance)
	if inst:IsA("Model") and not Players:GetPlayerFromCharacter(inst) then
		if inst:FindFirstChildOfClass("Humanoid") then
			workspaceCandidates[inst] = true
		end
	end
end

for _, child in Workspace:GetChildren() do
	trackWorkspaceCandidate(child)
end

Workspace.ChildAdded:Connect(function(child: Instance)
	task.defer(trackWorkspaceCandidate, child)
end)

Workspace.ChildRemoved:Connect(function(child: Instance)
	if child:IsA("Model") then
		workspaceCandidates[child] = nil
	end
end)

local function trackTaggedNPC(inst: Instance)
	if inst:IsA("Model") then
		taggedNPCs[inst] = true
	end
end

for _, tagged in CollectionService:GetTagged(HugConfig.Tags.HuggableNPC) do
	trackTaggedNPC(tagged)
end

CollectionService:GetInstanceAddedSignal(HugConfig.Tags.HuggableNPC):Connect(trackTaggedNPC)
CollectionService:GetInstanceRemovedSignal(HugConfig.Tags.HuggableNPC):Connect(function(inst: Instance)
	if inst:IsA("Model") then
		taggedNPCs[inst] = nil
	end
end)

--// Character Motor6D & Animator Cache (for PreSimulation Transform poses)
type RigCache = {
	Character: Model,
	Humanoid: Humanoid?,
	Animator: Animator?,
	RigKey: "R6" | "R15",
	Motors: { [string]: Motor6D },
	Connections: { RBXScriptConnection },
}

local rigCaches: { [Model]: RigCache } = {}

local R6_MOTOR_BY_NAME: { [string]: string } = {}
for jointKey, motorName in HugConfig.MotorNameMap.R6 do
	R6_MOTOR_BY_NAME[motorName] = jointKey
end

local R15_MOTOR_BY_NAME: { [string]: string } = {}
for jointKey, motorName in HugConfig.MotorNameMap.R15 do
	R15_MOTOR_BY_NAME[motorName] = jointKey
end

local function inspectDescendantForCache(cache: RigCache, desc: Instance)
	if desc:IsA("Humanoid") then
		cache.Humanoid = desc
		cache.RigKey = if desc.RigType == Enum.HumanoidRigType.R6 then "R6" else "R15"
		local anim = desc:FindFirstChildOfClass("Animator")
		if anim then
			cache.Animator = anim
		end
	elseif desc:IsA("Animator") then
		cache.Animator = desc
	elseif desc:IsA("Motor6D") then
		local r6Key = R6_MOTOR_BY_NAME[desc.Name]
		if r6Key then
			cache.Motors[r6Key] = desc
		end
		local r15Key = R15_MOTOR_BY_NAME[desc.Name]
		if r15Key then
			cache.Motors[r15Key] = desc
		end
	end
end

local function unregisterCharacterCache(char: Model)
	local cache = rigCaches[char]
	if not cache then
		return
	end
	for _, conn in cache.Connections do
		conn:Disconnect()
	end
	rigCaches[char] = nil
end

local function registerCharacterCache(char: Model)
	unregisterCharacterCache(char)

	local cache: RigCache = {
		Character = char,
		Humanoid = nil,
		Animator = nil,
		RigKey = "R15",
		Motors = {},
		Connections = {},
	}
	rigCaches[char] = cache

	for _, desc in char:GetDescendants() do
		inspectDescendantForCache(cache, desc)
	end

	table.insert(
		cache.Connections,
		char.DescendantAdded:Connect(function(desc: Instance)
			inspectDescendantForCache(cache, desc)
		end)
	)

	table.insert(
		cache.Connections,
		char.DescendantRemoving:Connect(function(desc: Instance)
			if desc == cache.Animator then
				cache.Animator = nil
			elseif desc:IsA("Motor6D") then
				for jointKey, motor in cache.Motors do
					if motor == desc then
						cache.Motors[jointKey] = nil
					end
				end
			end
		end)
	)

	table.insert(
		cache.Connections,
		char.AncestryChanged:Connect(function(_, parent)
			if not parent then
				unregisterCharacterCache(char)
			end
		end)
	)
end

local playerCharConns: { [Player]: { RBXScriptConnection } } = {}

local function hookPlayerRigCache(plr: Player)
	if playerCharConns[plr] then
		return
	end
	local conns: { RBXScriptConnection } = {}
	playerCharConns[plr] = conns

	if plr.Character then
		registerCharacterCache(plr.Character)
	end

	table.insert(
		conns,
		plr.CharacterAdded:Connect(function(char: Model)
			registerCharacterCache(char)
		end)
	)
	table.insert(
		conns,
		plr.CharacterRemoving:Connect(function(char: Model)
			unregisterCharacterCache(char)
		end)
	)
end

for _, plr in Players:GetPlayers() do
	hookPlayerRigCache(plr)
end

Players.PlayerAdded:Connect(hookPlayerRigCache)
Players.PlayerRemoving:Connect(function(plr: Player)
	local conns = playerCharConns[plr]
	if conns then
		for _, conn in conns do
			conn:Disconnect()
		end
		playerCharConns[plr] = nil
	end
	if plr.Character then
		unregisterCharacterCache(plr.Character)
	end
end)

--// VFX Folder (excluded from raycasts)
local function getVFXFolder(): Folder
	local existing = Workspace:FindFirstChild("TrollTowerHugVFX")
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = "TrollTowerHugVFX"
	folder.Parent = Workspace
	return folder
end

--// Safe Haptic Feedback Helper (Mobile HapticEffect + Gamepad HapticService)
local touchHapticEffect: any = nil

local function triggerHaptic(intensity: number, duration: number, motor: Enum.VibrationMotor?)
	local vibMotor = motor or Enum.VibrationMotor.Small
	local clampedIntensity = math.clamp(intensity, 0.1, 1)
	local clampedDuration = math.clamp(duration, 0.03, 0.4)

	if currentInputMode == "Touch" and touchHapticEffect then
		pcall(function()
			touchHapticEffect.Type = if clampedIntensity >= 0.65
				then Enum.HapticEffectType.GameplayCollision
				else Enum.HapticEffectType.UIClick
			touchHapticEffect:Play()
		end)
		return
	end

	pcall(function()
		local gamepad = Enum.UserInputType.Gamepad1
		if HapticService:IsVibrationSupported(gamepad) and HapticService:IsMotorSupported(gamepad, vibMotor) then
			HapticService:SetMotor(gamepad, vibMotor, clampedIntensity)
			task.delay(clampedDuration, function()
				pcall(function()
					HapticService:SetMotor(gamepad, vibMotor, 0)
				end)
			end)
		end
	end)
end

--// Build Cross-Platform HUD (all world indicators parented cleanly under screenGui)
local existingGui = playerGui:FindFirstChild("TrollTowerHugHUD")
if existingGui then
	existingGui:Destroy()
end

-- Clean up any legacy v1 orphan world indicators
local legacyHighlight = playerGui:FindFirstChild("TrollTowerTargetHighlight")
if legacyHighlight then
	legacyHighlight:Destroy()
end
local legacyTag = playerGui:FindFirstChild("TrollTowerTargetTag")
if legacyTag then
	legacyTag:Destroy()
end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "TrollTowerHugHUD"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = playerGui

do
	local ok, eff = pcall(function()
		local inst = Instance.new("HapticEffect")
		inst.Name = "TrollTowerHaptic"
		inst.Parent = screenGui
		return inst
	end)
	if ok and eff then
		touchHapticEffect = eff
	end
end

-- Primary Target World Highlight + Overhead Billboard
local targetHighlight = Instance.new("Highlight")
targetHighlight.Name = "TrollTowerTargetHighlight"
targetHighlight.FillColor = HugConfig.VFX.ESP.InRangeColor
targetHighlight.OutlineColor = Color3.fromRGB(255, 255, 255)
targetHighlight.FillTransparency = 0.72
targetHighlight.OutlineTransparency = 0.08
targetHighlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
targetHighlight.Enabled = false
targetHighlight.Parent = screenGui

local targetBillboard = Instance.new("BillboardGui")
targetBillboard.Name = "TrollTowerTargetTag"
targetBillboard.Size = UDim2.fromOffset(196, 32)
targetBillboard.StudsOffset = Vector3.new(0, 3.35, 0)
targetBillboard.MaxDistance = 60
targetBillboard.AlwaysOnTop = true
targetBillboard.Enabled = false
targetBillboard.Parent = screenGui

local tagPill = Instance.new("TextLabel")
tagPill.Name = "TagPill"
tagPill.Size = UDim2.fromScale(1, 1)
tagPill.BackgroundColor3 = Color3.fromRGB(16, 20, 30)
tagPill.BackgroundTransparency = 0.14
tagPill.Font = Enum.Font.GothamBold
tagPill.TextSize = 13
tagPill.TextTruncate = Enum.TextTruncate.AtEnd
tagPill.TextColor3 = Color3.fromRGB(242, 248, 255)
tagPill.Text = ""
tagPill.Parent = targetBillboard

local tagCorner = Instance.new("UICorner")
tagCorner.CornerRadius = UDim.new(1, 0)
tagCorner.Parent = tagPill

local tagPadding = Instance.new("UIPadding")
tagPadding.PaddingLeft = UDim.new(0, 10)
tagPadding.PaddingRight = UDim.new(0, 10)
tagPadding.Parent = tagPill

local tagStroke = Instance.new("UIStroke")
tagStroke.Color = HugConfig.VFX.ESP.InRangeColor
tagStroke.Thickness = 1.6
tagStroke.Parent = tagPill

-- Local Shield Visual Highlight
local localShieldHighlight = Instance.new("Highlight")
localShieldHighlight.Name = "LocalShieldHighlight"
localShieldHighlight.FillColor = HugConfig.VFX.ShieldToggle.PrimaryColor
localShieldHighlight.OutlineColor = HugConfig.VFX.ShieldToggle.OutlineColor
localShieldHighlight.FillTransparency = HugConfig.VFX.ShieldToggle.FillTransparency
localShieldHighlight.OutlineTransparency = HugConfig.VFX.ShieldToggle.OutlineTransparency
localShieldHighlight.DepthMode = Enum.HighlightDepthMode.Occluded
localShieldHighlight.Enabled = false
localShieldHighlight.Parent = screenGui

-- ESP Container (pooled per-character Billboards)
local espFolder = Instance.new("Folder")
espFolder.Name = "ESPBillboards"
espFolder.Parent = screenGui

--// Toast Notification Banner (top-center)
local toastFrame = Instance.new("Frame")
toastFrame.Name = "ToastBanner"
toastFrame.AnchorPoint = Vector2.new(0.5, 0)
toastFrame.Position = UDim2.new(0.5, 0, 0, 14)
toastFrame.Size = UDim2.fromOffset(260, 34)
toastFrame.AutomaticSize = Enum.AutomaticSize.X
toastFrame.BackgroundColor3 = Color3.fromRGB(18, 22, 34)
toastFrame.BackgroundTransparency = 1
toastFrame.Visible = false
toastFrame.ZIndex = 20
toastFrame.Parent = screenGui

local toastCorner = Instance.new("UICorner")
toastCorner.CornerRadius = UDim.new(1, 0)
toastCorner.Parent = toastFrame

local toastStroke = Instance.new("UIStroke")
toastStroke.Color = Color3.fromRGB(70, 220, 175)
toastStroke.Thickness = 1.6
toastStroke.Transparency = 1
toastStroke.Parent = toastFrame

local toastPadding = Instance.new("UIPadding")
toastPadding.PaddingLeft = UDim.new(0, 16)
toastPadding.PaddingRight = UDim.new(0, 16)
toastPadding.Parent = toastFrame

local toastLabel = Instance.new("TextLabel")
toastLabel.Name = "ToastText"
toastLabel.Size = UDim2.new(0, 0, 1, 0)
toastLabel.AutomaticSize = Enum.AutomaticSize.X
toastLabel.BackgroundTransparency = 1
toastLabel.Font = Enum.Font.GothamBlack
toastLabel.TextSize = 13
toastLabel.TextColor3 = Color3.fromRGB(245, 250, 255)
toastLabel.TextTransparency = 1
toastLabel.Text = ""
toastLabel.ZIndex = 21
toastLabel.Parent = toastFrame

local toastToken = 0
local toastTweens: { Tween } = {}

local function cancelToastTweens()
	for _, tw in toastTweens do
		tw:Cancel()
	end
	table.clear(toastTweens)
end

local function showToast(message: string, kind: NotifyKind?, duration: number?)
	toastToken += 1
	local myToken = toastToken
	cancelToastTweens()

	local accent = Color3.fromRGB(85, 195, 255)
	if kind == "Success" then
		accent = Color3.fromRGB(65, 240, 175)
	elseif kind == "Warn" then
		accent = Color3.fromRGB(255, 168, 55)
	end

	toastLabel.Text = message
	toastStroke.Color = accent
	toastFrame.Visible = true
	toastFrame.BackgroundTransparency = 0.85
	toastStroke.Transparency = 0.85
	toastLabel.TextTransparency = 0.85

	local inInfo = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local t1 = TweenService:Create(toastFrame, inInfo, { BackgroundTransparency = 0.14 })
	local t2 = TweenService:Create(toastStroke, inInfo, { Transparency = 0.08 })
	local t3 = TweenService:Create(toastLabel, inInfo, { TextTransparency = 0 })
	table.insert(toastTweens, t1)
	table.insert(toastTweens, t2)
	table.insert(toastTweens, t3)
	t1:Play()
	t2:Play()
	t3:Play()

	local holdTime = duration or 1.65
	task.delay(holdTime, function()
		if toastToken ~= myToken then
			return
		end
		cancelToastTweens()
		local outInfo = TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		local o1 = TweenService:Create(toastFrame, outInfo, { BackgroundTransparency = 1 })
		local o2 = TweenService:Create(toastStroke, outInfo, { Transparency = 1 })
		local o3 = TweenService:Create(toastLabel, outInfo, { TextTransparency = 1 })
		table.insert(toastTweens, o1)
		table.insert(toastTweens, o2)
		table.insert(toastTweens, o3)
		o1:Play()
		o2:Play()
		o3:Play()
		o1.Completed:Connect(function()
			if toastToken == myToken then
				toastFrame.Visible = false
			end
		end)
	end)
end

--// Main Draggable + Collapsible Action Dock
local dockFrame = Instance.new("Frame")
dockFrame.Name = "ActionDock"
dockFrame.AnchorPoint = Vector2.new(1, 1)
dockFrame.Size = UDim2.new(0, 232, 0, 0)
dockFrame.AutomaticSize = Enum.AutomaticSize.Y
dockFrame.BackgroundColor3 = COLOR_BG_DOCK
dockFrame.BackgroundTransparency = 0.14
dockFrame.BorderSizePixel = 0
dockFrame.ClipsDescendants = false
dockFrame.Parent = screenGui

local dockScale = Instance.new("UIScale")
dockScale.Scale = 1
dockScale.Parent = dockFrame

local dockCorner = Instance.new("UICorner")
dockCorner.CornerRadius = UDim.new(0, 14)
dockCorner.Parent = dockFrame

local dockStroke = Instance.new("UIStroke")
dockStroke.Color = Color3.fromRGB(64, 82, 114)
dockStroke.Thickness = 1.5
dockStroke.Parent = dockFrame

local dockPadding = Instance.new("UIPadding")
dockPadding.PaddingTop = UDim.new(0, 7)
dockPadding.PaddingBottom = UDim.new(0, 7)
dockPadding.PaddingLeft = UDim.new(0, 8)
dockPadding.PaddingRight = UDim.new(0, 8)
dockPadding.Parent = dockFrame

local dockLayout = Instance.new("UIListLayout")
dockLayout.FillDirection = Enum.FillDirection.Vertical
dockLayout.SortOrder = Enum.SortOrder.LayoutOrder
dockLayout.Padding = UDim.new(0, 5)
dockLayout.Parent = dockFrame

-- Header Container separates drag area (left) from LIST / Minimize buttons (right)
local headerContainer = Instance.new("Frame")
headerContainer.Name = "HeaderContainer"
headerContainer.LayoutOrder = 1
headerContainer.Size = UDim2.new(1, 0, 0, 30)
headerContainer.BackgroundColor3 = COLOR_BG_HEADER
headerContainer.BackgroundTransparency = 0.1
headerContainer.BorderSizePixel = 0
headerContainer.Parent = dockFrame

local headerCorner = Instance.new("UICorner")
headerCorner.CornerRadius = UDim.new(0, 9)
headerCorner.Parent = headerContainer

-- TextButton drag area captures touch/mouse drags cleanly without leaking to camera pan
local headerBar = Instance.new("TextButton")
headerBar.Name = "DragHeader"
headerBar.Size = UDim2.new(1, -96, 1, 0)
headerBar.BackgroundTransparency = 1
headerBar.AutoButtonColor = false
headerBar.Text = ""
headerBar.Active = true
headerBar.Parent = headerContainer

local headerTitle = Instance.new("TextLabel")
headerTitle.Name = "Title"
headerTitle.Size = UDim2.new(1, -8, 1, 0)
headerTitle.Position = UDim2.fromOffset(8, 0)
headerTitle.BackgroundTransparency = 1
headerTitle.Font = Enum.Font.GothamBlack
headerTitle.TextSize = 11
headerTitle.TextXAlignment = Enum.TextXAlignment.Left
headerTitle.TextTruncate = Enum.TextTruncate.AtEnd
headerTitle.TextColor3 = Color3.fromRGB(205, 222, 248)
headerTitle.Text = "::: TROLL HUG v2"
headerTitle.Parent = headerBar

local function makeHeaderPill(name: string, width: number, posX: number, text: string, bg: Color3): TextButton
	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.AnchorPoint = Vector2.new(1, 0.5)
	btn.Position = UDim2.new(1, posX, 0.5, 0)
	btn.Size = UDim2.new(0, width, 1, -6)
	btn.BackgroundColor3 = bg
	btn.AutoButtonColor = true
	btn.Font = Enum.Font.GothamBlack
	btn.TextSize = 11
	btn.TextColor3 = Color3.fromRGB(245, 250, 255)
	btn.Text = text
	btn.ZIndex = 3
	btn.Parent = headerContainer

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = btn

	return btn
end

local minimizeButton = makeHeaderPill("MinimizeButton", 28, -4, "–", Color3.fromRGB(52, 62, 84))
local listButton = makeHeaderPill("ListButton", 56, -36, "LIST", Color3.fromRGB(56, 86, 152))

-- Body Container (hidden when minimized)
local bodyContainer = Instance.new("Frame")
bodyContainer.Name = "BodyContainer"
bodyContainer.LayoutOrder = 2
bodyContainer.Size = UDim2.new(1, 0, 0, 0)
bodyContainer.AutomaticSize = Enum.AutomaticSize.Y
bodyContainer.BackgroundTransparency = 1
bodyContainer.Parent = dockFrame

local bodyLayout = Instance.new("UIListLayout")
bodyLayout.FillDirection = Enum.FillDirection.Vertical
bodyLayout.SortOrder = Enum.SortOrder.LayoutOrder
bodyLayout.Padding = UDim.new(0, 5)
bodyLayout.Parent = bodyContainer

-- Status + Quick Target Cycle / Unlock Row
local statusRow = Instance.new("Frame")
statusRow.Name = "StatusRow"
statusRow.LayoutOrder = 1
statusRow.Size = UDim2.new(1, 0, 0, 24)
statusRow.BackgroundTransparency = 1
statusRow.Parent = bodyContainer

local statusLabel = Instance.new("TextLabel")
statusLabel.Name = "StatusLabel"
statusLabel.Size = UDim2.new(1, -82, 1, 0)
statusLabel.BackgroundTransparency = 1
statusLabel.Font = Enum.Font.GothamBold
statusLabel.TextSize = 11
statusLabel.TextXAlignment = Enum.TextXAlignment.Left
statusLabel.TextTruncate = Enum.TextTruncate.AtEnd
statusLabel.TextColor3 = Color3.fromRGB(170, 186, 212)
statusLabel.Text = "SCANNING..."
statusLabel.Parent = statusRow

local unlockButton = Instance.new("TextButton")
unlockButton.Name = "UnlockButton"
unlockButton.AnchorPoint = Vector2.new(1, 0.5)
unlockButton.Position = UDim2.new(1, -50, 0.5, 0)
unlockButton.Size = UDim2.new(0, 26, 1, -2)
unlockButton.BackgroundColor3 = Color3.fromRGB(185, 78, 52)
unlockButton.AutoButtonColor = true
unlockButton.Font = Enum.Font.GothamBlack
unlockButton.TextSize = 11
unlockButton.TextColor3 = Color3.fromRGB(255, 255, 255)
unlockButton.Text = "X"
unlockButton.Visible = false
unlockButton.Parent = statusRow

local unlockCorner = Instance.new("UICorner")
unlockCorner.CornerRadius = UDim.new(0, 6)
unlockCorner.Parent = unlockButton

local cycleButton = Instance.new("TextButton")
cycleButton.Name = "CycleButton"
cycleButton.AnchorPoint = Vector2.new(1, 0.5)
cycleButton.Position = UDim2.new(1, 0, 0.5, 0)
cycleButton.Size = UDim2.new(0, 46, 1, -2)
cycleButton.BackgroundColor3 = Color3.fromRGB(48, 60, 84)
cycleButton.AutoButtonColor = true
cycleButton.Font = Enum.Font.GothamBold
cycleButton.TextSize = 10
cycleButton.TextColor3 = Color3.fromRGB(235, 244, 255)
cycleButton.Text = "NEXT"
cycleButton.Parent = statusRow

local cycleCorner = Instance.new("UICorner")
cycleCorner.CornerRadius = UDim.new(0, 6)
cycleCorner.Parent = cycleButton

-- Button builder with optional cooldown progress bar
local function makeActionButton(
	parent: Instance,
	name: string,
	order: number,
	size: UDim2,
	text: string,
	bgColor: Color3,
	textSize: number
): TextButton
	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.LayoutOrder = order
	btn.Size = size
	btn.BackgroundColor3 = bgColor
	btn.AutoButtonColor = true
	btn.ClipsDescendants = true
	btn.Font = Enum.Font.GothamBlack
	btn.TextSize = textSize
	btn.TextColor3 = Color3.fromRGB(255, 255, 255)
	btn.Text = text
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

-- Primary HUG / RELEASE button with embedded Cooldown Progress Fill Bar
local hugButton = makeActionButton(
	bodyContainer,
	"HugButton",
	2,
	UDim2.new(1, 0, 0, 44),
	"HUG",
	COLOR_HUG_READY,
	14
)

local hugCooldownFill = Instance.new("Frame")
hugCooldownFill.Name = "CooldownFill"
hugCooldownFill.AnchorPoint = Vector2.new(0, 1)
hugCooldownFill.Position = UDim2.new(0, 0, 1, 0)
hugCooldownFill.Size = UDim2.new(0, 0, 0, 4)
hugCooldownFill.BackgroundColor3 = Color3.fromRGB(255, 225, 110)
hugCooldownFill.BackgroundTransparency = 0.1
hugCooldownFill.BorderSizePixel = 0
hugCooldownFill.Visible = false
hugCooldownFill.ZIndex = 3
hugCooldownFill.Parent = hugButton

-- Full-width MODE button
local modeButton = makeActionButton(
	bodyContainer,
	"ModeButton",
	3,
	UDim2.new(1, 0, 0, 36),
	"MODE: FRONT",
	COLOR_MODE,
	13
)

-- 3-Column OP Troll Action Row: YEET | SLAM | SWAP
local opRow = Instance.new("Frame")
opRow.Name = "OPActionRow"
opRow.LayoutOrder = 4
opRow.Size = UDim2.new(1, 0, 0, 40)
opRow.BackgroundTransparency = 1
opRow.Parent = bodyContainer

local opRowLayout = Instance.new("UIListLayout")
opRowLayout.FillDirection = Enum.FillDirection.Horizontal
opRowLayout.SortOrder = Enum.SortOrder.LayoutOrder
opRowLayout.Padding = UDim.new(0, 5)
opRowLayout.Parent = opRow

local yeetButton = makeActionButton(
	opRow,
	"YeetButton",
	1,
	UDim2.new(1 / 3, -3.34, 1, 0),
	"YEET",
	COLOR_BG_DISABLED,
	12
)
local slamButton = makeActionButton(
	opRow,
	"SlamButton",
	2,
	UDim2.new(1 / 3, -3.34, 1, 0),
	"SLAM",
	COLOR_BG_DISABLED,
	12
)
local swapButton = makeActionButton(
	opRow,
	"SwapButton",
	3,
	UDim2.new(1 / 3, -3.34, 1, 0),
	"SWAP",
	COLOR_BG_DISABLED,
	12
)

-- Bottom Utility Row 1: SHIELD | VOID-SAVE
local utilRow1 = Instance.new("Frame")
utilRow1.Name = "UtilityRow1"
utilRow1.LayoutOrder = 5
utilRow1.Size = UDim2.new(1, 0, 0, 30)
utilRow1.BackgroundTransparency = 1
utilRow1.Parent = bodyContainer

local utilLayout1 = Instance.new("UIListLayout")
utilLayout1.FillDirection = Enum.FillDirection.Horizontal
utilLayout1.SortOrder = Enum.SortOrder.LayoutOrder
utilLayout1.Padding = UDim.new(0, 5)
utilLayout1.Parent = utilRow1

local shieldButton = makeActionButton(
	utilRow1,
	"ShieldButton",
	1,
	UDim2.new(0.5, -2.5, 1, 0),
	"SHIELD: OFF",
	COLOR_BG_DISABLED,
	10
)
local voidSaveButton = makeActionButton(
	utilRow1,
	"VoidSaveButton",
	2,
	UDim2.new(0.5, -2.5, 1, 0),
	"AUTO-SAVE: ON",
	COLOR_VOIDSAVE_ON,
	10
)

-- Bottom Utility Row 2: AUTO-HUG | ESP
local utilRow2 = Instance.new("Frame")
utilRow2.Name = "UtilityRow2"
utilRow2.LayoutOrder = 6
utilRow2.Size = UDim2.new(1, 0, 0, 30)
utilRow2.BackgroundTransparency = 1
utilRow2.Parent = bodyContainer

local utilLayout2 = Instance.new("UIListLayout")
utilLayout2.FillDirection = Enum.FillDirection.Horizontal
utilLayout2.SortOrder = Enum.SortOrder.LayoutOrder
utilLayout2.Padding = UDim.new(0, 5)
utilLayout2.Parent = utilRow2

local autoHugButton = makeActionButton(
	utilRow2,
	"AutoHugButton",
	1,
	UDim2.new(0.5, -2.5, 1, 0),
	"AUTO-HUG: OFF",
	COLOR_BG_DISABLED,
	10
)
local espButton = makeActionButton(
	utilRow2,
	"ESPButton",
	2,
	UDim2.new(0.5, -2.5, 1, 0),
	"ESP: OFF",
	COLOR_BG_DISABLED,
	10
)

--// Collapsible Player Picker Drawer (anchored cleanly beside dockFrame)
local drawerFrame = Instance.new("Frame")
drawerFrame.Name = "PlayerPickerDrawer"
drawerFrame.AnchorPoint = Vector2.new(1, 1)
drawerFrame.Position = UDim2.new(0, -8, 1, 0)
drawerFrame.Size = UDim2.fromOffset(220, 260)
drawerFrame.BackgroundColor3 = COLOR_BG_DOCK
drawerFrame.BackgroundTransparency = 0.1
drawerFrame.BorderSizePixel = 0
drawerFrame.Visible = false
drawerFrame.ZIndex = 10
drawerFrame.Parent = dockFrame

local drawerCorner = Instance.new("UICorner")
drawerCorner.CornerRadius = UDim.new(0, 12)
drawerCorner.Parent = drawerFrame

local drawerStroke = Instance.new("UIStroke")
drawerStroke.Color = Color3.fromRGB(68, 92, 134)
drawerStroke.Thickness = 1.5
drawerStroke.Parent = drawerFrame

local drawerPadding = Instance.new("UIPadding")
drawerPadding.PaddingTop = UDim.new(0, 8)
drawerPadding.PaddingBottom = UDim.new(0, 8)
drawerPadding.PaddingLeft = UDim.new(0, 8)
drawerPadding.PaddingRight = UDim.new(0, 8)
drawerPadding.Parent = drawerFrame

local drawerHeader = Instance.new("Frame")
drawerHeader.Name = "DrawerHeader"
drawerHeader.Size = UDim2.new(1, 0, 0, 24)
drawerHeader.BackgroundTransparency = 1
drawerHeader.ZIndex = 11
drawerHeader.Parent = drawerFrame

local drawerTitle = Instance.new("TextLabel")
drawerTitle.Name = "DrawerTitle"
drawerTitle.Size = UDim2.new(1, -66, 1, 0)
drawerTitle.BackgroundTransparency = 1
drawerTitle.Font = Enum.Font.GothamBlack
drawerTitle.TextSize = 11
drawerTitle.TextXAlignment = Enum.TextXAlignment.Left
drawerTitle.TextColor3 = Color3.fromRGB(205, 224, 250)
drawerTitle.Text = "PLAYERS & RIGS"
drawerTitle.ZIndex = 11
drawerTitle.Parent = drawerHeader

local drawerUnlockBtn = Instance.new("TextButton")
drawerUnlockBtn.Name = "DrawerUnlock"
drawerUnlockBtn.AnchorPoint = Vector2.new(1, 0.5)
drawerUnlockBtn.Position = UDim2.new(1, 0, 0.5, 0)
drawerUnlockBtn.Size = UDim2.new(0, 62, 1, -2)
drawerUnlockBtn.BackgroundColor3 = Color3.fromRGB(185, 72, 56)
drawerUnlockBtn.AutoButtonColor = true
drawerUnlockBtn.Font = Enum.Font.GothamBold
drawerUnlockBtn.TextSize = 10
drawerUnlockBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
drawerUnlockBtn.Text = "UNLOCK"
drawerUnlockBtn.Visible = false
drawerUnlockBtn.ZIndex = 12
drawerUnlockBtn.Parent = drawerHeader

local drawerUnlockCorner = Instance.new("UICorner")
drawerUnlockCorner.CornerRadius = UDim.new(0, 6)
drawerUnlockCorner.Parent = drawerUnlockBtn

local drawerScroll = Instance.new("ScrollingFrame")
drawerScroll.Name = "PlayerListScroll"
drawerScroll.Position = UDim2.fromOffset(0, 30)
drawerScroll.Size = UDim2.new(1, 0, 1, -30)
drawerScroll.BackgroundTransparency = 1
drawerScroll.BorderSizePixel = 0
drawerScroll.ScrollBarThickness = 4
drawerScroll.ScrollBarImageColor3 = Color3.fromRGB(110, 138, 185)
drawerScroll.CanvasSize = UDim2.fromOffset(0, 0)
drawerScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
drawerScroll.ZIndex = 11
drawerScroll.Parent = drawerFrame

local drawerListLayout = Instance.new("UIListLayout")
drawerListLayout.FillDirection = Enum.FillDirection.Vertical
drawerListLayout.SortOrder = Enum.SortOrder.LayoutOrder
drawerListLayout.Padding = UDim.new(0, 4)
drawerListLayout.Parent = drawerScroll

local drawerEmptyLabel = Instance.new("TextLabel")
drawerEmptyLabel.Name = "EmptyLabel"
drawerEmptyLabel.Size = UDim2.new(1, 0, 0, 32)
drawerEmptyLabel.BackgroundTransparency = 1
drawerEmptyLabel.Font = Enum.Font.GothamBold
drawerEmptyLabel.TextSize = 11
drawerEmptyLabel.TextColor3 = Color3.fromRGB(145, 160, 185)
drawerEmptyLabel.Text = "No other targets found"
drawerEmptyLabel.Visible = false
drawerEmptyLabel.ZIndex = 12
drawerEmptyLabel.Parent = drawerScroll

--// Non-stacking Button Pulse Animation
local activeButtonTweens: { [TextButton]: Tween } = {}

local function pulseButton(btn: TextButton)
	local prev = activeButtonTweens[btn]
	if prev then
		prev:Cancel()
		activeButtonTweens[btn] = nil
	end

	btn.TextTransparency = 0.3
	local tween = TweenService:Create(
		btn,
		TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ TextTransparency = 0 }
	)
	activeButtonTweens[btn] = tween
	tween:Play()
	tween.Completed:Connect(function()
		if activeButtonTweens[btn] == tween then
			activeButtonTweens[btn] = nil
		end
	end)
end

--// Screen-Bounds Clamping & Responsive Cross-Platform Layout
local function positionDrawerSide()
	local screenSize = screenGui.AbsoluteSize
	if screenSize.X <= 0 or screenSize.Y <= 0 then
		return
	end
	local scale = math.max(0.5, dockScale.Scale)
	local drawerHeight = math.clamp(math.floor(screenSize.Y / scale - 24), 150, 260)
	drawerFrame.Size = UDim2.fromOffset(220, drawerHeight)

	local dockLeft = dockFrame.AbsolutePosition.X
	local dockBottom = dockFrame.AbsolutePosition.Y + dockFrame.AbsoluteSize.Y
	local drawerScaledWidth = 228 * scale
	local drawerScaledHeight = drawerHeight * scale

	local flipRight = dockLeft < drawerScaledWidth + DOCK_MARGIN
	local flipTop = dockBottom < drawerScaledHeight + DOCK_MARGIN

	local anchorX = if flipRight then 0 else 1
	local anchorY = if flipTop then 0 else 1
	local posXScale = if flipRight then 1 else 0
	local posXOffset = if flipRight then 8 else -8
	local posYScale = if flipTop then 0 else 1

	drawerFrame.AnchorPoint = Vector2.new(anchorX, anchorY)
	drawerFrame.Position = UDim2.new(posXScale, posXOffset, posYScale, 0)
end

local function clampDockToScreen(targetX: number?, targetY: number?)
	local screenSize = screenGui.AbsoluteSize
	local dockSize = dockFrame.AbsoluteSize
	if screenSize.X <= 0 or screenSize.Y <= 0 or dockSize.X <= 0 or dockSize.Y <= 0 then
		return
	end

	local rawX = targetX
	local rawY = targetY
	if rawX == nil or rawY == nil then
		-- Derive current bottom-right corner (AnchorPoint 1,1) in screenGui pixel space
		local absPos = dockFrame.AbsolutePosition
		rawX = absPos.X + dockSize.X
		rawY = absPos.Y + dockSize.Y
	end

	local minX = dockSize.X + DOCK_MARGIN
	local maxX = math.max(minX, screenSize.X - DOCK_MARGIN)
	local minY = dockSize.Y + DOCK_MARGIN
	local maxY = math.max(minY, screenSize.Y - DOCK_MARGIN)

	local clampedX = math.clamp(rawX :: number, minX, maxX)
	local clampedY = math.clamp(rawY :: number, minY, maxY)
	dockFrame.Position = UDim2.fromOffset(math.round(clampedX), math.round(clampedY))
	positionDrawerSide()
end

local function applyResponsiveLayout(forceResetPosition: boolean?)
	currentInputMode = HugConfig.GetPreferredInput(UserInputService)
	local isTouch = currentInputMode == "Touch"

	-- Mobile-friendly tap target sizing vs crisp Desktop sizing
	dockFrame.Size = UDim2.new(0, if isTouch then 240 else 224, 0, 0)
	headerContainer.Size = UDim2.new(1, 0, 0, if isTouch then 32 else 26)
	hugButton.Size = UDim2.new(1, 0, 0, if isTouch then 46 else 38)
	modeButton.Size = UDim2.new(1, 0, 0, if isTouch then 40 else 34)
	opRow.Size = UDim2.new(1, 0, 0, if isTouch then 44 else 36)
	utilRow1.Size = UDim2.new(1, 0, 0, if isTouch then 34 else 28)
	utilRow2.Size = UDim2.new(1, 0, 0, if isTouch then 34 else 28)

	local screenSize = screenGui.AbsoluteSize
	local cam = Workspace.CurrentCamera
	local viewport = if screenSize.X > 0 and screenSize.Y > 0
		then screenSize
		elseif cam then cam.ViewportSize
		else Vector2.new(1280, 720)

	if viewport.Y < 420 then
		dockScale.Scale = 0.86
	elseif viewport.Y < 560 then
		dockScale.Scale = 0.92
	else
		dockScale.Scale = 1.0
	end

	if forceResetPosition then
		hasUserDragged = false
	end

	if not hasUserDragged then
		if isTouch then
			local minAxis = math.min(viewport.X, viewport.Y)
			local jumpOffset = math.clamp(math.floor(minAxis * 0.30), 118, 162)
			dockFrame.Position = UDim2.new(1, -14, 1, -jumpOffset)
		else
			dockFrame.Position = UDim2.new(1, -20, 1, -20)
		end
	end

	task.defer(function()
		clampDockToScreen(nil, nil)
	end)
end

-- Subscribe cleanly to modern PreferredInput + legacy fallback + resize signals
do
	local ok, sig = pcall(function()
		return UserInputService:GetPropertyChangedSignal("PreferredInput")
	end)
	if ok and sig then
		local signal = sig :: RBXScriptSignal
		signal:Connect(function()
			applyResponsiveLayout(false)
		end)
	end
end

UserInputService.LastInputTypeChanged:Connect(function()
	local detected = HugConfig.GetPreferredInput(UserInputService)
	if detected ~= currentInputMode then
		applyResponsiveLayout(false)
	end
end)

screenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
	applyResponsiveLayout(false)
end)

dockFrame:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
	if not isDragging then
		clampDockToScreen(nil, nil)
	end
end)

local viewportConn: RBXScriptConnection? = nil
local function bindCameraViewport()
	if viewportConn then
		viewportConn:Disconnect()
		viewportConn = nil
	end
	local cam = Workspace.CurrentCamera
	if cam then
		viewportConn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			applyResponsiveLayout(false)
		end)
	end
end
bindCameraViewport()
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	bindCameraViewport()
	applyResponsiveLayout(false)
end)

--// Draggable Header (Mouse + Touch, End + Cancel safe, double-tap to reset corner)
local function finishDrag()
	isDragging = false
	activeDragInput = nil
	if dragEndConn then
		dragEndConn:Disconnect()
		dragEndConn = nil
	end
end

headerBar.InputBegan:Connect(function(input: InputObject)
	if
		input.UserInputType ~= Enum.UserInputType.MouseButton1
		and input.UserInputType ~= Enum.UserInputType.Touch
	then
		return
	end

	-- Double-tap header resets dock to default safe corner
	local now = os.clock()
	if (now - lastHeaderTapAt) <= DOUBLE_TAP_WINDOW then
		lastHeaderTapAt = 0
		finishDrag()
		applyResponsiveLayout(true)
		showToast("HUD POSITION RESET", "Info", 1.1)
		return
	end
	lastHeaderTapAt = now

	if isDragging then
		return
	end

	isDragging = true
	activeDragInput = input
	dragStartMouse = Vector2.new(input.Position.X, input.Position.Y)

	local absPos = dockFrame.AbsolutePosition
	local absSize = dockFrame.AbsoluteSize
	dragStartPos = Vector2.new(absPos.X + absSize.X, absPos.Y + absSize.Y)

	if dragEndConn then
		dragEndConn:Disconnect()
	end
	dragEndConn = input.Changed:Connect(function()
		if
			input.UserInputState == Enum.UserInputState.End
			or input.UserInputState == Enum.UserInputState.Cancel
		then
			finishDrag()
		end
	end)
end)

UserInputService.InputChanged:Connect(function(input: InputObject)
	if not isDragging then
		return
	end
	local isMatchingTouch = activeDragInput ~= nil
		and activeDragInput.UserInputType == Enum.UserInputType.Touch
		and input == activeDragInput
	local isMatchingMouse = activeDragInput ~= nil
		and activeDragInput.UserInputType == Enum.UserInputType.MouseButton1
		and input.UserInputType == Enum.UserInputType.MouseMovement

	if not (isMatchingTouch or isMatchingMouse) then
		return
	end

	local delta = Vector2.new(input.Position.X, input.Position.Y) - dragStartMouse
	if delta.Magnitude >= 4 then
		hasUserDragged = true
		lastHeaderTapAt = 0
	end

	clampDockToScreen(dragStartPos.X + delta.X, dragStartPos.Y + delta.Y)
end)

--// Target Validation & Discovery Helpers
local function getLocalRootParts(): (Model?, Humanoid?, BasePart?)
	local char = localPlayer.Character
	if not char or not char:IsDescendantOf(Workspace) then
		return nil, nil, nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if hum and hrp and hrp:IsA("BasePart") then
		return char, hum, hrp
	end
	return char, hum, nil
end

local function isTargetShielded(model: Model): boolean
	if model:GetAttribute(HugConfig.Attributes.HugShield) == true then
		return true
	end
	local plr = Players:GetPlayerFromCharacter(model)
	if plr and plr:GetAttribute(HugConfig.Attributes.HugShield) == true then
		return true
	end
	return false
end

local function getDisplayName(charModel: Model): string
	local plr = Players:GetPlayerFromCharacter(charModel)
	if plr then
		return plr.DisplayName
	end
	return charModel.Name
end

local function isValidTargetModel(model: Model?): (boolean, BasePart?, number?, number?)
	if not model or not model:IsDescendantOf(Workspace) then
		return false, nil, nil, nil
	end
	if model == localPlayer.Character then
		return false, nil, nil, nil
	end

	local hum = model:FindFirstChildOfClass("Humanoid")
	local hrp = model:FindFirstChild("HumanoidRootPart")
	if not hum or not hrp or not hrp:IsA("BasePart") then
		return false, nil, nil, nil
	end
	if hum.Health <= 0 or hrp.Anchored then
		return false, nil, nil, nil
	end

	local _, _, localHRP = getLocalRootParts()
	if not localHRP then
		return false, nil, nil, nil
	end

	local delta = hrp.Position - localHRP.Position
	return true, hrp, delta.Magnitude, math.abs(delta.Y)
end

type CandidateEntry = {
	Model: Model,
	HRP: BasePart,
	Distance: number,
	VerticalDelta: number,
	Shielded: boolean,
}

local function collectAllValidCandidates(maxDistance: number?): { CandidateEntry }
	local seen: { [Model]: boolean } = {}
	local entries: { CandidateEntry } = {}

	local function consider(model: Model?)
		if not model or seen[model] then
			return
		end
		seen[model] = true
		local ok, hrp, dist, dy = isValidTargetModel(model)
		if ok and hrp and dist and dy then
			if maxDistance == nil or dist <= maxDistance then
				table.insert(entries, {
					Model = model,
					HRP = hrp,
					Distance = dist,
					VerticalDelta = dy,
					Shielded = isTargetShielded(model),
				})
			end
		end
	end

	for _, plr in Players:GetPlayers() do
		if plr ~= localPlayer then
			consider(plr.Character)
		end
	end

	for npcModel, _ in taggedNPCs do
		if npcModel:IsDescendantOf(Workspace) then
			consider(npcModel)
		else
			taggedNPCs[npcModel] = nil
		end
	end

	for npcModel, _ in workspaceCandidates do
		if npcModel.Parent == Workspace and not Players:GetPlayerFromCharacter(npcModel) then
			consider(npcModel)
		elseif not npcModel.Parent then
			workspaceCandidates[npcModel] = nil
		end
	end

	table.sort(entries, function(a: CandidateEntry, b: CandidateEntry): boolean
		return a.Distance < b.Distance
	end)

	return entries
end

local function isInHugReach(dist: number, dy: number): boolean
	return dist <= HugConfig.MaxHugDistance and dy <= HugConfig.MaxVerticalHugDelta
end

local function findNearestInRangeTarget(): (Model?, BasePart?, number?)
	local candidates = collectAllValidCandidates(HugConfig.MaxHugDistance)
	-- Prefer unshielded targets within vertical reach first
	for _, entry in candidates do
		if not entry.Shielded and isInHugReach(entry.Distance, entry.VerticalDelta) then
			return entry.Model, entry.HRP, entry.Distance
		end
	end
	for _, entry in candidates do
		if isInHugReach(entry.Distance, entry.VerticalDelta) then
			return entry.Model, entry.HRP, entry.Distance
		end
	end
	return nil, nil, nil
end

local function findBestDisplayTarget(): (Model?, BasePart?, number?, number?)
	if isHugging and activeTarget then
		local ok, hrp, dist, dy = isValidTargetModel(activeTarget)
		if ok then
			return activeTarget, hrp, dist, dy
		end
	end

	if lockedTarget then
		local ok, hrp, dist, dy = isValidTargetModel(lockedTarget)
		if ok and dist and dist <= HugConfig.MaxLockDistance then
			return lockedTarget, hrp, dist, dy
		else
			lockedTarget = nil
		end
	end

	local candidates = collectAllValidCandidates(HugConfig.MaxLockDistance)
	if #candidates > 0 then
		local best = candidates[1]
		return best.Model, best.HRP, best.Distance, best.VerticalDelta
	end

	return nil, nil, nil, nil
end

--// Improved 3D Tap/Click Piercing Raycast + Tap-Forgiveness Cone
local function findCharacterModelFromHit(inst: Instance): Model?
	local cursor: Instance? = inst
	while cursor and cursor ~= Workspace do
		if cursor:IsA("Model") and cursor:FindFirstChildOfClass("Humanoid") then
			return cursor
		end
		cursor = cursor.Parent
	end
	return nil
end

local function isTransparentBarrierOrAccessory(part: BasePart, hitChar: Model?): boolean
	if hitChar then
		-- Pierce fully transparent oversized accessories on characters
		local parent = part.Parent
		if parent and parent:IsA("Accessory") and part.Transparency >= 0.95 then
			return true
		end
		return false
	end
	-- Pierce invisible Troll Tower kill/zone barriers, trigger zones, glass blockers
	return (part.Transparency >= 0.9) or (not part.CanCollide) or (not part.CanTouch)
end

local function trySelectTargetAtScreenPos(screenPos: Vector2)
	if isHugging then
		return
	end
	local cam = Workspace.CurrentCamera
	if not cam then
		return
	end

	-- ScreenPointToRay matches GUI-inset coordinates from TouchTapInWorld & InputObject.Position
	local ray = cam:ScreenPointToRay(screenPos.X, screenPos.Y)
	local excludeList: { Instance } = { getVFXFolder() }
	if localPlayer.Character then
		table.insert(excludeList, localPlayer.Character)
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = true
	params.FilterDescendantsInstances = excludeList

	local origin = ray.Origin
	local dir = ray.Direction.Unit
	local remainingDist = RAYCAST_MAX_DISTANCE
	local hitChar: Model? = nil

	for _ = 1, RAYCAST_MAX_PASSES do
		if remainingDist <= 0.5 then
			break
		end
		local result = Workspace:Raycast(origin, dir * remainingDist, params)
		if not result or not result.Instance then
			break
		end

		local inst = result.Instance
		local maybeChar = findCharacterModelFromHit(inst)
		if inst:IsA("BasePart") and isTransparentBarrierOrAccessory(inst, maybeChar) then
			table.insert(excludeList, inst)
			params.FilterDescendantsInstances = excludeList
			local step = (result.Position - origin).Magnitude + 0.05
			origin = origin + dir * step
			remainingDist -= step
		elseif maybeChar then
			hitChar = maybeChar
			break
		else
			-- Hit an opaque solid wall
			break
		end
	end

	-- Tap-forgiveness screen-space cone fallback for moving avatars on mobile/desktop
	if not hitChar then
		local maxPixelRadius = if currentInputMode == "Touch" then 46 else 30
		local bestPxDist = maxPixelRadius
		local candidates = collectAllValidCandidates(HugConfig.MaxLockDistance)

		for _, entry in candidates do
			local head = entry.Model:FindFirstChild("Head")
			local samplePos = if head and head:IsA("BasePart")
				then (head.Position + entry.HRP.Position) * 0.5
				else entry.HRP.Position
			local screenPt, onScreen = cam:WorldToScreenPoint(samplePos)
			if onScreen and screenPt.Z > 0 then
				local pxDist = (Vector2.new(screenPt.X, screenPt.Y) - screenPos).Magnitude
				if pxDist < bestPxDist then
					bestPxDist = pxDist
					hitChar = entry.Model
				end
			end
		end
	end

	if hitChar then
		local ok, _, dist = isValidTargetModel(hitChar)
		if ok and dist and dist <= HugConfig.MaxLockDistance then
			if lockedTarget == hitChar then
				lockedTarget = nil
				showToast("TARGET UNLOCKED", "Info", 1.0)
			else
				lockedTarget = hitChar
				triggerHaptic(0.3, 0.06, Enum.VibrationMotor.Small)
				showToast("LOCKED: " .. getDisplayName(hitChar), "Success", 1.2)
			end
		end
	end
end

--// Hint Formatting by PreferredInput
local function getHints(): { [string]: string }
	if currentInputMode == "Touch" then
		return {
			Hug = "",
			Mode = "",
			Yeet = "",
			Slam = "",
			Swap = "",
			Shield = "",
			VoidSave = "",
			List = "",
			Cycle = "",
			ESP = "",
		}
	elseif currentInputMode == "Gamepad" then
		return {
			Hug = " [X]",
			Mode = " [Y]",
			Yeet = " [B]",
			Slam = " [↓]",
			Swap = " [→]",
			Shield = " [L1]",
			VoidSave = " [↑]",
			List = " [←]",
			Cycle = " [R1]",
			ESP = "",
		}
	else
		return {
			Hug = " [E]",
			Mode = " [T]",
			Yeet = " [F]",
			Slam = " [G]",
			Swap = " [R]",
			Shield = " [V]",
			VoidSave = " [X]",
			List = " [P]",
			Cycle = " [Q]",
			ESP = " [B]",
		}
	end
end

local function getCameraAimDirection(): Vector3
	local cam = Workspace.CurrentCamera
	if cam then
		local look = cam.CFrame.LookVector
		if look.Magnitude > 0.001 then
			return look.Unit
		end
	end
	local _, _, localHRP = getLocalRootParts()
	if localHRP then
		return localHRP.CFrame.LookVector
	end
	return Vector3.new(0, 0, -1)
end

--// Client Actions (100% matched to HugConfig.lua RemoteEvent schemas)
local function triggerHug(silentIfCooldown: boolean?)
	local now = os.clock()

	-- Instant detach when already hugging (never blocked by HugCooldown)
	if isHugging then
		if (now - lastHugRequestAt) < 0.15 then
			return
		end
		lastHugRequestAt = now
		pulseButton(hugButton)
		triggerHaptic(0.25, 0.05, Enum.VibrationMotor.Small)
		RequestHugRemote:FireServer({ TargetChar = nil })
		return
	end

	local remaining = HugConfig.HugCooldown - (now - lastHugRequestAt)
	if remaining > 0 then
		if not silentIfCooldown then
			showToast(string.format("COOLDOWN %.1fs", remaining), "Warn", 0.8)
		end
		return
	end

	-- Prefer locked target if within reach; otherwise auto-fallback to nearest in-range candidate
	local chosenTarget: Model? = nil
	if lockedTarget then
		local ok, _, dist, dy = isValidTargetModel(lockedTarget)
		if ok and dist and dy and isInHugReach(dist, dy) then
			chosenTarget = lockedTarget
		end
	end
	if not chosenTarget then
		local nearest = findNearestInRangeTarget()
		chosenTarget = nearest
	end

	if not chosenTarget then
		if not silentIfCooldown then
			showToast("NO TARGET IN RANGE", "Warn", 1.0)
		end
		return
	end

	if isTargetShielded(chosenTarget) then
		if not silentIfCooldown then
			showToast("TARGET IS SHIELDED!", "Warn", 1.1)
		end
		return
	end

	lastHugRequestAt = now
	pulseButton(hugButton)
	triggerHaptic(0.45, 0.08, Enum.VibrationMotor.Small)
	RequestHugRemote:FireServer({
		TargetChar = chosenTarget,
		Mode = currentMode,
	})
end

local function triggerModeSwitch()
	local now = os.clock()
	if (now - lastModeSwitchAt) < HugConfig.SwitchModeCooldown then
		return
	end
	lastModeSwitchAt = now

	currentMode = HugConfig.GetNextMode(currentMode)
	pulseButton(modeButton)
	triggerHaptic(0.2, 0.04, Enum.VibrationMotor.Small)

	if isHugging then
		SwitchHugModeRemote:FireServer({
			Mode = currentMode,
		})
	end
end

local function triggerYeet()
	if not isHugging then
		return
	end
	local now = os.clock()
	if (now - hugStartedAt) < HugConfig.MinHoldBeforeYeet then
		return
	end
	local remaining = HugConfig.YeetCooldown - (now - lastYeetAt)
	if remaining > 0 then
		showToast(string.format("YEET COOLDOWN %.1fs", remaining), "Warn", 0.9)
		return
	end

	lastYeetAt = now
	pulseButton(yeetButton)
	triggerHaptic(0.85, 0.14, Enum.VibrationMotor.Large)
	TrollYeetRemote:FireServer({
		AimDirection = getCameraAimDirection(),
	})
end

local function triggerSuplexSlam()
	if not isHugging then
		return
	end
	local now = os.clock()
	if (now - hugStartedAt) < HugConfig.MinHoldBeforeYeet then
		return
	end
	local remaining = HugConfig.SuplexCooldown - (now - lastSuplexAt)
	if remaining > 0 then
		showToast(string.format("SLAM COOLDOWN %.1fs", remaining), "Warn", 0.9)
		return
	end

	lastSuplexAt = now
	pulseButton(slamButton)
	triggerHaptic(1.0, 0.18, Enum.VibrationMotor.Large)
	SuplexSlamRemote:FireServer({
		AimDirection = getCameraAimDirection(),
	})
end

local function triggerLedgeSwap()
	if not isHugging then
		return
	end
	local now = os.clock()
	if (now - hugStartedAt) < HugConfig.MinHoldBeforeYeet then
		return
	end
	local remaining = HugConfig.SwapCooldown - (now - lastSwapAt)
	if remaining > 0 then
		showToast(string.format("SWAP COOLDOWN %.1fs", remaining), "Warn", 0.9)
		return
	end

	lastSwapAt = now
	pulseButton(swapButton)
	triggerHaptic(0.7, 0.1, Enum.VibrationMotor.Small)
	LedgeSwapRemote:FireServer({})
end

local function triggerToggleShield()
	if not HugConfig.AllowHugShield then
		showToast("SHIELD DISABLED", "Warn", 1.0)
		return
	end
	local now = os.clock()
	local remaining = HugConfig.ShieldCooldown - (now - lastShieldToggleAt)
	if remaining > 0 then
		showToast(string.format("SHIELD CD %.1fs", remaining), "Warn", 0.8)
		return
	end

	lastShieldToggleAt = now
	local nextState = not shieldEnabled
	pulseButton(shieldButton)
	triggerHaptic(0.35, 0.06, Enum.VibrationMotor.Small)
	ToggleShieldRemote:FireServer({
		Enabled = nextState,
	})
end

local function triggerToggleVoidSave()
	local now = os.clock()
	local remaining = HugConfig.ActionCooldown - (now - lastVoidSaveToggleAt)
	if remaining > 0 then
		return
	end
	lastVoidSaveToggleAt = now

	local nextState = not voidSaveEnabled
	pulseButton(voidSaveButton)
	triggerHaptic(0.25, 0.05, Enum.VibrationMotor.Small)
	ToggleVoidSaveRemote:FireServer({
		Enabled = nextState,
	})
end

local function triggerToggleAutoHug()
	autoHugEnabled = not autoHugEnabled
	pulseButton(autoHugButton)
	triggerHaptic(0.25, 0.05, Enum.VibrationMotor.Small)
	showToast(if autoHugEnabled then "AUTO-HUG: ON" else "AUTO-HUG: OFF", if autoHugEnabled then "Success" else "Info", 1.1)
end

local function triggerToggleESP()
	espEnabled = not espEnabled
	pulseButton(espButton)
	if not espEnabled then
		for _, child in espFolder:GetChildren() do
			child:Destroy()
		end
	end
	showToast(if espEnabled then "ESP TAGS: ON" else "ESP TAGS: OFF", "Info", 1.0)
end

local function triggerToggleMinimize()
	isMinimized = not isMinimized
	bodyContainer.Visible = not isMinimized
	if isMinimized and isDrawerOpen then
		isDrawerOpen = false
		drawerFrame.Visible = false
	end
	minimizeButton.Text = if isMinimized then "+" else "–"
	task.defer(function()
		clampDockToScreen(nil, nil)
	end)
end

local function triggerToggleDrawer()
	if isMinimized then
		isMinimized = false
		bodyContainer.Visible = true
		minimizeButton.Text = "–"
	end
	isDrawerOpen = not isDrawerOpen
	drawerFrame.Visible = isDrawerOpen
	listButton.BackgroundColor3 = if isDrawerOpen then Color3.fromRGB(78, 128, 224) else Color3.fromRGB(56, 86, 152)
	if isDrawerOpen then
		positionDrawerSide()
		lastDrawerRefreshAt = 0
	end
end

local function triggerCycleTarget()
	if isHugging then
		return
	end
	local candidates = collectAllValidCandidates(HugConfig.MaxLockDistance)
	if #candidates == 0 then
		lockedTarget = nil
		showToast("NO NEARBY TARGETS", "Warn", 1.0)
		return
	end

	local nextIndex = 1
	if lockedTarget then
		for i, entry in candidates do
			if entry.Model == lockedTarget then
				nextIndex = (i % #candidates) + 1
				break
			end
		end
	end

	local chosen = candidates[nextIndex]
	lockedTarget = chosen.Model
	pulseButton(cycleButton)
	triggerHaptic(0.25, 0.05, Enum.VibrationMotor.Small)
	showToast(string.format("LOCKED: %s (%.1fm)", getDisplayName(chosen.Model), chosen.Distance), "Success", 1.1)
end

local function triggerUnlockTarget()
	if lockedTarget then
		lockedTarget = nil
		showToast("TARGET UNLOCKED", "Info", 0.9)
	end
end

-- Connect HUD Buttons
hugButton.Activated:Connect(function()
	triggerHug(false)
end)
modeButton.Activated:Connect(triggerModeSwitch)
yeetButton.Activated:Connect(triggerYeet)
slamButton.Activated:Connect(triggerSuplexSlam)
swapButton.Activated:Connect(triggerLedgeSwap)
shieldButton.Activated:Connect(triggerToggleShield)
voidSaveButton.Activated:Connect(triggerToggleVoidSave)
autoHugButton.Activated:Connect(triggerToggleAutoHug)
espButton.Activated:Connect(triggerToggleESP)
minimizeButton.Activated:Connect(triggerToggleMinimize)
listButton.Activated:Connect(triggerToggleDrawer)
cycleButton.Activated:Connect(triggerCycleTarget)
unlockButton.Activated:Connect(triggerUnlockTarget)
drawerUnlockBtn.Activated:Connect(triggerUnlockTarget)

--// Input Connections (Keyboard + Gamepad + Touch Tap + Clean Mouse Click)
UserInputService.TouchTapInWorld:Connect(function(position: Vector2, processedByUI: boolean)
	if processedByUI or isDragging then
		return
	end
	trySelectTargetAtScreenPos(position)
end)

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end

	local kc = input.KeyCode
	local kb = HugConfig.Keybinds

	if kc == kb.ToggleHug or kc == kb.GamepadHug then
		triggerHug(false)
	elseif kc == kb.SwitchMode or kc == kb.GamepadMode then
		triggerModeSwitch()
	elseif kc == kb.TrollYeet or kc == kb.GamepadYeet then
		triggerYeet()
	elseif kc == kb.SuplexSlam or kc == kb.GamepadSuplex then
		triggerSuplexSlam()
	elseif kc == kb.BaitSwap or kc == kb.GamepadSwap then
		triggerLedgeSwap()
	elseif kc == kb.ToggleShield or kc == kb.GamepadShield then
		triggerToggleShield()
	elseif kc == kb.ToggleVoidSave or kc == kb.GamepadVoidSave then
		triggerToggleVoidSave()
	elseif kc == kb.TogglePlayerList or kc == kb.GamepadPlayerList then
		triggerToggleDrawer()
	elseif kc == kb.ToggleCollapse then
		triggerToggleMinimize()
	elseif kc == kb.ToggleESP then
		triggerToggleESP()
	elseif kc == Enum.KeyCode.Q or kc == Enum.KeyCode.ButtonR1 then
		triggerCycleTarget()
	elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
		mouseDownPos = Vector2.new(input.Position.X, input.Position.Y)
		mouseDownAt = os.clock()
	end
end)

UserInputService.InputEnded:Connect(function(input: InputObject, gameProcessed: boolean)
	if input.UserInputType == Enum.UserInputType.MouseButton1 and mouseDownPos then
		local startPos = mouseDownPos
		mouseDownPos = nil
		if gameProcessed or isDragging then
			return
		end
		local endPos = Vector2.new(input.Position.X, input.Position.Y)
		local dt = os.clock() - mouseDownAt
		if dt <= CLICK_MAX_DURATION and (endPos - startPos).Magnitude <= CLICK_MAX_DISTANCE then
			trySelectTargetAtScreenPos(endPos)
		end
	end
end)

-- Jump-to-detach while hugging (EXCEPT Carry mode so hugger can jump across ledges while carrying!)
UserInputService.JumpRequest:Connect(function()
	if not isHugging then
		return
	end
	if isCarrying or currentMode == "Carry" then
		return
	end
	local now = os.clock()
	if (now - lastJumpDetachAt) < 0.3 then
		return
	end
	lastJumpDetachAt = now
	RequestHugRemote:FireServer({ TargetChar = nil })
end)

--// Procedural Client VFX Renderer (Zero External Assets)
local function addCameraShake(origin: Vector3, range: number, intensity: number, duration: number)
	local _, _, localHRP = getLocalRootParts()
	if not localHRP then
		return
	end
	local dist = (localHRP.Position - origin).Magnitude
	if dist > range then
		return
	end
	local falloff = 1 - (dist / range)
	local scaled = intensity * falloff
	local now = os.clock()
	if scaled >= cameraShakeIntensity or now >= cameraShakeEndAt then
		cameraShakeIntensity = scaled
		cameraShakeDuration = math.max(0.08, duration)
		cameraShakeEndAt = now + cameraShakeDuration
	end
end

local function makeVFXPart(shape: Enum.PartType, color: Color3, size: Vector3, cf: CFrame, transparency: number): Part
	local part = Instance.new("Part")
	part.Shape = shape
	part.Material = Enum.Material.Neon
	part.Color = color
	part.Size = size
	part.CFrame = cf
	part.Transparency = transparency
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Parent = getVFXFolder()
	return part
end

local function spawnBurstParticles(position: Vector3, primaryColor: Color3, secondaryColor: Color3, count: number, speed: NumberRange, lifetime: NumberRange)
	local anchor = makeVFXPart(Enum.PartType.Ball, primaryColor, Vector3.new(0.2, 0.2, 0.2), CFrame.new(position), 1)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Color = ColorSequence.new(primaryColor, secondaryColor)
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.55),
		NumberSequenceKeypoint.new(0.6, 0.3),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.LightEmission = 1
	emitter.Lifetime = lifetime
	emitter.Speed = speed
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Drag = 3.5
	emitter.Rate = 0
	emitter.Parent = anchor

	emitter:Emit(count)
	Debris:AddItem(anchor, lifetime.Max + 0.35)
end

local function spawnExpandingRing(
	position: Vector3,
	primaryColor: Color3,
	secondaryColor: Color3,
	startRadius: number,
	endRadius: number,
	duration: number,
	riseHeight: number?
)
	-- Cylinder axis is X in Roblox; rotate Z by 90 deg so flat disc lies horizontally on XZ
	local baseCF = CFrame.new(position) * CFrame.Angles(0, 0, math.rad(90))
	local startDiameter = startRadius * 2
	local endDiameter = endRadius * 2

	local ring = makeVFXPart(
		Enum.PartType.Cylinder,
		primaryColor,
		Vector3.new(0.35, startDiameter, startDiameter),
		baseCF,
		0.18
	)

	local goalCF = if riseHeight and riseHeight ~= 0
		then CFrame.new(position + Vector3.new(0, riseHeight, 0)) * CFrame.Angles(0, 0, math.rad(90))
		else baseCF

	TweenService:Create(
		ring,
		TweenInfo.new(duration, Enum.EasingStyle.Expo, Enum.EasingDirection.Out),
		{
			Size = Vector3.new(0.08, endDiameter, endDiameter),
			CFrame = goalCF,
			Transparency = 1,
			Color = secondaryColor,
		}
	):Play()

	Debris:AddItem(ring, duration + 0.25)
end

local function playClientVFX(payload: { [string]: any })
	local rawEffect = tostring(payload.Effect or payload.Type or "")
	local pos = payload.Position
	if typeof(pos) ~= "Vector3" then
		local targetChar = payload.TargetChar
		if typeof(targetChar) == "Instance" and targetChar:IsA("Model") then
			local hrp = targetChar:FindFirstChild("HumanoidRootPart")
			if hrp and hrp:IsA("BasePart") then
				pos = hrp.Position
			end
		end
	end
	if typeof(pos) ~= "Vector3" then
		return
	end

	local position = pos :: Vector3
	local secondaryPos = if typeof(payload.SecondaryPosition) == "Vector3"
		then payload.SecondaryPosition :: Vector3
		else nil

	if rawEffect == "Shockwave" or rawEffect == "Yeet" or rawEffect == "Attach" then
		local cfg = HugConfig.VFX.Shockwave
		local isAttach = rawEffect == "Attach"
		local endRadius = if isAttach then cfg.EndRadius * 0.45 else cfg.EndRadius
		local dur = if isAttach then cfg.Duration * 0.65 else cfg.Duration

		spawnExpandingRing(position, cfg.PrimaryColor, cfg.SecondaryColor, cfg.StartRadius, endRadius, dur, 0)
		spawnBurstParticles(
			position,
			cfg.PrimaryColor,
			cfg.SecondaryColor,
			if isAttach then 10 else 20,
			NumberRange.new(12, if isAttach then 22 else 42),
			NumberRange.new(0.25, 0.5)
		)
		if not isAttach then
			addCameraShake(position, cfg.CameraShakeRange, cfg.CameraShakeIntensity, 0.28)
		end
	elseif rawEffect == "SuplexSlam" or rawEffect == "Slam" then
		local cfg = HugConfig.VFX.SuplexSlam
		spawnExpandingRing(position, cfg.PrimaryColor, cfg.SecondaryColor, cfg.StartRadius, cfg.EndRadius, cfg.Duration, 0)
		spawnExpandingRing(
			position + Vector3.new(0, 0.3, 0),
			cfg.SecondaryColor,
			cfg.PrimaryColor,
			cfg.StartRadius * 0.6,
			cfg.EndRadius * 0.72,
			cfg.Duration * 0.8,
			2.5
		)

		-- Vertical impact pillar
		local pillarCF = CFrame.new(position + Vector3.new(0, cfg.PillarHeight * 0.5, 0)) * CFrame.Angles(0, 0, math.rad(90))
		local pillar = makeVFXPart(
			Enum.PartType.Cylinder,
			cfg.PrimaryColor,
			Vector3.new(cfg.PillarHeight, 3.2, 3.2),
			pillarCF,
			0.22
		)
		TweenService:Create(
			pillar,
			TweenInfo.new(cfg.Duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{
				Size = Vector3.new(cfg.PillarHeight * 1.25, 0.2, 0.2),
				Transparency = 1,
				Color = cfg.SecondaryColor,
			}
		):Play()
		Debris:AddItem(pillar, cfg.Duration + 0.25)

		spawnBurstParticles(
			position,
			cfg.PrimaryColor,
			cfg.SecondaryColor,
			28,
			NumberRange.new(18, 52),
			NumberRange.new(0.3, 0.65)
		)
		addCameraShake(position, cfg.CameraShakeRange, cfg.CameraShakeIntensity, 0.36)
	elseif rawEffect == "SwapBlink" or rawEffect == "Swap" then
		local cfg = HugConfig.VFX.SwapBlink
		spawnExpandingRing(position, cfg.PrimaryColor, cfg.SecondaryColor, 1.0, cfg.RingRadius, cfg.Duration, 1.5)
		spawnBurstParticles(position, cfg.PrimaryColor, cfg.SecondaryColor, 14, NumberRange.new(10, 26), NumberRange.new(0.2, 0.4))

		if secondaryPos then
			spawnExpandingRing(secondaryPos, cfg.SecondaryColor, cfg.PrimaryColor, 1.0, cfg.RingRadius, cfg.Duration, 1.5)
			spawnBurstParticles(secondaryPos, cfg.SecondaryColor, cfg.PrimaryColor, 14, NumberRange.new(10, 26), NumberRange.new(0.2, 0.4))

			local diff = secondaryPos - position
			local dist = diff.Magnitude
			if dist > 0.2 then
				local mid = (position + secondaryPos) * 0.5
				local beam = makeVFXPart(
					Enum.PartType.Block,
					cfg.PrimaryColor,
					Vector3.new(cfg.BeamWidth, cfg.BeamWidth, dist),
					CFrame.lookAt(mid, secondaryPos),
					0.15
				)
				TweenService:Create(
					beam,
					TweenInfo.new(cfg.Duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					{
						Size = Vector3.new(0.05, 0.05, dist),
						Transparency = 1,
						Color = cfg.SecondaryColor,
					}
				):Play()
				Debris:AddItem(beam, cfg.Duration + 0.25)
			end
		end
	elseif rawEffect == "VoidSave" then
		local cfg = HugConfig.VFX.VoidSave
		spawnExpandingRing(position, cfg.PrimaryColor, cfg.SecondaryColor, 1.2, cfg.RingRadius, cfg.Duration, cfg.RiseHeight)
		spawnBurstParticles(position, cfg.PrimaryColor, cfg.SecondaryColor, 22, NumberRange.new(16, 40), NumberRange.new(0.3, 0.6))
	elseif rawEffect == "ShieldToggle" then
		local cfg = HugConfig.VFX.ShieldToggle
		local enabled = payload.Enabled ~= false
		local startSize = if enabled then Vector3.new(1.5, 1.5, 1.5) else Vector3.new(7.5, 7.5, 7.5)
		local endSize = if enabled then Vector3.new(7.5, 7.5, 7.5) else Vector3.new(1.5, 1.5, 1.5)
		local orb = makeVFXPart(Enum.PartType.Ball, cfg.PrimaryColor, startSize, CFrame.new(position), 0.45)
		TweenService:Create(
			orb,
			TweenInfo.new(cfg.Duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{
				Size = endSize,
				Transparency = 1,
				Color = cfg.OutlineColor,
			}
		):Play()
		Debris:AddItem(orb, cfg.Duration + 0.2)
	end
end

--// Physics Impulse & Tumble Helper
local function applyCharacterLaunch(velocity: Vector3, angularVelocity: Vector3?, tumbleDuration: number?)
	local _, hum, hrp = getLocalRootParts()
	if not hum or not hrp or hum.Health <= 0 then
		return
	end

	hum:ChangeState(Enum.HumanoidStateType.Freefall)
	hrp.AssemblyLinearVelocity = velocity
	if angularVelocity then
		hrp.AssemblyAngularVelocity = angularVelocity
	end

	-- Re-apply for 2 PreSimulation steps so grounded floor friction can't zero launch on frame 1
	pendingImpulseVelocity = velocity
	pendingImpulseAngular = angularVelocity
	pendingImpulseFrames = 2

	if tumbleDuration and tumbleDuration > 0 then
		tumbleToken += 1
		local myToken = tumbleToken
		hum.PlatformStand = true
		task.delay(tumbleDuration, function()
			if tumbleToken ~= myToken then
				return
			end
			local _, currentHum = getLocalRootParts()
			if currentHum and currentHum.Health > 0 then
				currentHum.PlatformStand = false
				currentHum:ChangeState(Enum.HumanoidStateType.GettingUp)
			end
		end)
	end
end

--// Server -> Client State Sync (`HugStateChanged`)
HugStateChangedRemote.OnClientEvent:Connect(function(payload: any)
	if typeof(payload) ~= "table" then
		return
	end

	local action = payload.Action
	if action == "State" then
		local wasHugging = isHugging
		isHugging = payload.IsHugging == true

		if HugConfig.IsValidMode(payload.Mode) then
			currentMode = payload.Mode
		end

		if isHugging and typeof(payload.TargetChar) == "Instance" and payload.TargetChar:IsA("Model") and payload.TargetChar:IsDescendantOf(Workspace) then
			activeTarget = payload.TargetChar
		else
			activeTarget = nil
		end

		isCarrying = isHugging and (payload.IsCarrying == true or currentMode == "Carry")

		if isHugging and not wasHugging then
			hugStartedAt = os.clock()
			triggerHaptic(0.4, 0.07, Enum.VibrationMotor.Small)
		elseif not isHugging and wasHugging then
			isCarrying = false
			lastDetachAt = os.clock()
		end
	elseif action == "VictimState" then
		isVictim = payload.IsVictim == true
		isCarriedVictim = isVictim and payload.IsCarried == true
		if isVictim and typeof(payload.HuggerChar) == "Instance" and payload.HuggerChar:IsA("Model") then
			victimHuggerChar = payload.HuggerChar
		else
			victimHuggerChar = nil
		end
	elseif action == "ApplyYeet" or action == "ApplySuplex" or action == "ApplySlam" then
		local vel = payload.Velocity
		if typeof(vel) == "Vector3" then
			local ang = if typeof(payload.AngularVelocity) == "Vector3" then payload.AngularVelocity else nil
			local dur = if typeof(payload.TumbleDuration) == "number" then payload.TumbleDuration else 0
			applyCharacterLaunch(vel, ang, dur)
			triggerHaptic(0.9, 0.16, Enum.VibrationMotor.Large)
		end
	elseif action == "ApplyRecoil" then
		local vel = payload.Velocity
		if typeof(vel) == "Vector3" then
			applyCharacterLaunch(vel, nil, 0)
		end
	elseif action == "ApplyTeleport" or action == "ApplySwap" then
		local _, hum, hrp = getLocalRootParts()
		if hum and hrp and hum.Health > 0 then
			if typeof(payload.TargetCFrame) == "CFrame" then
				hrp.CFrame = payload.TargetCFrame
			end
			local vel = if typeof(payload.Velocity) == "Vector3" then payload.Velocity else Vector3.zero
			local dur = if typeof(payload.TumbleDuration) == "number" then payload.TumbleDuration else 0
			if vel.Magnitude > 1 or dur > 0 then
				applyCharacterLaunch(vel, nil, dur)
			else
				hrp.AssemblyLinearVelocity = Vector3.zero
				hrp.AssemblyAngularVelocity = Vector3.zero
			end
			triggerHaptic(0.55, 0.08, Enum.VibrationMotor.Small)
		end
	elseif action == "ApplyVoidSave" or action == "VoidSave" then
		local vel = payload.Velocity
		if typeof(vel) == "Vector3" then
			applyCharacterLaunch(vel, Vector3.zero, 0)
		end
		triggerHaptic(0.8, 0.14, Enum.VibrationMotor.Large)
		showToast("VOID SAVED!", "Success", 1.8)
	elseif action == "ShieldState" then
		local nextEnabled = payload.Enabled == true
		if shieldEnabled ~= nextEnabled then
			shieldEnabled = nextEnabled
			showToast(if shieldEnabled then "HUG SHIELD: ON" else "HUG SHIELD: OFF", if shieldEnabled then "Success" else "Info", 1.2)
		end
	elseif action == "VoidSaveState" then
		local nextEnabled = payload.Enabled == true
		if voidSaveEnabled ~= nextEnabled then
			voidSaveEnabled = nextEnabled
			showToast(if voidSaveEnabled then "AUTO VOID-SAVE: ON" else "AUTO VOID-SAVE: OFF", "Info", 1.2)
		end
	elseif action == "PlayVFX" or action == "VFX" then
		playClientVFX(payload)
	elseif action == "Notify" then
		local msg = if typeof(payload.Message) == "string" then payload.Message else ""
		if msg ~= "" then
			local kind: NotifyKind = if payload.Kind == "Warn" or payload.Kind == "Success" then payload.Kind else "Info"
			showToast(msg, kind, 1.8)
		end
	end
end)

--// Player Picker Drawer Builder (throttled when open)
local drawerRowPool: { TextButton } = {}

local function refreshPlayerDrawer(): { CandidateEntry }?
	if not isDrawerOpen then
		return nil
	end

	local candidates = collectAllValidCandidates(nil)
	drawerUnlockBtn.Visible = lockedTarget ~= nil
	drawerEmptyLabel.Visible = #candidates == 0

	local rowHeight = if currentInputMode == "Touch" then 38 else 30

	for i, entry in candidates do
		local row = drawerRowPool[i]
		if not row then
			row = Instance.new("TextButton")
			row.Name = "TargetRow_" .. tostring(i)
			row.AutoButtonColor = true
			row.Font = Enum.Font.GothamBold
			row.TextSize = 11
			row.Text = ""
			row.ZIndex = 12
			row.Parent = drawerScroll

			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0, 7)
			corner.Parent = row

			local nameLbl = Instance.new("TextLabel")
			nameLbl.Name = "NameLabel"
			nameLbl.Position = UDim2.fromOffset(8, 0)
			nameLbl.Size = UDim2.new(1, -108, 1, 0)
			nameLbl.BackgroundTransparency = 1
			nameLbl.Font = Enum.Font.GothamBold
			nameLbl.TextSize = 11
			nameLbl.TextXAlignment = Enum.TextXAlignment.Left
			nameLbl.TextTruncate = Enum.TextTruncate.AtEnd
			nameLbl.TextColor3 = Color3.fromRGB(240, 246, 255)
			nameLbl.ZIndex = 13
			nameLbl.Parent = row

			local badgeLbl = Instance.new("TextLabel")
			badgeLbl.Name = "BadgeLabel"
			badgeLbl.AnchorPoint = Vector2.new(1, 0.5)
			badgeLbl.Position = UDim2.new(1, -46, 0.5, 0)
			badgeLbl.Size = UDim2.fromOffset(52, 16)
			badgeLbl.BackgroundColor3 = HugConfig.VFX.ESP.ShieldedColor
			badgeLbl.Font = Enum.Font.GothamBlack
			badgeLbl.TextSize = 9
			badgeLbl.TextColor3 = Color3.fromRGB(255, 255, 255)
			badgeLbl.Text = "SHIELD"
			badgeLbl.Visible = false
			badgeLbl.ZIndex = 13
			badgeLbl.Parent = row

			local badgeCorner = Instance.new("UICorner")
			badgeCorner.CornerRadius = UDim.new(1, 0)
			badgeCorner.Parent = badgeLbl

			local distLbl = Instance.new("TextLabel")
			distLbl.Name = "DistLabel"
			distLbl.AnchorPoint = Vector2.new(1, 0)
			distLbl.Position = UDim2.new(1, -6, 0, 0)
			distLbl.Size = UDim2.new(0, 38, 1, 0)
			distLbl.BackgroundTransparency = 1
			distLbl.Font = Enum.Font.GothamBold
			distLbl.TextSize = 10
			distLbl.TextXAlignment = Enum.TextXAlignment.Right
			distLbl.TextColor3 = Color3.fromRGB(165, 185, 215)
			distLbl.ZIndex = 13
			distLbl.Parent = row

			drawerRowPool[i] = row
		end

		local isLockedRow = lockedTarget == entry.Model
		local inReach = isInHugReach(entry.Distance, entry.VerticalDelta)

		row.Visible = true
		row.LayoutOrder = i
		row.Size = UDim2.new(1, 0, 0, rowHeight)
		row.BackgroundColor3 = if isLockedRow
			then Color3.fromRGB(38, 118, 92)
			elseif inReach then Color3.fromRGB(28, 42, 62)
			else Color3.fromRGB(24, 29, 42)

		local nameLbl = row:FindFirstChild("NameLabel")
		local badgeLbl = row:FindFirstChild("BadgeLabel")
		local distLbl = row:FindFirstChild("DistLabel")

		if nameLbl and nameLbl:IsA("TextLabel") then
			nameLbl.Text = (if isLockedRow then "* " else "") .. getDisplayName(entry.Model)
		end
		if badgeLbl and badgeLbl:IsA("TextLabel") then
			badgeLbl.Visible = entry.Shielded
		end
		if distLbl and distLbl:IsA("TextLabel") then
			distLbl.Text = string.format("%.0fm", entry.Distance)
			distLbl.TextColor3 = if inReach then HugConfig.VFX.ESP.InRangeColor else Color3.fromRGB(155, 170, 196)
		end

		-- Bind current target via Attribute / closure lookup table
		row:SetAttribute("RowIndex", i)
	end

	for i = #candidates + 1, #drawerRowPool do
		drawerRowPool[i].Visible = false
	end

	-- Store latest candidate list for row click dispatch
	drawerFrame:SetAttribute("CandidateCount", #candidates)
	return candidates
end

local latestDrawerCandidates: { CandidateEntry } = {}

local function ensureDrawerRowClick(row: TextButton)
	if row:GetAttribute("ClickBound") then
		return
	end
	row:SetAttribute("ClickBound", true)
	row.Activated:Connect(function()
		local idx = row:GetAttribute("RowIndex")
		if typeof(idx) ~= "number" then
			return
		end
		local entry = latestDrawerCandidates[idx]
		if not entry then
			return
		end
		if lockedTarget == entry.Model then
			lockedTarget = nil
			showToast("TARGET UNLOCKED", "Info", 0.9)
		else
			lockedTarget = entry.Model
			triggerHaptic(0.3, 0.05, Enum.VibrationMotor.Small)
			showToast("LOCKED: " .. getDisplayName(entry.Model), "Success", 1.1)
		end
		lastDrawerRefreshAt = 0
	end)
end

--// ESP Billboards Updater (when espEnabled == true)
local espByModel: { [Model]: BillboardGui } = {}

local function refreshESPBillboards()
	if not espEnabled then
		if next(espByModel) ~= nil then
			for model, gui in espByModel do
				gui:Destroy()
				espByModel[model] = nil
			end
		end
		return
	end

	local candidates = collectAllValidCandidates(HugConfig.MaxESPRange)
	local activeSet: { [Model]: boolean } = {}

	for _, entry in candidates do
		-- Avoid duplicating primary target billboard on the focused candidate
		if targetBillboard.Enabled and entry.Model == displayedCandidate then
			continue
		end
		activeSet[entry.Model] = true

		local gui = espByModel[entry.Model]
		local head = entry.Model:FindFirstChild("Head") or entry.HRP
		if not (head and head:IsA("BasePart")) then
			continue
		end

		if not gui or not gui.Parent then
			gui = Instance.new("BillboardGui")
			gui.Name = "ESPTag"
			gui.Size = UDim2.fromOffset(148, 24)
			gui.StudsOffset = Vector3.new(0, 3.2, 0)
			gui.MaxDistance = HugConfig.MaxESPRange
			gui.AlwaysOnTop = true
			gui.Parent = espFolder

			local lbl = Instance.new("TextLabel")
			lbl.Name = "Label"
			lbl.Size = UDim2.fromScale(1, 1)
			lbl.BackgroundColor3 = Color3.fromRGB(14, 18, 28)
			lbl.BackgroundTransparency = 0.25
			lbl.Font = Enum.Font.GothamBold
			lbl.TextSize = 11
			lbl.TextTruncate = Enum.TextTruncate.AtEnd
			lbl.TextColor3 = Color3.fromRGB(240, 246, 255)
			lbl.Parent = gui

			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(1, 0)
			corner.Parent = lbl

			local pad = Instance.new("UIPadding")
			pad.PaddingLeft = UDim.new(0, 8)
			pad.PaddingRight = UDim.new(0, 8)
			pad.Parent = lbl

			local stroke = Instance.new("UIStroke")
			stroke.Name = "Stroke"
			stroke.Thickness = 1.2
			stroke.Parent = lbl

			espByModel[entry.Model] = gui
		end

		gui.Adornee = head
		local lbl = gui:FindFirstChild("Label")
		if lbl and lbl:IsA("TextLabel") then
			local accent = if entry.Shielded
				then HugConfig.VFX.ESP.ShieldedColor
				elseif isInHugReach(entry.Distance, entry.VerticalDelta) then HugConfig.VFX.ESP.InRangeColor
				else HugConfig.VFX.ESP.OutOfRangeColor

			local stroke = lbl:FindFirstChild("Stroke")
			if stroke and stroke:IsA("UIStroke") then
				stroke.Color = accent
			end
			local prefix = if entry.Shielded then "[SHIELD] " else ""
			lbl.Text = string.format("%s%s • %.0fm", prefix, getDisplayName(entry.Model), entry.Distance)
		end
	end

	for model, gui in espByModel do
		if not activeSet[model] or not model:IsDescendantOf(Workspace) then
			gui:Destroy()
			espByModel[model] = nil
		end
	end
end

--// Diffed HUD Refresh (zero redundant GUI property writes when unchanged)
local function setTextIfChanged(obj: TextLabel | TextButton, text: string)
	if obj.Text ~= text then
		obj.Text = text
	end
end

local function setColorIfChanged(obj: GuiObject, color: Color3)
	if obj.BackgroundColor3 ~= color then
		obj.BackgroundColor3 = color
	end
end

local function setButtonInteractive(btn: TextButton, active: boolean, activeColor: Color3)
	setColorIfChanged(btn, if active then activeColor else COLOR_BG_DISABLED)
	if btn.AutoButtonColor ~= active then
		btn.AutoButtonColor = active
	end
end

local function refreshHUD(candidate: Model?, dist: number?, dy: number?, now: number)
	local hints = getHints()

	-- Local shield highlight sync
	local localChar = localPlayer.Character
	local showShield = shieldEnabled and localChar ~= nil and localChar:IsDescendantOf(Workspace)
	if localShieldHighlight.Enabled ~= showShield then
		localShieldHighlight.Enabled = showShield
	end
	if showShield and localShieldHighlight.Adornee ~= localChar then
		localShieldHighlight.Adornee = localChar
	elseif not showShield and localShieldHighlight.Adornee ~= nil then
		localShieldHighlight.Adornee = nil
	end

	-- Mode & Utility buttons
	setTextIfChanged(modeButton, string.format("MODE: %s%s", string.upper(currentMode), hints.Mode))
	setTextIfChanged(listButton, "LIST" .. hints.List)
	setTextIfChanged(cycleButton, "NEXT" .. hints.Cycle)

	setTextIfChanged(shieldButton, (if shieldEnabled then "SHIELD: ON" else "SHIELD: OFF") .. hints.Shield)
	setColorIfChanged(shieldButton, if shieldEnabled then COLOR_SHIELD_ON else COLOR_BG_DISABLED)

	setTextIfChanged(voidSaveButton, (if voidSaveEnabled then "AUTO-SAVE: ON" else "AUTO-SAVE: OFF") .. hints.VoidSave)
	setColorIfChanged(voidSaveButton, if voidSaveEnabled then COLOR_VOIDSAVE_ON else COLOR_BG_DISABLED)

	setTextIfChanged(autoHugButton, if autoHugEnabled then "AUTO-HUG: ON" else "AUTO-HUG: OFF")
	setColorIfChanged(autoHugButton, if autoHugEnabled then COLOR_AUTOHUG_ON else COLOR_BG_DISABLED)

	setTextIfChanged(espButton, (if espEnabled then "ESP: ON" else "ESP: OFF") .. hints.ESP)
	setColorIfChanged(espButton, if espEnabled then COLOR_ESP_ON else COLOR_BG_DISABLED)

	local hasLock = lockedTarget ~= nil and not isHugging
	if unlockButton.Visible ~= hasLock then
		unlockButton.Visible = hasLock
	end

	-- Cooldown fill bar on Hug button
	local hugCdRemaining = if isHugging then 0 else math.max(0, HugConfig.HugCooldown - (now - lastHugRequestAt))
	if hugCdRemaining > 0 then
		local ratio = math.clamp(hugCdRemaining / HugConfig.HugCooldown, 0, 1)
		hugCooldownFill.Visible = true
		hugCooldownFill.Size = UDim2.new(ratio, 0, 0, 4)
	elseif hugCooldownFill.Visible then
		hugCooldownFill.Visible = false
	end

	-- Status + Primary & OP Action Buttons
	if isHugging and activeTarget and activeTarget:IsDescendantOf(Workspace) then
		local prefix = if isCarrying then "CARRYING: " else "HUGGING: "
		setTextIfChanged(statusLabel, prefix .. getDisplayName(activeTarget))
		if statusLabel.TextColor3 ~= Color3.fromRGB(110, 255, 195) then
			statusLabel.TextColor3 = Color3.fromRGB(110, 255, 195)
		end

		setTextIfChanged(hugButton, "RELEASE" .. hints.Hug)
		setButtonInteractive(hugButton, true, COLOR_HUG_RELEASE)

		local holdReady = (now - hugStartedAt) >= HugConfig.MinHoldBeforeYeet
		local yeetRem = math.max(0, HugConfig.YeetCooldown - (now - lastYeetAt))
		local slamRem = math.max(0, HugConfig.SuplexCooldown - (now - lastSuplexAt))
		local swapRem = math.max(0, HugConfig.SwapCooldown - (now - lastSwapAt))

		local yeetReady = holdReady and yeetRem <= 0
		local slamReady = holdReady and slamRem <= 0
		local swapReady = holdReady and swapRem <= 0

		setTextIfChanged(yeetButton, if yeetRem > 0 then string.format("%.1fs", yeetRem) else "YEET!" .. hints.Yeet)
		setButtonInteractive(yeetButton, yeetReady, COLOR_YEET_ACTIVE)

		setTextIfChanged(slamButton, if slamRem > 0 then string.format("%.1fs", slamRem) else "SLAM!" .. hints.Slam)
		setButtonInteractive(slamButton, slamReady, COLOR_SLAM_ACTIVE)

		setTextIfChanged(swapButton, if swapRem > 0 then string.format("%.1fs", swapRem) else "SWAP!" .. hints.Swap)
		setButtonInteractive(swapButton, swapReady, COLOR_SWAP_ACTIVE)
	elseif isVictim and victimHuggerChar and victimHuggerChar:IsDescendantOf(Workspace) then
		local verb = if isCarriedVictim then "CARRIED BY: " else "HUGGED BY: "
		setTextIfChanged(statusLabel, verb .. getDisplayName(victimHuggerChar))
		if statusLabel.TextColor3 ~= Color3.fromRGB(255, 182, 92) then
			statusLabel.TextColor3 = Color3.fromRGB(255, 182, 92)
		end
		setTextIfChanged(hugButton, "HUG" .. hints.Hug)
		setButtonInteractive(hugButton, false, COLOR_HUG_READY)
		setTextIfChanged(yeetButton, "YEET" .. hints.Yeet)
		setButtonInteractive(yeetButton, false, COLOR_YEET_ACTIVE)
		setTextIfChanged(slamButton, "SLAM" .. hints.Slam)
		setButtonInteractive(slamButton, false, COLOR_SLAM_ACTIVE)
		setTextIfChanged(swapButton, "SWAP" .. hints.Swap)
		setButtonInteractive(swapButton, false, COLOR_SWAP_ACTIVE)
	elseif candidate and dist and dy then
		local shielded = isTargetShielded(candidate)
		local inReach = isInHugReach(dist, dy)
		local hasFallbackReach = inReach
		if not hasFallbackReach and lockedTarget == candidate then
			local fallback = findNearestInRangeTarget()
			hasFallbackReach = fallback ~= nil
		end

		local lockPrefix = if lockedTarget == candidate then "LOCK: " else "NEAR: "
		local shieldTag = if shielded then " [SHIELD]" else ""
		setTextIfChanged(statusLabel, string.format("%s%s (%.1fm)%s", lockPrefix, getDisplayName(candidate), dist, shieldTag))

		local statusColor = if shielded
			then HugConfig.VFX.ESP.ShieldedColor
			elseif inReach then Color3.fromRGB(145, 248, 210)
			else Color3.fromRGB(238, 202, 118)
		if statusLabel.TextColor3 ~= statusColor then
			statusLabel.TextColor3 = statusColor
		end

		if hugCdRemaining > 0 then
			setTextIfChanged(hugButton, string.format("CD %.1fs", hugCdRemaining))
			setButtonInteractive(hugButton, false, COLOR_HUG_READY)
		elseif shielded and inReach then
			setTextIfChanged(hugButton, "SHIELDED")
			setButtonInteractive(hugButton, false, COLOR_HUG_READY)
		elseif hasFallbackReach then
			setTextIfChanged(hugButton, "HUG" .. hints.Hug)
			setButtonInteractive(hugButton, true, COLOR_HUG_READY)
		else
			setTextIfChanged(hugButton, "TOO FAR")
			setButtonInteractive(hugButton, false, COLOR_HUG_READY)
		end

		setTextIfChanged(yeetButton, "YEET" .. hints.Yeet)
		setButtonInteractive(yeetButton, false, COLOR_YEET_ACTIVE)
		setTextIfChanged(slamButton, "SLAM" .. hints.Slam)
		setButtonInteractive(slamButton, false, COLOR_SLAM_ACTIVE)
		setTextIfChanged(swapButton, "SWAP" .. hints.Swap)
		setButtonInteractive(swapButton, false, COLOR_SWAP_ACTIVE)
	else
		local idleText = if currentInputMode == "Touch" then "TAP PLAYER TO LOCK" else "NO TARGET IN RANGE"
		setTextIfChanged(statusLabel, idleText)
		if statusLabel.TextColor3 ~= Color3.fromRGB(156, 170, 194) then
			statusLabel.TextColor3 = Color3.fromRGB(156, 170, 194)
		end
		setTextIfChanged(hugButton, "HUG" .. hints.Hug)
		setButtonInteractive(hugButton, false, COLOR_HUG_READY)
		setTextIfChanged(yeetButton, "YEET" .. hints.Yeet)
		setButtonInteractive(yeetButton, false, COLOR_YEET_ACTIVE)
		setTextIfChanged(slamButton, "SLAM" .. hints.Slam)
		setButtonInteractive(slamButton, false, COLOR_SLAM_ACTIVE)
		setTextIfChanged(swapButton, "SWAP" .. hints.Swap)
		setButtonInteractive(swapButton, false, COLOR_SWAP_ACTIVE)
	end

	-- Primary World Target Highlight + Overhead Pill
	if candidate and dist and dy and not isHugging then
		displayedCandidate = candidate
		local shielded = isTargetShielded(candidate)
		local inReach = isInHugReach(dist, dy)
		local isLocked = lockedTarget == candidate
		local accent = if shielded
			then HugConfig.VFX.ESP.ShieldedColor
			elseif isLocked then HugConfig.VFX.ESP.LockedColor
			elseif inReach then HugConfig.VFX.ESP.InRangeColor
			else HugConfig.VFX.ESP.OutOfRangeColor

		if targetHighlight.Adornee ~= candidate then
			targetHighlight.Adornee = candidate
		end
		if targetHighlight.FillColor ~= accent then
			targetHighlight.FillColor = accent
		end
		if not targetHighlight.Enabled then
			targetHighlight.Enabled = true
		end

		local head = candidate:FindFirstChild("Head") or candidate:FindFirstChild("HumanoidRootPart")
		if head and head:IsA("BasePart") then
			if targetBillboard.Adornee ~= head then
				targetBillboard.Adornee = head
			end
			if tagStroke.Color ~= accent then
				tagStroke.Color = accent
			end
			local badge = if shielded then "[SHIELD] " elseif isLocked then "[LOCK] " else ""
			setTextIfChanged(tagPill, string.format("%s%s • %.1fm", badge, getDisplayName(candidate), dist))
			if not targetBillboard.Enabled then
				targetBillboard.Enabled = true
			end
		elseif targetBillboard.Enabled then
			targetBillboard.Enabled = false
		end
	else
		displayedCandidate = nil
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

--// RunService.PreSimulation: Procedural R6/R15 Motor6D.Transform Poses + Launch Anti-Friction Guard
local POSE_TABLE: { [string]: { [string]: { [string]: CFrame } } } = HugConfig.PoseAngles :: any

local function applyPoseToRig(cache: RigCache, poseKind: PoseKind)
	local animator = cache.Animator
	if animator and animator.EvaluationThrottled then
		return
	end
	local byRig = POSE_TABLE[poseKind]
	if not byRig then
		return
	end
	local jointOffsets = byRig[cache.RigKey]
	if not jointOffsets then
		return
	end
	for jointKey, targetTransform in jointOffsets do
		local motor = cache.Motors[jointKey]
		if motor and motor.Parent then
			motor.Transform = targetTransform
		end
	end
end

RunService.PreSimulation:Connect(function()
	-- Re-enforce client launch velocity briefly so ground friction cannot swallow Yeet/Slam/VoidSave
	if pendingImpulseFrames > 0 then
		pendingImpulseFrames -= 1
		local _, hum, hrp = getLocalRootParts()
		if hum and hrp and hum.Health > 0 and pendingImpulseVelocity then
			hrp.AssemblyLinearVelocity = pendingImpulseVelocity
			if pendingImpulseAngular then
				hrp.AssemblyAngularVelocity = pendingImpulseAngular
			end
		else
			pendingImpulseFrames = 0
		end
		if pendingImpulseFrames <= 0 then
			pendingImpulseVelocity = nil
			pendingImpulseAngular = nil
		end
	end

	-- Override arm Motor6D.Transform after Animator evaluation for local + replicated huggers
	local localChar = localPlayer.Character
	for charModel, cache in rigCaches do
		if charModel == localChar then
			local huggingLocal = isHugging or (charModel:GetAttribute(HugConfig.Attributes.IsHugging) == true)
			if huggingLocal then
				local modeAttr = charModel:GetAttribute(HugConfig.Attributes.HugMode)
				local poseKind: PoseKind = if isCarrying or currentMode == "Carry" or modeAttr == "Carry"
					then "Carry"
					else "Hug"
				applyPoseToRig(cache, poseKind)
			end
		elseif charModel:GetAttribute(HugConfig.Attributes.IsHugging) == true then
			local modeAttr = charModel:GetAttribute(HugConfig.Attributes.HugMode)
			local poseKind: PoseKind = if modeAttr == "Carry" then "Carry" else "Hug"
			applyPoseToRig(cache, poseKind)
		end
	end
end)

--// RunService.PostSimulation: Target Scanning, HUD Refresh, Auto-Hug, ESP, Camera Shake
RunService.PostSimulation:Connect(function()
	local now = os.clock()

	-- Subtle camera shake via Humanoid.CameraOffset (never fights Roblox CameraScript)
	local _, localHum = getLocalRootParts()
	if localHum then
		if now < cameraShakeEndAt and cameraShakeIntensity > 0 then
			local remainingRatio = math.clamp((cameraShakeEndAt - now) / cameraShakeDuration, 0, 1)
			local mag = cameraShakeIntensity * remainingRatio
			localHum.CameraOffset = Vector3.new(
				(math.random() * 2 - 1) * mag,
				(math.random() * 2 - 1) * mag,
				(math.random() * 2 - 1) * mag * 0.5
			)
			cameraShakeApplied = true
		elseif cameraShakeApplied then
			localHum.CameraOffset = Vector3.zero
			cameraShakeIntensity = 0
			cameraShakeApplied = false
		end
	end

	-- Clear stale activeTarget if target vanished before server state packet arrived
	if isHugging and activeTarget and not activeTarget:IsDescendantOf(Workspace) then
		activeTarget = nil
	end

	local candidate, _, dist, dy = findBestDisplayTarget()
	refreshHUD(candidate, dist, dy, now)

	-- Auto-Hug OP Magnet Mode (respects grace period after detach/yeet/slam/swap/jump)
	if autoHugEnabled and not isHugging and not isVictim then
		if
			(now - lastAutoHugAttemptAt) >= 0.2
			and (now - lastHugRequestAt) >= HugConfig.HugCooldown
			and (now - lastDetachAt) >= 1.2
			and (now - lastJumpDetachAt) >= 1.2
		then
			local autoTarget: Model? = nil
			if lockedTarget then
				local ok, _, lDist, lDy = isValidTargetModel(lockedTarget)
				if ok and lDist and lDy and isInHugReach(lDist, lDy) and not isTargetShielded(lockedTarget) then
					autoTarget = lockedTarget
				end
			else
				local nearest = findNearestInRangeTarget()
				if nearest and not isTargetShielded(nearest) then
					autoTarget = nearest
				end
			end
			if autoTarget then
				lastAutoHugAttemptAt = now
				triggerHug(true)
			end
		end
	end

	-- Throttled Player Picker Drawer refresh
	if isDrawerOpen and (now - lastDrawerRefreshAt) >= DRAWER_REFRESH_INTERVAL then
		lastDrawerRefreshAt = now
		local refreshed = refreshPlayerDrawer()
		if refreshed then
			latestDrawerCandidates = refreshed
			for i = 1, #refreshed do
				ensureDrawerRowClick(drawerRowPool[i])
			end
		end
	end

	-- Throttled ESP refresh
	if (now - lastESPRefreshAt) >= ESP_REFRESH_INTERVAL then
		lastESPRefreshAt = now
		refreshESPBillboards()
	end
end)

--// Respawn & Initial Setup
localPlayer.CharacterRemoving:Connect(function()
	isHugging = false
	isCarrying = false
	isVictim = false
	isCarriedVictim = false
	victimHuggerChar = nil
	activeTarget = nil
	lockedTarget = nil
	displayedCandidate = nil
	tumbleToken += 1
	pendingImpulseFrames = 0
	pendingImpulseVelocity = nil
	pendingImpulseAngular = nil
	cameraShakeEndAt = 0
	cameraShakeApplied = false

	targetHighlight.Enabled = false
	targetHighlight.Adornee = nil
	targetBillboard.Enabled = false
	targetBillboard.Adornee = nil
	localShieldHighlight.Enabled = false
	localShieldHighlight.Adornee = nil
end)

localPlayer.CharacterAdded:Connect(function(char: Model)
	registerCharacterCache(char)
	-- Sync local shield highlight if shield persisted across respawn
	if localPlayer:GetAttribute(HugConfig.Attributes.HugShield) == true then
		shieldEnabled = true
	end
end)

-- Initial sync with replicated player attribute if already set
if localPlayer:GetAttribute(HugConfig.Attributes.HugShield) == true then
	shieldEnabled = true
end

applyResponsiveLayout(true)
