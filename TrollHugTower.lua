-- TrollHugTower.lua (v3.0)
-- Engineered from scratch for Roblox "TROLL Hug Tower" (Computer + Mobile + Gamepad, R6 + R15).
-- Works in both Roblox Executors (loadstring) and Studio LocalScripts.
-- Uses Context7-verified Roblox APIs: LinearVelocity, AlignOrientation, PreferredInput,
-- PreSimulation / PostSimulation, MoveDirection, UseJumpPower/JumpHeight, ChangeState,
-- ClipToDeviceSafeArea, AutomaticCanvasSize, TeleportService:TeleportToPlaceInstance.

if type(_G.TrollHugTowerV3_Unload) == "function" then
	pcall(_G.TrollHugTowerV3_Unload)
end

--// Services
local CoreGui = game:GetService("CoreGui")
local HapticService = game:GetService("HapticService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")
local UserInputService = game:GetService("UserInputService")
local VirtualUser = game:GetService("VirtualUser")
local Workspace = game:GetService("Workspace")

local localPlayer = Players.LocalPlayer
if not localPlayer then return end

--// Constants
local HUG_MODES = { "Front", "Back", "HeadRide", "Orbit", "UpsideDown" }
local HUG_OFFSETS = {
	Front = CFrame.new(0, 0, -1.15) * CFrame.Angles(0, math.pi, 0),
	Back = CFrame.new(0, 0.2, 1.1),
	HeadRide = CFrame.new(0, 3.15, 0.1),
	UpsideDown = CFrame.new(0, 0.35, -1.15) * CFrame.Angles(0, math.pi, math.pi),
}
local ARM_JOINT_NAMES = {
	["Right Shoulder"] = true, ["Left Shoulder"] = true,
	["RightShoulder"] = true, ["LeftShoulder"] = true,
	["RightElbow"] = true, ["LeftElbow"] = true,
}
local HUG_POSE_R6 = {
	["Right Shoulder"] = CFrame.Angles(0, math.rad(35), 0) * CFrame.Angles(0, 0, math.rad(85)),
	["Left Shoulder"] = CFrame.Angles(0, math.rad(-35), 0) * CFrame.Angles(0, 0, math.rad(-85)),
}
local HUG_POSE_R15 = {
	RightShoulder = CFrame.Angles(0, math.rad(28), 0) * CFrame.Angles(math.rad(75), 0, 0),
	LeftShoulder = CFrame.Angles(0, math.rad(-28), 0) * CFrame.Angles(math.rad(75), 0, 0),
	RightElbow = CFrame.Angles(math.rad(15), 0, math.rad(-45)),
	LeftElbow = CFrame.Angles(math.rad(15), 0, math.rad(45)),
}

--// State
local State = {
	Unloaded = false, MenuOpen = true, Minimized = false, ActiveTab = "TROLL",
	SelectedPlayer = nil, AutoHugAura = false, InstantPrompts = false, AutoEscape = false,
	AttachActive = false, HugModeIndex = 1, OrbitAngle = 0, OrbitSpeed = 5, OrbitRadius = 2.6,
	WalkFling = false, FlingAll = false, FlingBusy = false, Spectating = false,
	Fly = false, FlySpeed = 70, FlyUpHeld = false, FlyDownHeld = false,
	WalkSpeedLock = false, WalkSpeed = 32, JumpPowerLock = false, JumpPower = 85,
	InfJump = false, NoClip = false, AutoVoidSave = true, AirFreeze = false,
	AutoWin = false, AutoWinDelay = 0.22, CheckpointIndex = 0, Waypoints = { nil, nil, nil },
	Scanner = { TopPad = nil, Checkpoints = {}, Collectibles = {} },
	PlayerESP = false, XRay = false, Fullbright = false, CameraFOV = 70,
	AntiLava = false, AntiAFK = true, CharSpin = false, SpinSpeed = 24,
	LastSafeCFrame = nil, LastSafeSample = 0, LastVoidSave = 0,
	LastAuraTick = 0, LastEscapeTick = 0, LastESPUpdate = 0, RealVelocityBeforeFling = nil,
	Connections = {}, SavedPrompts = {}, SavedMotors = {}, SavedXRay = {},
	SavedHazards = {}, SavedNoClip = {}, SavedLighting = nil, OriginalFOV = nil,
	ESPRecords = {}, FlyObjects = nil,
	CharCache = { Char = nil, Humanoid = nil, HRP = nil, Animator = nil, ArmMotors = {}, BodyParts = {} },
}

--// Helpers
local function trackConn(c) table.insert(State.Connections, c); return c end
local function getCamera() return Workspace.CurrentCamera end

local function ui(cls, props, parent)
	local inst = Instance.new(cls)
	for k, v in pairs(props) do inst[k] = v end
	if parent then inst.Parent = parent end
	return inst
end

local function getGuiParent()
	if type(gethui) == "function" then
		local ok, hui = pcall(gethui)
		if ok and hui then return hui end
	end
	local ok = pcall(function()
		local p = Instance.new("ScreenGui")
		p.Parent = CoreGui
		p:Destroy()
	end)
	return if ok then CoreGui else localPlayer:WaitForChild("PlayerGui")
end

local function getPreferredInputMode()
	local ok, pref = pcall(function() return UserInputService.PreferredInput end)
	if ok and pref then
		if pref == Enum.PreferredInput.Touch then return "Touch"
		elseif pref == Enum.PreferredInput.Gamepad then return "Gamepad"
		elseif pref == Enum.PreferredInput.KeyboardAndMouse then return "KeyboardAndMouse" end
	end
	return if UserInputService.TouchEnabled then "Touch" else "KeyboardAndMouse"
end

local function triggerHaptic()
	pcall(function()
		if HapticService:IsMotorSupported(Enum.UserInputType.Gamepad1, Enum.VibrationMotor.Small) then
			HapticService:SetMotor(Enum.UserInputType.Gamepad1, Enum.VibrationMotor.Small, 0.25)
			task.delay(0.05, function()
				pcall(function() HapticService:SetMotor(Enum.UserInputType.Gamepad1, Enum.VibrationMotor.Small, 0) end)
			end)
		end
	end)
end

local function getCharParts(char)
	if not char or not char.Parent then return nil, nil, nil end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local hrp = char:FindFirstChild("HumanoidRootPart")
	local head = char:FindFirstChild("Head")
	if hum and hrp and hrp:IsA("BasePart") then
		return hum, hrp, (if head and head:IsA("BasePart") then head else hrp)
	end
	return nil, nil, nil
end

local function getOtherPlayersSorted()
	local _, myHRP = getCharParts(localPlayer.Character)
	local list = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= localPlayer then
			local hum, hrp = getCharParts(plr.Character)
			local dist = if (myHRP and hrp) then (myHRP.Position - hrp.Position).Magnitude else math.huge
			table.insert(list, { Player = plr, Alive = hum ~= nil and hum.Health > 0, Distance = dist })
		end
	end
	table.sort(list, function(a, b)
		if a.Distance ~= b.Distance then return a.Distance < b.Distance end
		return a.Player.Name < b.Player.Name
	end)
	return list
end

local function firePrompt(prompt)
	if not prompt or not prompt.Parent then return false end
	if type(fireproximityprompt) == "function" and pcall(fireproximityprompt, prompt) then return true end
	return pcall(function()
		prompt:InputHoldBegin()
		task.delay(0.05, function()
			if prompt and prompt.Parent then pcall(function() prompt:InputHoldEnd() end) end
		end)
	end)
end

local function fireTouch(part)
	local _, myHRP = getCharParts(localPlayer.Character)
	if not myHRP or not part or not part.Parent then return false end
	if type(firetouchinterest) == "function" then
		local ok = pcall(function()
			firetouchinterest(myHRP, part, 0)
			task.wait(0.03)
			if myHRP.Parent and part.Parent then firetouchinterest(myHRP, part, 1) end
		end)
		if ok then return true end
	end
	local prev = myHRP.CFrame
	myHRP.AssemblyLinearVelocity = Vector3.zero
	myHRP.CFrame = part.CFrame + Vector3.new(0, 1.5, 0)
	task.wait(0.06)
	if myHRP.Parent then
		myHRP.AssemblyLinearVelocity = Vector3.zero
		myHRP.CFrame = prev
	end
	return true
end

local showToast = function(_msg, _col) end
local refreshUI = function() end

--// Character Cache & Pose
local function clearCharCache()
	State.CharCache.Char, State.CharCache.Humanoid, State.CharCache.HRP, State.CharCache.Animator = nil, nil, nil, nil
	State.CharCache.ArmMotors, State.CharCache.BodyParts = {}, {}
end

local function rebuildCharCache(char)
	clearCharCache()
	if not char then return end
	local hum, hrp = getCharParts(char)
	if not hum or not hrp then return end
	State.CharCache.Char, State.CharCache.Humanoid, State.CharCache.HRP = char, hum, hrp
	State.CharCache.Animator = hum:FindFirstChildOfClass("Animator")
	for _, desc in ipairs(char:GetDescendants()) do
		if desc:IsA("Motor6D") and ARM_JOINT_NAMES[desc.Name] then
			table.insert(State.CharCache.ArmMotors, desc)
		elseif desc:IsA("BasePart") then
			table.insert(State.CharCache.BodyParts, desc)
		end
	end
end

local function restoreMotors()
	for _, e in ipairs(State.SavedMotors) do
		if e.Motor and e.Motor.Parent then pcall(function() e.Motor.C0 = e.OriginalC0 end) end
	end
	State.SavedMotors = {}
end

local function applyHugPose()
	restoreMotors()
	local hum = State.CharCache.Humanoid
	if not hum then return end
	local pose = if hum.RigType == Enum.HumanoidRigType.R6 then HUG_POSE_R6 else HUG_POSE_R15
	for _, m in ipairs(State.CharCache.ArmMotors) do
		local off = pose[m.Name]
		if off then
			table.insert(State.SavedMotors, { Motor = m, OriginalC0 = m.C0 })
			m.C0 = m.C0 * off
		end
	end
end

--// Fly & Collision Helpers
local function restoreNoClip()
	for p, orig in pairs(State.SavedNoClip) do
		if p and p.Parent then p.CanCollide = orig end
	end
	State.SavedNoClip = {}
end

local function destroyFlyObjects()
	if State.FlyObjects then
		for _, o in ipairs(State.FlyObjects) do if o and o.Parent then o:Destroy() end end
		State.FlyObjects = nil
	end
	local hum = State.CharCache.Humanoid
	if hum and hum.Parent then hum.PlatformStand = false end
end

local function setupFlyObjects()
	destroyFlyObjects()
	local hum, hrp = getCharParts(localPlayer.Character)
	if not hum or not hrp then return false end
	local att = ui("Attachment", { Name = "TrollHugFlyAtt" }, hrp)
	local lv = ui("LinearVelocity", {
		Name = "TrollHugFlyLV", Attachment0 = att,
		VelocityConstraintMode = Enum.VelocityConstraintMode.Vector,
		RelativeTo = Enum.ActuatorRelativeTo.World,
		ForceLimitMode = Enum.ForceLimitMode.Magnitude,
		MaxForce = math.huge, VectorVelocity = Vector3.zero,
	}, hrp)
	local flatLook = Vector3.new(hrp.CFrame.LookVector.X, 0, hrp.CFrame.LookVector.Z)
	local safeLook = if flatLook.Magnitude > 0.01 then flatLook.Unit else Vector3.new(0, 0, -1)
	local ao = ui("AlignOrientation", {
		Name = "TrollHugFlyAO", Attachment0 = att,
		Mode = Enum.OrientationAlignmentMode.OneAttachment,
		RigidityEnabled = false, MaxTorque = math.huge, Responsiveness = 180,
		CFrame = CFrame.lookAt(Vector3.zero, safeLook),
	}, hrp)
	hum.PlatformStand = true
	State.FlyObjects = { att, lv, ao }
	return true
end

--// Prompts & Tower Scanner
local function applyInstantPrompt(p)
	if not p:IsA("ProximityPrompt") then return end
	if not State.SavedPrompts[p] then
		State.SavedPrompts[p] = { HoldDuration = p.HoldDuration, RequiresLineOfSight = p.RequiresLineOfSight, MaxActivationDistance = p.MaxActivationDistance }
	end
	p.HoldDuration = 0
	p.RequiresLineOfSight = false
	p.MaxActivationDistance = math.max(State.SavedPrompts[p].MaxActivationDistance, 25)
end

local function setInstantPrompts(on)
	State.InstantPrompts = on
	if on then
		for _, d in ipairs(Workspace:GetDescendants()) do
			if d:IsA("ProximityPrompt") then applyInstantPrompt(d) end
		end
	else
		for p, orig in pairs(State.SavedPrompts) do
			if p and p.Parent then
				p.HoldDuration, p.RequiresLineOfSight, p.MaxActivationDistance = orig.HoldDuration, orig.RequiresLineOfSight, orig.MaxActivationDistance
			end
		end
		State.SavedPrompts = {}
	end
end

local function scanTower()
	local tops, highestWalk, highestY, cps, items, seen = {}, nil, -math.huge, {}, {}, {}
	for _, d in ipairs(Workspace:GetDescendants()) do
		if d:IsA("BasePart") and not Players:GetPlayerFromCharacter(d.Parent) then
			local n = (d.Name .. " " .. (if d.Parent then d.Parent.Name else "")):lower()
			local hasT = d:FindFirstChildOfClass("TouchTransmitter") ~= nil
			local hasP = d:FindFirstChildOfClass("ProximityPrompt") ~= nil
			if n:find("win") or n:find("finish") or n:find("trophy") or n:find("crown") or n:find("victory") or n:find("goal")
				or (n:find("top") and (hasT or hasP or d.Size.X >= 4)) then
				table.insert(tops, { Part = d, Score = (if hasT or hasP then 10000 else 0) + d.Position.Y })
			end
			if d.Anchored and d.CanCollide and d.Size.X >= 4 and d.Size.Z >= 4 and d.Size.Y <= 24 and d.Position.Y > highestY and d.Position.Y < 8000 then
				highestY, highestWalk = d.Position.Y, d
			end
			if (n:find("checkpoint") or n:find("stage") or n:find("^cp") or n:find("floor")) and (d.Size.X >= 2 or hasT) and not seen[d] then
				seen[d] = true
				table.insert(cps, d)
			end
			if (hasT or hasP) and (n:find("carpet") or n:find("coil") or n:find("coin") or n:find("gem") or n:find("cash")
				or n:find("tool") or n:find("gear") or n:find("give") or n:find("slap") or n:find("glove") or n:find("hug")
				or n:find("aura") or n:find("reward") or n:find("free")) then
				table.insert(items, d)
			end
		elseif d:IsA("Tool") and d:IsDescendantOf(Workspace) and not Players:GetPlayerFromCharacter(d.Parent) then
			local h = d:FindFirstChild("Handle") or d:FindFirstChildWhichIsA("BasePart")
			if h then table.insert(items, h) end
		end
	end
	table.sort(tops, function(a, b) return a.Score > b.Score end)
	table.sort(cps, function(a, b) return a.Position.Y < b.Position.Y end)
	local dedup, lastY = {}, -math.huge
	for _, cp in ipairs(cps) do
		if math.abs(cp.Position.Y - lastY) >= 4 then
			table.insert(dedup, cp)
			lastY = cp.Position.Y
		end
	end
	State.Scanner.TopPad = if #tops > 0 then tops[1].Part else highestWalk
	State.Scanner.Checkpoints, State.Scanner.Collectibles = dedup, items
	State.CheckpointIndex = math.clamp(State.CheckpointIndex, 0, #dedup)
	return State.Scanner
end

--// Troll Actions
local function getTargetPlayer()
	if State.SelectedPlayer and State.SelectedPlayer.Parent == Players then return State.SelectedPlayer end
	local sorted = getOtherPlayersSorted()
	State.SelectedPlayer = if #sorted > 0 then sorted[1].Player else nil
	return State.SelectedPlayer
end

local function setSpectate(on)
	State.Spectating = on
	local cam = getCamera()
	if not cam then return end
	if on then
		local t = getTargetPlayer()
		local hum = if t then getCharParts(t.Character) else nil
		if hum then
			cam.CameraSubject = hum
			showToast("Viewing " .. t.DisplayName, Color3.fromRGB(95, 175, 255))
		else
			State.Spectating = false
			showToast("Target has no active character", Color3.fromRGB(235, 95, 95))
		end
	else
		local hum = getCharParts(localPlayer.Character)
		if hum then cam.CameraSubject = hum end
	end
end

local function toggleAttach(force)
	local nextOn = if force ~= nil then force else not State.AttachActive
	if nextOn then
		local t = getTargetPlayer()
		local tHum, tHRP = getCharParts(t and t.Character)
		local myHum, myHRP = getCharParts(localPlayer.Character)
		if not t or not tHum or not tHRP or tHum.Health <= 0 or not myHum or not myHRP then
			showToast("No valid target to hug", Color3.fromRGB(235, 95, 95))
			return
		end
		State.AttachActive, State.OrbitAngle = true, 0
		myHum.AutoRotate = false
		applyHugPose()
		showToast("Hug Cling -> " .. t.DisplayName .. " (" .. HUG_MODES[State.HugModeIndex] .. ")", Color3.fromRGB(0, 225, 165))
	else
		State.AttachActive = false
		restoreMotors()
		local myHum, myHRP = getCharParts(localPlayer.Character)
		if myHum then myHum.AutoRotate = true end
		if myHRP then myHRP.AssemblyLinearVelocity, myHRP.AssemblyAngularVelocity = Vector3.zero, Vector3.zero end
	end
end

local function flingPlayer(targetPlr)
	if State.FlingBusy or not targetPlr or targetPlr == localPlayer then return false end
	local tHum, tHRP = getCharParts(targetPlr.Character)
	local myHum, myHRP = getCharParts(localPlayer.Character)
	if not tHum or not tHRP or tHum.Health <= 0 or not myHum or not myHRP or myHum.Health <= 0 then return false end

	State.FlingBusy = true
	if State.AttachActive then toggleAttach(false) end
	local safeCF = State.LastSafeCFrame or myHRP.CFrame
	local wasAuto, wasNoClip = myHum.AutoRotate, State.NoClip
	State.NoClip = false
	myHum.AutoRotate = false

	local prevCol = {}
	for _, p in ipairs(State.CharCache.BodyParts) do
		if p and p.Parent then prevCol[p] = p.CanCollide; p.CanCollide = true end
	end
	showToast("Flinging " .. targetPlr.DisplayName, Color3.fromRGB(255, 145, 45))

	local t0 = os.clock()
	while (os.clock() - t0) < 0.8 do
		if State.Unloaded or not myHRP.Parent or not tHRP.Parent or tHum.Health <= 0 or myHum.Health <= 0 then break end
		local elapsed = os.clock() - t0
		local pred = tHRP.Position + tHRP.AssemblyLinearVelocity * 0.14 + Vector3.new(0, math.sin(elapsed * 32) * 1.1, 0)
		myHRP.CFrame = CFrame.new(pred) * CFrame.Angles(0, elapsed * 48, 0)
		myHRP.AssemblyAngularVelocity = Vector3.new(0, 6500, 0)
		myHRP.AssemblyLinearVelocity = Vector3.new(4500, 3200, 4500)
		RunService.PreSimulation:Wait()
	end

	for p, orig in pairs(prevCol) do if p and p.Parent then p.CanCollide = orig end end
	if myHRP.Parent then
		myHRP.AssemblyLinearVelocity, myHRP.AssemblyAngularVelocity = Vector3.zero, Vector3.zero
		myHRP.CFrame = safeCF
	end
	if myHum.Parent then myHum.AutoRotate = wasAuto; myHum:ChangeState(Enum.HumanoidStateType.Running) end
	State.NoClip = wasNoClip
	State.FlingBusy = false
	return true
end

local function voidEdgeDrop()
	local myHum, myHRP = getCharParts(localPlayer.Character)
	if not myHum or not myHRP then return end
	local safeCF = State.LastSafeCFrame or myHRP.CFrame
	if State.AttachActive then toggleAttach(false) end
	local dropY = math.max(Workspace.FallenPartsDestroyHeight + 25, myHRP.Position.Y - 125)
	myHRP.AssemblyLinearVelocity = Vector3.zero
	myHRP.CFrame = CFrame.new(myHRP.Position.X, dropY, myHRP.Position.Z)

	local char = localPlayer.Character
	local tool = if char then char:FindFirstChildOfClass("Tool") else nil
	if tool then pcall(function() tool:Activate() end) end
	for _, d in ipairs(Workspace:GetDescendants()) do
		if d:IsA("ProximityPrompt") and d.Enabled then
			local txt = (d.ActionText .. " " .. d.ObjectText .. " " .. d.Name):lower()
			if txt:find("drop") or txt:find("throw") or txt:find("toss") or txt:find("let go") or txt:find("release") then
				firePrompt(d)
			end
		end
	end
	task.wait(0.22)
	if myHRP.Parent then
		myHRP.AssemblyLinearVelocity, myHRP.AssemblyAngularVelocity = Vector3.zero, Vector3.zero
		myHRP.CFrame = safeCF + Vector3.new(0, 2, 0)
	end
	showToast("Void Edge Drop Executed", Color3.fromRGB(255, 110, 80))
end

--// Visuals & Protections
local function clearESP()
	for _, r in pairs(State.ESPRecords) do
		if r.Highlight and r.Highlight.Parent then r.Highlight:Destroy() end
		if r.Billboard and r.Billboard.Parent then r.Billboard:Destroy() end
	end
	State.ESPRecords = {}
end

local function updateESP(holder)
	if not State.PlayerESP then clearESP(); return end
	local _, myHRP = getCharParts(localPlayer.Character)
	local active = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= localPlayer and plr.Character then
			local hum, hrp, head = getCharParts(plr.Character)
			if hum and hrp and hum.Health > 0 then
				active[plr] = true
				local rec = State.ESPRecords[plr]
				if not rec then
					local hl = ui("Highlight", { FillTransparency = 0.72, OutlineTransparency = 0, DepthMode = Enum.HighlightDepthMode.AlwaysOnTop }, holder)
					local bb = ui("BillboardGui", { Size = UDim2.fromOffset(170, 28), StudsOffset = Vector3.new(0, 3.2, 0), AlwaysOnTop = true }, holder)
					local lbl = ui("TextLabel", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(14, 16, 22), BackgroundTransparency = 0.25, Font = Enum.Font.GothamBold, TextSize = 11 }, bb)
					ui("UICorner", { CornerRadius = UDim.new(0, 6) }, lbl)
					rec = { Highlight = hl, Billboard = bb, Label = lbl }
					State.ESPRecords[plr] = rec
				end
				local accent = if plr == State.SelectedPlayer then Color3.fromRGB(255, 195, 50) else Color3.fromRGB(0, 230, 175)
				rec.Highlight.Adornee, rec.Highlight.FillColor, rec.Billboard.Adornee = plr.Character, accent, head
				local dist = if myHRP then math.floor((myHRP.Position - hrp.Position).Magnitude) else 0
				local dy = if myHRP then math.floor(hrp.Position.Y - myHRP.Position.Y) else 0
				local arrow = if dy >= 3 then "▲+" .. dy elseif dy <= -3 then "▼" .. dy else "◆0"
				rec.Label.Text = string.format("%s | %dm | %s", plr.DisplayName, dist, arrow)
				rec.Label.TextColor3 = accent
			end
		end
	end
	for plr, rec in pairs(State.ESPRecords) do
		if not active[plr] then
			if rec.Highlight then rec.Highlight:Destroy() end
			if rec.Billboard then rec.Billboard:Destroy() end
			State.ESPRecords[plr] = nil
		end
	end
end

local function setXRay(on)
	State.XRay = on
	if on then
		for _, d in ipairs(Workspace:GetDescendants()) do
			if d:IsA("BasePart") and d.Anchored and not Players:GetPlayerFromCharacter(d.Parent) and d.Transparency < 0.6 and not State.SavedXRay[d] then
				State.SavedXRay[d] = d.Transparency
				d.Transparency = 0.65
			end
		end
	else
		for p, orig in pairs(State.SavedXRay) do if p and p.Parent then p.Transparency = orig end end
		State.SavedXRay = {}
	end
end

local function setFullbright(on)
	State.Fullbright = on
	if on then
		if not State.SavedLighting then
			State.SavedLighting = {
				Brightness = Lighting.Brightness, ClockTime = Lighting.ClockTime, FogEnd = Lighting.FogEnd,
				GlobalShadows = Lighting.GlobalShadows, Ambient = Lighting.Ambient, OutdoorAmbient = Lighting.OutdoorAmbient,
			}
		end
		Lighting.Brightness, Lighting.ClockTime, Lighting.FogEnd, Lighting.GlobalShadows = 2, 14, 100000, false
		Lighting.Ambient, Lighting.OutdoorAmbient = Color3.fromRGB(178, 178, 178), Color3.fromRGB(178, 178, 178)
	elseif State.SavedLighting then
		for prop, val in pairs(State.SavedLighting) do pcall(function() Lighting[prop] = val end) end
		State.SavedLighting = nil
	end
end

local function setAntiLava(on)
	State.AntiLava = on
	if on then
		for _, d in ipairs(Workspace:GetDescendants()) do
			if d:IsA("BasePart") and not Players:GetPlayerFromCharacter(d.Parent) then
				local n = d.Name:lower()
				if n:find("lava") or n:find("kill") or n:find("acid") or n:find("death") or n:find("hazard") or n:find("laser") or n:find("spike") or n:find("damage") then
					if State.SavedHazards[d] == nil then State.SavedHazards[d] = d.CanTouch end
					d.CanTouch = false
				end
			end
		end
	else
		for p, orig in pairs(State.SavedHazards) do if p and p.Parent then p.CanTouch = orig end end
		State.SavedHazards = {}
	end
end

--// Compact Cross-Platform Hub UI
local guiParent = getGuiParent()
local oldGui = guiParent:FindFirstChild("TrollHugTowerV3")
if oldGui then oldGui:Destroy() end

local screenGui = ui("ScreenGui", {
	Name = "TrollHugTowerV3", ResetOnSpawn = false,
	ClipToDeviceSafeArea = true, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, guiParent)
local espFolder = ui("Folder", { Name = "ESPHolder" }, screenGui)

local toastLabel = ui("TextLabel", {
	AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 14), Size = UDim2.fromOffset(260, 30),
	BackgroundColor3 = Color3.fromRGB(14, 18, 28), BackgroundTransparency = 0.1, Font = Enum.Font.GothamBold,
	TextSize = 12, TextColor3 = Color3.new(1, 1, 1), Visible = false, ZIndex = 20,
}, screenGui)
ui("UICorner", { CornerRadius = UDim.new(1, 0) }, toastLabel)
local toastStroke = ui("UIStroke", { Thickness = 1.5, Color = Color3.fromRGB(0, 230, 170) }, toastLabel)

local toastId = 0
showToast = function(msg, col)
	if State.Unloaded then return end
	toastId += 1
	local myId = toastId
	toastLabel.Text, toastStroke.Color, toastLabel.Visible = msg, col or Color3.fromRGB(0, 230, 170), true
	task.delay(2.0, function()
		if toastId == myId and toastLabel and toastLabel.Parent then toastLabel.Visible = false end
	end)
end

local togglePill = ui("TextButton", {
	Name = "TogglePill", Position = UDim2.new(0, 14, 0.42, 0), Size = UDim2.fromOffset(48, 48),
	BackgroundColor3 = Color3.fromRGB(16, 22, 34), Font = Enum.Font.GothamBlack, TextSize = 13,
	TextColor3 = Color3.fromRGB(0, 235, 175), Text = "HUG", Active = true, ZIndex = 15,
}, screenGui)
ui("UICorner", { CornerRadius = UDim.new(1, 0) }, togglePill)
ui("UIStroke", { Color = Color3.fromRGB(0, 235, 175), Thickness = 2 }, togglePill)

local flyPad = ui("Frame", {
	AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -18, 1, -155),
	Size = UDim2.fromOffset(52, 112), BackgroundTransparency = 1, Visible = false,
}, screenGui)
ui("UIListLayout", { Padding = UDim.new(0, 8) }, flyPad)

local function makeFlyBtn(txt, key)
	local b = ui("TextButton", {
		Size = UDim2.fromOffset(52, 52), BackgroundColor3 = Color3.fromRGB(20, 26, 40), BackgroundTransparency = 0.15,
		Font = Enum.Font.GothamBlack, TextSize = 18, TextColor3 = Color3.fromRGB(0, 235, 175), Text = txt,
	}, flyPad)
	ui("UICorner", { CornerRadius = UDim.new(1, 0) }, b)
	ui("UIStroke", { Color = Color3.fromRGB(0, 235, 175), Thickness = 1.5 }, b)
	trackConn(b.InputBegan:Connect(function(inp)
		if inp.UserInputType == Enum.UserInputType.Touch or inp.UserInputType == Enum.UserInputType.MouseButton1 then State[key] = true end
	end))
	trackConn(b.InputEnded:Connect(function() State[key] = false end))
end
makeFlyBtn("▲", "FlyUpHeld")
makeFlyBtn("▼", "FlyDownHeld")

local mainFrame = ui("Frame", {
	Name = "MainHub", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 0),
	Size = UDim2.fromOffset(338, 326), BackgroundColor3 = Color3.fromRGB(14, 17, 25),
	BackgroundTransparency = 0.05, BorderSizePixel = 0, Active = true,
}, screenGui)
ui("UICorner", { CornerRadius = UDim.new(0, 14) }, mainFrame)
ui("UIStroke", { Color = Color3.fromRGB(58, 76, 110), Thickness = 1.5 }, mainFrame)
local mainScale = ui("UIScale", {}, mainFrame)

local header = ui("Frame", {
	Size = UDim2.new(1, 0, 0, 34), BackgroundColor3 = Color3.fromRGB(22, 27, 40), BorderSizePixel = 0, Active = true,
}, mainFrame)
ui("UICorner", { CornerRadius = UDim.new(0, 14) }, header)
ui("TextLabel", {
	Position = UDim2.fromOffset(12, 0), Size = UDim2.new(1, -86, 1, 0), BackgroundTransparency = 1,
	Font = Enum.Font.GothamBlack, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = Color3.fromRGB(0, 235, 175), Text = "TROLL HUG TOWER  v3.0",
}, header)

local function makeHdrBtn(txt, offX, col)
	local b = ui("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, offX, 0.5, 0), Size = UDim2.fromOffset(26, 24),
		BackgroundColor3 = col, Font = Enum.Font.GothamBlack, TextSize = 13, TextColor3 = Color3.new(1, 1, 1), Text = txt,
	}, header)
	ui("UICorner", { CornerRadius = UDim.new(0, 7) }, b)
	return b
end
local minBtn = makeHdrBtn("–", -36, Color3.fromRGB(48, 60, 86))
local closeBtn = makeHdrBtn("X", -6, Color3.fromRGB(185, 52, 66))

local tabBar = ui("Frame", { Position = UDim2.fromOffset(8, 38), Size = UDim2.new(1, -16, 0, 28), BackgroundTransparency = 1 }, mainFrame)
ui("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 4) }, tabBar)
local contentHolder = ui("Frame", { Position = UDim2.fromOffset(8, 70), Size = UDim2.new(1, -16, 1, -78), BackgroundTransparency = 1 }, mainFrame)

local function clampFrameToViewport(frame, rawX, rawY)
	local cam = getCamera()
	local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	local abs, ap = frame.AbsoluteSize, frame.AnchorPoint
	local minX, maxX = abs.X * ap.X + 4, math.max(abs.X * ap.X + 4, vp.X - abs.X * (1 - ap.X) - 4)
	local minY, maxY = abs.Y * ap.Y + 4, math.max(abs.Y * ap.Y + 4, vp.Y - abs.Y * (1 - ap.Y) - 4)
	frame.Position = UDim2.fromOffset(math.clamp(rawX, minX, maxX), math.clamp(rawY, minY, maxY))
end

local function bindDraggable(handle, targetFrame, onTapOnly)
	local dragging, touchObj, moved, dragStart, startPos = false, nil, false, nil, nil
	trackConn(handle.InputBegan:Connect(function(inp)
		if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
			dragging, moved = true, false
			touchObj = if inp.UserInputType == Enum.UserInputType.Touch then inp else nil
			dragStart, startPos = inp.Position, targetFrame.Position
			local endConn
			endConn = inp.Changed:Connect(function()
				if inp.UserInputState == Enum.UserInputState.End then
					dragging, touchObj = false, nil
					endConn:Disconnect()
					if not moved and onTapOnly then onTapOnly() end
				end
			end)
		end
	end))
	trackConn(UserInputService.InputChanged:Connect(function(inp)
		if not dragging then return end
		if (inp.UserInputType == Enum.UserInputType.MouseMovement and touchObj == nil) or (touchObj and inp == touchObj) then
			local delta = inp.Position - dragStart
			if delta.Magnitude > 8 then moved = true end
			local cam = getCamera()
			local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
			clampFrameToViewport(targetFrame, startPos.X.Scale * vp.X + startPos.X.Offset + delta.X, startPos.Y.Scale * vp.Y + startPos.Y.Offset + delta.Y)
		end
	end))
end
bindDraggable(header, mainFrame)
bindDraggable(togglePill, togglePill, function()
	State.MenuOpen = not State.MenuOpen
	mainFrame.Visible = State.MenuOpen
end)

local function updateResponsiveScale()
	local cam = getCamera()
	local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	mainScale.Scale = if vp.Y < 480 then 0.80 elseif vp.Y < 680 then 0.90 else 1.0
	flyPad.Visible = State.Fly and (getPreferredInputMode() == "Touch")
	clampFrameToViewport(mainFrame, mainFrame.Position.X.Scale * vp.X + mainFrame.Position.X.Offset, mainFrame.Position.Y.Scale * vp.Y + mainFrame.Position.Y.Offset)
end
updateResponsiveScale()
trackConn(Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	updateResponsiveScale()
	local cam = getCamera()
	if cam then trackConn(cam:GetPropertyChangedSignal("ViewportSize"):Connect(updateResponsiveScale)) end
end))
pcall(function() trackConn(UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(updateResponsiveScale)) end)

--// Reusable Tab & Control Builders
local Tabs, TabButtons, Updaters, orderN = {}, {}, {}, 0
local function nextOrder() orderN += 1; return orderN end

local function switchTab(name)
	State.ActiveTab = name
	for k, page in pairs(Tabs) do
		page.Visible = (k == name)
		TabButtons[k].BackgroundColor3 = if k == name then Color3.fromRGB(0, 175, 130) else Color3.fromRGB(28, 34, 50)
		TabButtons[k].TextColor3 = if k == name then Color3.new(1, 1, 1) else Color3.fromRGB(165, 180, 205)
	end
end

local function makeTab(name)
	local btn = ui("TextButton", {
		Size = UDim2.new(0.2, -3.2, 1, 0), BackgroundColor3 = Color3.fromRGB(28, 34, 50),
		Font = Enum.Font.GothamBlack, TextSize = 11, TextColor3 = Color3.fromRGB(165, 180, 205), Text = name,
	}, tabBar)
	ui("UICorner", { CornerRadius = UDim.new(0, 8) }, btn)
	TabButtons[name] = btn

	local scroll = ui("ScrollingFrame", {
		Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0,
		ScrollBarThickness = 4, ScrollBarImageColor3 = Color3.fromRGB(0, 200, 150),
		CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, Visible = false,
	}, contentHolder)
	ui("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, scroll)
	ui("UIPadding", { PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }, scroll)
	Tabs[name] = scroll
	trackConn(btn.Activated:Connect(function() switchTab(name) end))
	return scroll
end

local function addSection(parent, title)
	return ui("TextLabel", {
		LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 18), BackgroundTransparency = 1,
		Font = Enum.Font.GothamBlack, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(120, 205, 255), Text = "▸ " .. string.upper(title),
	}, parent)
end

local function addToggle(parent, label, key, onChange)
	local row = ui("TextButton", { LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 32), BackgroundColor3 = Color3.fromRGB(24, 29, 42), Text = "" }, parent)
	ui("UICorner", { CornerRadius = UDim.new(0, 8) }, row)
	ui("TextLabel", {
		Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -66, 1, 0), BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(235, 240, 250), Text = label,
	}, row)
	local pill = ui("TextLabel", {
		AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -8, 0.5, 0), Size = UDim2.fromOffset(46, 20),
		Font = Enum.Font.GothamBlack, TextSize = 10, TextColor3 = Color3.new(1, 1, 1),
	}, row)
	ui("UICorner", { CornerRadius = UDim.new(1, 0) }, pill)
	local function sync()
		local v = State[key] == true
		pill.Text = if v then "ON" else "OFF"
		pill.BackgroundColor3 = if v then Color3.fromRGB(0, 185, 130) else Color3.fromRGB(62, 70, 90)
	end
	sync(); table.insert(Updaters, sync)
	trackConn(row.Activated:Connect(function()
		triggerHaptic()
		local nv = not State[key]
		if onChange then onChange(nv) else State[key] = nv end
		sync()
	end))
	return row
end

local function addButtonRow(parent, items)
	local box = ui("Frame", { LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 32), BackgroundTransparency = 1 }, parent)
	ui("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6) }, box)
	local w, btns = 1 / #items, {}
	for _, spec in ipairs(items) do
		local b = ui("TextButton", {
			Size = UDim2.new(w, -((#items - 1) * 6 / #items), 1, 0), BackgroundColor3 = spec.Color or Color3.fromRGB(45, 86, 175),
			Font = Enum.Font.GothamBlack, TextSize = 11, TextColor3 = Color3.new(1, 1, 1), Text = spec.Text,
		}, box)
		ui("UICorner", { CornerRadius = UDim.new(0, 8) }, b)
		trackConn(b.Activated:Connect(function() triggerHaptic(); if spec.OnClick then spec.OnClick(b) end end))
		table.insert(btns, b)
	end
	return btns
end

local function addSlider(parent, label, key, minV, maxV, stepV, onChange)
	local box = ui("Frame", { LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 32), BackgroundColor3 = Color3.fromRGB(24, 29, 42) }, parent)
	ui("UICorner", { CornerRadius = UDim.new(0, 8) }, box)
	local lbl = ui("TextLabel", {
		Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -80, 1, 0), BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(235, 240, 250),
	}, box)
	local function sync() lbl.Text = string.format("%s: %s", label, tostring(math.round(State[key] * 100) / 100)) end
	sync(); table.insert(Updaters, sync)
	local function mk(txt, offX, delta)
		local b = ui("TextButton", {
			AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, offX, 0.5, 0), Size = UDim2.fromOffset(26, 22),
			BackgroundColor3 = Color3.fromRGB(44, 56, 82), Font = Enum.Font.GothamBlack, TextSize = 14,
			TextColor3 = Color3.new(1, 1, 1), Text = txt,
		}, box)
		ui("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
		trackConn(b.Activated:Connect(function()
			triggerHaptic()
			State[key] = math.clamp(State[key] + delta, minV, maxV)
			if onChange then onChange(State[key]) end
			sync()
		end))
	end
	mk("-", -38, -stepV)
	mk("+", -8, stepV)
end

--// Tabs Construction
local tabTroll, tabMove, tabTower, tabVisual, tabMisc = makeTab("TROLL"), makeTab("MOVE"), makeTab("TOWER"), makeTab("VISUAL"), makeTab("MISC")
switchTab("TROLL")

-- TAB 1: TROLL
addSection(tabTroll, "Target Lock (Any Distance)")
local targetBanner = ui("TextLabel", {
	LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 26), BackgroundColor3 = Color3.fromRGB(20, 26, 38),
	Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = Color3.fromRGB(255, 206, 92), Text = "TARGET: AUTO-NEAREST",
}, tabTroll)
ui("UICorner", { CornerRadius = UDim.new(0, 7) }, targetBanner)

addButtonRow(tabTroll, {
	{ Text = "NEXT", Color = Color3.fromRGB(48, 86, 168), OnClick = function()
		local sorted = getOtherPlayersSorted()
		if #sorted == 0 then State.SelectedPlayer = nil; showToast("No other players", Color3.fromRGB(235, 95, 95)); return end
		local idx = 1
		for i, item in ipairs(sorted) do if item.Player == State.SelectedPlayer then idx = (i % #sorted) + 1; break end end
		State.SelectedPlayer = sorted[idx].Player
		if State.Spectating then setSpectate(true) end
		refreshUI()
	end },
	{ Text = "NEAREST", Color = Color3.fromRGB(0, 165, 130), OnClick = function()
		local s = getOtherPlayersSorted()
		State.SelectedPlayer = if #s > 0 then s[1].Player else nil
		if State.SelectedPlayer then showToast("Locked " .. State.SelectedPlayer.DisplayName) end
		refreshUI()
	end },
	{ Text = "TP TO", Color = Color3.fromRGB(68, 120, 215), OnClick = function()
		local t = getTargetPlayer()
		local _, tHRP = getCharParts(t and t.Character)
		local _, myHRP = getCharParts(localPlayer.Character)
		if tHRP and myHRP then
			myHRP.AssemblyLinearVelocity = Vector3.zero
			myHRP.CFrame = tHRP.CFrame * CFrame.new(0, 2, 2.5)
			showToast("TP -> " .. t.DisplayName)
		else showToast("Target unavailable", Color3.fromRGB(235, 95, 95)) end
	end },
	{ Text = "VIEW", Color = Color3.fromRGB(115, 75, 185), OnClick = function(b)
		setSpectate(not State.Spectating)
		b.Text = if State.Spectating then "UNVIEW" else "VIEW"
	end },
})

addSection(tabTroll, "Hug & Grab Mechanics")
addToggle(tabTroll, "Auto-Hug / Grab Aura (Prompts & Tools)", "AutoHugAura")
addToggle(tabTroll, "Instant Prompts (0s Hold + 25m Range)", "InstantPrompts", setInstantPrompts)
addToggle(tabTroll, "Auto-Escape Anti-Grab", "AutoEscape")

local attachBtns = addButtonRow(tabTroll, {
	{ Text = "HUG CLING: OFF", Color = Color3.fromRGB(0, 165, 130), OnClick = function() toggleAttach(); refreshUI() end },
	{ Text = "MODE: FRONT", Color = Color3.fromRGB(52, 98, 195), OnClick = function()
		State.HugModeIndex = (State.HugModeIndex % #HUG_MODES) + 1
		showToast("Hug Mode -> " .. HUG_MODES[State.HugModeIndex], Color3.fromRGB(100, 175, 255))
		refreshUI()
	end },
})
addSlider(tabTroll, "Orbit Speed", "OrbitSpeed", 1, 15, 1)

addSection(tabTroll, "OP Fling & Void Drops")
addButtonRow(tabTroll, {
	{ Text = "FLING TARGET", Color = Color3.fromRGB(225, 108, 28), OnClick = function()
		local t = getTargetPlayer()
		if t then task.spawn(flingPlayer, t) else showToast("No valid target", Color3.fromRGB(235, 95, 95)) end
	end },
	{ Text = "VOID EDGE DROP", Color = Color3.fromRGB(205, 52, 74), OnClick = function() task.spawn(voidEdgeDrop) end },
})
addToggle(tabTroll, "Walk Fling (Touch Anyone to Launch)", "WalkFling")
addToggle(tabTroll, "Fling All Server Loop", "FlingAll", function(v)
	State.FlingAll = v
	if v then
		task.spawn(function()
			while State.FlingAll and not State.Unloaded do
				for _, item in ipairs(getOtherPlayersSorted()) do
					if not State.FlingAll or State.Unloaded then break end
					if item.Alive then flingPlayer(item.Player); task.wait(0.25) end
				end
				task.wait(0.3)
			end
		end)
	end
end)

-- TAB 2: MOVE
addSection(tabMove, "Flight & Physics (LinearVelocity)")
addToggle(tabMove, "3D Camera Fly (PC WASD + Mobile Stick)", "Fly", function(v)
	State.Fly = v
	if v then setupFlyObjects() else destroyFlyObjects() end
	updateResponsiveScale()
end)
addSlider(tabMove, "Fly Speed", "FlySpeed", 20, 250, 15)
addToggle(tabMove, "WalkSpeed Lock", "WalkSpeedLock", function(v)
	State.WalkSpeedLock = v
	local hum = getCharParts(localPlayer.Character)
	if hum and not v then hum.WalkSpeed = 16 end
end)
addSlider(tabMove, "WalkSpeed", "WalkSpeed", 16, 150, 8)
addToggle(tabMove, "JumpPower Lock", "JumpPowerLock", function(v)
	State.JumpPowerLock = v
	local hum = getCharParts(localPlayer.Character)
	if hum and not v then if hum.UseJumpPower then hum.JumpPower = 50 else hum.JumpHeight = 7.2 end end
end)
addSlider(tabMove, "JumpPower", "JumpPower", 50, 250, 15)
addSection(tabMove, "Obby Survival")
addToggle(tabMove, "Infinite Jump", "InfJump")
addToggle(tabMove, "NoClip (Walk Through Walls)", "NoClip", function(v) State.NoClip = v; if not v then restoreNoClip() end end)
addToggle(tabMove, "Auto Void-Save (Ledge Snap-Back)", "AutoVoidSave")
addToggle(tabMove, "Air Freeze (Anchor / Anti-Push)", "AirFreeze", function(v)
	State.AirFreeze = v
	local _, hrp = getCharParts(localPlayer.Character)
	if hrp then hrp.Anchored = v end
end)

-- TAB 3: TOWER
addSection(tabTower, "Tower Map Scanner")
local scanSummaryLbl = ui("TextLabel", {
	LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 24), BackgroundColor3 = Color3.fromRGB(20, 26, 38),
	Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = Color3.fromRGB(160, 235, 200), Text = "Click RESCAN to index tower pads",
}, tabTower)
ui("UICorner", { CornerRadius = UDim.new(0, 7) }, scanSummaryLbl)

local function refreshScannerLabel()
	local topTxt = if State.Scanner.TopPad then State.Scanner.TopPad.Name else "None"
	scanSummaryLbl.Text = string.format("Top: %s | Stages: %d | Pads: %d", topTxt, #State.Scanner.Checkpoints, #State.Scanner.Collectibles)
end

addButtonRow(tabTower, {
	{ Text = "RESCAN MAP", Color = Color3.fromRGB(52, 92, 175), OnClick = function() scanTower(); refreshScannerLabel(); showToast("Tower Rescanned") end },
	{ Text = "TP TO TOP", Color = Color3.fromRGB(0, 175, 130), OnClick = function()
		if not State.Scanner.TopPad then scanTower(); refreshScannerLabel() end
		local _, myHRP = getCharParts(localPlayer.Character)
		local top = State.Scanner.TopPad
		if myHRP and top and top.Parent then
			myHRP.AssemblyLinearVelocity = Vector3.zero
			myHRP.CFrame = top.CFrame + Vector3.new(0, top.Size.Y * 0.5 + 3.5, 0)
			showToast("Teleported to Top!")
		else showToast("No top platform found", Color3.fromRGB(235, 95, 95)) end
	end },
})

addToggle(tabTower, "Auto-Win / Auto-Climb Stages", "AutoWin", function(v)
	State.AutoWin = v
	if v then
		task.spawn(function()
			scanTower(); refreshScannerLabel()
			for _, cp in ipairs(State.Scanner.Checkpoints) do
				if not State.AutoWin or State.Unloaded then return end
				local _, myHRP = getCharParts(localPlayer.Character)
				if myHRP and cp.Parent then
					myHRP.AssemblyLinearVelocity = Vector3.zero
					myHRP.CFrame = cp.CFrame + Vector3.new(0, cp.Size.Y * 0.5 + 3.2, 0)
				end
				task.wait(State.AutoWinDelay)
			end
			if State.AutoWin and State.Scanner.TopPad and State.Scanner.TopPad.Parent then
				local _, myHRP = getCharParts(localPlayer.Character)
				if myHRP then
					myHRP.AssemblyLinearVelocity = Vector3.zero
					myHRP.CFrame = State.Scanner.TopPad.CFrame + Vector3.new(0, State.Scanner.TopPad.Size.Y * 0.5 + 3.5, 0)
					showToast("Auto-Win Finished!")
				end
			end
			State.AutoWin = false; refreshUI()
		end)
	end
end)
addSlider(tabTower, "Stage Delay (s)", "AutoWinDelay", 0.1, 1.5, 0.1)

local function stepCheckpoint(dir)
	if #State.Scanner.Checkpoints == 0 then scanTower(); refreshScannerLabel() end
	local count = #State.Scanner.Checkpoints
	if count == 0 then showToast("No checkpoints found", Color3.fromRGB(235, 95, 95)); return end
	State.CheckpointIndex = math.clamp(State.CheckpointIndex + dir, 1, count)
	local cp = State.Scanner.Checkpoints[State.CheckpointIndex]
	local _, myHRP = getCharParts(localPlayer.Character)
	if myHRP and cp and cp.Parent then
		myHRP.AssemblyLinearVelocity = Vector3.zero
		myHRP.CFrame = cp.CFrame + Vector3.new(0, cp.Size.Y * 0.5 + 3.2, 0)
		showToast("Stage " .. State.CheckpointIndex .. "/" .. count)
	end
end

addButtonRow(tabTower, {
	{ Text = "PREV", Color = Color3.fromRGB(58, 70, 96), OnClick = function() stepCheckpoint(-1) end },
	{ Text = "NEXT", Color = Color3.fromRGB(58, 70, 96), OnClick = function() stepCheckpoint(1) end },
	{ Text = "TOUCH ALL", Color = Color3.fromRGB(68, 120, 215), OnClick = function()
		task.spawn(function()
			scanTower(); refreshScannerLabel()
			for _, cp in ipairs(State.Scanner.Checkpoints) do
				if State.Unloaded then return end
				if cp and cp.Parent then fireTouch(cp) end
			end
			showToast("Touched " .. #State.Scanner.Checkpoints .. " checkpoints")
		end)
	end },
})

addButtonRow(tabTower, {
	{ Text = "GRAB ALL COLLECTIBLES / GEAR PADS", Color = Color3.fromRGB(165, 108, 28), OnClick = function()
		task.spawn(function()
			scanTower(); refreshScannerLabel()
			local n = 0
			for _, part in ipairs(State.Scanner.Collectibles) do
				if part and part.Parent then
					local p = part:FindFirstChildOfClass("ProximityPrompt")
					if p then firePrompt(p) else fireTouch(part) end
					n += 1
				end
			end
			showToast("Triggered " .. n .. " pads/items")
		end)
	end },
})

addSection(tabTower, "Custom Waypoints")
for i = 1, 3 do
	addButtonRow(tabTower, {
		{ Text = "SAVE #" .. i, Color = Color3.fromRGB(45, 76, 130), OnClick = function()
			local _, myHRP = getCharParts(localPlayer.Character)
			if myHRP then State.Waypoints[i] = myHRP.CFrame; showToast("Saved Waypoint #" .. i) end
		end },
		{ Text = "TP #" .. i, Color = Color3.fromRGB(0, 155, 120), OnClick = function()
			local _, myHRP = getCharParts(localPlayer.Character)
			if myHRP and State.Waypoints[i] then
				myHRP.AssemblyLinearVelocity = Vector3.zero; myHRP.CFrame = State.Waypoints[i]; showToast("TP -> Waypoint #" .. i)
			else showToast("Waypoint #" .. i .. " empty", Color3.fromRGB(235, 95, 95)) end
		end },
	})
end

-- TAB 4: VISUAL
addSection(tabVisual, "Vision & Camera")
addToggle(tabVisual, "Player ESP (Name + Distance + Height)", "PlayerESP", function(v) State.PlayerESP = v; if not v then clearESP() end end)
addToggle(tabVisual, "X-Ray Tower Walls", "XRay", setXRay)
addToggle(tabVisual, "Fullbright", "Fullbright", setFullbright)
addSlider(tabVisual, "Camera FOV", "CameraFOV", 70, 120, 5, function(val)
	local cam = getCamera()
	if cam then if not State.OriginalFOV then State.OriginalFOV = cam.FieldOfView end; cam.FieldOfView = val end
end)

-- TAB 5: MISC
addSection(tabMisc, "Protections & Utilities")
addToggle(tabMisc, "Anti-Lava / Anti-Killbricks", "AntiLava", setAntiLava)
addToggle(tabMisc, "Anti-AFK", "AntiAFK")
addToggle(tabMisc, "Character Spin", "CharSpin")
addSlider(tabMisc, "Spin Speed", "SpinSpeed", 5, 60, 5)
addButtonRow(tabMisc, {
	{ Text = "REJOIN SERVER", Color = Color3.fromRGB(58, 96, 185), OnClick = function()
		showToast("Rejoining...")
		pcall(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, localPlayer) end)
	end },
	{ Text = "UNLOAD HUB", Color = Color3.fromRGB(185, 52, 66), OnClick = function()
		if type(_G.TrollHugTowerV3_Unload) == "function" then _G.TrollHugTowerV3_Unload() end
	end },
})

--// UI Refresh & Input Bindings
refreshUI = function()
	for _, fn in ipairs(Updaters) do fn() end
	local t = getTargetPlayer()
	local _, myHRP = getCharParts(localPlayer.Character)
	if t then
		local _, tHRP = getCharParts(t.Character)
		local d = if myHRP and tHRP then string.format(" (%.0fm)", (myHRP.Position - tHRP.Position).Magnitude) else ""
		targetBanner.Text = "TARGET: " .. t.DisplayName .. d
	else
		targetBanner.Text = "TARGET: NONE"
	end
	attachBtns[1].Text = if State.AttachActive then "HUG CLING: ON" else "HUG CLING: OFF"
	attachBtns[1].BackgroundColor3 = if State.AttachActive then Color3.fromRGB(215, 62, 76) else Color3.fromRGB(0, 165, 130)
	attachBtns[2].Text = "MODE: " .. string.upper(HUG_MODES[State.HugModeIndex])
end

trackConn(minBtn.Activated:Connect(function()
	State.Minimized = not State.Minimized
	tabBar.Visible, contentHolder.Visible = not State.Minimized, not State.Minimized
	mainFrame.Size = if State.Minimized then UDim2.fromOffset(338, 34) else UDim2.fromOffset(338, 326)
	minBtn.Text = if State.Minimized then "+" else "–"
end))

trackConn(closeBtn.Activated:Connect(function()
	if type(_G.TrollHugTowerV3_Unload) == "function" then _G.TrollHugTowerV3_Unload() end
end))

trackConn(UserInputService.InputBegan:Connect(function(inp, gp)
	if gp then return end
	if inp.KeyCode == Enum.KeyCode.RightShift or inp.KeyCode == Enum.KeyCode.K then
		State.MenuOpen = not State.MenuOpen
		mainFrame.Visible = State.MenuOpen
	elseif inp.KeyCode == Enum.KeyCode.T then
		State.HugModeIndex = (State.HugModeIndex % #HUG_MODES) + 1
		refreshUI()
	end
end))

trackConn(UserInputService.JumpRequest:Connect(function()
	if State.InfJump then
		local hum = State.CharCache.Humanoid
		if hum and hum.Health > 0 then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
	end
end))

trackConn(localPlayer.Idled:Connect(function()
	if State.AntiAFK then
		pcall(function() VirtualUser:CaptureController(); VirtualUser:ClickButton2(Vector2.zero) end)
	end
end))

trackConn(Workspace.DescendantAdded:Connect(function(d)
	if State.InstantPrompts and d:IsA("ProximityPrompt") then
		applyInstantPrompt(d)
	elseif State.AntiLava and d:IsA("BasePart") then
		local n = d.Name:lower()
		if n:find("lava") or n:find("kill") or n:find("acid") or n:find("death") or n:find("hazard") then
			State.SavedHazards[d] = d.CanTouch
			d.CanTouch = false
		end
	end
end))

local function onCharacterAdded(char)
	task.defer(function()
		char:WaitForChild("HumanoidRootPart", 5)
		char:WaitForChild("Humanoid", 5)
		if State.Unloaded then return end
		rebuildCharCache(char)
		State.AttachActive, State.SavedMotors = false, {}
		if State.Fly then setupFlyObjects() end
		if State.AirFreeze and State.CharCache.HRP then State.CharCache.HRP.Anchored = true end
	end)
end
if localPlayer.Character then onCharacterAdded(localPlayer.Character) end
trackConn(localPlayer.CharacterAdded:Connect(onCharacterAdded))

--// Main Simulation Loops (Context7 Verified: PreSimulation & PostSimulation)
trackConn(RunService.PreSimulation:Connect(function(dt)
	if State.Unloaded then return end
	local hum, hrp = State.CharCache.Humanoid, State.CharCache.HRP
	if not hum or not hrp or not hrp.Parent or hum.Health <= 0 then return end

	if State.WalkSpeedLock then hum.WalkSpeed = State.WalkSpeed end
	if State.JumpPowerLock then
		if hum.UseJumpPower then hum.JumpPower = State.JumpPower
		else hum.JumpHeight = (State.JumpPower * State.JumpPower) / (2 * math.max(Workspace.Gravity, 1)) end
	end

	if State.NoClip then
		for _, p in ipairs(State.CharCache.BodyParts) do
			if p and p.Parent then
				if State.SavedNoClip[p] == nil then State.SavedNoClip[p] = p.CanCollide end
				p.CanCollide = false
			end
		end
	end

	if State.AttachActive then
		local animator = State.CharCache.Animator
		local throttled = if animator then animator.EvaluationThrottled else false
		if not throttled then
			for _, m in ipairs(State.CharCache.ArmMotors) do
				if m and m.Parent then m.Transform = CFrame.new() end
			end
		end
		local t = getTargetPlayer()
		local tHum, tHRP = getCharParts(t and t.Character)
		if tHum and tHRP and tHum.Health > 0 then
			local mode = HUG_MODES[State.HugModeIndex]
			hrp.AssemblyLinearVelocity, hrp.AssemblyAngularVelocity = Vector3.zero, Vector3.zero
			if mode == "Orbit" then
				State.OrbitAngle += State.OrbitSpeed * dt
				hrp.CFrame = tHRP.CFrame * CFrame.Angles(0, State.OrbitAngle, 0) * CFrame.new(0, 0, -State.OrbitRadius) * CFrame.Angles(0, math.pi, 0)
			else
				hrp.CFrame = tHRP.CFrame * HUG_OFFSETS[mode]
			end
		else
			toggleAttach(false)
		end
	end

	if State.Fly and State.FlyObjects and not State.AttachActive and not State.FlingBusy then
		local lv, ao, cam = State.FlyObjects[2], State.FlyObjects[3], getCamera()
		if lv and lv.Parent and ao and ao.Parent and cam then
			local mv = hum.MoveDirection
			local lookXZ = Vector3.new(cam.CFrame.LookVector.X, 0, cam.CFrame.LookVector.Z)
			local lookU = if lookXZ.Magnitude > 0.01 then lookXZ.Unit else Vector3.new(0, 0, -1)
			local rightXZ = Vector3.new(cam.CFrame.RightVector.X, 0, cam.CFrame.RightVector.Z)
			local rightU = if rightXZ.Magnitude > 0.01 then rightXZ.Unit else Vector3.new(1, 0, 0)
			local flyDir = (cam.CFrame.LookVector * mv:Dot(lookU)) + (cam.CFrame.RightVector * mv:Dot(rightU))
			local vert = 0
			if UserInputService:IsKeyDown(Enum.KeyCode.Space) or State.FlyUpHeld then vert += 1 end
			if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) or UserInputService:IsKeyDown(Enum.KeyCode.C) or State.FlyDownHeld then vert -= 1 end
			flyDir += Vector3.new(0, vert, 0)
			lv.VectorVelocity = if flyDir.Magnitude > 0.01 then flyDir.Unit * State.FlySpeed else Vector3.zero
			ao.CFrame = CFrame.lookAt(Vector3.zero, lookU)
		end
	end

	if State.CharSpin and not State.AttachActive and not State.FlingBusy then
		hrp.CFrame = hrp.CFrame * CFrame.Angles(0, State.SpinSpeed * dt, 0)
	end

	if State.WalkFling and not State.FlingBusy then
		State.RealVelocityBeforeFling = hrp.AssemblyLinearVelocity
		hrp.AssemblyLinearVelocity = State.RealVelocityBeforeFling * 10 + Vector3.new(0, 8000, 0)
		hrp.AssemblyAngularVelocity = Vector3.new(0, 4500, 0)
	else
		State.RealVelocityBeforeFling = nil
	end
end))

trackConn(RunService.PostSimulation:Connect(function()
	if State.Unloaded then return end
	local now, hum, hrp = os.clock(), State.CharCache.Humanoid, State.CharCache.HRP
	if not hum or not hrp or not hrp.Parent then return end

	if State.RealVelocityBeforeFling then
		hrp.AssemblyLinearVelocity = State.RealVelocityBeforeFling
		hrp.AssemblyAngularVelocity = Vector3.zero
		State.RealVelocityBeforeFling = nil
	end

	if hum.Health > 0 and not State.AttachActive and not State.FlingBusy then
		if hum.FloorMaterial ~= Enum.Material.Air and hrp.AssemblyLinearVelocity.Y > -20 then
			if (now - State.LastSafeSample) >= 0.15 then
				State.LastSafeSample, State.LastSafeCFrame = now, hrp.CFrame
			end
		elseif State.AutoVoidSave and not State.Fly and State.LastSafeCFrame and (now - State.LastVoidSave) >= 1.2 then
			local voidY = Workspace.FallenPartsDestroyHeight + 35
			local fastDrop = (hrp.Position.Y < State.LastSafeCFrame.Position.Y - 32) and (hrp.AssemblyLinearVelocity.Y < -55)
			if hrp.Position.Y <= voidY or fastDrop then
				State.LastVoidSave = now
				hrp.AssemblyLinearVelocity, hrp.AssemblyAngularVelocity = Vector3.zero, Vector3.zero
				hrp.CFrame = State.LastSafeCFrame + Vector3.new(0, 3, 0)
				showToast("Void Saved!", Color3.fromRGB(0, 235, 175))
			end
		end
	end

	if State.AutoHugAura and (now - State.LastAuraTick) >= 0.18 and hum.Health > 0 then
		State.LastAuraTick = now
		for _, plr in ipairs(Players:GetPlayers()) do
			if plr ~= localPlayer and plr.Character then
				local tHum, tHRP = getCharParts(plr.Character)
				if tHum and tHRP and tHum.Health > 0 and (hrp.Position - tHRP.Position).Magnitude <= 22 then
					for _, d in ipairs(plr.Character:GetDescendants()) do
						if d:IsA("ProximityPrompt") and d.Enabled then firePrompt(d) end
					end
				end
			end
		end
		local char = localPlayer.Character
		local tool = if char then char:FindFirstChildOfClass("Tool") else nil
		if not tool then
			local bp = localPlayer:FindFirstChildOfClass("Backpack")
			if bp then
				for _, item in ipairs(bp:GetChildren()) do
					if item:IsA("Tool") then
						local tn = item.Name:lower()
						if tn:find("hug") or tn:find("grab") or tn:find("carry") then
							hum:EquipTool(item); tool = item; break
						end
					end
				end
			end
		end
		if tool then
			local tn = tool.Name:lower()
			if tn:find("hug") or tn:find("grab") or tn:find("carry") or tn:find("slap") or tn:find("glove") or tn:find("troll") or tn:find("push") then
				pcall(function() tool:Activate() end)
			end
		end
	end

	if State.AutoEscape and (now - State.LastEscapeTick) >= 0.25 and hum.Health > 0 then
		local trapped = hum.PlatformStand or hum.Sit
		if not trapped and localPlayer.Character then
			for _, d in ipairs(localPlayer.Character:GetDescendants()) do
				if d:IsA("Weld") or d:IsA("WeldConstraint") then
					local p0, p1 = d.Part0, d.Part1
					local other = if p0 and not p0:IsDescendantOf(localPlayer.Character) then p0 elseif p1 and not p1:IsDescendantOf(localPlayer.Character) then p1 else nil
					if other and Players:GetPlayerFromCharacter(other.Parent) then trapped = true; break end
				end
			end
		end
		if not trapped then
			for _, plr in ipairs(Players:GetPlayers()) do
				if plr ~= localPlayer and plr.Character then
					local _, tHRP = getCharParts(plr.Character)
					if tHRP and (hrp.Position - tHRP.Position).Magnitude <= 12 then
						for _, d in ipairs(plr.Character:GetDescendants()) do
							if d:IsA("Weld") or d:IsA("WeldConstraint") then
								if (d.Part0 and d.Part0:IsDescendantOf(localPlayer.Character)) or (d.Part1 and d.Part1:IsDescendantOf(localPlayer.Character)) then
									trapped = true; break
								end
							end
						end
					end
				end
				if trapped then break end
			end
		end
		if trapped then
			State.LastEscapeTick = now
			hum.PlatformStand, hum.Sit = false, false
			hum:ChangeState(Enum.HumanoidStateType.Jumping)
			hrp.AssemblyLinearVelocity = Vector3.new(0, 48, 0)
			for _, d in ipairs(Workspace:GetDescendants()) do
				if d:IsA("ProximityPrompt") and d.Enabled then
					local act = (d.ActionText .. " " .. d.Name):lower()
					if act:find("escape") or act:find("break") or act:find("free") then firePrompt(d) end
				end
			end
			if type(firesignal) == "function" then
				local pgui = localPlayer:FindFirstChildOfClass("PlayerGui")
				if pgui then
					for _, g in ipairs(pgui:GetDescendants()) do
						if g:IsA("TextButton") and g.Visible then
							local txt = (g.Text .. " " .. g.Name):lower()
							if txt:find("escape") or txt:find("break") or txt:find("free") or txt:find("struggle") then
								pcall(firesignal, g.Activated); pcall(firesignal, g.MouseButton1Click)
							end
						end
					end
				end
			end
		end
	end

	if (now - State.LastESPUpdate) >= 0.15 then
		State.LastESPUpdate = now
		if State.PlayerESP then updateESP(espFolder) end
		refreshUI()
	end
end))

task.defer(function()
	if not State.Unloaded then
		scanTower(); refreshScannerLabel(); refreshUI()
		showToast("Troll Hug Tower v3.0 Loaded!", Color3.fromRGB(0, 235, 175))
	end
end)

_G.TrollHugTowerV3_Unload = function()
	if State.Unloaded then return end
	State.Unloaded, State.AutoWin, State.FlingAll, State.WalkFling, State.Fly = true, false, false, false, false
	toggleAttach(false); destroyFlyObjects(); restoreNoClip(); setInstantPrompts(false); setXRay(false); setFullbright(false); setAntiLava(false); clearESP()
	local cam = getCamera()
	if cam then
		if State.OriginalFOV then cam.FieldOfView = State.OriginalFOV end
		local hum = getCharParts(localPlayer.Character)
		if hum then cam.CameraSubject = hum end
	end
	local hum, hrp = getCharParts(localPlayer.Character)
	if hum then
		hum.WalkSpeed = 16
		if hum.UseJumpPower then hum.JumpPower = 50 else hum.JumpHeight = 7.2 end
		hum.AutoRotate, hum.PlatformStand = true, false
	end
	if hrp then hrp.Anchored, hrp.AssemblyLinearVelocity, hrp.AssemblyAngularVelocity = false, Vector3.zero, Vector3.zero end
	for _, c in ipairs(State.Connections) do pcall(function() c:Disconnect() end) end
	State.Connections = {}
	if screenGui and screenGui.Parent then screenGui:Destroy() end
	_G.TrollHugTowerV3_Unload = nil
end
