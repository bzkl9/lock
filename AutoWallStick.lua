--[[
	AutoWallStick (enhanced)

	Sticks you close to walls while you move along them, and gets you past small things in your way.
	You steer; it shapes the line. Works in shift lock too. Re-running it stops the copy that's running.

	ALONG WALLS
	  * Get within STICK_DETECT_DISTANCE of a wall while moving along it and it pulls you in to
	    DESIRED_WALL_DISTANCE while moving along the current wall.
	  * Something in your way (wall, T, L, U shape, post): it measures the way round both ends and takes the
	    SHORTER one, even if your camera points a bit the other way (up to SIDE_CHOSEN_DOT). It cuts the
	    corner: from up to ROUTE_AHEAD studs out it runs straight at the corner it has to clear, shaves it, and
	    gives you back control the moment your own direction is open. Aim clearly along the wall (or press
	    A/D) and you choose the side.
	  * GUIDE: anything in Workspace > Players > Survivors (whatever it's called) that has a "Guide" in it pulls
	    the choice its way: it takes the way round that gets you to them soonest. Clip the end of a long wall
	    with them on the other side and it goes round that end, even if you touched the wrong side of it.
	    Only guides roughly ahead of you count, so running away from one never turns you round.
	  * Running into an inside corner: same check, so it doesn't bounce between the two walls.
	  * Steering away from the wall it eases off, and lets go past LEAVE_DOT.

	SMALL OBSTACLES (only small ones: long things are followed like walls / left to you)
	  * Along a wall: something up to MAX_OBSTACLE_LENGTH long in your lane (a bin, a crate, a post):
	    your line steps out just far enough, just before you reach it, then back in once you're past.
	  * Away from walls: something small right in front of you: it steps you round its nearer end.

	STUCK
	  * Holds the current heading for a short recovery, widens the wall lane and jumps on repeated stalls.

	SHIFT LOCK: your body faces the camera, so every correction would be a strafe (slower). With
	SHIFTLOCK_TURN_BODY it turns your body by just the script's correction while it steers, so its
	corrections are always straight-ahead running. Your own strafing (A/D) is left as you chose it.

	Only real walls count: steep, at least WALL_HIGH tall (stairs, curbs and short blocks aren't walls),
	and never anything with a Humanoid (players, NPCs, the killer). IGNORE_PATHS folders are ignored
	completely, as if they weren't there (Map > Ingame > Map > KillerWallNEW and > MapBoundaries > KillerDoors).

	Keys: numpad 1 on/off.  F6 debug overlay.  F7 copy the last few seconds of what it did (paste it to me).
	F8 lap timer (start/stop; compare the same route with the script on and off).

	Tweak live: _G.AutoWallStickController.Config.STICK_DETECT_DISTANCE = 5
]]
do
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local player = Players.LocalPlayer
if not player then return end

-- Stop any copy (or sibling script) that's already running, including copies that errored and left
-- their steering hooked in, and clear leftover visuals.
do
	for _, key in ipairs({ "AutoWallStickController", "WallCirclerSimpleController", "WallCirclerController",
		"AutoPathController", "PathAssistController" }) do
		local old = _G[key]
		if type(old) == "table" and type(old.Cleanup) == "function" then
			pcall(old.Cleanup)
		end
		_G[key] = nil
	end
	for _, stepName in ipairs({ "AutoWallStickSteer", "WallCirclerSimpleSteer", "WallCirclerSteer",
		"AutoPathSteer", "PathAssistSteer" }) do
		pcall(function() game:GetService("RunService"):UnbindFromRenderStep(stepName) end)
	end
	for _, name in ipairs({ "AutoWallStick_Visuals", "PathAssist_Visuals", "WallCircler_Visuals", "AutoPath_Visuals",
		"WallCirclerSimple_Visuals" }) do
		local f = workspace:FindFirstChild(name)
		if f then pcall(function() f:Destroy() end) end
	end
	local pg = player:FindFirstChildOfClass("PlayerGui")
	if pg then
		for _, name in ipairs({ "AutoWallStickHUD", "PathAssistHUD", "WallCirclerHUD", "AutoPathHUD", "WallCirclerSimpleHUD" }) do
			local g = pg:FindFirstChild(name)
			if g then pcall(function() g:Destroy() end) end
		end
	end
end

local controller = {}
_G.AutoWallStickController = controller

------------------------------------------------------------------------
-- CONFIG
------------------------------------------------------------------------
local CONFIG = {
	TOGGLE_KEY = Enum.KeyCode.KeypadOne, -- numpad 1
	SHIFTLOCK_DISABLES = false,    -- true = no sticking while shift lock is on

	-- folders (paths from Workspace) whose parts are completely ignored: never stuck to, never avoided
	IGNORE_PATHS = {
		{ "Map", "Ingame", "Map", "MapBoundaries", "KillerDoors" },
		{ "Map", "Ingame", "Map", "KillerWallNEW" },
	},
	-- the folders above are also ignored by name wherever they turn up (any copy, any case, after reloads),
	-- and so is anything with a name listed here
	IGNORE_NAMES = {},
	RESPECT_COLLISION_GROUP = true, -- anything your character physically passes through is ignored too

	-- sticking
	STICK_DETECT_DISTANCE = 4,     -- walls closer than this (from your center) pull you in
	DESIRED_WALL_DISTANCE = 1.08,  -- center-to-wall target on the straight
	STICK_DOT = 0.18,              -- grabs a wall only if you're not steering away from it more than this (~10 deg)
	BLEND_FROM = 0.1,              -- steering away more than this (~6 deg) it starts easing off...
	LEAVE_DOT = 0.3,               -- ...and lets go past this (~17 deg)
	CURVE_TURN_RATE = 90,          -- turning your camera toward the wall this fast (deg/s) = you're going round it...
	CURVE_EXTRA = 0.35,            -- ...so it forgives this much more "steering away" (camera behind the curve)
	HEAD_ON_DOT = 0.35,            -- less "along" than this = you're pushing into the wall (keeps its side)
	SIDE_MEMORY = 0.6,             -- seconds a picked side is kept while you push into the wall

	-- shortest way past what's in front of you
	ROUTE = true,                  -- false = old behaviour (your camera's lean decides, no corner cutting)
	ROUTE_AHEAD = 12,              -- starts cutting this far before you'd run into it (0 = only once you're at the wall)
	SIDE_CHOSEN_DOT = 0.6,         -- aiming along the wall more than this (~37 deg off straight-in) = you chose the side
	ROUTE_MAX = 40,                -- furthest way round it checks (studs); ends further than this: your lean decides
	ROUTE_LEAN_BONUS = 1,          -- how many studs your lean is worth (only settles near-ties)
	ROUTE_KEEP_ANGLE = 35,         -- turn more than this (deg) and it measures again from where you are
	ROUTE_STEP = 1.5,              -- detail of the check
	ROUTE_RADIUS = 1.0,            -- body size for it: how tightly it shaves corners (clipping them? raise a little)
	ROUTE_CLEAR = 4,               -- must be able to run on this far to count as past it
	-- guide: which way round leads to them
	GUIDE = true,
	GUIDE_PATHS = { { "Players", "Survivors" } }, -- folders (from Workspace): anything in them with a guide counts
	GUIDE_NAME = "Guide",
	GUIDE_RANGE = 200,             -- studs; further away than this doesn't count
	GUIDE_ANGLE = 75,              -- only guides within this many degrees of where you're heading
	GUIDE_REACH = 25,              -- you aim clearly along the wall the other way: it still turns you round the near
	                               -- end if that end is within this many studs (0 = your aim always wins)
	GUIDE_MAX = 65,                -- furthest way round it checks when there's a guide
	GUIDE_CLEAR = 20,              -- open for this far toward them = that way leads there
	ROUTE_FORGET = 0.25,           -- off the wall this long = done with it, next one is a fresh choice
	HUG_LOOKAHEAD = 1.6,           -- forward distance over which to correct a straight-wall gap
	STEER_SMOOTHING = 0.04,        -- seconds (on curves it leads by this much, so it doesn't drift wide)
	GRACE_KEEP_SECONDS = 0.12,     -- keep the last wall this long if it's briefly not seen
	SWITCH_MARGIN = 0.5,           -- another wall must be this much closer to switch to it

	-- small obstacles
	AVOID = true,                  -- along walls
	FREE_AVOID = true,             -- away from walls (step round small things in front of you)
	MAX_OBSTACLE_LENGTH = 8,       -- along a wall: things shorter than this: step out and back in
	FOLLOW_LONG = true,            -- longer low things (a bench): your line runs along their edge (false = left to you)
	MAX_SIDESTEP = 3.5,            -- away from walls: only things you can get round within this get a sidestep
	SMALL_PROP_WIDTH = 4,          -- isolated props fitting this X/Z footprint use ordinary avoidance
	LOOKAHEAD_TIME = 0.5,          -- how far ahead (seconds of running) it looks for things in the way
	MIN_LOOKAHEAD = 3,
	MAX_LOOKAHEAD = 9,
	REACT_SLOPE = 1.0,             -- it starts moving out (offset needed x this) + REACT_MARGIN studs before it
	REACT_MARGIN = 1.5,            -- (the last moment that still gets past smoothly)
	MAX_DETOUR = 6,                -- along walls: furthest out it will move your line
	DETOUR_STEP = 0.25,
	BODY_RADIUS = 1.2,             -- body size for "will I hit it" (your body is ~1; a little margin)
	BODY_HEIGHTS = { 2.0, 3.5 },   -- above your feet
	WALL_GAP = 0.2,                -- bumps/trim sticking out of the wall less than this aren't obstacles
	STEP_UP = 1.2,                 -- rises up to this (stairs, curbs) you just walk up: never obstacles

	-- shift lock speed
	SHIFTLOCK_TURN_BODY = true,    -- turn your body by the script's correction so it's straight-ahead running
	MAX_BODY_TURN = 90,            -- degrees, at most

	-- stuck
	STUCK_SPEED = 1.5,             -- holding a move key but moving slower than this...
	STUCK_TIME = 0.25,             -- ...for this long = stuck (only on the ground, at normal speed)
	MIN_WALKSPEED = 4,             -- slower than this (slowed/stunned by the game): never counts as stuck
	ESCAPE_TIME = 0.35,            -- it goes the open way for up to this long...
	ESCAPE_MIN = 0.12,             -- ...but stops after this if the way you wanted is open again
	ESCAPE_CHECK = 2.5,            -- how far a direction must be clear to count as "open"
	ESCAPE_RADIUS = 1.0,           -- body size for those checks (checked from just behind you: you may be touching)
	ESCAPE_CLEAR = 2,
	UNSTICK_DETOUR = 1.0,          -- stuck on something along a wall: the line also moves out this much...
	UNSTICK_HOLD = 1.0,            -- ...and stays out this long (what snagged you is often invisible to checks)
	JUMP_AFTER_TRIES = 2,          -- still stuck after this many tries: jump

	-- what counts as a wall
	RAY_COUNT = 24,
	WALL_LOW = 1.5,                -- heights above your feet where walls are checked
	WALL_HIGH = 2.75,              -- (shorter than this = not a wall: stairs, curbs, short blocks)
	WALL_SLANT = 0.5,              -- both heights must hit within this of each other (stairs don't)
	WALL_MAX_SLOPE = 75,           -- steeper than this (degrees) = wall; anything you can walk up = floor

	-- testing
	DEBUG_KEY = Enum.KeyCode.F6,   -- overlay: what it's doing + arrows (white = your input, colour = its line)
	LOG_KEY = Enum.KeyCode.F7,     -- prints + copies the last LOG_SECONDS of what it did
	LAP_KEY = Enum.KeyCode.F8,     -- lap timer: press to start, again to stop
	LOG_SECONDS = 4,
	-- speed for moving at an angle to where your body faces (your numbers), for the overlay
	TAX = { { 0, 1 }, { 45, 0.975 }, { 90, 0.925 }, { 180, 0.7 } },
}
controller.Config = CONFIG

------------------------------------------------------------------------
-- STATE
------------------------------------------------------------------------
local running, enabled = true, true
local connections = {}
local char, hrp, humanoid
local TWO_PI = 2 * math.pi
local lastWall = nil            -- { point, part, normal, seen }
local attached = false
local smoothDir = nil
local detour, returnTimer, lastAvoidCheck = 0, 0, 0
local holdLaneUntil = 0
local side, sideTime = nil, 0   -- which way along the wall (+1/-1 relative to the wall's tangent)
local intentTangent, intentInput
local route = nil               -- the measured way round it's running: { side, input, goal, start, past, path, at, ... }
local routeRetry, routeRetryDir = 0, nil -- nothing found: don't measure again until this time (or you turn)
local guideList, guideScanAt = {}, 0 -- { { owner, inst } }
local guideName = nil           -- the one it's going by right now (for the overlay)
local passing = nil             -- { input, untilT }: just cleared something, your own line is open: don't pull you back
local lastPick = nil            -- direction it went along the wall last frame (tells corners from you turning)
local routeText = "-"
local freeSide, freeUntil, freeMove = 0, 0, nil
local stuckTime, stuckTries, freeTime = 0, 0, 0
local escapeDir, escapeUntil, escapeStart, escapeGoal, escapeInput, escapeEarlyOk = nil, 0, 0, nil, nil, false
local bodyTurning = false
local prevMove, inputYawRate = nil, 0       -- how fast your input direction is turning (rad/s)
local lastTarget, targetRate = nil, 0       -- how fast the line is turning (for the curve lead)
local dbg = { dist = nil, away = nil, follow = 0 }
local stats = { escapes = 0, detours = 0, corners = 0, backward = 0, offLine = 0, ignoredHits = 0, routes = 0 }
local pendingEvent = nil

local function event(text)
	pendingEvent = pendingEvent and (pendingEvent .. " | " .. text) or text
end

------------------------------------------------------------------------
-- WHAT RAYS IGNORE (as if it wasn't there): players and anything with a Humanoid, the ignored folders
-- (and everything inside them), anything your character physically passes through, our own visuals
------------------------------------------------------------------------
local VIS_NAME = "AutoWallStick_Visuals"
local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Exclude
params.IgnoreWater = true
params.RespectCanCollide = true -- walk-through decorations don't count

local ignoredChars = {}         -- [model] = true
local ignoredFolders = {}       -- [instance] = true: the ignored folders found in the map
local ignoredParts = setmetatable({}, { __mode = "k" }) -- parts caught by the hit check (belt and braces)
local ownerCache = setmetatable({}, { __mode = "k" })   -- part -> character model, or time it was checked
local ignoreCache = setmetatable({}, { __mode = "k" })  -- part -> ignored folder it's in, or time it was checked
local reported = setmetatable({}, { __mode = "k" })

local function findPath(names)
	local inst = workspace
	for _, name in ipairs(names) do
		inst = inst:FindFirstChild(name)
		if not inst then return nil end
	end
	return inst
end

-- names that are ignored wherever they are (any case): IGNORE_NAMES + the last name of every IGNORE_PATHS
local nameSet = {}
local function rebuildNameSet()
	local set = {}
	for _, n in ipairs(CONFIG.IGNORE_NAMES) do set[string.lower(n)] = true end
	for _, path in ipairs(CONFIG.IGNORE_PATHS) do set[string.lower(path[#path])] = true end
	nameSet = set
end
rebuildNameSet()

-- the collision group of the part of your character that actually bumps into things
local function characterGroup()
	if char then
		for _, n in ipairs({ "HumanoidRootPart", "LowerTorso", "UpperTorso", "Torso" }) do
			local p = char:FindFirstChild(n)
			if p and p:IsA("BasePart") and p.CanCollide then return p.CollisionGroup end
		end
	end
	return "Default"
end

local lastFilterRefresh = 0
local function refreshFilter()
	local list = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p.Character then list[#list + 1] = p.Character end
	end
	for _, path in ipairs(CONFIG.IGNORE_PATHS) do
		local inst = findPath(path) -- looked up every refresh: works when the map reloads
		if inst then ignoredFolders[inst] = true end
	end
	for f in pairs(ignoredFolders) do
		if f.Parent then
			list[#list + 1] = f
			if not reported[f] then
				reported[f] = true
				local n = 0
				for _, d in ipairs(f:GetDescendants()) do
					if d:IsA("BasePart") then n += 1 end
				end
				if f:IsA("BasePart") then n += 1 end
				print(string.format("[AutoWallStick] ignoring %s (%d parts in it)", f:GetFullName(), n))
			end
		else
			ignoredFolders[f] = nil
		end
	end
	for m in pairs(ignoredChars) do
		if m.Parent then list[#list + 1] = m else ignoredChars[m] = nil end
	end
	for part in pairs(ignoredParts) do
		if part.Parent then list[#list + 1] = part else ignoredParts[part] = nil end
	end
	local vis = workspace:FindFirstChild(VIS_NAME)
	if vis then list[#list + 1] = vis end
	params.FilterDescendantsInstances = list
	if CONFIG.RESPECT_COLLISION_GROUP then
		pcall(function() params.CollisionGroup = characterGroup() end)
	end
end

-- every copy already in the map (the map may also load later: see DescendantAdded below)
do
	for _, d in ipairs(workspace:GetDescendants()) do
		if nameSet[string.lower(d.Name)] then ignoredFolders[d] = true end
	end
	refreshFilter()
	for _, path in ipairs(CONFIG.IGNORE_PATHS) do
		if not findPath(path) then
			print("[AutoWallStick] not in the map right now (picked up when it loads): Workspace > "
				.. table.concat(path, " > "))
		end
	end
end

-- the character model (anything with a Humanoid) this part belongs to, if any
local function characterOf(inst)
	local c = ownerCache[inst]
	local now = os.clock()
	if typeof(c) == "Instance" then return c end
	if type(c) == "number" and now - c < 2 then return nil end
	local m = inst:FindFirstAncestorOfClass("Model")
	while m do
		if m:FindFirstChildOfClass("Humanoid") then
			ownerCache[inst] = m
			return m
		end
		m = m:FindFirstAncestorOfClass("Model")
	end
	ownerCache[inst] = now
	return nil
end

-- the ignored folder this part is in (or is), checked up through all its parents by name
local function ignoredFolderOf(inst)
	local c = ignoreCache[inst]
	local now = os.clock()
	if typeof(c) == "Instance" then return c end
	if type(c) == "number" and now - c < 2 then return nil end
	local a = inst
	while a and a ~= workspace and a ~= game do
		if ignoredFolders[a] or nameSet[string.lower(a.Name)] then
			ignoreCache[inst] = a
			return a
		end
		a = a.Parent
	end
	ignoreCache[inst] = now
	return nil
end

-- a hit on something that should be ignored: make sure it's filtered from now on, return true
local function skipHit(inst)
	local f = ignoredFolderOf(inst)
	if f then
		stats.ignoredHits += 1
		ignoredFolders[f] = true
		ignoredParts[inst] = true
		pcall(function() params:AddToFilter({ f, inst }) end)
		return true
	end
	local m = characterOf(inst)
	if m then
		if ignoredChars[m] then
			ignoredParts[inst] = true
			pcall(function() params:AddToFilter(inst) end)
		else
			ignoredChars[m] = true
			pcall(function() params:AddToFilter(m) end)
		end
		return true
	end
	return false
end

-- raycast / spherecast that never stops on anything ignored (it filters it and looks again)
local function cast(origin, dir)
	for _ = 1, 8 do
		local hit = workspace:Raycast(origin, dir, params)
		if not hit then return nil end
		if not skipHit(hit.Instance) then return hit end
	end
	return nil
end

local function sphereCast(origin, radius, dir)
	for _ = 1, 8 do
		local hit = workspace:Spherecast(origin, radius, dir, params)
		if not hit then return nil end
		if not skipHit(hit.Instance) then return hit end
	end
	return nil
end

------------------------------------------------------------------------
-- HELPERS
------------------------------------------------------------------------
local function flat(v)
	return Vector3.new(v.X, 0, v.Z)
end

local function unitFlat(v)
	local f = Vector3.new(v.X, 0, v.Z)
	return f.Magnitude > 1e-3 and f.Unit or Vector3.zero
end

-- rotate a flat vector round the vertical by angle a (radians); signedAngle is its inverse
local function rotateFlat(v, a)
	local c, s = math.cos(a), math.sin(a)
	return Vector3.new(v.X * c - v.Z * s, 0, v.X * s + v.Z * c)
end

local function signedAngle(from, to)
	return math.atan2(from.X * to.Z - from.Z * to.X, from.X * to.X + from.Z * to.Z)
end

local function taxAt(deg)
	local pts = CONFIG.TAX
	for i = 2, #pts do
		if deg <= pts[i][1] then
			local a, b = pts[i - 1], pts[i]
			return a[2] + (b[2] - a[2]) * (deg - a[1]) / (b[1] - a[1])
		end
	end
	return pts[#pts][2]
end

local controls, cameras = nil, nil
pcall(function()
	local ps = player:WaitForChild("PlayerScripts", 5)
	local pm = ps and ps:WaitForChild("PlayerModule", 5)
	if pm then
		local mod = require(pm)
		controls = mod:GetControls()
		pcall(function() cameras = mod:GetCameras() end)
	end
end)

-- What you're pressing (not how fast you're actually going), as a world direction + strength.
-- Uses the game's control module; the raw keys only if that module never reports anything
-- (so when the game freezes your controls, this doesn't move you anyway).
local controlsWork = false
local function getInput()
	local v = Vector3.zero
	if controls then
		local ok, mv = pcall(controls.GetMoveVector, controls)
		if ok and typeof(mv) == "Vector3" then
			v = mv
			if mv.Magnitude > 0.05 then controlsWork = true end
		end
	end
	if not controlsWork and v.Magnitude < 0.05 and not UserInputService:GetFocusedTextBox() then
		local x, z = 0, 0
		if UserInputService:IsKeyDown(Enum.KeyCode.W) or UserInputService:IsKeyDown(Enum.KeyCode.Up) then z -= 1 end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) or UserInputService:IsKeyDown(Enum.KeyCode.Down) then z += 1 end
		if UserInputService:IsKeyDown(Enum.KeyCode.A) or UserInputService:IsKeyDown(Enum.KeyCode.Left) then x -= 1 end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) or UserInputService:IsKeyDown(Enum.KeyCode.Right) then x += 1 end
		v = Vector3.new(x, 0, z)
	end
	local mag = v.Magnitude
	if mag < 0.05 then return nil, 0 end
	local cam = workspace.CurrentCamera
	if not cam then return nil, 0 end
	local look, right = flat(cam.CFrame.LookVector), flat(cam.CFrame.RightVector)
	if look.Magnitude < 1e-3 or right.Magnitude < 1e-3 then return nil, 0 end
	local w = right.Unit * v.X + look.Unit * -v.Z
	if w.Magnitude < 1e-3 then return nil, 0 end
	return w.Unit, math.min(mag, 1)
end

local function isShiftLocked()
	local mlc = cameras and cameras.activeMouseLockController
	if mlc and mlc.GetIsMouseLocked then
		local ok, v = pcall(mlc.GetIsMouseLocked, mlc)
		if ok then return v == true end
	end
	local cam = workspace.CurrentCamera
	return UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter
		and cam ~= nil and (cam.Focus.Position - cam.CFrame.Position).Magnitude > 1.5
end

local function getFeetY()
	local hit = cast(hrp.Position, Vector3.new(0, -12, 0))
	if hit then return hit.Position.Y end
	local offset = (humanoid.RigType == Enum.HumanoidRigType.R6) and 3 or (humanoid.HipHeight + hrp.Size.Y / 2)
	return hrp.Position.Y - offset
end

local function isSteep(hit)
	if not hit then return false end
	local slope = math.min(humanoid.MaxSlopeAngle or 89, CONFIG.WALL_MAX_SLOPE)
	return math.abs(hit.Normal.Y) < math.cos(math.rad(slope))
end

-- This filter is only for identifying walls. Body casts still see trunks and posts.
local propCache = setmetatable({}, { __mode = "k" })
local propQuery = OverlapParams.new()
propQuery.RespectCanCollide = true
local function avoidOnly(part, feetY)
	if not part:IsA("BasePart") then return false end
	local cached = propCache[part]
	local now = os.clock()
	if cached and now < cached.untilT and math.abs(cached.y - feetY) < 1 then return cached.value end
	local prop = false
	local inst = part
	while inst and inst ~= workspace do
		local words = inst.Name:gsub("(%l)(%u)", "%1 %2"):lower()
		for word in words:gmatch("%a+") do
			if word == "tree" or word == "trees" or word == "trunk" then prop = true; break end
		end
		if prop then break end
		inst = inst.Parent
	end
	if not prop then
		local cf, size = part.CFrame, part.Size
		local r, u, f = cf.RightVector, cf.UpVector, cf.LookVector
		local w = math.abs(r.X)*size.X + math.abs(u.X)*size.Y + math.abs(f.X)*size.Z
		local d = math.abs(r.Z)*size.X + math.abs(u.Z)*size.Y + math.abs(f.Z)*size.Z
		if math.max(w, d) <= CONFIG.SMALL_PROP_WIDTH then
			propQuery.FilterDescendantsInstances = params.FilterDescendantsInstances
			propQuery.CollisionGroup = params.CollisionGroup
			local box = CFrame.new(cf.Position.X, feetY + CONFIG.WALL_LOW, cf.Position.Z)
			prop = true
			for _, neighbor in ipairs(workspace:GetPartBoundsInBox(box, Vector3.new(w + 1, 0.4, d + 1), propQuery)) do
				if neighbor ~= part and not skipHit(neighbor) then prop = false; break end
			end
		end
	end
	propCache[part] = { value = prop, y = feetY, untilT = now + 1 }
	return prop
end

------------------------------------------------------------------------
-- WALLS
------------------------------------------------------------------------
-- A real wall from `origin` (only X/Z used) in direction dir: steep, and tall + straight up
-- (blocked at both WALL_LOW and WALL_HIGH at about the same distance). Returns hit, distance.
local function wallFrom(origin, feetY, dir, range)
	local low = cast(Vector3.new(origin.X, feetY + CONFIG.WALL_LOW, origin.Z), dir * range)
	if not isSteep(low) then return nil end
	local d = flat(low.Position - origin).Magnitude
	local high = cast(Vector3.new(origin.X, feetY + CONFIG.WALL_HIGH, origin.Z), dir * (d + CONFIG.WALL_SLANT))
	if not isSteep(high) or avoidOnly(low.Instance, feetY) then return nil end
	return low, d
end

-- Keep the currently followed part when walls are close together.
local function onSameWall(hit)
	return lastWall and hit.Instance == lastWall.part
end

local function findWall(center, feetY, extraRange, lockToLast)
	local range = CONFIG.STICK_DETECT_DISTANCE + 0.5 + (extraRange or 0)
	local n = CONFIG.RAY_COUNT
	local step = TWO_PI / n
	local best, bestD, bestA = nil, math.huge, 0
	local onLast, onLastD = nil, math.huge
	for i = 0, n - 1 do
		local a = i * step
		local hit, d = wallFrom(center, feetY, Vector3.new(math.sin(a), 0, math.cos(a)), range)
		if hit then
			if d < bestD then best, bestD, bestA = hit, d, a end
			if d < onLastD and onSameWall(hit) then onLast, onLastD = hit, d end
		end
	end
	if not best then return nil end
	for _, f in ipairs({ -0.5, -0.25, 0.25, 0.5 }) do -- refine (accurate at corners)
		local a = bestA + f * step
		local hit, d = wallFrom(center, feetY, Vector3.new(math.sin(a), 0, math.cos(a)), range)
		if hit and d < bestD then best, bestD = hit, d end
	end
	-- stay on the wall you're on unless another is clearly closer (no corridor flip-flop);
	-- while going round something / just after a corner, always stay on it
	if onLast and not onSameWall(best) and (lockToLast or onLastD < bestD + CONFIG.SWITCH_MARGIN) then
		best, bestD = onLast, onLastD
	end
	return best, bestD, onLast ~= nil
end

------------------------------------------------------------------------
-- BODY CHECKS
------------------------------------------------------------------------
-- Is what the body check hit just stairs / a curb you walk up? Walks the ground from `from` to just past
-- the contact: every rise must be a step (<= STEP_UP), nothing taller in between, and the contact must
-- be on that ground (not a beam or a table edge above it).
local function climbableHit(from, feetY, dir, hit)
	local reach = math.max(flat(hit.Position - from):Dot(dir) + 0.3, 0.3)
	local prevY, prevP = feetY, flat(from)
	local s = 0.5
	while true do
		s = math.min(s, reach)
		local p = flat(from) + dir * s
		local testY = prevY + CONFIG.STEP_UP + 0.05
		local a = Vector3.new(prevP.X, testY, prevP.Z)
		local b = Vector3.new(p.X, testY, p.Z)
		if cast(a, b - a) then return false end -- something taller than a step
		local g = cast(b, Vector3.new(0, -(CONFIG.STEP_UP + 3), 0))
		if not g then return false end -- a drop / hole: not "just steps"
		prevY, prevP = g.Position.Y, p
		if s >= reach then break end
		s += 0.5
	end
	return hit.Position.Y <= prevY + 0.5
end

-- How far your body can go from `from` along `delta` before hitting something (nil = all clear), and the hit.
-- Knee + waist height; things you can walk on (floor, ramps, stairs, curbs) don't count.
local function bodyCast(from, feetY, delta, radius)
	if delta.Magnitude < 0.05 then return nil end
	radius = radius or CONFIG.BODY_RADIUS
	local dir = flat(delta)
	dir = dir.Magnitude > 1e-3 and dir.Unit or nil
	local best, bestHit = nil, nil
	for _, h in ipairs(CONFIG.BODY_HEIGHTS) do
		local hit = sphereCast(Vector3.new(from.X, feetY + h, from.Z), radius, delta)
		if hit and isSteep(hit) and (not best or hit.Distance < best)
			and not (dir and climbableHit(from, feetY, dir, hit)) then
			best, bestHit = hit.Distance, hit
		end
	end
	return best, bestHit
end

-- body size for checks along a lane this far from the wall: never closer than WALL_GAP to the wall,
-- so trim / seams / tiny bumps on the wall itself don't count as things in your way
local function laneRadius(wallDist)
	return math.clamp(wallDist - CONFIG.WALL_GAP, 0.8, CONFIG.BODY_RADIUS)
end

-- Is direction d open for `len`? Checked from just behind you with your real size, so whatever you're
-- pressed against still counts (a check starting inside it wouldn't see it).
local function isOpen(center, feetY, d, len)
	return not bodyCast(center - d * 0.2, feetY, d * (len + 0.2), CONFIG.ESCAPE_RADIUS)
end

-- Lane k = DESIRED + k from the wall. Clear for `length` ahead, and can you get onto it?
local function laneClear(center, feetY, tangent, rhat, dist, k, length)
	local laneDist = CONFIG.DESIRED_WALL_DISTANCE + k
	local shift = laneDist - dist
	if math.abs(shift) > 0.2 and bodyCast(center, feetY, rhat * shift, laneRadius(math.min(dist, laneDist))) then
		return false
	end
	return bodyCast(center + rhat * shift, feetY, tangent * length, laneRadius(laneDist)) == nil
end

local function smallestClearLane(center, feetY, tangent, rhat, dist, length)
	local k = 0
	while k <= CONFIG.MAX_DETOUR + 1e-6 do
		if laneClear(center, feetY, tangent, rhat, dist, k, length) then return k end
		k += CONFIG.DETOUR_STEP
	end
	return nil
end

-- How long is the thing in your lane (starting hitAt ahead)? nil = longer than MAX_OBSTACLE_LENGTH.
local function obstacleLength(center, feetY, tangent, rhat, dist, hitAt)
	local far = hitAt + CONFIG.MAX_OBSTACLE_LENGTH + 1
	local lane0 = center + rhat * (CONFIG.DESIRED_WALL_DISTANCE - dist)
	local back = bodyCast(lane0 + tangent * far, feetY, -tangent * (far - hitAt + 0.5),
		laneRadius(CONFIG.DESIRED_WALL_DISTANCE))
	if not back then return nil end
	local len = (far - back) - hitAt
	if len > CONFIG.MAX_OBSTACLE_LENGTH then return nil end
	return math.max(len, 0)
end

------------------------------------------------------------------------
-- SIDES, CORNERS, STUCK
------------------------------------------------------------------------
local function releaseWall()
	detour, returnTimer = 0, 0
	intentTangent, intentInput = nil, nil
end

-- GUIDES. Whatever has one in the GUIDE_PATHS folders; looked up a few times a second (people come and go).
-- Position: the Guide itself if it's something with a place in the world, otherwise whoever it's in.
local function placeOf(inst)
	if inst:IsA("BasePart") then return inst.Position end
	if inst:IsA("Attachment") then return inst.WorldPosition end
	if inst:IsA("Model") then
		local root = inst:FindFirstChild("HumanoidRootPart") or inst.PrimaryPart or inst:FindFirstChildWhichIsA("BasePart", true)
		return root and root.Position or nil
	end
	if inst:IsA("ObjectValue") and inst.Value then return placeOf(inst.Value) end
	if inst:IsA("Vector3Value") then return inst.Value end
	return nil
end

local function guidePosition(g)
	local ok, p = pcall(placeOf, g.inst)
	if ok and p then return p end
	ok, p = pcall(placeOf, g.owner)
	if ok and p then return p end
	local part = g.owner:FindFirstChildWhichIsA("BasePart", true)
	return part and part.Position or nil
end

-- the guide to go by: roughly ahead of you, the closest (one straight ahead beats one off to the side)
local function currentGuide(center, move, now)
	guideName = nil
	if not CONFIG.GUIDE then return nil end
	if now >= guideScanAt then
		guideScanAt = now + 0.3
		guideList = {}
		for _, path in ipairs(CONFIG.GUIDE_PATHS) do
			local folder = findPath(path)
			for _, owner in ipairs(folder and folder:GetChildren() or {}) do
				local inst = owner ~= char and owner:FindFirstChild(CONFIG.GUIDE_NAME, true)
				if inst then guideList[#guideList + 1] = { owner = owner, inst = inst } end
			end
		end
	end
	local best, bestScore, found = nil, math.huge, nil
	for _, g in ipairs(guideList) do
		local p = g.inst.Parent and g.owner.Parent and guidePosition(g)
		local d = p and flat(p - center)
		local dist = d and d.Magnitude or 0
		if dist > 3 and dist <= CONFIG.GUIDE_RANGE then
			local dot = move:Dot(d.Unit)
			local score = dist * (2 - dot)
			if dot >= math.cos(math.rad(CONFIG.GUIDE_ANGLE)) and score < bestScore then
				best, bestScore, guideName, found = p, score, g.owner.Name, g
			end
		end
	end
	return best, found
end

-- SHORTEST WAY PAST. Two scouts walk along the obstacle's edge from where you'd run into it, one each way,
-- until they can run straight on past it. They go round outside corners and along inside ones, so a T, L or
-- U shape is measured properly. The path each one leaves is then pulled tight from where you are now (that's
-- the corner cutting) and the one that's really shorter to run wins.
-- Side +1 = left, -1 = right (as seen facing the wall).
local SCOUT_GAP = 0.1 -- kept off the walls (a check that starts touching a part wouldn't see it)

-- returns "past", "lost" (drop, or nothing to follow) or nil (keep going)
local function scoutStep(t, start, goal, past, guide)
	local R, step = CONFIG.ROUTE_RADIUS, CONFIG.ROUTE_STEP
	-- can it run on from here, all the way past the wall you were facing? (or: straight at the guide?)
	local ahead = goal * math.max(past - flat(t.pos - start):Dot(goal), CONFIG.ROUTE_CLEAR)
	if guide then
		ahead = flat(guide - t.pos)
		if ahead.Magnitude < 1 then return "past" end
		ahead = ahead.Unit * math.min(ahead.Magnitude, CONFIG.GUIDE_CLEAR)
	end
	if not bodyCast(t.pos, t.y, ahead, R)
		and not cast(Vector3.new(t.pos.X, t.y + CONFIG.BODY_HEIGHTS[1], t.pos.Z), ahead) then
		return "past"
	end
	-- one step along the edge
	local dir = rotateFlat(t.n, t.side * math.pi / 2)
	local d, hit = bodyCast(t.pos, t.y, dir * step, R)
	local go = d and math.max(d - SCOUT_GAP, 0) or step
	local pos = t.pos + dir * go
	t.len += go
	if hit then
		-- inside corner: carry on along what's in front
		local n = unitFlat(t.pos + dir * d - hit.Position)
		if n.Magnitude < 0.5 then n = -dir end
		t.pos, t.n = pos, n
		t.turns = go < 0.1 and t.turns + 1 or 0
	else
		local toWall = -t.n
		d, hit = bodyCast(pos, t.y, toWall * (step * 1.5 + SCOUT_GAP * 2), R)
		if hit then
			local n = unitFlat(pos + toWall * d - hit.Position)
			if n.Magnitude < 0.5 then n = t.n end
			t.pos, t.n, t.turns = pos + toWall * (d - SCOUT_GAP), n, 0
			t.len += math.abs(d - SCOUT_GAP)
		else
			-- past the end of it: back up to just past the corner, then turn round it
			for _ = 1, 3 do
				go /= 2
				if not bodyCast(pos - dir * go, t.y, toWall * (step * 1.5 + SCOUT_GAP * 2), R) then
					pos -= dir * go
					t.len -= go
				end
			end
			t.pos, t.n = pos, dir
			t.turns += 1
		end
	end
	if t.turns > 4 then return "lost" end
	local ground = cast(Vector3.new(t.pos.X, t.y + 2, t.pos.Z), Vector3.new(0, -10, 0))
	if not ground then return "lost" end -- never send you off an edge
	t.y = ground.Position.Y
	t.path[#t.path + 1] = t.pos
	return nil
end

-- can you run straight from `from` to p? (radius a bit smaller if you're touching something: a check that
-- starts inside a wall wouldn't see it)
local function canReach(from, feetY, p, radius)
	local d = flat(p - from)
	local len = d.Magnitude
	if len < 0.3 then return true end
	if bodyCast(from, feetY, d, radius) then return false end
	if cast(Vector3.new(from.X, feetY + CONFIG.BODY_HEIGHTS[1], from.Z), d) then return false end
	for i = 1, math.floor(len / 3) do -- and there's ground all the way
		local q = from + d * (i * 3 / len)
		if not cast(Vector3.new(q.X, feetY + 2, q.Z), Vector3.new(0, -10, 0)) then return false end
	end
	return true
end

-- the furthest point of the path you can run straight to (after index `at`)
local function furthest(path, at, from, feetY, radius)
	for i = #path, at + 1, -1 do
		if canReach(from, feetY, path[i], radius) then return i end
	end
	return at
end

-- Measures both ways round and starts `route` along the shorter one. Returns its side, or nil if neither end
-- is within reach. start = body position where you'd touch it, n = the face there, goal = the way past it.
local function planRoute(center, feetY, move, start, n, goal, anySide, guide)
	local along0 = move:Dot(Vector3.new(-n.Z, 0, n.X))
	local past = CONFIG.ROUTE_RADIUS + SCOUT_GAP + 2.5
	local scouts = {}
	for i, s in ipairs({ 1, -1 }) do
		local lean = along0 * s
		scouts[i] = { side = s, pos = start, y = feetY, n = n, len = 0, turns = 0, path = { start },
			lean = lean,
			-- the more you lean away from a side, the closer its end has to be
			limit = CONFIG.ROUTE_MAX * (anySide and 1 or 1 - math.clamp(-lean, 0, 0.9)) }
		if guide then
			scouts[i].limit = -lean >= CONFIG.SIDE_CHOSEN_DOT and CONFIG.GUIDE_REACH or CONFIG.GUIDE_MAX
		end
	end
	-- leaning moves the spot you'd hit: the other way can still turn out shorter by up to this much
	local slack = 2 * math.abs(flat(start - center):Dot(Vector3.new(-n.Z, 0, n.X))) + 2
	for _ = 1, 160 do
		local t = nil
		for _, c in ipairs(scouts) do
			if not c.out and not c.done and (not t or c.len < t.len) then t = c end
		end
		if not t then break end
		local r = scoutStep(t, start, goal, past, guide)
		if r == "past" then
			t.done = true
			-- (with a guide, a longer way along the edge can still end up closer to them)
			local more = guide and flat(guide - t.pos).Magnitude or 0
			for _, c in ipairs(scouts) do c.limit = math.min(c.limit, t.len + slack + more) end
		elseif r == "lost" or t.len >= t.limit then
			t.out = true
		end
	end
	if scouts[1].done and scouts[2].done and scouts[1].len < 0.1 and scouts[2].len < 0.1 then
		return nil -- nothing in the way after all
	end
	local best = nil
	for _, t in ipairs(scouts) do
		if t.done then
			local path = t.path
			local toGuide = guide and flat(guide - t.pos)
			local on = goal * CONFIG.ROUTE_CLEAR
			if toGuide then
				on = toGuide.Magnitude > 1e-3 and toGuide.Unit * math.min(toGuide.Magnitude, CONFIG.ROUTE_CLEAR) or Vector3.zero
			end
			path[#path + 1] = t.pos + on
			t.at = furthest(path, 0, center, feetY, CONFIG.ROUTE_RADIUS)
			t.at = math.max(t.at, 1)
			t.cost = flat(path[t.at] - center).Magnitude
			for i = t.at + 1, #path do t.cost += flat(path[i] - path[i - 1]).Magnitude end
			if guide then
				t.cost += flat(guide - path[#path]).Magnitude -- the whole way to them
			else
				t.cost -= flat(path[#path] - start):Dot(goal)
			end
			t.cost -= math.max(t.lean, 0) * CONFIG.ROUTE_LEAN_BONUS
			if not best or t.cost < best.cost then best = t end
		end
	end
	if not best then return nil end
	local other = scouts[1] == best and scouts[2] or scouts[1]
	local function name(t) return t.side > 0 and "LEFT" or "RIGHT" end
	routeText = string.format("%s round it, %s %s", name(best), name(other):lower(),
		other.cost and string.format("is %.1f studs longer", other.cost - best.cost) or "is much longer")
		.. (guide and " (guide: " .. tostring(guideName) .. ")" or "")
	stats.routes += 1
	event("ROUTE " .. routeText)
	route = { side = best.side, input = move, goal = goal, start = start, past = past, path = best.path,
		at = best.at, scanAt = 0,
		-- going by a guide: your own direction has to be open for longer before you get it back (it may only
		-- be open because you're about to slide along the wrong side)
		clear = guide and 12 or CONFIG.ROUTE_CLEAR }
	return best.side
end

-- Same, but by which way round leads to the guide. Returns the side it picked and whether it started a route.
-- (they're on your side of it: no way round needed, just the side toward them). nil = no say in it.
local function planByGuide(center, feetY, move, start, n, now)
	local guide, who = currentGuide(center, move, now)
	if not guide then return nil end
	local to = flat(guide - start)
	if to.Magnitude < 2 then return nil end
	to = to.Unit
	if canReach(start, feetY, start + to * math.min(flat(guide - start).Magnitude, CONFIG.GUIDE_CLEAR), CONFIG.ROUTE_RADIUS) then
		local t = to:Dot(Vector3.new(-n.Z, 0, n.X))
		if math.abs(t) < 0.3 then return nil end
		-- your side, but you're clearly heading the other way along the wall: yours to choose
		if move:Dot(Vector3.new(-n.Z, 0, n.X)) * t < -CONFIG.SIDE_CHOSEN_DOT * math.abs(t) then return nil end
		return t > 0 and 1 or -1, false
	end
	local s = planRoute(center, feetY, move, start, n, to, false, guide)
	if s then route.who, route.whoAngle = who, signedAngle(unitFlat(guide - center), move) end
	return s, s ~= nil
end

-- Something straight ahead of you, before you're at it: start going round it now.
local function planAhead(center, feetY, move, now, skipFace)
	if not CONFIG.ROUTE or CONFIG.ROUTE_AHEAD <= 0 or humanoid.FloorMaterial == Enum.Material.Air then return false end
	if now < routeRetry and routeRetryDir and move:Dot(routeRetryDir) > 0.97 then return false end
	local d, hit = bodyCast(center, feetY, move * CONFIG.ROUTE_AHEAD, CONFIG.ROUTE_RADIUS)
	if not d then return false end
	routeRetry, routeRetryDir = now + 0.15, move
	local contact = center + move * d
	local n = unitFlat(contact - hit.Position)
	local goal, start = move, nil
	-- the face you're looking at (if only your shoulder would clip it, the contact direction will do)
	local eye = cast(Vector3.new(center.X, feetY + CONFIG.BODY_HEIGHTS[1], center.Z), move * (d + 3))
	if eye and isSteep(eye) then
		n = unitFlat(eye.Normal)
	end
	if n.Magnitude < 0.5 or (skipFace and n:Dot(skipFace) > 0.5) then return false end
	start = contact - move * (SCOUT_GAP * 1.5)
	local guideSide, started = planByGuide(center, feetY, move, start, n, now)
	if guideSide then return started end
	if eye and isSteep(eye) then
		if move:Dot(n) > -math.sqrt(1 - CONFIG.SIDE_CHOSEN_DOT ^ 2) then return false end -- you chose the side
		goal = -n
	end
	return planRoute(center, feetY, move, start, n, goal) ~= nil
end

-- Which way along the wall (+1/-1 along tangent0)
local function pickSide(center, feetY, rhat, dist, tangent0, along0, move, now)
	local lean = math.abs(along0)
	local function measured(goal, guideOnly)
		if not CONFIG.ROUTE then return nil end
		if now < routeRetry and routeRetryDir and move:Dot(routeRetryDir) > 0.97 then return nil end
		local lane = CONFIG.ROUTE_RADIUS + SCOUT_GAP
		local start, into = center + rhat * (lane - dist), -move:Dot(rhat)
		-- from where you'd actually run into it, not from the spot nearest to you now
		if into > 0.3 and dist > lane then start += tangent0 * (along0 / into * (dist - lane)) end
		local s = planByGuide(center, feetY, move, start, rhat, now)
		if not s and not guideOnly then s = planRoute(center, feetY, move, start, rhat, goal) end
		if s then
			side, sideTime = s, now
		elseif not guideOnly then
			routeRetry, routeRetryDir = now + 0.15, move
		end
		return s
	end
	if side and now - sideTime < CONFIG.SIDE_MEMORY then
		if along0 * side > -0.15 then
			sideTime = now -- still going that way, or pushing straight in: keep it (no left/right flicker)
			return side
		end
		-- the way you were going is against your input on this wall, but wasn't on the last one: you ran into
		-- an inside corner. Your input points into it from both walls, so go by the shortest way out.
		if lastPick and move:Dot(lastPick) > 0.05 and measured(move) then return side end
	elseif measured(-rhat, lean >= CONFIG.SIDE_CHOSEN_DOT) then
		return side
	end
	if lean >= CONFIG.HEAD_ON_DOT then
		side, sideTime = (along0 > 0) and 1 or -1, now -- you're clearly going one way: that way
		return side
	end
	if side and now - sideTime < CONFIG.SIDE_MEMORY then
		sideTime = now
		return side
	end
	-- no side yet and no end in reach: the open one
	local plusOpen = isOpen(center, feetY, tangent0, CONFIG.ESCAPE_CHECK)
	local minusOpen = isOpen(center, feetY, -tangent0, CONFIG.ESCAPE_CHECK)
	if plusOpen ~= minusOpen then
		side = plusOpen and 1 or -1
	else
		side = (along0 >= 0) and 1 or -1
	end
	sideTime = now
	return side
end

-- Runs the measured way round: always straight at the furthest point of it you can reach. Returns the
-- direction, or nil when it's finished / no longer applies (route is cleared then).
local function followRoute(center, feetY, move, dt, now)
	local r = route
	local keep = math.cos(math.rad(CONFIG.ROUTE_KEEP_ANGLE))
	local turned = move:Dot(r.input) < keep
	if turned and r.who and r.who.inst.Parent and r.who.owner.Parent then
		-- just keeping your camera on the guide while you go round isn't changing your mind
		local p = guidePosition(r.who)
		local to = p and unitFlat(p - center)
		if to and to.Magnitude > 0.5 and move:Dot(rotateFlat(to, r.whoAngle)) >= keep then turned = false end
	end
	if turned then
		route, side, lastPick, routeRetry = nil, nil, nil, 0 -- you turned: measure again / you choose
		event("route dropped (you turned)")
		return nil
	end
	-- your own direction open, all the way past it? then it's yours again
	local togo = (r.past - flat(center - r.start):Dot(r.goal)) / math.max(move:Dot(r.goal), 0.3)
	if canReach(center, feetY, center + move * math.max(togo, r.clear), CONFIG.ROUTE_RADIUS) then
		route = nil
		passing = { input = move, untilT = now + 0.5 }
		event("past it")
		return nil
	end
	local near = lastWall and now - lastWall.seen < 0.1 and flat(center - lastWall.point).Magnitude or math.huge
	local radius = math.clamp(near - 0.03, 0.6, CONFIG.ROUTE_RADIUS)
	local path = r.path
	if now >= r.scanAt then
		r.scanAt = now + 0.05
		r.at = furthest(path, r.at, center, feetY, radius)
	elseif r.at < #path and canReach(center, feetY, path[r.at + 1], radius) then
		r.at += 1
	end
	-- got there, ran past it, or not getting any closer (circling it): on to the next point
	local left = flat(path[r.at] - center).Magnitude
	if r.at ~= r.closeAt then
		r.closeAt, r.close, r.closeT = r.at, left, now
	elseif left < r.close - 0.05 then
		r.close, r.closeT = left, now
	end
	if left < 0.35 or (left < 3 and now - r.closeT > 0.08) then
		if r.at >= #path then
			route = nil -- ran all of it
			return nil
		end
		r.at += 1
	elseif now - r.closeT > 0.6 then
		route, routeRetry = nil, 0 -- getting nowhere: measure again from here
		event("route lost")
		return nil
	end
	local d = flat(path[r.at] - center)
	if d.Magnitude < 1e-3 then return nil end
	if not canReach(center, feetY, path[r.at], 0.6) then
		r.lost = (r.lost or 0) + dt
		if r.lost > 0.15 then
			route, routeRetry = nil, 0 -- pushed off it, or something moved in the way: measure again
			event("route lost")
			return nil
		end
	else
		r.lost = 0
	end
	side, sideTime = r.side, now
	return d.Unit
end

-- Briefly retry the current heading on a stall; obstacle sidesteps are handled separately.
local function startEscape(goal, move, now, why)
	stuckTries += 1
	escapeEarlyOk = stuckTries == 1
	if stuckTries >= CONFIG.JUMP_AFTER_TRIES then
		humanoid.Jump = true
		stuckTries = 0
		why = why .. ", jump"
	end
	escapeDir, escapeGoal, escapeInput = goal, goal, move
	escapeStart, escapeUntil = now, now + CONFIG.ESCAPE_TIME
	stats.escapes += 1
	event("ESCAPE (" .. why .. ")")
end

-- returns stuck?, speed. Only counts on the ground, running, at normal speed (not climbing, not
-- slowed/stunned/anchored by the game), and relative to how hard you're pushing the stick.
local MOVING_STATES = {
	[Enum.HumanoidStateType.Running] = true,
	[Enum.HumanoidStateType.RunningNoPhysics] = true,
}
local function updateStuck(dt, mag)
	local speed = flat(hrp.AssemblyLinearVelocity).Magnitude
	local canStick = not hrp.Anchored and humanoid.WalkSpeed >= CONFIG.MIN_WALKSPEED
		and humanoid.FloorMaterial ~= Enum.Material.Air and MOVING_STATES[humanoid:GetState()] == true
	if not canStick then
		stuckTime = 0
		return false, speed
	end
	local limit = math.min(CONFIG.STUCK_SPEED, 0.3 * humanoid.WalkSpeed * mag)
	if speed < limit then
		stuckTime += dt
		freeTime = 0
		if stuckTime >= CONFIG.STUCK_TIME then
			stuckTime = 0
			return true, speed
		end
	else
		stuckTime = 0
		freeTime += dt
		if freeTime > 0.5 then stuckTries = 0 end
	end
	return false, speed
end

------------------------------------------------------------------------
-- AWAY FROM WALLS: step round small things in front of you
------------------------------------------------------------------------
local function freeMode(center, feetY, move, mag, dt, now)
	local stuck, speed = updateStuck(dt, mag)
	if stuck then
		startEscape(move, move, now, string.format("stuck, no wall, speed %.1f", speed))
		return "escape", move, escapeDir, mag
	end
	if not CONFIG.FREE_AVOID then return "free", move, nil, mag end

	local perp = Vector3.new(-move.Z, 0, move.X)
	local look = math.clamp(humanoid.WalkSpeed * mag * CONFIG.LOOKAHEAD_TIME, CONFIG.MIN_LOOKAHEAD, CONFIG.MAX_LOOKAHEAD)
	if freeSide ~= 0 then
		-- keep stepping round it until the way ahead is clear (or you change direction)
		if now > freeUntil or move:Dot(freeMove) < 0.9 or not bodyCast(center, feetY, move * math.min(look, 3)) then
			freeSide = 0
			return "free", move, nil, mag
		end
		return "sidestep", move, move + perp * freeSide, mag
	end
	local hitAt, hit = bodyCast(center, feetY, move * look)
	if not hitAt then return "free", move, nil, mag end
	-- hitting a face at an angle: a step toward the side it slants away to only puts the hit off, so that side
	-- has to be clear for that much further to count as a way round
	local face = unitFlat(hit.Normal)
	local slant = face:Dot(perp) / math.max(-face:Dot(move), 0.4) -- + = it slants away on the +perp side
	-- small enough to get round? smallest sidestep on either side
	local o = CONFIG.DETOUR_STEP
	while o <= CONFIG.MAX_SIDESTEP + 1e-6 do
		for _, s in ipairs({ 1, -1 }) do
			local start = center + perp * (s * o)
			if not bodyCast(center, feetY, perp * (s * o)) 
					and not bodyCast(start, feetY, move * (hitAt + 2 + math.max(slant * s, 0) * o)) then
				if hitAt <= o * CONFIG.REACT_SLOPE + CONFIG.REACT_MARGIN then
					freeSide, freeUntil, freeMove = s, now + 1.5, move
					event(string.format("SIDESTEP %.1f round something %.1f ahead", o, hitAt))
					return "sidestep", move, move + perp * s, mag
				end
				return "free", move, nil, mag -- not yet: wait until the last moment
			end
		end
		o += CONFIG.DETOUR_STEP
	end
	return "free", move, nil, mag -- too big to step round: that's yours to handle
end

------------------------------------------------------------------------
-- DECIDE: returns mode, your input, the direction to go (nil = leave it to you), strength
------------------------------------------------------------------------
local function decide(dt, now)
	dbg.dist, dbg.away = nil, nil
	local move, mag = getInput()
	if move and prevMove then
		local raw = math.clamp(signedAngle(prevMove, move) / math.max(dt, 1e-3), -10, 10)
		inputYawRate += (raw - inputYawRate) * (1 - math.exp(-dt / 0.15))
	end
	prevMove = move
	if not move then
		inputYawRate = 0
		if attached then releaseWall() end
		attached = false
		freeSide, stuckTime, stuckTries, escapeUntil = 0, 0, 0, 0
		side, route, lastPick, passing, routeRetry = nil, nil, nil, nil, 0 -- you stopped: next time is a fresh choice
		return "idle", nil, nil, 0
	end
	local center = hrp.Position
	local feetY = getFeetY()

	-- Compare world-space player input to the accepted direction of travel.
	-- Remember the input that chose the side even during a gradual camera sweep.
	local onWay = intentTangent and move:Dot(intentTangent) or 0
	local reversed = not route and intentTangent and intentInput
		and onWay < -0.15 and onWay < intentInput:Dot(intentTangent) - 0.12
	if reversed then
		releaseWall()
		lastPick, side, routeRetry = nil, nil, 0
		if lastWall and (onWay < -CONFIG.SIDE_CHOSEN_DOT or not CONFIG.ROUTE) then
			local n = lastWall.normal
			side = move:Dot(Vector3.new(-n.Z, 0, n.X)) >= 0 and 1 or -1
		end -- (otherwise it's a half turn: pickSide measures again)
		sideTime, escapeUntil, freeSide = now, 0, 0
		smoothDir, lastTarget, targetRate = nil, nil, 0
		event("INPUT: reversed along wall")
	end

	-- escaping: keep going the open way (unless you turned, or the way you wanted is open again)
	if now < escapeUntil and escapeDir then
		if move:Dot(escapeInput) < 0.8 then
			escapeUntil = 0
			event("escape cancelled (you turned)")
		elseif escapeEarlyOk and now - escapeStart >= CONFIG.ESCAPE_MIN
			and isOpen(center, feetY, escapeGoal, CONFIG.ESCAPE_CLEAR) then
			escapeUntil = 0
		else
			stuckTime = 0
			return "escape", move, escapeDir, mag
		end
	end

	local prevPart = lastWall and lastWall.part
	local hit, dist, sawLast = findWall(center, feetY, detour, detour > 0)
	if hit then
		lastWall = { point = hit.Position, part = hit.Instance, normal = unitFlat(hit.Normal), seen = now }
		if detour > 0 and not sawLast and hit.Instance ~= prevPart then
			-- the wall you were on is hidden behind what you're going round: that's your wall now
			detour, returnTimer, holdLaneUntil = 0, 0, 0
			event("following what you were going round as the wall")
		end
	elseif lastWall and now - lastWall.seen < CONFIG.GRACE_KEEP_SECONDS then
		dist = flat(center - lastWall.point).Magnitude
	else
		lastWall = nil
	end
	local rhat, away, follow = nil, 0, 0
	if lastWall then
		local signedDist = flat(center - lastWall.point):Dot(lastWall.normal)
		if signedDist > 0 and dist <= CONFIG.STICK_DETECT_DISTANCE + detour then
			rhat, dist = lastWall.normal, signedDist
			away = move:Dot(rhat)
			-- turning your camera toward the wall = you're going round it (even if a bit behind the curve)
			local toward = (signedAngle(move, -rhat) >= 0) and 1 or -1
			follow = math.clamp(inputYawRate * toward / math.rad(CONFIG.CURVE_TURN_RATE), 0, 1)
		end
	end
	dbg.follow = follow

	-- shortest way past something: runs its own line (and cuts the corners)
	local function runRoute()
		local dir = followRoute(center, feetY, move, dt, now)
		if not dir then return nil end
		freeSide, passing = 0, nil
		if attached then releaseWall() end
		attached = false
		dbg.dist, dbg.away = lastWall and dist or nil, nil
		local stuck, speed = updateStuck(dt, mag)
		if stuck then
			route, routeRetry = nil, 0
			startEscape(dir, move, now, string.format("stuck going round, speed %.1f", speed))
			return "escape"
		end
		return "route", dir
	end
	if not route and not (attached and detour > 0) then
		planAhead(center, feetY, move, now, rhat)
	end
	if route then
		local m, d = runRoute()
		if m then return m, move, d or escapeDir, mag end
	end
	if passing then
		if now < passing.untilT and move:Dot(passing.input) > 0.9
			and canReach(center, feetY, center + move * 3, CONFIG.ROUTE_RADIUS) then
			if attached then releaseWall() end
			attached = false
			updateStuck(dt, mag)
			return "free", move, nil, mag
		end
		passing = nil
	end

	local extra = follow * CONFIG.CURVE_EXTRA
	if not rhat or away > (attached and CONFIG.LEAVE_DOT + extra or CONFIG.STICK_DOT + extra) then
		if attached then
			releaseWall()
			attached = false
			event("let go of the wall")
		end
		if side and now - sideTime > CONFIG.ROUTE_FORGET then side, lastPick = nil, nil end
		return freeMode(center, feetY, move, mag, dt, now)
	end
	if not attached then
		attached = true
		event(string.format("on a wall %.1f away: %s", dist, lastWall.part:GetFullName()))
	end
	freeSide = 0

	local tangent0 = Vector3.new(-rhat.Z, 0, rhat.X)
	local along0 = move:Dot(tangent0)
	local tangent = tangent0 * pickSide(center, feetY, rhat, dist, tangent0, along0, move, now)
	-- inside corner: another wall right in front, the way you're going: that one is your wall now
	if detour == 0 then
		local front, frontDist = wallFrom(center, feetY, tangent, CONFIG.DESIRED_WALL_DISTANCE + 0.5)
		local n = front and unitFlat(front.Normal)
		if n and front.Instance ~= lastWall.part and n:Dot(tangent) < -0.7 and move:Dot(n) < CONFIG.STICK_DOT then
			lastPick = tangent
			lastWall = { point = front.Position, part = front.Instance, normal = n, seen = now }
			rhat, dist, away = n, frontDist * -n:Dot(tangent), move:Dot(n)
			tangent0 = Vector3.new(-rhat.Z, 0, rhat.X)
			along0 = move:Dot(tangent0)
			tangent = tangent0 * pickSide(center, feetY, rhat, dist, tangent0, along0, move, now)
			event("inside corner")
		end
	end
	lastPick = tangent
	if not intentTangent or intentTangent:Dot(tangent) < 0.9 or move:Dot(tangent) > 0.25 then
		intentInput = move
	end
	intentTangent = tangent
	local laneDist = CONFIG.DESIRED_WALL_DISTANCE + detour

	dbg.dist, dbg.away = dist, away

	-- Preserve local unstick and jump behavior on the current wall lane.
	local stuck, speed = updateStuck(dt, mag)
	if stuck and CONFIG.ROUTE and stuckTries == 0
		and planRoute(center, feetY, move, center + rhat * (CONFIG.ROUTE_RADIUS + SCOUT_GAP - dist), rhat, move, true) then
		stuckTries = 1 -- wedged: whichever way really leads out (stuck again after this: push / jump as before)
		event("stuck: measured a way out")
		local out = flat(route.path[route.at] - center)
		return "route", move, out.Magnitude > 1e-3 and out or tangent, mag
	end
	if stuck then
		startEscape(tangent, move, now, string.format("stuck on a wall, speed %.1f", speed))
		detour = math.min(detour + CONFIG.UNSTICK_DETOUR, CONFIG.MAX_DETOUR)
		holdLaneUntil = now + CONFIG.ESCAPE_TIME + CONFIG.UNSTICK_HOLD
		return "escape", move, escapeDir, mag
	end

	-- small obstacles in your lane: step the line out at the last moment, only for short things
	local look = math.clamp(humanoid.WalkSpeed * mag * CONFIG.LOOKAHEAD_TIME, CONFIG.MIN_LOOKAHEAD, CONFIG.MAX_LOOKAHEAD)
	if CONFIG.AVOID and now - lastAvoidCheck >= 0.05 then
		lastAvoidCheck = now
		local k = smallestClearLane(center, feetY, tangent, rhat, dist, look) or 0
		if k > detour then
			if detour > 0 then
				detour, returnTimer = k, 0 -- already going round something: widen right away
			else
				local lane0 = center + rhat * (CONFIG.DESIRED_WALL_DISTANCE - dist)
				local hitAt = bodyCast(lane0, feetY, tangent * look, laneRadius(CONFIG.DESIRED_WALL_DISTANCE))
				local len = hitAt and obstacleLength(center, feetY, tangent, rhat, dist, hitAt)
				if hitAt and (len or CONFIG.FOLLOW_LONG) and hitAt <= k * CONFIG.REACT_SLOPE + CONFIG.REACT_MARGIN then
					detour, returnTimer = k, 0
					stats.detours += 1
					event(string.format("DETOUR out %.1f for a %s thing %.1f ahead", k,
						len and string.format("%.1f-long", len) or "long", hitAt))
				end
			end
		elseif k < detour and now >= holdLaneUntil then
			returnTimer += 0.05
			if returnTimer >= 0.12 then
				detour, returnTimer = k, 0 -- the way back in has been clear for a moment
				if k == 0 then event("back in") end
			end
		else
			returnTimer = 0
		end
		laneDist = CONFIG.DESIRED_WALL_DISTANCE + detour
	end

	-- Follow the current wall at the selected lane distance.
	local dir, mode
	local offset = laneDist - dist
	if detour > 0 and offset > 0.2 then
		-- stepping out round something: at least 45 degrees out, so you're clear in time
		dir, mode = tangent * math.clamp(offset, 0.6, CONFIG.HUG_LOOKAHEAD) + rhat * offset, "detour"
	else
		dir, mode = tangent * CONFIG.HUG_LOOKAHEAD + rhat * offset, "hug"
		if offset < -0.05 and bodyCast(center, feetY, dir, laneRadius(laneDist)) then
			dir = tangent * (CONFIG.HUG_LOOKAHEAD * 3) + rhat * offset -- ease in: the sharp line would clip something
		end
	end
	if detour > 0 then
		mode = "detour"
	end
	-- steering away from the wall: hand control back to you gradually
	if away > CONFIG.BLEND_FROM + extra and dir.Magnitude > 1e-3 then
		local w = math.clamp((away - CONFIG.BLEND_FROM - extra) / (CONFIG.LEAVE_DOT - CONFIG.BLEND_FROM), 0, 1)
		dir = dir.Unit * (1 - w) + move * w
	end
	return mode, move, dir, mag
end

------------------------------------------------------------------------
-- STEERING + SHIFT LOCK BODY TURN
------------------------------------------------------------------------
-- `lead`: on a curve the smoothing lags behind the turn and drifts you wide; turn ahead by that lag
-- (only when hugging: the straight-line aims already point ahead)
local function steer(dir, mag, dt, lead)
	dir = flat(dir).Unit
	if smoothDir and smoothDir:Dot(dir) < -0.35 then
		-- Normalized interpolation between opposite vectors can stay pointed
		-- the old way indefinitely at high frame rates.
		smoothDir, lastTarget, targetRate = nil, nil, 0
	end
	if lastTarget then
		local raw = math.clamp(signedAngle(lastTarget, dir) / math.max(dt, 1e-3), -8, 8)
		targetRate += (raw - targetRate) * (1 - math.exp(-dt / 0.1))
	end
	lastTarget = dir
	if smoothDir then
		local b = smoothDir:Lerp(dir, 1 - math.exp(-dt / CONFIG.STEER_SMOOTHING))
		if b.Magnitude > 1e-3 then dir = b.Unit end
	end
	smoothDir = dir
	local out = dir
	if lead then
		out = rotateFlat(dir, math.clamp(targetRate * CONFIG.STEER_SMOOTHING, -0.3, 0.3))
	end
	humanoid:Move(out * mag, false)
	return out
end

-- Shift lock: your body faces the camera, so a correction would be a strafe. Turn the body by exactly
-- the script's correction, so your input keeps the same angle to your body (W stays straight-ahead).
local function turnBody(applied, move, shiftLocked)
	local want = nil
	if CONFIG.SHIFTLOCK_TURN_BODY and shiftLocked and applied and move then
		local cam = workspace.CurrentCamera
		local look = cam and flat(cam.CFrame.LookVector)
		if look and look.Magnitude > 1e-3 then
			local delta = signedAngle(move, applied)
			if math.abs(delta) > math.rad(bodyTurning and 1 or 3) then
				local maxT = math.rad(CONFIG.MAX_BODY_TURN)
				want = rotateFlat(look.Unit, math.clamp(delta, -maxT, maxT))
			end
		end
	end
	if want then
		if not bodyTurning then
			if not humanoid.AutoRotate then return end -- the game has turning switched off: leave it alone
			bodyTurning = true
			humanoid.AutoRotate = false
		end
		local p = hrp.Position
		hrp.CFrame = CFrame.lookAt(p, p + want)
	elseif bodyTurning then
		bodyTurning = false
		humanoid.AutoRotate = true
	end
end

------------------------------------------------------------------------
-- DEBUG OVERLAY, LOG, LAP TIMER
------------------------------------------------------------------------
local LOG_MAX = 400
local logBuf, logN = {}, 0
local lastBackward = false
local hudGui, hudLabel, lastHud = nil, nil, 0
local visFolder, visInput, visSteer, visWall = nil, nil, nil, nil
local lap, laps = nil, {}
local lastFrame = { mode = "idle", dev = 0, speed = 0, tax = 1 }

local MODE_COLORS = {
	hug = Color3.fromRGB(0, 200, 255), detour = Color3.fromRGB(255, 170, 0),
	escape = Color3.fromRGB(255, 60, 60), route = Color3.fromRGB(90, 255, 90), sidestep = Color3.fromRGB(255, 120, 255),
}

local function visPart(color, size, shape)
	local p = Instance.new("Part")
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Material = Enum.Material.Neon
	p.Color = color
	if shape then p.Shape = shape end
	p.Size = size
	p.Parent = visFolder
	return p
end

local function setDebug(on)
	if on and not hudGui then
		local pg = player:FindFirstChildOfClass("PlayerGui")
		if pg then
			hudGui = Instance.new("ScreenGui")
			hudGui.Name = "AutoWallStickHUD"
			hudGui.ResetOnSpawn = false
			hudGui.DisplayOrder = 50
			hudLabel = Instance.new("TextLabel")
			hudLabel.Size = UDim2.fromOffset(560, 190)
			hudLabel.Position = UDim2.new(0, 10, 1, -260)
			hudLabel.BackgroundColor3 = Color3.new(0, 0, 0)
			hudLabel.BackgroundTransparency = 0.35
			hudLabel.TextColor3 = Color3.new(1, 1, 1)
			hudLabel.Font = Enum.Font.Code
			hudLabel.TextSize = 14
			hudLabel.TextXAlignment = Enum.TextXAlignment.Left
			hudLabel.TextYAlignment = Enum.TextYAlignment.Top
			local pad = Instance.new("UIPadding")
			pad.PaddingLeft, pad.PaddingTop = UDim.new(0, 6), UDim.new(0, 4)
			pad.Parent = hudLabel
			hudLabel.Parent = hudGui
			hudGui.Parent = pg
		end
		visFolder = Instance.new("Folder")
		visFolder.Name = VIS_NAME
		visFolder.Parent = workspace
		visInput = visPart(Color3.new(1, 1, 1), Vector3.new(0.1, 0.1, 4))
		visSteer = visPart(MODE_COLORS.hug, Vector3.new(0.18, 0.18, 4))
		visWall = visPart(Color3.fromRGB(255, 220, 0), Vector3.new(0.5, 0.5, 0.5), Enum.PartType.Ball)
		refreshFilter()
	elseif not on and hudGui then
		pcall(function() hudGui:Destroy() end)
		pcall(function() visFolder:Destroy() end)
		hudGui, hudLabel, visFolder = nil, nil, nil
	end
end

local HIDE = CFrame.new(0, -10000, 0)
local function arrow(part, from, dir, len)
	if not dir then
		part.CFrame = HIDE
		return
	end
	part.CFrame = CFrame.lookAt(from + dir * (len / 2), from + dir * len)
end

local function record(now, dt, mode, move, applied)
	local vel = flat(hrp.AssemblyLinearVelocity)
	local speed = vel.Magnitude
	local dev = 0
	if move and applied then
		local d = math.clamp(applied:Dot(move), -1, 1)
		dev = math.deg(math.acos(d))
		stats.offLine += speed * dt * (1 - d)
		local backward = d < -0.05
		if backward then
			stats.backward += 1
			if not lastBackward then event("BACKWARD (" .. mode .. ")") end
		end
		lastBackward = backward
	else
		lastBackward = false
	end
	local tax = 1
	if speed > 1 then
		local facing = flat(hrp.CFrame.LookVector)
		if facing.Magnitude > 1e-3 then
			tax = taxAt(math.deg(math.acos(math.clamp(vel.Unit:Dot(facing.Unit), -1, 1))))
		end
	end
	logN = logN % LOG_MAX + 1
	local e = logBuf[logN] or {}
	logBuf[logN] = e
	e.t, e.mode, e.dev, e.speed, e.dist, e.away, e.detour, e.tax, e.event =
		now, mode, dev, speed, dbg.dist, dbg.away, detour, tax, pendingEvent
	pendingEvent = nil
	lastFrame = e

	if visFolder then
		local base = hrp.Position - Vector3.new(0, 1.5, 0)
		arrow(visInput, base, move, 4)
		arrow(visSteer, base + Vector3.new(0, 0.15, 0), applied, 5)
		visSteer.Color = MODE_COLORS[mode] or Color3.fromRGB(200, 200, 200)
		visWall.CFrame = (attached and lastWall) and CFrame.new(lastWall.point) or HIDE
	end
end

local function fmt(v, f)
	return v and string.format(f, v) or "   -  "
end

local function hudText(now)
	local f = lastFrame
	local lines = {
		string.format("AutoWallStick %s  shift lock %s   F6 hide  F7 copy log  F8 lap",
			enabled and "ON" or "OFF", isShiftLocked() and "yes" or "no"),
		string.format("mode %-8s wall %s  away %s  detour %.2f  round a curve %3d%%", f.mode, fmt(f.dist, "%.2f"),
			fmt(f.away, "%+.2f"), detour, math.floor((dbg.follow or 0) * 100 + 0.5)),
		string.format("speed %4.1f  steered %3d deg off your input   speed vs facing x%.3f",
			f.speed, math.floor(f.dev + 0.5), f.tax),
		string.format("escapes %d  detours %d  backward frames %d  off your line %.1f studs",
			stats.escapes, stats.detours, stats.backward, stats.offLine),
		"way round: " .. (route and routeText or "-"),
		"on: " .. ((attached and lastWall and lastWall.part.Parent) and lastWall.part:GetFullName() or "-"),
	}
	if lap then
		lines[#lines + 1] = string.format("lap %.2fs  %.1f studs  (running, F8 to stop)", now - lap.start, lap.dist)
	end
	if #laps > 0 then
		local parts = {}
		for i = 1, math.min(#laps, 4) do
			parts[i] = string.format("%.2fs %.0f %s", laps[i].t, laps[i].d, laps[i].tag)
		end
		lines[#lines + 1] = "laps: " .. table.concat(parts, " | ")
	end
	return table.concat(lines, "\n")
end

local function dumpLog()
	local now = os.clock()
	local out = {
		string.format("[AutoWallStick log] last %ds, t = seconds before F7. wall = distance to wall, away = + steering away from it,"
			.. " dev = degrees it steered you off your input, x = speed vs facing", CONFIG.LOG_SECONDS),
		string.format("settings: DESIRED %.2f  DETECT %.2f  WALL_LOW %.2f  WALL_HIGH %.2f  shiftlock %s  turnbody %s",
			CONFIG.DESIRED_WALL_DISTANCE, CONFIG.STICK_DETECT_DISTANCE, CONFIG.WALL_LOW, CONFIG.WALL_HIGH,
			tostring(isShiftLocked()), tostring(CONFIG.SHIFTLOCK_TURN_BODY)),
	}
	local prevMode, count = nil, 0
	for i = 1, LOG_MAX do
		local e = logBuf[(logN + i - 1) % LOG_MAX + 1]
		if e and e.t and now - e.t <= CONFIG.LOG_SECONDS then
			count += 1
			if e.event or e.mode ~= prevMode or e.dev > 20 or count % 6 == 0 then
				out[#out + 1] = string.format("%6.2f %-8s spd %4.1f dev %3d x%.3f wall %s away %s det %.1f%s",
					e.t - now, e.mode, e.speed, math.floor(e.dev + 0.5), e.tax, fmt(e.dist, "%.2f"),
					fmt(e.away, "%+.2f"), e.detour, e.event and ("  << " .. e.event) or "")
			end
			prevMode = e.mode
		end
	end
	out[#out + 1] = string.format("totals: escapes %d, ways round picked %d, detours %d, backward frames %d, off your line %.1f studs,"
		.. " ignored hits caught %d", stats.escapes, stats.routes, stats.detours, stats.backward, stats.offLine, stats.ignoredHits)
	local folders = {}
	for f in pairs(ignoredFolders) do folders[#folders + 1] = f:GetFullName() end
	out[#out + 1] = "ignoring: " .. (#folders > 0 and table.concat(folders, ", ") or "(none found!)")
		.. "  collision group: " .. tostring(params.CollisionGroup)
	local text = table.concat(out, "\n")
	print(text)
	local clip = setclipboard or toclipboard
	if type(clip) == "function" and pcall(clip, text) then
		print("[AutoWallStick] log copied to clipboard")
	else
		print("[AutoWallStick] couldn't copy: open the console (F9) and copy it from there")
	end
end

local function toggleLap()
	local now = os.clock()
	if lap then
		local tag = lap.mixed and "MIXED" or (lap.on and "ON" or "OFF")
		table.insert(laps, 1, { t = now - lap.start, d = lap.dist, tag = tag })
		if #laps > 8 then table.remove(laps) end
		print(string.format("[AutoWallStick] lap %.2fs  %.1f studs  script %s", now - lap.start, lap.dist, tag))
		lap = nil
	elseif hrp then
		lap = { start = now, dist = 0, lastPos = hrp.Position, on = enabled, mixed = false }
		setDebug(true)
	end
end

------------------------------------------------------------------------
-- MAIN
------------------------------------------------------------------------
local function onStep(dt)
	if not running then return end
	if not (char and hrp and humanoid and hrp.Parent) or humanoid.Health <= 0 then return end
	local now = os.clock()
	if now - lastFilterRefresh > 1 then
		lastFilterRefresh = now
		refreshFilter()
	end
	if lap then
		local p = hrp.Position
		lap.dist += flat(p - lap.lastPos).Magnitude
		lap.lastPos = p
		if enabled ~= lap.on then lap.mixed = true end
	end

	local shiftLocked = isShiftLocked()
	local mode, move, dir, mag = "off", nil, nil, 0
	if enabled and not (CONFIG.SHIFTLOCK_DISABLES and shiftLocked) then
		mode, move, dir, mag = decide(dt, now)
	else
		if attached then releaseWall() end
		attached, lastWall = false, nil
		side, route, lastPick, passing, routeRetry = nil, nil, nil, nil, 0
		move = getInput()
	end

	local applied = nil
	if dir and flat(dir).Magnitude > 1e-3 then
		applied = steer(dir, mag, dt, mode == "hug" or mode == "detour")
	else
		smoothDir = move -- you're steering yourself: the next correction starts from your direction
		lastTarget, targetRate = nil, 0
	end
	turnBody(applied, move, shiftLocked)
	record(now, dt, mode, move, applied)

	if hudLabel and now - lastHud > 0.1 then
		lastHud = now
		hudLabel.Text = hudText(now)
	end
end

------------------------------------------------------------------------
-- LIFECYCLE
------------------------------------------------------------------------
local function onCharacterAdded(c)
	char = c
	humanoid = c:WaitForChild("Humanoid", 5)
	hrp = c:WaitForChild("HumanoidRootPart", 5)
	lastWall, attached, smoothDir, bodyTurning = nil, false, nil, false
	side, route, lastPick, passing, routeRetry = nil, nil, nil, nil, 0
	releaseWall()
	refreshFilter()
end
if player.Character then task.spawn(onCharacterAdded, player.Character) end
connections[#connections + 1] = player.CharacterAdded:Connect(onCharacterAdded)

local nameSetAt = os.clock()
connections[#connections + 1] = workspace.DescendantAdded:Connect(function(d)
	if os.clock() - nameSetAt > 2 then -- picks up live config edits
		nameSetAt = os.clock()
		rebuildNameSet()
	end
	if nameSet[string.lower(d.Name)] and not ignoredFolders[d] then
		ignoredFolders[d] = true
		pcall(function() params:AddToFilter(d) end)
	end
end)

connections[#connections + 1] = UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed or not running then return end
	if input.KeyCode == CONFIG.TOGGLE_KEY then
		enabled = not enabled
		lastWall, attached = nil, false
		releaseWall()
		if bodyTurning and humanoid then
			bodyTurning = false
			humanoid.AutoRotate = true
		end
		print("[AutoWallStick] " .. (enabled and "on" or "off"))
	elseif input.KeyCode == CONFIG.DEBUG_KEY then
		setDebug(hudGui == nil)
	elseif input.KeyCode == CONFIG.LOG_KEY then
		event("MARK (you pressed F7)")
		dumpLog()
	elseif input.KeyCode == CONFIG.LAP_KEY then
		toggleLap()
	end
end)

-- runs right after the default controls, so our Move wins
local STEP_NAME = "AutoWallStickSteer"
local lastErrorWarn = 0
pcall(function() RunService:UnbindFromRenderStep(STEP_NAME) end)
RunService:BindToRenderStep(STEP_NAME, Enum.RenderPriority.Input.Value + 1, function(dt)
	local ok, err = pcall(onStep, dt)
	if not ok and os.clock() - lastErrorWarn > 2 then
		lastErrorWarn = os.clock()
		warn("[AutoWallStick] " .. tostring(err))
	end
end)

local function cleanup()
	running = false
	pcall(function() RunService:UnbindFromRenderStep(STEP_NAME) end)
	for _, c in ipairs(connections) do
		pcall(function() c:Disconnect() end)
	end
	table.clear(connections)
	if bodyTurning and humanoid then
		pcall(function() humanoid.AutoRotate = true end)
		bodyTurning = false
	end
	setDebug(false)
	if _G.AutoWallStickController == controller then _G.AutoWallStickController = nil end
end
controller.Cleanup = cleanup
controller.Stats = stats
controller.DumpLog = dumpLog

print("[AutoWallStick] running. Numpad 1 = on/off, F6 = debug overlay, F7 = copy log, F8 = lap timer.")
end
