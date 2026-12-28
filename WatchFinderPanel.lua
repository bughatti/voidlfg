----------------------------------------------------------------------
-- VoidLFG Watch Finder Panel
--
-- 4th sidebar option under the Dungeons & Raids tab. Where the user
-- configures background "watches" (M+ level, dungeon, composition
-- requirements, rating thresholds) — set it and forget it; scanner
-- polls in the background and a popup pops on match.
--
-- Workflow (user's request):
--   1. Open this panel
--   2. Fill fields: M+15 Magisters' Terrace, need WARRIOR tank +
--      LOCK + HUNTER + RESTO DRUID in the comp, all members 2800+
--   3. Click [Save Watch]
--   4. Close the panel and go fish — scanner pops a window when a
--      matching group appears, click Apply
--
-- Panel layout:
--   Top: Category radio | Activity picker | My Role | Comp checkboxes
--        | Min ratings | [Save Watch] button
--   Bottom: List of active watches (delete/pause)
----------------------------------------------------------------------

local _, ns = ...   -- ns.MoveSize (VoidMove.lua), for Ctrl + Alt + wheel (12-27)
local mod = VoidLFG:NewModule("WatchFinderPanel")
local P = VoidLFG.palette
local ACCENT = "|cff" .. P.accentHex
local DIM    = "|cff" .. P.textDimHex

-- 13 retail classes — order matches Blizzard's CLASS_SORT_ORDER for consistency
local CLASSES = {
    "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "DEATHKNIGHT",
    "SHAMAN", "MAGE", "WARLOCK", "MONK", "DRUID", "DEMONHUNTER", "EVOKER",
}
local CLASS_LABEL = {
    WARRIOR = "Warrior", PALADIN = "Paladin", HUNTER = "Hunter", ROGUE = "Rogue",
    PRIEST = "Priest", DEATHKNIGHT = "DK", SHAMAN = "Shaman", MAGE = "Mage",
    WARLOCK = "Warlock", MONK = "Monk", DRUID = "Druid", DEMONHUNTER = "DH",
    EVOKER = "Evoker",
}
-- Bloodlust providers (any of these in group = lust covered)
local LUST_CLASSES = { SHAMAN = true, MAGE = true, HUNTER = true, EVOKER = true }

----------------------------------------------------------------------
-- State (per-panel; rebuilt on panel show)
----------------------------------------------------------------------
local panel
local fields = {
    category = nil,           -- selected LFG category ID
    activityIDs = nil,        -- table of activity IDs (from picker)
    activityName = "",        -- display name for the watch
    role = "DAMAGER",         -- TANK | HEALER | DAMAGER
    requiredClasses = {},     -- [CLASS] = true if required
    minLeaderRating = 0,
    minKeyLevel = 0,        -- M+ min key level (parsed from group name)
    maxKeyLevel = 0,        -- M+ max key level (0 = no upper bound)
    needsLust = false,      -- separate OR-of-4-lust-classes filter
    minMemberRating = 0,
}

----------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------
local function MakeButton(parent, w, h, text)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(w, h)
    VoidLFG:CreateBackdrop(btn, 0.1, 0.1, 0.1, 0.9)
    local label = btn:CreateFontString(nil, "OVERLAY")
    VoidLFG:SetFont(label, 11, "OUTLINE")
    label:SetPoint("CENTER")
    label:SetText(text or "")
    btn._label = label
    local hl = btn:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.04)
    return btn
end

local function MakeLabel(parent, text, size)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    VoidLFG:SetFont(fs, size or 10)
    fs:SetText(text)
    return fs
end

local function MakeNumberInput(parent, w, h, default)
    local box = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
    box:SetSize(w, h)
    box:SetAutoFocus(false)
    box:SetMaxLetters(6)
    box:SetNumeric(true)
    box:SetFontObject(GameFontWhite)
    pcall(function() box:SetFont(VoidLFG.media.font, 10, "") end)
    local bg = box:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.08, 0.08, 0.08, 0.9)
    local border = box:CreateTexture(nil, "BORDER")
    border:SetPoint("TOPLEFT", -1, 1)
    border:SetPoint("BOTTOMRIGHT", 1, -1)
    border:SetColorTexture(0.2, 0.2, 0.2, 1)
    box:SetTextInsets(4, 4, 0, 0)
    box:SetText(tostring(default or 0))
    box:SetScript("OnEscapePressed", box.ClearFocus)
    box:SetScript("OnEnterPressed", box.ClearFocus)
    return box
end

----------------------------------------------------------------------
-- Build content frame
----------------------------------------------------------------------
function mod:BuildPanel(parent)
    if panel then return panel end

    panel = CreateFrame("Frame", nil, parent)
    panel:SetAllPoints()

    -- Title
    local title = panel:CreateFontString(nil, "OVERLAY")
    VoidLFG:SetFont(title, 14, "OUTLINE")
    title:SetPoint("TOPLEFT", 12, -8)
    title:SetText(ACCENT .. "Watch Finder|r")

    local subtitle = panel:CreateFontString(nil, "OVERLAY")
    VoidLFG:SetFont(subtitle, 9)
    subtitle:SetPoint("LEFT", title, "RIGHT", 10, 0)
    subtitle:SetText(DIM .. "Background scanner \226\128\148 set and forget|r")

    ------------------------------------------------------------------
    -- CATEGORY ROW
    ------------------------------------------------------------------
    local catLbl = MakeLabel(panel, "Category:")
    catLbl:SetPoint("TOPLEFT", 12, -36)

    local catDropdown = MakeButton(panel, 200, 22, "Pick category...")
    catDropdown:SetPoint("LEFT", catLbl, "RIGHT", 8, 0)

    local catList = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    catList:SetPoint("TOPLEFT", catDropdown, "BOTTOMLEFT", 0, -2)
    catList:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8",
                          edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 2 })
    catList:SetBackdropColor(0, 0, 0, 1)  -- solid black so nothing bleeds through
    catList:SetBackdropBorderColor(P.accent[1], P.accent[2], P.accent[3], 1)
    catList:SetFrameStrata("FULLSCREEN_DIALOG")
    catList:SetFrameLevel(200)
    catList:SetSize(200, 24)
    catList:Hide()
    catList.rows = {}

    -- Opaque texture filling the entire frame to absolutely block any UI behind
    local catListBlocker = catList:CreateTexture(nil, "BACKGROUND")
    catListBlocker:SetAllPoints()
    catListBlocker:SetColorTexture(0, 0, 0, 1)

    -- Known category fallback names (matches Core.lua's premade-tab table).
    local KNOWN_CATS = {
        [1] = "Questing", [2] = "Dungeons", [3] = "Raids",
        [4] = "Arenas", [5] = "Scenarios", [6] = "Custom",
        [7] = "Skirmishes", [8] = "Battlegrounds",
        [9] = "Rated BG", [10] = "Ashran",
        [111] = "Islands", [113] = "Torghast",
        [114] = "Classic Raid", [116] = "Classic Quest",
        [118] = "Classic BG", [120] = "Classic Custom",
        [121] = "Delves",
    }

    -- Built lazily so it runs AFTER Blizzard_LookingForGroupUI loads + 12.0.5
    -- has populated the category list. Calling at BuildPanel time often got
    -- an empty array.
    local function RebuildCategoryList()
        for _, r in ipairs(catList.rows) do r:Hide() end
        local categories = {}
        -- Ensure Blizzard's LFG UI is loaded so its category tables are populated
        pcall(function()
            if C_AddOns and not C_AddOns.IsAddOnLoaded("Blizzard_LookingForGroupUI") then
                C_AddOns.LoadAddOn("Blizzard_LookingForGroupUI")
            end
        end)
        local cats
        pcall(function() cats = C_LFGList.GetAvailableCategories() end)
        if cats then
            for _, catID in ipairs(cats) do
                local catName
                -- 12.0.5 API is GetCategoryInfo (NOT GetCategoryInfoTable).
                -- Returns: name, separateRecommended — name first.
                pcall(function()
                    if C_LFGList.GetCategoryInfo then
                        local n = C_LFGList.GetCategoryInfo(catID)
                        if type(n) == "string" and n ~= "" then catName = n end
                    end
                end)
                catName = catName or KNOWN_CATS[catID] or ("Cat " .. catID)
                categories[#categories + 1] = { id = catID, name = catName }
            end
        end
        catList:SetSize(200, math.max(24, #categories * 22 + 4))
        for i, c in ipairs(categories) do
            local row = catList.rows[i]
            if not row then
                row = MakeButton(catList, 192, 20, "")
                catList.rows[i] = row
            end
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 4, -(i - 1) * 22 - 2)
            row._label:SetText(c.name)
            row._catID = c.id
            row._catName = c.name
            row:SetScript("OnClick", function(self)
                fields.category = self._catID
                catDropdown._label:SetText(self._catName)
                catList:Hide()
                fields.activityIDs = nil
                fields.activityName = ""
                if panel._actDropdown then panel._actDropdown._label:SetText("Pick activity...") end
            end)
            row:Show()
        end
        if #categories == 0 then
            -- Show a placeholder row so the dropdown isn't an empty rectangle
            local row = catList.rows[1]
            if not row then
                row = MakeButton(catList, 192, 20, "")
                catList.rows[1] = row
            end
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 4, -2)
            row._label:SetText("|cffff5555(no categories available \226\128\148 try again later)|r")
            row:SetScript("OnClick", function() catList:Hide() end)
            row:Show()
        end
    end

    catDropdown:SetScript("OnClick", function()
        if catList:IsShown() then catList:Hide()
        else
            RebuildCategoryList()
            catList:Show()
        end
    end)

    ------------------------------------------------------------------
    -- ACTIVITY ROW (search + dropdown)
    ------------------------------------------------------------------
    local actLbl = MakeLabel(panel, "Activity:")
    actLbl:SetPoint("TOPLEFT", catLbl, "BOTTOMLEFT", 0, -12)

    local actDropdown = MakeButton(panel, 280, 22, "Pick activity...")
    actDropdown:SetPoint("LEFT", actLbl, "RIGHT", 8, 0)
    panel._actDropdown = actDropdown

    -- Activity picker uses a search box that filters available activities
    -- in the chosen category. Filtered list appears below.
    local actSearchFrame = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    actSearchFrame:SetSize(280, 185)
    actSearchFrame:SetPoint("TOPLEFT", actDropdown, "BOTTOMLEFT", 0, -2)
    actSearchFrame:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8",
                                  edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 2 })
    actSearchFrame:SetBackdropColor(0, 0, 0, 1)
    actSearchFrame:SetBackdropBorderColor(P.accent[1], P.accent[2], P.accent[3], 1)
    actSearchFrame:SetFrameStrata("FULLSCREEN_DIALOG")
    actSearchFrame:SetFrameLevel(200)
    actSearchFrame:Hide()
    -- Opaque blocker behind everything so the panel below doesn't bleed through
    local actBlocker = actSearchFrame:CreateTexture(nil, "BACKGROUND")
    actBlocker:SetAllPoints()
    actBlocker:SetColorTexture(0, 0, 0, 1)

    local actSearch = CreateFrame("EditBox", nil, actSearchFrame, "BackdropTemplate")
    actSearch:SetSize(260, 22)
    actSearch:SetPoint("TOPLEFT", 4, -4)
    actSearch:SetAutoFocus(false)
    actSearch:SetMaxLetters(60)
    actSearch:SetFontObject(GameFontWhite)
    pcall(function() actSearch:SetFont(VoidLFG.media.font, 10, "") end)
    local bg = actSearch:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0.08, 0.08, 0.08, 0.9)
    actSearch:SetTextInsets(6, 6, 0, 0)

    local actList = CreateFrame("ScrollFrame", nil, actSearchFrame, "UIPanelScrollFrameTemplate")
    actList:SetSize(260, 158)
    actList:SetPoint("TOPLEFT", actSearch, "BOTTOMLEFT", 0, -2)
    -- Strata inherits from actSearchFrame (FULLSCREEN_DIALOG)
    local actChild = CreateFrame("Frame", nil, actList)
    actChild:SetSize(260, 1)
    actList:SetScrollChild(actChild)
    actList.rows = {}

    local function RefreshActivityList()
        if not fields.category then return end
        local query = (actSearch:GetText() or ""):lower()
        local matches = {}
        -- For Dungeons (cat 2), filter to Mythic+ only — otherwise the list
        -- is flooded with every legacy expansion's dungeons (Algeth'ar/Skyreach
        -- /etc. show as random dungeons; user wants the current-season M+).
        local mPlusOnly = (fields.category == 2)
        pcall(function()
            local groupIDs = C_LFGList.GetAvailableActivityGroups(fields.category)
            if groupIDs then
                for _, gID in ipairs(groupIDs) do
                    local acts = C_LFGList.GetAvailableActivities(fields.category, gID)
                    if acts then
                        for _, aID in ipairs(acts) do
                            local ai = C_LFGList.GetActivityInfoTable(aID)
                            if ai then
                                local keep = true
                                if mPlusOnly and ai.isMythicPlusActivity == false then
                                    keep = false
                                end
                                -- Defensive: skip activities with no name
                                local name = ai.fullName or ai.shortName or ""
                                if name == "" then keep = false end
                                if keep and (query == "" or name:lower():find(query, 1, true)) then
                                    matches[#matches + 1] = {
                                        id = aID, name = name,
                                        groupID = ai.groupID or 0,
                                    }
                                end
                            end
                        end
                    end
                end
            end
        end)
        -- Sort: newest groupID first (current season at top), then by name
        table.sort(matches, function(a, b)
            if a.groupID ~= b.groupID then return a.groupID > b.groupID end
            return a.name < b.name
        end)
        -- Hide old rows
        for _, r in ipairs(actList.rows) do r:Hide() end
        -- Render up to 40 matches
        for i = 1, math.min(40, #matches) do
            local row = actList.rows[i]
            if not row then
                row = MakeButton(actChild, 256, 18, "")
                row._fs = row._label
                actList.rows[i] = row
            end
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 0, -(i - 1) * 20)
            row._label:SetText(matches[i].name)
            row._aid = matches[i].id
            row._aname = matches[i].name
            row:SetScript("OnClick", function(self)
                fields.activityIDs = { self._aid }
                fields.activityName = self._aname
                actDropdown._label:SetText(self._aname)
                actSearchFrame:Hide()
            end)
            row:Show()
        end
        actChild:SetHeight(#matches * 20 + 4)
    end

    actSearch:SetScript("OnTextChanged", function() RefreshActivityList() end)
    actSearch:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        actSearchFrame:Hide()
    end)

    actDropdown:SetScript("OnClick", function()
        if not fields.category then
            print("|cffff3333VoidLFG:|r Pick a category first.")
            return
        end
        if actSearchFrame:IsShown() then
            actSearchFrame:Hide()
        else
            actSearchFrame:Show()
            actSearch:SetText("")
            actSearch:SetFocus()
            RefreshActivityList()
        end
    end)

    ------------------------------------------------------------------
    -- MY ROLE ROW
    ------------------------------------------------------------------
    local roleLbl = MakeLabel(panel, "My role:")
    roleLbl:SetPoint("TOPLEFT", actLbl, "BOTTOMLEFT", 0, -12)

    local roleBtns = {}
    local roleColors = { TANK = "|cff5599ff", HEALER = "|cff33ff99", DAMAGER = "|cffff5555" }
    local roleNames  = { TANK = "Tank", HEALER = "Healer", DAMAGER = "DPS" }
    local x = 0
    for i, r in ipairs({ "TANK", "HEALER", "DAMAGER" }) do
        local btn = MakeButton(panel, 60, 22, roleColors[r] .. roleNames[r] .. "|r")
        btn:SetPoint("LEFT", roleLbl, "RIGHT", 8 + x, 0)
        x = x + 64
        btn._role = r
        btn:SetScript("OnClick", function(self)
            fields.role = self._role
            for _, b in ipairs(roleBtns) do
                if b == self then
                    b:SetBackdropColor(P.accent[1] * 0.5, P.accent[2] * 0.5, P.accent[3] * 0.5, 0.95)
                else
                    b:SetBackdropColor(0.1, 0.1, 0.1, 0.9)
                end
            end
        end)
        roleBtns[#roleBtns + 1] = btn
    end
    -- Default DPS highlight
    roleBtns[3]:SetBackdropColor(P.accent[1] * 0.5, P.accent[2] * 0.5, P.accent[3] * 0.5, 0.95)

    ------------------------------------------------------------------
    -- REQUIRED CLASSES (chip grid)
    ------------------------------------------------------------------
    local compLbl = MakeLabel(panel, "Required classes (any of these in the comp):")
    compLbl:SetPoint("TOPLEFT", roleLbl, "BOTTOMLEFT", 0, -16)

    local chipFrame = CreateFrame("Frame", nil, panel)
    chipFrame:SetPoint("TOPLEFT", compLbl, "BOTTOMLEFT", 0, -4)
    -- 2 rows of class chips (24px each + 2px gap) + 1 row for + Lust (24px) + padding
    chipFrame:SetSize(440, 80)

    local chipBtns = {}
    local cols = 7
    local chipW, chipH = 60, 22
    for i, cls in ipairs(CLASSES) do
        local col = (i - 1) % cols
        local rowI = math.floor((i - 1) / cols)
        local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[cls]
        local colorHex = color
            and ("|cff%02x%02x%02x"):format(color.r * 255, color.g * 255, color.b * 255)
            or "|cffffffff"
        local chip = MakeButton(chipFrame, chipW, chipH, colorHex .. CLASS_LABEL[cls] .. "|r")
        chip:SetPoint("TOPLEFT", col * (chipW + 2), -rowI * (chipH + 2))
        chip._class = cls
        chip:SetScript("OnClick", function(self)
            local on = not fields.requiredClasses[self._class]
            fields.requiredClasses[self._class] = on or nil
            if on then
                self:SetBackdropColor(P.accent[1] * 0.5, P.accent[2] * 0.5, P.accent[3] * 0.5, 0.95)
            else
                self:SetBackdropColor(0.1, 0.1, 0.1, 0.9)
            end
        end)
        chipBtns[cls] = chip
    end

    -- "Need Lust" toggle — SEPARATE filter (OR-logic across the 4 lust
    -- providers). Does NOT touch the individual class chips (which use
    -- AND-logic). When enabled, the group must contain at least one of
    -- Shaman / Mage / Hunter / Evoker; doesn't matter which.
    local lustBtn = MakeButton(chipFrame, 90, 22, "|cffff9900Need Lust|r")
    lustBtn:SetPoint("TOPLEFT", 0, -2 * (chipH + 2) - 2)
    lustBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Need Bloodlust", 1, 1, 1)
        GameTooltip:AddLine("Group must contain ANY ONE of:", 0.8, 0.8, 0.8, true)
        GameTooltip:AddLine("  Shaman / Mage / Hunter / Evoker", 0.6, 0.85, 1, true)
        GameTooltip:AddLine("Independent of the class chips above (which use AND-logic).", 0.7, 0.6, 0.6, true)
        GameTooltip:Show()
    end)
    lustBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    lustBtn:SetScript("OnClick", function(self)
        fields.needsLust = not fields.needsLust
        if fields.needsLust then
            self:SetBackdropColor(1.0, 0.6, 0.0, 0.95)
            self._label:SetText("|cffffd700\226\156\147 Lust|r")  -- ✓ Lust
        else
            self:SetBackdropColor(0.1, 0.1, 0.1, 0.9)
            self._label:SetText("|cffff9900Need Lust|r")
        end
    end)

    ------------------------------------------------------------------
    -- RATING THRESHOLDS
    ------------------------------------------------------------------
    local rateLbl = MakeLabel(panel, "Min M+ ratings:")
    rateLbl:SetPoint("TOPLEFT", chipFrame, "BOTTOMLEFT", 0, -16)

    local leadLbl = MakeLabel(panel, "Leader \226\137\165")
    leadLbl:SetPoint("LEFT", rateLbl, "RIGHT", 10, 0)
    local leadBox = MakeNumberInput(panel, 56, 22, 0)
    leadBox:SetPoint("LEFT", leadLbl, "RIGHT", 4, 0)
    leadBox:SetScript("OnTextChanged", function(self)
        fields.minLeaderRating = tonumber(self:GetText()) or 0
    end)

    local memLbl = MakeLabel(panel, "Every member \226\137\165")
    memLbl:SetPoint("LEFT", leadBox, "RIGHT", 16, 0)
    local memBox = MakeNumberInput(panel, 56, 22, 0)
    memBox:SetPoint("LEFT", memLbl, "RIGHT", 4, 0)
    memBox:SetScript("OnTextChanged", function(self)
        fields.minMemberRating = tonumber(self:GetText()) or 0
    end)

    -- Key level range (M+): accepts either "12" (= min +12, no max) or
    -- "10-14" (= +10 through +14). Parsed from group name at match time.
    local keyLbl = MakeLabel(panel, "Key:")
    keyLbl:SetPoint("LEFT", memBox, "RIGHT", 16, 0)
    local keyBox = CreateFrame("EditBox", nil, panel, "BackdropTemplate")
    keyBox:SetSize(56, 22)
    keyBox:SetPoint("LEFT", keyLbl, "RIGHT", 4, 0)
    keyBox:SetAutoFocus(false)
    keyBox:SetMaxLetters(10)
    keyBox:SetFontObject(GameFontWhite)
    pcall(function() keyBox:SetFont(VoidLFG.media.font, 10, "") end)
    local kbg = keyBox:CreateTexture(nil, "BACKGROUND")
    kbg:SetAllPoints()
    kbg:SetColorTexture(0.08, 0.08, 0.08, 0.9)
    keyBox:SetTextInsets(4, 4, 0, 0)
    keyBox:SetText("")
    keyBox:SetScript("OnEscapePressed", keyBox.ClearFocus)
    keyBox:SetScript("OnEnterPressed", keyBox.ClearFocus)
    keyBox:SetScript("OnTextChanged", function(self)
        local raw = (self:GetText() or ""):gsub("[%+%s]", "")
        local lo, hi = raw:match("^(%d+)%-(%d+)$")
        if lo and hi then
            fields.minKeyLevel = tonumber(lo) or 0
            fields.maxKeyLevel = tonumber(hi) or 0
        else
            fields.minKeyLevel = tonumber(raw) or 0
            fields.maxKeyLevel = 0  -- no upper bound when single number
        end
    end)
    keyBox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Key level filter", 1, 1, 1)
        GameTooltip:AddLine("Single number: minimum key level (e.g. 12 = +12 or higher)", 0.8, 0.8, 0.8, true)
        GameTooltip:AddLine("Range: lo-hi (e.g. 10-14 = +10 through +14)", 0.8, 0.8, 0.8, true)
        GameTooltip:AddLine("Empty = no key level filter.", 0.6, 0.6, 0.6, true)
        GameTooltip:Show()
    end)
    keyBox:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- "Allow unparseable key" checkbox — when ON, accept groups whose title
    -- doesn't include a number (e.g. "gearing alts", "PST inv"). Default OFF
    -- so user only sees groups whose key level we can verify.
    local unparseable = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    unparseable:SetSize(20, 20)
    unparseable:SetPoint("LEFT", keyBox, "RIGHT", 8, 0)
    local upLbl = MakeLabel(panel, "Allow unparseable")
    upLbl:SetPoint("LEFT", unparseable, "RIGHT", 2, 0)
    unparseable:SetScript("OnClick", function(self)
        fields.allowUnparseableKey = self:GetChecked() and true or false
    end)
    unparseable:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Allow groups whose title has no key number", 1, 1, 1)
        GameTooltip:AddLine("Some pug listings don't put +N in the title (e.g. 'gearing alts').", 0.8, 0.8, 0.8, true)
        GameTooltip:AddLine("OFF (default): we reject them since we can't verify the key level.", 0.7, 0.7, 0.7, true)
        GameTooltip:AddLine("ON: accept them anyway \226\128\148 you'll see the title in the popup and judge.", 0.7, 0.85, 1, true)
        GameTooltip:Show()
    end)
    unparseable:SetScript("OnLeave", function() GameTooltip:Hide() end)

    ------------------------------------------------------------------
    -- SAVE BUTTON
    ------------------------------------------------------------------
    local saveBtn = MakeButton(panel, 140, 26, "|cff00ff66Save Watch|r")
    saveBtn:SetPoint("TOPLEFT", rateLbl, "BOTTOMLEFT", 0, -16)

    -- Scan-key bind UI: typing a key into the EditBox + Apply sets the
    -- secure button's keybind. (Per 12.0.5, C_LFGList.Search is hardware-
    -- event protected — only physical keypresses through the secure
    -- button can fire it. This is the user's "Q to scan while farming"
    -- button.)
    local bindLbl = MakeLabel(panel, "Scan key:")
    bindLbl:SetPoint("LEFT", saveBtn, "RIGHT", 20, 0)
    local bindBox = CreateFrame("EditBox", nil, panel, "BackdropTemplate")
    bindBox:SetSize(80, 22)
    bindBox:SetPoint("LEFT", bindLbl, "RIGHT", 4, 0)
    bindBox:SetAutoFocus(false)
    bindBox:SetMaxLetters(20)
    bindBox:SetFontObject(GameFontWhite)
    pcall(function() bindBox:SetFont(VoidLFG.media.font, 10, "") end)
    local bbg = bindBox:CreateTexture(nil, "BACKGROUND")
    bbg:SetAllPoints()
    bbg:SetColorTexture(0.08, 0.08, 0.08, 0.9)
    bindBox:SetTextInsets(4, 4, 0, 0)
    bindBox:SetText((VoidLFGDB and VoidLFGDB.watchSettings and VoidLFGDB.watchSettings.bindKey) or "")
    bindBox:SetScript("OnEscapePressed", bindBox.ClearFocus)
    bindBox:SetScript("OnEnterPressed", bindBox.ClearFocus)

    local bindApply = MakeButton(panel, 60, 22, "|cff00c7ffSet|r")
    bindApply:SetPoint("LEFT", bindBox, "RIGHT", 4, 0)
    bindApply:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Bind your scan key", 1, 1, 1)
        GameTooltip:AddLine("Examples: Q, SHIFT-Q, ALT-T, BUTTON4", 0.8, 0.8, 0.8, true)
        GameTooltip:AddLine("Press the key during gameplay to scan for matching groups.", 0.7, 0.7, 0.7, true)
        GameTooltip:AddLine("Cannot be changed while in combat.", 0.7, 0.4, 0.4, true)
        GameTooltip:Show()
    end)
    bindApply:SetScript("OnLeave", function() GameTooltip:Hide() end)
    bindApply:SetScript("OnClick", function()
        local key = (bindBox:GetText() or ""):upper():gsub("^%s+", ""):gsub("%s+$", "")
        if key == "" then
            print("|cffff3333VoidLFG:|r Enter a key (SHIFT-Q, BUTTON4, F11, etc.)")
            return
        end
        if InCombatLockdown() then
            print("|cffff9933VoidLFG:|r Can't change keybind in combat — try again when out of combat.")
            return
        end
        if VoidLFG.WatchProfiles and VoidLFG.WatchProfiles.SetBindKey then
            VoidLFG.WatchProfiles:SetBindKey(key)
            print(("|cff00c7ffVoidLFG:|r Scan key bound to |cff00c7ff%s|r."):format(key))
        end
    end)

    -- Quick-bind dropdown — picks a known-safe key. Movement keys
    -- (Q/W/E/A/S/D) are intercepted by Blizzard's keyboard movement
    -- system BEFORE addon keybinds fire, so they can't trigger an
    -- in-world scan. These keys are conflict-free with WoW defaults.
    local quickLbl = MakeLabel(panel, "Quick bind:")
    quickLbl:SetPoint("TOPLEFT", bindLbl, "BOTTOMLEFT", 0, -10)

    local quickDD = MakeButton(panel, 130, 22, "|cffffcc33Pick safe key...|r")
    quickDD:SetPoint("LEFT", quickLbl, "RIGHT", 6, 0)

    local quickKeys = {
        { key = "SHIFT-Q",  label = "SHIFT-Q  (near WASD)" },
        { key = "SHIFT-E",  label = "SHIFT-E  (near WASD)" },
        { key = "BUTTON4",  label = "BUTTON4  (mouse side)" },
        { key = "BUTTON5",  label = "BUTTON5  (mouse side)" },
        { key = "F11",      label = "F11" },
        { key = "F12",      label = "F12" },
        { key = "BACKSPACE", label = "BACKSPACE" },
        { key = "=",        label = "=  (equals)" },
    }

    local quickList = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    quickList:SetPoint("TOPLEFT", quickDD, "BOTTOMLEFT", 0, -2)
    quickList:SetSize(180, #quickKeys * 22 + 4)
    quickList:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8",
                            edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 2 })
    quickList:SetBackdropColor(0, 0, 0, 1)
    quickList:SetBackdropBorderColor(P.accent[1], P.accent[2], P.accent[3], 1)
    quickList:SetFrameStrata("FULLSCREEN_DIALOG")
    quickList:SetFrameLevel(200)
    quickList:Hide()
    local qBlocker = quickList:CreateTexture(nil, "BACKGROUND")
    qBlocker:SetAllPoints()
    qBlocker:SetColorTexture(0, 0, 0, 1)

    for i, q in ipairs(quickKeys) do
        local row = MakeButton(quickList, 172, 20, q.label)
        row:SetPoint("TOPLEFT", 4, -(i - 1) * 22 - 2)
        row:SetScript("OnClick", function()
            quickList:Hide()
            if InCombatLockdown() then
                print("|cffff9933VoidLFG:|r Can't change keybind in combat.")
                return
            end
            if VoidLFG.WatchProfiles and VoidLFG.WatchProfiles.SetBindKey then
                VoidLFG.WatchProfiles:SetBindKey(q.key)
                bindBox:SetText(q.key)
                quickDD._label:SetText("|cffffcc33" .. q.key .. " \226\156\147|r")
                print(("|cff00c7ffVoidLFG:|r Scan key bound to |cff00c7ff%s|r."):format(q.key))
            end
        end)
    end

    quickDD:SetScript("OnClick", function()
        if quickList:IsShown() then quickList:Hide() else quickList:Show() end
    end)
    quickDD:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Bind a known-safe key", 1, 1, 1)
        GameTooltip:AddLine("Movement keys (Q/W/E/A/S/D) can't be used \226\128\148 WoW's movement system intercepts them.", 0.8, 0.8, 0.8, true)
        GameTooltip:AddLine("Pick from the list to one-click bind.", 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end)
    quickDD:SetScript("OnLeave", function() GameTooltip:Hide() end)
    saveBtn:SetScript("OnClick", function()
        if not fields.category then
            print("|cffff3333VoidLFG:|r Pick a category.")
            return
        end
        if not fields.activityIDs or #fields.activityIDs == 0 then
            print("|cffff3333VoidLFG:|r Pick an activity.")
            return
        end
        -- Build label
        local label = fields.activityName ~= "" and fields.activityName or "watch"
        local addons = {}
        for cls in pairs(fields.requiredClasses) do addons[#addons + 1] = CLASS_LABEL[cls] end
        if #addons > 0 then label = label .. " [" .. table.concat(addons, ", ") .. "]" end
        if fields.minMemberRating > 0 then label = label .. " @" .. fields.minMemberRating end

        -- Snapshot the class set (don't share the live table — saving
        -- twice with different selections must not retroactively change
        -- the first watch).
        local classSnapshot = {}
        for k, v in pairs(fields.requiredClasses) do classSnapshot[k] = v end

        -- Snapshot activityIDs too for the same reason.
        local actSnapshot = {}
        for _, a in ipairs(fields.activityIDs) do actSnapshot[#actSnapshot + 1] = a end

        local id = VoidLFG.WatchProfiles:AddWatch({
            category = fields.category,
            activityIDs = actSnapshot,
            name = label,
            role = fields.role,
            requiredClasses = classSnapshot,
            minLeaderRating = fields.minLeaderRating,
            minMemberRating = fields.minMemberRating,
            minKeyLevel = fields.minKeyLevel,
            maxKeyLevel = fields.maxKeyLevel,
            needsLust = fields.needsLust,
            allowUnparseableKey = fields.allowUnparseableKey,
        })
        if id then
            VoidLFGDB.watchSettings = VoidLFGDB.watchSettings or {}
            local keyStr = VoidLFGDB.watchSettings.bindKey
            local keyMsg = keyStr and ("Press " .. keyStr .. " or the Scan Now button to scan.")
                or "|cffffd700Bind a scan key|r with /vui lfg watch bind <key>, or click Scan Now."
            print(("|cff00c7ffVoidLFG:|r Saved watch '%s'. %s"):format(label, keyMsg))
            mod:RefreshWatchList()
            -- NOTE: do NOT auto-trigger a scan here. secureBtn:Click() from
            -- a non-secure OnClick fails the hw-event check and raises
            -- FORBIDDEN. The visible Scan Now button below IS the secure
            -- button itself, so the user can click it manually instead.
        end
    end)

    -- (Scan Now button removed — SecureActionButtonTemplate frames cannot
    -- be anchored to non-protected regions. The panel and its buttons are
    -- regular frames, so SetPoint fails with "Cannot anchor protected frames
    -- to regions". Use a bound key for in-world scanning instead — see
    -- quick-bind buttons below.)

    ------------------------------------------------------------------
    -- ACTIVE WATCHES LIST
    ------------------------------------------------------------------
    local listTitle = MakeLabel(panel, "Active watches:", 11)
    listTitle:SetPoint("TOPLEFT", saveBtn, "BOTTOMLEFT", 0, -20)
    listTitle:SetTextColor(P.text[1], P.text[2], P.text[3])

    panel._listFrame = CreateFrame("Frame", nil, panel)
    panel._listFrame:SetPoint("TOPLEFT", listTitle, "BOTTOMLEFT", 0, -4)
    panel._listFrame:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -12, 12)
    panel._listRows = {}

    panel:SetScript("OnShow", function() mod:RefreshWatchList() end)

    return panel
end

----------------------------------------------------------------------
-- Refresh the active-watches list rows
----------------------------------------------------------------------
function mod:RefreshWatchList()
    if not panel or not panel._listFrame then return end
    local list = {}
    for id, w in pairs(VoidLFGDB.watches or {}) do
        list[#list + 1] = { id = id, w = w }
    end
    table.sort(list, function(a, b) return (a.w.name or "") < (b.w.name or "") end)

    for _, r in ipairs(panel._listRows) do r:Hide() end

    for i, item in ipairs(list) do
        local row = panel._listRows[i]
        if not row then
            row = CreateFrame("Frame", nil, panel._listFrame)
            row:SetHeight(22)
            row._name = row:CreateFontString(nil, "OVERLAY")
            VoidLFG:SetFont(row._name, 10)
            row._name:SetPoint("LEFT", 4, 0)
            row._name:SetPoint("RIGHT", -160, 0)
            row._name:SetJustifyH("LEFT")
            row._name:SetWordWrap(false)
            row._del = MakeButton(row, 60, 18, "|cffff5050Delete|r")
            row._del:SetPoint("RIGHT", -4, 0)
            row._pause = MakeButton(row, 60, 18, "|cffffcc33Pause|r")
            row._pause:SetPoint("RIGHT", row._del, "LEFT", -4, 0)
            panel._listRows[i] = row
        end
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, -(i - 1) * 24)
        row:SetPoint("RIGHT", panel._listFrame, "RIGHT", 0, 0)
        local statusColor = item.w.enabled and "|cff66ff66" or "|cffff9933"
        row._name:SetText(("%s%s|r  %s"):format(
            statusColor, item.w.enabled and "[on]" or "[off]",
            item.w.name or "untitled"))
        row._del:SetScript("OnClick", function()
            VoidLFG.WatchProfiles:RemoveWatch(item.id)
            mod:RefreshWatchList()
        end)
        row._pause:SetScript("OnClick", function()
            item.w.enabled = not item.w.enabled
            row._pause._label:SetText(item.w.enabled and "|cffffcc33Pause|r" or "|cff00ff66Resume|r")
            mod:RefreshWatchList()
        end)
        row._pause._label:SetText(item.w.enabled and "|cffffcc33Pause|r" or "|cff00ff66Resume|r")
        row:Show()
    end
end

function mod:Init() end
function mod:Enable() end

----------------------------------------------------------------------
-- Standalone window — wraps BuildPanel in a top-level draggable frame
-- with title bar + close button. Used when the full LFG panel
-- replacement is DISABLED (the default since 2026-05-25), so the user
-- gets just the Watch Finder without the rest of the LFG UI overhead.
----------------------------------------------------------------------
local standalone

function mod:OpenStandalone()
    if not standalone then
        standalone = CreateFrame("Frame", "VoidLFGWatchFinderWindow", UIParent, "BackdropTemplate")
        standalone:SetSize(680, 540)
        -- its size (Ctrl + Alt + wheel) and its spot are kept (12-27: every box drag + kept); the size goes on first
        local function saveSpot(s)
            local pt, _, rel, x, y = s:GetPoint(1)
            VoidLFGCharDB = VoidLFGCharDB or {}
            if pt then VoidLFGCharDB.watchFinderPos = { pt, rel, x, y } end
        end
        if ns.MoveSize then
            ns.MoveSize(standalone, { db = function() VoidLFGDB = VoidLFGDB or {} return VoidLFGDB end,
                key = "watchFinder", onSized = saveSpot })
        end
        local wp = VoidLFGCharDB and VoidLFGCharDB.watchFinderPos
        if type(wp) == "table" and type(wp[1]) == "string" then
            standalone:SetPoint(wp[1], UIParent, wp[2] or wp[1], tonumber(wp[3]) or 0, tonumber(wp[4]) or 0)
        else
            standalone:SetPoint("CENTER")
        end
        standalone:SetFrameStrata("HIGH")
        standalone:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = "Interface\\Buttons\\WHITE8X8",
            edgeSize = 2,
        })
        standalone:SetBackdropColor(0.04, 0.04, 0.07, 0.97)
        standalone:SetBackdropBorderColor(P.accent[1], P.accent[2], P.accent[3], 0.8)
        standalone:EnableMouse(true)
        standalone:SetMovable(true)
        standalone:RegisterForDrag("LeftButton")
        standalone:SetScript("OnDragStart", standalone.StartMoving)
        standalone:SetScript("OnDragStop", function(s)
            s:StopMovingOrSizing()
            if s.SetUserPlaced then s:SetUserPlaced(false) end
            saveSpot(s)
        end)
        tinsert(UISpecialFrames, "VoidLFGWatchFinderWindow")

        -- Title bar
        local title = standalone:CreateFontString(nil, "OVERLAY")
        VoidLFG:SetFont(title, 14, "OUTLINE")
        title:SetPoint("TOP", 0, -10)
        title:SetText("|cff00c7ffVoidLFG Watch Finder|r")

        -- Close X
        local closeBtn = CreateFrame("Button", nil, standalone, "UIPanelCloseButton")
        closeBtn:SetPoint("TOPRIGHT", 0, 0)

        -- Content area — host the BuildPanel inside
        local content = CreateFrame("Frame", nil, standalone)
        content:SetPoint("TOPLEFT", 4, -28)
        content:SetPoint("BOTTOMRIGHT", -4, 4)
        mod:BuildPanel(content)
        local panel = mod._builtPanel
        if panel then
            panel:ClearAllPoints()
            panel:SetAllPoints(content)
            panel:Show()
        end
    end
    standalone:Show()
    mod:RefreshWatchList()
end

-- Patch BuildPanel to record the panel reference so OpenStandalone can show it.
local _origBuild = mod.BuildPanel
function mod:BuildPanel(parent)
    local p = _origBuild(self, parent)
    self._builtPanel = p
    return p
end

VoidLFG.WatchFinderPanel = mod
