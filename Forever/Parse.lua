-- VoidLFG Forever: read an LFG chat post.
--   ns.F.Parse(text) -> nil (not an LFG post) or
--   { kind = "LFM" | "LFG", dungeons = { key, ... }, roles = { tank=true, heal=true, dps=true },
--     classes = { MAGE=true, ... }, need = n (players wanted, if said) }
-- "LFM" = a group wants players, "LFG" = a player wants a group. Pure Lua (no WoW API), so
-- tools/cmd/vlfg-test runs it offline over real-looking posts.
local _, ns = ...
local F = ns.F

-- strip colour codes and links, keep a link's visible text
local function clean(s)
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    s = s:gsub("|H.-|h%[?(.-)%]?|h", "%1")
    s = s:gsub("|T.-|t", " "):gsub("|A.-|a", " ")
    s = s:lower()
    -- "dm w/ healer" is "with", not Dire Maul West ("e/w/n" and "e/ w/ n" stay)
    s = (" " .. s):gsub("(%s)w/%s*(%w+)", function(sp, word)
        if word ~= "n" and word ~= "e" and word ~= "north" and word ~= "east" then return sp .. "with " .. word end
    end)
    s = s:gsub("'", "")                         -- zul'farrak -> zulfarrak
    s = s:gsub("[^%w%+]+", " ")
    return s
end

-- selling, services, summons: not a group, unless the post says LFM outright
local SKIP = { wts = true, wtb = true, wtt = true, lfw = true, selling = true, sell = true, buying = true,
               enchanter = true, enchants = true, customers = true, cheap = true,
               boost = true, boosting = true, boosts = true, summon = true, summons = true, port = true, portal = true,
               portals = true, gdkp = true }
-- guild ads are never an LFG post
local RECRUIT = { recruit = true, recruiting = true, recruits = true, recruitment = true }
local NUMWORD = { one = 1, two = 2, three = 3, four = 4, a = 1, an = 1 }

function F.Parse(text)
    if type(text) ~= "string" or text == "" then return nil end
    local s = clean(text)
    local w = {}
    for t in s:gmatch("%S+") do w[#w + 1] = t end
    if #w == 0 then return nil end

    local kind, need, skip, saidLFG, saidLFM, recruit
    local roles, classes, found, seen = {}, {}, {}, {}
    local lfAt = {}   -- word positions right after an LFG word, where weak aliases count
    local listAt = {} -- positions right after a dungeon ("armory or lib"), where they count too
    local lastKey     -- the dungeon named last, a repeat included
    local LISTWORD = { ["or"] = true, ["and"] = true, ["then"] = true, ["+"] = true }

    local i = 1
    while i <= #w do
        local t = w[i]
        local nxt = w[i + 1]
        if SKIP[t] then skip = true end
        if RECRUIT[t] then recruit = true end
        local n = t:match("^lf(%d)m$")
        if t == "lfm" or n then
            kind = "LFM"; saidLFM = true; need = need or tonumber(n); lfAt[i + 1] = true
        elseif t == "lfg" or t == "lf2g" then
            kind = kind or "LFG"; saidLFG = true; lfAt[i + 1] = true
        elseif t == "lf" or (t == "looking" and nxt == "for") then
            local j = (t == "looking") and i + 2 or i + 1
            local a = w[j]
            if a == "more" or (a and a:match("^%d$") and w[j + 1] == "more") then
                kind = "LFM"; need = need or tonumber(a)
            elseif a == "group" or a == "grp" or a == "party" or (a == "a" and (w[j + 1] == "group" or w[j + 1] == "grp")) then
                kind = kind or "LFG"
            elseif a and (F.ROLE_WORDS[a] or F.CLASS_WORDS[a] or (a:match("^%d$") and (F.ROLE_WORDS[w[j + 1] or ""] or F.CLASS_WORDS[w[j + 1] or ""]))) then
                kind = "LFM"
            else
                kind = kind or "LFG"   -- "lf zf" = a player looking for a ZF group
            end
            lfAt[j] = true
            if t == "looking" then i = i + 1 end
        elseif t == "need" or t == "needs" or t == "needing" then
            -- "need heals", "need a tank", "need 2 more", "need all": a group. "need a new weapon": not.
            local a, b = w[i + 1], w[i + 2]
            local count = a and (tonumber(a:match("^%d$") or "") or NUMWORD[a])
            local after = a
            if count then after = b end
            if after and (F.ROLE_WORDS[after] or F.CLASS_WORDS[after] or after == "more" or (not count and after == "all")) then
                if not saidLFG then kind = "LFM" end   -- "lf zf need heals" is a group
                need = need or ((a ~= "a" and a ~= "an") and count or nil)
            end
        elseif (t:match("^%d$") or NUMWORD[t]) and nxt == "more" then
            kind = kind or "LFM"; need = need or tonumber(t) or NUMWORD[t]
        end

        if F.ROLE_WORDS[t] then roles[F.ROLE_WORDS[t]] = true end
        if F.CLASS_WORDS[t] then
            local c = F.CLASS_WORDS[t]
            classes[c] = true
            if F.CLASS_ROLE[c] then roles[F.CLASS_ROLE[c]] = true end
        end
        if t == "all" and (w[i - 1] == "need" or w[i - 1] == "lf") then
            roles.tank, roles.heal, roles.dps = true, true, true
        end

        -- the other half of a list ("strat live/ud", "dm e/w"): right after that dungeon only. "strat undead
        -- priest" is what the player is, not the side.
        local last = listAt[i] and lastKey
        local side = last and F.SIDE[F.PARENT[last] or last]
        local sk = side and side[t]
        if sk and not (t == "undead" and F.CLASS_WORDS[nxt or ""]) then
            if not seen[sk] then seen[sk] = true; found[#found + 1] = sk end
            lastKey = sk
            listAt[i + 1] = true
            if LISTWORD[nxt or ""] then listAt[i + 2] = true end
        end

        -- dungeon aliases: the longest phrase starting here wins
        for len = math.min(F.MAXWORDS, #w - i + 1), 1, -1 do
            local phrase = table.concat(w, " ", i, i + len - 1)
            local key = F.ALIAS[phrase]
            if key and (len > 1 or not F.WEAK[phrase] or lfAt[i] or lfAt[i - 1] or listAt[i]) then
                if not seen[key] then seen[key] = true; found[#found + 1] = key end
                lastKey = key
                listAt[i + len] = true
                if LISTWORD[w[i + len] or ""] then listAt[i + len + 1] = true end
                i = i + len - 1
                break
            end
        end
        i = i + 1
    end

    if not kind then return nil end
    if recruit then return nil end
    if skip and not saidLFM then return nil end

    -- "dm" followed by a Dire Maul wing already became that wing; "dm" alone stays Deadmines.
    -- A wing in the post drops its generic parent ("sm gy" is not also "SM").
    -- "strat live/ud" without a gate: the live half can go in by either one, so no gate is picked
    if seen.stratud then
        local said = {}
        -- ("main tank" names a role, not the gate)
        for j, t in ipairs(w) do if not (t == "main" and F.ROLE_WORDS[w[j + 1] or ""]) then said[t] = true end end
        if (said.live or said.living) and not (said.main or said.service) then
            for j = #found, 1, -1 do
                if found[j] == "strat" then table.remove(found, j) elseif found[j] == "stratud" then found[j] = "strat" end
            end
        end
    end
    local out = {}
    local wing = {}
    for _, k in ipairs(found) do if F.PARENT[k] then wing[F.PARENT[k]] = true end end
    for _, k in ipairs(found) do if not wing[k] then out[#out + 1] = k end end

    -- "LFG" posts that name roles they PLAY ("lfg zf, 34 priest heal") are still LFG; roles there
    -- mean what the poster can do. An LFM with no roles named wants anyone.
    return { kind = kind, dungeons = out, roles = roles, classes = classes, need = need }
end
