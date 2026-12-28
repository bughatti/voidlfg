----------------------------------------------------------------------
-- VoidLFG WatchProfiles — manual-keypress-triggered scanner with
-- auto-filter + popup-to-apply on match.
--
-- 12.0.5 ARCHITECTURE (confirmed via taint log + user-provided research,
-- 2026-05-25):
--
-- C_LFGList.Search IS hardware-event protected on retail. A timer-driven
-- background poll is impossible — timer callbacks have no hardware-event
-- status, so Search always blocks (we saw 200 BLOCKED events per click
-- when called from anywhere except a button OnClick / hardware-keypress).
--
-- The legal pattern: SecureActionButtonTemplate + macrotext "/run
-- C_LFGList.Search(...)" + SetOverrideBindingClick. Each physical
-- keypress on the bound key fires ONE Search call. Workflow:
--
--   1. User adds a watch via the Watch Finder panel (M+ level, dungeon,
--      composition, rating thresholds, role)
--   2. User binds a key (e.g. Q, default unset) via slash command
--   3. While farming/grinding/AFK-fishing, user taps the bound key
--      every 10-15 seconds (Blizzard's server-side throttle)
--   4. Each tap triggers a Search; LFG_LIST_SEARCH_RESULTS_RECEIVED
--      fires; our match dispatcher filters and pops a window if any
--      group matches all the watch's criteria
--   5. User clicks Apply in the popup (hardware event) → ApplyToGroup
--
-- Combat lockdown: SetAttribute on a secure button + SetOverrideBindingClick
-- both require not-in-combat. Mutations defer to PLAYER_REGEN_ENABLED.
--
-- GetSearchResultInfo: name/comment/voiceChat are tainted strings
-- (kstringLfgListSearch) — only SetText them via pcall, never format.
-- leaderName/numMembers/activityIDs/scores are clean.
----------------------------------------------------------------------

-- Borders are one screen pixel (tools/cmd/pixelfix, 2026-11-09). WoW snaps each border
-- piece to the pixel grid, and a thin line on a fractional position can snap to 0 px: a side
-- of a box vanishes. VoidPX() asks for one real pixel, and the hook below (installed once, by
-- the first Void addon loaded) turns snapping off on the edges of flat WHITE8X8 borders, like
-- Blizzard's NineSliceUtil.DisableSharpening, so a 1 px line always covers a pixel. It also
-- moves the border 1/8 px up-left: a side sitting exactly on a pixel's middle (a box centred
-- in an odd-width window) covered no pixel and vanished (2026-11-12).
local function VoidPX()
    local s = UIParent and UIParent:GetEffectiveScale()
    if s and s > 0 and PixelUtil and PixelUtil.GetPixelToUIUnitFactor then return PixelUtil.GetPixelToUIUnitFactor() / s end
    return 1
end
if not _G.__VoidBorderHook2 and hooksecurefunc and NineSliceUtil and NineSliceUtil.ApplyLayout then
    _G.__VoidBorderHook2 = true
    local EDGES = { "TopEdge", "BottomEdge", "LeftEdge", "RightEdge",
                    "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner" }
    hooksecurefunc(NineSliceUtil, "ApplyLayout", function(c)
        local i = type(c) == "table" and c.backdropInfo
        local e = i and i.edgeFile
        if type(e) ~= "string" or not e:lower():find("white8x8", 1, true) or (tonumber(i.edgeSize) or 0) > 3 then return end
        for _, k in ipairs(EDGES) do
            local t = c[k]
            if t and t.SetSnapToPixelGrid then
                t:SetSnapToPixelGrid(false)
                t:SetTexelSnappingBias(0)
            end
        end
        -- the corners hold the box's own points; the edges and the background hang off them
        local sc = c.GetEffectiveScale and c:GetEffectiveScale()
        if not (sc and sc > 0 and PixelUtil and PixelUtil.GetPixelToUIUnitFactor) then return end
        local d = PixelUtil.GetPixelToUIUnitFactor() / sc / 8
        for n = 5, 8 do
            local t = c[EDGES[n]]
            if t and t.GetNumPoints and t:GetNumPoints() == 1 then
                local p, rel, rp, x, y = t:GetPoint(1)
                if rel == c then
                    t:ClearAllPoints()
                    t:SetPoint(p, c, rp, (x or 0) - d, (y or 0) + d)
                end
            end
        end
    end)
end
local _, ns = ...   -- ns.MoveSize (VoidMove.lua), for Ctrl + Alt + wheel (12-27)
local mod = VoidLFG:NewModule("WatchProfiles")
local P = VoidLFG.palette

local SNOOZE_SECONDS = 600              -- 10 min, configurable (per-result dedup window)
local MAX_POPUPS = 5                    -- Blizzard's apply queue caps at 5 concurrent
local POPUP_AUTO_DISMISS = 60           -- popup auto-hides after N seconds
local MAX_GROUP_AGE_SECONDS = 30 * 60   -- skip groups older than 30 min (stale listings)

----------------------------------------------------------------------
-- State (all in-memory; durable state lives in VoidLFGDB)
----------------------------------------------------------------------
local secureBtn                  -- SecureActionButtonTemplate frame
local activeCategory             -- which category the current macrotext targets
local pendingMacrotextRebuild    -- true if we tried to rebuild during combat
local pendingKeybindKey          -- key to bind once combat ends
local pendingSearchCategory      -- which category the latest keypress queried
                                 -- (used by event handler to filter matches)
local ourBatchRIDs = {}          -- [resultID] = true — the rids returned in
                                 -- our most recent search. Walled-off via
                                 -- ownership: foreign Searches don't get
                                 -- added unless they fall in our 30s window.
local ourSearchStartedAt = nil   -- GetTime() when we captured ownership;
                                 -- 30s window during which UPDATED events
                                 -- are treated as ours.
local activePopups = {}          -- [resultID] = popupFrame
local popupPool = {}             -- recycled frame pool
-- Its slot in the stack, top-right down. The popups share one size (Ctrl + Alt + wheel over any of them, 12-27), so the
-- step down the screen is its height on screen; offsets are in its own units, hence the / s.
local function PlacePopup(popup)
    local slot = 0
    for i, p in ipairs(popupPool) do
        if p == popup then slot = i - 1; break end
    end
    local s = popup:GetScale()
    popup:ClearAllPoints()
    popup:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -20 / s, (-120 - slot * 106 * s) / s)
end
local activeAppliedRIDs = {}     -- [resultID] = true, cleared on cancel/decline
local resultsCache = {}          -- [watchID][resultID] = lastSeenTime; dedup

-- Forward declarations — AddWatch/RemoveWatch need to call RebuildMacrotext
-- and ApplyKeybind which are defined later in the file.
local RebuildMacrotext, ApplyKeybind

----------------------------------------------------------------------
-- SavedVariables helpers
----------------------------------------------------------------------
local function GetWatches()
    VoidLFGDB = VoidLFGDB or {}
    VoidLFGDB.watches = VoidLFGDB.watches or {}
    return VoidLFGDB.watches
end

local function GetSettings()
    VoidLFGDB = VoidLFGDB or {}
    VoidLFGDB.watchSettings = VoidLFGDB.watchSettings or {
        sound = true,
        chatAlert = true,
        snoozeSeconds = SNOOZE_SECONDS,
        bindKey = nil,  -- e.g. "Q" or "SHIFT-Q" — set via /vui lfg watch bind <key>
    }
    return VoidLFGDB.watchSettings
end

-- Public no-op kept for Core.lua compat (search-box OnTextChanged calls it)
function mod:NoteUserInteract() end

----------------------------------------------------------------------
-- Watch profile shape:
--   {
--     id = "uniq",
--     name = "M+12 Magisters' Terrace",
--     category = 2,                  -- C_LFGList category ID
--     activityIDs = {1234, 1235},    -- one search-call covers many activities
--     minMembers = 1,                -- skip groups with fewer (almost full)
--     role = "DAMAGER" | "TANK" | "HEALER" | "ANY",
--     maxLeaderScoreReq = nil,       -- optional: skip if leader requires score > N
--     enabled = true,
--   }
----------------------------------------------------------------------
-- Profile shape (extended):
--   {
--     id, name, category, activityIDs,
--     role = "DAMAGER" | "TANK" | "HEALER" | "ANY",
--     minMembers = 1,
--     requiredClasses = { ["WARLOCK"] = true, ["HUNTER"] = true, ... },
--     minLeaderRating = 0,
--     minMemberRating = 0,
--     enabled = true,
--   }
function mod:AddWatch(profile)
    if not profile or not profile.category or not profile.activityIDs then
        return nil, "missing required fields"
    end
    local w = GetWatches()
    profile.id = profile.id or ("w" .. tostring(time()) .. tostring(math.random(1000, 9999)))
    profile.enabled = (profile.enabled ~= false)
    profile.minMembers = profile.minMembers or 1
    profile.role = profile.role or "ANY"
    profile.requiredClasses = profile.requiredClasses or {}
    profile.needsLust = profile.needsLust or false  -- OR-of-4 lust classes
    profile.minLeaderRating = profile.minLeaderRating or 0
    profile.minMemberRating = profile.minMemberRating or 0
    profile.minKeyLevel = profile.minKeyLevel or 0  -- 0 = no lower bound
    profile.maxKeyLevel = profile.maxKeyLevel or 0  -- 0 = no upper bound
    profile.allowUnparseableKey = profile.allowUnparseableKey or false
    w[profile.id] = profile
    resultsCache[profile.id] = {}
    RebuildMacrotext()  -- ensure secure button reflects new watch
    return profile.id
end

function mod:RemoveWatch(id)
    local w = GetWatches()
    w[id] = nil
    resultsCache[id] = nil
    RebuildMacrotext()
end

function mod:GetActiveWatches()
    local out = {}
    for id, p in pairs(GetWatches()) do
        if p.enabled then out[#out + 1] = p end
    end
    return out
end

----------------------------------------------------------------------
-- Secure-button infrastructure
--
-- The keypress fires the SearchButton's secure macro, which calls
-- C_LFGList.Search directly with the active category + union of all
-- active watch activityIDs in that category. Server returns groups;
-- LFG_LIST_SEARCH_RESULTS_RECEIVED fires; OnSearchResultsReceived runs
-- the match dispatcher against ALL active watches for the searched
-- category (so one keypress can satisfy multiple watches at once).
----------------------------------------------------------------------

-- Group active watches by category. Returns { [catID] = { activityIDs = {...}, watches = {watch, ...} } }
local function GroupWatchesByCategory()
    local groups = {}
    for _, w in ipairs(mod:GetActiveWatches()) do
        local cat = w.category
        if cat then
            groups[cat] = groups[cat] or { activityIDs = {}, watches = {} }
            groups[cat].watches[#groups[cat].watches + 1] = w
            for _, a in ipairs(w.activityIDs or {}) do
                groups[cat].activityIDs[#groups[cat].activityIDs + 1] = a
            end
        end
    end
    return groups
end

-- Pick the active category: keep the previously-active one if it still has
-- watches; otherwise pick the smallest category ID present.
local function PickActiveCategory(groups)
    if activeCategory and groups[activeCategory] then return activeCategory end
    local pick
    for cat in pairs(groups) do
        if not pick or cat < pick then pick = cat end
    end
    return pick
end

-- Last macrotext we set on the secure button (for diagnosis).
local lastMacrotext = ""

-- Rebuild the secure button's macrotext from current watches.
-- MUST run out of combat (SetAttribute on a SecureActionButton requires it).
-- Assignment form so it binds to the forward-declared local at top of file.
RebuildMacrotext = function()
    if not secureBtn then return end
    if InCombatLockdown() then
        pendingMacrotextRebuild = true
        return
    end
    pendingMacrotextRebuild = false

    local groups = GroupWatchesByCategory()
    activeCategory = PickActiveCategory(groups)

    if not activeCategory then
        secureBtn:SetAttribute("type", "macro")
        secureBtn:SetAttribute("macrotext",
            "/run print('|cff8c8c9eVoidLFG: no active watches \226\128\148 add one in Watch Finder|r')")
        return
    end

    local g = groups[activeCategory]
    -- Restore activityIDs filter — server-side narrowing reduces noise.
    -- Keep MACRO_FIRED print so user sees confirmation in chat.
    local idList = "{" .. table.concat(g.activityIDs, ",") .. "}"
    local mt = ("/run print('|cffffd700[VoidLFG]|r MACRO_FIRED cat=%d'); C_LFGList.Search(%d, nil, nil, nil, nil, nil, %s)"):format(
        activeCategory, activeCategory, idList)
    secureBtn:SetAttribute("type", "macro")
    secureBtn:SetAttribute("macrotext", mt)
    lastMacrotext = mt
    if VoidLFG.Logger then
        VoidLFG.Logger:Log("macrotext", ("set: cat=%d activities=%d"):format(
            activeCategory, #g.activityIDs))
    end
end

-- Diagnostic accessor
function mod:GetLastMacrotext() return lastMacrotext end

-- Apply the configured keybind. Out-of-combat only.
-- Assignment form to bind to the forward-declared local at top of file.
ApplyKeybind = function(key)
    if not key or key == "" then return end
    if InCombatLockdown() then
        pendingKeybindKey = key
        print("|cffff9933VoidLFG:|r in combat — bind queued for combat exit")
        return
    end
    pendingKeybindKey = nil
    if not secureBtn then
        print("|cffff3333VoidLFG:|r secure button not created yet")
        return
    end
    ClearOverrideBindings(secureBtn)
    SetOverrideBindingClick(secureBtn, true, key, secureBtn:GetName())
end

-- Default WoW movement keys — SetOverrideBindingClick can lose to these
-- even with isPriority=true, so warn the user proactively.
local KNOWN_BAD_KEYS = {
    Q = "STRAFE LEFT", W = "MOVE FORWARD", E = "STRAFE RIGHT",
    A = "TURN LEFT",   S = "MOVE BACKWARD", D = "TURN RIGHT",
    SPACE = "JUMP",
}

-- Public: set bind key, persist, and apply.
function mod:SetBindKey(key)
    local s = GetSettings()
    s.bindKey = key
    -- Conflict warning: bare movement keys lose to Blizzard's bindings.
    local conflict = KNOWN_BAD_KEYS[key]
    if conflict then
        print(("|cffff9933VoidLFG WARNING:|r |cff00c7ff%s|r is bound to %s by default and may not trigger the scan. Try |cff00c7ffSHIFT-%s|r, |cff00c7ffBUTTON4|r, or |cff00c7ffF11|r instead."):format(
            key, conflict, key))
    end
    ApplyKeybind(key)
end

-- Public: rebuild macrotext (called when watches change).
function mod:OnWatchesChanged()
    RebuildMacrotext()
end

-- DEPRECATED: secureBtn:Click() programmatic call does NOT preserve HW-event
-- status (confirmed via FORBIDDEN popup). Removing this API. The only way to
-- trigger a scan is a real keypress on the bound key, OR a real mouse click
-- on a SecureActionButton (use mod:GetScanButton() to retrieve it for the UI).
function mod:GetScanButton()
    return secureBtn
end

-- Macrotext side-effect bridge: the macro stores the category in a global
-- (pendingSearchCategory) so OnSearchResultsReceived knows which watches to
-- evaluate. We expose a local accessor so we don't pollute the global ns
-- with anything our event handler can't already see.
_G.pendingSearchCategory = nil  -- written by the macro, read here

----------------------------------------------------------------------
-- Match evaluation — runs in LFG_LIST_SEARCH_RESULTS_RECEIVED handler
----------------------------------------------------------------------
local function RoleSlotOpen(resultID, wantedRole)
    if wantedRole == "ANY" then return true end
    if not C_LFGList.GetSearchResultMemberCounts then return true end
    local ok, counts = pcall(C_LFGList.GetSearchResultMemberCounts, resultID)
    if not ok or not counts then return true end  -- permissive on read failure
    -- 12.0.5 returns multiple field-name variants; try ALL of them.
    -- Old: TANK + NUM_TANKS (compare current vs max).
    -- New: TANK_REMAINING (direct count of open slots).
    -- If NEITHER variant has data, be permissive and accept.
    local function open(roleNow, roleMax, roleRemaining)
        if counts[roleRemaining] then return counts[roleRemaining] > 0 end
        local now = counts[roleNow] or 0
        local max = counts[roleMax] or 0
        if max == 0 then return true end  -- no max info → permissive
        return now < max
    end
    if wantedRole == "TANK"    then return open("TANK", "NUM_TANKS", "TANK_REMAINING") end
    if wantedRole == "HEALER"  then return open("HEALER", "NUM_HEALERS", "HEALER_REMAINING") end
    if wantedRole == "DAMAGER" then return open("DAMAGER", "NUM_DAMAGERS", "DAMAGER_REMAINING") end
    return true
end

-- Evaluate per-member fields for composition + rating filters.
-- Returns (classSet, memberMinScore) — classSet[CLASS_FILENAME] = true.
local function GatherMemberData(resultID, numMembers)
    local classSet = {}
    local minScore = nil
    -- 12.x: GetSearchResultPlayerInfo returns a LfgSearchResultPlayerInfo
    -- table (classFilename, assignedRole, ...). GetSearchResultMemberInfo only
    -- exists as a deprecation shim (loadDeprecationFallbacks). Neither exposes
    -- a per-member dungeon score, so minScore stays nil.
    if not C_LFGList.GetSearchResultPlayerInfo then
        return classSet, nil
    end
    for idx = 1, (numMembers or 0) do
        local ok, pInfo = pcall(C_LFGList.GetSearchResultPlayerInfo, resultID, idx)
        local classFile = ok and type(pInfo) == "table" and pInfo.classFilename
        -- Secret during chat-messaging lockdown: can't be used as a table key.
        if classFile and not (issecretvalue and issecretvalue(classFile)) then
            classSet[classFile] = true
        end
    end
    return classSet, minScore
end

local rejectionDebugCounts  -- {reason = count} — always populated now so
                            -- OnSearchResultsReceived can show breakdown on
                            -- zero-match scans.
local function rejectionReason(reason)
    rejectionDebugCounts = rejectionDebugCounts or {}
    rejectionDebugCounts[reason] = (rejectionDebugCounts[reason] or 0) + 1
end

-- Called at the start of each scan dispatch to reset counts.
local function ResetRejectionCounts() rejectionDebugCounts = {} end

local function ResultMatchesWatch(resultID, watch)
    local cache = resultsCache[watch.id]
    if cache and cache[resultID] then
        local age = GetTime() - cache[resultID]
        if age < GetSettings().snoozeSeconds then
            rejectionReason("dedup-snooze"); return false
        end
    end

    if activeAppliedRIDs[resultID] then
        rejectionReason("already-applied"); return false
    end

    -- Cross-check Blizzard's authoritative list of pending applications.
    -- Covers the case where activeAppliedRIDs got cleared but the app is
    -- still alive server-side (or where we missed setting the flag).
    if C_LFGList.GetApplications then
        local apps = C_LFGList.GetApplications()
        if type(apps) == "table" then
            for _, appID in ipairs(apps) do
                if appID == resultID then
                    activeAppliedRIDs[resultID] = true  -- self-heal
                    rejectionReason("already-applied-bliz"); return false
                end
            end
        end
    end

    local ok, info = pcall(C_LFGList.GetSearchResultInfo, resultID)
    if not ok or not info then
        rejectionReason("info-unavailable"); return false
    end

    -- Stale-group filter: skip groups created more than MAX_GROUP_AGE seconds ago.
    -- Most usable pugs are listed within the past 5-15 min; anything older has
    -- either filled, been abandoned, or kept the same listing across multiple
    -- failed attempts. Filters out the "I saw this 30 min ago" complaint.
    local groupAge = info.age or 0
    if groupAge > MAX_GROUP_AGE_SECONDS then
        rejectionReason("group-too-old"); return false
    end
    -- group-full check. When info.maxMembers is 0 (Blizzard hasn't pushed
    -- listing data yet), fall back to the activity's maxNumPlayers from
    -- GetActivityInfoTable — M+ activities are always 5, raids 10-30.
    -- This ensures actually-full groups (5/5 M+) get filtered even when
    -- the listing's max isn't reported.
    local maxM = info.maxMembers or 0
    if maxM == 0 then
        local acts = info.activityIDs
        local firstAct = (type(acts) == "table" and acts[1]) or info.activityID
        if firstAct then
            local ai = C_LFGList.GetActivityInfoTable(firstAct)
            if ai then maxM = ai.maxNumPlayers or 0 end
        end
    end
    if maxM > 0 and (info.numMembers or 0) >= maxM then
        rejectionReason("group-full"); return false
    end
    if (info.numMembers or 0) < (watch.minMembers or 1) then
        rejectionReason("too-few-members"); return false
    end

    if not RoleSlotOpen(resultID, watch.role) then
        rejectionReason("no-role-slot:" .. tostring(watch.role)); return false
    end

    if watch.minLeaderRating and watch.minLeaderRating > 0 then
        local lScore = info.leaderOverallDungeonScore or 0
        if lScore < watch.minLeaderRating then
            rejectionReason("leader-score-too-low"); return false
        end
    end

    -- Key level filter (M+): parses key level from group title or comment.
    -- Tries multiple patterns since groups don't all use "+N" format:
    --   "+12 Relajado"  → 12 (with +)
    --   "12 chill"      → 12 (digits at start)
    --   "M+10"          → 10 (after M+)
    --   "fun key 15"    → 15 (any standalone 2-digit number)
    -- info.name is tainted in 12.0.5 but string.match is safe on it.
    local hasKeyFilter = (watch.minKeyLevel and watch.minKeyLevel > 0)
                      or (watch.maxKeyLevel and watch.maxKeyLevel > 0)
    if hasKeyFilter then
        local parsedLevel = 0
        pcall(function()
            local function parse(s)
                if not s then return nil end
                -- Try patterns in priority order
                local m = s:match("%+(%d+)")           -- "+12"
                      or s:match("[Mm]%+%s*(%d+)")     -- "M+12" / "m+12"
                      or s:match("^(%d+)%D")           -- "12 chill" — leading digits
                      or s:match("^(%d+)$")            -- bare "12"
                      or s:match("%s(%d%d)%s")         -- " 12 " — 2-digit in middle
                      or s:match("%s(%d%d)$")          -- " 12" — 2-digit at end
                if m then return tonumber(m) end
                return nil
            end
            local lvl = parse(info.name) or parse(info.comment)
            if lvl then parsedLevel = lvl end
        end)
        -- Distinguish "we couldn't parse" from "we parsed but it's too low".
        -- Many pug titles ("gearing alts", "PST inv", "lfg") have no key
        -- number at all. Those default-reject (we can't know if it's a +5
        -- or +20), but the user might want to permit them via a future
        -- option. Different rejection reason for clarity.
        if parsedLevel == 0 then
            if watch.allowUnparseableKey then
                -- User opted in: accept groups whose key level we can't
                -- determine from the title. Don't reject on key check.
            else
                rejectionReason("key-unparseable (title has no number)")
                return false
            end
        else
            -- We parsed a value, apply min/max bounds.
            if watch.minKeyLevel and watch.minKeyLevel > 0 and parsedLevel < watch.minKeyLevel then
                rejectionReason("key-too-low:found+" .. parsedLevel); return false
            end
            if watch.maxKeyLevel and watch.maxKeyLevel > 0 and parsedLevel > watch.maxKeyLevel then
                rejectionReason("key-too-high:found+" .. parsedLevel); return false
            end
        end
    end

    local needComp = watch.requiredClasses and next(watch.requiredClasses) ~= nil
    local needLust = watch.needsLust == true
    local needMemberRating = watch.minMemberRating and watch.minMemberRating > 0
    if needComp or needLust or needMemberRating then
        local memberClasses, minScore = GatherMemberData(resultID, info.numMembers)
        if needComp then
            -- AND-logic: every listed class must appear somewhere in the group.
            for classFile, required in pairs(watch.requiredClasses) do
                if required and not memberClasses[classFile] then
                    rejectionReason("missing-class:" .. classFile); return false
                end
            end
        end
        if needLust then
            -- OR-logic: ANY of the 4 lust providers satisfies the requirement.
            local LUST_OK = memberClasses.SHAMAN or memberClasses.MAGE
                         or memberClasses.HUNTER or memberClasses.EVOKER
            if not LUST_OK then
                rejectionReason("no-lust"); return false
            end
        end
        if needMemberRating and minScore and minScore < watch.minMemberRating then
            rejectionReason("member-score-too-low"); return false
        end
    end

    return true
end

-- Toggle debug mode: enabling tells OnSearchResultsReceived to track and
-- print rejection reasons after each scan. Auto-disables after one scan.
function mod:EnableDebugOnce()
    rejectionDebugCounts = {}
end

----------------------------------------------------------------------
-- Popup queue / pool
----------------------------------------------------------------------
local function AcquirePopup()
    -- Try to reuse a hidden frame from the pool
    for i, p in ipairs(popupPool) do
        if not p:IsShown() then return p end
    end
    -- Cap simultaneous popups
    local visible = 0
    for _, p in ipairs(popupPool) do
        if p:IsShown() then visible = visible + 1 end
    end
    if visible >= MAX_POPUPS then return nil end
    -- Compact popup so 5 fit vertically on screen (5 × 105 + gaps ≈ 580px).
    local p = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
    p:SetSize(280, 100)
    p:SetFrameStrata("DIALOG")
    p:EnableMouse(true)
    p:SetMovable(true)
    p:RegisterForDrag("LeftButton")
    p:SetScript("OnDragStart", p.StartMoving)
    p:SetScript("OnDragStop", p.StopMovingOrSizing)
    -- Ctrl + Alt + mouse wheel resizes it, and every other popup with it (one size, kept), then the stack is laid again
    if ns.MoveSize then
        ns.MoveSize(p, { db = function() VoidLFGDB = VoidLFGDB or {} return VoidLFGDB end, key = "watchPopups",
            onSized = function(self)
                local s = self:GetScale()
                for _, o in ipairs(popupPool) do
                    if o ~= self and math.abs(o:GetScale() - s) > 0.001 then o:SetScale(s) end
                    if o:IsShown() then PlacePopup(o) end
                end
            end })
    end
    p:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Buttons\\WHITE8x8",
        edgeSize = VoidPX(),
    })
    p:SetBackdropColor(0.04, 0.05, 0.08, 0.97)
    p:SetBackdropBorderColor(P.accent[1], P.accent[2], P.accent[3], 0.95)

    -- Close (X) — top-right corner, doubles as snooze
    p.close = CreateFrame("Button", nil, p, "UIPanelCloseButton")
    p.close:SetSize(20, 20)
    p.close:SetPoint("TOPRIGHT", 2, 2)
    p.close:SetScript("OnClick", function()
        if p._resultID and p._watchID then
            resultsCache[p._watchID] = resultsCache[p._watchID] or {}
            resultsCache[p._watchID][p._resultID] = GetTime()
        end
        p:Hide()
    end)

    -- Group name (top line, tainted-safe SetText)
    p.gname = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    p.gname:SetPoint("TOPLEFT", 8, -6)
    p.gname:SetPoint("RIGHT", -22, 0)
    p.gname:SetJustifyH("LEFT")
    p.gname:SetWordWrap(false)
    p.gname:SetTextColor(1, 1, 1)

    -- Leader line
    p.leader = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.leader:SetPoint("TOPLEFT", 8, -22)
    p.leader:SetPoint("RIGHT", -8, 0)
    p.leader:SetJustifyH("LEFT")
    p.leader:SetWordWrap(false)
    p.leader:SetTextColor(0.7, 0.85, 1)

    -- Stats line (members + roles + score, all in one row)
    p.stats = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.stats:SetPoint("TOPLEFT", 8, -38)
    p.stats:SetPoint("RIGHT", -8, 0)
    p.stats:SetJustifyH("LEFT")
    p.stats:SetWordWrap(false)
    p.stats:SetTextColor(0.6, 0.8, 1)

    -- Apply / Snooze / Dismiss buttons — smaller, fit in one row
    p.apply = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
    p.apply:SetSize(80, 22)
    p.apply:SetPoint("BOTTOMLEFT", 8, 6)
    p.apply:SetText("Apply")

    p.snooze = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
    p.snooze:SetSize(60, 22)
    p.snooze:SetPoint("LEFT", p.apply, "RIGHT", 4, 0)
    p.snooze:SetText("Snooze")
    p.snooze:SetScript("OnClick", function()
        if p._resultID and p._watchID then
            resultsCache[p._watchID] = resultsCache[p._watchID] or {}
            resultsCache[p._watchID][p._resultID] = GetTime()
        end
        p:Hide()
    end)

    p.dismiss = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
    p.dismiss:SetSize(60, 22)
    p.dismiss:SetPoint("BOTTOMRIGHT", -8, 6)
    p.dismiss:SetText("Dismiss")
    p.dismiss:SetScript("OnClick", function() p:Hide() end)

    popupPool[#popupPool + 1] = p
    return p
end

local function ShowPopupForMatch(resultID, watch)
    local popup = AcquirePopup()
    if not popup then
        if VoidLFG.Logger then
            VoidLFG.Logger:Log("popup", "cap reached (MAX_POPUPS=" .. MAX_POPUPS .. ")")
        end
        return
    end
    if VoidLFG.Logger then
        VoidLFG.Logger:Log("popup", ("acquired rid=%d watch=%s"):format(
            resultID, watch.id and watch.id:sub(1, 6) or "?"))
    end

    local info = C_LFGList.GetSearchResultInfo(resultID)
    if not info then return end

    popup._resultID = resultID
    popup._watchID = watch.id

    -- Position: stack downward from top-right
    local visibleIdx = 0
    for _, p in ipairs(popupPool) do
        if p:IsShown() and p ~= popup then visibleIdx = visibleIdx + 1 end
    end
    popup:ClearAllPoints()
    -- STABLE slot positioning: each popup's slot = its index in popupPool.
    -- This avoids overlap when popups are dismissed mid-list and new
    -- matches arrive (previously used "count of other visible" which caused
    -- the new popup to land on top of an existing one).
    PlacePopup(popup)

    -- Resolve the dungeon name from activityIDs[1] — CLEAN (from
    -- GetActivityInfoTable), safe to format.
    -- NOTE: for M+ activities, shortName is the GENERIC "Mythic+" (category
    -- name); fullName has the actual dungeon ("Mythic+ Pit of Saron").
    -- Prefer fullName then strip the generic "Mythic+" prefix + the
    -- "(Mythic Keystone)" suffix so we end up with just the dungeon name.
    local dungeonName = ""
    local acts = info.activityIDs
    local firstAct = (type(acts) == "table" and acts[1]) or info.activityID
    if firstAct then
        local ai = C_LFGList.GetActivityInfoTable(firstAct)
        if ai then
            dungeonName = ai.fullName or ai.shortName or ""
            dungeonName = dungeonName:gsub("%s*%(Mythic Keystone%)%s*", "")
            dungeonName = dungeonName:gsub("^Mythic%+%s*", "")
            dungeonName = dungeonName:gsub("^Mythic Plus%s*", "")
            dungeonName = dungeonName:gsub("^%s+", ""):gsub("%s+$", "")
        end
    end

    -- Top line: dungeon name in cyan. CLEAN string — safe to format/concat.
    popup.gname:SetText(("|cff00c7ff%s|r"):format(dungeonName ~= "" and dungeonName or "?"))

    -- Middle line: the leader-typed group title. TAINTED string — must
    -- SetText alone, no concat/format. We accept that we can't prefix it
    -- with anything.
    pcall(function() popup.leader:SetText(info.name or "Unknown") end)

    -- Stats line: leader + members + leader IO score. No T/H/D breakdown.
    -- All sources are CLEAN (leaderName per research, numbers are numbers).
    local score = info.leaderOverallDungeonScore or 0
    local scoreText = score > 0 and ("|cffffd700IO %d|r"):format(score) or "|cff8c8c9eno IO|r"
    popup.stats:SetText(("%s   %d/%d   %s"):format(
        tostring(info.leaderName or "?"),
        info.numMembers or 0, info.maxMembers or 5,
        scoreText))

    -- Pooled frame: reset Apply state left over from a previous match.
    popup.apply:Enable()
    popup.apply:SetText("Apply")

    -- Wire Apply button — this OnClick IS the hardware event
    popup.apply:SetScript("OnClick", function()
        -- Resolve role from watch (or auto-pick from spec if "ANY")
        local role = watch.role
        if role == "ANY" then
            local _, _, classID = UnitClass("player")
            local specIdx = GetSpecialization and GetSpecialization() or 0
            local r = specIdx > 0 and GetSpecializationRole and GetSpecializationRole(specIdx)
            role = r or "DAMAGER"
        end
        local isTank = (role == "TANK")
        local isHealer = (role == "HEALER")
        local isDPS = (role == "DAMAGER")

        -- Make sure Blizzard's stored role is in sync (some calls reject otherwise)
        pcall(SetLFGRoles, false, isTank, isHealer, isDPS)

        -- CRITICAL: 12.0.5 signature is (resultID, tank, healer, dps) — 4 args,
        -- NO note. Passing "" as 2nd arg got interpreted as tank=true (Lua
        -- truthy), so every apply went as Tank regardless of selection.
        local ok2, err = pcall(C_LFGList.ApplyToGroup, resultID, isTank, isHealer, isDPS)
        if ok2 then
            activeAppliedRIDs[resultID] = true
            popup.apply:Disable()
            popup.apply:SetText("Applied!")
            print("|cff00c7ffVoidLFG:|r Applied to match.")
            C_Timer.After(2, function()
                if popup._resultID == resultID then popup:Hide() end
            end)
        else
            print("|cffff3333VoidLFG:|r Apply failed: " .. tostring(err))
        end
    end)

    -- Mark seen so we don't re-popup the same result on next tick
    resultsCache[watch.id] = resultsCache[watch.id] or {}
    resultsCache[watch.id][resultID] = GetTime()

    -- Auto-dismiss after timeout
    C_Timer.After(POPUP_AUTO_DISMISS, function()
        if popup:IsShown() and popup._resultID == resultID then popup:Hide() end
    end)

    popup:Show()

    -- Alerts
    local s = GetSettings()
    if s.sound then
        PlaySound(SOUNDKIT and SOUNDKIT.READY_CHECK or 8960)
    end
    if s.chatAlert then
        -- info.name is a tainted (kstringLfgListSearch) string — never feed it
        -- to format(). Print the safe parts via format() and append the name
        -- via a separate AddMessage call which can take a tainted string as-is.
        local watchLabel = watch.name or "watch"
        print(("|cff00c7ff[VoidLFG]|r Match for %s (leader %s)"):format(
            tostring(watchLabel), tostring(info.leaderName or "?")))
        pcall(function()
            DEFAULT_CHAT_FRAME:AddMessage("    Group: " .. info.name, 0.7, 0.85, 1)
        end)
    end
    if FlashClientIcon then pcall(FlashClientIcon) end
end

----------------------------------------------------------------------
-- Event handler
----------------------------------------------------------------------
local function OnSearchResultsReceived(isIncremental)
    -- Capture category via the hook (set by hooksecurefunc on Search).
    if _G.pendingSearchCategory then
        activeCategory = _G.pendingSearchCategory
        _G.pendingSearchCategory = nil
    end
    if not activeCategory then return end  -- no scan has happened yet

    -- PAUSE checks
    if IsInGroup() then
        if VoidLFG.Logger then VoidLFG.Logger:Log("pause", "in group") end
        if not mod._loggedGroupPause then
            print("|cff00c7ff[VoidLFG]|r scan paused \226\128\148 you're in a group.")
            mod._loggedGroupPause = true
        end
        return
    end
    if C_LFGList.HasActiveEntryInfo and C_LFGList.HasActiveEntryInfo() then
        if VoidLFG.Logger then VoidLFG.Logger:Log("pause", "listed as leader") end
        if not mod._loggedListingPause then
            print("|cff00c7ff[VoidLFG]|r scan paused \226\128\148 you're listed as a group leader.")
            mod._loggedListingPause = true
        end
        return
    end
    mod._loggedGroupPause = nil
    mod._loggedListingPause = nil

    -- Pull current results from the server. GetSearchResults returns ALL
    -- results unconditionally (no filter dependency); fall back if it errors.
    local ok, _, rids = pcall(C_LFGList.GetSearchResults)
    if not ok or not rids or #rids == 0 then
        ok, _, rids = pcall(C_LFGList.GetFilteredSearchResults)
    end
    if not rids or #rids == 0 then return end

    if VoidLFG.Logger then
        VoidLFG.Logger:Log("event", ("SEARCH_RESULTS_%s cat=%d rids=%d"):format(
            isIncremental and "UPDATED" or "RECEIVED", activeCategory, #rids))
    end

    ResetRejectionCounts()
    local resultIDs = rids

    -- Count of active watches matching activeCategory (sanity-check)
    local activeWatchCount = 0
    for _, watch in ipairs(mod:GetActiveWatches()) do
        if watch.category == activeCategory then activeWatchCount = activeWatchCount + 1 end
    end
    if activeWatchCount == 0 and VoidLFG.Logger then
        VoidLFG.Logger:Log("dispatch", ("no watches for cat=%d (skipping %d rids)"):format(
            activeCategory, #resultIDs))
        return
    end

    -- Run every result against every watch in the searched category.
    local matchCount = 0
    for _, watch in ipairs(mod:GetActiveWatches()) do
        if watch.category == activeCategory then
            for _, rid in ipairs(resultIDs) do
                if matchCount >= MAX_POPUPS then break end
                local matched = ResultMatchesWatch(rid, watch)
                if VoidLFG.Logger then
                    -- Log per-rid decision with key fields so we can see
                    -- exactly why a popup did/didn't appear.
                    local ok, info = pcall(C_LFGList.GetSearchResultInfo, rid)
                    if ok and info then
                        VoidLFG.Logger:Log("rid", ("rid=%d matched=%s leader=%s lScore=%s mem=%s/%s minK=%s minLR=%s"):format(
                            rid, tostring(matched),
                            tostring(info.leaderName or "?"),
                            tostring(info.leaderOverallDungeonScore),
                            tostring(info.numMembers), tostring(info.maxMembers),
                            tostring(watch.minKeyLevel), tostring(watch.minLeaderRating)))
                    end
                end
                if matched then
                    ShowPopupForMatch(rid, watch)
                    matchCount = matchCount + 1
                end
            end
        end
        if matchCount >= MAX_POPUPS then break end
    end

    -- Persist the breakdown so I can see why nothing matched without
    -- relying on chat (chat doesn't reach SavedVariables).
    if VoidLFG.Logger then
        if matchCount > 0 then
            VoidLFG.Logger:Log("match", ("%d match(es) of %d rids \226\134\146 popups"):format(
                matchCount, #resultIDs))
        else
            local breakdown = {}
            if rejectionDebugCounts then
                for reason, n in pairs(rejectionDebugCounts) do
                    breakdown[#breakdown + 1] = ("%dx %s"):format(n, reason)
                end
            end
            VoidLFG.Logger:Log("dispatch", ("0 matches of %d rids: %s"):format(
                #resultIDs, table.concat(breakdown, " | ")))
        end
    end

    -- Only print scan feedback on the INITIAL batch (RECEIVED event), not
    -- on every incremental UPDATE — otherwise chat floods with "0 matches"
    -- spam as each row's realm data trickles in over 30s.
    if not isIncremental then
        local total = #resultIDs
        if matchCount > 0 then
            print(("|cff00c7ff[VoidLFG scan]|r %d group%s, |cff66ff66%d match%s|r \226\134\146 popup%s above"):format(
                total, total == 1 and "" or "s",
                matchCount, matchCount == 1 and "" or "es",
                matchCount == 1 and "" or "s"))
        else
            print(("|cff00c7ff[VoidLFG scan]|r %d group%s, |cff8c8c9eno matches yet|r (will pop as data trickles in)"):format(
                total, total == 1 and "" or "s"))
            if rejectionDebugCounts and next(rejectionDebugCounts) then
                print("|cffffd700  filter rejected:|r")
                for reason, n in pairs(rejectionDebugCounts) do
                    print(("    %dx %s"):format(n, reason))
                end
            end
        end
    end
end

local function OnSearchFailed()
    _G.pendingSearchCategory = nil
    if VoidLFG.Logger then
        VoidLFG.Logger:Log("event", "SEARCH_FAILED (server throttle or error)")
    end
    print("|cffff9933VoidLFG:|r LFG search failed (server throttle). Wait a few seconds before pressing again.")
end

local function OnApplicationStatusUpdate(rid, oldStatus, newStatus)
    -- Log every status change so we can see if our applies actually
    -- register on the server, or get rejected (declined / declined_full /
    -- group is full / timedout).
    if VoidLFG.Logger then
        VoidLFG.Logger:Log("apply-status", ("rid=%s old=%s new=%s"):format(
            tostring(rid), tostring(oldStatus), tostring(newStatus)))
    end
    -- Also tell user in chat
    if newStatus == "applied" then
        print("|cff00ff66[VoidLFG]|r application registered on server.")
    elseif newStatus == "declined" or newStatus == "declined_full"
        or newStatus == "declined_delisted" then
        print(("|cffff9933[VoidLFG]|r application %s (rid=%s)"):format(newStatus, tostring(rid)))
    elseif newStatus == "timedout" then
        print(("|cffff9933[VoidLFG]|r application timed out (rid=%s)"):format(tostring(rid)))
    end
    -- Only clear "applied" flag when the USER actively cancelled their own app.
    -- For declined / timedout / declined_full / declined_delisted /
    -- invitedeclined: keep the flag set so we never re-popup a group the
    -- user already saw. Reason: the user already decided once; re-popping
    -- a 30-min-stale listing wastes their time and creates spam.
    -- The user can always /reload to wipe state and start fresh.
    if newStatus == "cancelled" then
        activeAppliedRIDs[rid] = nil
    end

    -- Bonus dismiss: if the popup for this rid is still showing when the
    -- server confirms the application registered, hide it. Belt-and-suspenders
    -- on top of the 2s post-Apply C_Timer in the OnClick handler.
    if newStatus == "applied" or newStatus == "applied_full"
       or newStatus == "invited" then
        for _, p in ipairs(popupPool) do
            if p:IsShown() and p._resultID == rid then
                p:Hide()
            end
        end
    end
end

local ef = CreateFrame("Frame")
ef:RegisterEvent("LFG_LIST_SEARCH_RESULTS_RECEIVED")
ef:RegisterEvent("LFG_LIST_SEARCH_RESULT_UPDATED")
ef:RegisterEvent("LFG_LIST_SEARCH_FAILED")
ef:RegisterEvent("LFG_LIST_APPLICATION_STATUS_UPDATED")
ef:RegisterEvent("PLAYER_REGEN_ENABLED")
ef:RegisterEvent("GROUP_JOINED")          -- player joined a group → auto-pause + dismiss popups
ef:RegisterEvent("GROUP_FORMED")
ef:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
    if event == "LFG_LIST_SEARCH_RESULTS_RECEIVED" then
        OnSearchResultsReceived()
    elseif event == "LFG_LIST_SEARCH_RESULT_UPDATED" then
        -- Blizzard sends results incrementally: SEARCH_RESULTS_RECEIVED for
        -- the initial batch, then SEARCH_RESULT_UPDATED per row as the
        -- server pulls realm-specific data. The full set can take 30s+ to
        -- complete; we want popups for matching groups as soon as they
        -- arrive, not at the end of the long tail.
        OnSearchResultsReceived(true)  -- isIncremental = true, no chat spam
    elseif event == "LFG_LIST_SEARCH_FAILED" then
        OnSearchFailed()
    elseif event == "LFG_LIST_APPLICATION_STATUS_UPDATED" then
        OnApplicationStatusUpdate(arg1, arg2, arg3)
    elseif event == "PLAYER_REGEN_ENABLED" then
        if pendingMacrotextRebuild then RebuildMacrotext() end
        if pendingKeybindKey then ApplyKeybind(pendingKeybindKey) end
    elseif event == "GROUP_JOINED" or event == "GROUP_FORMED" then
        -- Joined a group — dismiss any open match popups (they're
        -- stale: the user just joined something, can't apply to more).
        for _, p in ipairs(popupPool) do
            if p:IsShown() then p:Hide() end
        end
        print("|cff00c7ff[VoidLFG]|r joined a group \226\128\148 scan auto-paused, popups cleared.")
    end
end)

----------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------
function mod:Init()
    secureBtn = CreateFrame("Button", "VoidLFGScanBtn", UIParent, "SecureActionButtonTemplate")
    -- CRITICAL: register for BOTH Down AND Up. SetOverrideBindingClick
    -- delivers the simulated click via the keybind path, which fires
    -- both events; if we only register one side, PostClick still fires
    -- but the secure macro never runs through to its protected calls.
    -- (Premade tab's Search button has both registered and works fine.)
    secureBtn:RegisterForClicks("AnyDown", "AnyUp")
    secureBtn:SetAttribute("type", "macro")
    secureBtn:SetAttribute("macrotext", "")
    secureBtn:SetScript("PostClick", function()
        print("|cff00c7ff[VoidLFG]|r scan key pressed \226\128\148 query sent, waiting for results...")
        if VoidLFG.Logger then
            VoidLFG.Logger:Log("secure-click", "VoidLFGScanBtn PostClick fired")
        end
    end)

    -- Hook C_LFGList.Search to capture ownership reliably.
    -- The macrotext-assignment-to-global trick doesn't work — secure macros
    -- run in a restricted env that doesn't write to _G. hooksecurefunc
    -- fires AFTER any C_LFGList.Search call (ours or Premade tab's) with
    -- the actual category arg, so we always know what category was searched.
    if not mod._searchHooked then
        hooksecurefunc(C_LFGList, "Search", function(categoryID, ...)
            _G.pendingSearchCategory = categoryID
            if VoidLFG.Logger then
                VoidLFG.Logger:Log("hook", "C_LFGList.Search called with cat=" .. tostring(categoryID))
            end
        end)
        mod._searchHooked = true
    end
end

function mod:Enable()
    local s = GetSettings()
    -- Apply persisted bind + rebuild macrotext from saved watches.
    RebuildMacrotext()
    if s.bindKey and s.bindKey ~= "" then
        ApplyKeybind(s.bindKey)
    else
        -- First-run prompt
        local watchCount = 0
        for _ in pairs(GetWatches()) do watchCount = watchCount + 1 end
        if watchCount > 0 then
            print("|cff00c7ffVoidLFG:|r You have watches saved but no scan key bound. Run |cffffd700/vui lfg watch bind <key>|r (e.g. SHIFT-Q).")
        end
    end
end

----------------------------------------------------------------------
-- Slash command interface (extension to /vlfg)
----------------------------------------------------------------------
function mod:OnSlash(args)
    args = (args or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local lower = args:lower()
    local s = GetSettings()

    if lower:match("^bind") then
        local key = args:match("^%S+%s+(.+)$")
        if not key or key == "" then
            print("|cffff3333usage:|r /vui lfg watch bind <key>   (examples: Q, SHIFT-Q, ALT-T, BUTTON4)")
            return
        end
        key = key:upper():gsub("^%s+", ""):gsub("%s+$", "")
        mod:SetBindKey(key)
        print(("|cff00c7ffVoidLFG:|r Scan key bound to |cff00c7ff%s|r. Press it during gameplay to scan for matching groups."):format(key))
    elseif lower == "unbind" then
        if s.bindKey and secureBtn then
            pcall(ClearOverrideBindings, secureBtn)
        end
        s.bindKey = nil
        print("|cff00c7ffVoidLFG:|r Scan key unbound.")
    elseif lower == "list" or lower == "" then
        local list = GetWatches()
        local n = 0
        for _ in pairs(list) do n = n + 1 end
        local keyStr = s.bindKey or "|cffff5555(not bound)|r"
        if n == 0 then
            print(("|cff00c7ffVoidLFG watch:|r no watches. Add via Watch Finder tab. Scan key: %s"):format(keyStr))
            return
        end
        print(("|cff00c7ffVoidLFG watch:|r %d profile%s. Scan key: %s. Active category: %s"):format(
            n, n == 1 and "" or "s", keyStr, tostring(activeCategory or "-")))
        for id, w in pairs(list) do
            print(("  [%s] %s  cat=%d  activities=%d  role=%s  %s"):format(
                w.id:sub(1, 6),
                w.name or "?",
                w.category or 0,
                w.activityIDs and #w.activityIDs or 0,
                w.role or "ANY",
                w.enabled and "|cff66ff66active|r" or "|cffff9933paused|r"))
        end
    elseif lower:match("^cat%s+(%d+)") then
        local catNum = tonumber(lower:match("^cat%s+(%d+)"))
        local groups = GroupWatchesByCategory()
        if groups[catNum] then
            activeCategory = catNum
            RebuildMacrotext()
            print(("|cff00c7ffVoidLFG:|r Scan now targets category %d."):format(catNum))
        else
            print(("|cffff3333VoidLFG:|r No watches in category %d. Use /vui lfg watch to see active categories."):format(catNum))
        end
    elseif lower:match("^remove ") or lower:match("^rm ") then
        local prefix = lower:match("^%S+%s+(%S+)")
        if not prefix then
            print("|cffff3333usage:|r /vui lfg watch remove <id-prefix>")
            return
        end
        local removed = nil
        for id in pairs(GetWatches()) do
            if id:sub(1, #prefix) == prefix then
                mod:RemoveWatch(id)
                removed = id; break
            end
        end
        if removed then
            RebuildMacrotext()
            print("|cff00c7ffVoidLFG:|r removed " .. removed)
        else
            print("|cffff3333VoidLFG:|r no watch matches '" .. prefix .. "'")
        end
    elseif lower == "clear" then
        local list = GetWatches()
        for id in pairs(list) do list[id] = nil end
        wipe(resultsCache)
        activeCategory = nil
        RebuildMacrotext()
        print("|cff00c7ffVoidLFG:|r all watches cleared.")
    elseif lower == "debug" then
        mod:EnableDebugOnce()
        print("|cffffd700VoidLFG:|r debug ARMED — press your scan key now; the NEXT scan will print why each result was rejected.")
    elseif lower == "dumpmacro" or lower == "macro" then
        print("|cff00c7ffVoidLFG macrotext:|r")
        print("  " .. (lastMacrotext ~= "" and lastMacrotext or "(empty)"))
        print(("|cff00c7ffactiveCategory:|r %s   |cff00c7ffourBatchSize:|r %d"):format(
            tostring(activeCategory),
            (function() local n=0; for _ in pairs(ourBatchRIDs) do n=n+1 end return n end)()))
    elseif lower == "help" then
        print("|cff00c7ffVoidLFG watch commands:|r")
        print("  /vui lfg watch                — list active watches + scan key")
        print("  /vui lfg watch bind <key>     — bind the scan key (e.g. SHIFT-Q)")
        print("  /vui lfg watch unbind         — remove the scan key binding")
        print("  /vui lfg watch cat <N>        — switch which category the key scans")
        print("  /vui lfg watch debug          — arm one-shot rejection breakdown for next scan")
        print("  /vui lfg watch remove <id>    — delete a watch by id prefix")
        print("  /vui lfg watch clear          — delete all watches")
        print("Each press of the scan key sends ONE LFG search; results are filtered through your watches; popups appear for up to 5 matches.")
    else
        print("|cffff3333VoidLFG:|r unknown — type /vui lfg watch help")
    end
end

----------------------------------------------------------------------
-- Public API used by Core.lua (★ Watch button on premade rows)
----------------------------------------------------------------------
function mod:AddWatchFromResult(categoryID, activityIDs, displayName, role)
    if not categoryID or not activityIDs or #activityIDs == 0 then
        print("|cffff3333VoidLFG watch:|r need a selected activity to watch.")
        return nil
    end
    local id = mod:AddWatch({
        category = categoryID,
        activityIDs = activityIDs,
        name = displayName or "untitled watch",
        role = role or "ANY",
    })
    local s = GetSettings()
    local keyMsg = s.bindKey and ("|cff00c7ffPress " .. s.bindKey .. "|r to scan.")
        or "|cffffd700Bind a scan key|r with /vui lfg watch bind <key>"
    print(("|cff00c7ffVoidLFG watch:|r added '%s'. %s"):format(displayName or "watch", keyMsg))
    return id
end

VoidLFG.WatchProfiles = mod
