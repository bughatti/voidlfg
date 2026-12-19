-- VoidLFG Forever: the dungeons and raids players name in LFG chat.
-- Only the chat SLANG lives here (what people type: "zf", "sm gy", "dme"). Names and level
-- ranges come from the game's own Group Finder activities at runtime (Board.lua matches
-- `match` against GetActivityInfoTable().fullName), so nothing here can go stale.
-- WoW Forever (TOC 16001), 2026-11-18.
local _, ns = ...
local F = {}
ns.F = F

-- key, short tag, kind, words that must all be in the activity's full name, aliases (lower case;
-- multi-word aliases are matched as consecutive words).
F.DUNGEONS = {
    { "rfc",    "RFC",    "dungeon", { "ragefire" },                    { "rfc", "ragefire" } },
    { "wc",     "WC",     "dungeon", { "wailing" },                     { "wc", "wailing", "wailing caverns" } },
    { "dm",     "DM",     "dungeon", { "deadmines" },                   { "dm", "deadmines", "deadmine", "vc", "vancleef" } },
    { "sfk",    "SFK",    "dungeon", { "shadowfang" },                  { "sfk", "shadowfang" } },
    { "bfd",    "BFD",    "dungeon", { "blackfathom" },                 { "bfd", "blackfathom" } },
    { "stocks", "Stocks", "dungeon", { "stockade" },                    { "stocks", "stockade", "stockades", "stock" } },
    { "gnomer", "Gnomer", "dungeon", { "gnomeregan" },                  { "gnomer", "gnomeregan", "gnomergan" } },
    { "rfk",    "RFK",    "dungeon", { "razorfen kraul" },              { "rfk", "kraul", "razorfen kraul" } },
    { "smgy",   "SM GY",  "dungeon", { "scarlet", "graveyard" },        { "smgy", "sm gy", "graveyard", "gy" } },
    { "smlib",  "SM Lib", "dungeon", { "scarlet", "library" },          { "smlib", "sm lib", "library", "lib" } },
    { "smarm",  "SM Arm", "dungeon", { "scarlet", "armory" },           { "smarm", "sm arm", "armory", "armoury", "arms", "arm" } },
    { "smcath", "SM Cath","dungeon", { "scarlet", "cathedral" },        { "smcath", "sm cath", "cathedral", "cath" } },
    { "sm",     "SM",     "dungeon", { "scarlet" },                     { "sm", "scarlet", "scarlet monastery" } },
    { "rfd",    "RFD",    "dungeon", { "razorfen downs" },              { "rfd", "downs", "razorfen downs" } },
    { "ulda",   "Ulda",   "dungeon", { "uldaman" },                     { "ulda", "uld", "uldaman", "uldy" } },
    { "zf",     "ZF",     "dungeon", { "zul'farrak" },                  { "zf", "zulfarrak", "zul farrak", "farrak" } },
    { "mara",   "Mara",   "dungeon", { "maraudon" },                    { "mara", "maraudon", "princess run" } },
    { "st",     "ST",     "dungeon", { "sunken" },                      { "st", "sunken", "sunken temple", "atal hakkar" } },
    { "brd",    "BRD",    "dungeon", { "blackrock depths" },            { "brd", "depths", "blackrock depths" } },
    { "lbrs",   "LBRS",   "dungeon", { "lower blackrock" },             { "lbrs", "lower blackrock" } },
    { "ubrs",   "UBRS",   "dungeon", { "upper blackrock" },             { "ubrs", "upper blackrock" } },
    { "dme",    "DM East","dungeon", { "dire maul", "east" },           { "dme", "dm east", "dm e", "dire maul east", "dmeast" } },
    { "dmw",    "DM West","dungeon", { "dire maul", "west" },           { "dmw", "dm west", "dm w", "dire maul west", "dmwest" } },
    { "dmn",    "DM North","dungeon",{ "dire maul", "north" },          { "dmn", "dm north", "dm n", "dire maul north", "dmnorth", "dmt", "tribute", "dm tribute" } },
    { "diremaul","Dire Maul","dungeon",{ "dire maul" },                 { "dire maul", "diremaul" } },
    -- the Group Finder's two gates (GroupFinderActivity 816 / 1603, read 12-19): main = the living side, service = the
    -- undead side. "Live" names the side, not the gate: live runs also go in by the service gate (the user, 12-19: "you
    -- can get to live from service and do 20 min willey runs"), so "strat live" is Stratholme, either gate.
    { "stratmain", "Strat Main", "dungeon", { "stratholme", "main" },   { "strat main", "strat main gate", "stratholme main", "stratholme main gate" } },
    { "stratud", "Strat Service", "dungeon", { "stratholme", "service" }, { "strat service", "strat service gate", "strat service entrance", "stratholme service", "stratholme service gate", "strat ud", "strath ud", "stratholme ud", "strat dead", "stratholme dead", "ud strat", "undead strat", "dead strat", "strat baron", "baron run" } },
    { "strat",  "Strat",  "dungeon", { "stratholme" },                  { "strat", "strath", "stratholme", "strat live", "strath live", "stratholme live", "live strat" } },
    { "scholo", "Scholo", "dungeon", { "scholomance" },                 { "scholo", "scholomance", "scholo" } },
    { "mc",     "MC",     "raid",    { "molten core" },                 { "mc", "molten core" } },
    { "ony",    "Ony",    "raid",    { "onyxia" },                      { "ony", "onyxia", "onyxia's lair" } },
    { "zg",     "ZG",     "raid",    { "zul'gurub" },                   { "zg", "zulgurub", "zul gurub" } },
    { "aq20",   "AQ20",   "raid",    { "ruins of ahn" },                { "aq20", "aq 20", "ruins of aq", "ruins" } },
    { "bwl",    "BWL",    "raid",    { "blackwing" },                   { "bwl", "blackwing", "blackwing lair" } },
    { "aq40",   "AQ40",   "raid",    { "temple of ahn" },               { "aq40", "aq 40" } },
    { "naxx",   "Naxx",   "raid",    { "naxxramas" },                   { "naxx", "naxxramas" } },
}

-- Words so short or common that they only count as a dungeon next to an LFG word
-- ("lf arm" yes, "my arm hurts" no). Everything else counts anywhere in an LFM/LFG post.
F.WEAK = { gy = true, lib = true, arm = true, arms = true, cath = true, st = true, uld = true,
           stock = true, ruins = true, depths = true, downs = true, vc = true, sunken = true }

F.BY_KEY = {}
F.ALIAS = {}      -- alias (string, may contain spaces) -> key
F.MAXWORDS = 1
for i, d in ipairs(F.DUNGEONS) do
    local e = { key = d[1], tag = d[2], kind = d[3], match = d[4], order = i }
    F.BY_KEY[e.key] = e
    for _, a in ipairs(d[5]) do
        if not F.ALIAS[a] then F.ALIAS[a] = e.key end
        local n = select(2, a:gsub(" ", "")) + 1
        if n > F.MAXWORDS then F.MAXWORDS = n end
    end
end

-- A specific wing beats its generic parent in the same post ("sm gy" -> SM GY, not SM too).
F.PARENT = { smgy = "sm", smlib = "sm", smarm = "sm", smcath = "sm", dme = "diremaul", dmw = "diremaul", dmn = "diremaul",
             stratmain = "strat", stratud = "strat" }

-- The other half of a list: "strat live/ud", "dm e/w/n", "strat undead". These words only count right after that
-- dungeon was named.
F.SIDE = {
    strat = { live = "strat", living = "strat", main = "stratmain", ud = "stratud", undead = "stratud",
              dead = "stratud", service = "stratud" },
    diremaul = { e = "dme", east = "dme", w = "dmw", west = "dmw", n = "dmn", north = "dmn", tribute = "dmn" },
}

F.ROLE_WORDS = {
    tank = "tank", tanks = "tank", mt = "tank", ot = "tank",
    heal = "heal", heals = "heal", healer = "heal", healers = "heal", healz = "heal", heala = "heal",
    dps = "dps", dd = "dps", damage = "dps", ranged = "dps", melee = "dps",
}
F.CLASS_WORDS = {
    warrior = "WARRIOR", warr = "WARRIOR", war = "WARRIOR", paladin = "PALADIN", pally = "PALADIN", pal = "PALADIN",
    hunter = "HUNTER", hunt = "HUNTER", rogue = "ROGUE", priest = "PRIEST", shaman = "SHAMAN", shammy = "SHAMAN",
    sham = "SHAMAN", mage = "MAGE", warlock = "WARLOCK", lock = "WARLOCK", druid = "DRUID", dudu = "DRUID",
}
-- A class asked for in an LFM implies a role when it's the usual one.
F.CLASS_ROLE = { PRIEST = "heal", WARLOCK = "dps", MAGE = "dps", ROGUE = "dps", HUNTER = "dps" }
