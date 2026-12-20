-- VoidLFG Forever: "List me" on the board. The user, 2026-11-18: "i have a way to list myself,
-- put in a message and what im listing for and i dont see that in here" -> "yes build both".
--   * Group Finder listing: tick what you list for (one category at a time, your level first),
--     your roles, List me / Update / Remove. CreateListing / UpdateListing need a hardware event,
--     so List and Remove are secure macro buttons like Search.
--   * The listing's NOTE can't be written by an addon: Blizzard's box is protected
--     (StoreSecureReference + SetSecurityDisableSetText/Paste in Blizzard_LFGVanilla_Listing.xml).
--     But the game reads the note from that one box whoever lists, so the panel SHOWS Blizzard's real box
--     (B.TakeNote / B.GiveNote, 2026-12-07): type there, List me sends it. While Blizzard's Group Finder is
--     open the box is back in it; then "Write note" opens it on the listing page, picks set (VoidLFGF_PrepNote).
--   * Chat post: your own line, sent to the LFG channel you pick with one click (a click is the
--     hardware event chat channels need); {dungeons} {level} {class} {role} filled in.
-- WoW Forever only.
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
local B = F.Board
local U = B.UI
local db, cdb = B.DB, B.CDB
local TAG = "|cff00c7ffVoidLFG|r "
local SendChatMessage = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage

local panel
local lastList, lastPost = 0, 0
local CHECK_ROWS, CHECK_COLS = 7, 2

local function secret(v) return issecretvalue and issecretvalue(v) end

----------------------------------------------------------------------
-- what you list for
----------------------------------------------------------------------
-- categories you can list in from here: not ones that need a typed note (Custom picks its
-- activity itself and requires the protected note)
local function listCats()
    local out = {}
    for _, c in ipairs(B.Cats()) do
        local ci = C_LFGList.GetLfgCategoryInfo and C_LFGList.GetLfgCategoryInfo(c.id)
        if not (ci and ci.autoChooseActivity) then out[#out + 1] = c end
    end
    return out
end

local function curCat()
    local want = cdb().listCat
    local list = listCats()
    for _, c in ipairs(list) do if c.id == want then return c end end
    for _, c in ipairs(list) do if B.KindOfCat(c.id) == "dungeon" then return c end end
    return list[1]
end
B.ListCat = curCat

local function ticked()
    local c = cdb()
    c.listKeys = c.listKeys or {}
    -- Stratholme was one tick for both gates before 12-19
    if c.listKeys.strat then c.listKeys.strat = nil; c.listKeys.stratmain = true; c.listKeys.stratud = true end
    return c.listKeys
end

-- the dungeons / zones of a category, lowest level first; fitsOnly = only those at your level
function B.ListChoices(cat, fitsOnly)
    local out = {}
    if not cat then return out end
    for k, d in pairs(F.BY_KEY) do
        if d.cat == cat.id and d.acts and #d.acts > 0 then
            local fit = U.fitOf(k)
            if not fitsOnly or fit == nil or fit == "fit" or ticked()[k] then out[#out + 1] = k end
        end
    end
    table.sort(out, function(a, b)
        local la, lb = U.levelsOf(a), U.levelsOf(b)
        local ma, mb = la and la.min or 99, lb and lb.min or 99
        if ma ~= mb then return ma < mb end
        return U.nameOf(a) < U.nameOf(b)
    end)
    return out
end

-- the activity ids of what's ticked in the current category
function B.ListActs()
    local cat = curCat()
    if not cat then return {}, nil end
    local acts, seen = {}, {}
    for k in pairs(ticked()) do
        local d = F.BY_KEY[k]
        if d and d.cat == cat.id then
            for _, a in ipairs(d.acts or {}) do
                if not seen[a] then seen[a] = true; acts[#acts + 1] = a end
            end
        end
    end
    table.sort(acts)
    return acts, cat
end

-- short names of what's ticked: "ZF, Mara"
function B.ListedTags()
    local cat = curCat()
    local out = {}
    for _, k in ipairs(B.ListChoices(cat, false)) do
        if ticked()[k] then out[#out + 1] = B.TagOf(k) end
    end
    return out
end

----------------------------------------------------------------------
-- roles (Blizzard's own solo roles, the same ones its List Self page sets)
----------------------------------------------------------------------
local function roles()
    local r = C_LFGListRoles and C_LFGListRoles.GetRoles and C_LFGListRoles.GetRoles()
    return type(r) == "table" and r or {}
end
local function setRole(role, on)
    local cur = roles()
    local t = { tank = cur.tank and true or false, healer = cur.healer and true or false, dps = cur.dps and true or false }
    t[role] = on and true or false
    if C_LFGListRoles and C_LFGListRoles.SetRoles then C_LFGListRoles.SetRoles(t) end
end
B.SetListRole = setRole
B.ListRoles = roles

----------------------------------------------------------------------
-- listing state
----------------------------------------------------------------------
function B.IsListed() return C_LFGList.HasActiveEntryInfo() and true or false end

-- the activity ids of your live listing (NeverSecret per the API docs)
local function activeActs()
    local info = C_LFGList.GetActiveEntryInfo and C_LFGList.GetActiveEntryInfo()
    if type(info) ~= "table" or secret(info.activityIDs) or type(info.activityIDs) ~= "table" then return nil end
    return info.activityIDs
end

-- the names of what you're listed for, from the live listing
function B.ListedFor()
    local acts = activeActs()
    if not acts then return nil end
    local out, seen = {}, {}
    for _, aid in ipairs(acts) do
        for k, d in pairs(F.BY_KEY) do
            if d.acts and not seen[k] then
                for _, a in ipairs(d.acts) do if a == aid then seen[k] = true; out[#out + 1] = B.TagOf(k) end end
            end
        end
    end
    return out
end

-- "Your dungeons" on the board (the user, 2026-12-08: "i originally had 3 dungeons marked, i did 1, unchecked it and
-- relisted but under groups all im seeing is the dungen i already did" -- the board stayed on the dungeon picked in
-- its tree). The set = what your live listing is for, else what's ticked here.
function B.ListedKeySet()
    local set = {}
    local acts = activeActs()
    if acts then
        for _, aid in ipairs(acts) do
            for k, d in pairs(F.BY_KEY) do
                if d.acts then
                    for _, a in ipairs(d.acts) do if a == aid then set[k] = true end end
                end
            end
        end
    else
        local cat = curCat()
        for k in pairs(ticked()) do
            local d = F.BY_KEY[k]
            if d and cat and d.cat == cat.id then set[k] = true end
        end
    end
    return set
end

-- what Refresh searches for "your dungeons": activity ids + their category (nil = nothing listed or ticked)
function B.ListedSearch()
    local acts = activeActs()
    if acts and #acts > 0 then
        local info = C_LFGList.GetActivityInfoTable(acts[1])
        local copy = {}
        for i, a in ipairs(acts) do copy[i] = a end
        if info and info.categoryID then return copy, info.categoryID end
    end
    local t, cat = B.ListActs()
    if cat and #t > 0 then return t, cat.id end
end

----------------------------------------------------------------------
-- secure actions (macrotext /run, like Search)
----------------------------------------------------------------------
function VoidLFGF_List()
    if GetTime() - lastList < 1 then return end
    lastList = GetTime()
    local acts = B.ListActs()
    if #acts == 0 then print(TAG .. "tick at least one dungeon to list for."); return end
    local r = roles()
    if not (r.tank or r.healer or r.dps) then print(TAG .. "pick at least one role."); return end
    if C_LFGList.HasActiveEntryInfo() then
        C_LFGList.UpdateListing({ activityIDs = acts })
    else
        C_LFGList.CreateListing({ activityIDs = acts })
    end
    -- a board narrowed to one dungeon / category follows the listing instead (the whole list stays the whole list)
    local o = db()
    if o.chip and o.chip ~= "other" and o.chip ~= "listed" then
        o.chip = "listed"
        if B.Refresh then B.Refresh() end
    end
end

function VoidLFGF_Unlist()
    if GetTime() - lastList < 1 then return end
    lastList = GetTime()
    if C_LFGList.HasActiveEntryInfo() then C_LFGList.RemoveListing() end
end

-- Created at load (never in combat, never on a timer); registered for down AND up, so they fire
-- whatever ActionButtonUseKeyDown says (Forever turns it on).
local function secureButton(name, macro, label, primary)
    local b = CreateFrame("Button", name, B.SecureHolder, "SecureActionButtonTemplate")
    b:RegisterForClicks("AnyDown", "AnyUp")
    b:SetAttribute("type", "macro")
    b:SetAttribute("macrotext", macro)
    B.PixelBox(b)
    if primary then
        b:SetBackdropColor(0, 0.32, 0.45, 1); b:SetBackdropBorderColor(0, 0.78, 1, 1)
    else
        b:SetBackdropColor(0.11, 0.11, 0.15, 1); b:SetBackdropBorderColor(0.28, 0.28, 0.34, 1)
    end
    b.t = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.t:SetPoint("CENTER"); b.t:SetText(label)
    b:SetHighlightTexture("Interface\\Buttons\\WHITE8X8")
    b:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.12)
    b:SetSize(100, 22)
    b:Hide()
    return b
end
local listBtn = secureButton("VoidLFGListBtn", "/run VoidLFGF_List()", "List me", true)
local unlistBtn = secureButton("VoidLFGUnlistBtn", "/run VoidLFGF_Unlist()", "Remove")
local noteBtn = secureButton("VoidLFGNoteBtn", "/click LFDMicroButton", "Write note")
local function tipOn(b, lines)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        for i, l in ipairs(lines) do GameTooltip:AddLine(l, i == 1 and 1 or 0.85, i == 1 and 0.82 or 0.85, i == 1 and 0 or 0.85, true) end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
end
tipOn(listBtn, { "List me", "Puts you in the Group Finder for what's ticked, with your roles and the note in the box below. When you're listed it updates your listing." })
tipOn(unlistBtn, { "Remove", "Takes your Group Finder listing down." })
tipOn(noteBtn, { "Write note", "Opens Blizzard's Group Finder on its listing page, with what you ticked here already picked and the cursor in the note box: just type.",
    "Only Blizzard's own box can set a listing's note -- no addon can write it. List me (here or there) sends the note with your listing." })

-- After the secure /click opened Blizzard's Group Finder (the user, 2026-12-07: "why cant it just
-- open with what i want selected then i just type the note in"): go to its listing tab, pick our
-- category and ticked activities in it (when you're not listed yet; a live listing loads itself),
-- and focus the note box. The selection is plain frame state (LFGListingFrame.categorySelection /
-- .activities, nothing protected); CreateListing reads the note from Blizzard's own secure box
-- whoever calls it, and addons call CreateListing themselves (VoidLFGF_List above).
local lastPrep = 0
function VoidLFGF_PrepNote()
    local pf, lf = _G.LFGParentFrame, _G.LFGListingFrame
    if not (pf and lf and pf:IsShown() and lf.SetCategorySelection) then return end
    if pf.selectedTab ~= 1 and _G.LFGParentFrameTab1_OnClick then _G.LFGParentFrameTab1_OnClick() end
    if LFGListingUtil_CanEditListing and not LFGListingUtil_CanEditListing() then return end
    if not C_LFGList.HasActiveEntryInfo() then
        local acts, cat = B.ListActs()
        if cat and #acts > 0 then
            if lf:GetCategorySelection() ~= cat.id then lf:SetCategorySelection(cat.id) end
            lf:SetAllActivities(false, true)
            -- allowCreate: Blizzard fills .activities through its own level filter, so a pick outside
            -- it (our "my level only" off) would be dropped silently
            for _, a in ipairs(acts) do lf:SetActivity(a, true, true, true) end
            if lf.ActivityView and LFGListingActivityView_UpdateActivities then
                LFGListingActivityView_UpdateActivities(lf.ActivityView)
            end
        end
    end
    local eb = lf.ActivityView and lf.ActivityView.Comment and lf.ActivityView.Comment.EditBox
    if eb and eb:IsVisible() and eb:IsEnabled() then eb:SetFocus() end
end
-- Blizzard's own note box INSIDE our panel (the user, 2026-12-07: "why cant i type the note in voidlfg ... and all
-- i have to do is hit list self"). An addon can't write the note (SetText and paste are both disabled on that box),
-- but the game reads the note from that one box (StoreSecureReference "LFGListingComment") whoever lists, so we
-- show the real box here: you type in it, List me sends it. It's a plain ScrollFrame (not protected), so moving it
-- is allowed in or out of combat. It goes back to Blizzard's listing page whenever Blizzard's Group Finder opens
-- or our panel closes, re-anchored the way LFGListingActivityView_OnShow places it.
local noteHome, noteLevel, noteHooked
local function noteFrame()
    local c = _G.LFGListingComment
    return (c and c.EditBox) and c or nil
end
function B.NoteInPanel()
    local c = noteFrame()
    return c and panel and panel.noteHolder and c:GetParent() == panel.noteHolder or false
end
function B.GiveNote()
    local c = noteFrame()
    if not (c and noteHome) or c:GetParent() == noteHome then return end
    c:SetParent(noteHome)
    c:ClearAllPoints()
    if noteHome.ScrollBox and not noteHome.ScrollBox:IsShown() then
        c:SetPoint("CENTER", 0, 20); c:SetHeight(110)                                  -- a note-only category
    else
        c:SetPoint("BOTTOM", 0, 19 + (noteHome.VoiceChatDropdown and 36 or 0)); c:SetHeight(47)
    end
    c:SetWidth(285); c.EditBox:SetWidth(285 - 18)
    if noteLevel then c:SetFrameLevel(noteLevel) end
    if panel and panel.noteMissing then panel.noteMissing:Show() end
    B.SyncSecure()
end
-- fresh: the panel just opened (when you're listed, load your live listing's note into the box, as Blizzard does)
function B.TakeNote(fresh)
    local c = noteFrame()
    if not (c and panel and panel:IsShown() and panel.noteHolder) then return end
    local pf = _G.LFGParentFrame
    if not noteHooked and pf then
        noteHooked = true
        pf:HookScript("OnShow", function() B.GiveNote() end)
        pf:HookScript("OnHide", function() B.TakeNote() end)
    end
    if pf and pf:IsShown() then return end -- Blizzard's window has it now
    if not noteHome then noteHome, noteLevel = c:GetParent(), c:GetFrameLevel() end
    if c:GetParent() ~= panel.noteHolder then c:SetParent(panel.noteHolder) end
    c:ClearAllPoints(); c:SetAllPoints(panel.noteHolder)
    c.EditBox:SetWidth(math.max(60, panel.noteHolder:GetWidth() - 18))
    c:SetFrameLevel(panel:GetFrameLevel() + 5)
    c:Show()
    if fresh and C_LFGList.HasActiveEntryInfo() and C_LFGList.CopyActiveEntryInfoToCreationFields then
        C_LFGList.CopyActiveEntryInfoToCreationFields()
    end
    panel.noteMissing:Hide()
    B.SyncSecure()
end

noteBtn:SetScript("PostClick", function()
    if GetTime() - lastPrep < 0.5 then return end
    lastPrep = GetTime()
    C_Timer.After(0.05, VoidLFGF_PrepNote)
end)

----------------------------------------------------------------------
-- chat post
----------------------------------------------------------------------
B.DEFAULT_CHAT_AD = "LFG {dungeons} - {level} {class} {role}"
B.DEFAULT_CHAT_AD_LFM = "LFM {dungeons} need {need}"

----------------------------------------------------------------------
-- building a group (the user, 2026-11-18: "what if i want to build a group, where do i do that"
-- -> "yes build all three": an LFM line with the roles you still need, a filter for players who
-- fill them, and a replies list)
----------------------------------------------------------------------
-- Building = you lead a party; or you said so with the panel's switch (cleared when you join or
-- leave a group).
function B.Building()
    local o = cdb().building
    if o ~= nil then return o end
    return (IsInGroup() and UnitIsGroupLeader("player")) and true or false
end
function B.SetBuilding(v) cdb().building = v end

-- What a 5-player group still needs: 1 tank, 1 healer, 3 damage. Your own role is your Blizzard
-- role or the board's "I play"; a member with no role set counts toward damage.
function B.GroupNeeds()
    if IsInRaid() then
        -- raids: no fixed role split here; just how many places are left
        local size = GetNumGroupMembers and GetNumGroupMembers() or 0
        return { tank = false, heal = false, dps = 0, size = size, open = math.max(0, 40 - size), raid = true }
    end
    local units = { "player" }
    if not IsInRaid() then
        for i = 1, 4 do if UnitExists("party" .. i) then units[#units + 1] = "party" .. i end end
    end
    local have = { TANK = 0, HEALER = 0, DAMAGER = 0, NONE = 0 }
    local mine = ({ tank = "TANK", heal = "HEALER", dps = "DAMAGER" })[B.MyRole()]
    for _, u in ipairs(units) do
        local r = UnitGroupRolesAssigned and UnitGroupRolesAssigned(u)
        if secret(r) or not have[r or ""] then r = "NONE" end
        if u == "player" and r == "NONE" then r = mine end
        have[r] = have[r] + 1
    end
    local open = math.max(0, 5 - #units)
    local tank = have.TANK < 1 and open > 0
    local heal = have.HEALER < 1 and open > 0
    local dps = math.max(0, 3 - have.DAMAGER - have.NONE)
    dps = math.min(dps, math.max(0, open - (tank and 1 or 0) - (heal and 1 or 0)))
    return { tank = tank, heal = heal, dps = dps, size = #units, open = open }
end

-- "tank + heals + 2 dps", or "1 more" when the roles are covered
function B.NeedText()
    local n = B.GroupNeeds()
    if n.open == 0 then return "nothing (full)" end
    local parts = {}
    if n.tank then parts[#parts + 1] = "tank" end
    if n.heal then parts[#parts + 1] = "heals" end
    if n.dps > 0 then parts[#parts + 1] = n.dps .. " dps" end
    if #parts == 0 then return n.open .. " more" end
    return table.concat(parts, " + ")
end

-- when you last advertised (chat post / listing): whispers in the next 30 min are replies
local lastAdvert
function B.MarkAdvert() lastAdvert = time() end
function B.LastAdvert() return lastAdvert end

local function chatChannels()
    local out = {}
    local raw = { GetChannelList() }
    local i = 1
    while i <= #raw do
        local name = raw[i + 1]
        if type(raw[i]) == "number" and type(name) == "string" then
            local info = C_ChatInfo and C_ChatInfo.GetChannelInfoFromIdentifier and C_ChatInfo.GetChannelInfoFromIdentifier(name)
            local builtin = info and info.channelType and info.channelType ~= 3
            if builtin and not raw[i + 2] then out[#out + 1] = name end
            i = i + 3
        else
            i = i + 1
        end
    end
    return out
end
B.ChatChannels = chatChannels

local function curChannel()
    local list = chatChannels()
    local want = db().chatChan
    for _, n in ipairs(list) do if n == want then return n end end
    for _, n in ipairs(list) do if n:lower():find("lookingforgroup") then return n end end
    return list[1]
end

-- the line for the mode you're in: LFG when looking, LFM when building (each editable)
local function chatKey() return B.Building() and "chatAdLFM" or "chatAd" end
local function chatDefault() return B.Building() and B.DEFAULT_CHAT_AD_LFM or B.DEFAULT_CHAT_AD end
B.ChatKey, B.ChatDefault = chatKey, chatDefault

function B.ChatAdText()
    local t = db()[chatKey()]
    if type(t) ~= "string" or t:gsub("%s", "") == "" then t = chatDefault() end
    local r = roles()
    local rl = {}
    if r.tank then rl[#rl + 1] = "Tank" end
    if r.healer then rl[#rl + 1] = "Heal" end
    if r.dps then rl[#rl + 1] = "DPS" end
    local tags = B.ListedTags()
    local subs = {
        dungeons = (#tags > 0) and table.concat(tags, ", ") or "any dungeon",
        dungeon = (#tags > 0) and table.concat(tags, ", ") or "any dungeon",
        level = UnitLevel("player"), class = UnitClass("player") or "",
        role = (#rl > 0) and table.concat(rl, "/") or U.ROLE_LABEL[B.MyRole()],
        need = B.NeedText(),
    }
    return (t:gsub("{(%a+)}", function(k)
        local s = subs[k:lower()]
        return s ~= nil and tostring(s) or nil
    end))
end

-- must run inside the click (a channel post needs the hardware event)
function B.PostChat()
    if GetTime() - lastPost < 30 then
        print(TAG .. ("posted %d s ago -- wait a little, people put spammers on ignore."):format(math.floor(GetTime() - lastPost)))
        return false
    end
    local chan = curChannel()
    local idx = chan and GetChannelName(chan)
    if type(idx) ~= "number" or idx <= 0 then print(TAG .. "no LFG chat channel to post in here."); return false end
    local msg = B.ChatAdText()
    if #msg > 255 then print(TAG .. "your line is over 255 characters -- shorten it."); return false end
    SendChatMessage(msg, "CHANNEL", nil, idx)
    lastPost = GetTime()
    db().lastChatPost = time()
    B.MarkAdvert()
    return true
end

----------------------------------------------------------------------
-- the panel
----------------------------------------------------------------------
local function ago(t)
    local s = time() - t
    if s < 60 then return "just now" end
    if s < 3600 then return math.floor(s / 60) .. " min ago" end
    return math.floor(s / 3600) .. " h ago"
end

local function build(board)
    if panel then return panel end
    local W = U.W - U.SIDE_W - 30
    panel = CreateFrame("Frame", nil, board)
    panel:SetSize(W, 398)
    panel:SetPoint("TOPLEFT", board, "TOPLEFT", U.SIDE_W + 15, U.LIST_TOP + 30)
    panel:SetFrameLevel(board:GetFrameLevel() + 40)
    B.PixelBox(panel)
    panel:SetBackdropColor(0.06, 0.06, 0.09, 0.99)
    panel:SetBackdropBorderColor(0, 0.78, 1, 0.9)
    panel:EnableMouse(true)
    panel:Hide()

    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -10); title:SetText("List me")
    panel.state = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    -- looking for a group / building one (automatic: building when you lead a party)
    panel.mode = U.flatButton(panel, 150, 20, "Looking for a group")
    panel.mode:SetPoint("TOPRIGHT", -34, -7)
    panel.mode:SetScript("OnClick", function()
        B.SetBuilding(not B.Building())
        panel.loadLine()
        B.RefreshListMe()
        if B.Refresh then B.Refresh() end
    end)
    U.tip(panel.mode, { "Looking or building", "Looking: you want a group (LFG line, \"Needs my role\").",
        "Building: you're forming one (LFM line with the roles you still need, \"Fills my group\" on Players, Replies).",
        "Switches to Building by itself when you lead a party." })
    panel.state:SetPoint("LEFT", title, "RIGHT", 12, 0); panel.state:SetPoint("RIGHT", panel.mode, "LEFT", -8, 0)
    panel.state:SetJustifyH("LEFT"); panel.state:SetWordWrap(false)
    local close = U.flatButton(panel, 20, 20, "x")
    close:SetPoint("TOPRIGHT", -8, -7)
    close:SetScript("OnClick", function() panel:Hide() end)

    -- category, fits-me, roles
    panel.cat = U.flatButton(panel, 140, 20, "Dungeons")
    panel.cat:SetPoint("TOPLEFT", 12, -34)
    panel.cat:SetScript("OnClick", function()
        local list = listCats()
        local cur = curCat()
        local idx = 1
        for i, c in ipairs(list) do if cur and c.id == cur.id then idx = i end end
        local nxt = list[(idx % math.max(1, #list)) + 1]
        if nxt then cdb().listCat = nxt.id end
        panel.offset = 0
        B.RefreshListMe()
    end)
    U.tip(panel.cat, { "Category", "Blizzard lists you in one category at a time. Click to switch. (Custom isn't here: it needs a typed note.)" })
    local fits = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    fits:SetSize(22, 22); fits:SetPoint("LEFT", panel.cat, "RIGHT", 10, 0)
    fits.text = fits:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fits.text:SetPoint("LEFT", fits, "RIGHT", 0, 0); fits.text:SetText("My level only")
    fits:SetChecked(cdb().listAll ~= true)
    fits:SetScript("OnClick", function(self) cdb().listAll = not self:GetChecked() or nil; panel.offset = 0; B.RefreshListMe() end)
    panel.roles = {}
    local prev
    for _, r in ipairs({ { "dps", "DPS" }, { "healer", "Heal" }, { "tank", "Tank" } }) do
        local b = U.flatButton(panel, 58, 20, "")
        b.icon = b:CreateTexture(nil, "OVERLAY")
        b.icon:SetSize(14, 14); b.icon:SetPoint("LEFT", 5, 0); b.icon:SetTexture(U.ROLE_TEX)
        local c = U.ROLE_COORD[r[1] == "healer" and "heal" or r[1]]
        b.icon:SetTexCoord(c[1], c[2], c[3], c[4])
        b.t:ClearAllPoints(); b.t:SetPoint("LEFT", b.icon, "RIGHT", 4, 0); b.t:SetText(r[2])
        if prev then b:SetPoint("RIGHT", prev, "LEFT", -4, 0) else b:SetPoint("TOPRIGHT", -12, -34) end
        b.role = r[1]
        b:SetScript("OnClick", function(self) setRole(self.role, not roles()[self.role]); B.RefreshListMe() end)
        U.tip(b, { r[2], "Your roles for the listing (Blizzard's own List Self roles). Click to switch on / off." })
        panel.roles[#panel.roles + 1] = b
        prev = b
    end

    -- the checklist
    panel.checks = {}
    local colW = (W - 24) / CHECK_COLS
    for i = 1, CHECK_ROWS * CHECK_COLS do
        local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
        cb:SetSize(20, 20)
        local col, row = (i - 1) % CHECK_COLS, math.floor((i - 1) / CHECK_COLS)
        cb:SetPoint("TOPLEFT", 12 + col * colW, -62 - row * 20)
        cb.text = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        cb.text:SetPoint("LEFT", cb, "RIGHT", 1, 0); cb.text:SetWidth(colW - 70); cb.text:SetJustifyH("LEFT"); cb.text:SetWordWrap(false)
        cb.lv = cb:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        cb.lv:SetPoint("LEFT", cb, "RIGHT", colW - 66, 0)
        cb:SetScript("OnClick", function(self) ticked()[self.key] = self:GetChecked() or nil; B.RefreshListMe() end)
        panel.checks[i] = cb
    end
    panel.none = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.none:SetPoint("TOPLEFT", 16, -66); panel.none:SetText("Nothing at your level here -- untick \"My level only\".")
    panel:EnableMouseWheel(true)
    panel:SetScript("OnMouseWheel", function(_, d)
        panel.offset = math.max(0, (panel.offset or 0) - d * CHECK_COLS)
        B.RefreshListMe()
    end)

    -- listing buttons (secure, laid over these slots)
    local y = -62 - CHECK_ROWS * 20 - 12
    local function slot(w, x)
        local s = CreateFrame("Frame", nil, panel)
        s:SetSize(w, 22); s:SetPoint("TOPLEFT", x, y)
        return s
    end
    panel.listSlot = slot(110, 12)
    panel.unlistSlot = slot(90, 128)
    panel.noteHint = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")   -- (the Write note button's place)
    panel.noteHint:SetPoint("LEFT", panel.unlistSlot, "RIGHT", 8, 0); panel.noteHint:SetPoint("RIGHT", panel, "RIGHT", -12, 0)
    panel.noteHint:SetJustifyH("LEFT"); panel.noteHint:SetWordWrap(false); panel.noteHint:Hide()
    panel.noteSlot = slot(100, 224)
    -- where Blizzard's own note box sits while this panel is open (takeNote)
    panel.noteHolder = CreateFrame("Frame", nil, panel)
    panel.noteHolder:SetPoint("TOPLEFT", 14, y - 28); panel.noteHolder:SetPoint("RIGHT", -14, 0)
    panel.noteHolder:SetHeight(40)
    panel.noteMissing = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.noteMissing:SetPoint("TOPLEFT", 12, y - 30); panel.noteMissing:SetPoint("RIGHT", -12, 0)
    panel.noteMissing:SetJustifyH("LEFT")
    panel.noteMissing:SetText("The note box is in Blizzard's Group Finder while it's open: Write note opens it with your picks set.")

    -- chat post (30 px lower since the note box came in, 2026-12-07)
    y = y - 30
    local sep = panel:CreateTexture(nil, "ARTWORK")
    sep:SetColorTexture(0, 0.78, 1, 0.25); sep:SetHeight(VoidPX())
    sep:SetPoint("TOPLEFT", 8, y - 48); sep:SetPoint("TOPRIGHT", -8, y - 48)
    local ct = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    ct:SetPoint("TOPLEFT", 12, y - 58); ct:SetText("Post in LFG chat")
    panel.posted = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.posted:SetPoint("LEFT", ct, "RIGHT", 12, 0)
    local eb = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
    eb:SetAutoFocus(false); eb:SetMaxLetters(255); eb:SetHeight(20)
    eb.voidTakesLinks = true   -- see onInsertLink (VoidQuest's quest lines look for it)
    eb:SetPoint("TOPLEFT", 18, y - 78); eb:SetPoint("RIGHT", -14, 0)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    eb:SetScript("OnTextChanged", function(self, user)
        if user then
            local s = self:GetText()
            db()[B.ChatKey()] = (s:gsub("%s", "") ~= "" and s ~= B.ChatDefault()) and s or nil
        end
        B.RefreshListMe()
    end)
    panel.eb = eb
    panel.preview = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.preview:SetPoint("TOPLEFT", 18, y - 102); panel.preview:SetPoint("RIGHT", -14, 0)
    panel.preview:SetJustifyH("LEFT"); panel.preview:SetWordWrap(false)
    panel.chan = U.flatButton(panel, 150, 22, "LookingForGroup")
    panel.chan:SetPoint("TOPLEFT", 12, y - 120)
    panel.chan:SetScript("OnClick", function()
        local list = chatChannels()
        local cur = curChannel()
        local idx = 1
        for i, n in ipairs(list) do if n == cur then idx = i end end
        local nxt = list[(idx % math.max(1, #list)) + 1]
        if nxt then db().chatChan = nxt end
        B.RefreshListMe()
    end)
    U.tip(panel.chan, { "Channel", "Where Post sends your line. Click to switch." })
    panel.post = U.flatButton(panel, 90, 22, "Post")
    panel.post:SetPoint("LEFT", panel.chan, "RIGHT", 6, 0)
    panel.post:SetOn(true)
    panel.post:SetScript("OnClick", function() if B.PostChat() then B.RefreshListMe() end end)
    U.tip(panel.post, { "Post", "Sends the line above (with the fill-ins swapped in) to the channel on the left.",
        "Fill-ins: {dungeons} = what's ticked, {level} {class} {role}." })
    local def = U.flatButton(panel, 70, 22, "Default")
    def:SetPoint("LEFT", panel.post, "RIGHT", 6, 0)
    def:SetScript("OnClick", function() db()[B.ChatKey()] = nil; eb:SetText(B.ChatDefault()); B.RefreshListMe() end)
    -- put the current mode's line in the box
    panel.loadLine = function()
        local t = db()[B.ChatKey()]
        eb:SetText((type(t) == "string" and t ~= "") and t or B.ChatDefault())
        panel.lineMode = B.Building()
    end

    panel:SetScript("OnShow", function()
        panel.loadLine()
        panel.offset = 0
        B.TakeNote(true)
        B.RefreshListMe()
        B.SyncSecure()
    end)
    panel:SetScript("OnHide", function() B.GiveNote(); B.NoteHint(nil); B.SyncSecure() end)
    B.RegisterOverlay(panel)

    B.AddSecure(listBtn, function() return panel.listSlot end, function() return board:IsShown() and panel:IsShown() end)
    B.AddSecure(unlistBtn, function() return panel.unlistSlot end, function() return board:IsShown() and panel:IsShown() end)
    B.AddSecure(noteBtn, function() return panel.noteSlot end,
        function() return board:IsShown() and panel:IsShown() and not B.NoteInPanel() end)
    return panel
end

-- A link shift-clicked anywhere (a quest on the map or in VoidQuest, an item) goes into our chat line when you're
-- typing there (the user, 2026-12-20). The game's InsertLink only knows its own chat boxes. The listing's note is
-- Blizzard's locked box: no addon can write in it, so say what to type instead of doing nothing.
local lastHint = 0
local function onInsertLink(text)
    if not (panel and panel:IsShown()) or type(text) ~= "string" or secret(text) then return end
    if panel.eb:HasFocus() then
        if #(panel.eb:GetText() or "") + #text > 255 then print(TAG .. "no room for that link: a chat line holds 255 characters."); return end
        panel.eb:Insert(text)
        local s = panel.eb:GetText()
        db()[B.ChatKey()] = s
        B.RefreshListMe()
        return
    end
    local c = noteFrame()
    if c and c.EditBox:HasFocus() and GetTime() - lastHint > 1 then
        lastHint = GetTime()
        local name = text:match("|h%[(.-)%]|h") or text:match("|h(.-)|h") or text
        B.NoteHint(name)
        print(TAG .. "the game lets only you type in the listing's note, links can't go in there. Type: |cffffd200" .. name .. "|r")
    end
end
if hooksecurefunc then
    if ChatFrameUtil and ChatFrameUtil.InsertLink then hooksecurefunc(ChatFrameUtil, "InsertLink", onInsertLink) end
    if ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", onInsertLink) end   -- the old name, a reference of its own
end

-- what to type in the note, beside the List me button (nil = nothing)
function B.NoteHint(text)
    if not panel then return end
    panel.hint = text
    panel.noteHint:SetText(text and ("Note to type: |cffffd200" .. text .. "|r") or "")
    panel.noteHint:SetShown(text ~= nil and B.NoteInPanel())
end

-- VoidQuest's LFG window ("List in Group Finder"): List me with that zone ticked, the cursor in the note, and the words
-- to type shown. Already listed: your listing's picks stay as they are.
function VoidLFGF_ListFor(zone, note)
    local board = B.Build()
    if not board:IsShown() then board:Show() end
    local p = build(board)
    local key
    if zone and not B.IsListed() then
        local want = zone:lower():gsub("^the ", "")
        for k, d in pairs(F.BY_KEY) do
            if k:sub(1, 2) == "z:" and d.cat and d.acts and #d.acts > 0 and U.nameOf(k):lower():gsub("^the ", "") == want then key = k; break end
        end
        if key then
            local cat = F.BY_KEY[key].cat
            cdb().listCat = cat
            for k in pairs(ticked()) do
                local d = F.BY_KEY[k]
                if d and d.cat == cat then ticked()[k] = nil end
            end
            ticked()[key] = true
        else
            print(TAG .. ("the Group Finder has no entry for %s: pick where to list yourself."):format(zone))
        end
    end
    if p:IsShown() then B.RefreshListMe() else p:Show() end
    B.NoteHint(note)
    local c = noteFrame()
    if c and B.NoteInPanel() then c.EditBox:SetFocus() end
    return key ~= nil
end

local function eb_focused(p) return p.eb and p.eb.HasFocus and p.eb:HasFocus() end

function B.RefreshListMe()
    local board = B.Board()
    if board and board.listme then
        local listed = B.IsListed()
        local f = listed and B.ListedFor()
        board.listme:SetLabel(listed and "Listed" or "List me")
        board.listme:SetOn(listed)
    end
    if not (panel and panel:IsShown()) then return end
    local cat = curCat()
    panel.cat:SetLabel(cat and ("In: " .. cat.name) or "Group Finder not ready")
    local list = B.ListChoices(cat, cdb().listAll ~= true)
    local per = CHECK_ROWS * CHECK_COLS
    panel.offset = math.max(0, math.min(panel.offset or 0, math.max(0, #list - per)))
    for i, cb in ipairs(panel.checks) do
        local k = list[i + panel.offset]
        cb.key = k
        if k then
            local L = U.levelsOf(k)
            cb.text:SetText(U.nameOf(k))
            local fit = U.fitOf(k)
            if fit == "fit" then cb.text:SetTextColor(0.25, 1, 0.5)
            elseif fit == "hard" then cb.text:SetTextColor(1, 0.38, 0.38)
            elseif fit == "easy" then cb.text:SetTextColor(0.55, 0.55, 0.55)
            else cb.text:SetTextColor(0.9, 0.9, 0.9) end
            cb.lv:SetText(L and (L.min .. "-" .. L.max) or "")
            cb:SetChecked(ticked()[k] and true or false)
            cb:Show()
        else
            cb:Hide()
        end
    end
    panel.none:SetShown(#list == 0)
    local r = roles()
    for _, b in ipairs(panel.roles) do b:SetOn(r[b.role]) end
    -- state line
    if B.IsListed() then
        local f = B.ListedFor() or {}
        panel.state:SetText(("|cff40ff80Listed|r for %s"):format(#f > 0 and table.concat(f, ", ") or "?"))
        listBtn.t:SetText("Update")
    else
        local tags = B.ListedTags()
        local head = B.Building() and ("Need: " .. B.NeedText() .. "  ·  ") or ""
        panel.state:SetText(head .. (#tags > 0 and ("Not listed  ·  ticked: " .. table.concat(tags, ", ")) or "Not listed  ·  tick what you want to run"))
        listBtn.t:SetText("List me")
    end
    -- chat
    local building = B.Building()
    panel.mode:SetLabel(building and "Building a group" or "Looking for a group")
    panel.mode:SetOn(building)
    if panel.lineMode ~= building and not eb_focused(panel) then panel.loadLine() end
    panel.preview:SetText("Sends: " .. B.ChatAdText())
    local chan = curChannel()
    panel.chan:SetLabel(chan or "no LFG channel")
    panel.post:SetEnabled(chan ~= nil)
    panel.posted:SetText(db().lastChatPost and ("last posted " .. ago(db().lastChatPost)) or "")
end

-- the header button that opens the panel
table.insert(B.onBuild, function(board)
    board.listme = U.flatButton(board, 80, 20, "List me")
    board.listme:SetPoint("RIGHT", board.wtext, "LEFT", -6, 0)
    board.status:ClearAllPoints()
    board.status:SetPoint("RIGHT", board.listme, "LEFT", -10, 0)
    board.listme:SetScript("OnClick", function()
        local p = build(board)
        if p:IsShown() then p:Hide() else p:Show() end
    end)
    U.tip(board.listme, { "List me", "List yourself in the Group Finder, and post your LFG line in chat." })
    B.RefreshListMe()
end)

local ev = CreateFrame("Frame")
ev:RegisterEvent("LFG_LIST_ACTIVE_ENTRY_UPDATE")
ev:RegisterEvent("LFG_LIST_ENTRY_EXPIRED_TIMEOUT")
ev:RegisterEvent("LFG_LIST_ENTRY_EXPIRED_TOO_MANY_PLAYERS")
ev:RegisterEvent("GROUP_JOINED")
ev:RegisterEvent("GROUP_LEFT")
ev:RegisterEvent("GROUP_ROSTER_UPDATE")
ev:RegisterEvent("PLAYER_ROLES_ASSIGNED")
ev:SetScript("OnEvent", function(_, event)
    if event == "LFG_LIST_ENTRY_EXPIRED_TIMEOUT" then
        PlaySound(SOUNDKIT and SOUNDKIT.TELL_MESSAGE or 3081)
        print(TAG .. "your Group Finder listing ran out -- open the board and click List me to put it back.")
    end
    if event == "LFG_LIST_ACTIVE_ENTRY_UPDATE" and B.IsListed() then B.MarkAdvert() end
    -- the board on "your dungeons" follows a changed listing
    if event == "LFG_LIST_ACTIVE_ENTRY_UPDATE" and db().chip == "listed" and B.Refresh then B.Refresh() end
    -- joining or leaving a group goes back to automatic looking / building
    if event == "GROUP_JOINED" or event == "GROUP_LEFT" then B.SetBuilding(nil) end
    if event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ROLES_ASSIGNED" or event == "GROUP_JOINED" or event == "GROUP_LEFT" then
        if B.Refresh then B.Refresh() end
    end
    B.RefreshListMe()
end)
