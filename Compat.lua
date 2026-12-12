-- VoidSpy hook: enable with /vspy enable VoidLFG  (no-op if VoidSpy missing/disabled)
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
local function dbg(fmt, ...) if VoidSpy and VoidSpy.Log then VoidSpy:Log("VoidLFG", fmt, ...) end end

----------------------------------------------------------------------
-- VoidLFG Compat Layer
--
-- Provides a VoidUI-compatible namespace so we can lift LFGPanel.lua's
-- helpers out of VoidUI verbatim. This file creates a `VoidLFG` global
-- with the helper functions LFGPanel.lua references on `VoidUI:*`.
--
-- During the initial extraction we re-create:
--   VoidLFG.palette       (color values mirror VoidUI defaults)
--   VoidLFG:CreateBackdrop  (backdrop helper)
--   VoidLFG:SetFont         (font helper)
--   VoidLFG:NewModule       (lightweight module registry — single module)
--   VoidLFG.media           (font/texture paths)
--
-- Module lifecycle is simplified: NewModule returns a table; init runs at
-- PLAYER_LOGIN. No multi-module orchestration since we only have one.
----------------------------------------------------------------------

local ADDON = "VoidLFG"
VoidLFG = {}

----------------------------------------------------------------------
-- Palette — mirrors VoidUI's standardized cyan palette
----------------------------------------------------------------------
VoidLFG.palette = {
    accent     = { 0x00 / 255, 0xC7 / 255, 0xFF / 255 },  -- #00C7FF cyan
    accentHex  = "00c7ff",
    text       = { 0xEB / 255, 0xEB / 255, 0xF2 / 255 },  -- #EBEBF2 blue-white
    textHex    = "ebebf2",
    textDim    = { 0x8C / 255, 0x8C / 255, 0x9E / 255 },  -- #8C8C9E purple-grey
    textDimHex = "8c8c9e",
    bg         = { 0.05, 0.05, 0.07, 0.95 },
    border     = { 0x00 / 255, 0xC7 / 255, 0xFF / 255, 0.7 },
}

----------------------------------------------------------------------
-- Media — fonts/textures
----------------------------------------------------------------------
VoidLFG.media = {
    font    = "Fonts\\FRIZQT__.TTF",
    texture = "Interface\\Buttons\\WHITE8X8",
}

----------------------------------------------------------------------
-- Helpers (VoidUI-compatible API)
----------------------------------------------------------------------
function VoidLFG:CreateBackdrop(frame, r, g, b, a, br, bg, bb, ba)
    if not frame.SetBackdrop then
        Mixin(frame, BackdropTemplateMixin)
        frame:HookScript("OnSizeChanged", frame.OnBackdropSizeChanged)
    end
    frame:SetBackdrop({
        bgFile   = self.media.texture,
        edgeFile = self.media.texture,
        edgeSize = VoidPX(),
    })
    frame:SetBackdropColor(r or 0.05, g or 0.05, b or 0.07, a or 0.95)
    frame:SetBackdropBorderColor(br or self.palette.border[1], bg or self.palette.border[2],
                                  bb or self.palette.border[3], ba or self.palette.border[4])
end

function VoidLFG:SetFont(fontString, size, flags)
    fontString:SetFont(self.media.font, size or 11, flags or "")
end

function VoidLFG:Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff00c7ff[VoidLFG]|r " .. tostring(msg))
end

-- CreateShadow — drop a soft drop-shadow behind a frame.
-- Compatible with VoidUI's helper so LFGPanel.lua works unchanged.
function VoidLFG:CreateShadow(frame, edgeSize)
    if frame._voidlfgShadow then return frame._voidlfgShadow end
    edgeSize = edgeSize or 6
    local shadow = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    shadow:SetFrameLevel(math.max(0, frame:GetFrameLevel() - 1))
    shadow:SetPoint("TOPLEFT",     frame, "TOPLEFT",     -edgeSize, edgeSize)
    shadow:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT",  edgeSize, -edgeSize)
    shadow:SetBackdrop({
        edgeFile = "Interface\\Buttons\\WHITE8X8",
        edgeSize = edgeSize,
    })
    shadow:SetBackdropBorderColor(0, 0, 0, 0.6)
    frame._voidlfgShadow = shadow
    return shadow
end

-- FormatNumber / FormatTime / CleanNumber — VoidUI-style helpers some
-- modules call. Provide simple implementations.
function VoidLFG:FormatNumber(n)
    n = tonumber(n) or 0
    if n >= 1e9 then return string.format("%.2fB", n / 1e9)
    elseif n >= 1e6 then return string.format("%.2fM", n / 1e6)
    elseif n >= 1e3 then return string.format("%.1fK", n / 1e3)
    else return tostring(math.floor(n)) end
end

function VoidLFG:FormatTime(seconds)
    seconds = tonumber(seconds) or 0
    if seconds < 0 then seconds = 0 end
    if seconds >= 3600 then
        return string.format("%dh%02dm", math.floor(seconds / 3600), math.floor((seconds % 3600) / 60))
    elseif seconds >= 60 then
        return string.format("%dm%02ds", math.floor(seconds / 60), math.floor(seconds % 60))
    else
        return string.format("%ds", math.floor(seconds))
    end
end

function VoidLFG.CleanNumber(v)
    if type(v) == "number" then return v end
    if v == nil then return 0 end
    -- 12.0 secret-value safe: try via pcall
    local ok, result = pcall(function() return v + 0 end)
    if ok and type(result) == "number" then return result end
    return 0
end

-- GetModuleConfig — VoidUI per-module config table backed by SavedVariables.
function VoidLFG:GetModuleConfig(moduleName)
    VoidLFGDB = VoidLFGDB or {}
    VoidLFGDB.modules = VoidLFGDB.modules or {}
    VoidLFGDB.modules[moduleName] = VoidLFGDB.modules[moduleName] or {}
    return VoidLFGDB.modules[moduleName]
end

----------------------------------------------------------------------
-- Diagnostic popup — uses Blizzard's purpose-built templates.
--   BasicFrameTemplateWithInset = frame + title bar + close button
--   InputScrollFrameTemplate    = ready-made scroll frame with EditBox
-- Same pattern PremadeGroupsFilter uses, known to work in 12.0.
----------------------------------------------------------------------
function VoidLFG:ShowTextPopup(title, text)
    local pf = _G.VoidLFG_TextPopup
    if not pf then
        pf = CreateFrame("Frame", "VoidLFG_TextPopup", UIParent, "BasicFrameTemplateWithInset")
        pf:SetSize(720, 520)
        pf:SetPoint("CENTER")
        pf:SetFrameStrata("DIALOG")
        pf:SetMovable(true)
        pf:EnableMouse(true)
        pf:RegisterForDrag("LeftButton")
        pf:SetScript("OnDragStart", pf.StartMoving)
        pf:SetScript("OnDragStop", pf.StopMovingOrSizing)
        pf:SetClampedToScreen(true)

        -- Title (TitleText is created by BasicFrameTemplateWithInset)
        if pf.TitleText then pf.TitleText:SetText("VoidLFG") end

        -- InputScrollFrameTemplate: a ScrollFrame with a built-in EditBox.
        -- The EditBox is accessible as scrollFrame.EditBox and is fully wired
        -- (multiline, scrollable, mouse-enabled).
        -- Use explicit-size ScrollFrame instead of TOPLEFT/BOTTOMRIGHT anchors,
        -- because InputScrollFrame_OnLoad reads the ScrollFrame width to size
        -- its EditBox. Anchored frames have GetWidth()==0 at create time.
        local sfW, sfH = 720 - 24, 520 - 44
        local sf = CreateFrame("ScrollFrame", "VoidLFG_TextPopupScroll", pf, "InputScrollFrameTemplate")
        sf:SetSize(sfW, sfH)
        sf:SetPoint("TOPLEFT", pf, "TOPLEFT", 12, -32)
        if InputScrollFrame_OnLoad then InputScrollFrame_OnLoad(sf) end
        sf.EditBox:SetWidth(sfW - 24)  -- minus scrollbar gutter
        sf.EditBox:SetMaxLetters(99999)
        sf.EditBox:SetFontObject(ChatFontNormal)
        sf.EditBox:SetTextColor(0.92, 0.92, 0.95, 1)
        sf.EditBox:SetAutoFocus(false)
        sf.EditBox:SetScript("OnEscapePressed", function() pf:Hide() end)
        sf.EditBox:SetScript("OnTextChanged", InputScrollFrame_OnTextChanged)
        if sf.CharCount then sf.CharCount:Hide() end  -- hide the char counter
        pf.editBox = sf.EditBox
        pf.scrollFrame = sf

        tinsert(UISpecialFrames, "VoidLFG_TextPopup")  -- Esc closes it
        _G.VoidLFG_TextPopup = pf
    end
    if pf.TitleText then pf.TitleText:SetText(title or "VoidLFG") end
    pf.editBox:SetText(text or "(empty)")
    pf:Show()
    pf.editBox:HighlightText()
end

----------------------------------------------------------------------
-- /lfg slash command — open panel, dump debug, etc.
----------------------------------------------------------------------
SLASH_VOIDLFG1 = "/lfg"
SLASH_VOIDLFG2 = "/voidlfg"
SlashCmdList["VOIDLFG"] = function(msg)
    dbg("slash: %s", tostring(msg))
    msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    local lfgMod = VoidLFG._modules["LFGPanel"]

    if msg == "" or msg == "show" then
        if lfgMod and lfgMod.Toggle then
            lfgMod:Toggle(1)
        else
            VoidLFG:Print("|cffff5050LFG module not loaded.|r")
        end
    elseif msg == "dump" then
        local text = (VoidLFGDB and VoidLFGDB.lastDebugDump)
            or "(no debug data captured — type /lfg debug then search)"
        VoidLFG:Print("---- Activity Debug ----")
        for line in tostring(text):gmatch("[^\n]+") do
            DEFAULT_CHAT_FRAME:AddMessage(line)
        end
        VoidLFG:Print("---- end ----")
    elseif msg == "debug" then
        VoidLFGDB.debugActivity = true
        VoidLFG:Print("Debug capture armed. Search the Premade Groups list, then |cffffd200/lfg dump|r to view.")
    elseif msg == "raid" or msg == "raids" then
        if lfgMod and lfgMod.Toggle then lfgMod:Toggle(1) end
    elseif msg == "pvp" then
        if lfgMod and lfgMod.Toggle then lfgMod:Toggle(2) end
    elseif msg == "mplus" or msg == "m+" then
        if lfgMod and lfgMod.Toggle then lfgMod:Toggle(3) end
    else
        VoidLFG:Print("Commands:")
        VoidLFG:Print("  |cffffd200/lfg|r — open panel")
        VoidLFG:Print("  |cffffd200/lfg debug|r — arm debug capture")
        VoidLFG:Print("  |cffffd200/lfg dump|r — show last captured debug")
        VoidLFG:Print("  |cffffd200/lfg test|r — verify popup works")
        VoidLFG:Print("  |cffffd200/lfg pvp|r / |cffffd200/lfg mplus|r — open specific tabs")
    end
end

----------------------------------------------------------------------
-- Module registry (single-module, lightweight)
-- Mimics VoidUI:NewModule API so LFGPanel.lua works unchanged.
----------------------------------------------------------------------
VoidLFG._modules = {}

function VoidLFG:NewModule(name)
    local m = { _name = name }
    self._modules[name] = m
    return m
end

----------------------------------------------------------------------
-- Init — runs all module Init() then Enable() at PLAYER_LOGIN
----------------------------------------------------------------------
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        VoidLFGDB = VoidLFGDB or {}
        VoidLFGCharDB = VoidLFGCharDB or {}
        for name, m in pairs(VoidLFG._modules) do
            if type(m.Init) == "function" then
                local ok, err = pcall(m.Init, m)
                if not ok then
                    VoidLFG:Print("|cffff5050Init failed for " .. name .. ":|r " .. tostring(err))
                end
            end
        end
        for name, m in pairs(VoidLFG._modules) do
            if type(m.Enable) == "function" then
                local ok, err = pcall(m.Enable, m)
                if not ok then
                    VoidLFG:Print("|cffff5050Enable failed for " .. name .. ":|r " .. tostring(err))
                end
            end
        end
    end
end)
