-- VoidSpy hook: enable with /vspy enable VoidLFG  (no-op if VoidSpy missing/disabled)
local function dbg(fmt, ...) if VoidSpy and VoidSpy.Log then VoidSpy:Log("VoidLFG", fmt, ...) end end

----------------------------------------------------------------------
-- VoidLFG Core — minimal entry point.
--
-- HISTORY: this file used to be a 3400-line full LFG panel replacement
-- (Dungeons/Raids/PvP/M+ tabs, sidebar, custom search UI, the works).
-- After a day of fighting Blizzard's UI taint + async data issues, we
-- pivoted: Blizzard's native LFG panel works fine; our value-add is
-- the Watch Finder scanner + popup pipeline.
--
-- This file now does ONLY:
--   1. Register /vlfg slash command (and route sub-commands)
--   2. Inject a "Watch" button into Blizzard's Premade Groups search
--      panel, click → opens the standalone Watch Finder window
--
-- All actual functionality lives in:
--   - WatchProfiles.lua  (secure scan button, hook on C_LFGList.Search,
--                         dispatcher, popup pipeline, keybind)
--   - WatchFinderPanel.lua  (setup UI, opens as standalone window)
--   - Logger.lua  (SavedVariables event capture for diagnosis)
----------------------------------------------------------------------

local mod = VoidLFG:NewModule("Entry")
local P = VoidLFG.palette

----------------------------------------------------------------------
-- Blizzard LFG Watch button injection
----------------------------------------------------------------------
local _watchBtnInstalled = false

local function _installWatchBtn()
    if _watchBtnInstalled then return true end
    local sp = LFGListFrame and LFGListFrame.SearchPanel
    if not sp then return false end

    local btn = CreateFrame("Button", "VoidLFGWatchButton", sp, "UIPanelButtonTemplate")
    btn:SetSize(80, 22)
    btn:SetText("|cff00c7ffWatch|r")
    btn:SetFrameLevel((sp:GetFrameLevel() or 1) + 5)

    -- Stack the Watch button ABOVE Blizzard's Filter button so it doesn't sit on top of it
    -- (anchoring to SearchBox RIGHT dropped it right over the Filter control). Fall back to
    -- above the SearchBox, then the back button, then an absolute spot.
    if sp.FilterButton then
        btn:SetPoint("BOTTOMRIGHT", sp.FilterButton, "TOPRIGHT", 0, 4)
    elseif sp.SearchBox then
        btn:SetPoint("BOTTOM", sp.SearchBox, "TOP", 0, 4)
    elseif sp.BackButton then
        btn:SetPoint("LEFT", sp.BackButton, "RIGHT", 8, 0)
    else
        btn:SetPoint("TOPLEFT", sp, "TOPLEFT", 100, -12)
    end

    btn:SetScript("OnClick", function()
        if VoidLFG.WatchFinderPanel and VoidLFG.WatchFinderPanel.OpenStandalone then
            VoidLFG.WatchFinderPanel:OpenStandalone()
        else
            print("|cffff5050VoidLFG:|r WatchFinder not loaded yet.")
        end
    end)
    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("|cff00c7ffVoidLFG Watch Finder|r", 1, 1, 1)
        GameTooltip:AddLine("Set up a background scan profile. While playing,", 0.8, 0.8, 0.8, true)
        GameTooltip:AddLine("tap your bound key to query for matching groups", 0.8, 0.8, 0.8, true)
        GameTooltip:AddLine("\226\128\148 popups appear when a match arrives.", 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    _watchBtnInstalled = true
    return true
end

function VoidLFG_InstallWatchButton()
    -- Force-load Blizzard's LFG addon so SearchPanel exists.
    pcall(function()
        if C_AddOns and C_AddOns.LoadAddOn then C_AddOns.LoadAddOn("Blizzard_LookingForGroupUI")
        elseif LoadAddOn then LoadAddOn("Blizzard_LookingForGroupUI") end
    end)

    if _installWatchBtn() then return end

    -- Hook the SearchPanel's natural lifecycle — install on first render.
    if LFGListSearchPanel_UpdateResultList then
        hooksecurefunc("LFGListSearchPanel_UpdateResultList", function()
            _installWatchBtn()
        end)
    end

    -- Belt + suspenders: also try on every ADDON_LOADED and PEW.
    local f = CreateFrame("Frame")
    f:RegisterEvent("ADDON_LOADED")
    f:RegisterEvent("PLAYER_ENTERING_WORLD")
    f:SetScript("OnEvent", function(self)
        if _installWatchBtn() then self:UnregisterAllEvents() end
    end)
end

----------------------------------------------------------------------
-- /vlfg slash command
----------------------------------------------------------------------
local function RegisterSlash()
    SLASH_VLFG1 = "/vlfg"
    SLASH_VLFG2 = "/voidlfg"
    SlashCmdList["VLFG"] = function(msg)
        local args = strtrim(msg or "")
        local lower = args:lower()

        if args == "" then
            -- Default: open the standalone Watch Finder window
            if VoidLFG.WatchFinderPanel and VoidLFG.WatchFinderPanel.OpenStandalone then
                VoidLFG.WatchFinderPanel:OpenStandalone()
            else
                print("|cffff5050VoidLFG:|r WatchFinder not loaded.")
            end
            return
        end

        if lower == "button" or lower == "install" then
            _watchBtnInstalled = false  -- allow re-install
            VoidLFG_InstallWatchButton()
            return
        end

        if lower:match("^watch") then
            local sub = args:match("^%S+%s*(.*)") or ""
            if VoidLFG.WatchProfiles and VoidLFG.WatchProfiles.OnSlash then
                VoidLFG.WatchProfiles:OnSlash(sub)
            end
            return
        end

        if lower:match("^log") then
            local sub = args:match("^%S+%s*(.*)") or ""
            if VoidLFG.Logger and VoidLFG.Logger.OnSlash then
                VoidLFG.Logger:OnSlash(sub)
            end
            return
        end

        -- Help
        print("|cff00c7ffVoidLFG commands:|r")
        print("  /vlfg               \226\128\148 open Watch Finder window")
        print("  /vlfg button        \226\128\148 (re)install the Watch button in Blizzard LFG")
        print("  /vlfg watch         \226\128\148 list watches / scan key")
        print("  /vlfg watch bind X  \226\128\148 bind scan key")
        print("  /vlfg log tail 30   \226\128\148 last 30 log entries (diagnostics)")
    end
end

----------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------
function mod:Init() end

function mod:Enable()
    RegisterSlash()
    VoidLFG_InstallWatchButton()
end
