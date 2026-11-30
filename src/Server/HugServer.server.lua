--!strict
-- ServerScriptService/HugServer.server.lua
-- Server-authoritative v2.0 OP Troll Tower Hug backend.
-- Supports R6 + R15, PC + Mobile + Gamepad, Players + CollectionService "HuggableNPC" rigs.
-- All modes (Front, Back, HeadRide, Orbit, UpsideDown, Carry), Mega Yeet, Suplex Slam,
-- Ledge Bait Swap, Server Auto Void-Save, Hug Shield, CollisionGroups, and anti-exploit guards.

local CollectionService = game:GetService("CollectionService")
local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local HugConfig = require(ReplicatedStorage:WaitForChild("HugConfig") :: ModuleScript)

type HugMode = "Front" | "Back" | "HeadRide" | "Orbit" | "UpsideDown" | "Carry"
type VFXEffect = "Shockwave" | "SuplexSlam" | "SwapBlink" | "VoidSave" | "ShieldToggle"
type NotifyKind = "Info" | "Warn" | "Success"
type LeaseRole = "None" | "Dominant" | "Attached"

type SavedPartProps = {
	OriginalCollisionGroup: string,
	OriginalMassless: boolean,
	OriginalRootPriority: number,
}

type CharLease = {
	Char: Model,
	Humanoid: Humanoid,
	HRP: BasePart,
	SavedParts: { [BasePart]: SavedPartProps },
	SavedAutoRotate: boolean,
	SavedPlatformStand: boolean,
	SavedWalkSpeed: number,
	AttachedCount: number,
	DominantCount: number,
	CurrentRole: LeaseRole,
	DescendantConn: RBXScriptConnection?,
	GraceGeneration: number,
}

type HugSession = {
	HuggerPlayer: Player,
	HuggerChar: Model,
	HuggerHumanoid: Humanoid,
	HuggerHRP: BasePart,
	TargetChar: Model,
	TargetPlayer: Player?,
	TargetHumanoid: Humanoid,
	TargetHRP: BasePart,
	Mode: HugMode,
	Weld: Weld?,
	OrbitAngle: number,
	OrbitRadius: number,
	OrbitHeight: number,
	AttachedAt: number,
	IsSuplexing: boolean,
	LastSafePosition: Vector3?,
	LastSafeSampleAt: number,
	Connections: { RBXScriptConnection },
	WeldConn: RBXScriptConnection?,
}

--// ============================================================================
--// 1. PhysicsService CollisionGroups Setup
--// ============================================================================

local HUGGER_GROUP = HugConfig.CollisionGroups.Hugger
local TARGET_GROUP = HugConfig.CollisionGroups.Target
local DEFAULT_GROUP = HugConfig.CollisionGroups.Default

local function setupCollisionGroups()
	if not PhysicsService:IsCollisionGroupRegistered(HUGGER_GROUP) then
		PhysicsService:RegisterCollisionGroup(HUGGER_GROUP)
	end
	if not PhysicsService:IsCollisionGroupRegistered(TARGET_GROUP) then
		PhysicsService:RegisterCollisionGroup(TARGET_GROUP)
	end

	-- Passive welded bodies never collide with targets, other passive riders, or world geometry
	-- (prevents Humanoid CanCollide resets from snagging ledges or flinging the welded assembly).
	PhysicsService:CollisionGroupSetCollidable(HUGGER_GROUP, TARGET_GROUP, false)
	PhysicsService:CollisionGroupSetCollidable(HUGGER_GROUP, HUGGER_GROUP, false)
	PhysicsService:CollisionGroupSetCollidable(HUGGER_GROUP, DEFAULT_GROUP, false)
end

setupCollisionGroups()

--// ============================================================================
--// 2. Remotes Provisioning (ReplicatedStorage.HugRemotes)
--// ============================================================================

local function getOrCreateRemotesFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild(HugConfig.RemotesFolderName)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = HugConfig.RemotesFolderName
	folder.Parent = ReplicatedStorage
	return folder
end

local remotesFolder: Folder = getOrCreateRemotesFolder()

local function ensureRemoteEvent(name: string): RemoteEvent
	local existing = remotesFolder:FindFirstChild(name)
	if existing and existing:IsA("RemoteEvent") then
		return existing
	end
	local remote = Instance.new("RemoteEvent")
	remote.Name = name
	remote.Parent = remotesFolder
	return remote
end

local RequestHugRemote = ensureRemoteEvent(HugConfig.Remotes.RequestHug)
local SwitchHugModeRemote = ensureRemoteEvent(HugConfig.Remotes.SwitchHugMode)
local TrollYeetRemote = ensureRemoteEvent(HugConfig.Remotes.TrollYeet)
local SuplexSlamRemote = ensureRemoteEvent(HugConfig.Remotes.SuplexSlam)
local LedgeSwapRemote = ensureRemoteEvent(HugConfig.Remotes.LedgeSwap)
local ToggleShieldRemote = ensureRemoteEvent(HugConfig.Remotes.ToggleShield)
local ToggleVoidSaveRemote = ensureRemoteEvent(HugConfig.Remotes.ToggleVoidSave)
local HugStateChangedRemote = ensureRemoteEvent(HugConfig.Remotes.HugStateChanged)
-- Unified TrollAction remote ("Yeet" | "Slam" | "Swap") kept in full sync with individual remotes
local TrollActionRemote = ensureRemoteEvent(HugConfig.Remotes.TrollAction)

--// ============================================================================
--// 3. Server State Registries
--// ============================================================================

local activeByHugger: { [Model]: HugSession } = {}
local attachedSessionByPassive: { [Model]: HugSession } = {}
local charLeases: { [Model]: CharLease } = {}
local tumbleGeneration: { [Model]: number } = {}
local authorityGeneration: { [Model]: number } = {}

local shieldEnabled: { [Player]: boolean } = {}
local voidSaveEnabled: { [Player]: boolean } = {}
local playerConnections: { [Player]: { RBXScriptConnection } } = {}

-- Granular per-player cooldown maps (cleaned on PlayerRemoving)
local lastHugTime: { [Player]: number } = {}
local lastModeSwitchTime: { [Player]: number } = {}
local lastYeetTime: { [Player]: number } = {}
local lastSuplexTime: { [Player]: number } = {}
local lastSwapTime: { [Player]: number } = {}
local lastShieldTime: { [Player]: number } = {}
local lastVoidSaveTime: { [Player]: number } = {}
local lastVoidSaveToggleTime: { [Player]: number } = {}

--// ============================================================================
--// 4. Utility & Spatial Validation Helpers
--// ============================================================================

local function getCharacterParts(character: Model): (Humanoid?, BasePart?)
	local hum = character:FindFirstChildOfClass("Humanoid")
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if hum and hrp and hrp:IsA("BasePart") then
		return hum, hrp
	end
	return nil, nil
end

local function isAliveInWorkspace(character: Model?, hum: Humanoid?, hrp: BasePart?): boolean
	if not character or not hum or not hrp then
		return false
	end
	if not character:IsDescendantOf(Workspace) then
		return false
	end
	if not hum.Parent or not hrp.Parent then
		return false
	end
	if hum.Health <= 0 or hum:GetState() == Enum.HumanoidStateType.Dead then
		return false
	end
	return true
end

local function safeSetNetworkOwner(part: BasePart, owner: Player?)
	if not part.Parent or part.Anchored or not part:IsDescendantOf(Workspace) then
		return
	end
	pcall(function()
		part:SetNetworkOwner(owner)
	end)
end

local function getSessionDominantChar(session: HugSession): Model
	if session.Mode == "Carry" or session.IsSuplexing then
		return session.HuggerChar
	end
	return session.TargetChar
end

local function getSessionPassiveChar(session: HugSession): Model
	if session.Mode == "Carry" or session.IsSuplexing then
		return session.TargetChar
	end
	return session.HuggerChar
end

local function getAssemblyRootChar(startChar: Model): Model
	local cursor: Model = startChar
	local steps = 0
	while steps < HugConfig.MaxChainDepth + 2 do
		local parentSession = attachedSessionByPassive[cursor]
		if not parentSession then
			break
		end
		cursor = getSessionDominantChar(parentSession)
		steps += 1
	end
	return cursor
end

local function syncAssemblyNetworkOwner(startChar: Model)
	local rootChar = getAssemblyRootChar(startChar)
	local rootPlayer = Players:GetPlayerFromCharacter(rootChar)
	local _, rootHRP = getCharacterParts(rootChar)
	if rootHRP and (authorityGeneration[rootChar] == nil) then
		safeSetNetworkOwner(rootHRP, rootPlayer)
	end

	-- Propagate ownership to any passive characters welded beneath this root
	for passiveChar, session in attachedSessionByPassive do
		if getAssemblyRootChar(passiveChar) == rootChar then
			local passiveHRP = if passiveChar == session.HuggerChar then session.HuggerHRP else session.TargetHRP
			if authorityGeneration[passiveChar] == nil then
				safeSetNetworkOwner(passiveHRP, rootPlayer)
			end
		end
	end
end

local function flattenVectorXZ(vec: Vector3): Vector3?
	local flat = Vector3.new(vec.X, 0, vec.Z)
	if flat.Magnitude > 0.001 then
		return flat.Unit
	end
	return nil
end

local function validateAimDirection(aimArg: unknown): Vector3?
	if typeof(aimArg) ~= "Vector3" then
		return nil
	end
	local v = aimArg :: Vector3
	if v.X ~= v.X or v.Y ~= v.Y or v.Z ~= v.Z then
		return nil
	end
	if math.abs(v.X) > 1e6 or math.abs(v.Y) > 1e6 or math.abs(v.Z) > 1e6 then
		return nil
	end
	local mag = v.Magnitude
	if mag < 0.01 then
		return nil
	end
	return v / mag
end

local function getFallbackForward(huggerHRP: BasePart, targetHRP: BasePart): Vector3
	local flatHugger = flattenVectorXZ(huggerHRP.CFrame.LookVector)
	if flatHugger then
		return flatHugger
	end
	local flatTarget = flattenVectorXZ(targetHRP.CFrame.LookVector)
	if flatTarget then
		return flatTarget
	end
	return Vector3.new(0, 0, -1)
end

local function isPointInsideBox(cf: CFrame, size: Vector3, point: Vector3): boolean
	local rel = cf:PointToObjectSpace(point)
	local half = size * 0.5
	return math.abs(rel.X) <= half.X and math.abs(rel.Y) <= half.Y and math.abs(rel.Z) <= half.Z
end

local function isInSafeZone(character: Model, hrp: BasePart): boolean
	if character:FindFirstChildOfClass("ForceField") ~= nil then
		return true
	end
	local pos = hrp.Position
	for _, tagged in CollectionService:GetTagged(HugConfig.Tags.SafeZone) do
		if tagged:IsDescendantOf(Workspace) then
			if tagged:IsA("BasePart") then
				if isPointInsideBox(tagged.CFrame, tagged.Size, pos) then
					return true
				end
			elseif tagged:IsA("Model") then
				local cf, size = tagged:GetBoundingBox()
				if isPointInsideBox(cf, size, pos) then
					return true
				end
			end
		end
	end
	return false
end

local function hasLineOfSight(huggerChar: Model, huggerHRP: BasePart, targetChar: Model, targetHRP: BasePart): boolean
	local origin = huggerHRP.Position
	local delta = targetHRP.Position - origin
	if delta.Magnitude < 0.5 then
		return true
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { huggerChar, targetChar }
	params.IgnoreWater = true
	params.RespectCanCollide = true

	local result = Workspace:Raycast(origin, delta, params)
	return result == nil
end

local function isTargetShielded(targetChar: Model, targetPlayer: Player?): boolean
	if not HugConfig.AllowHugShield then
		return false
	end
	if targetPlayer and shieldEnabled[targetPlayer] == true then
		return true
	end
	return targetChar:GetAttribute(HugConfig.Attributes.HugShield) == true
end

local function countHuggersOnTarget(targetChar: Model, excludeHugger: Model?): number
	local count = 0
	for huggerChar, session in activeByHugger do
		if huggerChar ~= excludeHugger and session.TargetChar == targetChar then
			count += 1
		end
	end
	return count
end

-- Fail-closed cycle and chain depth check on the directed attachment graph (passive -> dominant).
local function wouldViolateChainOrCycle(
	proposedPassive: Model,
	proposedDominant: Model,
	ignoreSession: HugSession?
): boolean
	if proposedPassive == proposedDominant then
		return true
	end

	-- Walk ancestors above proposedDominant
	local upDepth = 0
	local cursor: Model? = proposedDominant
	while cursor do
		if cursor == proposedPassive then
			return true
		end
		if upDepth >= HugConfig.MaxChainDepth then
			return true -- Fail closed!
		end
		local parentSession = attachedSessionByPassive[cursor]
		if not parentSession or parentSession == ignoreSession then
			break
		end
		cursor = getSessionDominantChar(parentSession)
		upDepth += 1
	end

	-- Compute deepest subtree below proposedPassive so total chain never exceeds MaxChainDepth
	local maxDownDepth = 0
	local function measureDown(node: Model, depth: number)
		if depth > maxDownDepth then
			maxDownDepth = depth
		end
		if depth >= HugConfig.MaxChainDepth then
			return
		end
		for passiveChar, session in attachedSessionByPassive do
			if session ~= ignoreSession and getSessionDominantChar(session) == node then
				measureDown(passiveChar, depth + 1)
			end
		end
	end
	measureDown(proposedPassive, 0)

	if (upDepth + 1 + maxDownDepth) > HugConfig.MaxChainDepth then
		return true
	end
	return false
end

local function sendNotify(player: Player?, message: string, kind: NotifyKind)
	if not player or not player.Parent then
		return
	end
	HugStateChangedRemote:FireClient(player, {
		Action = "Notify",
		Message = message,
		Kind = kind,
	})
end

local function broadcastVFX(
	effect: VFXEffect,
	position: Vector3,
	secondaryPosition: Vector3?,
	direction: Vector3?,
	targetChar: Model?,
	enabled: boolean?
)
	HugStateChangedRemote:FireAllClients({
		Action = "PlayVFX",
		Effect = effect,
		Position = position,
		SecondaryPosition = secondaryPosition,
		Direction = direction,
		TargetChar = targetChar,
		Enabled = enabled,
	})
end

local function stampYeetCredit(targetChar: Model, huggerPlayer: Player)
	targetChar:SetAttribute(HugConfig.Attributes.LastYeetedByUserId, huggerPlayer.UserId)
	targetChar:SetAttribute(HugConfig.Attributes.LastYeetedAt, Workspace:GetServerTimeNow())
end

local function setHuggerAttributes(huggerChar: Model, isHugging: boolean, mode: HugMode?, targetPlayer: Player?)
	if not huggerChar.Parent then
		return
	end
	huggerChar:SetAttribute(HugConfig.Attributes.IsHugging, isHugging)
	if isHugging and mode then
		huggerChar:SetAttribute(HugConfig.Attributes.HugMode, mode)
		huggerChar:SetAttribute(HugConfig.Attributes.HugTargetUserId, if targetPlayer then targetPlayer.UserId else 0)
	else
		huggerChar:SetAttribute(HugConfig.Attributes.HugMode, nil)
		huggerChar:SetAttribute(HugConfig.Attributes.HugTargetUserId, nil)
	end
end

--// ============================================================================
--// 5. Character Physics Lease Manager (Ref-Counted + Grace Window + Mid-Hug Tools)
--// ============================================================================

local function applyPartPropsForRole(lease: CharLease, part: BasePart, props: SavedPartProps, role: LeaseRole)
	if not part.Parent then
		return
	end
	if role == "Attached" then
		part.Massless = true
		part.CollisionGroup = HUGGER_GROUP
		if part == lease.HRP then
			part.RootPriority = HugConfig.Physics.HuggerRootPriority
		end
	elseif role == "Dominant" then
		part.Massless = props.OriginalMassless
		part.CollisionGroup = TARGET_GROUP
		if part == lease.HRP then
			part.RootPriority = HugConfig.Physics.DominantRootPriority
		end
	end
end

local function snapshotPartInLease(lease: CharLease, part: BasePart)
	if lease.SavedParts[part] then
		return
	end
	local props: SavedPartProps = {
		OriginalCollisionGroup = part.CollisionGroup,
		OriginalMassless = part.Massless,
		OriginalRootPriority = part.RootPriority,
	}
	lease.SavedParts[part] = props
	if lease.CurrentRole ~= "None" then
		applyPartPropsForRole(lease, part, props, lease.CurrentRole)
	end
end

local function getOrCreateLease(character: Model, humanoid: Humanoid, hrp: BasePart): CharLease
	local existing = charLeases[character]
	if existing then
		existing.GraceGeneration += 1
		existing.Humanoid = humanoid
		existing.HRP = hrp
		if not existing.DescendantConn then
			existing.DescendantConn = character.DescendantAdded:Connect(function(descendant: Instance)
				if descendant:IsA("BasePart") then
					snapshotPartInLease(existing, descendant)
				end
			end)
		end
		return existing
	end

	local lease: CharLease = {
		Char = character,
		Humanoid = humanoid,
		HRP = hrp,
		SavedParts = {},
		SavedAutoRotate = humanoid.AutoRotate,
		SavedPlatformStand = humanoid.PlatformStand,
		SavedWalkSpeed = humanoid.WalkSpeed,
		AttachedCount = 0,
		DominantCount = 0,
		CurrentRole = "None",
		DescendantConn = nil,
		GraceGeneration = 1,
	}

	for _, descendant in character:GetDescendants() do
		if descendant:IsA("BasePart") then
			lease.SavedParts[descendant] = {
				OriginalCollisionGroup = descendant.CollisionGroup,
				OriginalMassless = descendant.Massless,
				OriginalRootPriority = descendant.RootPriority,
			}
		end
	end

	lease.DescendantConn = character.DescendantAdded:Connect(function(descendant: Instance)
		if descendant:IsA("BasePart") then
			snapshotPartInLease(lease, descendant)
		end
	end)

	charLeases[character] = lease
	return lease
end

local function updateLeasePhysics(lease: CharLease, isCarryDominant: boolean?)
	local newRole: LeaseRole = "None"
	if lease.AttachedCount > 0 then
		newRole = "Attached"
	elseif lease.DominantCount > 0 then
		newRole = "Dominant"
	end

	lease.CurrentRole = newRole
	if newRole == "None" then
		return
	end

	local hrpPriority = HugConfig.Physics.DominantRootPriority
	if newRole == "Attached" then
		hrpPriority = if isCarryDominant == false
			then HugConfig.Carry.VictimRootPriority
			else HugConfig.Physics.HuggerRootPriority
	elseif isCarryDominant == true then
		hrpPriority = HugConfig.Carry.HuggerRootPriority
	end

	for part, props in lease.SavedParts do
		if part.Parent then
			applyPartPropsForRole(lease, part, props, newRole)
			if part == lease.HRP then
				part.RootPriority = hrpPriority
			end
		end
	end

	if lease.Humanoid.Parent then
		if newRole == "Attached" then
			lease.Humanoid.PlatformStand = true
			lease.Humanoid.AutoRotate = false
		else
			-- Dominant character walks freely
			if tumbleGeneration[lease.Char] == nil then
				lease.Humanoid.PlatformStand = false
			end
			lease.Humanoid.AutoRotate = lease.SavedAutoRotate
			if isCarryDominant == true then
				lease.Humanoid.WalkSpeed = lease.SavedWalkSpeed * HugConfig.Carry.WalkSpeedMultiplier
			else
				lease.Humanoid.WalkSpeed = lease.SavedWalkSpeed
			end
		end
	end
end

local function restoreLeaseCollisionGroups(lease: CharLease)
	for part, props in lease.SavedParts do
		if part.Parent then
			part.CollisionGroup = props.OriginalCollisionGroup
		end
	end
end

local function releaseLeaseRole(character: Model, role: "Attached" | "Dominant", skipCollisionGrace: boolean)
	local lease = charLeases[character]
	if not lease then
		return
	end

	if role == "Attached" then
		lease.AttachedCount = math.max(0, lease.AttachedCount - 1)
	else
		lease.DominantCount = math.max(0, lease.DominantCount - 1)
	end

	if lease.AttachedCount > 0 or lease.DominantCount > 0 then
		updateLeasePhysics(lease, nil)
		return
	end

	-- No remaining active sessions hold this character; restore physics immediately
	-- and defer CollisionGroup restoration by DetachCollisionGrace to avoid overlap flings.
	lease.CurrentRole = "None"
	lease.GraceGeneration += 1
	local expectedGen = lease.GraceGeneration

	if lease.DescendantConn then
		lease.DescendantConn:Disconnect()
		lease.DescendantConn = nil
	end

	for part, props in lease.SavedParts do
		if part.Parent then
			part.Massless = props.OriginalMassless
			part.RootPriority = props.OriginalRootPriority
		end
	end

	if lease.Humanoid.Parent then
		lease.Humanoid.AutoRotate = lease.SavedAutoRotate
		lease.Humanoid.WalkSpeed = lease.SavedWalkSpeed
		if tumbleGeneration[character] == nil then
			lease.Humanoid.PlatformStand = lease.SavedPlatformStand
		end
	end

	if skipCollisionGrace or HugConfig.DetachCollisionGrace <= 0 then
		restoreLeaseCollisionGroups(lease)
		charLeases[character] = nil
	else
		task.delay(HugConfig.DetachCollisionGrace, function()
			local current = charLeases[character]
			if not current or current ~= lease or current.GraceGeneration ~= expectedGen then
				return
			end
			restoreLeaseCollisionGroups(lease)
			charLeases[character] = nil
		end)
	end
end

local function forceReleaseLease(character: Model)
	local lease = charLeases[character]
	if not lease then
		return
	end
	lease.GraceGeneration += 1
	if lease.DescendantConn then
		lease.DescendantConn:Disconnect()
		lease.DescendantConn = nil
	end
	for part, props in lease.SavedParts do
		if part.Parent then
			part.Massless = props.OriginalMassless
			part.RootPriority = props.OriginalRootPriority
			part.CollisionGroup = props.OriginalCollisionGroup
		end
	end
	if lease.Humanoid.Parent then
		lease.Humanoid.AutoRotate = lease.SavedAutoRotate
		lease.Humanoid.WalkSpeed = lease.SavedWalkSpeed
		if tumbleGeneration[character] == nil then
			lease.Humanoid.PlatformStand = lease.SavedPlatformStand
		end
	end
	charLeases[character] = nil
end

--// ============================================================================
--// 6. Server-Authoritative Launch & Tumble Engine
--// ============================================================================

local function applyServerAuthoritativeLaunch(
	targetChar: Model,
	targetPlayer: Player?,
	targetHum: Humanoid,
	targetHRP: BasePart,
	velocity: Vector3,
	angularVelocity: Vector3,
	tumbleDuration: number,
	clientAction: "ApplyYeet" | "ApplySuplex" | "ApplyTeleport",
	teleportCFrame: CFrame?,
	authorityDurationOverride: number?
)
	if not targetHRP.Parent or not targetChar:IsDescendantOf(Workspace) then
		return
	end

	-- Bump generations so previous timers cannot prematurely override a newer launch
	local authGen = (authorityGeneration[targetChar] or 0) + 1
	authorityGeneration[targetChar] = authGen

	-- Temporarily hold server ownership so exploiters cannot ignore client velocity requests
	safeSetNetworkOwner(targetHRP, nil)

	if teleportCFrame then
		targetHRP.CFrame = teleportCFrame
	end

	if tumbleDuration > 0 and targetHum.Parent then
		local tGen = (tumbleGeneration[targetChar] or 0) + 1
		tumbleGeneration[targetChar] = tGen
		targetHum.PlatformStand = true

		task.delay(tumbleDuration, function()
			if tumbleGeneration[targetChar] ~= tGen then
				return
			end
			tumbleGeneration[targetChar] = nil
			-- Only clear PlatformStand if the victim was not re-attached into another hug/carry
			local lease = charLeases[targetChar]
			if (not lease or lease.AttachedCount == 0) and targetHum.Parent then
				targetHum.PlatformStand = false
			end
		end)
	end

	-- Single clean velocity write (no conflicting ApplyImpulse)
	targetHRP.AssemblyLinearVelocity = velocity
	targetHRP.AssemblyAngularVelocity = angularVelocity

	-- Notify victim client for responsive feel/camera feedback
	if targetPlayer and targetPlayer.Parent then
		if clientAction == "ApplyTeleport" and teleportCFrame then
			HugStateChangedRemote:FireClient(targetPlayer, {
				Action = "ApplyTeleport",
				TargetCFrame = teleportCFrame,
				Velocity = velocity,
				TumbleDuration = tumbleDuration,
			})
		else
			HugStateChangedRemote:FireClient(targetPlayer, {
				Action = clientAction,
				Velocity = velocity,
				AngularVelocity = angularVelocity,
				TumbleDuration = tumbleDuration,
			})
		end
	end

	-- Release temporary server ownership back to target player (or keep server for NPCs)
	local authHold = authorityDurationOverride or HugConfig.ServerAuthorityYeetDuration
	task.delay(authHold, function()
		if authorityGeneration[targetChar] ~= authGen then
			return
		end
		authorityGeneration[targetChar] = nil
		if targetHRP.Parent and targetChar:IsDescendantOf(Workspace) then
			if attachedSessionByPassive[targetChar] then
				syncAssemblyNetworkOwner(targetChar)
			else
				safeSetNetworkOwner(targetHRP, targetPlayer)
			end
		end
	end)
end

--// ============================================================================
--// 7. Weld Construction & State Notification
--// ============================================================================

local function computeInitialOrbitAngle(targetHRP: BasePart, huggerHRP: BasePart): number
	local rel = targetHRP.CFrame:PointToObjectSpace(huggerHRP.Position)
	if (rel.X * rel.X + rel.Z * rel.Z) < 0.01 then
		return 0
	end
	return math.atan2(-rel.X, -rel.Z)
end

local function computeOrbitC0(angle: number, height: number, radius: number): CFrame
	return CFrame.Angles(0, angle, 0) * CFrame.new(0, height, -radius) * CFrame.Angles(0, math.pi, 0)
end

local function computeOrbitDimensions(targetHum: Humanoid, huggerHum: Humanoid): (number, number)
	local scaled = HugConfig.GetScaledOffset("Orbit", targetHum, huggerHum)
	local pos = scaled.Position
	local radius = Vector3.new(pos.X, 0, pos.Z).Magnitude
	if radius < 0.5 then
		radius = HugConfig.Orbit.Radius
	end
	return radius, pos.Y
end

local function createSessionWeld(
	part0: BasePart,
	part1: BasePart,
	offsetC0: CFrame,
	parentPart: BasePart
): Weld
	part1.AssemblyLinearVelocity = Vector3.zero
	part1.AssemblyAngularVelocity = Vector3.zero
	part1.CFrame = part0.CFrame * offsetC0

	local weld = Instance.new("Weld")
	weld.Name = "TrollTowerHugWeld"
	weld.Part0 = part0
	weld.Part1 = part1
	weld.C0 = offsetC0
	weld.C1 = CFrame.identity
	weld.Parent = parentPart
	return weld
end

local function notifyHuggerState(session: HugSession, isHugging: boolean, reason: string)
	if not session.HuggerPlayer.Parent then
		return
	end
	HugStateChangedRemote:FireClient(session.HuggerPlayer, {
		Action = "State",
		IsHugging = isHugging,
		Mode = session.Mode,
		TargetChar = if isHugging then session.TargetChar else nil,
		IsCarrying = isHugging and (session.Mode == "Carry"),
		Reason = reason,
	})
end

local function notifyTargetState(targetChar: Model, targetPlayer: Player?, reason: string)
	if not targetPlayer or not targetPlayer.Parent then
		return
	end
	-- Check whether any active hugger is still attached to this target
	local remainingSession: HugSession? = nil
	for _, s in activeByHugger do
		if s.TargetChar == targetChar then
			remainingSession = s
			if s.Mode == "Carry" then
				break
			end
		end
	end

	if remainingSession then
		HugStateChangedRemote:FireClient(targetPlayer, {
			Action = "VictimState",
			IsVictim = true,
			Mode = remainingSession.Mode,
			HuggerChar = remainingSession.HuggerChar,
			IsCarried = remainingSession.Mode == "Carry",
			Reason = reason,
		})
	else
		HugStateChangedRemote:FireClient(targetPlayer, {
			Action = "VictimState",
			IsVictim = false,
			Mode = nil,
			HuggerChar = nil,
			IsCarried = false,
			Reason = reason,
		})
	end
end

--// ============================================================================
--// 8. Core Session Lifecycle (Attach, Detach, Mode Switch)
--// ============================================================================

local detachSession: (huggerChar: Model, reason: string, skipCollisionGrace: boolean?) -> ()

local function bindWeldIntegrity(session: HugSession)
	if session.WeldConn then
		session.WeldConn:Disconnect()
		session.WeldConn = nil
	end
	local weld = session.Weld
	if not weld then
		return
	end
	session.WeldConn = weld.AncestryChanged:Connect(function(_, parent)
		if not parent and activeByHugger[session.HuggerChar] == session and session.Weld == weld then
			detachSession(session.HuggerChar, "WeldDestroyed", false)
		end
	end)
end

detachSession = function(huggerChar: Model, reason: string, skipCollisionGrace: boolean?)
	local session = activeByHugger[huggerChar]
	if not session then
		return
	end

	local wasCarryOrSuplex = (session.Mode == "Carry") or session.IsSuplexing
	local passiveChar = if wasCarryOrSuplex then session.TargetChar else session.HuggerChar
	local dominantChar = if wasCarryOrSuplex then session.HuggerChar else session.TargetChar

	activeByHugger[huggerChar] = nil
	if attachedSessionByPassive[passiveChar] == session then
		attachedSessionByPassive[passiveChar] = nil
	end

	if session.WeldConn then
		session.WeldConn:Disconnect()
		session.WeldConn = nil
	end
	for _, conn in session.Connections do
		conn:Disconnect()
	end
	table.clear(session.Connections)

	-- 1. Destroy weld first before touching physics/ownership
	if session.Weld then
		session.Weld:Destroy()
		session.Weld = nil
	end

	-- 2. Clear replicated hug attributes on hugger
	setHuggerAttributes(session.HuggerChar, false, nil, nil)

	-- 3. Release physics leases (with 0.25s collision grace unless removing/dead)
	local skipGrace = skipCollisionGrace == true
	releaseLeaseRole(passiveChar, "Attached", skipGrace)
	releaseLeaseRole(dominantChar, "Dominant", skipGrace)

	-- 4. Restore Network Ownership cleanly (including any remaining attached subtrees)
	local preserveVelocities = (
		reason == "TrollYeet"
		or reason == "SuplexSlam"
		or reason == "LedgeSwap"
		or reason == "VoidSave"
		or reason == "ShieldBreakFree"
	)

	if session.HuggerHRP.Parent and session.HuggerChar:IsDescendantOf(Workspace) then
		syncAssemblyNetworkOwner(session.HuggerChar)
		if not preserveVelocities and not wasCarryOrSuplex then
			session.HuggerHRP.AssemblyLinearVelocity = Vector3.zero
			session.HuggerHRP.AssemblyAngularVelocity = Vector3.zero
		end
	end

	if session.TargetHRP.Parent and session.TargetChar:IsDescendantOf(Workspace) then
		syncAssemblyNetworkOwner(session.TargetChar)
		if not preserveVelocities and wasCarryOrSuplex then
			session.TargetHRP.AssemblyLinearVelocity = Vector3.zero
			session.TargetHRP.AssemblyAngularVelocity = Vector3.zero
		end
	end

	-- 5. Notify BOTH Hugger and Victim
	notifyHuggerState(session, false, reason)
	notifyTargetState(session.TargetChar, session.TargetPlayer, reason)
end

local function detachAllInvolving(character: Model, reason: string, skipCollisionGrace: boolean?)
	if activeByHugger[character] then
		detachSession(character, reason, skipCollisionGrace)
	end
	local toDetach: { Model } = {}
	for huggerChar, session in activeByHugger do
		if session.TargetChar == character then
			table.insert(toDetach, huggerChar)
		end
	end
	for _, huggerChar in toDetach do
		detachSession(huggerChar, reason, skipCollisionGrace)
	end
end

local function detachAllAttachedTo(targetChar: Model, reason: string, skipCollisionGrace: boolean?): { HugSession }
	local detachedSessions: { HugSession } = {}
	local toDetach: { Model } = {}
	for huggerChar, session in activeByHugger do
		if session.TargetChar == targetChar then
			table.insert(toDetach, huggerChar)
			table.insert(detachedSessions, session)
		end
	end
	for _, huggerChar in toDetach do
		detachSession(huggerChar, reason, skipCollisionGrace)
	end
	return detachedSessions
end

-- Full validation BEFORE detaching any existing session or consuming cooldowns
local function validateHugRequest(
	huggerPlayer: Player,
	targetChar: Model,
	requestedMode: HugMode,
	existingSession: HugSession?
): (boolean, string?, Humanoid?, BasePart?, Humanoid?, BasePart?, Player?)
	local huggerChar = huggerPlayer.Character
	if not huggerChar or not huggerChar:IsDescendantOf(Workspace) then
		return false, nil, nil, nil, nil, nil, nil
	end
	if not targetChar:IsDescendantOf(Workspace) or targetChar == huggerChar then
		return false, nil, nil, nil, nil, nil, nil
	end

	local huggerHum, huggerHRP = getCharacterParts(huggerChar)
	local targetHum, targetHRP = getCharacterParts(targetChar)
	if not isAliveInWorkspace(huggerChar, huggerHum, huggerHRP) then
		return false, nil, nil, nil, nil, nil, nil
	end
	if not isAliveInWorkspace(targetChar, targetHum, targetHRP) then
		return false, nil, nil, nil, nil, nil, nil
	end

	local hHum = huggerHum :: Humanoid
	local hHRP = huggerHRP :: BasePart
	local tHum = targetHum :: Humanoid
	local tHRP = targetHRP :: BasePart

	-- Target must be a Player character, an opt-in CollectionService "HuggableNPC", or a top-level Workspace NPC rig
	local targetPlayer = Players:GetPlayerFromCharacter(targetChar)
	local isHuggableNPC = CollectionService:HasTag(targetChar, HugConfig.Tags.HuggableNPC)
		or targetChar.Parent == Workspace
	if not targetPlayer and not isHuggableNPC then
		return false, "Target is not huggable.", nil, nil, nil, nil, nil
	end

	-- Shield checks
	if HugConfig.AllowHugShield and HugConfig.Shield.BlocksOutgoingHugs and shieldEnabled[huggerPlayer] then
		return false, "Disable Hug Shield to hug others.", nil, nil, nil, nil, nil
	end
	if isTargetShielded(targetChar, targetPlayer) then
		return false, "Target has Hug Shield active!", nil, nil, nil, nil, nil
	end

	-- Character physics/state guards
	if hHRP.Anchored or tHRP.Anchored then
		return false, nil, nil, nil, nil, nil, nil
	end
	if hHum.Sit or tHum.Sit or hHum.SeatPart ~= nil or tHum.SeatPart ~= nil then
		return false, "Cannot hug seated players.", nil, nil, nil, nil, nil
	end
	if isInSafeZone(huggerChar, hHRP) or isInSafeZone(targetChar, tHRP) then
		return false, "Hugging is disabled in Safe Zones.", nil, nil, nil, nil, nil
	end

	-- Distance, vertical delta, and Line-of-Sight anti-wallclip check
	local delta = hHRP.Position - tHRP.Position
	if delta.Magnitude > HugConfig.MaxHugDistance then
		return false, "Target is out of range.", nil, nil, nil, nil, nil
	end
	if math.abs(delta.Y) > HugConfig.MaxVerticalHugDelta then
		return false, "Target is too high or low.", nil, nil, nil, nil, nil
	end
	if not hasLineOfSight(huggerChar, hHRP, targetChar, tHRP) then
		return false, "Line of sight is blocked.", nil, nil, nil, nil, nil
	end

	-- Stack limit check
	if countHuggersOnTarget(targetChar, huggerChar) >= HugConfig.MaxHuggersPerTarget then
		return false, "Target already has max huggers!", nil, nil, nil, nil, nil
	end

	-- Polarity, single-passive constraint, and fail-closed cycle/chain depth check
	local proposedPassive = if requestedMode == "Carry" then targetChar else huggerChar
	local proposedDominant = if requestedMode == "Carry" then huggerChar else targetChar

	local currentPassiveHolder = attachedSessionByPassive[proposedPassive]
	if currentPassiveHolder and currentPassiveHolder ~= existingSession then
		if requestedMode == "Carry" then
			return false, "Target is already attached to someone!", nil, nil, nil, nil, nil
		else
			return false, "You are currently being carried!", nil, nil, nil, nil, nil
		end
	end

	if wouldViolateChainOrCycle(proposedPassive, proposedDominant, existingSession) then
		return false, "Cannot create a hug loop or exceed max chain.", nil, nil, nil, nil, nil
	end

	return true, nil, hHum, hHRP, tHum, tHRP, targetPlayer
end

local function startHug(
	huggerPlayer: Player,
	huggerChar: Model,
	huggerHum: Humanoid,
	huggerHRP: BasePart,
	targetChar: Model,
	targetHum: Humanoid,
	targetHRP: BasePart,
	targetPlayer: Player?,
	requestedMode: HugMode
)
	local isCarry = (requestedMode == "Carry")
	local passiveChar = if isCarry then targetChar else huggerChar
	local dominantChar = if isCarry then huggerChar else targetChar

	local huggerLease = getOrCreateLease(huggerChar, huggerHum, huggerHRP)
	local targetLease = getOrCreateLease(targetChar, targetHum, targetHRP)

	if isCarry then
		huggerLease.DominantCount += 1
		targetLease.AttachedCount += 1
		updateLeasePhysics(huggerLease, true)
		updateLeasePhysics(targetLease, false)
	else
		huggerLease.AttachedCount += 1
		targetLease.DominantCount += 1
		updateLeasePhysics(huggerLease, nil)
		updateLeasePhysics(targetLease, nil)
	end

	-- Compute attachment offset and Orbit geometry
	local orbitRadius, orbitHeight = computeOrbitDimensions(targetHum, huggerHum)
	local orbitAngle = computeInitialOrbitAngle(targetHRP, huggerHRP)

	local weld: Weld
	if isCarry then
		local carryOffset = HugConfig.GetScaledOffset("Carry", targetHum, huggerHum)
		weld = createSessionWeld(huggerHRP, targetHRP, carryOffset, targetHRP)
	elseif requestedMode == "Orbit" then
		local orbitC0 = computeOrbitC0(orbitAngle, orbitHeight, orbitRadius)
		weld = createSessionWeld(targetHRP, huggerHRP, orbitC0, huggerHRP)
	else
		local offset = HugConfig.GetScaledOffset(requestedMode, targetHum, huggerHum)
		weld = createSessionWeld(targetHRP, huggerHRP, offset, huggerHRP)
	end

	local session: HugSession = {
		HuggerPlayer = huggerPlayer,
		HuggerChar = huggerChar,
		HuggerHumanoid = huggerHum,
		HuggerHRP = huggerHRP,
		TargetChar = targetChar,
		TargetPlayer = targetPlayer,
		TargetHumanoid = targetHum,
		TargetHRP = targetHRP,
		Mode = requestedMode,
		Weld = weld,
		OrbitAngle = orbitAngle,
		OrbitRadius = orbitRadius,
		OrbitHeight = orbitHeight,
		AttachedAt = os.clock(),
		IsSuplexing = false,
		LastSafePosition = if targetHRP.AssemblyLinearVelocity.Y > -10 then targetHRP.Position else nil,
		LastSafeSampleAt = os.clock(),
		Connections = {},
		WeldConn = nil,
	}

	activeByHugger[huggerChar] = session
	attachedSessionByPassive[passiveChar] = session

	-- Establish assembly Network Ownership under dominant root
	syncAssemblyNetworkOwner(dominantChar)

	-- Replicate attributes for client RunService.PreSimulation procedural poses
	setHuggerAttributes(huggerChar, true, requestedMode, targetPlayer)

	-- Bind integrity connections (Died, non-workspace reparenting, weld destruction)
	bindWeldIntegrity(session)

	table.insert(
		session.Connections,
		huggerHum.Died:Connect(function()
			detachSession(huggerChar, "HuggerDied", true)
		end)
	)
	table.insert(
		session.Connections,
		targetHum.Died:Connect(function()
			detachAllAttachedTo(targetChar, "TargetDied", true)
		end)
	)
	table.insert(
		session.Connections,
		huggerChar.AncestryChanged:Connect(function()
			if not huggerChar:IsDescendantOf(Workspace) then
				detachSession(huggerChar, "HuggerRemoved", true)
			end
		end)
	)
	table.insert(
		session.Connections,
		targetChar.AncestryChanged:Connect(function()
			if not targetChar:IsDescendantOf(Workspace) then
				detachAllAttachedTo(targetChar, "TargetRemoved", true)
			end
		end)
	)

	notifyHuggerState(session, true, "Attached")
	notifyTargetState(targetChar, targetPlayer, "Attached")
end

local function switchSessionMode(session: HugSession, nextMode: HugMode): (boolean, string?)
	if session.IsSuplexing then
		return false, "Cannot switch mode during Suplex!"
	end
	if nextMode == session.Mode then
		return false, nil
	end
	if not isAliveInWorkspace(session.HuggerChar, session.HuggerHumanoid, session.HuggerHRP)
		or not isAliveInWorkspace(session.TargetChar, session.TargetHumanoid, session.TargetHRP)
	then
		detachSession(session.HuggerChar, "InvalidParts", true)
		return false, nil
	end

	local wasCarry = (session.Mode == "Carry")
	local willBeCarry = (nextMode == "Carry")

	if wasCarry ~= willBeCarry then
		-- Validate polarity reversal before modifying anything
		local proposedPassive = if willBeCarry then session.TargetChar else session.HuggerChar
		local proposedDominant = if willBeCarry then session.HuggerChar else session.TargetChar

		local existingHolder = attachedSessionByPassive[proposedPassive]
		if existingHolder and existingHolder ~= session then
			return false, if willBeCarry then "Target is attached to someone else!" else "You are currently being carried!"
		end
		if wouldViolateChainOrCycle(proposedPassive, proposedDominant, session) then
			return false, "Cannot switch polarity: hug chain limit or loop."
		end

		-- Tear down old weld safely
		if session.WeldConn then
			session.WeldConn:Disconnect()
			session.WeldConn = nil
		end
		if session.Weld then
			session.Weld:Destroy()
			session.Weld = nil
		end

		-- Flip passive registry
		local oldPassive = if wasCarry then session.TargetChar else session.HuggerChar
		if attachedSessionByPassive[oldPassive] == session then
			attachedSessionByPassive[oldPassive] = nil
		end
		attachedSessionByPassive[proposedPassive] = session

		-- Flip lease role counts cleanly without losing original saved properties
		local huggerLease = getOrCreateLease(session.HuggerChar, session.HuggerHumanoid, session.HuggerHRP)
		local targetLease = getOrCreateLease(session.TargetChar, session.TargetHumanoid, session.TargetHRP)

		if willBeCarry then
			huggerLease.AttachedCount = math.max(0, huggerLease.AttachedCount - 1)
			huggerLease.DominantCount += 1
			targetLease.DominantCount = math.max(0, targetLease.DominantCount - 1)
			targetLease.AttachedCount += 1
			updateLeasePhysics(huggerLease, true)
			updateLeasePhysics(targetLease, false)
		else
			huggerLease.DominantCount = math.max(0, huggerLease.DominantCount - 1)
			huggerLease.AttachedCount += 1
			targetLease.AttachedCount = math.max(0, targetLease.AttachedCount - 1)
			targetLease.DominantCount += 1
			updateLeasePhysics(huggerLease, nil)
			updateLeasePhysics(targetLease, nil)
		end

		session.Mode = nextMode

		-- Build reversed weld
		if willBeCarry then
			local carryOffset = HugConfig.GetScaledOffset("Carry", session.TargetHumanoid, session.HuggerHumanoid)
			session.Weld = createSessionWeld(session.HuggerHRP, session.TargetHRP, carryOffset, session.TargetHRP)
		elseif nextMode == "Orbit" then
			session.OrbitRadius, session.OrbitHeight =
				computeOrbitDimensions(session.TargetHumanoid, session.HuggerHumanoid)
			session.OrbitAngle = computeInitialOrbitAngle(session.TargetHRP, session.HuggerHRP)
			local orbitC0 = computeOrbitC0(session.OrbitAngle, session.OrbitHeight, session.OrbitRadius)
			session.Weld = createSessionWeld(session.TargetHRP, session.HuggerHRP, orbitC0, session.HuggerHRP)
		else
			local offset = HugConfig.GetScaledOffset(nextMode, session.TargetHumanoid, session.HuggerHumanoid)
			session.Weld = createSessionWeld(session.TargetHRP, session.HuggerHRP, offset, session.HuggerHRP)
		end

		bindWeldIntegrity(session)
		syncAssemblyNetworkOwner(proposedDominant)
	else
		-- Same polarity (non-Carry -> non-Carry): update Weld.C0 cleanly in place!
		session.Mode = nextMode
		local newC0: CFrame
		if nextMode == "Orbit" then
			session.OrbitRadius, session.OrbitHeight =
				computeOrbitDimensions(session.TargetHumanoid, session.HuggerHumanoid)
			session.OrbitAngle = computeInitialOrbitAngle(session.TargetHRP, session.HuggerHRP)
			newC0 = computeOrbitC0(session.OrbitAngle, session.OrbitHeight, session.OrbitRadius)
		else
			newC0 = HugConfig.GetScaledOffset(nextMode, session.TargetHumanoid, session.HuggerHumanoid)
		end

		local existingWeld = session.Weld
		if existingWeld and existingWeld.Parent then
			existingWeld.C0 = newC0
		else
			session.Weld = createSessionWeld(session.TargetHRP, session.HuggerHRP, newC0, session.HuggerHRP)
			bindWeldIntegrity(session)
		end
	end

	setHuggerAttributes(session.HuggerChar, true, nextMode, session.TargetPlayer)
	notifyHuggerState(session, true, "ModeSwitched")
	notifyTargetState(session.TargetChar, session.TargetPlayer, "ModeSwitched")
	return true, nil
end

--// ============================================================================
--// 9. OP Troll Actions (Mega Yeet, Suplex Slam, Ledge Bait Swap)
--// ============================================================================

local function validateActionSession(player: Player): HugSession?
	local huggerChar = player.Character
	if not huggerChar then
		return nil
	end
	local session = activeByHugger[huggerChar]
	if not session then
		return nil
	end
	if session.IsSuplexing then
		return nil
	end
	if not isAliveInWorkspace(session.HuggerChar, session.HuggerHumanoid, session.HuggerHRP)
		or not isAliveInWorkspace(session.TargetChar, session.TargetHumanoid, session.TargetHRP)
	then
		detachSession(huggerChar, "InvalidParts", true)
		return nil
	end
	if session.HuggerHRP.Anchored or session.TargetHRP.Anchored then
		return nil
	end
	if (os.clock() - session.AttachedAt) < HugConfig.MinHoldBeforeYeet then
		return nil
	end
	if isInSafeZone(session.HuggerChar, session.HuggerHRP)
		or isInSafeZone(session.TargetChar, session.TargetHRP)
	then
		sendNotify(player, "Troll actions are disabled in Safe Zones.", "Warn")
		return nil
	end
	return session
end

local function handleMegaYeet(player: Player, aimArg: unknown)
	local now = os.clock()
	if (now - (lastYeetTime[player] or 0)) < HugConfig.YeetCooldown then
		return
	end

	local session = validateActionSession(player)
	if not session then
		return
	end

	lastYeetTime[player] = now

	local targetChar = session.TargetChar
	local targetPlayer = session.TargetPlayer
	local targetHum = session.TargetHumanoid
	local targetHRP = session.TargetHRP
	local huggerHRP = session.HuggerHRP
	local yeetOrigin = targetHRP.Position

	-- Validate camera aim direction and flatten so tilted rigs never slam into railings
	local unitAim = validateAimDirection(aimArg)
	local flatDir: Vector3
	local aimY = 0
	if unitAim then
		aimY = unitAim.Y
		local flatAim = flattenVectorXZ(unitAim)
		flatDir = flatAim or getFallbackForward(huggerHRP, targetHRP)
	else
		flatDir = getFallbackForward(huggerHRP, targetHRP)
	end

	local upward = math.clamp(
		HugConfig.MegaYeet.UpwardLift + aimY * 32,
		HugConfig.MegaYeet.MinUpward,
		HugConfig.MegaYeet.MaxUpward
	)
	local yeetVelocity = flatDir * HugConfig.MegaYeet.Power + Vector3.new(0, upward, 0)
	if yeetVelocity.Magnitude > HugConfig.MegaYeet.MaxTotalSpeed then
		yeetVelocity = yeetVelocity.Unit * HugConfig.MegaYeet.MaxTotalSpeed
	end

	local rightAxis = flatDir:Cross(Vector3.yAxis)
	local spinAxis = if rightAxis.Magnitude > 0.001 then rightAxis.Unit else Vector3.xAxis
	local angularVelocity = spinAxis * HugConfig.MegaYeet.TumbleSpinSpeed
		+ Vector3.yAxis * HugConfig.MegaYeet.TumbleYawSpeed

	local recoilVelocity = (-flatDir) * HugConfig.MegaYeet.HuggerRecoilBack
		+ Vector3.new(0, HugConfig.MegaYeet.HuggerRecoilUp, 0)

	-- Break weld first, then apply server-authoritative launch + tumble
	detachSession(session.HuggerChar, "TrollYeet", false)
	stampYeetCredit(targetChar, player)

	applyServerAuthoritativeLaunch(
		targetChar,
		targetPlayer,
		targetHum,
		targetHRP,
		yeetVelocity,
		angularVelocity,
		HugConfig.MegaYeet.TumbleDuration,
		"ApplyYeet",
		nil,
		HugConfig.ServerAuthorityYeetDuration
	)

	HugStateChangedRemote:FireClient(player, {
		Action = "ApplyRecoil",
		Velocity = recoilVelocity,
	})

	broadcastVFX("Shockwave", yeetOrigin, nil, flatDir, targetChar, nil)
end

local function handleSuplexSlam(player: Player, aimArg: unknown)
	local now = os.clock()
	if (now - (lastSuplexTime[player] or 0)) < HugConfig.SuplexCooldown then
		return
	end

	local session = validateActionSession(player)
	if not session then
		return
	end

	-- Verify target isn't passive in a different session if we need to invert polarity for SuplexHold
	local wasCarry = (session.Mode == "Carry")
	if not wasCarry then
		local existingHolder = attachedSessionByPassive[session.TargetChar]
		if existingHolder and existingHolder ~= session then
			sendNotify(player, "Target is attached to someone else!", "Warn")
			return
		end
		if wouldViolateChainOrCycle(session.TargetChar, session.HuggerChar, session) then
			sendNotify(player, "Cannot suplex in this chain!", "Warn")
			return
		end
	end

	lastSuplexTime[player] = now
	session.IsSuplexing = true

	local unitAim = validateAimDirection(aimArg)

	-- Phase 1: Lift victim inverted in SuplexHold while hugger hops upward
	if session.WeldConn then
		session.WeldConn:Disconnect()
		session.WeldConn = nil
	end
	if session.Weld then
		session.Weld:Destroy()
		session.Weld = nil
	end

	if not wasCarry then
		if attachedSessionByPassive[session.HuggerChar] == session then
			attachedSessionByPassive[session.HuggerChar] = nil
		end
		attachedSessionByPassive[session.TargetChar] = session

		local huggerLease = getOrCreateLease(session.HuggerChar, session.HuggerHumanoid, session.HuggerHRP)
		local targetLease = getOrCreateLease(session.TargetChar, session.TargetHumanoid, session.TargetHRP)
		huggerLease.AttachedCount = math.max(0, huggerLease.AttachedCount - 1)
		huggerLease.DominantCount += 1
		targetLease.DominantCount = math.max(0, targetLease.DominantCount - 1)
		targetLease.AttachedCount += 1
		updateLeasePhysics(huggerLease, true)
		updateLeasePhysics(targetLease, false)
	end

	session.Weld = createSessionWeld(
		session.HuggerHRP,
		session.TargetHRP,
		HugConfig.ModeOffsets.SuplexHold,
		session.TargetHRP
	)
	bindWeldIntegrity(session)
	syncAssemblyNetworkOwner(session.HuggerChar)
	setHuggerAttributes(session.HuggerChar, true, "Carry", session.TargetPlayer)

	-- Hop hugger upward for dramatic suplex windup arc
	HugStateChangedRemote:FireClient(player, {
		Action = "ApplyRecoil",
		Velocity = Vector3.new(0, HugConfig.Suplex.WindupHopUp, 0),
	})

	-- Phase 2: Violent downward + forward slam after WindupDuration
	local capturedHuggerChar = session.HuggerChar
	task.delay(HugConfig.Suplex.WindupDuration, function()
		if activeByHugger[capturedHuggerChar] ~= session then
			return
		end

		local targetChar = session.TargetChar
		local targetPlayer = session.TargetPlayer
		local targetHum = session.TargetHumanoid
		local targetHRP = session.TargetHRP
		local huggerHRP = session.HuggerHRP

		if not isAliveInWorkspace(capturedHuggerChar, session.HuggerHumanoid, huggerHRP)
			or not isAliveInWorkspace(targetChar, targetHum, targetHRP)
		then
			detachSession(capturedHuggerChar, "InvalidParts", true)
			return
		end

		local forwardDir: Vector3
		if unitAim then
			forwardDir = flattenVectorXZ(unitAim) or getFallbackForward(huggerHRP, targetHRP)
		else
			forwardDir = getFallbackForward(huggerHRP, targetHRP)
		end

		local slamPosition = targetHRP.Position
		local slamVelocity = forwardDir * HugConfig.Suplex.SlamForwardSpeed
			+ Vector3.new(0, -HugConfig.Suplex.SlamDownSpeed, 0)

		local rightAxis = forwardDir:Cross(Vector3.yAxis)
		local spinAxis = if rightAxis.Magnitude > 0.001 then rightAxis.Unit else Vector3.xAxis
		local angularVelocity = spinAxis * HugConfig.Suplex.TumbleSpinSpeed

		local huggerSafeVelocity = (-forwardDir) * HugConfig.Suplex.HuggerSafeBack
			+ Vector3.new(0, HugConfig.Suplex.HuggerSafeUp, 0)

		detachSession(capturedHuggerChar, "SuplexSlam", false)
		stampYeetCredit(targetChar, player)

		applyServerAuthoritativeLaunch(
			targetChar,
			targetPlayer,
			targetHum,
			targetHRP,
			slamVelocity,
			angularVelocity,
			HugConfig.Suplex.TumbleDuration,
			"ApplySuplex",
			nil,
			HugConfig.ServerAuthorityYeetDuration
		)

		if player.Parent then
			HugStateChangedRemote:FireClient(player, {
				Action = "ApplyRecoil",
				Velocity = huggerSafeVelocity,
			})
		end

		broadcastVFX("SuplexSlam", slamPosition, nil, forwardDir, targetChar, nil)
	end)
end

local function handleLedgeSwap(player: Player)
	local now = os.clock()
	if (now - (lastSwapTime[player] or 0)) < HugConfig.SwapCooldown then
		return
	end

	local session = validateActionSession(player)
	if not session then
		return
	end

	lastSwapTime[player] = now

	local huggerChar = session.HuggerChar
	local huggerHRP = session.HuggerHRP
	local targetChar = session.TargetChar
	local targetPlayer = session.TargetPlayer
	local targetHum = session.TargetHumanoid
	local targetHRP = session.TargetHRP

	local oldHuggerCF = huggerHRP.CFrame
	local oldTargetCF = targetHRP.CFrame
	local oldHuggerPos = oldHuggerCF.Position
	local oldTargetPos = oldTargetCF.Position

	-- Direction pointing from old Hugger -> old Target (safety side), so -toTargetDir points toward old Hugger side
	local deltaXZ = Vector3.new(oldTargetPos.X - oldHuggerPos.X, 0, oldTargetPos.Z - oldHuggerPos.Z)
	local toTargetDir: Vector3
	if deltaXZ.Magnitude > 0.1 then
		toTargetDir = deltaXZ.Unit
	else
		toTargetDir = getFallbackForward(huggerHRP, targetHRP)
	end
	local outwardVictimDir = -toTargetDir

	-- Hugger lands cleanly on target's spot with slight upward settle clearance
	local newHuggerPos = oldTargetPos + Vector3.new(0, HugConfig.LedgeSwap.HuggerSettleUp, 0)
	local newHuggerCF = CFrame.new(newHuggerPos) * oldTargetCF.Rotation

	-- Victim swaps to hugger's spot, guaranteed at least MinSeparation away horizontally
	local newVictimPos = oldHuggerPos
	if deltaXZ.Magnitude < HugConfig.LedgeSwap.MinSeparation then
		newVictimPos = Vector3.new(
			oldTargetPos.X + outwardVictimDir.X * HugConfig.LedgeSwap.MinSeparation,
			oldHuggerPos.Y,
			oldTargetPos.Z + outwardVictimDir.Z * HugConfig.LedgeSwap.MinSeparation
		)
	end
	local newVictimCF = CFrame.new(newVictimPos) * oldHuggerCF.Rotation

	local victimNudgeVel = outwardVictimDir * HugConfig.LedgeSwap.VictimNudgeSpeed
		+ Vector3.new(0, HugConfig.LedgeSwap.VictimNudgeUp, 0)

	detachSession(huggerChar, "LedgeSwap", false)
	stampYeetCredit(targetChar, player)

	-- Teleport hugger cleanly and zero velocity
	if huggerHRP.Parent and huggerChar:IsDescendantOf(Workspace) then
		huggerHRP.CFrame = newHuggerCF
		huggerHRP.AssemblyLinearVelocity = Vector3.zero
		huggerHRP.AssemblyAngularVelocity = Vector3.zero
		HugStateChangedRemote:FireClient(player, {
			Action = "ApplyTeleport",
			TargetCFrame = newHuggerCF,
			Velocity = Vector3.zero,
			TumbleDuration = 0,
		})
	end

	-- Authoritatively place & nudge victim so exploiters cannot cancel the swap
	applyServerAuthoritativeLaunch(
		targetChar,
		targetPlayer,
		targetHum,
		targetHRP,
		victimNudgeVel,
		Vector3.zero,
		HugConfig.LedgeSwap.VictimStaggerDuration,
		"ApplyTeleport",
		newVictimCF,
		math.max(HugConfig.LedgeSwap.VictimStaggerDuration, 0.25)
	)

	broadcastVFX("SwapBlink", oldHuggerPos, oldTargetPos, outwardVictimDir, targetChar, nil)
end

--// ============================================================================
--// 10. Server Auto Void-Save & Hug Shield Logic
--// ============================================================================

local function hasGroundBelow(session: HugSession, origin: Vector3, distance: number): (boolean, Vector3?)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { session.HuggerChar, session.TargetChar }
	params.IgnoreWater = true
	params.RespectCanCollide = true

	local result = Workspace:Raycast(origin, Vector3.new(0, -distance, 0), params)
	if result then
		return true, result.Position
	end
	return false, nil
end

local function triggerVoidSave(session: HugSession, now: number)
	local huggerPlayer = session.HuggerPlayer
	local huggerChar = session.HuggerChar
	local huggerHRP = session.HuggerHRP
	local originPos = huggerHRP.Position
	local safePos = session.LastSafePosition

	lastVoidSaveTime[huggerPlayer] = now

	local boostVelocity = Vector3.new(0, HugConfig.VoidSave.BoostUpward, 0)
	if safePos then
		local towardSafeXZ = Vector3.new(safePos.X - originPos.X, 0, safePos.Z - originPos.Z)
		local horizDist = towardSafeXZ.Magnitude
		if horizDist > 0.5 then
			local steerSpeed = math.min(HugConfig.VoidSave.BoostTowardSafe, horizDist * 2.2)
			boostVelocity += towardSafeXZ.Unit * steerSpeed
		end
	end

	detachSession(huggerChar, "VoidSave", false)

	if huggerHRP.Parent and huggerChar:IsDescendantOf(Workspace) then
		huggerHRP.AssemblyLinearVelocity = boostVelocity
	end

	if huggerPlayer.Parent then
		HugStateChangedRemote:FireClient(huggerPlayer, {
			Action = "ApplyVoidSave",
			Velocity = boostVelocity,
			SafePosition = safePos,
		})
	end

	broadcastVFX("VoidSave", originPos, safePos, Vector3.yAxis, huggerChar, nil)
end

local function applyShieldAttributes(player: Player, enabled: boolean)
	player:SetAttribute(HugConfig.Attributes.HugShield, enabled)
	local char = player.Character
	if char and char.Parent then
		char:SetAttribute(HugConfig.Attributes.HugShield, enabled)
	end
end

local function handleToggleShield(player: Player, requestedEnabled: boolean?)
	if not HugConfig.AllowHugShield then
		sendNotify(player, "Hug Shield is disabled on this server.", "Warn")
		return
	end

	local now = os.clock()
	if (now - (lastShieldTime[player] or 0)) < HugConfig.ShieldCooldown then
		return
	end

	local current = shieldEnabled[player] == true
	local nextState = if requestedEnabled ~= nil then requestedEnabled else not current
	if nextState == current then
		HugStateChangedRemote:FireClient(player, {
			Action = "ShieldState",
			Enabled = current,
		})
		return
	end

	lastShieldTime[player] = now
	shieldEnabled[player] = nextState
	applyShieldAttributes(player, nextState)

	HugStateChangedRemote:FireClient(player, {
		Action = "ShieldState",
		Enabled = nextState,
	})

	local char = player.Character
	if char and char:IsDescendantOf(Workspace) then
		local _, hrp = getCharacterParts(char)
		if hrp then
			broadcastVFX("ShieldToggle", hrp.Position, nil, nil, char, nextState)
		end

		-- Enabling Hug Shield breaks free from all attached huggers/carriers and pushes them back!
		if nextState then
			local detached = detachAllAttachedTo(char, "ShieldBreakFree", false)
			if hrp then
				for _, session in detached do
					if session.HuggerHRP.Parent and session.HuggerPlayer.Parent then
						local awayXZ = flattenVectorXZ(session.HuggerHRP.Position - hrp.Position)
							or getFallbackForward(hrp, session.HuggerHRP)
						local pushVel = awayXZ * HugConfig.Shield.BreakFreePushSpeed
							+ Vector3.new(0, HugConfig.Shield.BreakFreePushUp, 0)
						HugStateChangedRemote:FireClient(session.HuggerPlayer, {
							Action = "ApplyRecoil",
							Velocity = pushVel,
						})
						sendNotify(session.HuggerPlayer, "Target activated Hug Shield!", "Warn")
					end
				end
			end

			if HugConfig.Shield.BlocksOutgoingHugs and activeByHugger[char] then
				detachSession(char, "ShieldEnabled", false)
			end
		end
	end
end

local function handleToggleVoidSave(player: Player, requestedEnabled: boolean?)
	local now = os.clock()
	if (now - (lastVoidSaveToggleTime[player] or 0)) < HugConfig.ActionCooldown then
		return
	end

	local current = if voidSaveEnabled[player] == nil
		then HugConfig.VoidSave.DefaultEnabled
		else voidSaveEnabled[player]
	local nextState = if requestedEnabled ~= nil then requestedEnabled else not current
	if nextState == current then
		HugStateChangedRemote:FireClient(player, {
			Action = "VoidSaveState",
			Enabled = current,
		})
		return
	end

	lastVoidSaveToggleTime[player] = now
	voidSaveEnabled[player] = nextState

	HugStateChangedRemote:FireClient(player, {
		Action = "VoidSaveState",
		Enabled = nextState,
	})
end

--// ============================================================================
--// 11. RunService Loops (PreSimulation Orbit + PostSimulation Integrity/Void-Save)
--// ============================================================================

-- PreSimulation: Ultra-smooth kinematic Weld.C0 updates for Orbit mode
RunService.PreSimulation:Connect(function(dt: number)
	local clampedDt = math.min(dt, 0.1)
	for _, session in activeByHugger do
		if session.Mode == "Orbit" and not session.IsSuplexing then
			local weld = session.Weld
			if weld and weld.Parent then
				session.OrbitAngle = (session.OrbitAngle + HugConfig.Orbit.AngularSpeed * clampedDt) % (math.pi * 2)
				weld.C0 = computeOrbitC0(session.OrbitAngle, session.OrbitHeight, session.OrbitRadius)
			end
		end
	end
end)

-- PostSimulation: Post-physics integrity enforcement, SafeZone check, and Auto Void-Save
RunService.PostSimulation:Connect(function()
	local now = os.clock()
	local fallenThreshold = Workspace.FallenPartsDestroyHeight + HugConfig.VoidSave.FallenHeightBuffer
	local emergencyAbyssY = Workspace.FallenPartsDestroyHeight + 18

	-- Snapshot keys so detachSession never mutates activeByHugger mid-iteration
	local snapshot: { HugSession } = {}
	for _, session in activeByHugger do
		table.insert(snapshot, session)
	end

	for _, session in snapshot do
		local huggerChar = session.HuggerChar
		if activeByHugger[huggerChar] ~= session then
			continue
		end

		-- 1. Alive, Workspace, Weld & Anchored integrity check
		if not isAliveInWorkspace(huggerChar, session.HuggerHumanoid, session.HuggerHRP)
			or not isAliveInWorkspace(session.TargetChar, session.TargetHumanoid, session.TargetHRP)
		then
			detachSession(huggerChar, "IntegrityLost", true)
			continue
		end

		if not session.Weld or not session.Weld.Parent then
			detachSession(huggerChar, "WeldMissing", false)
			continue
		end

		if session.HuggerHRP.Anchored or session.TargetHRP.Anchored then
			detachSession(huggerChar, "Anchored", false)
			continue
		end

		if session.HuggerHumanoid.Sit or session.TargetHumanoid.Sit then
			detachSession(huggerChar, "Seated", false)
			continue
		end

		-- 2. SafeZone / ForceField entry auto-detach
		if isInSafeZone(huggerChar, session.HuggerHRP) or isInSafeZone(session.TargetChar, session.TargetHRP) then
			detachSession(huggerChar, "EnteredSafeZone", false)
			sendNotify(session.HuggerPlayer, "Detached: entered a Safe Zone.", "Info")
			continue
		end

		-- 3. Auto Void-Save for non-Carry attached huggers
		local targetPos = session.TargetHRP.Position
		local targetVelY = session.TargetHRP.AssemblyLinearVelocity.Y

		if session.Mode ~= "Carry" and not session.IsSuplexing then
			-- Periodically sample last safe grounded ledge position
			if (now - session.LastSafeSampleAt) >= HugConfig.VoidSave.SafeSampleInterval then
				session.LastSafeSampleAt = now
				if targetVelY > -10 then
					local grounded, _ = hasGroundBelow(session, targetPos, 10)
					if grounded then
						session.LastSafePosition = targetPos
					end
				end
			end

			local isVoidSaveOn = if voidSaveEnabled[session.HuggerPlayer] == nil
				then HugConfig.VoidSave.DefaultEnabled
				else voidSaveEnabled[session.HuggerPlayer]

			if isVoidSaveOn and (now - (lastVoidSaveTime[session.HuggerPlayer] or 0)) >= HugConfig.VoidSaveCooldown then
				local lastSafe = session.LastSafePosition
				local lowAltitude = targetPos.Y <= fallenThreshold
				local fastFall = targetVelY <= HugConfig.VoidSave.TriggerFallSpeed
				local bigDropFromSafe = lastSafe ~= nil
					and (lastSafe.Y - targetPos.Y) >= HugConfig.VoidSave.MaxDropFromSafeY
					and targetVelY < -25

				if lowAltitude then
					triggerVoidSave(session, now)
					continue
				elseif fastFall or bigDropFromSafe then
					local groundedBelow, _ = hasGroundBelow(session, targetPos, HugConfig.VoidSave.GroundCheckDistance)
					if not groundedBelow then
						triggerVoidSave(session, now)
						continue
					end
				end
			end
		end

		-- 4. Emergency abyss detach (prevents stuck welds dragging either player into FallenPartsDestroyHeight)
		if targetPos.Y <= emergencyAbyssY or session.HuggerHRP.Position.Y <= emergencyAbyssY then
			detachSession(huggerChar, "VoidAbyss", true)
			continue
		end
	end
end)

--// ============================================================================
--// 12. RemoteEvent Wiring (Supports v2.0 Table Payloads + Positional Fallbacks)
--// ============================================================================

local function parseRequestedMode(modeArg: unknown): HugMode
	if HugConfig.IsValidMode(modeArg) then
		return modeArg :: HugMode
	end
	return "Front"
end

RequestHugRemote.OnServerEvent:Connect(function(player: Player, arg1: unknown, arg2: unknown)
	local huggerChar = player.Character
	if not huggerChar then
		return
	end

	-- Accept both v2.0 table schema `{ TargetChar, Mode }` and positional `(targetChar, mode)`
	local targetArg: unknown = arg1
	local modeArg: unknown = arg2
	if typeof(arg1) == "table" then
		local payload = arg1 :: { [string]: any }
		targetArg = payload.TargetChar
		modeArg = payload.Mode
	end

	local now = os.clock()
	local existing = activeByHugger[huggerChar]

	-- Instant detach when toggling off (nil target or same target)
	if existing then
		if targetArg == nil or targetArg == existing.TargetChar then
			if not existing.IsSuplexing then
				detachSession(huggerChar, "ToggleOff", false)
			end
			return
		end
	end

	if (now - (lastHugTime[player] or 0)) < HugConfig.HugCooldown then
		return
	end

	if typeof(targetArg) ~= "Instance" or not targetArg:IsA("Model") then
		return
	end

	local requestedMode = parseRequestedMode(modeArg)

	-- Validate new target BEFORE detaching existing hug or burning cooldown!
	local ok, failReason, hHum, hHRP, tHum, tHRP, targetPlayer =
		validateHugRequest(player, targetArg, requestedMode, existing)

	if not ok or not hHum or not hHRP or not tHum or not tHRP then
		if failReason then
			sendNotify(player, failReason, "Warn")
		end
		return
	end

	if existing then
		if existing.IsSuplexing then
			return
		end
		detachSession(huggerChar, "SwitchTarget", true)
	end

	lastHugTime[player] = now
	startHug(player, huggerChar, hHum, hHRP, targetArg, tHum, tHRP, targetPlayer, requestedMode)
end)

SwitchHugModeRemote.OnServerEvent:Connect(function(player: Player, arg1: unknown)
	local now = os.clock()
	if (now - (lastModeSwitchTime[player] or 0)) < HugConfig.SwitchModeCooldown then
		return
	end

	local huggerChar = player.Character
	if not huggerChar then
		return
	end
	local session = activeByHugger[huggerChar]
	if not session or session.IsSuplexing then
		return
	end

	local modeArg: unknown = arg1
	if typeof(arg1) == "table" then
		modeArg = (arg1 :: { [string]: any }).Mode
	end

	if modeArg ~= nil then
		if not HugConfig.IsValidMode(modeArg) then
			return
		end
		local explicitMode = modeArg :: HugMode
		if explicitMode == session.Mode then
			return
		end
		lastModeSwitchTime[player] = now
		local switched, errMsg = switchSessionMode(session, explicitMode)
		if not switched then
			if errMsg then
				sendNotify(player, errMsg, "Warn")
			end
			notifyHuggerState(session, true, "ModeSwitchRejected")
		end
		return
	end

	-- Cycle mode; if Carry is blocked by chain/passive conflict, automatically advance to next valid mode
	lastModeSwitchTime[player] = now
	local candidate: HugMode = HugConfig.GetNextMode(session.Mode)
	for _ = 1, #HugConfig.ModeOrder do
		if candidate == session.Mode then
			break
		end
		local switched, _ = switchSessionMode(session, candidate)
		if switched then
			return
		end
		candidate = HugConfig.GetNextMode(candidate)
	end
end)

TrollYeetRemote.OnServerEvent:Connect(function(player: Player, arg1: unknown)
	local aimArg: unknown = arg1
	if typeof(arg1) == "table" then
		aimArg = (arg1 :: { [string]: any }).AimDirection
	end
	handleMegaYeet(player, aimArg)
end)

SuplexSlamRemote.OnServerEvent:Connect(function(player: Player, arg1: unknown)
	local aimArg: unknown = arg1
	if typeof(arg1) == "table" then
		aimArg = (arg1 :: { [string]: any }).AimDirection
	end
	handleSuplexSlam(player, aimArg)
end)

LedgeSwapRemote.OnServerEvent:Connect(function(player: Player)
	handleLedgeSwap(player)
end)

-- Unified TrollAction remote ("Yeet" | "Slam" | "Swap")
TrollActionRemote.OnServerEvent:Connect(function(player: Player, arg1: unknown, arg2: unknown)
	local actionName: unknown = arg1
	local aimArg: unknown = arg2
	if typeof(arg1) == "table" then
		local payload = arg1 :: { [string]: any }
		actionName = payload.Action
		aimArg = payload.AimDirection
	end

	if actionName == "Yeet" then
		handleMegaYeet(player, aimArg)
	elseif actionName == "Slam" or actionName == "SuplexSlam" then
		handleSuplexSlam(player, aimArg)
	elseif actionName == "Swap" or actionName == "LedgeSwap" then
		handleLedgeSwap(player)
	end
end)

ToggleShieldRemote.OnServerEvent:Connect(function(player: Player, arg1: unknown)
	local enabledArg: boolean? = nil
	if typeof(arg1) == "boolean" then
		enabledArg = arg1
	elseif typeof(arg1) == "table" then
		local val = (arg1 :: { [string]: any }).Enabled
		if typeof(val) == "boolean" then
			enabledArg = val
		end
	end
	handleToggleShield(player, enabledArg)
end)

ToggleVoidSaveRemote.OnServerEvent:Connect(function(player: Player, arg1: unknown)
	local enabledArg: boolean? = nil
	if typeof(arg1) == "boolean" then
		enabledArg = arg1
	elseif typeof(arg1) == "table" then
		local val = (arg1 :: { [string]: any }).Enabled
		if typeof(val) == "boolean" then
			enabledArg = val
		end
	end
	handleToggleVoidSave(player, enabledArg)
end)

--// ============================================================================
--// 13. Player Lifecycle Management (Including Already-Joined Players)
--// ============================================================================

local function onPlayerAdded(player: Player)
	if playerConnections[player] then
		return
	end

	shieldEnabled[player] = HugConfig.Shield.DefaultEnabled
	voidSaveEnabled[player] = HugConfig.VoidSave.DefaultEnabled
	applyShieldAttributes(player, HugConfig.Shield.DefaultEnabled)
	if player.Character and player.Character.Parent then
		player.Character:SetAttribute(HugConfig.Attributes.IsHugging, false)
	end

	local conns: { RBXScriptConnection } = {}
	playerConnections[player] = conns

	table.insert(
		conns,
		player.CharacterAdded:Connect(function(char: Model)
			char:SetAttribute(HugConfig.Attributes.HugShield, shieldEnabled[player] == true)
			char:SetAttribute(HugConfig.Attributes.IsHugging, false)
		end)
	)

	table.insert(
		conns,
		player.CharacterRemoving:Connect(function(char: Model)
			detachAllInvolving(char, "CharacterRemoving", true)
			forceReleaseLease(char)
			tumbleGeneration[char] = nil
			authorityGeneration[char] = nil
		end)
	)
end

Players.PlayerAdded:Connect(onPlayerAdded)

-- Bind any players who already joined before this script ran
for _, existingPlayer in Players:GetPlayers() do
	onPlayerAdded(existingPlayer)
end

Players.PlayerRemoving:Connect(function(player: Player)
	local conns = playerConnections[player]
	if conns then
		for _, conn in conns do
			conn:Disconnect()
		end
		playerConnections[player] = nil
	end

	local char = player.Character
	if char then
		detachAllInvolving(char, "PlayerRemoving", true)
		forceReleaseLease(char)
		tumbleGeneration[char] = nil
		authorityGeneration[char] = nil
	end

	shieldEnabled[player] = nil
	voidSaveEnabled[player] = nil
	lastHugTime[player] = nil
	lastModeSwitchTime[player] = nil
	lastYeetTime[player] = nil
	lastSuplexTime[player] = nil
	lastSwapTime[player] = nil
	lastShieldTime[player] = nil
	lastVoidSaveTime[player] = nil
	lastVoidSaveToggleTime[player] = nil
end)
