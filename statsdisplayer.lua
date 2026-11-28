-- === START DELAY BOOTSTRAP ===
local START_DELAY = 5

local t0 = os.clock()
while os.clock() - t0 < START_DELAY do
    task.wait()
end
-- === END DELAY BOOTSTRAP ===

-- LocalScript (StarterPlayer > StarterPlayerScripts)
-- Lobby: show full billboard stats
-- Ingame: compact rank badge + colored down arrow with SurvivorWins inside
-- Lobby details within 60 studs; rank remains visible at longer distances
-- Kills last instance
-- Only runs in placeId 18687417158

--========================
-- PLACE CHECK
--========================
if game.PlaceId ~= 18687417158 then
	return
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LP = Players.LocalPlayer
if not LP then return end

--========================
-- CONFIG
--========================
local UPDATE_STATS_INTERVAL = 0.5
local UPDATE_VISUALS_INTERVAL = 0.12
local UPDATE_MODE_INTERVAL = 0.35

local TEXT_SHOW_RADIUS = 60
local DOUBLE_TAP_WINDOW = 0.30

local OFFSET_Y_BILLBOARD = 10.2
local OFFSET_Y_ARROW = 8

local BASE_BB_WIDTH_PX  = 336
local BASE_BB_HEIGHT_PX = 210
local COMPACT_BB_HEIGHT_PX = 58

local BASE_ARROW_WIDTH_PX = 164
local BASE_ARROW_HEIGHT_PX = 126

local REF_DISTANCE = 25
local MIN_SCALE = 0.35
local MAX_SCALE = 1.00
local USE_MAX_DISTANCE = true
local MAX_DISTANCE = 700

local INK = Color3.fromRGB(12, 16, 23)
local WHITE = Color3.fromRGB(243, 247, 255)
local MUTED = Color3.fromRGB(170, 184, 201)
local KILLER_COLOR = Color3.fromRGB(255, 112, 123)
local SURVIVOR_COLOR = Color3.fromRGB(109, 235, 165)

-- Playtime ranks, not a measure of actual skill. Thresholds are unchanged.
local function rank(minDays, maxDays, name, level, r, g, b)
    local accent = Color3.fromRGB(r, g, b)
    return {
        minDays = minDays, maxDays = maxDays,
        name = name, level = level, accent = accent,
        bg = INK:Lerp(accent, 0.13),
    }
end

local TIERS = {
    rank(0, 4, "NEW", 1, 174, 188, 207),
    rank(4, 7, "DEVELOPING", 2, 100, 240, 153),
    rank(7, 11, "EXPERIENCED", 3, 89, 176, 255),
    rank(11, 20, "VETERAN", 4, 197, 132, 255),
    rank(20, math.huge, "ELITE", 5, 255, 209, 97),
}
local UNKNOWN_TIER = rank(0, 0, "UNKNOWN", 0, 132, 147, 162)

--========================
-- KILL LAST
--========================
if _G.StatShowerController and type(_G.StatShowerController.Cleanup) == "function" then
	pcall(function() _G.StatShowerController.Cleanup() end)
end

local ctrl = {
	running = true,
	visible = false, -- Hidden by default
	tabHeld = false,
	pinned = false,
	lastTabPress = nil,
	conns = {},
	perPlayer = {}, -- [player] = { charConn, humConn, diedConn, healthConn, ancestryConn, displayMode, bb, ui, adornee, humanoid }
	accumStats = 0,
	accumVisual = 0,
	accumMode = 0,
	mode = "LOBBY", -- or "INGAME"
}

_G.StatShowerController = ctrl

local function connect(sig, fn)
	local c = sig:Connect(fn)
	table.insert(ctrl.conns, c)
	return c
end

local function safeDisconnect(c)
	if c then pcall(function() c:Disconnect() end) end
end

local function destroyDisplay(pp)
	if not pp then return end
	if pp.bb then
		pcall(function() pp.bb:Destroy() end)
	end
	pp.bb = nil
	pp.ui = nil
	pp.adornee = nil
	pp.displayMode = nil
end

function ctrl.Cleanup()
	ctrl.running = false
	for _, c in ipairs(ctrl.conns) do safeDisconnect(c) end
	ctrl.conns = {}

	for _, pp in pairs(ctrl.perPlayer) do
		safeDisconnect(pp.charConn)
		safeDisconnect(pp.humConn)
		safeDisconnect(pp.diedConn)
		safeDisconnect(pp.healthConn)
		safeDisconnect(pp.ancestryConn)
		destroyDisplay(pp)
	end
	ctrl.perPlayer = {}
end

--========================
-- MODE: LOBBY vs INGAME
--========================
local function getIngameFolder()
	local map = workspace:FindFirstChild("Map")
	return map and map:FindFirstChild("Ingame") or nil
end

local function computeMode()
	local ingame = getIngameFolder()
	if not ingame then
		return "LOBBY" -- fallback
	end
	return (#ingame:GetChildren() > 0) and "INGAME" or "LOBBY"
end

--========================
-- STATS HELPERS
--========================
local function getValue(obj)
	if not obj then return nil end
	if obj:IsA("NumberValue") or obj:IsA("IntValue") then
		return obj.Value
	end
	return nil
end

local function getStats(player)
	local pd = player:FindFirstChild("PlayerData")
	local stats = pd and pd:FindFirstChild("Stats")

	local killerStats = stats and stats:FindFirstChild("KillerStats")
	local survivorStats = stats and stats:FindFirstChild("SurvivorStats")
	local generalStats = stats and stats:FindFirstChild("General")

	local kWins = getValue(killerStats and killerStats:FindFirstChild("KillerWins"))
	local kLoss = getValue(killerStats and killerStats:FindFirstChild("KillerLosses"))

	local sWins = getValue(survivorStats and survivorStats:FindFirstChild("SurvivorWins"))
	local sLoss = getValue(survivorStats and survivorStats:FindFirstChild("SurvivorLosses"))

	local tPlayed = getValue(generalStats and generalStats:FindFirstChild("TimePlayed")) -- seconds
	return kWins, kLoss, sWins, sLoss, tPlayed
end

local function toStr(v) return (v ~= nil) and tostring(v) or "?" end

local function secondsToDHMS(seconds)
	seconds = tonumber(seconds) or 0
	if seconds < 0 then seconds = 0 end
	local days = math.floor(seconds / 86400)
	local rem = seconds - days * 86400
	local hours = math.floor(rem / 3600); rem -= hours * 3600
	local mins = math.floor(rem / 60); rem -= mins * 60
	local secs = math.floor(rem)
	return days, hours, mins, secs
end

local function formatDHMS(d,h,m,s)
	return string.format("%d:%02d:%02d:%02d", d,h,m,s)
end

local function tierForDays(days)
	days = tonumber(days) or 0
	for _, t in ipairs(TIERS) do
		if days >= t.minDays and days < t.maxDays then
			return t
		end
	end
	return TIERS[1]
end

--========================
-- DISTANCE SCALING / VISIBILITY
--========================
local function scaleFromDistance(dist)
	local sc = REF_DISTANCE / math.max(dist, 1e-3)
	return math.clamp(sc, MIN_SCALE, MAX_SCALE)
end

local function localHRP()
	local ch = LP.Character
	return ch and ch:FindFirstChild("HumanoidRootPart") or nil
end

local function withinRadius(pp, radius)
	local my = localHRP()
	if my and pp.adornee then
		return (my.Position - pp.adornee.Position).Magnitude <= radius
	end
	local cam = workspace.CurrentCamera
	if cam and pp.adornee then
		return (cam.CFrame.Position - pp.adornee.Position).Magnitude <= radius
	end
	return false
end

--========================
-- UI BUILDING BLOCKS
--========================
local function rect(parent, name, x, y, w, h, color, transparency)
    local f = Instance.new("Frame")
    f.Name = name
    f.Position = UDim2.fromOffset(x, y)
    f.Size = UDim2.fromOffset(w, h)
    f.BackgroundColor3 = color or INK
    f.BackgroundTransparency = transparency or 0
    f.BorderSizePixel = 0
    f.Parent = parent
    return f
end

local function round(frame, radius)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, radius)
    c.Parent = frame
    return c
end

local function outline(frame, color, thickness, transparency)
    local st = Instance.new("UIStroke")
    st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    st.Color = color
    st.Thickness = thickness
    st.Transparency = transparency or 0
    st.Parent = frame
    return st
end

local function label(parent, name, text, x, y, w, h, size, color, centered)
    local l = Instance.new("TextLabel")
    l.Name = name
    l.BackgroundTransparency = 1
    l.Position = UDim2.fromOffset(x, y)
    l.Size = UDim2.fromOffset(w, h)
    l.Font = Enum.Font.GothamBold
    l.Text = text
    l.TextColor3 = color
    l.TextSize = size
    l.TextXAlignment = centered and Enum.TextXAlignment.Center or Enum.TextXAlignment.Left
    l.TextYAlignment = Enum.TextYAlignment.Center
    l.TextTruncate = Enum.TextTruncate.AtEnd
    l.Parent = parent
    return l
end

local function makeBoard(character, name, w, h, offset)
    local adornee = character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart")
    if not adornee then return nil, nil end
    local bb = Instance.new("BillboardGui")
    bb.Name = name
    bb.Enabled = false
    bb.AlwaysOnTop = true
    bb.Adornee = adornee
    bb.ResetOnSpawn = false
    bb.Size = UDim2.fromOffset(w, h)
    bb.StudsOffsetWorldSpace = Vector3.new(0, offset, 0)
    if USE_MAX_DISTANCE then bb.MaxDistance = MAX_DISTANCE end
    return bb, adornee
end

local function makePips(parent, x, y, width, height, gap)
    local pips = {}
    for i = 1, 5 do
        local pip = rect(parent, "RankPip" .. i, x + (i - 1) * (width + gap), y, width, height, MUTED, 0.8)
        round(pip, 2)
        pips[i] = pip
    end
    return pips
end

local function colorPips(pips, tier)
    for i, pip in ipairs(pips) do
        pip.BackgroundColor3 = tier.accent
        pip.BackgroundTransparency = i <= tier.level and 0 or 0.78
    end
end

local function applyBillboardTheme(ui, tier)
    if ui.currentTier == tier then return end
    ui.currentTier = tier
    ui.frame.BackgroundColor3 = tier.bg
    ui.stroke.Color = tier.accent
    ui.stroke.Thickness = tier.level == 5 and 3 or 2
    ui.stripe.BackgroundColor3 = tier.accent
    ui.rank.Text = tier.name
    ui.rank.TextColor3 = tier.accent
    ui.level.Text = tier.level > 0 and ("TIER " .. tier.level .. " / 5") or "NO DATA"
    ui.level.TextColor3 = tier.accent
    colorPips(ui.pips, tier)
end

--========================
-- UI: LOBBY EXPERIENCE CARD
--========================
local function createBillboardUI(character, tier)
    local bb, adornee = makeBoard(character, "StatShowerBillboard", BASE_BB_WIDTH_PX, BASE_BB_HEIGHT_PX, OFFSET_Y_BILLBOARD)
    if not bb then return nil, nil end

    local frame = rect(bb, "Card", 0, 0, BASE_BB_WIDTH_PX, BASE_BB_HEIGHT_PX, tier.bg, 0.06)
    round(frame, 13)
    local stroke = outline(frame, tier.accent, 2, 0.08)
    local scale = Instance.new("UIScale")
    scale.Parent = frame

    local stripe = rect(frame, "RankStripe", 7, 9, 5, 40, tier.accent)
    round(stripe, 3)
    local rankLabel = label(frame, "ExperienceRank", tier.name, 22, 6, 218, 32, 26, tier.accent, false)
    label(frame, "RankBasis", "PLAYTIME RANK", 23, 37, 205, 14, 11, MUTED, false)
    local level = label(frame, "TierLevel", "", 243, 9, 80, 15, 12, tier.accent, true)
    local pips = makePips(frame, 248, 31, 12, 13, 3)

    local details = rect(frame, "Details", 0, 58, BASE_BB_WIDTH_PX, BASE_BB_HEIGHT_PX - 58, INK, 1)
    local function statPanel(name, x, color)
        local panel = rect(details, name, x, 2, 152, 88, INK, 0.13)
        round(panel, 9)
        outline(panel, color, 1, 0.64)
        label(panel, "Heading", name:upper(), 10, 5, 132, 19, 15, color, false)
        local wins = label(panel, "Wins", "Wins: ?", 10, 27, 132, 24, 18, WHITE, false)
        local losses = label(panel, "Losses", "Losses: ?", 10, 53, 132, 23, 17, MUTED, false)
        return wins, losses
    end
    local kWins, kLoss = statPanel("Killer", 10, KILLER_COLOR)
    local sWins, sLoss = statPanel("Survivor", 174, SURVIVOR_COLOR)
    local footer = rect(details, "PlaytimePanel", 10, 100, 316, 43, INK, 0.16)
    round(footer, 8)
    label(footer, "PlaytimeHeading", "TIME PLAYED", 10, 3, 110, 35, 12, MUTED, false)
    local playtime = label(footer, "PlaytimeValue", "?", 121, 3, 185, 35, 25, WHITE, true)

    local ui = {
        frame = frame, stroke = stroke, scale = scale, stripe = stripe,
        rank = rankLabel, level = level, pips = pips, details = details,
        kWins = kWins, kLoss = kLoss, sWins = sWins, sLoss = sLoss,
        playtime = playtime,
    }
    applyBillboardTheme(ui, tier)
    bb.Parent = character
    return bb, {adornee = adornee, ui = ui}
end

--========================
-- UI: INGAME RANK MARKER
--========================
local function applyArrowTheme(ui, tier)
    if ui.currentTier == tier then return end
    ui.currentTier = tier
    ui.badge.BackgroundColor3 = tier.bg
    ui.stroke.Color = tier.accent
    ui.stroke.Thickness = tier.level == 5 and 3 or 2
    ui.rank.Text = tier.name
    ui.rank.TextColor3 = tier.accent
    ui.arrow.TextColor3 = tier.accent
    colorPips(ui.pips, tier)
end

local function createArrowUI(character, tier)
    local bb, adornee = makeBoard(character, "StatShowerArrow", BASE_ARROW_WIDTH_PX, BASE_ARROW_HEIGHT_PX, OFFSET_Y_ARROW)
    if not bb then return nil, nil end

    local holder = rect(bb, "Marker", 0, 0, BASE_ARROW_WIDTH_PX, BASE_ARROW_HEIGHT_PX, INK, 1)
    local scale = Instance.new("UIScale")
    scale.Parent = holder
    local badge = rect(holder, "RankBadge", 1, 2, 162, 33, tier.bg, 0.04)
    round(badge, 8)
    local stroke = outline(badge, tier.accent, 2, 0.06)
    local rankLabel = label(badge, "Rank", tier.name, 3, 0, 156, 21, 17, tier.accent, true)
    local pips = makePips(badge, 50, 24, 10, 5, 3)

    -- The win count remains inside the down arrow.
    local arrow = label(holder, "DownArrow", "▼", 28, 32, 108, 94, 88, tier.accent, true)
    arrow.Font = Enum.Font.SourceSansBold
    arrow.TextStrokeColor3 = INK
    arrow.TextStrokeTransparency = 0.12
    local num = label(holder, "SurvivorWins", "?", 49, 54, 66, 32, 22, INK, true)
    num.ZIndex = 2
    num.TextScaled = true
    local limit = Instance.new("UITextSizeConstraint")
    limit.MaxTextSize = 24
    limit.MinTextSize = 8
    limit.Parent = num

    local ui = {adornee = adornee, scale = scale, badge = badge, stroke = stroke,
        rank = rankLabel, pips = pips, arrow = arrow, num = num}
    applyArrowTheme(ui, tier)
    bb.Parent = character
    return bb, ui
end

--========================
-- DISPLAY BUILD/SWITCH
--========================
local function getTierFromTimePlayedSeconds(tPlayed)
    local seconds = tonumber(tPlayed)
    if seconds == nil or seconds < 0 then return UNKNOWN_TIER, 0 end
    local d = math.floor(seconds / 86400)
    return tierForDays(d), d
end

local function ensureModeDisplay(plr, pp)
	if not plr.Character or not plr.Character.Parent then
		destroyDisplay(pp)
		return
	end

	-- Detect dead in a robust way
	local humanoid = plr.Character:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health <= 0 then
		destroyDisplay(pp)
		return
	end

	local _, _, sW, _, tPlayed = getStats(plr)
	local tier = getTierFromTimePlayedSeconds(tPlayed)

	if ctrl.mode == "LOBBY" then
		if pp.displayMode ~= "BILLBOARD" then
			destroyDisplay(pp)
			local bb, data = createBillboardUI(plr.Character, tier)
			if not bb or not data then return end
			pp.bb = bb
			pp.bb.Enabled = false
			pp.adornee = data.adornee
			pp.ui = data.ui
			pp.displayMode = "BILLBOARD"
		else
			-- refresh tier colors live
			if pp.ui then
				applyBillboardTheme(pp.ui, tier)
			end
		end
	else
		-- INGAME
		if pp.displayMode ~= "ARROW" then
			destroyDisplay(pp)
			local bb, data = createArrowUI(plr.Character, tier)
			if not bb or not data then return end
			pp.bb = bb
			pp.bb.Enabled = false
			pp.adornee = data.adornee
			pp.ui = data
			pp.displayMode = "ARROW"
		else
			-- refresh arrow color live
			if pp.ui and pp.ui.arrow then
				applyArrowTheme(pp.ui, tier)
			end
		end

		-- update the one number (SurvivorWins) in arrow
		if pp.ui and pp.ui.num then
			pp.ui.num.Text = toStr(sW)
		end
	end
end

--========================
-- UPDATE CONTENT
--========================
local function updateBillboardText(plr, pp)
	if pp.displayMode ~= "BILLBOARD" or not pp.ui then return end

	local kW, kL, sW, sL, t = getStats(plr)

	pp.ui.kWins.Text = "Wins: " .. toStr(kW)
	pp.ui.kLoss.Text = "Losses: " .. toStr(kL)
	pp.ui.sWins.Text = "Wins: " .. toStr(sW)
	pp.ui.sLoss.Text = "Losses: " .. toStr(sL)

	if t ~= nil then
		local d,h,m,s = secondsToDHMS(t)
		pp.ui.playtime.Text = formatDHMS(d,h,m,s)
	else
		pp.ui.playtime.Text = "?"
	end

	-- tier refresh (also affects colors)
	local tier = getTierFromTimePlayedSeconds(t)
	applyBillboardTheme(pp.ui, tier)
end

local function applyVisualScaling(plr, pp)
	if not pp.bb or not pp.adornee or not pp.adornee.Parent then return end

	-- Master visibility toggle. This check prevents the normal update loop
	-- from turning displays back on while they are supposed to be hidden.
	if not ctrl.visible then
		pp.bb.Enabled = false
		return
	end

	local cam = workspace.CurrentCamera
	if not cam then return end

	local dist = (cam.CFrame.Position - pp.adornee.Position).Magnitude
	if USE_MAX_DISTANCE and dist > MAX_DISTANCE then
		pp.bb.Enabled = false
		return
	end
	pp.bb.Enabled = true

	local sc = scaleFromDistance(dist)

    if not pp.ui then return end
    pp.ui.scale.Scale = sc
    if pp.displayMode == "BILLBOARD" then
        -- Collapse distant lobby cards to a compact rank-only header.
        local showDetails = withinRadius(pp, TEXT_SHOW_RADIUS)
        local height = showDetails and BASE_BB_HEIGHT_PX or COMPACT_BB_HEIGHT_PX
        pp.ui.details.Visible = showDetails
        pp.ui.frame.Size = UDim2.fromOffset(BASE_BB_WIDTH_PX, height)
        pp.bb.Size = UDim2.fromOffset(math.floor(BASE_BB_WIDTH_PX * sc + 0.5), math.floor(height * sc + 0.5))
    else
        pp.bb.Size = UDim2.fromOffset(math.floor(BASE_ARROW_WIDTH_PX * sc + 0.5), math.floor(BASE_ARROW_HEIGHT_PX * sc + 0.5))
    end
end

--========================
-- CHARACTER + DEATH HOOKS
--========================
local function hookHumanoidDeath(plr, pp, character)
	-- cleanup old
	safeDisconnect(pp.diedConn)
	safeDisconnect(pp.healthConn)
	safeDisconnect(pp.ancestryConn)
	pp.diedConn, pp.healthConn, pp.ancestryConn = nil, nil, nil
	pp.humanoid = nil

	local hum = character:FindFirstChildOfClass("Humanoid")
	if not hum then
		-- wait a moment for humanoid, but don't hard-freeze the script
		task.spawn(function()
			local h = character:WaitForChild("Humanoid", 4)
			if h and h:IsA("Humanoid") and ctrl.running and plr.Character == character and ctrl.perPlayer[plr] == pp then
				hookHumanoidDeath(plr, pp, character)
			end
		end)
		return
	end

	pp.humanoid = hum

	pp.diedConn = hum.Died:Connect(function()
		destroyDisplay(pp)
	end)

	pp.healthConn = hum.HealthChanged:Connect(function(hp)
		if hp <= 0 then
			destroyDisplay(pp)
		end
	end)

	-- if character leaves workspace (common in custom death systems)
	pp.ancestryConn = character.AncestryChanged:Connect(function(_, parent)
		if not parent then
			destroyDisplay(pp)
		end
	end)
end

--========================
-- PLAYER TRACKING
--========================
local function ensurePlayer(plr)
	if plr == LP then return end
	if ctrl.perPlayer[plr] then return end

	local pp = {
		charConn = nil,
		humConn = nil,
		diedConn = nil,
		healthConn = nil,
		ancestryConn = nil,
		displayMode = nil,
		bb = nil,
		ui = nil,
		adornee = nil,
		humanoid = nil,
	}
	ctrl.perPlayer[plr] = pp

	local function onChar(char)
		destroyDisplay(pp)
		hookHumanoidDeath(plr, pp, char)
		ensureModeDisplay(plr, pp) -- build correct mode display
	end

	pp.charConn = plr.CharacterAdded:Connect(onChar)
	if plr.Character then
		onChar(plr.Character)
	end
end

local function removePlayer(plr)
	local pp = ctrl.perPlayer[plr]
	if not pp then return end
	safeDisconnect(pp.charConn)
	safeDisconnect(pp.humConn)
	safeDisconnect(pp.diedConn)
	safeDisconnect(pp.healthConn)
	safeDisconnect(pp.ancestryConn)
	destroyDisplay(pp)
	ctrl.perPlayer[plr] = nil
end

--========================
-- INIT
--========================
ctrl.mode = computeMode()

for _, plr in ipairs(Players:GetPlayers()) do
	ensurePlayer(plr)
end

connect(Players.PlayerAdded, ensurePlayer)
connect(Players.PlayerRemoving, removePlayer)

--========================
-- SHOW / HIDE (TAB)
--========================
local function refreshVisibility()
    ctrl.visible = ctrl.tabHeld or ctrl.pinned
    for plr, pp in pairs(ctrl.perPlayer) do
        if ctrl.visible then
            ensureModeDisplay(plr, pp)
            updateBillboardText(plr, pp)
            applyVisualScaling(plr, pp)
        elseif pp.bb then
            pp.bb.Enabled = false
        end
    end
end

connect(UserInputService.InputBegan, function(input, gameProcessed)
    if input.KeyCode ~= Enum.KeyCode.Tab then return end
    if UserInputService:GetFocusedTextBox() then return end
    if ctrl.tabHeld then return end
    -- Allow Tab even when the default Roblox player list consumes it.
    local now = os.clock()
    ctrl.tabHeld = true
    if ctrl.lastTabPress and now - ctrl.lastTabPress <= DOUBLE_TAP_WINDOW then
        ctrl.pinned = not ctrl.pinned
        ctrl.lastTabPress = nil
    else
        ctrl.lastTabPress = now
    end
    refreshVisibility()
end)

connect(UserInputService.InputEnded, function(input)
    if input.KeyCode ~= Enum.KeyCode.Tab then return end
    ctrl.tabHeld = false
    refreshVisibility()
end)

connect(UserInputService.WindowFocusReleased, function()
    ctrl.tabHeld = false
    ctrl.lastTabPress = nil
    refreshVisibility()
end)

--========================
-- MAIN LOOP
--========================
connect(RunService.Heartbeat, function(dt)
	if not ctrl.running then return end

	-- mode checks
	ctrl.accumMode += dt
	if ctrl.accumMode >= UPDATE_MODE_INTERVAL then
		ctrl.accumMode = 0
		local newMode = computeMode()
		if newMode ~= ctrl.mode then
			ctrl.mode = newMode
			-- rebuild displays for everyone
			for plr, pp in pairs(ctrl.perPlayer) do
				ensureModeDisplay(plr, pp)
			end
		end
	end

	-- visual scaling & radius visibility
	ctrl.accumVisual += dt
	if ctrl.accumVisual >= UPDATE_VISUALS_INTERVAL then
		ctrl.accumVisual = 0
		for plr, pp in pairs(ctrl.perPlayer) do
			if ctrl.visible then
				ensureModeDisplay(plr, pp)
				applyVisualScaling(plr, pp)
			end
		end
	end

	-- stats text refresh (billboard only; arrow only needs survivor wins, handled in ensureModeDisplay)
	ctrl.accumStats += dt
	if ctrl.accumStats >= UPDATE_STATS_INTERVAL then
		ctrl.accumStats = 0
		for plr, pp in pairs(ctrl.perPlayer) do
			if pp.displayMode == "BILLBOARD" and pp.bb and pp.ui then
				updateBillboardText(plr, pp)
			else
				-- arrow mode: refresh number too in case it changed
				ensureModeDisplay(plr, pp)
			end
		end
	end
end)

print("[StatShower] Loaded. Hold Tab to show; double-tap Tab to pin/unpin. Lobby=billboard, Ingame=arrow(SurvivorWins). Experience ranks redesigned.")
