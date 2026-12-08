-- VepIndustriesMarket sources (#85): the market data of other addons, read only, one function per source, each
-- giving for an item a reading { price (nil: none listed), stock (nil: unknown), time (Unix seconds, nil: undated),
-- source, detail } or nil. VIM's own readings (full scan, Comparisons) are Market.LastReading's; it merges them with
-- these into the Prix du moment. Nothing read here is ever saved, put in a Comparison, sent to a player or to the
-- Sync script: those are the other addons' data. No UI, testable outside the game.
local GM = VepIndustriesMarket
local T = GM.Trend
GM.Sources = GM.Sources or {}
local S = GM.Sources

-- sources read at an exact time; the others are a day (Auctionator) or undated
S.EXACT = { scan = true, friend = true }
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

---------------------------------------------------------------- state of the sources, for /vim status
-- { { name, state, note } } in order: state "present", "absent" or "unknown" (format non reconnu), note optional
function S.Status()
    local _, tsm = tsmApi()
    return { { name = "Auctionator", state = auctionatorState() },
        { name = "TSM", state = tsm, note = tsm == "present" and "sans date de téléchargement" or nil } }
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
        or tostring(r.source)
    if not r.time then return name end
    return name .. ", " .. S.Age(math.max(0, now - r.time))
end
