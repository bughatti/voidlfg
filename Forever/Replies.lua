-- VoidLFG Forever: Replies. While you look for players, whispers from people outside your circle become one
-- conversation each here, and stay OUT of your chat windows.
--   2026-11-18, the user: "what if i want to build a group" -> "yes build all three" (the first Replies list).
--   2026-11-21, the user: listed for a tank with a note "LF tank only to join our group" -> "no one reads anything
--   and i had to deal with constant spam messages, i also had to deal with asking tanks what lvl and spec ...
--   how can we route whispers when in lfg through its own channel to not clog up my normal chat ... without
--   relying on everyone having to have the addon". And: the listing was made in Blizzard's Group Finder (only
--   there can the note be typed), so all of this works however you listed.
-- When: you're listed (any way), building a group, or posted in LFG chat in the last 30 min (B.Accepting).
-- Who counts as a stranger: not a friend / Battle.net friend, not guild, not in your group, not a GM, and not
--   someone you whispered first. Their whispers (and your answers) are hidden from chat (switch: "Out of chat").
-- Per person: class + race from the whisper itself, level / role if they wrote it ("34 prot warr"), Who (one
--   click = /who: level, guild, zone), Ask (asks level and spec), Invite, No thanks (only for what you need).
-- "Looking for" (Tank / Healer / DPS): pre-set from what your group misses; a class that can't fill it sorts to
--   the bottom, dimmed. Ads (boosts, gold, summons, links) never show anywhere.
-- Session only: other players' names are never saved.
local _, ns = ...
local F = ns.F
local B = F.Board
local U = B.UI
local TAG = "|cff00c7ffVoidLFG|r "
local WINDOW = 30 * 60
local MAX = 30   -- conversations kept (the list shows ROWS; when full, new strangers stay in chat: never drop one, Sol)
local ROWS = 9
local KEEP_MSGS = 30
local ASK_TEXT = "Hi! What level and spec are you?"

local threads = {}   -- newest first: { full, short, class, race, guid, msgs = { {mine, text, at} }, at, unread, lvl, role, who }
local known = {}     -- short -> true: you whispered them first, their whispers stay in chat
local ads = {}       -- hidden ads, newest first (kept, never dropped: hover the count to read them)
local MAX_ADS = 20
local panel, alert
local openThread     -- the conversation shown in the panel, or nil (the list)
local want           -- { tank, heal, dps } you're looking for (nil = from your group)

local function secret(v) return issecretvalue and issecretvalue(v) end
local function cdb() return B.CDB() end

local function ago(t)
    local s = time() - t
    if s < 60 then return "now" end
    if s < 3600 then return math.floor(s / 60) .. "m" end
    return math.floor(s / 3600) .. "h"
end

local function inMyGroup(short)
    return (UnitInParty and UnitInParty(short)) or (UnitInRaid and UnitInRaid(short)) or false
end

function B.Accepting()
    if B.Building and B.Building() then return true end
    if B.IsListed and B.IsListed() then return true end   -- the whole time you're listed, however you listed
    local t = B.LastAdvert and B.LastAdvert()
    return t ~= nil and time() - t <= WINDOW
end

function B.Replies() return threads end

local function routeOn() return cdb().routeWhispers ~= false end

----------------------------------------------------------------------
-- reading a whisper: ads, role, level
----------------------------------------------------------------------
local AD_WORDS = { "wts", "wtb", "boost", "boosting", "boosts", "gold", "gdkp", "carry", "carries", "selling", "summon",
                   "summons", "portal", "portals", "discord", "recruiting", "guild", "www", "com", "gg" }
local function words(s)
    local t = {}
    for w in s:gmatch("[%w]+") do t[w] = true end
    return t
end
local function clean(text)
    return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h%[?(.-)%]?|h", "%1"):lower())
end
-- a web / Discord link: always an ad, even with a level in it ("summons 50s, www...")
local function hasLink(s) return s:find("https?://") or s:find("discord%.gg") or s:find("www%.") end
function B.HasLink(text) return type(text) == "string" and hasLink(clean(text)) ~= nil end
-- an ad, not an answer: selling, boosting, summons, links, guild recruiting
function B.IsAd(text)
    if type(text) ~= "string" then return false end
    local s = clean(text)
    if hasLink(s) then return true end
    local w = words(s)
    local n = 0
    for _, a in ipairs(AD_WORDS) do if w[a] then n = n + 1 end end
    -- one ad word is enough for the strong ones; "guild" / "com" / "gg" alone are normal talk
    if w.wts or w.boost or w.boosting or w.boosts or w.gdkp or w.selling or w.carry or w.carries or w.summons or w.portals then return true end
    return n >= 2
end

local ROLE_WORDS = {
    tank = { "tank", "tanking", "prot", "protection", "bear", "mt", "ot" },
    heal = { "heal", "heals", "healer", "healing", "resto", "holy", "disc", "discipline" },
    dps  = { "dps", "damage", "dd", "arms", "fury", "ret", "feral", "boomkin", "balance", "shadow", "enh" },
}
-- "34 prot warr" -> "tank", 34
function B.ReadReply(text)
    if type(text) ~= "string" then return nil end
    local s = clean(text)
    local w = words(s)
    local role
    for _, r in ipairs({ "tank", "heal", "dps" }) do
        for _, k in ipairs(ROLE_WORDS[r]) do if w[k] then role = role or r end end
    end
    local lvl = tonumber(s:match("lvl%s*(%d%d?)") or s:match("level%s*(%d%d?)") or s:match("lv%s*(%d%d?)"))
    if not lvl then
        for n in (" " .. s .. " "):gmatch("[^%d](%d%d?)[^%d]") do   -- a 1-2 digit number on its own
            local v = tonumber(n)
            if v and v >= 10 and v <= 60 then lvl = v; break end
        end
    end
    return role, lvl
end

-- which roles a class can fill (WoW Forever = classic classes)
local CAN = {
    WARRIOR = { tank = true, dps = true }, DRUID = { tank = true, heal = true, dps = true },
    PALADIN = { tank = true, heal = true, dps = true }, SHAMAN = { heal = true, dps = true },
    PRIEST = { heal = true, dps = true }, MAGE = { dps = true }, WARLOCK = { dps = true },
    HUNTER = { dps = true }, ROGUE = { dps = true },
}
local function wanted()
    if want then return want end
    local n = B.GroupNeeds and IsInGroup() and B.GroupNeeds()
    if n and n.open and n.open > 0 then return { tank = n.tank, heal = n.heal, dps = (n.dps or 0) > 0 } end
    return {}
end
local function wantsAny(w) return w.tank or w.heal or w.dps end
-- can this person fill one of the roles you're looking for? (unknown class, or nothing picked = yes)
function B.Fits(t)
    local w = wanted()
    if not wantsAny(w) then return true end
    local c = t.class and CAN[t.class]
    if not c then return true end
    if t.role and w[t.role] and c[t.role] then return true end
    for r in pairs(w) do if w[r] and c[r] then return true end end
    return false
end
local function wantText()
    local w, out = wanted(), {}
    if w.tank then out[#out + 1] = "a tank" end
    if w.heal then out[#out + 1] = "a healer" end
    if w.dps then out[#out + 1] = "damage" end
    return table.concat(out, " or ")
end

----------------------------------------------------------------------
-- who is a stranger (their whispers go to Replies)
----------------------------------------------------------------------
-- true = friend / guild / group, false = a stranger, nil = can't tell (leave it in chat, Sol 11-21)
local function isFriend(guid, short)
    if inMyGroup(short) then return true end
    if not guid or secret(guid) or guid == "" then return nil end
    do
        if C_FriendList and C_FriendList.IsFriend then
            local ok, f = pcall(C_FriendList.IsFriend, guid)
            if not ok then return nil end
            if f then return true end
        end
        if C_BattleNet and C_BattleNet.GetGameAccountInfoByGUID then
            local ok, a = pcall(C_BattleNet.GetGameAccountInfoByGUID, guid)
            if ok and a then return true end
        end
        if IsGuildMember then
            local ok, g = pcall(IsGuildMember, guid)
            if not ok then return nil end
            if g then return true end
        end
    end
    return false
end

local function find(short)
    for i, t in ipairs(threads) do if t.short == short then return t, i end end
end

-- the whisper's routing: "ad", "reply" or nil (leave it in chat)
local function classify(text, sender, flag, guid)
    if secret(text) or secret(sender) or type(sender) ~= "string" or type(text) ~= "string" then return nil end
    if not B.Accepting() then return nil end
    if flag == "GM" or flag == "DEV" then return nil end
    local short = Ambiguate(sender, "none")
    if short == "" or short == UnitName("player") or known[short] then return nil end
    if isFriend(guid, short) ~= false then return nil end   -- a friend, or can't tell: chat
    local t = find(short)
    if not t and #threads >= MAX then return nil end        -- full: chat (never drop a hidden whisper)
    if not t and B.IsAd(text) then   -- an answer (role / level) is never an ad
        local role, lvl = B.ReadReply(text)   -- both: "34 warlock, any summons?" names only a level (Sol 12-12)
        if not (role or lvl) or B.HasLink(text) then return "ad" end
    end
    return "reply"
end

local function addMsg(t, mine, text)
    t.msgs[#t.msgs + 1] = { mine = mine, text = text, at = time() }
    while #t.msgs > KEEP_MSGS do table.remove(t.msgs, 1) end
    t.at = time()
end

local showAlert   -- below
function B.AddReply(text, sender, guid, flag)
    local kind = classify(text, sender, flag, guid)
    if kind == "ad" then
        table.insert(ads, 1, { short = Ambiguate(sender, "none"), text = text, at = time() })
        while #ads > MAX_ADS do table.remove(ads) end
        B.RefreshReplies()
        return
    end
    if kind ~= "reply" then return end
    local short = Ambiguate(sender, "none")
    local t, i = find(short)
    if t then table.remove(threads, i) else
        t = { full = sender, short = short, msgs = {}, guid = guid }
        if guid and not secret(guid) and GetPlayerInfoByGUID then
            local ok, _, c, race = pcall(GetPlayerInfoByGUID, guid)   -- class token, the race as the player sees it
            if ok then t.class, t.race = c, race end
        end
    end
    addMsg(t, false, text)
    local role, lvl = B.ReadReply(text)
    t.role = role or t.role
    t.lvl = lvl or t.lvl
    if not (openThread == t and panel and panel:IsVisible()) then t.unread = (t.unread or 0) + 1 end
    table.insert(threads, 1, t)
    while #threads > MAX do table.remove(threads) end
    B.RefreshReplies()
    if showAlert then showAlert(t) end
end

-- your whisper to someone: part of their conversation, or (no conversation yet) you started it, so their
-- answers stay in chat
function B.AddMine(text, target)
    if secret(text) or secret(target) or type(target) ~= "string" or type(text) ~= "string" then return end
    local short = Ambiguate(target, "none")
    local t = find(short)
    if t then addMsg(t, true, text); B.RefreshReplies() else known[short] = true end
end

-- chat filters: hide what Replies holds (they run once per chat window, so they only decide, never store)
local function hideIn(_, _, text, sender, _, _, _, flag, _, _, _, _, _, guid)
    if not routeOn() then return false end
    return classify(text, sender, flag, guid) ~= nil
end
local function hideOut(_, _, text, target)
    if not routeOn() or not B.Accepting() or secret(target) or type(target) ~= "string" then return false end
    local t = find(Ambiguate(target, "none"))   -- after you stop looking, both sides show in chat again
    return t ~= nil and isFriend(t.guid, t.short) == false   -- became a friend / guildmate / group: chat (Sol)
end
local addFilter = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
if addFilter then
    addFilter("CHAT_MSG_WHISPER", hideIn)
    addFilter("CHAT_MSG_WHISPER_INFORM", hideOut)
end

local function prune()
    for i = #threads, 1, -1 do
        if inMyGroup(threads[i].short) then
            if openThread == threads[i] then openThread = nil end
            table.remove(threads, i)
        end
    end
end

----------------------------------------------------------------------
-- actions (each one is a click)
----------------------------------------------------------------------
local SendChat = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage   -- the global is deprecated in 12.x
local function whisper(t, text)
    if not (t and text and text ~= "") then return end
    SendChat(text, "WHISPER", nil, t.full)
end
local function invite(t)
    local inv = (C_PartyInfo and C_PartyInfo.InviteUnit) or InviteUnit
    inv(t.full)
    t.invited = true
    print(TAG .. "invited " .. t.short .. ".")
    B.RefreshReplies()
end
local function who(t)
    if not (C_FriendList and C_FriendList.SendWho) then return end
    t.whoAsked = time()
    C_FriendList.SendWho('n-"' .. t.short .. '"')
    B.RefreshReplies()
end
local function decline(t)
    local w = wantText()
    whisper(t, "Thanks, but we're only looking for " .. (w ~= "" and w or "someone else") .. " right now.")
    t.declined = true
    B.RefreshReplies()
end

-- the line under a name: "Orc Warrior · 34 · says tank · Who: 34 <Guild> Ashenvale"
-- Class and level also come from the board: their Group Finder listing or LFG post (the user, 2026-11-25: "in the
-- reply box i dont know their class or level"). Who wins for the level, then the board, then what they wrote.
local function boardInfo(t)
    if B.PlayerInfo then
        local c, l = B.PlayerInfo(t.short)
        if c and not t.class then t.class = c end
        return l
    end
end
local function infoOf(t)
    local parts = {}
    local boardLvl = boardInfo(t)
    local cls = t.class and (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[t.class] or t.class)
    if t.race or cls then parts[#parts + 1] = ((t.race or "") .. " " .. (cls or "")):gsub("^ ", "") end
    if t.who then
        parts[#parts + 1] = ("level %s%s%s"):format(t.who.level or "?", (t.who.guild and t.who.guild ~= "") and (" <" .. t.who.guild .. ">") or "",
            (t.who.area and t.who.area ~= "") and (", " .. t.who.area) or "")
    elseif boardLvl then
        parts[#parts + 1] = "level " .. boardLvl
    elseif t.lvl then
        parts[#parts + 1] = "says " .. t.lvl
    end
    if t.role then parts[#parts + 1] = "says " .. (t.role == "heal" and "healer" or t.role) end
    if not B.Fits(t) then parts[#parts + 1] = "|cffff6060can't be " .. wantText() .. "|r" end
    return table.concat(parts, " · ")
end

----------------------------------------------------------------------
-- the panel (over the list, like List me): the conversations, or one conversation
----------------------------------------------------------------------
local function build(board)
    if panel then return panel end
    local W = U.W - U.SIDE_W - 30
    panel = CreateFrame("Frame", nil, board)
    B.PixelBox(panel)
    panel:SetBackdropColor(0.06, 0.06, 0.09, 0.99)
    panel:SetBackdropBorderColor(0, 0.78, 1, 0.9)
    panel:SetSize(W, 58 + ROWS * 34 + 10)
    panel:SetPoint("TOPLEFT", board, "TOPLEFT", U.SIDE_W + 15, U.LIST_TOP + 30)
    panel:SetFrameLevel(board:GetFrameLevel() + 40)
    panel:EnableMouse(true)
    panel:Hide()
    local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -10); title:SetText("Replies")
    panel.title = title
    panel.hint = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.hint:SetPoint("LEFT", title, "RIGHT", 12, 0); panel.hint:SetPoint("RIGHT", -150, 0)
    panel.hint:SetJustifyH("LEFT"); panel.hint:SetWordWrap(false)
    local close = U.flatButton(panel, 20, 20, "x")
    close:SetPoint("TOPRIGHT", -8, -7)
    close:SetScript("OnClick", function() panel:Hide() end)
    panel.route = U.flatButton(panel, 100, 20, "Out of chat")
    panel.route:SetPoint("RIGHT", close, "LEFT", -6, 0)
    panel.route:SetScript("OnClick", function() cdb().routeWhispers = not routeOn(); B.RefreshReplies() end)
    U.tip(panel.route, { "Out of chat", "On: whispers from people answering your listing / post stay out of your chat",
        "windows and live here. Friends, guild, your group and people you whispered first always stay in chat." })

    -- Looking for: Tank / Healer / DPS
    local lf = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lf:SetPoint("TOPLEFT", 12, -36); lf:SetText("Looking for:")
    panel.want = {}
    local prev = lf
    for _, r in ipairs({ { "tank", "Tank" }, { "heal", "Healer" }, { "dps", "DPS" } }) do
        local b = U.flatButton(panel, 60, 18, r[2])
        b:SetPoint("LEFT", prev, "RIGHT", 8, 0)
        b:SetScript("OnClick", function()
            want = want or (function() local w = wanted(); return { tank = w.tank, heal = w.heal, dps = w.dps } end)()
            want[r[1]] = not want[r[1]]
            B.RefreshReplies()
        end)
        panel.want[r[1]] = b
        prev = b
    end
    panel.ads = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.ads:SetPoint("LEFT", prev, "RIGHT", 12, 0); panel.ads:SetPoint("RIGHT", -12, 0); panel.ads:SetJustifyH("LEFT")
    -- hover the count: the hidden ads, so nothing is ever lost
    panel.adsHit = CreateFrame("Frame", nil, panel)
    panel.adsHit:SetPoint("TOPLEFT", panel.ads, "TOPLEFT", 0, 4); panel.adsHit:SetPoint("BOTTOMRIGHT", panel.ads, "BOTTOMRIGHT", 0, -4)
    panel.adsHit:EnableMouse(true)
    panel.adsHit:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine("Hidden as ads")
        for _, a in ipairs(ads) do GameTooltip:AddLine(("%s (%s): %s"):format(a.short, ago(a.at), a.text), 1, 1, 1, true) end
        GameTooltip:Show()
    end)
    panel.adsHit:SetScript("OnLeave", function() GameTooltip:Hide() end)

    panel.empty = panel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    panel.empty:SetPoint("TOP", 0, -90); panel.empty:SetWidth(W - 40)

    -- the list: one row per person
    panel.rows = {}
    for i = 1, ROWS do
        local r = CreateFrame("Button", nil, panel)
        r:SetHeight(32)
        r:SetPoint("TOPLEFT", 10, -58 - (i - 1) * 34)
        r:SetPoint("RIGHT", -10, 0)
        r.bg = r:CreateTexture(nil, "BACKGROUND")
        r.bg:SetAllPoints(); r.bg:SetColorTexture(1, 1, 1, (i % 2 == 0) and 0.035 or 0.015)
        r.x = U.flatButton(r, 18, 18, "x"); r.x:SetPoint("RIGHT", -4, 0)
        r.no = U.flatButton(r, 64, 20, "No thanks"); r.no:SetPoint("RIGHT", r.x, "LEFT", -4, 0)
        r.who = U.flatButton(r, 40, 20, "Who"); r.who:SetPoint("RIGHT", r.no, "LEFT", -4, 0)
        r.ask = U.flatButton(r, 40, 20, "Ask"); r.ask:SetPoint("RIGHT", r.who, "LEFT", -4, 0)
        r.inv = U.flatButton(r, 50, 20, "Invite"); r.inv:SetPoint("RIGHT", r.ask, "LEFT", -4, 0); r.inv:SetOn(true)
        r.age = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        r.age:SetPoint("RIGHT", r.inv, "LEFT", -8, 0); r.age:SetWidth(26); r.age:SetJustifyH("RIGHT")
        r.name = r:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        r.name:SetPoint("TOPLEFT", 8, -3); r.name:SetWidth(130); r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
        r.info = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        r.info:SetPoint("BOTTOMLEFT", 8, 3); r.info:SetPoint("RIGHT", r.age, "LEFT", -8, 0)
        r.info:SetJustifyH("LEFT"); r.info:SetWordWrap(false)
        r.msg = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.msg:SetPoint("TOPLEFT", r.name, "TOPRIGHT", 8, 0); r.msg:SetPoint("RIGHT", r.age, "LEFT", -8, 0)
        r.msg:SetJustifyH("LEFT"); r.msg:SetWordWrap(false)
        r.inv:SetScript("OnClick", function() if r.t then invite(r.t) end end)
        r.ask:SetScript("OnClick", function() if r.t then whisper(r.t, ASK_TEXT); r.t.asked = true; B.RefreshReplies() end end)
        r.who:SetScript("OnClick", function() if r.t then who(r.t) end end)
        r.no:SetScript("OnClick", function() if r.t then decline(r.t) end end)
        r.x:SetScript("OnClick", function()
            for k, v in ipairs(threads) do if v == r.t then table.remove(threads, k); break end end
            B.RefreshReplies()
        end)
        r:SetScript("OnClick", function() if r.t then openThread = r.t; r.t.unread = 0; B.RefreshReplies() end end)
        r:SetScript("OnEnter", function(self)
            if not self.t then return end
            if VoidScout and VoidScout.ForeverCard then VoidScout.ForeverCard:ShowFor(self.t.short, B.Board(), "LEFT") end
        end)
        r:SetScript("OnLeave", function()
            if VoidScout and VoidScout.ForeverCard then VoidScout.ForeverCard:HideFor() end
        end)
        panel.rows[i] = r
    end

    -- one conversation: its messages and a box to answer
    local conv = CreateFrame("Frame", nil, panel)
    conv:SetPoint("TOPLEFT", 10, -58); conv:SetPoint("BOTTOMRIGHT", -10, 10)
    conv:Hide()
    panel.conv = conv
    conv.back = U.flatButton(conv, 50, 20, "< Back"); conv.back:SetPoint("TOPLEFT", 0, 0)
    conv.back:SetScript("OnClick", function() openThread = nil; B.RefreshReplies() end)
    conv.who = U.flatButton(conv, 40, 20, "Who"); conv.who:SetPoint("TOPRIGHT", 0, 0)
    conv.ask = U.flatButton(conv, 40, 20, "Ask"); conv.ask:SetPoint("RIGHT", conv.who, "LEFT", -4, 0)
    conv.inv = U.flatButton(conv, 50, 20, "Invite"); conv.inv:SetPoint("RIGHT", conv.ask, "LEFT", -4, 0); conv.inv:SetOn(true)
    conv.who:SetScript("OnClick", function() if openThread then who(openThread) end end)
    conv.ask:SetScript("OnClick", function() if openThread then whisper(openThread, ASK_TEXT); openThread.asked = true end end)
    conv.inv:SetScript("OnClick", function() if openThread then invite(openThread) end end)
    conv.name = conv:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    conv.name:SetPoint("LEFT", conv.back, "RIGHT", 10, 0); conv.name:SetPoint("RIGHT", conv.inv, "LEFT", -8, 0)
    conv.name:SetJustifyH("LEFT"); conv.name:SetWordWrap(false)
    conv.text = conv:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    conv.text:SetPoint("TOPLEFT", 4, -28); conv.text:SetPoint("BOTTOMRIGHT", -4, 34)
    conv.text:SetJustifyH("LEFT"); conv.text:SetJustifyV("BOTTOM"); conv.text:SetSpacing(3)
    local box = CreateFrame("EditBox", nil, conv, "InputBoxTemplate")
    box:SetHeight(22); box:SetPoint("BOTTOMLEFT", 6, 4); box:SetPoint("BOTTOMRIGHT", -2, 4)
    box:SetAutoFocus(false); box:SetMaxLetters(255)
    box:SetScript("OnEnterPressed", function(self)
        local s = self:GetText()
        if openThread and s and s ~= "" then whisper(openThread, s) end
        self:SetText(""); self:ClearFocus()
    end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    conv.box = box

    panel:SetScript("OnShow", function() B.RefreshReplies() end)
    B.RegisterOverlay(panel)
    return panel
end

local function sortedThreads()
    local list = {}
    for _, t in ipairs(threads) do list[#list + 1] = t end
    table.sort(list, function(a, b)
        local fa, fb = B.Fits(a), B.Fits(b)
        if fa ~= fb then return fa end
        return a.at > b.at
    end)
    return list
end

local function nameOf(t)
    boardInfo(t)   -- the class from the board, before the colour is picked
    local c = t.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[t.class]
    return ("|c%s%s|r"):format(c and c.colorStr or "ffffffff", t.short)
end

function B.RefreshReplies()
    local board = B.Board()
    local unread = 0
    for _, t in ipairs(threads) do unread = unread + (t.unread or 0) end
    if board and board.replies then
        board.replies:SetLabel(#threads > 0 and ("Replies " .. #threads .. (unread > 0 and "*" or "")) or "Replies")
        board.replies:SetOn(#threads > 0)
    end
    if not (panel and panel:IsVisible()) then return end
    prune()
    panel.route:SetLabel(routeOn() and "Out of chat: on" or "Out of chat: off")
    panel.route:SetOn(routeOn())
    local w = wanted()
    for k, b in pairs(panel.want) do b:SetOn(w[k] and true or false) end
    panel.ads:SetText(#ads > 0 and (#ads .. " ad" .. (#ads == 1 and "" or "s") .. " hidden (hover)") or "")
    panel.adsHit:SetShown(#ads > 0)
    if B.IsListed and B.IsListed() then
        panel.hint:SetText("You're listed: whispers from new people land here.")
    elseif B.Building and B.Building() then
        panel.hint:SetText("You're building a group: whispers from new people land here.")
    elseif B.Accepting() then
        panel.hint:SetText("Whispers in the 30 min after your post land here.")
    else
        panel.hint:SetText("List yourself (any way) or post in LFG chat, and whispers back land here.")
    end

    if openThread then
        for _, r in ipairs(panel.rows) do r:Hide() end
        panel.empty:SetText("")
        local c = panel.conv
        c:Show()
        local t = openThread
        t.unread = 0
        c.name:SetText(nameOf(t) .. "  |cffaaaaaa" .. infoOf(t) .. "|r")
        local lines = {}
        for k = math.max(1, #t.msgs - 9), #t.msgs do   -- the last 10 (what fits)
            local m = t.msgs[k]
            lines[#lines + 1] = ("|cff888888%s|r %s%s|r"):format(date("%H:%M", m.at), m.mine and "|cff99ccff[you] " or "|cffffffff", m.text)
        end
        c.text:SetText(table.concat(lines, "\n"))
        c.inv:SetLabel(t.invited and "Again" or "Invite")
        return
    end
    panel.conv:Hide()
    local list = sortedThreads()
    for i, r in ipairs(panel.rows) do
        local t = list[i]
        r.t = t
        if t then
            local fits = B.Fits(t)
            local last = t.msgs[#t.msgs]
            r.name:SetText(nameOf(t) .. ((t.unread or 0) > 0 and " |cffffd200*|r" or ""))
            r.msg:SetText(last and ((last.mine and "|cff99ccff[you]|r " or "") .. last.text) or "")
            r.info:SetText(infoOf(t))
            r.age:SetText(ago(t.at))
            r.inv:SetLabel(t.invited and "Again" or "Invite")
            r.ask:SetLabel(t.asked and "Asked" or "Ask")
            r.who:SetLabel(t.who and "Who" or (t.whoAsked and "..." or "Who"))
            r.no:SetShown(not fits and not t.declined)
            r:SetAlpha(fits and 1 or 0.55)
            r:Show()
        else
            r:Hide()
        end
    end
    panel.empty:SetText((#threads == 0) and "No replies yet." or "")
    if #list > ROWS then   -- more people than rows: say so (x on a row makes room)
        panel.hint:SetText(("%d more below the list: x the ones you're done with."):format(#list - ROWS))
    end
end

-- open the board on Replies (from the alert)
local function openReplies(t)
    local board = B.Board()
    if not (board and board:IsShown()) then B.Toggle() end
    board = B.Board()
    local p = build(board)
    openThread = t
    if t then t.unread = 0 end
    p:Show()
    B.RefreshReplies()
end

----------------------------------------------------------------------
-- the alert: a small box with the newest reply while the Replies panel isn't open (drag, kept)
----------------------------------------------------------------------
local function buildAlert()
    if alert then return alert end
    local f = CreateFrame("Button", "VoidLFGReplyAlert", UIParent)
    B.PixelBox(f)
    f:SetBackdropColor(0.05, 0.05, 0.07, 0.95)
    f:SetBackdropBorderColor(0, 0.78, 1, 0.9)
    f:SetSize(360, 46)
    f:SetPoint("TOP", UIParent, "TOP", 0, -140)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    ns.Move(f, { db = function() return VoidLFGDB end, key = "replyAlert" })
    f.head = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.head:SetPoint("TOPLEFT", 10, -7); f.head:SetPoint("RIGHT", -28, 0); f.head:SetJustifyH("LEFT"); f.head:SetWordWrap(false)
    f.body = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.body:SetPoint("BOTTOMLEFT", 10, 7); f.body:SetPoint("RIGHT", -10, 0); f.body:SetJustifyH("LEFT"); f.body:SetWordWrap(false)
    local x = U.flatButton(f, 18, 18, "x"); x:SetPoint("TOPRIGHT", -5, -5)
    x:SetScript("OnClick", function() f:Hide() end)
    f:RegisterForClicks("LeftButtonUp")
    f:SetScript("OnClick", function() f:Hide(); openReplies(f.t) end)
    local left = 0
    f:SetScript("OnUpdate", function(self, el)
        if self:IsMouseOver() then left = 20; return end
        left = left - el
        if left <= 0 then self:Hide() end
    end)
    f:SetScript("OnShow", function() left = 20 end)
    f.Restart = function() left = 20 end
    f:Hide()
    alert = f
    return f
end

showAlert = function(t)
    if panel and panel:IsVisible() then return end   -- IsVisible: the panel sits in the board, IsShown stays true with the board closed (Sol 12-12)
    local f = buildAlert()
    f.t = t
    local n = 0
    for _, x in ipairs(threads) do n = n + (x.unread or 0) end
    f.head:SetText(("LFG reply: %s  |cffaaaaaa%s|r"):format(nameOf(t), infoOf(t)))
    local last = t.msgs[#t.msgs]
    f.body:SetText((last and last.text or "") .. (n > 1 and ("  |cffaaaaaa(" .. n .. " unread, click to open)|r") or "  |cffaaaaaa(click to open)|r"))
    if f:IsShown() then f.Restart() else f:Show() end
end

-- the header button
table.insert(B.onBuild, function(board)
    board.replies = U.flatButton(board, 76, 20, "Replies")
    board.replies:SetPoint("RIGHT", board.listme, "LEFT", -6, 0)
    board.status:ClearAllPoints()
    board.status:SetPoint("RIGHT", board.replies, "LEFT", -10, 0)
    board.replies:SetScript("OnClick", function()
        local p = build(board)
        if p:IsShown() then p:Hide() else openThread = nil; p:Show() end
    end)
    U.tip(board.replies, { "Replies", "Whispers from people answering your listing or LFG post, one conversation each,",
        "kept out of your chat. Who / Ask / Invite / No thanks; answer right here." })
    B.RefreshReplies()
end)

local ev = CreateFrame("Frame", "VoidLFGRepliesEvents")   -- named: an in-game check can feed it a whisper
ev:RegisterEvent("CHAT_MSG_WHISPER")
ev:RegisterEvent("CHAT_MSG_WHISPER_INFORM")
ev:RegisterEvent("GROUP_ROSTER_UPDATE")
ev:RegisterEvent("WHO_LIST_UPDATE")
ev:RegisterEvent("CHAT_MSG_SYSTEM")   -- a short /who answer comes as a chat line, not WHO_LIST_UPDATE (Sol)
ev:SetScript("OnEvent", function(_, event, ...)
    if event == "CHAT_MSG_WHISPER" then
        local text, sender, _, _, _, flag, _, _, _, _, _, guid = ...
        B.AddReply(text, sender, guid, flag)
    elseif event == "CHAT_MSG_WHISPER_INFORM" then
        local text, target = ...
        B.AddMine(text, target)
    elseif event == "CHAT_MSG_SYSTEM" then
        -- "[Name]: Level 34 Orc Warrior <Guild> - Zone" (WHO_LIST_FORMAT / WHO_LIST_GUILD_FORMAT), only for a Who you asked
        local text = ...
        if type(text) ~= "string" or secret(text) then return end
        local plain = text:gsub("|H.-|h(.-)|h", "%1")   -- the name is a player link
        local name, lvl, rest = plain:match("%[?([^%]:%s]+)%]?: Level (%d+) (.*)$")
        local t = name and find(Ambiguate(name, "none"))
        if t and t.whoAsked and time() - t.whoAsked < 30 then
            local guild = rest:match("<(.-)>")
            local area = rest:match(" %- (.+)$")
            t.who = { level = tonumber(lvl), guild = guild, area = area }
            -- "Level 34 Orc Warrior <Guild> - Zone": the class word -> its token
            if not t.class and LOCALIZED_CLASS_NAMES_MALE then
                for token, word in pairs(LOCALIZED_CLASS_NAMES_MALE) do
                    if rest:find(word, 1, true) then t.class = token; break end
                end
            end
            B.RefreshReplies()
        end
    elseif event == "WHO_LIST_UPDATE" then
        local n = C_FriendList and C_FriendList.GetNumWhoResults and C_FriendList.GetNumWhoResults() or 0
        for i = 1, n do
            local w = C_FriendList.GetWhoInfo(i)
            local name = w and w.fullName
            if type(name) == "string" and not secret(name) then
                local t = find(Ambiguate(name, "none"))
                if t then
                    t.who = { level = w.level, guild = w.fullGuildName, area = w.area }
                    if not t.class and type(w.filename) == "string" and not secret(w.filename) then t.class = w.filename end
                end
            end
        end
        B.RefreshReplies()
    else
        prune()
        B.RefreshReplies()
    end
end)
