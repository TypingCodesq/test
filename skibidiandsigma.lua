local sharedEnv: any = _G
if type(getgenv) == "function" then
	local ok, environment = pcall(getgenv)
	if ok and type(environment) == "table" then
		sharedEnv = environment
	end
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")
local UserInputService = game:GetService("UserInputService")
local VirtualInputManager = game:GetService("VirtualInputManager")
local TweenService = game:GetService("TweenService")
local TeleportService = game:GetService("TeleportService")
local HttpService = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:FindFirstChild("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui", 10)
local Mouse = LocalPlayer:GetMouse()

local PingStat: any = nil
local NetworkPingStat: any = nil
pcall(function()
	local statsService: any = Stats
	PingStat = statsService.PerformanceStats.Ping
end)
pcall(function()
	local statsService: any = Stats
	NetworkPingStat = statsService.Network.ServerStatsItem["Data Ping"]
end)

do
	local previousUnload = sharedEnv.sigmaandskibidi_unload
	if type(previousUnload) == "function" then
		pcall(previousUnload)
	end
	local previousAuto = sharedEnv.M1AutoBlock
	if type(previousAuto) == "table" and type(previousAuto.stop) == "function" then
		pcall(previousAuto.stop)
	end
	local previousSession = sharedEnv.M1AutoBlockSession
	if type(previousSession) == "table" and type(previousSession.stop) == "function" then
		pcall(previousSession.stop)
	end
	sharedEnv.sigmaandskibidi_unload = nil
end

if PlayerGui then
	for _, guiName in ipairs({"SigmaAndSkibidiGui", "SigmaAndShibiGui", "SkibidiAndSigmaGui"}) do
		local stale = PlayerGui:FindFirstChild(guiName)
		if stale then
			stale:Destroy()
		end
	end
end

local NETWORK_FLAGS: any = {
	{name = "S2PhysicsSenderRate", value = "2147483647"},
	{name = "DataSenderRate", value = "240"},
	{name = "PhysicsSenderMaxBandwidthBps", value = "2147483647"},
}

for _, flag in ipairs(NETWORK_FLAGS) do
	local readOk, current = pcall(function()
		return getfflag(flag.name)
	end)
	flag.default = readOk and current ~= nil and tostring(current) or nil
end

local flagsApplied = false

local function applyNetworkFlags()
	if flagsApplied then
		return
	end
	flagsApplied = true
	for _, flag in ipairs(NETWORK_FLAGS) do
		pcall(function()
			setfflag(flag.name, flag.value)
		end)
	end
end

local function restoreNetworkFlags()
	if not flagsApplied then
		return
	end
	flagsApplied = false
	for _, flag in ipairs(NETWORK_FLAGS) do
		if flag.default then
			pcall(function()
				setfflag(flag.name, flag.default)
			end)
		end
	end
end

applyNetworkFlags()

local lastPing = 0

local function readPingStat(stat: any): any
	if not stat then
		return nil
	end
	local ok, value = pcall(function()
		return stat:GetValue()
	end)
	if ok and type(value) == "number" and value == value then
		return value
	end
	return nil
end

local function pingMilliseconds()
	local value = readPingStat(PingStat)
	if value == nil or value <= 0 then
		local fallback = readPingStat(NetworkPingStat)
		if fallback ~= nil and (value == nil or fallback > 0) then
			value = fallback
		end
	end
	if value ~= nil then
		lastPing = value
	end
	return lastPing
end

pingMilliseconds()

local CONFIG = {
	Mode = "Silent",
	FacingCheck = true,
	MaxDistance = 30,
	MinForwardDot = 0.15,
	CounterM1Delay = 0.46,
	CounterM1Jitter = 0.08,
	M1HoldTime = 0.12,
	CounterM1MinInterval = 0.55,
	CounterReactDebounce = 0.12,
	CounterM1Flight = 0.26,
	StarterM1Count = 3,
	StarterM1Left = 0,
	StarterRange = 14,
	GuyStunDuration = 1.15,
	GuyStunGrace = 1.5,
	AutoBlock = {
		Range = 16,
		NoticeRange = 26,
		Vertical = 9,
		MaxTurnRate = 7.2,
		TurnResponse = 10,
		TurnAccel = 16,
		UrgentBoost = 1.22,
		LeadMin = 0.05,
		LeadMax = 0.16,
		Hold = 0.40,
	},
	Reach = {
		forward = 6.0,
		side = 2.25,
		back = 1.25,
		closeSnapExtra = 4.0,
		closeSnapAngle = 148,
		lag = 0.1,
		holdPadding = 0.1,
		openPadding = 0.08,
		margin = 0.4,
	},
}

if sharedEnv.sigmaandskibidi_mode == "Camera" then
	CONFIG.Mode = "Camera"
end

sharedEnv.sigmaandskibidi_config = CONFIG

local REACH = CONFIG.Reach

local autoBlockEnabled = false

local function flat(vector: any)
	return Vector3.new(vector.X, 0, vector.Z)
end

local function rootOf(character: any): any
	if not character then
		return nil
	end
	return character:FindFirstChild("HumanoidRootPart")
end

local function humanoidOf(character: any): any
	if not character then
		return nil
	end
	return character:FindFirstChildOfClass("Humanoid")
end

local function isAlive(character: any)
	if not character or not character.Parent then
		return false
	end
	local humanoid = humanoidOf(character)
	return humanoid ~= nil and humanoid.Health > 0
end

local function collectCharacters(): any
	local list: any = {}
	local seen: any = {}
	local function addCharacter(character: any)
		if not character or seen[character] then
			return
		end
		if character == LocalPlayer.Character then
			return
		end
		if not character.Parent or not character:IsA("Model") then
			return
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then
			return
		end
		if not character:FindFirstChild("HumanoidRootPart") then
			return
		end
		seen[character] = true
		table.insert(list, character)
	end
	for _, player in ipairs(Players:GetPlayers()) do
		addCharacter(player.Character)
	end
	for _, child in ipairs(workspace:GetChildren()) do
		if child:IsA("Model") then
			addCharacter(child)
		elseif child:IsA("Folder") then
			for _, nested in ipairs(child:GetChildren()) do
				if nested:IsA("Model") then
					addCharacter(nested)
				end
			end
		end
	end
	return list
end

local function pressMouse()
	if type(mouse1press) == "function" then
		local nativeOk = pcall(mouse1press)
		if nativeOk then
			return true
		end
	end
	local ok = pcall(function()
		VirtualInputManager:SendMouseButtonEvent(0, 0, 0, true, game, 0)
	end)
	return ok
end

local function releaseMouse()
	if type(mouse1release) == "function" then
		local nativeOk = pcall(mouse1release)
		if nativeOk then
			return true
		end
	end
	local ok = pcall(function()
		VirtualInputManager:SendMouseButtonEvent(0, 0, 0, false, game, 0)
	end)
	return ok
end

local MOTION_WINDOW = 0.12
local MOTION_KEEP = 0.4
local MOTION_INTERVAL = 1 / 30
local MIN_SPAN = 0.03
local MAX_TURN_RATE = 8
local MAX_TURN = 1.5

local motion: any = {}
local dashAt: any = {}
local decisions: any = {}
local watchedCharacters: any = {}
local lastMotionSample = 0
local threats: any = {active = false}

local function frameYaw(frame: any)
	local look = frame.LookVector
	return math.atan2(-look.X, -look.Z)
end

local function wrapAngle(angle: any)
	return (angle + math.pi) % (2 * math.pi) - math.pi
end

local function trackMotion()
	if threats.active ~= true then
		return
	end
	local now = os.clock()
	if now - lastMotionSample < MOTION_INTERVAL then
		return
	end
	lastMotionSample = now
	for model in pairs(watchedCharacters) do
		local root = rootOf(model)
		if root and isAlive(model) then
			local history = motion[model]
			if not history then
				history = {}
				motion[model] = history
			end
			table.insert(history, {t = now, position = root.Position, yaw = frameYaw(root.CFrame)})
			while history[1] and now - history[1].t > MOTION_KEEP do
				table.remove(history, 1)
			end
		end
	end
end

local function estimateMotion(model: any, now: any)
	local history = motion[model]
	local newest: any = history and history[#history]
	if not newest then
		return Vector3.zero, 0
	end
	local oldest: any = nil
	for _, sample in ipairs(history) do
		if now - sample.t <= MOTION_WINDOW then
			oldest = sample
			break
		end
	end
	local span = oldest and newest.t - oldest.t or 0
	if span < MIN_SPAN then
		return Vector3.zero, 0
	end
	local velocity = flat(newest.position - oldest.position) / span
	local turn = wrapAngle(newest.yaw - oldest.yaw) / span
	return velocity, math.clamp(turn, -MAX_TURN_RATE, MAX_TURN_RATE)
end

local function fasterOf(measured: any, reported: any)
	if reported.Magnitude > measured.Magnitude then
		return reported
	end
	return measured
end

local function predictFrame(root: any, velocity: any, turn: any, horizon: any)
	local angle = math.clamp(turn * horizon, -MAX_TURN, MAX_TURN)
	return CFrame.new(root.Position + velocity * horizon) * CFrame.Angles(0, angle, 0) * root.CFrame.Rotation
end

local function hitId(value: any)
	if value == nil then
		return ""
	end
	return string.sub(tostring(value), 1, 13)
end

local STUN_ATTRIBUTES = {"Stunned", "Ragdolled", "IsStunned", "Downed", "Knocked", "InStun"}
local STUN_CHILDREN = {"Ragdoll", "RagdollSim", "Stunned"}
local STUN_STATES = {
	[Enum.HumanoidStateType.Ragdoll] = true,
	[Enum.HumanoidStateType.PlatformStanding] = true,
	[Enum.HumanoidStateType.FallingDown] = true,
	[Enum.HumanoidStateType.GettingUp] = true,
}

local function isCharacterStunned(character: any)
	if not character then
		return false
	end
	for _, name in ipairs(STUN_ATTRIBUTES) do
		local value = character:GetAttribute(name)
		if value == true or value == 1 then
			return true
		end
	end
	for _, name in ipairs(STUN_CHILDREN) do
		if character:FindFirstChild(name) then
			return true
		end
	end
	local humanoid = humanoidOf(character)
	if humanoid then
		if humanoid.PlatformStand then
			return true
		end
		local ok, state = pcall(humanoid.GetState, humanoid)
		if ok and STUN_STATES[state] then
			return true
		end
	end
	return false
end

local moveData: any = {
	windupJitter = 0.017,
	uppercut = {animation = "rbxassetid://10503381238", length = 1.000, windup = 0.350},
	dashAssist = {window = 0.6, close = 28},
	closeSnap = {extra = 6, angle = 135},
	boxes = {
		forward = 7.5,
		side = 4.42,
		characters = {
			Bald = {back = 1.48},
			Hunter = {back = 1.46},
			Cyborg = {back = 1.18, forwardByNumber = {[4] = 15.0}},
			Ninja = {back = 2.01},
			Batter = {back = 2.5},
			Esper = {back = 1.5},
			Blade = {back = 1.46},
			Purple = {back = 1.79},
			Zombie = {
				Axe = {back = 1.48},
				Deagles = {back = 1.75, forwardByNumber = {[4] = 11.84}},
			},
			KJ = {back = 1.5},
			Tech = {back = 1.54},
		},
	},
	sameMovesAs = {Monster = "Hunter"},
	characters = {
		Bald = {
			{animation = "rbxassetid://10469493270", length = 0.433, windup = 0.183},
			{animation = "rbxassetid://10469630950", length = 0.413, windup = 0.150},
			{animation = "rbxassetid://10469639222", length = 0.493, windup = 0.233},
			{animation = "rbxassetid://10469643643", length = 0.433, windup = 0.183},
		},
		Hunter = {
			{animation = "rbxassetid://13532562418", length = 0.533, windup = 0.182},
			{animation = "rbxassetid://13532600125", length = 0.456, windup = 0.166},
			{animation = "rbxassetid://13532604085", length = 0.678, windup = 0.216},
			{animation = "rbxassetid://13294471966", length = 0.911, windup = 0.280},
		},
		Cyborg = {
			{animation = "rbxassetid://13491635433", length = 0.456, windup = 0.184},
			{animation = "rbxassetid://13296577783", length = 0.556, windup = 0.250},
			{animation = "rbxassetid://13295919399", length = 0.678, windup = 0.267},
			{animation = "rbxassetid://13295936866", length = 0.944, windup = 0.297},
		},
		Ninja = {
			{animation = "rbxassetid://13370310513", length = 0.475, windup = 0.234},
			{animation = "rbxassetid://13390230973", length = 0.570, windup = 0.184},
			{animation = "rbxassetid://13378751717", length = 0.545, windup = 0.233},
			{animation = "rbxassetid://13378708199", length = 0.377, windup = 0.200},
		},
		Batter = {
			{animation = "rbxassetid://14004222985", length = 0.400, windup = 0.217},
			{animation = "rbxassetid://13997092940", length = 0.520, windup = 0.300},
			{animation = "rbxassetid://14001963401", length = 0.853, windup = 0.317},
			{animation = "rbxassetid://14136436157", length = 0.640, windup = 0.367},
		},
		Esper = {
			{animation = "rbxassetid://16515503507", length = 0.500, windup = 0.150},
			{animation = "rbxassetid://16515520431", length = 0.500, windup = 0.150},
			{animation = "rbxassetid://16515448089", length = 0.567, windup = 0.233},
			{animation = "rbxassetid://16552234590", length = 0.567, windup = 0.183},
		},
		Blade = {
			{animation = "rbxassetid://15259161390", length = 0.573, windup = 0.234},
			{animation = "rbxassetid://15240216931", length = 0.590, windup = 0.183},
			{animation = "rbxassetid://15240176873", length = 0.627, windup = 0.283},
			{animation = "rbxassetid://15162694192", length = 0.680, windup = 0.233},
		},
		Purple = {
			{animation = "rbxassetid://17889458563", length = 0.467, windup = 0.183},
			{animation = "rbxassetid://17889461810", length = 0.433, windup = 0.150},
			{animation = "rbxassetid://17889471098", length = 0.667, windup = 0.217},
			{animation = "rbxassetid://17889290569", length = 0.417, windup = 0.183},
		},
		Zombie = {
			{weapon = "Axe", animation = "rbxassetid://125361499827663", length = 0.483, windup = 0.200},
			{weapon = "Axe", animation = "rbxassetid://105701432344953", length = 0.517, windup = 0.200},
			{weapon = "Axe", animation = "rbxassetid://104293439261333", length = 0.567, windup = 0.233},
			{weapon = "Axe", animation = "rbxassetid://114460992057353", length = 0.883, windup = 0.283},
			{weapon = "Deagles", animation = "rbxassetid://111644455066361", length = 0.667, windup = 0.216},
			{weapon = "Deagles", animation = "rbxassetid://112778933066374", length = 0.533, windup = 0.200},
			{weapon = "Deagles", animation = "rbxassetid://80488470577181", length = 0.633, windup = 0.250},
			{weapon = "Deagles", animation = "rbxassetid://117726521294150", length = 0.900, windup = 0.283},
		},
		KJ = {
			{animation = "rbxassetid://17325510002", length = 0.433, windup = 0.133},
			{animation = "rbxassetid://17325513870", length = 0.467, windup = 0.133},
			{animation = "rbxassetid://17325522388", length = 0.444, windup = 0.099},
			{animation = "rbxassetid://17325537719", length = 0.689, windup = 0.167},
		},
		Tech = {
			{animation = "rbxassetid://123005629431309", length = 0.433, windup = 0.183},
			{animation = "rbxassetid://100059874351664", length = 0.417, windup = 0.150},
			{animation = "rbxassetid://104895379416342", length = 0.500, windup = 0.217},
			{animation = "rbxassetid://134775406437626", length = 0.500, windup = 0.233},
		},
	},
}

local moves: any = {}
local byAnimation: any = {}

local function addMove(move: any)
	byAnimation[move.animation] = move
	table.insert(moves, move)
end

local function extendBox(baseForward: any, baseBack: any, baseSide: any): any
	return {
		forward = baseForward + REACH.forward,
		back = (baseBack or 0) + REACH.back,
		side = baseSide + REACH.side,
	}
end

local function boxFor(character: any, weapon: any, number: any): any
	local entry: any = moveData.boxes.characters[character]
	if weapon and entry[weapon] then
		entry = entry[weapon]
	end
	local forward = moveData.boxes.forward
	if entry.forwardByNumber and entry.forwardByNumber[number] then
		forward = entry.forwardByNumber[number]
	end
	return extendBox(forward, entry.back, moveData.boxes.side)
end

for character, entries in pairs(moveData.characters) do
	local counts: any = {}
	for _, entry in ipairs(entries) do
		local weapon = entry.weapon or ""
		counts[weapon] = (counts[weapon] or 0) + 1
		addMove({
			kind = "m1",
			character = character,
			weapon = entry.weapon,
			number = counts[weapon],
			animation = entry.animation,
			windup = entry.windup,
			box = boxFor(character, entry.weapon, counts[weapon]),
		})
	end
end

local function widestBack(): any
	local widest: any = 0
	for _, entry in pairs(moveData.boxes.characters) do
		local directBack: any = entry.back
		if type(directBack) == "number" then
			widest = math.max(widest, directBack)
		else
			for _, weaponEntry in pairs(entry) do
				if type(weaponEntry) == "table" then
					local weaponBack: any = weaponEntry.back
					if type(weaponBack) == "number" then
						widest = math.max(widest, weaponBack)
					end
				end
			end
		end
	end
	return widest
end

addMove({
	kind = "m1",
	character = "any",
	number = 4,
	animation = moveData.uppercut.animation,
	windup = moveData.uppercut.windup,
	box = extendBox(moveData.boxes.forward, widestBack(), moveData.boxes.side),
})

local function findMove(animation: any): any
	return byAnimation[animation]
end

local HITBOX_PREFIX = "Hitbox_"
local FORWARD_DASH_ATTRIBUTE = "JustForwardDashed"
local threatConnections: any = {}
local pendingThreats: any = {}
local threatHandlers: any = nil

local function connectThreat(signal: any, callback: any)
	if not threatHandlers then
		return
	end
	local connection: any = signal:Connect(callback)
	table.insert(threatConnections, connection)
end

local function isDashAttribute(name: any)
	if name == FORWARD_DASH_ATTRIBUTE then
		return true
	end
	return string.find(string.lower(tostring(name)), "dash", 1, true) ~= nil
end

local function insideBox(frame: any, position: any, box: any)
	local offset = frame:PointToObjectSpace(position)
	local forward = -offset.Z
	return forward >= -box.back and forward <= box.forward + REACH.margin and math.abs(offset.X) <= box.side + REACH.margin / 2
end

local function inReachBox(character: any, frame: any, shift: any, box: any)
	local found = false
	for _, part in ipairs(character:GetChildren()) do
		if part:IsA("BasePart") and string.sub(part.Name, 1, #HITBOX_PREFIX) == HITBOX_PREFIX then
			found = true
			if insideBox(frame, part.Position + shift, box) then
				return true
			end
		end
	end
	local root = rootOf(character)
	return not found and root ~= nil and insideBox(frame, root.Position + shift, box)
end

local function reaches(character: any, frame: any, shift: any, box: any)
	local root = rootOf(character)
	if not root then
		return false
	end
	if CONFIG.FacingCheck ~= false then
		return inReachBox(character, frame, shift, box)
	end
	return flat(root.Position + shift - frame.Position).Magnitude <= box.forward + REACH.margin
end

local function facesToward(frame: any, from: any, target: any, limit: any)
	local look = flat(frame.LookVector)
	local offset = flat(target - from)
	if offset.Magnitude < 0.1 or look.Magnitude < 0.1 then
		return true
	end
	return look.Unit:Dot(offset.Unit) >= math.cos(limit)
end

local function inCloseSnap(mine: any, theirs: any, box: any)
	local offset = flat(mine.Position - theirs.Position)
	local snapLimit = box.forward + moveData.closeSnap.extra + REACH.closeSnapExtra + REACH.margin
	if offset.Magnitude > snapLimit then
		return false
	end
	local snapAngle = REACH.closeSnapAngle or moveData.closeSnap.angle
	return facesToward(theirs.CFrame, theirs.Position, mine.Position, math.rad(snapAngle))
end

local function resolve(threat: any)
	local now = os.clock()
	local mine = rootOf(LocalPlayer.Character)
	local theirs = rootOf(threat.character)
	if mine and theirs and isAlive(threat.character) then
		local horizon = math.max(threat.hitAt - now, 0) + REACH.lag
		local velocity, turn = estimateMotion(threat.character, now)
		velocity = fasterOf(velocity, flat(theirs.AssemblyLinearVelocity))
		local shift = flat(mine.AssemblyLinearVelocity) * horizon
		local dashed = dashAt[threat.character]
		local box = threat.move.box
		local inside: any = nil
		if dashed and now - dashed <= moveData.dashAssist.window then
			inside = flat(mine.Position - theirs.Position).Magnitude <= box.forward + moveData.dashAssist.close + REACH.margin
		else
			inside = reaches(LocalPlayer.Character, theirs.CFrame, Vector3.zero, box)
				or reaches(LocalPlayer.Character, predictFrame(theirs, velocity, 0, horizon), shift, box)
				or reaches(LocalPlayer.Character, predictFrame(theirs, velocity, turn, horizon), shift, box)
				or (CONFIG.FacingCheck ~= false and inCloseSnap(mine, theirs, box))
		end
		decisions[threat.character] = {
			t = now,
			inside = inside and true or false,
			distance = flat(mine.Position - theirs.Position).Magnitude,
			speed = velocity.Magnitude,
			turn = turn,
			horizon = horizon,
		}
		if inside and threatHandlers then
			if threatHandlers.onThreat(threat.character, threat.move, threat.hitAt, threat.endsAt, threat.track) then
				return true
			end
		end
	end
	return now >= threat.expires
end

local function openDecision(character: any, move: any, track: any)
	if threats.active ~= true then
		return
	end
	local now = os.clock()
	local speed = track.Speed
	local playing = speed > 0 and track.Length / speed or track.Length
	local windup = move.windup
	local jitter = moveData.windupJitter
	if jitter and jitter > 0 and windup > jitter then
		windup = windup - jitter * 0.5
	end
	local threat = {
		character = character,
		move = move,
		hitAt = now + windup,
		endsAt = now + math.max(playing, windup + REACH.holdPadding),
		track = track,
		expires = now + math.max(windup - pingMilliseconds() / 1000 - REACH.openPadding, 0),
	}
	if threatHandlers and threatHandlers.onThreatStart then
		threatHandlers.onThreatStart(character, move, threat.hitAt, threat.endsAt, track)
	end
	if not resolve(threat) then
		table.insert(pendingThreats, threat)
	end
end

local function resolvePending()
	if threats.active ~= true then
		return
	end
	for index = #pendingThreats, 1, -1 do
		local threat = pendingThreats[index]
		if resolve(threat) then
			table.remove(pendingThreats, index)
		end
	end
end

local function unwatchCharacter(character: any)
	watchedCharacters[character] = nil
	motion[character] = nil
	dashAt[character] = nil
	decisions[character] = nil
end

local function watchCharacter(character: any)
	if not character or character == LocalPlayer.Character or watchedCharacters[character] then
		return
	end
	if not character:IsA("Model") then
		return
	end
	watchedCharacters[character] = true
	connectThreat(character.AttributeChanged, function(name: any)
		if isDashAttribute(name) then
			dashAt[character] = os.clock()
		end
	end)
	connectThreat(character.Destroying, function()
		unwatchCharacter(character)
	end)
	connectThreat(character.AncestryChanged, function(_: any, parent: any)
		if parent == nil then
			unwatchCharacter(character)
		end
	end)
	task.spawn(function()
		local humanoid = character:FindFirstChildOfClass("Humanoid") or character:WaitForChild("Humanoid", 5)
		local animator = humanoid and (humanoid:FindFirstChildOfClass("Animator") or humanoid:WaitForChild("Animator", 5))
		if not animator or not character.Parent or not threatHandlers then
			return
		end
		connectThreat(animator.AnimationPlayed, function(track: any)
			if threats.active ~= true then
				return
			end
			if not track or not track.Animation then
				return
			end
			local animation = track.Animation.AnimationId
			local move = findMove(animation)
			if move then
				openDecision(character, move, track)
			end
		end)
	end)
end

function threats.start(callbacks: any)
	threatHandlers = callbacks
	for _, character in ipairs(collectCharacters()) do
		watchCharacter(character)
	end
	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= LocalPlayer then
			connectThreat(player.CharacterAdded, watchCharacter)
		end
	end
	connectThreat(Players.PlayerAdded, function(player: any)
		if player ~= LocalPlayer then
			if player.Character then
				watchCharacter(player.Character)
			end
			connectThreat(player.CharacterAdded, watchCharacter)
		end
	end)
	connectThreat(workspace.ChildAdded, function(child: any)
		if child:IsA("Model") and child:FindFirstChildOfClass("Humanoid") then
			watchCharacter(child)
		end
	end)
	connectThreat(workspace.DescendantAdded, function(child: any)
		if child:IsA("Model") then
			if child:FindFirstChildOfClass("Humanoid") then
				watchCharacter(child)
			end
		elseif child:IsA("Humanoid") then
			local parent = child.Parent
			if parent and parent:IsA("Model") then
				watchCharacter(parent)
			end
		end
	end)
	connectThreat(RunService.Heartbeat, trackMotion)
	connectThreat(RunService.Heartbeat, resolvePending)
end

function threats.setActive(value: any)
	local active = value == true
	if threats.active == active then
		return
	end
	threats.active = active
	lastMotionSample = 0
	table.clear(pendingThreats)
	table.clear(decisions)
	if not active then
		table.clear(motion)
	end
end

function threats.stop()
	threats.active = false
	threatHandlers = nil
	for _, connection in ipairs(threatConnections) do
		connection:Disconnect()
	end
	table.clear(threatConnections)
	table.clear(pendingThreats)
	table.clear(watchedCharacters)
	table.clear(motion)
	table.clear(dashAt)
	table.clear(decisions)
end

local BLOCK_KEY = Enum.KeyCode.F
local block = {}
local pressed = false
local pressAt = 0
local graceUntil = 0
local holdGeneration = 0
local GUARD_SOURCE = "guard"
local sources: any = {}
local PRESS_GRACE = 0.24
local RETRY_INTERVAL = 0.045
local MIN_HOLD = 0.14

local actionCheck: any = nil
do
	local module = ReplicatedStorage:FindFirstChild("ActionCheck")
	if module then
		local ok, loaded = pcall(function()
			local loader: any = require
			return loader(module)
		end)
		if ok and type(loaded) == "table" and type(loaded.Check) == "function" then
			actionCheck = loaded
		end
	end
end

local function communicate(): any
	local character = LocalPlayer.Character
	return character and character:FindFirstChild("Communicate")
end

local BLOCK_ACTIONS = {"Block"}

local function userHoldsBlock()
	local ok, down = pcall(UserInputService.IsKeyDown, UserInputService, BLOCK_KEY)
	if not ok or down ~= true then
		return false
	end
	local okFocus, focused = pcall(UserInputService.GetFocusedTextBox, UserInputService)
	return not (okFocus and focused ~= nil)
end

local function canAct(character: any)
	if not character then
		return false
	end
	if not actionCheck then
		return true
	end
	local ok, allowed = pcall(actionCheck.Check, actionCheck, character, BLOCK_ACTIONS)
	return not ok or (allowed ~= nil and allowed ~= false)
end

block.canBlock = canAct

local function press(remote: any)
	pcall(function()
		remote:FireServer({Tick = 1, Goal = "KeyPress", Key = BLOCK_KEY, MousePos = Mouse.Hit})
	end)
end

local function sendRelease()
	if userHoldsBlock() then
		return
	end
	local remote: any = communicate()
	if remote then
		pcall(function()
			remote:FireServer({Goal = "KeyRelease", Key = BLOCK_KEY, Tick = 1})
		end)
	end
end

local function refreshSources(now: any)
	local active = false
	for source, expiresAt in pairs(sources) do
		if expiresAt <= now then
			sources[source] = nil
		else
			active = true
		end
	end
	return active
end

local function dropHold()
	pressed = false
	pressAt = 0
	graceUntil = 0
	sendRelease()
end

function block.hold(seconds: any, source: any)
	local character = LocalPlayer.Character
	local remote = communicate()
	if not remote or not character then
		return false
	end
	local now = os.clock()
	local span = math.max(tonumber(seconds) or 0, MIN_HOLD)
	local key = source or "main"
	sources[key] = math.max(sources[key] or 0, now + span)
	if pressed then
		return true
	end
	pressed = true
	holdGeneration = holdGeneration + 1
	pressAt = 0
	graceUntil = 0
	if userHoldsBlock() then
		return true
	end
	if canAct(character) and not character:GetAttribute("Blocking") then
		press(remote)
		pressAt = now
		graceUntil = now + PRESS_GRACE
	end
	return true
end

function block.guard(seconds: any)
	return block.hold(seconds, GUARD_SOURCE)
end

function block.release(source: any)
	if source then
		sources[source] = nil
		if refreshSources(os.clock()) then
			return
		end
		if pressed then
			dropHold()
		end
		return
	end
	for key in pairs(sources) do
		if key ~= GUARD_SOURCE then
			sources[key] = nil
		end
	end
	if refreshSources(os.clock()) then
		return
	end
	if pressed then
		dropHold()
	end
end

function block.dropGuard()
	block.release(GUARD_SOURCE)
end

function block.cancel()
	block.release()
end

function block.generation()
	return holdGeneration
end

local blockConnection = RunService.Heartbeat:Connect(function()
	if not pressed then
		return
	end
	local now = os.clock()
	if not refreshSources(now) then
		dropHold()
		return
	end
	local character = LocalPlayer.Character
	local remote = communicate()
	if not remote or not character then
		return
	end
	if userHoldsBlock() then
		pressed = false
		pressAt = 0
		graceUntil = 0
		return
	end
	if character:GetAttribute("Blocking") then
		return
	end
	if pressAt == 0 then
		if canAct(character) then
			press(remote)
			pressAt = now
			graceUntil = now + PRESS_GRACE
		end
		return
	end
	if now <= graceUntil and now - pressAt >= RETRY_INTERVAL then
		press(remote)
		pressAt = now
	end
end)

function block.stop()
	blockConnection:Disconnect()
	table.clear(sources)
	if pressed then
		dropHold()
	end
end

local INTERRUPT_TOLERANCE = 0.08
local holds: any = {}

local function holdsRemain()
	local now = os.clock()
	for token, endsAt in pairs(holds) do
		if endsAt <= now then
			holds[token] = nil
		else
			return true
		end
	end
	return false
end

local function watchInterrupt(track: any, endsAt: any)
	if not track then
		return
	end
	local token = {}
	holds[token] = endsAt
	local generation = holdGeneration
	local startedAt = os.clock()
	local expected = track.Length / math.max(track.Speed, 0.01)
	track.Stopped:Once(function()
		holds[token] = nil
		if holdGeneration ~= generation then
			return
		end
		if os.clock() - startedAt < expected - INTERRUPT_TOLERANCE and not holdsRemain() then
			block.cancel()
		end
	end)
end

local rotation = {}
local ROTATE_BINDING = "SigmaAndSkibidiCameraRotate"
local ROTATE_TURN_RATE = 13
local ROTATE_DEADZONE = 0.35
local ROTATE_MIN_LEAD = 0.02
local ROTATE_MAX_LEAD = 0.35
local ROTATE_MAX_SHIFT_RATIO = 0.5

local rotateMode = CONFIG.Mode
local rotateTargets: any = {}
local rotateBound = false
local rotatePriority: any = nil
local rotateInput: any = nil
local rotateModule: any = nil
local rotateHookInput: any = nil
local rotateOriginalGetRotation: any = nil
local rotatePending = Vector2.zero
local rotateCameraLocking = false
local cameraHooked = false
local rotateLockedHumanoid: any = nil
local rotateLockedAutoRotate: any = nil
local shiftEngaged = false
local shiftSeenLocked = false
local shiftStopped = false
local rotateNextHookScan = 0

local function isCameraInput(object: any)
	return type(rawget(object, "getRotation")) == "function" and type(rawget(object, "getZoomDelta")) == "function"
end

local function isCameraModule(object: any)
	return rawget(object, "activeMouseLockController") ~= nil and rawget(object, "cameraTypeChangedConn") ~= nil
end

local function findCameraControllers(): (any, any)
	if type(getgc) ~= "function" then
		return nil, nil
	end
	local scanned, objects = pcall(function()
		return getgc(true)
	end)
	if not scanned or type(objects) ~= "table" then
		return nil, nil
	end
	local inputObject: any = nil
	local moduleObject: any = nil
	for _, object in ipairs(objects) do
		if type(object) == "table" then
			if not inputObject and isCameraInput(object) then
				inputObject = object
			elseif not moduleObject and isCameraModule(object) then
				moduleObject = object
			end
			if inputObject and moduleObject then
				break
			end
		end
	end
	return inputObject, moduleObject
end

local function cameraHook(...: any)
	local originalCall: any = rotateOriginalGetRotation
	local value: any = originalCall(...)
	if typeof(value) ~= "Vector2" then
		return value
	end
	if rotateCameraLocking then
		value = Vector2.new(0, value.Y)
	end
	value = value + rotatePending
	rotatePending = Vector2.zero
	return value
end

local function ensureCameraHook()
	if cameraHooked then
		return true
	end
	if (not rotateInput or not rotateModule) and os.clock() >= rotateNextHookScan then
		rotateNextHookScan = os.clock() + 2
		local ok, foundInput, foundModule = pcall(findCameraControllers)
		if ok then
			if foundInput and not rotateInput then
				rotateInput = foundInput
			end
			if foundModule and not rotateModule then
				rotateModule = foundModule
			end
		end
	end
	local input: any = rotateInput
	if not input then
		return false
	end
	local original: any = rawget(input, "getRotation")
	if type(original) ~= "function" then
		return false
	end
	local ok = pcall(function()
		input.getRotation = cameraHook
	end)
	if ok then
		rotateOriginalGetRotation = original
		rotateHookInput = input
		cameraHooked = true
		return true
	end
	return false
end

local function releaseAutoRotate()
	if rotateLockedHumanoid then
		pcall(function()
			rotateLockedHumanoid.AutoRotate = rotateLockedAutoRotate
		end)
		rotateLockedHumanoid = nil
		rotateLockedAutoRotate = nil
	end
end

local function resetShiftlockState()
	shiftEngaged = false
	shiftSeenLocked = false
	shiftStopped = false
end

local function mouseLocked()
	return UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter
end

local function holdShiftlock()
	if not shiftEngaged then
		shiftEngaged = true
		if not mouseLocked() then
			local controller: any = rotateModule and rotateModule.activeMouseLockController
			if type(controller) == "table" and controller.GetIsMouseLocked and controller.OnMouseLockToggled then
				task.spawn(function()
					local getLocked: any = controller.GetIsMouseLocked
					local toggleLock: any = controller.OnMouseLockToggled
					local ok, locked = pcall(function()
						return getLocked(controller)
					end)
					if ok and not locked then
						pcall(function()
							toggleLock(controller)
						end)
					end
				end)
			end
		end
	end
	if mouseLocked() then
		shiftSeenLocked = true
	elseif shiftSeenLocked then
		shiftStopped = true
	end
	return not shiftStopped
end

local function yawOf(direction: any)
	return math.atan2(-direction.X, -direction.Z)
end

local function yawVector(yaw: any)
	return Vector3.new(-math.sin(yaw), 0, -math.cos(yaw))
end

local function predictedTargetPosition(character: any, now: any): any
	local root = rootOf(character)
	if not root then
		return nil
	end
	local lead = math.clamp(pingMilliseconds() / 1000, ROTATE_MIN_LEAD, ROTATE_MAX_LEAD) + REACH.lag
	local velocity = estimateMotion(character, now)
	velocity = fasterOf(velocity, flat(root.AssemblyLinearVelocity))
	local shift = velocity * lead
	local mine = rootOf(LocalPlayer.Character)
	if mine then
		local limit = flat(root.Position - mine.Position).Magnitude * ROTATE_MAX_SHIFT_RATIO
		if shift.Magnitude > limit then
			if limit > 0 then
				shift = shift.Unit * limit
			else
				shift = Vector3.zero
			end
		end
	end
	return root.Position + shift
end

local function activeTarget(now: any): any
	local bestCharacter: any = nil
	local bestExpiry: any = nil
	for character, expires in pairs(rotateTargets) do
		if expires <= now or not isAlive(character) then
			rotateTargets[character] = nil
		elseif not bestExpiry or expires > bestExpiry then
			bestCharacter = character
			bestExpiry = expires
		end
	end
	return bestCharacter
end

local function rotationStep(deltaTime: any)
	local now = os.clock()
	local target: any = activeTarget(now)
	local character: any = LocalPlayer.Character
	local root: any = rootOf(character)
	local humanoid: any = humanoidOf(character)
	local camera: any = workspace.CurrentCamera
	if not (target and root and humanoid and humanoid.Health > 0 and camera) then
		releaseAutoRotate()
		resetShiftlockState()
		rotateCameraLocking = false
		rotatePending = Vector2.zero
		return
	end
	local targetPosition: any = predictedTargetPosition(target, now)
	if not targetPosition then
		releaseAutoRotate()
		resetShiftlockState()
		return
	end
	local offset = flat(targetPosition - root.Position)
	if offset.Magnitude <= ROTATE_DEADZONE then
		releaseAutoRotate()
		rotateCameraLocking = false
		rotatePending = Vector2.zero
		return
	end
	local dt = math.clamp(deltaTime or 0.016, 0.001, 0.05)
	local alpha = 1 - math.exp(-ROTATE_TURN_RATE * dt)
	local wantedYaw = yawOf(offset)

	local currentYaw = yawOf(root.CFrame.LookVector)
	local yawDelta = wrapAngle(wantedYaw - currentYaw) * alpha
	local newYaw = currentYaw + yawDelta
	if rotateLockedHumanoid ~= humanoid then
		releaseAutoRotate()
		rotateLockedHumanoid = humanoid
		rotateLockedAutoRotate = humanoid.AutoRotate
	end
	humanoid.AutoRotate = false
	root.CFrame = CFrame.lookAt(root.Position, root.Position + yawVector(newYaw))
	pcall(function()
		root.AssemblyAngularVelocity = Vector3.zero
	end)

	if cameraHooked then
		if holdShiftlock() then
			local cameraYaw = yawOf(camera.CFrame.LookVector)
			local cameraDelta = wrapAngle(wantedYaw - cameraYaw) * alpha
			rotateCameraLocking = true
			rotatePending = Vector2.new(-cameraDelta, 0)
		else
			rotateCameraLocking = false
			rotatePending = Vector2.zero
		end
	else
		local cameraYaw = yawOf(camera.CFrame.LookVector)
		local cameraDelta = math.clamp(wrapAngle(wantedYaw - cameraYaw) * alpha, -ROTATE_TURN_RATE * dt, ROTATE_TURN_RATE * dt)
		camera.CFrame = CFrame.new(camera.CFrame.Position) * CFrame.Angles(0, cameraDelta, 0) * camera.CFrame.Rotation
	end
end

function rotation.refreshBinding()
	if rotateMode ~= "Camera" then
		return
	end
	local priority
	if ensureCameraHook() then
		priority = Enum.RenderPriority.Camera.Value - 1
	else
		priority = Enum.RenderPriority.Camera.Value + 1
	end
	if rotateBound and rotatePriority == priority then
		return
	end
	if rotateBound then
		RunService:UnbindFromRenderStep(ROTATE_BINDING)
		rotateBound = false
	end
	RunService:BindToRenderStep(ROTATE_BINDING, priority, rotationStep)
	rotatePriority = priority
	rotateBound = true
end

function rotation.clear()
	table.clear(rotateTargets)
	releaseAutoRotate()
	resetShiftlockState()
	rotateCameraLocking = false
	rotatePending = Vector2.zero
end

function rotation.track(character: any, seconds: any)
	if rotateMode ~= "Camera" or not character then
		return
	end
	local now = os.clock()
	rotateTargets[character] = math.max(rotateTargets[character] or 0, now + (seconds or 0.3))
	rotation.refreshBinding()
end

function rotation.isActive()
	return rotateMode == "Camera" and activeTarget(os.clock()) ~= nil
end

function rotation.setMode(mode: any)
	rotateMode = mode == "Camera" and "Camera" or "Silent"
	rotation.clear()
	if rotateMode == "Camera" then
		task.spawn(function()
			pcall(rotation.refreshBinding)
		end)
	elseif rotateBound then
		RunService:UnbindFromRenderStep(ROTATE_BINDING)
		rotateBound = false
	end
end

function rotation.stop()
	rotateMode = "Silent"
	rotation.clear()
	if rotateBound then
		RunService:UnbindFromRenderStep(ROTATE_BINDING)
		rotateBound = false
	end
	if cameraHooked and rotateHookInput then
		pcall(function()
			if rotateHookInput.getRotation == cameraHook then
				rotateHookInput.getRotation = rotateOriginalGetRotation
			end
		end)
	end
	cameraHooked = false
	rotateHookInput = nil
	rotateOriginalGetRotation = nil
end

function rotation.mode()
	return rotateMode
end

local autoEnabled = false
local chainArmed = false
local lockedGuy: any = nil
local frontSet: any = {}
local guyStunUntil = 0
local pendingGuyHit: any = {}
local lastHealth: any = {}
local chainCharacters: any = {}
local chainSeen: any = {}
local lastBlockTarget: any = nil
local lastBlockAt = 0
local lastCounterSentAt = 0
local counterFlightUntil = 0
local counterToken = 0
local lastReactionHandled = 0
local localCharacter: any = nil
local localConnections: any = {}
local guiStatusLabel: any = nil
local guiCallbacks: any = {
	onArmed = function(armed: any) end,
	refreshEnabled = function(enabled: any) end,
	refreshMode = function(mode: any) end,
	refreshKeycap = function() end,
	refreshHud = function(text: any) end,
	refreshAutoBlock = function(enabled: any) end,
	destroy = function() end,
	toggleGui = function() end,
}
local chainReason: any = "Ready"
local statusHoldUntil = 0
local statusHoldText: any = nil
local unloaded = false
local HIT_ARM_WINDOW = 0.45
local BLOCK_REACT_WINDOW = 1.2

local function refreshStatus()
	local label = guiStatusLabel
	local now = os.clock()
	local text
	if statusHoldText and now < statusHoldUntil then
		text = statusHoldText
	else
		statusHoldText = nil
		statusHoldUntil = 0
		text = chainReason
	end
	if label and label.Parent and label.Text ~= text then
		label.Text = text
	end
	pcall(guiCallbacks.refreshHud, text)
end

local function setStatus(text: any, ...: any)
	local holdSeconds = ...
	local now = os.clock()
	if holdSeconds and holdSeconds > 0 then
		statusHoldText = text
		statusHoldUntil = now + holdSeconds
	else
		statusHoldText = nil
		statusHoldUntil = 0
		chainReason = text
	end
	refreshStatus()
end

local function currentFriend(): any
	if not lockedGuy then
		return nil
	end
	for character in pairs(frontSet) do
		if character ~= lockedGuy and isAlive(character) then
			return character
		end
	end
	return nil
end

local function hasFriendInFront(): any
	if not lockedGuy then
		return false
	end
	for character in pairs(frontSet) do
		if character ~= lockedGuy and isAlive(character) then
			return true
		end
	end
	return false
end

local function filterFrontCharacters(characters: any): any
	local list: any = {}
	local myCharacter: any = LocalPlayer.Character
	local myRoot: any = rootOf(myCharacter)
	local myHumanoid: any = humanoidOf(myCharacter)
	if not myRoot or not myHumanoid or myHumanoid.Health <= 0 then
		return list
	end
	local camera: any = workspace.CurrentCamera
	local lookSource: any = camera and camera.CFrame.LookVector or myRoot.CFrame.LookVector
	local lookFlat: any = flat(lookSource)
	if lookFlat.Magnitude < 0.001 then
		lookFlat = flat(myRoot.CFrame.LookVector)
	end
	if lookFlat.Magnitude < 0.001 then
		return list
	end
	lookFlat = lookFlat.Unit
	local myPosition: any = myRoot.Position
	local ranked: any = {}
	for _, character in ipairs(characters) do
		if character ~= myCharacter and isAlive(character) then
			local root: any = rootOf(character)
			if root then
				local offset: any = flat(root.Position - myPosition)
				local distance: any = offset.Magnitude
				if distance <= CONFIG.MaxDistance then
					local forwardDot = 1
					if distance > 0.05 then
						forwardDot = offset.Unit:Dot(lookFlat)
					end
					if forwardDot >= CONFIG.MinForwardDot then
						table.insert(ranked, {character = character, distance = distance})
					end
				end
			end
		end
	end
	table.sort(ranked, function(a: any, b: any)
		return a.distance < b.distance
	end)
	for _, entry in ipairs(ranked) do
		table.insert(list, entry.character)
	end
	return list
end

local function dispatchM1()
	local pressedOk = pressMouse()
	if not pressedOk then
		local remote = communicate()
		if remote then
			pcall(function()
				remote:FireServer({Tick = 1, Goal = "LeftClick", MousePos = Mouse.Hit})
			end)
		end
	end
	task.delay(CONFIG.M1HoldTime, function()
		local releasedOk = releaseMouse()
		if not releasedOk then
			local remote = communicate()
			if remote then
				pcall(function()
					remote:FireServer({Tick = 1, Goal = "LeftClickRelease"})
				end)
			end
		end
	end)
end

local scheduleCounterM1: any = nil

local function sendCounterM1(): any
	if not autoEnabled or not chainArmed then
		return false
	end
	if not isAlive(lockedGuy) then
		return false
	end
	local now = os.clock()
	if now - lastCounterSentAt < CONFIG.CounterM1MinInterval then
		scheduleCounterM1()
		return false
	end
	lastCounterSentAt = now
	counterFlightUntil = now + (CONFIG.CounterM1Flight or 0.22)
	if CONFIG.Mode == "Camera" then
		rotation.track(lockedGuy, 0.8)
	end
	dispatchM1()
	if CONFIG.StarterM1Left > 0 then
		CONFIG.StarterM1Left = CONFIG.StarterM1Left - 1
		if CONFIG.StarterM1Left > 0 then
			scheduleCounterM1()
		end
	end
	return true
end

scheduleCounterM1 = function()
	if not autoEnabled or not chainArmed then
		return
	end
	local now = os.clock()
	local jitter = CONFIG.CounterM1Jitter or 0
	local delay = math.max(CONFIG.CounterM1Delay or 0.08, 0) + math.random() * math.max(jitter, 0)
	local minGap = math.max(CONFIG.CounterM1MinInterval or 0, 0)
	local fireAt = math.max(now + delay, lastCounterSentAt + minGap)
	counterToken = counterToken + 1
	local token = counterToken
	task.delay(math.max(fireAt - now, 0), function()
		if token ~= counterToken then
			return
		end
		if not autoEnabled or not chainArmed then
			return
		end
		sendCounterM1()
	end)
end

local function handleReaction()
	local now = os.clock()
	if lastBlockAt == 0 or now - lastBlockAt > BLOCK_REACT_WINDOW then
		return
	end
	if now - lastReactionHandled < (CONFIG.CounterReactDebounce or 0.16) then
		return
	end
	lastReactionHandled = now
	lastBlockAt = 0
	block.release()
	if not autoEnabled or not chainArmed then
		return
	end
	local attacker = lastBlockTarget
	if not attacker or not isAlive(attacker) or attacker == lockedGuy then
		attacker = currentFriend()
	end
	if not attacker then
		return
	end
	scheduleCounterM1()
end

local function breakChain(reason: any)
	if not chainArmed then
		return
	end
	chainArmed = false
	lockedGuy = nil
	lastBlockTarget = nil
	lastBlockAt = 0
	counterFlightUntil = 0
	counterToken = counterToken + 1
	guyStunUntil = 0
	CONFIG.StarterM1Left = 0
	table.clear(frontSet)
	if CONFIG.Mode == "Camera" then
		rotation.clear()
	end
	chainReason = autoEnabled and "Watching" or "Ready"
	if reason then
		setStatus((autoEnabled and "Watching" or "Ready") .. " | " .. tostring(reason), 1.4)
	else
		setStatus(chainReason)
	end
	pcall(function()
		guiCallbacks.onArmed(false)
	end)
end

local function lockChain(guy: any, now: any, reason: any)
	if chainArmed or not guy or not isAlive(guy) then
		return
	end
	chainArmed = true
	lockedGuy = guy
	guyStunUntil = now + CONFIG.GuyStunDuration
	CONFIG.StarterM1Left = 0
	lastBlockTarget = nil
	lastBlockAt = 0
	counterFlightUntil = 0
	counterToken = counterToken + 1
	if CONFIG.Mode == "Camera" then
		rotation.track(guy, 0.35)
	end
	chainReason = reason or "Armed | friend M1"
	setStatus(chainReason)
	pcall(function()
		guiCallbacks.onArmed(true)
	end)
end

local function onThreatHandler(character: any, move: any, hitAt: any, endsAt: any, track: any)
	if not autoEnabled or not chainArmed then
		return false
	end
	if not move or move.kind ~= "m1" then
		return false
	end
	if not character or character == lockedGuy or not frontSet[character] then
		return false
	end
	if not isAlive(character) then
		return false
	end
	if not block.canBlock(LocalPlayer.Character) then
		return false
	end
	if not block.hold(math.max(endsAt - os.clock(), 0)) then
		return false
	end
	lastBlockTarget = character
	lastBlockAt = os.clock()
	watchInterrupt(track, endsAt)
	return true
end

local function unbindLocalCharacter()
	for _, connection in ipairs(localConnections) do
		connection:Disconnect()
	end
	table.clear(localConnections)
end

local function recordLocalDamage(value: any)
	if value == nil then
		return
	end
	local id = hitId(value)
	if id == "" then
		return
	end
	local now = os.clock()
	for _, player in ipairs(Players:GetPlayers()) do
		if hitId(player.UserId) == id then
			local victim = player.Character
			if victim then
				pendingGuyHit[victim] = now
				if chainArmed and victim == lockedGuy then
					guyStunUntil = math.max(guyStunUntil, now + CONFIG.GuyStunDuration)
				end
			end
		end
	end
end

local function bindLocalCharacter(character: any)
	unbindLocalCharacter()
	localCharacter = character
	if not character then
		return
	end
	local damageConnection: any = character:GetAttributeChangedSignal("LastDamageDone"):Connect(function()
		local ok, value = pcall(function()
			return character:GetAttribute("LastDamageDone")
		end)
		if ok then
			recordLocalDamage(value)
		end
	end)
	table.insert(localConnections, damageConnection)
	local lastReactValue = 0
	local okReact, currentReact = pcall(function()
		return character:GetAttribute("BlockReact")
	end)
	if okReact and type(currentReact) == "number" then
		lastReactValue = math.abs(currentReact)
	end
	local reactConnection: any = character:GetAttributeChangedSignal("BlockReact"):Connect(function()
		local ok, value = pcall(function()
			return character:GetAttribute("BlockReact")
		end)
		if not ok then
			return
		end
		local numeric = type(value) == "number" and math.abs(value) or 0
		if numeric > lastReactValue then
			lastReactValue = numeric
			handleReaction()
		elseif numeric < lastReactValue then
			lastReactValue = numeric
		end
	end)
	table.insert(localConnections, reactConnection)
	local humanoid = humanoidOf(character)
	if humanoid then
		local lastLocalHealth = humanoid.Health
		local healthConnection: any = humanoid.HealthChanged:Connect(function(health: any)
			if health < lastLocalHealth - 0.01 and chainArmed then
				breakChain("interrupted")
			end
			lastLocalHealth = health
		end)
		table.insert(localConnections, healthConnection)
		local stateConnection: any = humanoid.StateChanged:Connect(function(_: any, newState: any)
			if chainArmed and STUN_STATES[newState] then
				breakChain("interrupted")
			end
		end)
		table.insert(localConnections, stateConnection)
	end
end

local function chainTick()
	if unloaded then
		return
	end
	local now = os.clock()
	local myCharacter: any = LocalPlayer.Character
	if myCharacter and myCharacter ~= localCharacter then
		bindLocalCharacter(myCharacter)
	end
	if not autoEnabled then
		if chainArmed then
			breakChain(nil)
		end
		table.clear(lastHealth)
		if next(pendingGuyHit) ~= nil then
			for character, hitTime in pairs(pendingGuyHit) do
				if now - hitTime > 2 then
					pendingGuyHit[character] = nil
				end
			end
		end
		return
	end
	local allCharacters: any = chainCharacters
	local seen: any = chainSeen
	table.clear(allCharacters)
	table.clear(seen)
	local scanned = collectCharacters()
	for _, character in ipairs(scanned) do
		if character ~= myCharacter and not seen[character] then
			seen[character] = true
			table.insert(allCharacters, character)
		end
	end
	for character in pairs(watchedCharacters) do
		if character.Parent and character ~= myCharacter and not seen[character] then
			seen[character] = true
			table.insert(allCharacters, character)
		end
	end
	for _, character in ipairs(allCharacters) do
		local humanoid: any = humanoidOf(character)
		if humanoid then
			local health: any = humanoid.Health
			local previous: any = lastHealth[character]
			if previous and health < previous - 0.01 then
				pendingGuyHit[character] = now
				if chainArmed and character == lockedGuy then
					guyStunUntil = math.max(guyStunUntil, now + CONFIG.GuyStunDuration)
				end
			end
			lastHealth[character] = health
		end
	end
	for character in pairs(lastHealth) do
		if not seen[character] then
			lastHealth[character] = nil
		end
	end
	for character, hitTime in pairs(pendingGuyHit) do
		if now - hitTime > 2 then
			pendingGuyHit[character] = nil
		end
	end

	local myHumanoid: any = humanoidOf(myCharacter)
	if not myCharacter or not rootOf(myCharacter) or not myHumanoid or myHumanoid.Health <= 0 then
		if chainArmed then
			breakChain("down")
		end
		return
	end

	local front = filterFrontCharacters(allCharacters)
	table.clear(frontSet)
	for _, character in ipairs(front) do
		frontSet[character] = true
	end

	if chainArmed then
		if not lockedGuy or not isAlive(lockedGuy) then
			breakChain("middle lost")
			return
		end
		local lockedRoot = rootOf(lockedGuy)
		local myRoot = rootOf(myCharacter)
		local lockedNear = false
		if lockedRoot and myRoot then
			local delta = lockedRoot.Position - myRoot.Position
			lockedNear = flat(delta).Magnitude <= CONFIG.MaxDistance and math.abs(delta.Y) <= CONFIG.AutoBlock.Vertical
		end
		if not frontSet[lockedGuy] and not lockedNear then
			breakChain("middle lost")
			return
		end
		if not hasFriendInFront() then
			breakChain("no friend ahead")
			return
		end
		if isCharacterStunned(lockedGuy) then
			guyStunUntil = math.max(guyStunUntil, now + 0.3)
		end
		local hitTime = pendingGuyHit[lockedGuy]
		if hitTime and now - hitTime <= CONFIG.GuyStunDuration then
			guyStunUntil = math.max(guyStunUntil, hitTime + CONFIG.GuyStunDuration)
		end
		if now > guyStunUntil + CONFIG.GuyStunGrace and now >= counterFlightUntil then
			breakChain("stun ended")
			return
		end
		if CONFIG.Mode == "Camera" then
			rotation.track(lockedGuy, 0.35)
		end
		refreshStatus()
	else
		if #front >= 2 then
			local candidate = front[1]
			local hitTime = pendingGuyHit[candidate]
			local hitRecently = hitTime ~= nil and now - hitTime <= HIT_ARM_WINDOW
			if isCharacterStunned(candidate) or hitRecently then
				lockChain(candidate, now)
			else
				local candidateRoot = rootOf(candidate)
				local candidateBase = rootOf(myCharacter)
				local candidateDistance = math.huge
				if candidateRoot and candidateBase then
					candidateDistance = flat(candidateRoot.Position - candidateBase.Position).Magnitude
				end
				if candidateDistance <= CONFIG.StarterRange then
					lockChain(candidate, now, "Armed | auto start")
					CONFIG.StarterM1Left = CONFIG.StarterM1Count
					scheduleCounterM1()
				else
					chainReason = "Watching | 2 ahead"
					refreshStatus()
				end
			end
		else
			chainReason = "Watching"
			refreshStatus()
		end
	end
end

local autoBlock: any = {enabled = false, bound = false, threats = {}, lockedHumanoid = nil, lockedAutoRotate = nil, steerTarget = nil, turnRate = 0}

local function setAutoEnabled(value: any)
	value = value and true or false
	if autoEnabled == value then
		return
	end
	autoEnabled = value
	threats.setActive(autoEnabled == true or autoBlock.enabled == true)
	if value then
		chainReason = "Watching"
		setStatus("Watching")
	else
		counterToken = counterToken + 1
		breakChain(nil)
		block.cancel()
		rotation.clear()
		chainReason = "Ready"
		setStatus("Ready")
	end
	sharedEnv.sigmaandskibidi_enabled = autoEnabled
	pcall(function()
		guiCallbacks.refreshEnabled(autoEnabled)
	end)
end

local function setMode(mode: any)
	local normalized = mode == "Camera" and "Camera" or "Silent"
	CONFIG.Mode = normalized
	sharedEnv.sigmaandskibidi_mode = normalized
	rotation.setMode(normalized)
	if normalized == "Camera" and chainArmed and lockedGuy then
		rotation.track(lockedGuy, 0.35)
	end
	pcall(function()
		guiCallbacks.refreshMode(normalized)
	end)
end

local mobileInputConnection: any = nil
local playerCharacterConnection: any = nil
local api: any = nil
local setAutoBlockEnabled: any = function(_value: any) end

do
	local AUTO_BLOCK_BINDING = "SigmaAndSkibidiAutoBlock"
	local AUTO_BLOCK_PRIORITY = Enum.RenderPriority.Camera.Value - 3

	local function autoBlockYaw(direction: any)
		return math.atan2(-direction.X, -direction.Z)
	end

	local function autoBlockVector(yaw: any)
		return Vector3.new(-math.sin(yaw), 0, -math.cos(yaw))
	end

	local function autoBlockReleaseSteer()
		local locked = autoBlock.lockedHumanoid
		if locked then
			local saved = autoBlock.lockedAutoRotate
			if locked.Parent ~= nil then
				pcall(function()
					locked.AutoRotate = saved
				end)
			end
			autoBlock.lockedHumanoid = nil
			autoBlock.lockedAutoRotate = nil
		end
		autoBlock.turnRate = 0
		autoBlock.steerTarget = nil
	end

	local function onThreatStart(character: any, _move: any, hitAt: any, _endsAt: any, _track: any)
		if not character or not autoBlock.enabled then
			return
		end
		local mine = rootOf(LocalPlayer.Character)
		local theirs = rootOf(character)
		if not mine or not theirs then
			return
		end
		local cfg = CONFIG.AutoBlock
		local offset = flat(theirs.Position - mine.Position)
		if offset.Magnitude > cfg.Range or math.abs(theirs.Position.Y - mine.Position.Y) > cfg.Vertical then
			return
		end
		local now = os.clock()
		local untilAt = math.max(tonumber(hitAt) or now, now + cfg.Hold) + 0.10
		autoBlock.threats[character] = math.max(autoBlock.threats[character] or 0, untilAt)
		block.guard(untilAt - now)
	end

	local function autoBlockPick(now: any): (any, any, any)
		local character = LocalPlayer.Character
		local mine = rootOf(character)
		if not mine then
			return nil, nil, false
		end
		local cfg = CONFIG.AutoBlock
		local dashWindow = moveData.dashAssist and moveData.dashAssist.window or 0.6
		local pingLead = pingMilliseconds() / 1000
		local bestChar: any = nil
		local bestDir: any = nil
		local bestScore = math.huge
		local bestUrgent = false
		for other in pairs(watchedCharacters) do
			if other ~= character and isAlive(other) then
				local root = rootOf(other)
				if root then
					local offset = flat(root.Position - mine.Position)
					local distance = offset.Magnitude
					local vertical = math.abs(root.Position.Y - mine.Position.Y)
					if distance <= cfg.NoticeRange and vertical <= cfg.Vertical then
						local threatAt = autoBlock.threats[other]
						local threatActive = threatAt ~= nil and threatAt > now
						local dashedAt = dashAt[other]
						local dashActive = dashedAt ~= nil and now - dashedAt <= dashWindow
						local decision = decisions[other]
						local decisionActive = decision ~= nil and now - decision.t <= 0.35 and decision.inside == true
						local velocity = estimateMotion(other, now)
						velocity = fasterOf(velocity, flat(root.AssemblyLinearVelocity))
						local lead = math.clamp(pingLead * 0.5 + distance * 0.006, cfg.LeadMin, cfg.LeadMax)
						local predicted = root.Position + velocity * lead
						local toTarget = flat(predicted - mine.Position)
						if toTarget.Magnitude < 0.05 then
							toTarget = distance >= 0.05 and offset or flat(root.CFrame.LookVector)
						end
						local theirLook = flat(root.CFrame.LookVector)
						local facingMe = 0
						if theirLook.Magnitude > 0.05 and distance > 0.05 then
							facingMe = -offset.Unit:Dot(theirLook.Unit)
						end
						local approaching = 0
						if distance > 0.05 and velocity.Magnitude > 0.05 then
							approaching = velocity.Unit:Dot(-offset.Unit)
						end
						local urgent = threatActive or decisionActive or dashActive or (distance <= 6.5 and facingMe >= 0.35)
						local qualify = distance <= cfg.Range or urgent or (facingMe >= 0.3) or (approaching >= 0.45)
						if qualify then
							local score = distance
							if threatActive then
								score = score - 120
							end
							if decisionActive then
								score = score - 100
							end
							if dashActive then
								score = score - 35
							end
							if distance > cfg.Range then
								score = score + 50
							end
							score = score - facingMe * 5 - approaching * 2
							if other == autoBlock.steerTarget then
								score = score - 3
							end
							if score < bestScore then
								bestScore = score
								bestChar = other
								bestDir = toTarget
								bestUrgent = urgent
							end
						end
					end
				end
			end
		end
		return bestChar, bestDir, bestUrgent
	end

	local function autoBlockStep(deltaTime: any)
		if unloaded or not autoBlock.enabled then
			return
		end
		local now = os.clock()
		for other, untilAt in pairs(autoBlock.threats) do
			if untilAt <= now or not isAlive(other) then
				autoBlock.threats[other] = nil
			end
		end
		if next(autoBlock.threats) == nil then
			block.dropGuard()
		end
		local character = LocalPlayer.Character
		local mine = rootOf(character)
		local humanoid = humanoidOf(character)
		if not mine or not humanoid or humanoid.Health <= 0 then
			autoBlockReleaseSteer()
			block.dropGuard()
			return
		end
		if rotation.isActive() then
			autoBlockReleaseSteer()
			return
		end
		local target, direction, urgent = autoBlockPick(now)
		if not target or not direction or direction.Magnitude < 0.05 then
			autoBlockReleaseSteer()
			if next(autoBlock.threats) == nil then
				block.dropGuard()
			end
			return
		end
		if autoBlock.lockedHumanoid ~= humanoid then
			autoBlockReleaseSteer()
			autoBlock.lockedHumanoid = humanoid
			autoBlock.lockedAutoRotate = humanoid.AutoRotate
		end
		autoBlock.steerTarget = target
		local cfg = CONFIG.AutoBlock
		local dt = math.clamp(tonumber(deltaTime) or 0.016, 0.001, 0.05)
		local currentYaw = autoBlockYaw(mine.CFrame.LookVector)
		local wantedYaw = autoBlockYaw(direction)
		local diff = wrapAngle(wantedYaw - currentYaw)
		local boost = urgent and cfg.UrgentBoost or 1
		local maxRate = cfg.MaxTurnRate * boost
		local desiredRate = math.clamp(diff * cfg.TurnResponse, -maxRate, maxRate)
		local maxChange = cfg.TurnAccel * boost * dt
		local rate = autoBlock.turnRate
		if rate < desiredRate then
			rate = math.min(rate + maxChange, desiredRate)
		elseif rate > desiredRate then
			rate = math.max(rate - maxChange, desiredRate)
		end
		local yawStep = rate * dt
		if math.abs(yawStep) > math.abs(diff) then
			yawStep = diff
			rate = diff / dt
		end
		autoBlock.turnRate = rate
		local newYaw = currentYaw + yawStep
		humanoid.AutoRotate = false
		mine.CFrame = CFrame.lookAt(mine.Position, mine.Position + autoBlockVector(newYaw))
		mine.AssemblyAngularVelocity = Vector3.zero
	end

	setAutoBlockEnabled = function(value: any)
		value = value and true or false
		if autoBlock.enabled == value then
			return
		end
		autoBlock.enabled = value
		autoBlockEnabled = value
		threats.setActive(autoEnabled == true or autoBlock.enabled == true)
		table.clear(autoBlock.threats)
		if value then
			if not autoBlock.bound then
				autoBlock.bound = pcall(function()
					RunService:BindToRenderStep(AUTO_BLOCK_BINDING, AUTO_BLOCK_PRIORITY, autoBlockStep)
				end)
			end
			sharedEnv.sigmaandskibidi_autoblock = true
		else
			if autoBlock.bound then
				pcall(function()
					RunService:UnbindFromRenderStep(AUTO_BLOCK_BINDING)
				end)
				autoBlock.bound = false
			end
			autoBlockReleaseSteer()
			table.clear(autoBlock.threats)
			block.dropGuard()
			sharedEnv.sigmaandskibidi_autoblock = false
		end
		pcall(function()
			guiCallbacks.refreshAutoBlock(autoBlock.enabled)
		end)
	end

	autoBlock.onThreatStart = onThreatStart
	autoBlock.setEnabled = function(value: any)
		setAutoBlockEnabled(value)
	end
	autoBlock.isEnabled = function()
		return autoBlock.enabled
	end
	autoBlock.shutdown = function()
		if autoBlock.bound then
			pcall(function()
				RunService:UnbindFromRenderStep(AUTO_BLOCK_BINDING)
			end)
			autoBlock.bound = false
		end
		autoBlock.enabled = false
		autoBlockReleaseSteer()
		table.clear(autoBlock.threats)
	end
end

local function unload()
	if unloaded then
		return
	end
	unloaded = true
	chainArmed = false
	lockedGuy = nil
	lastBlockTarget = nil
	lastBlockAt = 0
	counterFlightUntil = 0
	table.clear(frontSet)
	table.clear(pendingGuyHit)
	table.clear(lastHealth)
	counterToken = counterToken + 1
	autoBlockEnabled = false
	autoBlock.shutdown()
	pcall(threats.stop)
	pcall(block.stop)
	pcall(rotation.stop)
	unbindLocalCharacter()
	if mobileInputConnection then
		mobileInputConnection:Disconnect()
		mobileInputConnection = nil
	end
	if playerCharacterConnection then
		playerCharacterConnection:Disconnect()
		playerCharacterConnection = nil
	end
	pcall(function()
		guiCallbacks.destroy()
	end)
	restoreNetworkFlags()
	if sharedEnv.sigmaandskibidi_unload == unload then
		sharedEnv.sigmaandskibidi_unload = nil
	end
	sharedEnv.sigmaandskibidi = nil
	sharedEnv.sigmaandskibidi_enabled = false
	sharedEnv.sigmaandskibidi_autoblock = false
end

-- Mobile build: gameplay controls are activated by the on-screen touch buttons below.
-- Keyboard and mouse bindings are intentionally not registered.
mobileInputConnection = nil

sharedEnv.sigmaandskibidi_enabled = false
sharedEnv.sigmaandskibidi_autoblock = false

rotation.setMode(CONFIG.Mode)

bindLocalCharacter(LocalPlayer.Character)
playerCharacterConnection = LocalPlayer.CharacterAdded:Connect(function(character: any)
	bindLocalCharacter(character)
	breakChain("respawned")
end)

threats.start({onThreat = onThreatHandler, onThreatStart = autoBlock.onThreatStart})
threats.setActive(autoEnabled == true or autoBlock.enabled == true)

task.spawn(function()
	while not unloaded do
		local ok, err = pcall(chainTick)
		if not ok then
			warn("SigmaAndSkibidi chain error: " .. tostring(err))
		end
		task.wait(0.05)
	end
end)

sharedEnv.sigmaandskibidi_unload = unload
api = {
	version = "2.0",
	config = CONFIG,
	setEnabled = setAutoEnabled,
	setMode = setMode,
	setAutoBlock = setAutoBlockEnabled,
	isEnabled = function()
		return autoEnabled
	end,
	isAutoBlockEnabled = function()
		return autoBlock.enabled
	end,
	isArmed = function()
		return chainArmed
	end,
	unload = unload,
}
sharedEnv.sigmaandskibidi = api

local AVATAR_OWNER_B64 = [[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]]

local AVATAR_TESTER_B64 = [[iVBORw0KGgoAAAANSUhEUgAAAIAAAACACAYAAADDPmHLAAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAIoGSURBVHhe7b0FdF3ZlS2a9Hv/j/+gk6pKVYqrXGAmmVmWZUmWZZBkS7IsZma8YmZmZmZmNjMzM7tcrnR3qpN05p/76Eq2VZVOujvdndcve4w5ztU9V1f3njnXWnPts8/RT/46/jr+y41fDQe8991w4AbCnAgjSolu4jBxjXhEvBhH0IvvRiQ8Jq7/aiToCNFDlBHhhAWhzH2/lL/9X8df0ng5GPC/Xw75q7wcCggher4bCrhPQMJw4L8cI0GTIPFT8ZDoJcKITXz9z+Qf46/jP2pgOPgnLwf8F78c9A8k4XuI3xL4Q5gUg8CPEf7HQOL/GUH8jthPBH83ErjsxUjIT+Uf86/jzz1I+EIihrhB4AeQE/7P4Q0xCPwY4f8cSPo/IwaBW0T8r0YCF8s/9l/Hv2W8HJD9/NsBP1vi+LckWeBHyf8xkGA5RuQIfR0UgBuhJGE40I0InYIROX5cDAIk/Z8RxCnC6VfDQW/Lv85fx586vh2QTSPpqcR3BH4AEvwjgrhJtBChhBLxlvzt/s2DZL9FCKEIYbQQN4k/VRB/T2SyRHwlf7u/jj80SPwMooIk//YHpP8QL4gWisCMmCZ/iz9l/E1m0LqfHa7TmX2kXo/QnX2kbtfsVD9FYej+Zvwlf3yQ8GmEGSEEITqKPyYI4RdqWB5my9/ir2NivOiTffaiX1ZC/PbbfhnJfR0/IL2E0JL/6o+Nn94/G6h09WC4+YkO87CT7TojR5p0xo616P3D4UadXx9o2Pn9wXqibuf3hyahw591CZ3vDzfo/PpYi+4/HG3SGzvdvnvkRItB2JkOA/PrQ2ZK4r3H/8QPBwnXIkqIPyaG3xEVxBfyX/2/d3wz4PM/SXoo8fcEfgxyIZwk6WbEj6X1n5Isrf11Oqmjtdpj+5p34cSgGw53uGK0Wh97ajRxqEEHR1v0cLxND6fad+Fspz7OdunjfJcBsRvnOncRejjdroOTrTtxolkHhxr1MFa3C6N1RtjTYIxD7dY4O+qDcweixi4dT0u9cjZfiPAHGYNki3IhMsPJSfJ/DCNBvyaiXw4H/a38V//vGi/6fTWI2wSJFvhRAYisICLvjbGnZsfbhPlYlXbb/tqd2FuzE3uqd2BvvQ7ODNrhxhF/XNnjihtjVri3z4wwx10JfLzXDHeJO3x8d8/447t7TXFnrxFu7zHgc8Z8jQVu7bPH7SOeeHA6FA/PJ+LhpRzcPp+LS8ezcPZwDvrbwhAdrAU3i6XttSnaFmOV+j8weyRa+AaRFX5cBOO4T2jLf+W//njW6/MeCa9+RfyPQSJ+al3/abrfSu22XI22vSSd5JP4HTjRqo+LfYI8U9w7YI3vLkXh2cUI3DxkhzsHLCQyhQCm4u4BEr/fHHcE9lnKYc3fccK9oz54ej4a391Ix6/vFeK3T2rxm6ft+IeHLbh7Jh/tpQ7IidREYcJ2NORrYqhqF5pSNBBhubJdprdhh/is4x95fJBg4Rf+mBAa2Z18IP+V/5rjmz6fzcRDAt/0+Y7jTfJbiDeI97Hf9HZi4ObQRN91t9MC1qMwZgNTuxYu9xtJEfxgvyUeHLDE/f2meHTEHn93LQmPz4Ti2n4z3DpgQrItuO9NCAHcZMRf30OMmeH6iDVu7yXxB3xw/0QkHp1LwoMLabh1IgFXDkTj/FgoTg74Y3+7K4arzTFWY0LhWePqkDNOtpujMkYdIZZL4am9Co4b1OC4yvC29VzDMIuZOm9kBZIshCBM448JQOAJsV3+8v8643mP9/9L0tOI34+TPxW+J4k3Uv1bP/tfb7//1t+WLJ/36bcOxqsQ46WCqpQdaM3TRH/xNtCs4dqwOW7ttSRxVoxkSzw87o5/uJmKR6fDWAKscWXUFJdGzHCJr7s8bIFLA+bMFqY42bEbY9Xb0Vuoho5cFXTlqWOgVJNZRQ97avWxv8kIe1uMcbDdCse7nHC61xXn+p1wqtMOx1qscbzZBoOFuigNUkKSw1qkuWxCvM1G+G9VhctSYwSulsFtoRUsZ+i+dF1sVxq+MegNUcvnH04SPyaC3xO5zAb/n/zl/2eP573eH33T573/x4mXECp/qTTe+fn/fovkh//8rf/x8u2f/0+8//b/h4XT34Gx5gJEeaqgOG4HmnP00J7PElCvi7P9BkzbVoxoG5LswPQdhKuj3jR95thPTzBatQXDZeoYKd2CwSIN9OZtRm/RNoxV6OJYgxFNoTlOd5njXK85LvRb4mIvzV63BU50GuFwsyH21xhhtMwInZnaKAhSRIz9EgSYLoaP4VIEm29AsrMmslw1keOgj4itxvBd5oT0jXGIWxsIh3lmsJlnhBiNEOQbZUTEbw59IyPIJ6VeSEKYwCshHCU+l7/0/8zxrNd7JQXw8Jteb0yiT0AinlHv80ZkvPv2/3KjAF688/Of4Z13fob33v85Pvjw5/j8k7cw4/OfY/GMd6CjMhcuRksQ77sBmSFr0V2ohWNNjNaaXdhTroV9lbo4VGuIA7UGOFyvj1ON+rjQYoCzfM2xOmPuN8RQ0S705exEd4YW2lK2ozFhK2pi1VEaoUqS1ZEtU0a+vzIKxNZXBTnem5DqpoYEp80UwBbIDFXgvUsVkTY6SHPdjVJ/czSGeSBG2xIBqx0RsyYAGSpRiF0fAN8ljkjZHoVq60KkakZ9G7Dc1Z1fddIjUADTCDFT+WPT1U/53A9M8P8R43mvlw7xDxQAXodcCG9E/afv/nzRL9/536fee+vn+OXb7+Dj997DZx/+Ep99JPAevvzkbUz/9H9jyay3oL7mExhvnwaZzQLkRm5AW/4WdOSoYYTkn2o3w5kOC5xsMSPRu0j0DnSn0ajFbCap6xDtvALBVoxgYwX46CnAXVsBztuXwG7rchhtVIDWyhnYuexLuGsuR7LdNuS76yHdSQfZHobI8zZFZagz2pKDUR3mjfoof2S62yHUdCeyfKxYBqzgoaKNYGUHBC93Q+qGMKQrRyB7UywKt6egyigXlRZZiFMLhP8y99N+KzzeOF9AokU2eH0Ke0IQ3xOG8pf9nzGe93i5Ef9EAZD01+H9gnhd0T813fx12NyPfoaP3v1bTHv/bcz4+B3M/vQtLPjyb7F2/rvYtmYaLLUXIsBeEblRO9GcZ4GBcnsMVlihq0gXDRlqqEpQRnuWNlozdFEXvw2FoRuQ6LIEUTZLEWujBIctC6Gn9AXs9FYgyHozws3UEWWxGZFWWxDloAMfU02oLZ2O1TM/hrOmGsr83NAbH4L6UB8EGGrDdttG2G7dAPutypAZaMF+8wZ4aKvDSmU9zDcpw8VAE3obVsNliy781GwQvMYV0atkyFWJR6dpFZoNi5C/LRZNlvlodShDikYk/Fa4wnO5QwSPweRcAglXIl68LgA5fk/I5C/7yx7PezyDCVAAb6LX6yQxmfIdFHYoeO/ccCrAYhV0FL+E4tIPoLLyI+hrTIer2RIkBGxEQ+Z2DBTrYm+1KQ5UW6I/bzfqojVQFqiOQj9VRp4ioh2XIdBsMUItlRBsqgaHrQqIddyOeCddGCsuQoqTFWR6W6E045dw0d2Aplhf9MXIMJQQiIHEIPSnhyPX1w7ay2bCUXsjKkI8UePviqZgTyRbm2Db8kXYuHI51DcoY/XixTDV1caquTOwcNonWDNrJhTnzcOmdcuxYt4M7FJiB6CkhyAlJ4Qu80CmUjRGbVpx0L0LDYbZqDBIRZN5AfqdG1Con4KYzYHwW+90ynON6SL5YREieOvloP/J18h/HVHidPhf7HjW4xlDkPCp8GohJmfxQtf5mTnMM/3WbrUakh23Id1nE5L9VVCapImeAtbyCiPsbzBlu2WMuqQtSPVdhST31cj02oB0tw2IsFkLd4NlMNKYjR0qs2G+dS3sd/B9AkKxfdlyuOvsRFGIP8yV1yDTxR4NoX6w27gCLhqr0R4lw3CMP0aiAzAYHcRID0KKnQH3L0OBjz1KPBxQ7eeCiiA3uFE4pto7UZBehLyMYmhv14L5Nk1snrMQuhoaCPQPgN7WHUiMT4a/nz82KyrBWWs3/FUdEa4oQ9waf/Rb1eKsbAxH3HrRY1eLDpsqNBkXo8O6Cm32lSgxSkbBruiX1UYZ5vLDI059CxGUED92djP5L1IEz7o9ggk86/YcB4mXi6FE/hJpyFa6pQWs8IHnAmcErLShc96NeKOdSLXdSbK0UO6thWLXzYgwXQlvg5UIslJDqMtORHgYUCR2yIn0gJPpFqgu+grbFs6BtfpmBNo5wM7MEu0t3fB19sD2lSsRYWvK3nwHe3NlNEUGINfTBrEW2miP9MFwXCBFEID+uAB0JQYg09UEiTZs62R2KPdxQVWAK/x2MJqZ5gvTs3Dm+BU8vPcMIcGhMFqvApdVItPowMHcBiGyUJw9exm9fSPwcnKBnrIKnBR3IVKNplBJhkrtLBz3GMR5nzGc9h7Ece9+HHbrxqBlHToNS9FuWIwq/TTUGGWi2jgznYfolUGcKoJXiJW/5C9jPOvycB8nfypekb/kwzlv7Zih1ua33APhK/wRuzwI8WuDkbopCinqAYiiefJZrY9wFWN4rdwGk8Ub4KtnhKLICJRnpKG2tByt9W3oau1DQW4BLLR0YaG0BTYqWvAws0FxUQlqGluQGhsP6+1bYa60HJluJog010amhzXqonxQ6GWD9nAvDMUFYTAxGINpYRjKjUJthDuKfWxQ4GGJAj9nNET6odLLAVnONsgIDUZtRTUOHz6O9o5O2Ovqw2K1CgzWb4KHjQMO7zmEB/efoqqyDub6u5khtiDN3hkJOx0Rry5DiWY6ia7AIcc2nPEawBnvIZzzGeZ2ECdcu7HHthHdFqUo10tGtmYkElT92rO3hE1mS5JtNoX8CQTKX/KfO551ueuQ7H/6IfkeZvKX/OSjt999a+bb004az9+B2LVskRRDEbfCG6nrwpCzMR15ymnIVI5B2EofJCgHInClAywX68NR1Rh+Rjaw1tkNFzsnJMaloayoHv3to2isaoG3izfsTK2QGhaOrJhouFlawlFnByJMjJhJXNHLSC/0toWX7iZ2AjJU+DtJzx0rSsaxigycay3G7eEGjBUlMO07oFLmAH/D7Qg30UaNzBXlXi4IMtGDvpoS9Leqw9HSjFFvBqMdO2Bja470tETUlZQgOjgM21U3QXXZEpior0ehzAXl7j6I3epA95+OQft69JhVoN+yBsN2Tdjj3IZ9Lh0Yc2rlzw0YsKtCu0kBSnckolg3Ac1W+acaTHMn5wzkp7ynrn/4PWEif8l/znjS5bbyaZf7P1AEmMQ4+ZOR/8t3f/b2R2+/fUrhF9PhtcYBOSqxSFUMQTTJTl0fhryNSchTSkT6+miErwxk3QxG+CpPWC/YDYe1RnBT2w1bjW3QUlyF3RrqsNE3hIeFHfxc3CBzd2YUmsJu51a47tBAkIEOo9wVzaGBaAyWsY2zgxuduzfTeXtcMGoC3XC4NBVPDnTi8eFuPD3Rh0dHujFaGI+GIBf0URzhxtrYNn8aXLcqMSs4oY5mMMfdGj76W2Goug5b6St0dbdAR08dFoaaMNbchJ0b1sFYXRluu7cjiGUn090SzeFBqHTxQZ6eFwadK3DCfxj7SfoQI37QpoHEN0v+YMC6FvspiOMevTjrM4hDLu3otixFj2XZ6Ryd6F/ID+NP5GdDpy6G+Z7b9fKX/MeOp51uH5P8hwReB0UwSf5HJP/9d39++hP295s+X4nojUHIVk5C0rpoRKyg+VKKQR5bpSzFKESuCETkmnBELA9glvCH43xj2CzQh9MKfcjoE0KNDeFvwLS/aT2
