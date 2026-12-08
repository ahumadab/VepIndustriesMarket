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

---------------------------------------------------------------- state of the sources, for /vim status
-- { { name, state } } in order: state "present", "absent" or "unknown" (format non reconnu), and an optional note
function S.Status()
    return { { name = "Auctionator", state = auctionatorState() } }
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
        or tostring(r.source)
    if not r.time then return name end
    return name .. ", " .. S.Age(math.max(0, now - r.time))
end
