----------------------------------------------------------------------
-- VoidLFG Logger — thin wrapper around VoidLib.Logger.
--
-- The 190-line bespoke implementation that used to live here has been
-- extracted to wow-addons/VoidLib/Logger.lua and is now shared across
-- Void* addons. This file just instantiates a logger configured for
-- VoidLFG's SavedVariables and exposes it under the existing public
-- name (VoidLFG.Logger) so external call sites in Core.lua,
-- WatchProfiles.lua, WatchFinderPanel.lua continue working unchanged.
--
-- ## Dependencies: VoidLib   in VoidLFG.toc
----------------------------------------------------------------------

if not VoidLib or not VoidLib.Logger then
    error("VoidLFG: VoidLib not loaded. Check '## Dependencies: VoidLib' in VoidLFG.toc and that the VoidLib addon is installed.")
end

local mod = VoidLFG:NewModule("Logger")

local logger = VoidLib.Logger.New({
    svKey = "VoidLFGDB",
    label = "VoidLFG",
    captureEvents = {
        "ADDON_ACTION_FORBIDDEN",
        "ADDON_ACTION_BLOCKED",
        "LUA_WARNING",
        "PLAYER_REGEN_DISABLED",
        "PLAYER_REGEN_ENABLED",
    },
})

function mod:Init() end
function mod:Enable() end

-- Public surface — preserve VoidLFG.Logger:Log / :InstrumentFrame / :OnSlash.
VoidLFG.Logger = logger
