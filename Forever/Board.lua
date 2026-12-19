-- VoidLFG Forever: the LFG board. One list of everyone looking for a group or for players, from
-- two places:
--   * LFG chat: LookingForGroup / General / Trade / any custom channel you read, plus guild chat
--     and yells, parsed by Parse.lua ("LFM ZF need heals").
--   * Forever's Group Finder: every search (ours or Blizzard's) lands here. Leader level, class
--     and roles come with it. The listing text is a protected string: shown, never read.
-- Filters: groups / players, fits my level (the game's own suggested levels), needs my role, one
-- dungeon. Whisper opens the chat box with a ready line (you press Enter); Invite for players.
-- Alerts when a new post for the dungeon you picked shows up, board open or not.
--
-- Search: C_LFGList.Search needs a hardware event, so the Search button is a secure macro
-- button (VoidLFG's retail lesson), parented to UIParent and laid over the board out of combat.
-- Nothing about other players is saved: the list lives for the session.
-- WoW Forever only (TOC [AllowLoadGameType camelot]). The user, 2026-11-18: "we need to build a
-- looking for group whole replacement in forever, this thing sucks".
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
local _, ns = ...
local F = ns.F
local B = {}
F.Board = B

-- Boxes with a 1-pixel border that can't lose a side (2026-11-18). Measured live: Blizzard's
-- backdrop edges were set up right (exactly 1 px, snapping off, over a pixel) and still a left /
-- top edge was not drawn at some window positions and drawn at others: four separately placed
-- 1 px pieces are fragile. Here every edge and the fill are placed by anchors only, offset by
-- one pixel, with pixel snapping ON: each side's two boundaries round to whole pixels at least
-- one pixel apart, so a side is never 0 px (in a rare tie it's 2 px). No BackdropTemplate.
-- Gives the frame SetBackdropColor / SetBackdropBorderColor, so callers don't change.
-- panels over the list (Whisper text, List me, Replies): opening one closes the others
B.overlays = {}
function B.RegisterOverlay(f)
    table.insert(B.overlays, f)
    f:HookScript("OnShow", function(self)
        for _, o in ipairs(B.overlays) do if o ~= self and o:IsShown() then o:Hide() end end
    end)
end

function B.PixelBox(f)
    local px = VoidPX() * 1.01
    local function tex(layer)
        local t = f:CreateTexture(nil, layer, nil, -8)
        t:SetTexture("Interface\\Buttons\\WHITE8X8")
        if t.SetSnapToPixelGrid then t:SetSnapToPixelGrid(true) end
        return t
    end
    local bg = tex("BACKGROUND")
    bg:SetPoint("TOPLEFT", f, "TOPLEFT", px, -px)
    bg:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -px, px)
    local top, bottom, left, right = tex("BORDER"), tex("BORDER"), tex("BORDER"), tex("BORDER")
    top:SetPoint("TOPLEFT", f, "TOPLEFT"); top:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", 0, -px)
    bottom:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 0, px); bottom:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT")
    left:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -px); left:SetPoint("BOTTOMRIGHT", f, "BOTTOMLEFT", px, px)
    right:SetPoint("TOPLEFT", f, "TOPRIGHT", -px, -px); right:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, px)
    local edges = { top, bottom, left, right }
    f.pbBg, f.pbEdges = bg, edges
    f.SetBackdropColor = function(_, r, g, b, a) bg:SetVertexColor(r, g, b, a or 1) end
    f.SetBackdropBorderColor = function(_, r, g, b, a)
        for _, t in ipairs(edges) do t:SetVertexColor(r, g, b, a or 1) end
    end
    return f
end

local TAG = "|cff00c7ffVoidLFG|r "
local CHAT_TTL = 15 * 60         -- a chat post counts for 15 min (people repeat their post)
local W, H = 830, 530
local SIDE_W = 230          -- the dungeon tree on the left
local ROWH = 36
local LIST_TOP = -66
local NROWS = math.floor((H + LIST_TOP - 44) / ROWH)

local entries = {}    -- lower-case short name -> entry
local hidden = {}     -- session: rows you closed
local finderIds = {}  -- search result id -> entry key
F.levels = {}         -- dungeon key -> { min, max, req } from the game's activities
local actInfo = {}    -- activityID -> { key, tag, cat, maxPlayers }
local cats = {}       -- { { id, name }, ... }
local lastSearch, searchingCat, searchingActs, lastResultsAt = 0, nil, nil, nil
local board, rows, chips, refreshSoon

local function db()
    VoidLFGDB = VoidLFGDB or {}
    local b = VoidLFGDB.board
    if not b then
        b = { mode = "LFM", fitLevel = true, wantRole = false, alert = false, cat = "Dungeons" }
        VoidLFGDB.board = b
    end
    return b
end
local function cdb() VoidLFGCharDB = VoidLFGCharDB or {}; return VoidLFGCharDB end

local function secret(v) return issecretvalue and issecretvalue(v) end

----------------------------------------------------------------------
-- Dungeon levels and names from the game's Group Finder activities
----------------------------------------------------------------------
local function matchDungeon(fullName)
    if type(fullName) ~= "string" then return nil end
    local n = fullName:lower()
    for _, d in ipairs(F.DUNGEONS) do
        local e = F.BY_KEY[d[1]]
        local all = true
        for _, word in ipairs(e.match) do
            if not n:find(word, 1, true) then all = false; break end
        end
        if all then return e.key end
    end
end

-- Is this Group Finder category a dungeon or raid list? (Quests & Zones, Battlegrounds, Custom: no)
local catKind = {}
-- a saved chip can name a game dungeon not learned yet this session
local function catName(id)
    for _, c in ipairs(cats) do if c.id == id then return c.name end end
    return "Category " .. tostring(id)
end
B.CatName = catName
local function tagOf(key)
    local m = type(key) == "string" and key:match("^cat:(%d+)$")
    local cid = m and tonumber(m)
    if cid then return catName(cid) end
    local d = key and F.BY_KEY[key]
    return d and d.tag or (key and key:gsub("^[gz]:", "")) or "?"
end
local function orderOf(key) local d = F.BY_KEY[key]; return d and d.order or 9999 end
B.TagOf = tagOf

local function kindOfCat(cat)
    if not cat then return nil end
    if catKind[cat] == nil then
        local ci = C_LFGList.GetLfgCategoryInfo and C_LFGList.GetLfgCategoryInfo(cat)
        local n = (ci and type(ci.name) == "string") and ci.name:lower() or ""
        catKind[cat] = (n:find("raid") and "raid") or (n:find("dungeon") and "dungeon") or false
    end
    return catKind[cat] or nil
end

-- A dungeon the game lists that Data.lua has no slang for (Forever's own new ones, seen live
-- 2026-11-18): give it a key, a tag, a chip and its levels, and let chat posts naming it match.
-- Same for every other activity (Quests & Zones, Battlegrounds, Custom: kind "other", key "z:"):
-- they get a line under their category in the tree. Their names only become chat aliases when
-- they're at least 6 letters ("LFG Badlands elites").
local function addGameDungeon(a, kind)
    local norm = a.fullName:lower():gsub("'", ""):gsub("[^%w]+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    local key = ((kind == "other") and "z:" or "g:") .. norm
    if not F.BY_KEY[key] then
        local short = (a.shortName and a.shortName ~= "" and a.shortName ~= a.fullName) and a.shortName
            or a.fullName:gsub("^The ", "")
        F.BY_KEY[key] = { key = key, tag = short, kind = kind, match = {}, order = 1000 + (a.orderIndex or 0) }
        local function alias(s)
            if s and s ~= "" and not F.ALIAS[s] and (kind ~= "other" or #s >= 6) then
                F.ALIAS[s] = key
                local n = select(2, s:gsub(" ", "")) + 1
                if n > F.MAXWORDS then F.MAXWORDS = n end
            end
        end
        alias(norm)
        alias((norm:gsub("^the ", "")))
    end
    return key
end

local function learnActivity(aid, cat)
    if actInfo[aid] then return actInfo[aid] end
    local a = C_LFGList.GetActivityInfoTable(aid)
    if not a or type(a.fullName) ~= "string" then return nil end
    cat = cat or a.categoryID
    local key = matchDungeon(a.fullName)
    local kind = kindOfCat(cat)
    if not key then key = addGameDungeon(a, kind or "other") end
    local tag = key and F.BY_KEY[key].tag or ((a.shortName and a.shortName ~= "") and a.shortName or a.fullName)
    local info = { key = key, tag = tag, cat = cat, maxPlayers = a.maxNumPlayers }
    if key then
        kind = kind or "other"
        -- what the dungeon tree shows and what a Search for just this dungeon asks for
        local d = F.BY_KEY[key]
        -- a wing keeps its own name ("Dire Maul (East)", "Stratholme (Service Gate)"); brackets go only from a
        -- dungeon we know as one piece
        d.name = d.name or ((key:find("^g:") or F.PARENT[key]) and a.fullName or (a.fullName:gsub("%s*%b()", "")))
        d.cat = d.cat or cat
        d.kind = d.kind or kind
        d.acts = d.acts or {}
        d.acts[#d.acts + 1] = aid
    end
    actInfo[aid] = info
    if key and (a.minLevelSuggestion or 0) > 0 then
        local L = F.levels[key]
        if not L then L = {}; F.levels[key] = L end
        L.min = math.min(L.min or 999, a.minLevelSuggestion)
        L.max = math.max(L.max or 0, a.maxLevelSuggestion or a.minLevelSuggestion)
        L.req = math.min(L.req or 999, a.minLevel or 0)
    end
    return info
end

function B.LoadActivities()
    if not (C_LFGList and C_LFGList.GetAvailableCategories) then return end
    wipe(cats)
    for _, cat in ipairs(C_LFGList.GetAvailableCategories() or {}) do
        local ci = C_LFGList.GetLfgCategoryInfo and C_LFGList.GetLfgCategoryInfo(cat)
        cats[#cats + 1] = { id = cat, name = (ci and ci.name) or ("Category " .. cat) }
        for _, aid in ipairs(C_LFGList.GetAvailableActivities(cat) or {}) do learnActivity(aid, cat) end
    end
end

-- levels of a dungeon, or the span of a parent's wings
local function levelsOf(key)
    local L = key and F.levels[key]
    if L then return L end
    local lo, hi
    for k, p in pairs(F.PARENT) do
        local c = (p == key) and F.levels[k]
        if c then lo = math.min(lo or 999, c.min); hi = math.max(hi or 0, c.max) end
    end
    return lo and { min = lo, max = hi } or nil
end

-- does a post's dungeon belong under a picked one: the same, a wing of it, or a post that names the dungeon without
-- saying which wing ("LFM strat" under either gate)
local function keyHits(k, pick) return k == pick or F.PARENT[k] == pick or F.PARENT[pick] == k end

-- "fit" (your level), "hard" (too high for you), "easy" (grey for you), nil = unknown
function B.Fit(key, me)
    local L = levelsOf(key)
    if not (L and L.min and L.min < 999) then return nil end
    me = me or UnitLevel("player")
    if me < (L.req or 0) or me < L.min - 3 then return "hard" end
    if me > L.max + 3 then return "easy" end
    return "fit"
end
local FIT_COLOR = { fit = "40ff80", hard = "ff6060", easy = "909090" }

----------------------------------------------------------------------
-- Which chat channels count (same rule as VoidRecruit: Blizzard's own channels, or a custom
-- channel one of your chat windows shows; addon data channels never)
----------------------------------------------------------------------
local chanOK = {}
local function channelCounts(base)
    if type(base) ~= "string" or base == "" then return false end
    local c = chanOK[base]
    if c ~= nil then return c end
    local info = C_ChatInfo and C_ChatInfo.GetChannelInfoFromIdentifier and C_ChatInfo.GetChannelInfoFromIdentifier(base)
    if info and info.channelType and info.channelType ~= 3 then
        c = true
    else
        c = false
        local want = base:lower()
        for i = 1, (NUM_CHAT_WINDOWS or 10) do
            local list = { GetChatWindowChannels(i) }
            for j = 1, #list, 2 do
                if type(list[j]) == "string" and list[j]:lower() == want then c = true end
            end
        end
    end
    chanOK[base] = c
    return c
end
function B.ResetChannels() wipe(chanOK) end

----------------------------------------------------------------------
-- The store
----------------------------------------------------------------------
local function myRole()
    local r = cdb().role
    if r then return r end
    local _, cls = UnitClass("player")
    return (cls == "PRIEST") and "heal" or "dps"
end
B.MyRole = myRole

-- one merged view of an entry: the newer of its chat post and its Group Finder listing leads
local function view(e)
    local c, f = e.chat, e.finder
    local v = { keys = {}, roles = {} }
    local lead = c
    if f and (not c or f.at > c.at) then lead = f end
    -- a row can still hold a player whose post / listing just went (seen live 2026-11-18: hover
    -- right after a listing was delisted): an empty view, never an error
    v.kind = lead and lead.kind or "LFM"
    v.at = math.max(c and c.at or 0, f and f.at or 0)
    local seen = {}
    if c then for _, k in ipairs(c.dungeons) do if not seen[k] then seen[k] = true; v.keys[#v.keys + 1] = k end end end
    if f then
        for _, k in ipairs(f.keys or {}) do if not seen[k] then seen[k] = true; v.keys[#v.keys + 1] = k end end
    end
    -- "LFM strat" in chat, listed for the service gate: just the service gate
    for i = #v.keys, 1, -1 do
        for _, k in ipairs(v.keys) do
            if F.PARENT[k] == v.keys[i] then table.remove(v.keys, i); break end
        end
    end
    v.tag = (#v.keys > 0 and tagOf(v.keys[1])) or (f and f.tag) or nil
    for r in pairs((c and c.roles) or {}) do v.roles[r] = true end
    if f then for r in pairs(f.roles) do v.roles[r] = true end end
    v.need = c and c.need
    return v
end
B.View = view

-- Can this player fill a role (LFG), or does this group want it (LFM)? "yes", "maybe" or nil.
-- The user, 2026-11-19: "we are in a group wanting to do maraudon and it is really hard to find a
-- tank, can we add a filter in the players". A player who named no role but plays a class that
-- can (a warrior's "LFG mara") is a "maybe": worth a whisper. A group naming no role wants anyone.
local CAN = { tank = { WARRIOR = true, PALADIN = true, DRUID = true },
              heal = { PRIEST = true, PALADIN = true, SHAMAN = true, DRUID = true } }
function B.RoleFit(e, v, role)
    v = v or view(e)
    if v.roles[role] then return "yes" end
    if next(v.roles) then return nil end
    if v.kind == "LFM" or role == "dps" then return "maybe" end
    local can = CAN[role]
    if not can then return nil end
    if e.class and can[e.class] then return "maybe" end
    for c in pairs((e.chat and e.chat.classes) or {}) do if can[c] then return "maybe" end end
    return nil
end

local function fitsLevel(v, me)
    if #v.keys == 0 then return true end
    for _, k in ipairs(v.keys) do
        local fit = B.Fit(k, me)
        if fit == nil or fit == "fit" then return true end
    end
    return false
end

-- which Group Finder category a key belongs to (chat-only dungeons: the Dungeons category)
function B.KeyCat(k)
    local d = F.BY_KEY[k]
    if d and d.cat then return d.cat end
    local p = F.PARENT[k]
    if p then
        for c, pp in pairs(F.PARENT) do if pp == p and F.BY_KEY[c] and F.BY_KEY[c].cat then return F.BY_KEY[c].cat end end
    end
    local want = d and d.kind
    for _, c in ipairs(cats) do if kindOfCat(c.id) == want then return c.id end end
end
-- does this entry belong to category id
function B.InCat(e, v, id)
    if e.finder and e.finder.cat == id then return true end
    for _, k in ipairs(v.keys) do if B.KeyCat(k) == id then return true end end
    return false
end

function B.Passes(e, opts, ignoreChip)
    opts = opts or db()
    if hidden[e.k] then return false end
    local v = view(e)
    if opts.mode ~= "ALL" and v.kind ~= opts.mode then return false end
    if opts.fitLevel and not fitsLevel(v) then return false end
    if opts.wantRole then
        local building = B.Building and B.Building()
        if building then
            -- building: players who can fill a role your group still needs (no roles said = maybe)
            if v.kind == "LFG" and next(v.roles) and B.GroupNeeds then
                local n = B.GroupNeeds()
                if not n.raid and not ((n.tank and v.roles.tank) or (n.heal and v.roles.heal) or (n.dps > 0 and v.roles.dps)) then return false end
            end
        elseif v.kind == "LFM" and next(v.roles) and not v.roles[myRole()] then
            return false
        end
    end
    -- play style: only the ticked ones (none ticked = all). 0 = no style given (chat posts).
    if type(opts.styles) == "table" and next(opts.styles) then
        local s = (e.finder and e.finder.style) or 0
        if not opts.styles[s] then return false end
    end
    -- one role: players who play it, groups that still need it (the user, 2026-11-19)
    if opts.roleWant and not B.RoleFit(e, v, opts.roleWant) then return false end
    -- jump / skip runs only (Style menu; B.IsJumpRun is defined further down, called at run time)
    if opts.jumpOnly and not B.IsJumpRun(e) then return false end
    if not ignoreChip and opts.chip then
        local cid = tonumber(opts.chip:match("^cat:(%d+)$") or "")
        if opts.chip == "other" then
            if #v.keys > 0 then return false end
        elseif opts.chip == "listed" then
            -- your dungeons (List me sets it): what you're listed for, else what's ticked there; a player naming
            -- no dungeon ("LFG tank") counts, like under a single dungeon
            local set = B.ListedKeySet and B.ListedKeySet() or {}
            local hit = false
            for _, k in ipairs(v.keys) do for pick in pairs(set) do if keyHits(k, pick) then hit = true end end end
            if not hit and #v.keys == 0 and v.kind == "LFG" and next(v.roles) then hit = true end
            if not hit then return false end
        elseif cid then
            if not B.InCat(e, v, cid) then return false end
        else
            local hit = false
            for _, k in ipairs(v.keys) do if keyHits(k, opts.chip) then hit = true end end
            -- a player who says what they play but names no dungeon ("LFG tank") is up for any:
            -- shown under every dungeon, unless their level is known and too low for it
            if not hit and #v.keys == 0 and v.kind == "LFG" and next(v.roles) then
                hit = not (e.level and B.Fit(opts.chip, e.level) == "hard")
            end
            if not hit then return false end
        end
    end
    return true
end

-- Who you whispered this session (the user, 2026-11-18: "when you have a lot of groups you end up
-- forgetting everyone you whispered"). Any whisper you send counts, from the board or typed.
-- Session only: other players' names are never saved.
local whispered = {}   -- lower-case short name -> { at = time, replied = time or nil }
function B.Whispered(k) return whispered[k] end
function B.NoteWhisper(target, outgoing)
    if type(target) ~= "string" or secret(target) then return end
    local k = Ambiguate(target, "none"):lower()
    if outgoing then
        whispered[k] = whispered[k] or {}
        whispered[k].at = time()
    elseif whispered[k] then
        whispered[k].replied = time()
    end
    if refreshSoon then refreshSoon() end
end

-- Alert: a sound, a chat line (their name clickable to whisper) and a line mid-screen, board open
-- or not, when a new post passes the board's filters with a dungeon and/or a role picked. The user,
-- 2026-11-19: "a way to get notified when a tank is listed while we are questing". Quiet when your
-- group is full or already has the role; one alert per player per 5 minutes.
local ALERT_GAP = 300
local alerted = {}    -- lower-case short name -> time() (session only)
local WORD = { tank = "tank", heal = "healer", dps = "DPS" }
local function alert(e)
    local o = db()
    local picked = o.chip and o.chip ~= "other"
    if not (o.alert and (picked or o.roleWant)) then return end
    if not B.Passes(e, o) then return end
    if alerted[e.k] and time() - alerted[e.k] < ALERT_GAP then return end
    if UnitInParty and UnitInParty(e.name) then return end
    if IsInGroup() and B.GroupNeeds then
        local n = B.GroupNeeds()
        if n.open == 0 then return end
        if (o.roleWant == "tank" and not n.tank) or (o.roleWant == "heal" and not n.heal)
            or (o.roleWant == "dps" and (n.dps or 0) <= 0) then return end   -- DPS: Codex 11-19
    end
    alerted[e.k] = time()
    local v = view(e)
    local who
    if o.roleWant then
        local fit = B.RoleFit(e, v, o.roleWant)
        if fit == "yes" then
            who = (v.kind == "LFM") and ("group needs a " .. WORD[o.roleWant]) or WORD[o.roleWant]
        else
            local cls = e.class and ((LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[e.class]) or e.class:lower())
            who = ("maybe %s (%sno role said)"):format(WORD[o.roleWant], cls and (cls .. ", ") or "")
        end
    else
        who = (v.kind == "LFM") and "group" or "player"
    end
    local where = picked and (B.NameOf and B.NameOf(o.chip) or tagOf(o.chip))
        or (#v.keys > 0 and (B.NameOf and B.NameOf(v.keys[1]) or tagOf(v.keys[1]))) or "any dungeon"
    local said = ""
    if e.chat and (not e.finder or e.chat.at >= e.finder.at) and not secret(e.chat.text) then
        local t = e.chat.text
        if #t > 100 then t = t:sub(1, 97) .. "..." end
        said = (": \"%s\""):format(t)
    elseif e.finder then
        said = " (Group Finder)"
    end
    PlaySound(SOUNDKIT and SOUNDKIT.TELL_MESSAGE or 3081)
    print(TAG .. ("|Hplayer:%s|h|cffffd100[%s]|r|h, %s, %s%s |cff888888(click the name to whisper)|r"):format(
        e.full or e.name, e.name, who, where, said))
    if RaidNotice_AddMessage and RaidWarningFrame and ChatTypeInfo and ChatTypeInfo.RAID_WARNING then
        pcall(RaidNotice_AddMessage, RaidWarningFrame, ("VoidLFG: %s, %s, %s"):format(e.name, who, where), ChatTypeInfo.RAID_WARNING)
    end
end
B.Alert = alert

local function changed(e, isNew)
    if isNew then alert(e) end
    if refreshSoon then refreshSoon() end
end

local lastExpire = 0
function B.AddChat(text, sender, guid, where)
    if secret(text) or secret(sender) or type(text) ~= "string" or type(sender) ~= "string" then return end
    local short = Ambiguate(sender, "none")
    if short == "" or short == UnitName("player") then return end
    local p = F.Parse(text)
    if not p then return end
    if time() - lastExpire > 60 then lastExpire = time(); B.Expire() end
    local k = short:lower()
    local e = entries[k]
    -- what makes a post "new": its dungeons, kind and roles ("LFG mara dps" -> "LFG mara tank" is new)
    local function sig(c)
        return table.concat(c.dungeons, ",") .. c.kind .. (c.roles.tank and "T" or "") .. (c.roles.heal and "H" or "") .. (c.roles.dps and "D" or "")
    end
    local before = e and e.chat and sig(e.chat)
    if not e then e = { k = k, name = short }; entries[k] = e end
    e.full = sender
    if not secret(guid) and guid and GetPlayerInfoByGUID then
        local ok, _, cls = pcall(GetPlayerInfoByGUID, guid)
        if ok and cls then e.class = cls end
    end
    p.text, p.at, p.where = text, time(), where
    e.chat = p
    changed(e, before ~= sig(p))
    return e
end

local function dropFinder(id)
    local k = finderIds[id]
    finderIds[id] = nil
    local e = k and entries[k]
    if e and e.finder and e.finder.id == id then
        e.finder = nil
        if not e.chat then entries[k] = nil end
    end
end

-- plain value or nil: a secret (chat lockdown inside instances) reads as "unknown"
local function plain(v) if v == nil or secret(v) then return nil end return v end

-- is this zone name (a Group Finder areaName) where you are?
function B.InMyZone(area)
    if type(area) ~= "string" or area == "" then return false end
    return area == GetRealZoneText() or area == GetZoneText()
end

local received = {}   -- every search result id seen, so a late-filled one is picked up on update

function B.AddFinder(id)
    received[id] = true
    local info = C_LFGList.GetSearchResultInfo(id)
    if not info then dropFinder(id); return end
    if plain(info.isDelisted) then dropFinder(id); return end
    if plain(info.hasSelf) then return end
    local leader = C_LFGList.GetSearchResultLeaderInfo and C_LFGList.GetSearchResultLeaderInfo(id)
    local lname = plain(leader and leader.name) or plain(info.leaderName)
    if type(lname) ~= "string" then return end   -- not filled in yet; an update brings it
    local short = Ambiguate(lname, "none")
    local k = short:lower()
    -- a listing can name several activities: keep every dungeon
    local keys, a1, seenKey = {}, nil, {}
    local acts = plain(info.activityIDs)
    if type(acts) ~= "table" then acts = { plain(info.activityID) } end
    local aids = {}
    for _, aid in ipairs(acts) do
        aid = plain(aid)
        if aid then aids[#aids + 1] = aid end
        local a = aid and learnActivity(aid)
        if a then
            a1 = a1 or a
            if a.key and not seenKey[a.key] then seenKey[a.key] = true; keys[#keys + 1] = a.key end
        end
    end
    a1 = a1 or {}
    local counts = C_LFGList.GetSearchResultMemberCounts(id) or {}
    local members = plain(info.numMembers) or 1
    local solo = members <= 1
    local roles = {}
    if solo then
        local lr = leader and plain(leader.lfgRoles)
        if type(lr) == "table" then
            if plain(lr.tank) then roles.tank = true end
            if plain(lr.healer) then roles.heal = true end
            if plain(lr.dps) then roles.dps = true end
        end
    else
        if (plain(counts.TANK_REMAINING) or 0) > 0 then roles.tank = true end
        if (plain(counts.HEALER_REMAINING) or 0) > 0 then roles.heal = true end
        if (plain(counts.DAMAGER_REMAINING) or 0) > 0 then roles.dps = true end
    end
    local e = entries[k]
    local isNew = not (e and e.finder)
    if not e then e = { k = k, name = short }; entries[k] = e end
    if e.finder and e.finder.id ~= id then finderIds[e.finder.id] = nil end
    e.full = e.full or lname
    if leader then
        e.class = plain(leader.classFilename) or e.class
        e.level = plain(leader.level) or e.level
        e.area = plain(leader.areaName) or e.area
    end
    e.finder = {
        id = id, key = keys[1], keys = keys, aids = aids, tag = a1.tag, cat = a1.cat, kind = solo and "LFG" or "LFM",
        roles = roles, members = members, maxPlayers = a1.maxPlayers,
        style = plain(info.generalPlaystyle),
        comment = info.comment, title = info.name,          -- protected text: only ever SetText
        at = time() - (plain(info.age) or 0),
    }
    finderIds[id] = k
    -- once a session: can this client's addons read a listing's note? (kept as a yes / no for the jump filter's
    -- help text; no names, no text)
    if B.notesReadable == nil and B.IsJumpRun then
        B.IsJumpRun(e)
        if VoidLFGDB then VoidLFGDB.notesReadable = B.notesReadable end
    end
    changed(e, isNew)
    return e
end
function B.Received(id) return received[id] or finderIds[id] end

-- cat: the category searched; acts: the activities asked for (a one-dungeon search), or nil
function B.FinderResults(cat, acts)
    local ids
    if C_LFGList.GetSearchResults then
        local _, list = C_LFGList.GetSearchResults(); ids = list
    else
        local _, list = C_LFGList.GetFilteredSearchResults(); ids = list
    end
    ids = ids or {}
    wipe(received)
    local keep = {}
    for _, id in ipairs(ids) do
        keep[id] = true
        local e = B.AddFinder(id)
        if e and e.finder and not cat then cat = e.finder.cat end
    end
    -- listings of this category that are gone from the new results
    for id in pairs(finderIds) do
        local e = entries[finderIds[id]]
        if not keep[id] and e and e.finder and (cat == nil or e.finder.cat == cat) then
            local asked = not acts
            if acts then
                for _, a in ipairs(e.finder.aids or {}) do if acts[a] then asked = true end end
            end
            if asked then dropFinder(id) end   -- a Maraudon search leaves the other dungeons alone
        end
    end
    lastResultsAt = time()
    if refreshSoon then refreshSoon() end
    return #ids
end

function B.Expire(now)
    now = now or time()
    for k, e in pairs(entries) do
        if e.chat and now - e.chat.at > CHAT_TTL then e.chat = nil end
        if not e.chat and not e.finder then entries[k] = nil end
    end
end

function B.List(opts)
    local out = {}
    for _, e in pairs(entries) do if B.Passes(e, opts) then out[#out + 1] = e end end
    table.sort(out, function(a, b) return view(a).at > view(b).at end)
    return out
end
function B.Entries() return entries end
function B.Hide(k) hidden[k] = true; if refreshSoon then refreshSoon() end end

----------------------------------------------------------------------
-- Search (secure button; see the top of the file)
----------------------------------------------------------------------
local function currentCat()
    local want = db().cat
    for _, c in ipairs(cats) do if c.name == want then return c end end
    for _, c in ipairs(cats) do if c.name:find("Dungeon") then return c end end
    return cats[1]
end

-- the activities to search for a picked dungeon (a parent = all its wings), its category, its name
function B.TargetActs(key)
    local d = key and F.BY_KEY[key]
    if not d then return nil end
    local acts, cat = {}, d.cat
    for _, a in ipairs(d.acts or {}) do acts[#acts + 1] = a end
    for k, p in pairs(F.PARENT) do
        if p == key and F.BY_KEY[k] then
            for _, a in ipairs(F.BY_KEY[k].acts or {}) do acts[#acts + 1] = a end
            cat = cat or F.BY_KEY[k].cat
        end
    end
    if #acts == 0 or not cat then return nil end
    return acts, cat, B.NameOf(key)
end

-- Groups in every language (2026-12-12; the "more groups" of a viral LFG addon): Blizzard's Forever finder passes no
-- language (Blizzard_LFGVanilla_Browse.lua: languageFilter = nil), so the server answers in your client's language
-- only. The table is Forever's WowLocale (LFGListInfoDocumentation). "All languages" on the board, on by default.
local ALL_LANGS = { enUS = true, koKR = true, frFR = true, deDE = true, zhCN = true, zhTW = true, esES = true,
                    esMX = true, ruRU = true, ptBR = true, itIT = true }
local function langs()
    if db().allLang == false then return nil end
    return ALL_LANGS
end

function VoidLFGF_Search()
    if GetTime() - lastSearch < 1 then return end   -- one physical click can arrive as down + up
    lastSearch = GetTime()
    if #cats == 0 then B.LoadActivities() end
    -- a category picked in the tree: search all of it
    local cid = type(db().chip) == "string" and tonumber(db().chip:match("^cat:(%d+)$") or "")
    if cid then
        searchingCat, searchingActs = cid, nil
        C_LFGList.Search(cid, 0, 0, langs(), false, nil, C_LFGList.GetAvailableActivities(cid))
        if board and board.status then board.status:SetText("Searching " .. catName(cid) .. "...") end
        return
    end
    -- your dungeons (List me sets it, 2026-12-08): search exactly what you're listed for
    if db().chip == "listed" and B.ListedSearch then
        local la, lc = B.ListedSearch()
        if la then
            searchingCat, searchingActs = lc, {}
            for _, a in ipairs(la) do searchingActs[a] = true end
            C_LFGList.Search(lc, 0, 0, langs(), false, nil, la)
            if board and board.status then board.status:SetText("Searching your dungeons...") end
            return
        end
    end
    -- a dungeon picked in the tree: search just it (a parent = all its wings)
    local acts, cat, label = B.TargetActs(db().chip)
    if acts then
        searchingCat, searchingActs = cat, {}
        for _, a in ipairs(acts) do searchingActs[a] = true end
        C_LFGList.Search(cat, 0, 0, langs(), false, nil, acts)
        if board and board.status then board.status:SetText("Searching " .. label .. "...") end
        return
    end
    local c = currentCat()
    if not c then print(TAG .. "the Group Finder isn't ready yet -- try again in a moment."); return end
    searchingCat, searchingActs = c.id, nil
    C_LFGList.Search(c.id, 0, 0, langs(), false, nil, C_LFGList.GetAvailableActivities(c.id))
    if board and board.status then board.status:SetText("Searching " .. c.name .. "...") end
end

-- Created at load (never in combat, never on a timer): a /reload mid-fight still gets it.
-- Its secure parent hides in combat (state driver), so a board closed mid-fight never leaves a
-- live Search button on screen; out of combat syncSearch shows it only over an open board.
local holder = CreateFrame("Frame", "VoidLFGSearchHolder", UIParent, "SecureHandlerStateTemplate")
RegisterStateDriver(holder, "visibility", "[combat] hide; show")
local sbtn = CreateFrame("Button", "VoidLFGSearchBtn", holder, "SecureActionButtonTemplate")
sbtn:RegisterForClicks("AnyUp", "AnyDown")
sbtn:SetAttribute("type", "macro")
sbtn:SetAttribute("macrotext", "/run VoidLFGF_Search()")
-- Refresh = just the round arrow, bottom left, like Blizzard's (the user, 2026-11-18: "there is
-- also a refresh button in the blizz one, we need the same", then "the refresh doesnt need to be a
-- whole box just a refresh button and put it back down at the bottom")
sbtn:SetNormalTexture("Interface\\Buttons\\UI-RefreshButton")
sbtn:SetPushedTexture("Interface\\Buttons\\UI-RefreshButton")
sbtn:GetPushedTexture():ClearAllPoints()
sbtn:GetPushedTexture():SetPoint("TOPLEFT", 1, -1); sbtn:GetPushedTexture():SetPoint("BOTTOMRIGHT", 1, -1)
sbtn:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
sbtn:SetSize(22, 22)
sbtn:Hide()
sbtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Refresh")
    GameTooltip:AddLine("Searches the Group Finder again for what's picked on the left (a dungeon, a category, or All). The server allows one every few seconds.", 1, 1, 1, true)
    GameTooltip:AddLine("Key: Options > Keybindings > AddOns > VoidLFG.", 0.6, 0.6, 0.6, true)
    GameTooltip:Show()
end)
sbtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

-- Every secure button the board uses (Search here; List me / Remove / Write message in
-- ListMe.lua) sits under the combat-hidden holder and is laid over an insecure "slot" frame
-- out of combat. B.AddSecure(btn, slotFn, shownFn) adds one.
local secureList = { { btn = sbtn, slot = function() return board and board.slot end,
                       shown = function() return board and board:IsShown() end } }
function B.AddSecure(btn, slotFn, shownFn)
    secureList[#secureList + 1] = { btn = btn, slot = slotFn, shown = shownFn }
end
B.SecureHolder = holder

local syncPending
local function syncSearch()
    if not board then return end
    if InCombatLockdown() then syncPending = true; return end
    syncPending = false
    for _, s in ipairs(secureList) do
        local slot = s.slot()
        if s.shown() and slot and slot:IsVisible() and slot:GetLeft() then
            local k = slot:GetEffectiveScale() / UIParent:GetEffectiveScale()
            s.btn:ClearAllPoints()
            -- whole screen pixels: a box on a fractional spot lost its left / right edge (seen live 2026-11-18)
            local px = VoidPX()
            local function snap(v) return math.floor(v / px + 0.5) * px end
            s.btn:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", snap(slot:GetLeft() * k), snap(slot:GetBottom() * k))
            s.btn:SetSize(snap(slot:GetWidth() * k), snap(slot:GetHeight() * k))
            -- one strata above the board: a level inside the same strata lost to the board's own
            -- raise-on-click, and the button sat under its background (seen live 2026-11-18)
            s.btn:SetFrameStrata("DIALOG")
            s.btn:Show()
        else
            s.btn:Hide()
        end
    end
end
B.SyncSecure = function() if C_Timer then C_Timer.After(0, syncSearch) else syncSearch() end end

----------------------------------------------------------------------
-- Board UI (redone 2026-11-18 after the first live look: "this needs to look better, i cant
-- select mauraden" + "buttons need to be nested"):
--   left  = the dungeon tree. Dungeons / Raids open and close; Scarlet Monastery, Dire Maul and
--           Stratholme hold their wings. Every dungeon the game lists is there, posts or not, with its
--           levels and how many posts it has. Click = show only it (a parent = all its wings).
--   right = one row per player: name, level, LFM/LFG, the roles wanted as icons, group size,
--           age; second line the dungeon and their note.
----------------------------------------------------------------------
local ROLE_LABEL = { tank = "Tank", heal = "Heal", dps = "DPS" }
local ROLE_ORDER = { "tank", "heal", "dps" }
local ROLE_TEX = "Interface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES"
local ROLE_COORD = {
    tank = { 0, 19 / 64, 22 / 64, 41 / 64 },
    heal = { 20 / 64, 39 / 64, 1 / 64, 20 / 64 },
    dps  = { 20 / 64, 39 / 64, 22 / 64, 41 / 64 },
}
local PARENT_NAME = { sm = "Scarlet Monastery", diremaul = "Dire Maul", strat = "Stratholme" }
local SIDE_ROWH = 18
local FIT_RGB = { fit = { 0.25, 1, 0.5 }, hard = { 1, 0.38, 0.38 }, easy = { 0.55, 0.55, 0.55 } }

local function ago(t)
    local s = time() - t
    if s < 60 then return "now" end
    if s < 3600 then return math.floor(s / 60) .. "m" end
    return math.floor(s / 3600) .. "h"
end

local function classColor(cls)
    local c = cls and RAID_CLASS_COLORS and RAID_CLASS_COLORS[cls]
    return c and c.colorStr or "ffffffff"
end

-- what the board knows about a player (their Group Finder listing / chat post): class token, level. For the
-- Replies panel (the user, 2026-11-25: "in the reply box i dont know their class or level").
function B.PlayerInfo(short)
    local e = type(short) == "string" and entries[short:lower()]
    if e then return e.class, e.level end
end

-- full name for the tree / rows ("Maraudon"; wings under their parent as "Graveyard", "East", "Service Gate")
local function nameOf(key, short)
    if key == "listed" then return "your dungeons" end
    if PARENT_NAME[key] then return PARENT_NAME[key] end
    local d = F.BY_KEY[key]
    local n = d and (d.name or d.tag) or tagOf(key)
    if short and F.PARENT[key] then n = n:match("%((.-)%)%s*$") or n:gsub("^.-%s+%-%s+", "") end
    return n
end
B.NameOf = nameOf

local function fitOf(key)
    local L = levelsOf(key)
    if not L then return nil end
    local me = UnitLevel("player")
    if me < (L.req or 0) or me < L.min - 3 then return "hard" end
    if me > L.max + 3 then return "easy" end
    return "fit"
end

-- Your whisper lines (the user, 2026-11-18: "do you already have a default whisper message or can
-- i change it"). Editable on the board ("Whisper text"); saved account-wide; {fill-ins} swapped in.
B.DEFAULT_WHISPER = {
    LFM = "Hi! {level} {class} ({role}) here -- room for me in {dungeon}?",
    LFG = "Hi! Want to join us for {dungeon}?",
}
function B.WhisperTemplate(kind)
    local w = db().whisper
    local t = w and w[kind]
    if type(t) ~= "string" or t:gsub("%s", "") == "" then t = B.DEFAULT_WHISPER[kind] end
    return t
end
function B.FillWhisper(t, kind, dungeon, theirName)
    local subs = {
        level = UnitLevel("player"), class = UnitClass("player") or "", role = ROLE_LABEL[myRole()],
        name = theirName or "", dungeon = dungeon or ((kind == "LFM") and "your group" or "a run"),
    }
    return (t:gsub("{(%a+)}", function(k)
        local s = subs[k:lower()]
        return s ~= nil and tostring(s) or nil
    end))
end
function B.WhisperLine(e)
    local v = view(e)
    -- {dungeon} = the short name players type: "SM GY", "Mara"
    return B.FillWhisper(B.WhisperTemplate(v.kind), v.kind, v.tag, e.name)
end

-- own = true: just "/w Name " for your own words (right-click; the user, 2026-11-18: "in case i
-- want to send a custom message i need to be able to right click there name and whisper them")
local function openWhisper(e, own)
    local line = "/w " .. (e.full or e.name) .. " " .. (own and "" or B.WhisperLine(e))
    if ChatFrameUtil and ChatFrameUtil.OpenChat then ChatFrameUtil.OpenChat(line)
    elseif ChatFrame_OpenChat then ChatFrame_OpenChat(line) end
end
B.OpenWhisper = openWhisper

-- A row's tooltip docks beside the board (left of it when there's no room on the right), top-aligned with it,
-- so it never covers the rows. Returns the side it took ("LEFT" / "RIGHT") for VoidScout's card.
local function dockTip(owner)
    GameTooltip:SetOwner(owner, "ANCHOR_NONE")
    GameTooltip:ClearAllPoints()
    local s = board:GetEffectiveScale() / UIParent:GetEffectiveScale()
    if (board:GetRight() or 0) * s + 360 < GetScreenWidth() then
        GameTooltip:SetPoint("TOPLEFT", board, "TOPRIGHT", 4, 0)
        return "RIGHT"
    end
    GameTooltip:SetPoint("TOPRIGHT", board, "TOPLEFT", -4, 0)
    return "LEFT"
end
-- one wrapped tooltip line holding protected Group Finder text: the line is made with a blank, then its font
-- string gets the text by SetText (the only thing protected text allows); nothing if it's empty
local function addProtectedLine(text, r, g, b)
    if text == nil or (not secret(text) and text == "") then return end
    GameTooltip:AddLine(" ", r, g, b, true)
    local fs = _G["GameTooltipTextLeft" .. GameTooltip:NumLines()]
    if fs and not pcall(fs.SetText, fs, text) then fs:SetText(" ") end
end

-- "jump" / "skip" runs (the user, 12-17: "we need a filter for anything saying jump or skip"): chat posts are
-- plain text. A Group Finder title / note is protected text: read in a pcall, and if the game won't let us
-- (B.notesReadable = false), those listings can't be told apart and the filter keeps only chat posts that say it.
local JUMP_WORDS = { "jump", "skip" }
local function saysJump(s)
    s = s:lower()
    for _, w in ipairs(JUMP_WORDS) do if s:find(w, 1, true) then return true end end
    return false
end
function B.IsJumpRun(e)
    if e.chat and e.chat.text and saysJump(e.chat.text) then return true end
    local f = e.finder
    if not f then return false end
    if f.jump == nil then
        local ok, hit = pcall(function()
            return saysJump(tostring(f.title or "") .. " " .. tostring(f.comment or ""))
        end)
        if B.notesReadable == nil then B.notesReadable = ok and true or false end
        f.jump = (ok and hit) and true or false
    end
    return f.jump
end

local function setMsg(fs, e)
    if e.chat and (not e.finder or e.chat.at >= e.finder.at) then
        fs:SetText(e.chat.text)
        return
    end
    local f = e.finder
    local text = f and f.comment
    if text == nil or (not secret(text) and text == "") then text = f and f.title end
    if text == nil then fs:SetText(""); return end
    if not pcall(fs.SetText, fs, text) then fs:SetText("") end   -- protected listing text: show only
end

-- flat dark button: cyan edge on hover, filled cyan when "on"
local function paint(b)
    if b.on then
        b:SetBackdropColor(0, 0.32, 0.45, 1); b:SetBackdropBorderColor(0, 0.78, 1, 1)
        b.t:SetTextColor(1, 1, 1)
    else
        b:SetBackdropColor(0.11, 0.11, 0.15, 1)
        b:SetBackdropBorderColor(b.hover and 0 or 0.28, b.hover and 0.78 or 0.28, b.hover and 1 or 0.34, 1)
        b.t:SetTextColor(b:IsEnabled() and 0.9 or 0.45, b:IsEnabled() and 0.9 or 0.45, b:IsEnabled() and 0.9 or 0.45)
    end
end
local function flatButton(parent, w, h, text)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    B.PixelBox(b)
    b.t = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.t:SetPoint("CENTER"); b.t:SetText(text or "")
    b.SetLabel = function(self, s) self.t:SetText(s) end
    b.SetOn = function(self, on) self.on = on and true or false; paint(self) end
    b:HookScript("OnEnter", function(self) self.hover = true; paint(self) end)
    b:HookScript("OnLeave", function(self) self.hover = false; paint(self) end)
    paint(b)
    return b
end
local function tip(frame, lines)
    frame:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        for i, l in ipairs(lines) do GameTooltip:AddLine(l, i == 1 and 1 or 0.85, i == 1 and 0.82 or 0.85, i == 1 and 0 or 0.85, true) end
        GameTooltip:Show()
    end)
    frame:HookScript("OnLeave", function() GameTooltip:Hide() end)
end

----------------------------------------------------------------------
-- the dungeon tree
----------------------------------------------------------------------
local sideRows, sideOffset, sideScrolled = {}, 0, false

-- The tree follows Blizzard's own Group Finder: its categories in its order (Dungeons, Quests &
-- Zones, Battlegrounds, Custom...), each holding its dungeons / zones; Scarlet Monastery and Dire
-- Maul hold their wings. The user, 2026-11-18: "when you open blizz group finder and you have the
-- 4 main categories, those dont show anywhere in here".
local function treeItems(count, other, total)
    local o = db()
    o.closed = o.closed or {}
    local items = { { kind = "all", label = "All posts", n = total } }
    local function listed(k)
        local d = F.BY_KEY[k]
        -- dungeons always (posts or not); zones / battlegrounds / custom only while they have posts
        return d and ((d.acts and d.kind ~= "other") or (count[k] or 0) > 0)
    end
    -- top-level keys (a wing is represented by its parent), per category
    local byCat, placed, extraRaids = {}, {}, {}
    for k in pairs(F.BY_KEY) do
        local top = F.PARENT[k] or k
        if not placed[top] and listed(k) then
            placed[top] = true
            local cid = B.KeyCat(top) or B.KeyCat(k)
            if cid then
                byCat[cid] = byCat[cid] or {}
                table.insert(byCat[cid], top)
            elseif (F.BY_KEY[top] or {}).kind == "raid" then
                extraRaids[#extraRaids + 1] = top    -- chat raid posts with no Raids category
            end
        end
    end
    local function byLevel(a, b)
        local la, lb = levelsOf(a), levelsOf(b)
        local ma, mb = la and la.min or 99, lb and lb.min or 99
        if ma ~= mb then return ma < mb end
        return nameOf(a) < nameOf(b)
    end
    local function addSection(id, label, list)
        local skey = "c" .. tostring(id)
        local open = not o.closed[skey]
        items[#items + 1] = { kind = "cat", cat = id, skey = skey, label = label, open = open, n = count["cat:" .. tostring(id)] or 0 }
        if not open then return end
        table.sort(list, byLevel)
        for _, k in ipairs(list) do
            local kids = {}
            for c, p in pairs(F.PARENT) do if p == k and listed(c) then kids[#kids + 1] = c end end
            table.sort(kids, byLevel)
            local isOpen = not o.closed[k]      -- wings show until you close them, like Blizzard's own list
            items[#items + 1] = { kind = "key", key = k, depth = 1, kids = (#kids > 0) and kids or nil, open = isOpen }
            if #kids > 0 and isOpen then
                for _, c in ipairs(kids) do items[#items + 1] = { kind = "key", key = c, depth = 2 } end
            end
        end
    end
    for _, c in ipairs(cats) do addSection(c.id, c.name, byCat[c.id] or {}) end
    if #extraRaids > 0 then addSection("raids", "Raids", extraRaids) end
    if other > 0 then items[#items + 1] = { kind = "other", label = "No place named", n = other } end
    return items
end

local function sideRow(i)
    local r = sideRows[i]
    if r then return r end
    r = CreateFrame("Button", nil, board.side)
    r:SetHeight(SIDE_ROWH)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * SIDE_ROWH)
    r:SetPoint("RIGHT", 0, 0)
    r.sel = r:CreateTexture(nil, "BACKGROUND")
    r.sel:SetAllPoints(); r.sel:SetColorTexture(0, 0.6, 0.9, 0.28)
    r.hl = r:CreateTexture(nil, "HIGHLIGHT")
    r.hl:SetAllPoints(); r.hl:SetColorTexture(1, 1, 1, 0.06)
    r.arrow = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.arrow:SetWidth(12)
    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
    r.n = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.n:SetPoint("RIGHT", -4, 0); r.n:SetJustifyH("RIGHT"); r.n:SetTextColor(0, 0.78, 1)
    r.lv = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    r.lv:SetPoint("RIGHT", -24, 0); r.lv:SetJustifyH("RIGHT")
    r.name:SetPoint("RIGHT", r.lv, "LEFT", -4, 0)
    r:RegisterForClicks("LeftButtonUp")
    r:SetScript("OnClick", function(self)
        local it, o = self.item, db()
        if not it then return end
        local x = GetCursorPosition() / self:GetEffectiveScale() - self:GetLeft()
        if it.kind == "cat" then
            local depthX = 18
            if x < depthX or type(it.cat) ~= "number" then
                o.closed[it.skey] = not o.closed[it.skey] or nil          -- the arrow: open / close
            else
                local c = "cat:" .. it.cat
                o.chip = (o.chip ~= c) and c or nil                       -- the name: all of this category
                if o.chip then o.closed[it.skey] = nil end
            end
        elseif it.kind == "all" then
            o.chip = nil
        elseif it.kind == "other" then
            o.chip = (o.chip ~= "other") and "other" or nil
        else
            if it.kids and x < 18 + (it.depth or 0) * 12 then
                o.closed[it.key] = not o.closed[it.key] or nil      -- the arrow: open / close
            else
                o.chip = (o.chip ~= it.key) and it.key or nil
                if it.kids and o.chip then o.closed[it.key] = nil end -- picking a parent shows its wings
            end
        end
        board.offset = 0
        B.Refresh()
    end)
    r:SetScript("OnEnter", function(self)
        local it = self.item
        if it and it.kind == "cat" then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(it.label)
            if type(it.cat) == "number" then
                GameTooltip:AddLine("Click: everything in " .. it.label .. ". Refresh then searches all of it.", 1, 1, 1, true)
            end
            GameTooltip:AddLine("Arrow: open / close.", 0.6, 0.6, 0.6)
            GameTooltip:Show()
            return
        end
        if not (it and it.kind == "key") then return end
        local L = levelsOf(it.key)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(nameOf(it.key))
        if L then GameTooltip:AddLine(("Levels %d-%d%s"):format(L.min, L.max, (L.req and L.req > 0 and L.req < 999) and (", enter at " .. L.req) or ""), 1, 1, 1) end
        GameTooltip:AddLine("Click: show only this. Refresh then searches just this.", 0.6, 0.6, 0.6, true)
        if it.kids then GameTooltip:AddLine("Arrow: show its wings.", 0.6, 0.6, 0.6) end
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    sideRows[i] = r
    return r
end

local function drawTree(items)
    local o = db()
    local visible = math.floor(board.side:GetHeight() / SIDE_ROWH)
    -- first open: scroll so the dungeons at your level are in view
    if not sideScrolled then
        sideScrolled = true
        for i, it in ipairs(items) do
            if it.kind == "key" and fitOf(it.key) == "fit" then sideOffset = math.max(0, i - 5); break end
        end
    end
    -- "All posts" stays pinned on top; the rest scrolls under it
    sideOffset = math.max(0, math.min(sideOffset, #items - visible))
    for i = 1, visible do
        local r = sideRow(i)
        local it = (i == 1) and items[1] or items[i + sideOffset]
        r.item = it
        if not it then r:Hide() else
            r:Show()
            local depth = it.depth or 0
            r.arrow:ClearAllPoints(); r.arrow:SetPoint("LEFT", 2 + depth * 12, 0)
            r.name:ClearAllPoints(); r.name:SetPoint("LEFT", 16 + depth * 12, 0); r.name:SetPoint("RIGHT", r.lv, "LEFT", -4, 0)
            r.lv:SetText(""); r.n:SetText("")
            local selected = false
            if it.kind == "cat" then
                r.arrow:SetText(it.open and "-" or "+")
                r.name:SetText(it.label); r.name:SetTextColor(0, 0.78, 1)
                r.n:SetText(it.n > 0 and it.n or "")
                selected = (type(it.cat) == "number" and o.chip == "cat:" .. it.cat)
            elseif it.kind == "all" or it.kind == "other" then
                r.arrow:SetText("")
                r.name:SetText(it.label); r.name:SetTextColor(0.95, 0.95, 0.95)
                r.n:SetText(it.n > 0 and it.n or "")
                selected = (it.kind == "all" and o.chip == nil) or (it.kind == "other" and o.chip == "other")
            else
                r.arrow:SetText(it.kids and (it.open and "-" or "+") or "")
                r.name:SetText(nameOf(it.key, depth > 0))
                local rgb = FIT_RGB[fitOf(it.key) or ""] or { 0.85, 0.85, 0.85 }
                r.name:SetTextColor(rgb[1], rgb[2], rgb[3])
                local L = levelsOf(it.key)
                r.lv:SetText(L and (L.min .. "-" .. L.max) or "")
                local n = board.count[it.key] or 0
                r.n:SetText(n > 0 and n or "")
                selected = (o.chip == it.key)
            end
            r.sel:SetShown(selected)
        end
    end
end

----------------------------------------------------------------------
-- the rows
----------------------------------------------------------------------
local function makeRow(i)
    local r = CreateFrame("Button", nil, board)
    r:SetHeight(ROWH - 2)
    r:SetPoint("TOPLEFT", SIDE_W + 10, LIST_TOP - (i - 1) * ROWH)
    r:SetPoint("RIGHT", -10, 0)
    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints(); r.bg:SetColorTexture(1, 1, 1, (i % 2 == 0) and 0.035 or 0.015)
    r.hl = r:CreateTexture(nil, "HIGHLIGHT")
    r.hl:SetAllPoints(); r.hl:SetColorTexture(0, 0.78, 1, 0.08)
    r.bar = r:CreateTexture(nil, "ARTWORK")
    r.bar:SetPoint("TOPLEFT"); r.bar:SetPoint("BOTTOMLEFT"); r.bar:SetWidth(3)

    r.x = flatButton(r, 18, 18, "x")
    r.x:SetPoint("RIGHT", -4, 0)
    r.wh = flatButton(r, 62, 20, "Whisper")
    r.wh:SetPoint("RIGHT", r.x, "LEFT", -4, 0)
    r.inv = flatButton(r, 50, 20, "Invite")
    r.inv:SetPoint("RIGHT", r.wh, "LEFT", -4, 0)

    r.age = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    r.age:SetPoint("TOPRIGHT", r.inv, "TOPLEFT", -8, 6); r.age:SetWidth(26); r.age:SetJustifyH("RIGHT")
    r.size = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.size:SetPoint("RIGHT", r.age, "LEFT", -6, 0)
    r.roles = {}
    local prev = r.size
    for j = 3, 1, -1 do
        local t = r:CreateTexture(nil, "OVERLAY")
        t:SetSize(15, 15); t:SetTexture(ROLE_TEX)
        t:SetPoint("RIGHT", prev, "LEFT", -3, 0)
        r.roles[j] = t
        prev = t
    end
    r.kind = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.kind:SetPoint("TOPLEFT", 10, -6); r.kind:SetWidth(30); r.kind:SetJustifyH("LEFT")
    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    -- whispered: a blinking yellow dot; they answered: a steady green one
    r.dot = r:CreateTexture(nil, "OVERLAY")
    r.dot:SetSize(12, 12); r.dot:SetPoint("TOPLEFT", 38, -6)
    r.blink = r.dot:CreateAnimationGroup()
    r.blink:SetLooping("BOUNCE")
    local fade = r.blink:CreateAnimation("Alpha")
    fade:SetFromAlpha(1); fade:SetToAlpha(0.15); fade:SetDuration(0.6)
    -- where they are (the user, 2026-12-12: "add the location column"): the zone the Group Finder gives for the
    -- leader / player, so you don't invite someone in Desolace for a run in Tirisfal. Green = your zone.
    r.zone = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.zone:SetPoint("RIGHT", r.roles[1], "LEFT", -8, 0); r.zone:SetJustifyH("RIGHT"); r.zone:SetWordWrap(false)
    r.name:SetPoint("TOPLEFT", 54, -4); r.name:SetPoint("RIGHT", r.zone, "LEFT", -8, 0)
    r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
    r.dng = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.dng:SetPoint("TOPLEFT", 54, -20); r.dng:SetJustifyH("LEFT"); r.dng:SetWordWrap(false)
    r.msg = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    r.style = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.style:SetPoint("LEFT", r.dng, "RIGHT", 8, 0)
    r.msg:SetPoint("LEFT", r.style, "RIGHT", 8, 0); r.msg:SetPoint("RIGHT", r.inv, "LEFT", -8, 0)
    r.msg:SetJustifyH("LEFT"); r.msg:SetWordWrap(false)

    r.wh:SetScript("OnClick", function() if r.e then openWhisper(r.e) end end)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r:SetScript("OnClick", function(_, button) if r.e then openWhisper(r.e, button == "RightButton") end end)
    r.inv:SetScript("OnClick", function()
        if not r.e then return end
        local invite = (C_PartyInfo and C_PartyInfo.InviteUnit) or InviteUnit
        invite(r.e.full or r.e.name)
        print(TAG .. "invited " .. r.e.name .. ".")
    end)
    r.x:SetScript("OnClick", function() if r.e then B.Hide(r.e.k) end end)
    tip(r.x, { "Hide this player", "Until you /reload." })
    r:SetScript("OnEnter", function(self)
        local e = self.e; if not e then return end
        local v = view(e)
        -- beside the board, never over its rows (the user, 12-17: the tooltip covered three posts and their
        -- Whisper buttons)
        local side = dockTip(self)
        GameTooltip:AddLine(("|c%s%s|r%s"):format(classColor(e.class), e.name, e.level and ("  level " .. e.level) or ""))
        if e.chat then
            GameTooltip:AddLine(e.chat.text, 1, 1, 1, true)
            GameTooltip:AddLine(("%s, %s ago"):format(e.chat.where or "chat", ago(e.chat.at)), 0.6, 0.6, 0.6)
        end
        if e.finder then
            local f = e.finder
            local size = (f.members and f.members > 1) and ("  (" .. f.members .. ((f.maxPlayers or 0) > 0 and ("/" .. f.maxPlayers) or "") .. ")") or "  (solo)"
            GameTooltip:AddLine("Group Finder: " .. (f.tag or "?") .. size, 0.5, 0.8, 1)
            -- the listing's title and note in full (the user, 12-17: "when i hover over i cant see notes at all";
            -- the row cuts them off). Protected text: shown, never read
            addProtectedLine(f.title, 1, 0.82, 0)
            addProtectedLine(f.comment, 1, 1, 1)
        end
        if e.area then
            if B.InMyZone(e.area) then GameTooltip:AddLine("In " .. e.area .. " (your zone)", 0.25, 1, 0.5)
            else GameTooltip:AddLine("In " .. e.area, 0.6, 0.6, 0.6) end
        end
        local w = B.Whispered(e.k)
        if w then
            GameTooltip:AddLine(("You whispered them %s ago%s."):format(ago(w.at), w.replied and (", they answered " .. ago(w.replied) .. " ago") or ", no answer yet"), 1, 0.82, 0)
        end
        for _, k in ipairs(v.keys) do
            local L = levelsOf(k)
            if L then GameTooltip:AddLine(("%s: levels %d-%d"):format(nameOf(k), L.min, L.max), 0.6, 0.6, 0.6) end
        end
        if VoidScout and VoidScout.ForeverCard and not B.Scout(e) then
            GameTooltip:AddLine("VoidScout: not in your recorded fights yet.", 0.6, 0.6, 0.6)
        end
        GameTooltip:AddLine("Click: whisper with your ready line. Right-click: whisper your own words. You press Enter.", 0.4, 1, 0.4, true)
        GameTooltip:Show()
        -- the leader's view: their VoidScout card beside the tooltip, on the side away from the board
        if VoidScout and VoidScout.ForeverCard then VoidScout.ForeverCard:ShowFor(e.name, GameTooltip, side) end
    end)
    r:SetScript("OnLeave", function()
        GameTooltip:Hide()
        if VoidScout and VoidScout.ForeverCard then VoidScout.ForeverCard:HideFor() end
    end)
    return r
end

-- the group's play style, as Blizzard's finder shows it ("Relaxed", "Competitive"...)
local STYLE_COLOR = { "66ccff", "40ff80", "ffd100", "ff8040" }   -- Learning, Relaxed, Serious, Expert
-- VoidScout (optional, loads first): a player's Forever card data, looked up once per redraw
local scoutMemo = {}
function B.Scout(e)
    local FC = VoidScout and VoidScout.ForeverCard
    if not (FC and e and e.name) then return nil end
    local m = scoutMemo[e.k]
    if m == nil then
        local ok, d = pcall(FC.Lookup, e.name)
        m = (ok and d) or false
        scoutMemo[e.k] = m
    end
    return m or nil
end
function B.ClearScout() wipe(scoutMemo) end
if VoidScout and VoidScout.ForeverGear then
    -- an inspect came back: the item level on the rows changes
    VoidScout.ForeverGear.OnUpdate(function() B.ClearScout(); if refreshSoon then refreshSoon() end end)
end

function B.StyleName(s)
    local txt = GetGeneralPlaystyleString and GetGeneralPlaystyleString(s)
    if type(txt) ~= "string" or txt == "" then txt = ({ "Learning", "Relaxed", "Competitive", "Expert" })[s] or "" end
    return txt
end
function B.StyleText(s)
    if type(s) ~= "number" or s <= 0 then return "" end
    local txt = GetGeneralPlaystyleString and GetGeneralPlaystyleString(s)
    if type(txt) ~= "string" or txt == "" then
        txt = ({ "Learning", "Relaxed", "Competitive", "Expert" })[s] or ""
    end
    return txt ~= "" and ("|cff%s%s|r"):format(STYLE_COLOR[s] or "bbbbbb", txt) or ""
end

local function fillRow(r, e)
    r.e = e
    local v = view(e)
    local key = v.keys[1]
    local fit = key and fitOf(key)
    local rgb = FIT_RGB[fit or ""] or { 0.85, 0.85, 0.85 }
    r.bar:SetColorTexture(rgb[1], rgb[2], rgb[3], fit and 0.9 or 0.3)
    -- VoidScout: their score (coloured like VoidScout's card) and item level, when known
    local vs = B.Scout(e)
    local extra = ""
    if vs and vs.overall then
        local sr, sg, sb = VoidScout.ForeverCard.ColorFor(vs.overall)
        extra = extra .. ("  |cff%02x%02x%02x%d|r"):format(sr * 255, sg * 255, sb * 255, vs.overall)
    end
    if vs and vs.ilvl then extra = extra .. "  |cff9d9d9dil " .. vs.ilvl .. "|r" end
    -- the class as a word too (the user, 2026-11-25: "i have to infere there clasee from colors which i dont remember")
    local cw = e.class and ((LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[e.class]) or e.class)
    r.name:SetText(("|c%s%s|r%s%s%s"):format(classColor(e.class), e.name, e.level and ("  |cff9d9d9d" .. e.level .. "|r") or "",
        cw and ("  |c" .. classColor(e.class) .. cw .. "|r") or "", extra))
    r.kind:SetText((v.kind == "LFM") and "|cff40ff80LFM|r" or "|cff66ccffLFG|r")
    -- the zone (Group Finder listings only: a chat post doesn't say where they are)
    local area = e.area
    r.zone:SetText(area or "")
    if area and B.InMyZone(area) then r.zone:SetTextColor(0.25, 1, 0.5) else r.zone:SetTextColor(0.6, 0.6, 0.6) end
    r.zone:SetWidth(area and math.min(math.ceil(r.zone:GetUnboundedStringWidth()) + 2, 120) or 1)
    -- roles: what a group still needs / what a player can do, as icons
    local shown = 0
    for j = 3, 1, -1 do r.roles[j]:Hide() end
    local slot = 3
    for j = 3, 1, -1 do
        local role = ROLE_ORDER[j]
        if v.roles[role] then
            local t = r.roles[slot]
            local c = ROLE_COORD[role]
            t:SetTexCoord(c[1], c[2], c[3], c[4]); t:SetAlpha(1); t:Show()
            slot = slot - 1; shown = shown + 1
        end
    end
    -- a "maybe" for the role filter (a warrior who named no role): its icon, faded
    local want = db().roleWant
    if shown == 0 and want and v.kind == "LFG" and B.RoleFit(e, v, want) == "maybe" then
        local t, c = r.roles[3], ROLE_COORD[want]
        t:SetTexCoord(c[1], c[2], c[3], c[4]); t:SetAlpha(0.35); t:Show()
    end
    local f = e.finder
    local size = ""
    if f and f.members and f.members > 1 and (f.maxPlayers or 0) > 0 then size = f.members .. "/" .. f.maxPlayers
    elseif v.need then size = "+" .. v.need end
    r.size:SetText(size)
    r.age:SetText(ago(v.at))
    local where = key and nameOf(key) or v.tag or "Anything"
    if #v.keys > 1 then where = where .. " +" .. (#v.keys - 1) end
    r.dng:SetText(where); r.dng:SetTextColor(rgb[1], rgb[2], rgb[3])
    r.style:SetText(B.StyleText(f and f.style))
    setMsg(r.msg, e)
    r.inv:SetShown(v.kind == "LFG")
    -- the whispered dot (none once the group is full)
    local w = B.Whispered(e.k)
    local full = f and f.members and (f.maxPlayers or 0) > 0 and f.members >= f.maxPlayers
    if w and not full then
        r.dot:SetTexture(w.replied and "Interface\\COMMON\\Indicator-Green" or "Interface\\COMMON\\Indicator-Yellow")
        r.dot:Show()
        if w.replied then r.blink:Stop(); r.dot:SetAlpha(1) elseif not r.blink:IsPlaying() then r.blink:Play() end
    else
        r.blink:Stop(); r.dot:Hide()
    end
    r:Show()
end

----------------------------------------------------------------------
-- refresh + build
----------------------------------------------------------------------
local function refresh()
    if not (board and board:IsShown()) then return end
    B.ClearScout()
    B.Expire()
    local o = db()
    local list = B.List(o)
    local count, other, total = {}, 0, 0
    for _, e in pairs(entries) do
        if B.Passes(e, o, true) then
            total = total + 1
            local v = view(e)
            if #v.keys == 0 then other = other + 1 end
            local seenP = {}
            for _, k in ipairs(v.keys) do
                count[k] = (count[k] or 0) + 1
                local p = F.PARENT[k]
                if p and not seenP[p] then seenP[p] = true; count[p] = (count[p] or 0) + 1 end
                -- no wing named: it shows under each wing, so it counts there too
                for c, cp in pairs(F.PARENT) do if cp == k then count[c] = (count[c] or 0) + 1 end end
            end
            local seenC = {}
            local function addC(id)
                if id and not seenC[id] then seenC[id] = true; count["cat:" .. id] = (count["cat:" .. id] or 0) + 1 end
            end
            if e.finder then addC(e.finder.cat) end
            for _, k in ipairs(v.keys) do addC(B.KeyCat(k)) end
        end
    end
    board.count = count
    drawTree(treeItems(count, other, total))

    board.offset = math.max(0, math.min(board.offset or 0, #list - NROWS))
    for i = 1, NROWS do
        local e = list[i + board.offset]
        if e then fillRow(board.rows[i], e) else board.rows[i]:Hide(); board.rows[i].e = nil end
    end
    if #list == 0 then
        if o.jumpOnly then
            board.empty:SetText(B.notesReadable == false
                and "No jump or skip runs in LFG chat right now.\nThe game keeps Group Finder notes from addons: untick \"Jump / skip runs only\" to see those."
                or "No posts that say \"jump\" or \"skip\" right now.\nUntick \"Jump / skip runs only\" (bottom left) to see them all.")
        elseif o.roleWant then
            local who = ({ tank = "tanks", heal = "healers", dps = "DPS" })[o.roleWant]
            board.empty:SetText(("No %s%s right now.\nTick Alert to hear when one shows up, even while you quest."):format(who,
                (o.chip and o.chip ~= "other") and (" for " .. nameOf(o.chip)) or ""))
        elseif o.chip and o.chip ~= "other" then
            board.empty:SetText(("No %s posts right now.\nRefresh searches just %s; tick Alert to hear when one shows up."):format(nameOf(o.chip), nameOf(o.chip)))
        else
            board.empty:SetText("Nothing yet. LFG chat posts show up here by themselves;\nRefresh adds the Group Finder listings. Untick \"Fits my level\" to see more.")
        end
    end
    board.empty:SetShown(#list == 0)

    local nChat, nFinder = 0, 0
    for _, e in pairs(entries) do
        if e.chat then nChat = nChat + 1 end
        if e.finder then nFinder = nFinder + 1 end
    end
    board.status:SetText(("%d shown  ·  chat %d  ·  Finder %d%s"):format(#list, nChat, nFinder,
        lastResultsAt and (" (" .. ago(lastResultsAt) .. ")") or ""))
    for _, m in ipairs(board.modes) do m:SetOn(o.mode == m.mode) end
    board.role:SetLabel("I play: " .. ROLE_LABEL[myRole()])
    board.roleCheck.text:SetText((B.Building and B.Building()) and "Fills my group" or "Needs my role")
    local picked = o.chip and o.chip ~= "other"
    if picked then
        board.cat:SetLabel((o.chip:find("^cat:") and "All of " or "Only ") .. nameOf(o.chip))
    else
        local c = currentCat()
        board.cat:SetLabel("In: " .. (c and c.name or "Dungeons"))
    end
    local rw = o.roleWant
    local plural = { tank = "tanks", heal = "healers", dps = "DPS" }
    board.roleWant:SetLabel(rw and ("Role: " .. ROLE_LABEL[rw]) or "Role: any")
    board.roleWant:SetOn(rw ~= nil)
    local canAlert = picked or rw ~= nil
    board.alert:SetEnabled(canAlert)
    -- one line: a long name goes by its short one ("Strat Service"; the button beside it has it in full)
    local short = picked and nameOf(o.chip)
    if short and #short > 13 then short = tagOf(o.chip) end
    board.alertText:SetText((picked and rw and ("Alert: %s %s"):format(short, plural[rw]))
        or (picked and ("Alert me for " .. short)) or (rw and ("Alert me for " .. plural[rw]))
        or "Alert (pick a dungeon or role)")
    board.alertText:SetTextColor(canAlert and 1 or 0.5, canAlert and 1 or 0.5, canAlert and 1 or 0.5)
    local st = {}
    for s = 1, 4 do if o.styles and o.styles[s] then st[#st + 1] = B.StyleName(s) end end
    if o.styles and o.styles[0] then st[#st + 1] = "no style" end
    board.style:SetLabel(#st == 0 and "Style: any" or (#st == 1 and ("Style: " .. st[1]) or ("Style: " .. #st .. " picked")))
    board.style:SetOn(#st > 0)
    if board.jump then board.jump:SetChecked(o.jumpOnly == true) end
end
B.Refresh = refresh

local pending
refreshSoon = function()
    if pending or not (board and board:IsShown()) then return end
    pending = true
    C_Timer.After(0.3, function() pending = false; refresh() end)
end

local function check(parent, label, get, set)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(22, 22)
    cb.text = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cb.text:SetPoint("LEFT", cb, "RIGHT", 0, 0); cb.text:SetText(label)
    cb:SetChecked(get())
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false); board.offset = 0; refresh() end)
    return cb
end

local function line(parent, horizontal)
    local t = parent:CreateTexture(nil, "ARTWORK")
    t:SetColorTexture(0, 0.78, 1, 0.25)
    if horizontal then t:SetHeight(VoidPX()) else t:SetWidth(VoidPX()) end
    return t
end

-- for ListMe.lua (and anything else that adds to the board)
B.UI = { flatButton = function(...) return flatButton(...) end, tip = function(...) return tip(...) end,
         nameOf = nameOf, levelsOf = levelsOf, fitOf = fitOf, ROLE_TEX = ROLE_TEX, ROLE_COORD = ROLE_COORD,
         ROLE_LABEL = ROLE_LABEL, SIDE_W = SIDE_W, W = W, LIST_TOP = LIST_TOP }
B.DB, B.CDB = db, cdb
B.Cats = function() return cats end
B.KindOfCat = kindOfCat
B.onBuild = {}
B.Board = function() return board end

-- the whisper-text editor: a panel over the list
local editor
local function whisperEditor()
    if editor then return editor end
    editor = CreateFrame("Frame", nil, board)
    editor:SetSize(500, 236)
    editor:SetPoint("TOP", board, "TOPLEFT", SIDE_W + (W - SIDE_W) / 2, LIST_TOP - 6)
    editor:SetFrameLevel(board:GetFrameLevel() + 40)
    B.PixelBox(editor)
    editor:SetBackdropColor(0.06, 0.06, 0.09, 0.99)
    editor:SetBackdropBorderColor(0, 0.78, 1, 0.9)
    editor:EnableMouse(true)
    local t = editor:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t:SetPoint("TOPLEFT", 12, -10); t:SetText("Your whisper lines")
    local hint = editor:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("TOPLEFT", 12, -28); hint:SetPoint("RIGHT", -12, 0); hint:SetJustifyH("LEFT")
    hint:SetText("Fill-ins: {dungeon} {level} {class} {role} {name}. Whisper opens the chat box with this line; you press Enter.")
    local boxes = {}
    local function field(kind, label, y)
        local l = editor:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        l:SetPoint("TOPLEFT", 12, y); l:SetText(label)
        local eb = CreateFrame("EditBox", nil, editor, "InputBoxTemplate")
        eb:SetAutoFocus(false); eb:SetMaxLetters(200); eb:SetHeight(20)
        eb:SetPoint("TOPLEFT", 18, y - 14); eb:SetPoint("RIGHT", -14, 0)
        eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
        local p = editor:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        p:SetPoint("TOPLEFT", 18, y - 38); p:SetPoint("RIGHT", -14, 0); p:SetJustifyH("LEFT"); p:SetWordWrap(false)
        eb:SetScript("OnTextChanged", function(self)
            local s = self:GetText()
            if s:gsub("%s", "") == "" then s = B.DEFAULT_WHISPER[kind] end
            p:SetText("Example: " .. B.FillWhisper(s, kind, "Mara", "Lucky"))
        end)
        boxes[kind] = eb
    end
    field("LFM", "To a group (you join them):", -50)
    field("LFG", "To a player (you invite them):", -110)
    local function load()
        for kind, eb in pairs(boxes) do eb:SetText(B.WhisperTemplate(kind)) end
    end
    local save = flatButton(editor, 80, 22, "Save")
    save:SetPoint("BOTTOMRIGHT", -12, 10)
    save:SetScript("OnClick", function()
        local o = db()
        o.whisper = {}
        for kind, eb in pairs(boxes) do
            local s = eb:GetText()
            if s:gsub("%s", "") ~= "" and s ~= B.DEFAULT_WHISPER[kind] then o.whisper[kind] = s end
        end
        if not next(o.whisper) then o.whisper = nil end
        editor:Hide()
    end)
    local reset = flatButton(editor, 80, 22, "Default")
    reset:SetPoint("RIGHT", save, "LEFT", -6, 0)
    reset:SetScript("OnClick", function() for kind, eb in pairs(boxes) do eb:SetText(B.DEFAULT_WHISPER[kind]) end end)
    tip(reset, { "Default", "Puts the built-in lines back in the boxes (Save to keep them)." })
    local cancel = flatButton(editor, 80, 22, "Close")
    cancel:SetPoint("RIGHT", reset, "LEFT", -6, 0)
    cancel:SetScript("OnClick", function() editor:Hide() end)
    editor:SetScript("OnShow", load)
    B.RegisterOverlay(editor)
    editor:Hide()
    return editor
end

local function build()
    if board then return board end
    board = CreateFrame("Frame", "VoidLFGBoard", UIParent)
    board:SetSize(W, H)
    board:SetPoint("CENTER", 0, 40)
    board:SetFrameStrata("HIGH")
    board:SetClampedToScreen(true)
    B.PixelBox(board)
    board:SetBackdropColor(0.035, 0.035, 0.055, 0.96)
    board:SetBackdropBorderColor(0, 0.78, 1, 0.7)
    board:EnableMouse(true)
    board:Hide()
    tinsert(UISpecialFrames, "VoidLFGBoard")
    board.offset = 0

    -- header
    local title = board:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 12, -9); title:SetText("|cff00c7ffVoidLFG|r  |cffffffffLooking for Group|r")
    board.status = board:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    board.wtext = flatButton(board, 92, 20, "Whisper text")
    board.wtext:SetPoint("TOPRIGHT", -34, -7)
    board.wtext:SetScript("OnClick", function()
        local ed = whisperEditor()
        if ed:IsShown() then ed:Hide() else ed:Show() end
    end)
    tip(board.wtext, { "Whisper text", "Change the lines Whisper puts in your chat box." })
    board.status:SetPoint("RIGHT", board.wtext, "LEFT", -10, 0); board.status:SetJustifyH("RIGHT")
    local close = flatButton(board, 20, 20, "x")
    close:SetPoint("TOPRIGHT", -8, -7)
    close:SetScript("OnClick", function() board:Hide() end)
    local hl = line(board, true); hl:SetPoint("TOPLEFT", 1, -32); hl:SetPoint("TOPRIGHT", -1, -32)

    -- left: the dungeon tree
    local sideBg = board:CreateTexture(nil, "BACKGROUND", nil, 1)
    sideBg:SetPoint("TOPLEFT", 1, -33); sideBg:SetPoint("BOTTOMLEFT", 1, 1); sideBg:SetWidth(SIDE_W)
    sideBg:SetColorTexture(1, 1, 1, 0.025)
    local vl = line(board, false); vl:SetPoint("TOPLEFT", SIDE_W + 1, -33); vl:SetPoint("BOTTOMLEFT", SIDE_W + 1, 1)
    board.side = CreateFrame("Frame", nil, board)
    -- bottom 38 px: the jump / skip check (the tree fits its rows to the height that's left)
    board.side:SetPoint("TOPLEFT", 6, -38); board.side:SetPoint("BOTTOMRIGHT", board, "BOTTOMLEFT", SIDE_W - 4, 38)
    board.side:EnableMouseWheel(true)
    board.side:SetScript("OnMouseWheel", function(_, d) sideOffset = math.max(0, sideOffset - d * 3); refresh() end)
    -- jump / skip runs only (the user, 12-17: "we need a filter for anything saying jump or skip"; a menu entry under
    -- Style wasn't found: "i dont see a check for jump or skip"), on the board itself, bottom left
    local sl = line(board, true); sl:SetPoint("BOTTOMLEFT", 1, 38); sl:SetPoint("BOTTOMRIGHT", board, "BOTTOMLEFT", SIDE_W, 38)
    board.jump = check(board, "Jump / skip runs only", function() return db().jumpOnly == true end,
        function(v) db().jumpOnly = v or nil end)
    board.jump:SetPoint("BOTTOMLEFT", 10, 9)
    board.jump:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Jump / skip runs only", 1, 1, 1)
        GameTooltip:AddLine("Only posts that say \"jump\" or \"skip\": Scholomance helm runs, Dire Maul jump runs...", 0.8, 0.8, 0.8, true)
        if B.notesReadable == false then
            GameTooltip:AddLine("The game keeps Group Finder notes from addons, so this finds the groups that say it in chat.", 1, 0.5, 0.25, true)
        end
        GameTooltip:Show()
    end)
    board.jump:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- right: filters
    board.modes = {}
    local prev
    for _, m in ipairs({ { "LFM", "Groups", "Groups looking for players: you join them." },
                         { "LFG", "Players", "Players looking for a group: you invite them." },
                         { "ALL", "Both", "Groups and players." } }) do
        local b = flatButton(board, 56, 20, m[2])   -- 56 (was 62): room for "All languages"
        -- a 3 px gap: overlapping them by 1 hid each one's right edge (seen live 2026-11-18)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 3, 0) else b:SetPoint("TOPLEFT", SIDE_W + 10, -39) end
        b.mode = m[1]
        b:SetScript("OnClick", function() db().mode = m[1]; board.offset = 0; refresh() end)
        tip(b, { m[2], m[3] })
        board.modes[#board.modes + 1] = b
        prev = b
    end
    local c1 = check(board, "Fits my level", function() return db().fitLevel end, function(v) db().fitLevel = v end)
    c1:SetPoint("LEFT", prev, "RIGHT", 8, 0)
    local c2 = check(board, "Needs my role", function() return db().wantRole end, function(v) db().wantRole = v end)
    board.roleCheck = c2
    c2:SetPoint("LEFT", c1.text, "RIGHT", 6, 0)
    local c3 = check(board, "All languages", function() return db().allLang ~= false end, function(v) db().allLang = v end)
    c3:SetPoint("LEFT", c2.text, "RIGHT", 6, 0)
    tip(c3, { "All languages", "Search also finds groups listed in other languages (German, French, Spanish...). The game's own Group Finder shows only your language.",
        "Takes effect at your next Search." })
    board.role = flatButton(board, 92, 20, "I play: DPS")
    board.role:SetPoint("TOPRIGHT", -10, -39)
    board.role:SetScript("OnClick", function()
        local nextRole = { tank = "heal", heal = "dps", dps = "tank" }
        cdb().role = nextRole[myRole()]; refresh()
    end)
    tip(board.role, { "Your role", "Used by \"Needs my role\" and in your whisper. Click to change." })

    -- right: the rows
    board.rows = {}
    for i = 1, NROWS do board.rows[i] = makeRow(i) end
    board.empty = board:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    board.empty:SetPoint("TOP", board, "TOPLEFT", SIDE_W + (W - SIDE_W) / 2, LIST_TOP - 60)
    board.empty:SetWidth(W - SIDE_W - 60)
    board:EnableMouseWheel(true)
    board:SetScript("OnMouseWheel", function(_, d) board.offset = math.max(0, board.offset - d * 3); refresh() end)

    -- bottom bar: [what Refresh looks in] ... [Alert]
    local bl = line(board, true); bl:SetPoint("BOTTOMLEFT", SIDE_W + 2, 38); bl:SetPoint("BOTTOMRIGHT", -1, 38)
    board.cat = flatButton(board, 196, 22, "In: Dungeons")   -- fits "Only Scarlet Monastery - Cathedral"
    board.cat.t:SetWidth(188); board.cat.t:SetWordWrap(false)
    -- the Refresh slot (the secure round-arrow button is laid over it), bottom left
    board.slot = CreateFrame("Frame", nil, board)
    board.slot:SetSize(22, 22); board.slot:SetPoint("BOTTOMLEFT", SIDE_W + 10, 9)
    board.cat:SetPoint("LEFT", board.slot, "RIGHT", 6, 0)
    board.cat:SetScript("OnClick", function()
        local o = db()
        if o.chip and o.chip ~= "other" then o.chip = nil; refresh(); return end   -- back to the whole list
        if #cats == 0 then B.LoadActivities() end
        local cur = currentCat()
        local idx = 1
        for i, c in ipairs(cats) do if cur and c.id == cur.id then idx = i end end
        local nxt = cats[(idx % math.max(1, #cats)) + 1]
        if nxt then o.cat = nxt.name end
        refresh()
    end)
    tip(board.cat, { "What Search looks in", "A dungeon picked on the left: just that dungeon (click to go back to all).",
        "Nothing picked: a whole Group Finder category -- click to switch." })
    -- play style filter (the user, 2026-11-18: "be able to only select relaxed, or competitive and
    -- so farth to only see those ones"): a menu of tick boxes; nothing ticked = all
    board.style = flatButton(board, 104, 22, "Style: any")
    board.style:SetPoint("LEFT", board.cat, "RIGHT", 6, 0)
    board.style:SetScript("OnClick", function(self)
        local o = db()
        o.styles = o.styles or {}
        if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
        MenuUtil.CreateContextMenu(self, function(_, root)
            root:CreateTitle("Show only")
            for s = 1, 4 do
                root:CreateCheckbox(B.StyleName(s), function() return o.styles[s] == true end,
                    function() o.styles[s] = not o.styles[s] or nil; board.offset = 0; refresh() end)
            end
            root:CreateCheckbox("No style (chat posts)", function() return o.styles[0] == true end,
                function() o.styles[0] = not o.styles[0] or nil; board.offset = 0; refresh() end)
            root:CreateButton("Show all", function() o.styles = {}; board.offset = 0; refresh() end)
        end)
    end)
    tip(board.style, { "Play style", "Show only groups with the styles you tick (Relaxed, Competitive...). Nothing ticked = all." })
    -- one role (the user, 2026-11-19: "really hard to find a tank, can we add a filter in the players")
    board.roleWant = flatButton(board, 72, 22, "Role: any")
    board.roleWant:SetPoint("LEFT", board.style, "RIGHT", 6, 0)
    board.roleWant:SetScript("OnClick", function()
        local o = db()
        local NEXT = { [""] = "tank", tank = "heal", heal = "dps", dps = false }
        o.roleWant = NEXT[o.roleWant or ""] or nil
        board.offset = 0; refresh()
    end)
    tip(board.roleWant, { "Role", "Players: only those who play it. A warrior, paladin or druid (priest, shaman... for heals) who named no role counts as a maybe (faded icon): worth a whisper.",
        "Groups: only those that still need it. Click: any -> Tank -> Heal -> DPS.",
        "With Alert ticked: a sound and a line on screen when one shows up, even with the board closed." })
    -- your own VoidScout card (VoidScout installed): in the header, left of the other header
    -- buttons (List me and Replies come from ListMe.lua / Replies.lua's onBuild, so it's placed
    -- after them, below; it sat on top of List me first, seen live 2026-11-19)
    local myScore
    if VoidScout and VoidScout.ForeverCard then
        board.myScore = flatButton(board, 80, 20, "My score")
        myScore = board.myScore
        board.myScore:SetScript("OnClick", function() VoidScout.ForeverCard:ToggleMine() end)
        tip(board.myScore, { "My score", "Your VoidScout card: score, Commitment, each part, item level, and what to work on." })
    end
    board.alert = CreateFrame("CheckButton", nil, board, "UICheckButtonTemplate")
    board.alert:SetSize(22, 22); board.alert:SetPoint("BOTTOMRIGHT", -152, 9)
    board.alertText = board:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    board.alertText:SetPoint("LEFT", board.alert, "RIGHT", 0, 0); board.alertText:SetWidth(147); board.alertText:SetJustifyH("LEFT")
    board.alert:SetChecked(db().alert)
    board.alert:SetScript("OnClick", function(self) db().alert = self:GetChecked() and true or false end)
    tip(board.alert, { "Alert", "A sound, a chat line (click the name to whisper) and a line on screen when a new post that fits your picks shows up (a dungeon on the left and/or a Role), even with this window closed.",
        "Quiet once your group is full or has the role. LFG chat is watched all the time; Group Finder listings come in when Refresh is pressed (the game needs a key press: bind \"Refresh the Group Finder\" in Key Bindings and tap it now and then)." })

    ns.Move(board, { db = function() return VoidLFGDB end, key = "board", onMoved = syncSearch })
    board:HookScript("OnShow", function() board.offset = 0; refresh(); C_Timer.After(0, syncSearch) end)
    board:HookScript("OnHide", function() syncSearch() end)
    local tick = 0
    -- the secure buttons follow the board while it's dragged (the user, 2026-11-18: "if i move
    -- the main box the search buttons stays put till i place the main box"); out of combat only,
    -- and in combat they're hidden by their holder anyway
    local lastX, lastY
    board:SetScript("OnUpdate", function(_, el)
        tick = tick + el
        if tick > 15 then tick = 0; refresh() end
        local x, y = board:GetLeft(), board:GetTop()
        if x and (x ~= lastX or y ~= lastY) and not InCombatLockdown() then
            lastX, lastY = x, y
            syncSearch()
        end
    end)
    for _, fn in ipairs(B.onBuild) do fn(board) end
    if myScore then
        title:SetText("|cff00c7ffVoidLFG|r")      -- one more button up here: the counts need the room
        local left = rawget(board, "replies") or rawget(board, "listme") or board.wtext
        myScore:ClearAllPoints(); myScore:SetPoint("RIGHT", left, "LEFT", -6, 0)
        board.status:ClearAllPoints(); board.status:SetPoint("RIGHT", myScore, "LEFT", -10, 0)
    end
    return board
end

function VoidLFGF_Toggle()
    build()
    if board:IsShown() then board:Hide() else board:Show() end
end
B.Toggle = VoidLFGF_Toggle
B.Build = build

----------------------------------------------------------------------
-- Events, keys, hub, slash
----------------------------------------------------------------------
BINDING_HEADER_VOIDLFG = "VoidLFG"
BINDING_NAME_VOIDLFG_TOGGLE = "Open the LFG board"
_G["BINDING_NAME_CLICK VoidLFGSearchBtn:LeftButton"] = "Refresh the Group Finder"

local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "LFG_LIST_AVAILABILITY_UPDATE", "LFG_LIST_SEARCH_RESULTS_RECEIVED",
    "LFG_LIST_SEARCH_RESULT_UPDATED", "LFG_LIST_SEARCH_FAILED", "CHAT_MSG_CHANNEL", "CHAT_MSG_GUILD",
    "CHAT_MSG_YELL", "CHAT_MSG_WHISPER_INFORM", "CHAT_MSG_WHISPER", "CHANNEL_UI_UPDATE", "UPDATE_CHAT_WINDOWS", "PLAYER_REGEN_ENABLED", "PLAYER_LEVEL_UP" }) do
    ev:RegisterEvent(e)
end
ev:SetScript("OnEvent", function(_, event, ...)
    if event == "CHAT_MSG_CHANNEL" then
        local text, sender, _, _, _, _, _, _, base, _, _, guid = ...
        if secret(base) or not channelCounts(base) then return end
        B.AddChat(text, sender, guid, base)
    elseif event == "CHAT_MSG_GUILD" then
        local text, sender, _, _, _, _, _, _, _, _, _, guid = ...
        B.AddChat(text, sender, guid, "Guild")
    elseif event == "CHAT_MSG_YELL" then
        local text, sender, _, _, _, _, _, _, _, _, _, guid = ...
        B.AddChat(text, sender, guid, "Yell")
    elseif event == "CHAT_MSG_WHISPER_INFORM" then
        local _, target = ...
        B.NoteWhisper(target, true)
    elseif event == "CHAT_MSG_WHISPER" then
        local _, sender = ...
        B.NoteWhisper(sender, false)
    elseif event == "LFG_LIST_SEARCH_RESULTS_RECEIVED" then
        B.FinderResults(searchingCat, searchingActs)
        searchingCat, searchingActs = nil, nil
    elseif event == "LFG_LIST_SEARCH_RESULT_UPDATED" then
        local id = ...
        if B.Received(id) then B.AddFinder(id); if refreshSoon then refreshSoon() end end
    elseif event == "LFG_LIST_SEARCH_FAILED" then
        searchingCat, searchingActs = nil, nil
        if board and board.status then board.status:SetText("Search failed -- the server allows one every few seconds.") end
    elseif event == "PLAYER_ENTERING_WORLD" or event == "LFG_LIST_AVAILABILITY_UPDATE" then
        if VoidLFGDB then VoidLFGDB.borderProbe = nil end   -- the 11-18 border probe's data
        if C_LFGList.RequestAvailableActivities and event == "PLAYER_ENTERING_WORLD" then C_LFGList.RequestAvailableActivities() end
        B.LoadActivities()
    elseif event == "CHANNEL_UI_UPDATE" or event == "UPDATE_CHAT_WINDOWS" then
        B.ResetChannels()
    elseif event == "PLAYER_REGEN_ENABLED" then
        if syncPending then syncSearch() end
    elseif event == "PLAYER_LEVEL_UP" then
        if refreshSoon then refreshSoon() end
    end
end)

VoidHubLaunchers = VoidHubLaunchers or {}
VoidHubLaunchers.VoidLFG = {
    icon = "Interface\\Icons\\INV_Misc_GroupNeedMore",
    onClick = function() VoidLFGF_Toggle() end,
}

SLASH_VOIDLFGF1 = "/vlfg"
SLASH_VOIDLFGF2 = "/lfgboard"
SlashCmdList.VOIDLFGF = function() VoidLFGF_Toggle() end
