-- VepIndustriesMarket sources (#85): the market data of other addons, read only, one function per source, each
-- giving for an item a reading { price (nil: none listed), stock (nil: unknown), time (Unix seconds, nil: undated),
-- source, detail } or nil. VIM's own readings (full scan, Comparisons) are Market.LastReading's; it merges them with
-- these into the Prix du moment. Nothing read here is ever saved, put in a Comparison, sent to a player or to the
-- Sync script: those are the other addons' data. No UI, testable outside the game.
local GM = VepIndustriesMarket
local T = GM.Trend
GM.Sources = GM.Sources or {}
local S = GM.Sources

-- sources read at an exact time; the others are a day (Auctionator) or undated (TSM)
S.EXACT = { scan = true, friend = true, goonberg = true }
-- VIM's own: an Explication names any other source it read
S.VIM = { scan = true, friend = true }

---------------------------------------------------------------- Auctionator
-- Auctionator's state: "present", "absent", or "unknown" (loaded but not as this version reads it)
local function auctionatorState()
    if type(Auctionator) ~= "table" then return "absent" end
    local db = Auctionator.Database
    if type(db) ~= "table" or type(db.GetPriceHistory) ~= "function" or not T.Day0() then return "unknown" end
    return "present"
end

-- Latest day of item `id`'s Auctionator history up to the day of `now`: { time (start of that day), day, price,
-- stock, source = "auctionator" }; nil without one. Its price is the day's lowest, its stock the day's highest.
function S.Auctionator(id, now)
    local hist, today, day0 = T.History(id), T.Today(now), T.Day0()
    if not hist or not today then return nil end
    for i = #hist, 1, -1 do
        local e = hist[i]
        if e.day <= today and (e.price or e.stock) then
            return { time = day0 + e.day * 86400, day = e.day, price = e.price, stock = e.stock, source = "auctionator" }
        end
    end
end

---------------------------------------------------------------- TradeSkillMaster
-- TSM's AuctionDB values, downloaded by its desktop app, read through its public API as Goonberg Terminal does
-- (TSM_API.GetCustomPriceValue(source, "i:<itemID>"), TradeSkillMaster/App/API.lua). TSM rounds every value to a whole
-- number and answers nil for 0 (LibTSMTypes/Source/CustomString/Internal/Object.lua, Evaluate: floor(result + 0.5)).
-- Its sale rate and sold per day are stored x 1000 and divided back (LibTSMApp/Source/Config/AuctionDBConfig.lua,
-- RegisterNumberSource): asked x 1000, as TSM's own tooltip does (LibTSMApp/Source/Tooltip/Internal/AuctionDB.lua),
-- then divided here. DBMarket and DBMinBuyout are the realm's, the DBRegion* sources the whole region's (Forever-EU).
-- TSM_API does not tell when the app downloaded them: TSM's values are undated.
local TSM_PRICES = { market = "DBMarket", minBuyout = "DBMinBuyout", regionSaleAvg = "DBRegionSaleAvg" }
local TSM_NUMBERS = { regionSoldPerDay = "DBRegionSoldPerDay", regionSaleRate = "DBRegionSaleRate" }

-- TSM's API, or nil and its state ("absent", "unknown")
local function tsmApi()
    local api = TSM_API
    if type(api) ~= "table" then return nil, "absent" end
    if type(api.GetCustomPriceValue) ~= "function" then return nil, "unknown" end
    return api, "present"
end

local function tsmValue(api, expr, id)
    local ok, v = pcall(api.GetCustomPriceValue, expr, "i:" .. id)
    if ok and type(v) == "number" and v > 0 and v < math.huge then return v end
end

-- TSM's values for item `id`: { market, minBuyout, regionSaleAvg (copper, per unit), regionSoldPerDay (units sold per
-- day in the region), regionSaleRate (share of the region's auctions that sold, 0 to 1) }, each nil when TSM has none;
-- nil without TSM or without any value. Never saved nor shared.
function S.TSM(id)
    local api = tsmApi()
    if not api or not id then return nil end
    local t, any = {}, false
    for key, source in pairs(TSM_PRICES) do
        t[key] = tsmValue(api, source, id)
        any = any or t[key] ~= nil
    end
    for key, source in pairs(TSM_NUMBERS) do
        local v = tsmValue(api, source .. " * 1000", id)
        t[key] = v and v / 1000
        any = any or t[key] ~= nil
    end
    return any and t or nil
end

-- TSM's price of item `id` as a reading of the Prix du moment: the realm's minimum buyout, else its market value;
-- stock unknown, undated. nil without either.
function S.TSMReading(id)
    local t = S.TSM(id)
    local price = t and (t.minBuyout or t.market)
    if not price then return nil end
    return { price = price, source = "tsm", detail = t.minBuyout and "minBuyout" or "market" }
end

---------------------------------------------------------------- Goonberg Terminal
-- Goonberg Terminal's saved data (GoonbergTerminalDB, documented in GoonbergTerminal/History.lua): per market,
-- realms[<market>].items[itemID] = { min (lowest unit price of the latest scan that saw it listed), qty (units listed
-- then), seen (when), goneAt (the scan that found none since), shared (that scan was a guildmate's), mkt (its market
-- price), h (history, STRIDE numbers per scan: time, market price, quantity listed, est. sold) or hs (the same packed,
-- History.lua H.Pack) }. Read with rawget only: Goonberg unpacks hs through a metatable that writes into its table.
-- Anything of another type: that save is ignored (until the game loads another) and /vim status says "format non
-- reconnu".
local GOON_STRIDE, DAY = 4, 86400
local brokenSave -- the GoonbergTerminalDB found of another format
local function broken() brokenSave = GoonbergTerminalDB end

-- GoonbergTerminal/Markets.lua, M.RulesetFrom: "CAMWOW EU Realm 6 PvP" -> "PvP"; whole words only
local function rulesetFrom(text)
    local rp, pvp, normal
    for word in (text or ""):lower():gmatch("%a+") do
        if word == "hardcore" then return "Hardcore" end
        if word == "rppvp" or word == "rpvp" or word == "roleplayingpvp" or word == "roleplaypvp" then rp, pvp = true, true
        elseif word == "rp" or word == "roleplay" or word == "roleplaying" then rp = true
        elseif word == "pvp" then pvp = true
        elseif word == "normal" or word == "pve" then normal = true end
    end
    if rp then return pvp and "Roleplay PvP" or "Roleplay" end
    return pvp and "PvP" or (normal and "Normal" or nil)
end

-- the game's rules (Markets.lua fromRules), nil on a client without them
local function rulesetFromRules()
    local rules, active = Enum and Enum.GameRule, C_GameRules and C_GameRules.IsGameRuleActive
    if not active or not rules or rules.PvPRuleset == nil or rules.RPRuleset == nil then return nil end
    local okP, pvp = pcall(active, rules.PvPRuleset)
    local okR, rp = pcall(active, rules.RPRuleset)
    if not okP or not okR then return nil end
    if rules.HardcoreRuleset ~= nil then
        local ok, hardcore = pcall(active, rules.HardcoreRuleset)
        if ok and hardcore then return "Hardcore" end
    end
    if rp then return pvp and "Roleplay PvP" or "Roleplay" end
    return pvp and "PvP" or "Normal"
end

local REGIONS = { [1] = "US", [2] = "KR", [3] = "EU", [4] = "TW", [5] = "CN" }

-- Goonberg's key of the market of `faction` (Markets.lua M.Keys, M.Name, M.Ruleset; Core.lua FI:Me): "<region>
-- <ruleset> - <faction>" ("EU Normal - Horde"), the ruleset from the game's rules, else the realm's name, else the one
-- Goonberg saved for this character (rulesets["First Surname"], unless "mixed"); the realm's name when none.
function S.GoonbergKey(faction)
    local db = GoonbergTerminalDB
    local ruleset = rulesetFromRules() or rulesetFrom(GetRealmName and GetRealmName())
    if not ruleset and type(db) == "table" and type(db.rulesets) == "table" then
        local name, surname
        if UnitNameUnmodified then name, surname = UnitNameUnmodified("player") end
        name = name or (UnitName and UnitName("player"))
        local me = type(surname) == "string" and surname ~= "" and name .. " " .. surname or name
        local known = me and db.rulesets[me]
        if type(known) == "string" and known ~= "mixed" then ruleset = known end
    end
    local region = REGIONS[GetCurrentRegion and GetCurrentRegion() or 0]
    local name = ruleset and (region and region .. " " .. ruleset or ruleset)
    return (name or GetRealmName and GetRealmName() or "Unknown") .. " - " .. (faction or "Neutral")
end

-- Goonberg's state ("present", "absent", "unknown") and its market of `faction` (nil when it has none)
local function goonMarket(faction)
    local db = GoonbergTerminalDB
    if db == nil then return "absent" end
    if db == brokenSave then return "unknown" end
    if type(db) ~= "table" or type(rawget(db, "realms")) ~= "table" then broken() return "unknown" end
    local market = rawget(rawget(db, "realms"), S.GoonbergKey(faction))
    if market == nil then return "present" end
    if type(market) ~= "table" or type(rawget(market, "items")) ~= "table" then broken() return "unknown" end
    return "present", market
end

local function numberOrNil(v) return v == nil or type(v) == "number" end

-- Goonberg's saved item `id` of the market of `faction` (or of `market`, Goonberg's), nil without it; marks the
-- source broken on a field of an unexpected type
local function goonItem(id, faction, market)
    if not market then market = select(2, goonMarket(faction)) end
    local it = market and rawget(rawget(market, "items"), id)
    if it == nil then return nil end
    if type(it) ~= "table" or not (numberOrNil(rawget(it, "min")) and numberOrNil(rawget(it, "qty"))
            and numberOrNil(rawget(it, "seen")) and numberOrNil(rawget(it, "goneAt")) and numberOrNil(rawget(it, "mkt"))
            and (rawget(it, "shared") == nil or type(rawget(it, "shared")) == "boolean")
            and (rawget(it, "h") == nil or type(rawget(it, "h")) == "table")
            and (rawget(it, "hs") == nil or type(rawget(it, "hs")) == "string")) then
        broken()
        return nil
    end
    return it
end

-- History.lua H.Unpack: whole numbers in base 36 ("!" before one written in full, "-" before a negative one), every
-- STRIDE-th (the time) as the gap from the previous one
local function unpackHistory(str)
    local out, i, prev = {}, 0, nil
    for tok in str:gmatch("[^,]+") do
        i = i + 1
        local v
        if tok:sub(1, 1) == "!" then v = tonumber(tok:sub(2))
        elseif tok:sub(1, 1) == "-" then v = tonumber(tok:sub(2), 36) and -tonumber(tok:sub(2), 36)
        else v = tonumber(tok, 36) end
        if not v then return nil end
        if i % GOON_STRIDE == 1 then
            if prev then v = prev + v end
            prev = v
        end
        out[i] = v
    end
    return out
end

-- an item's history, a flat list of numbers (a copy when packed); nil, the source marked broken, when unreadable
local function goonHistory(it)
    local h = rawget(it, "h")
    if h == nil and rawget(it, "hs") ~= nil then h = unpackHistory(rawget(it, "hs")) or false end
    if h == nil then return {} end
    if h == false or #h % GOON_STRIDE ~= 0 then broken() return nil end
    for i = 1, #h do if type(rawget(h, i)) ~= "number" then broken() return nil end end
    return h
end

-- Goonberg's latest reading of item `id` on the market of `faction`: { time, price, stock, source = "goonberg",
-- detail = "guild" when a guildmate's scan }, nil without one. Listed: the lowest price (the market price when a
-- guildmate's scan gave none), the units, when; sold out since: no price, stock 0, when that was seen.
function S.Goonberg(id, faction)
    local it = goonItem(id, faction)
    if not it then return nil end
    local qty, seen, gone = rawget(it, "qty"), rawget(it, "seen"), rawget(it, "goneAt")
    local shared = rawget(it, "shared") and "guild" or nil
    if (qty or 0) > 0 and seen then
        local price = rawget(it, "min") or rawget(it, "mkt")
        return { time = seen, price = price, stock = qty, source = "goonberg", detail = shared }
    elseif seen or gone then
        return { time = math.max(seen or 0, gone or 0), stock = 0, source = "goonberg" }
    end
end

-- History.lua H.SoldAt: the units that left at point i, unless a scan within 3 h has (nearly) all of them back
local function soldAt(h, i)
    local s = h[i + 3]
    if s <= 0 then return 0 end
    local before, j = h[i + 2] + s, i + GOON_STRIDE
    while h[j] and h[j] - h[i] <= 3 * 3600 do
        if h[j + 2] >= before * 0.9 then return 0 end
        j = j + GOON_STRIDE
    end
    return s
end

-- Goonberg's estimated sales of item `id` on the market of `faction` at `now`, as its window shows them (History.lua
-- H.Stats): { soldPerDay, watched (seconds) }, the units sold over the last 7 days divided by the time watched between
-- scans at most 12 h apart; nil under 3 h watched or without the item.
function S.GoonbergSales(id, faction, now)
    local it = goonItem(id, faction)
    local h = it and goonHistory(it)
    if not h then return nil end
    now = now or time()
    local sold, watched = 0, 0
    for i = #h - GOON_STRIDE + 1, 1, -GOON_STRIDE do
        local t = h[i]
        if now - t > 7 * DAY then break end
        sold = sold + soldAt(h, i)
        if i > GOON_STRIDE and t - h[i - GOON_STRIDE] <= 12 * 3600 then watched = watched + t - h[i - GOON_STRIDE] end
    end
    if watched < 3 * 3600 then return nil end
    return { soldPerDay = sold / (watched / DAY), watched = watched }
end

-- Goonberg's state for /vim status, every item of the player's market checked, and a note
local function goonbergStatus(faction)
    local state, market = goonMarket(faction)
    if state ~= "present" then return state end
    if not market then return state, "aucun marché « " .. S.GoonbergKey(faction) .. " »" end
    for id in pairs(rawget(market, "items")) do
        local it = goonItem(id, faction, market)
        if not it or not goonHistory(it) then break end
    end
    if GoonbergTerminalDB == brokenSave then return "unknown" end
    return state
end

---------------------------------------------------------------- state of the sources, for /vim status
-- { { name, state, note } } in order: state "present", "absent" or "unknown" (format non reconnu), note optional
function S.Status()
    local _, tsm = tsmApi()
    local goon, note = goonbergStatus(UnitFactionGroup and UnitFactionGroup("player"))
    return { { name = "Auctionator", state = auctionatorState() },
        { name = "TSM", state = tsm, note = tsm == "present" and "sans date de téléchargement" or nil },
        { name = "Goonberg Terminal", state = goon, note = note } }
end

---------------------------------------------------------------- labels
-- 30 -> "à l'instant", 720 -> "il y a 12 min", 3 h -> "il y a 3 h", 2 days -> "il y a 2 j"
function S.Age(seconds)
    if seconds < 60 then return "à l'instant" end
    if seconds < 3600 then return string.format("il y a %d min", math.floor(seconds / 60)) end
    if seconds < 86400 then return string.format("il y a %d h", math.floor(seconds / 3600)) end
    return string.format("il y a %d j", math.floor(seconds / 86400))
end

-- where reading `r` comes from and how old it is at `now`, as the player reads it: "Scan complet, il y a 12 min",
-- "Comparaison de Bababor, il y a 1 h", "Auctionator, aujourd'hui"
function S.Label(r, now)
    if not r then return "aucune donnée" end
    now = now or time()
    if r.source == "auctionator" then
        local ago = (T.Today(now) or r.day) - r.day
        return "Auctionator, " .. (ago == 0 and "aujourd'hui" or ago == 1 and "hier" or ("il y a " .. ago .. " j"))
    end
    local name = r.source == "scan" and "Scan complet" or r.source == "friend" and ("Comparaison de " .. tostring(r.detail))
        or r.source == "tsm" and (r.detail == "market" and "TSM, valeur de marché" or "TSM, prix minimum")
        or r.source == "goonberg" and (r.detail == "guild" and "Goonberg, guilde" or "Goonberg")
        or tostring(r.source)
    if not r.time then return name end
    return name .. ", " .. S.Age(math.max(0, now - r.time))
end
