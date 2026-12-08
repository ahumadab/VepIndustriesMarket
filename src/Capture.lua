-- VepIndustriesMarket capture: turns each replicate full scan, whichever addon asked the game for it (Auctionator,
-- Goonberg Terminal...), into tiers and hands it to Market.Ingest.
-- Forever = WOW_PROJECT_CAMELOT, treated as mainline by Auctionator (Source_ModernAH, replicate API).
local ADDON = ...
local GM = VepIndustriesMarket
local M = GM.Market

function GM.Say(s) print("|cff33ff99VepIndustries Market|r " .. s) end
local function logErr(where, e)
    VepIndustriesMarketDB.errors = VepIndustriesMarketDB.errors or {}
    table.insert(VepIndustriesMarketDB.errors, date("%H:%M:%S") .. " " .. where .. ": " .. tostring(e))
    GM.Say("|cffff5555erreur|r " .. where .. ": " .. tostring(e))
end

-- A full scan as the game hands it to whoever asked (C_AuctionHouse.ReplicateItems, by any addon): auction i (0-based)
-- is C_AuctionHouse.GetReplicateItemInfo(i), where [3] = lot size, [10] = buyout of the whole lot, [17] = itemID,
-- [18] = hasAllInfo. Bid-only auctions (no buyout) are skipped.
-- timeLeft is kept as the API gives it: 1 (Short) to 4 (Very long) on Forever over the real scan of 2026-11-21.
-- A tier is split by time left, so that estimated sales can tell its Short auctions apart.
-- The scan read so far: tiers by item, and sums telling the same list read twice from another one.
local function newScan() return { items = {}, byKey = {}, auctions = 0, buyouts = 0, mix = 0 } end
local function add(scan, info, timeLeft)
    timeLeft = timeLeft or 0
    local id, size, buyout = info[17], info[3], info[10]
    if not (id and size and size > 0 and buyout and buyout > 0) then return end
    local price = math.floor(buyout / size + 0.5)
    local key = id .. ":" .. price .. ":" .. size .. ":" .. timeLeft
    local t = scan.byKey[key]
    if not t then
        t = { price = price, size = size, count = 0, timeLeft = timeLeft }
        scan.byKey[key] = t
        scan.items[id] = scan.items[id] or {}
        table.insert(scan.items[id], t)
    end
    t.count = t.count + 1
    scan.auctions = scan.auctions + 1
    scan.buyouts = scan.buyouts + buyout
    scan.mix = scan.mix + id * (timeLeft + 1) + size
end
-- the same list read twice gives the same signature, whatever the order its auctions were read in
local function signature(scan) return string.format("%d:%.0f:%.0f", scan.auctions, scan.buyouts, scan.mix) end

-- Reads the client's replicate list into a scan, over game frames (pauses every BATCH auctions, see GM.Run).
-- As Auctionator does (Source_ModernAH/FullScan/Mixins/Frame.lua, ProcessBatch): an auction of an item that does not
-- exist (a Blizzard glitch) is skipped, and one whose item the client has not loaded yet (hasAllInfo false) has its
-- item asked for (C_Item.RequestLoadItemDataByID) and is read again on the next frames, until every auction is in
-- or WAIT seconds after the first pass (Auctionator's fallback). One still loading then is read as it is, as Goonberg
-- Terminal reads every auction without waiting (Scanner.lua, readReplicate).
local BATCH, WAIT = 2000, 2
local function readReplicate()
    local AH = C_AuctionHouse
    local n = AH.GetNumReplicateItems() or 0
    local scan, pending = newScan(), {}
    local exists = C_Item and C_Item.DoesItemExistByID
    local load = C_Item and C_Item.RequestLoadItemDataByID
    -- true once auction i is read (or skipped), else false and its itemID; `last`: read it even if still loading
    local function read(i, last)
        local info = { AH.GetReplicateItemInfo(i) }
        local id = info[17]
        if not id or (exists and not exists(id)) then return true end
        if not info[18] and not last then return false, id end
        add(scan, info, AH.GetReplicateItemTimeLeft(i))
        return true
    end
    for i = 0, n - 1 do
        local done, id = read(i)
        if not done then
            pending[#pending + 1] = i
            if load then load(id) end
        end
        if (i + 1) % BATCH == 0 then coroutine.yield() end
    end
    local deadline = GetTime() + WAIT
    while pending[1] do
        coroutine.yield()
        local last, still = GetTime() >= deadline, {}
        for k, i in ipairs(pending) do
            if not read(i, last) then still[#still + 1] = i end
            if k % BATCH == 0 then coroutine.yield() end
        end
        pending = still
    end
    return scan, n
end

-- told once a session when the auction house stayed open without any full scan (see AUCTION_HOUSE_CLOSED)
local SETUP = "aucun Scan complet reçu à cet hôtel des ventes : les Ventes estimées en demandent un. Active le scan "
    .. "automatique d'un addon qui en fait, par exemple Goonberg Terminal ou Auctionator (« Run autoscan when Auction "
    .. "House is opened » et, dans Advanced, « Use alternate slower scan mode by default »)."

-- A full scan (~300k auctions) freezes the game for seconds in one go, merging a received Comparison for a fraction
-- of one: each job runs in a coroutine resumed once per frame (conversion and Market yield every few thousand
-- auctions or hundred items), one job after the other, so that no two change the save at once.
local jobs = {}
local function step()
    local job = jobs[1]
    local ok, e = coroutine.resume(job.co)
    if ok and coroutine.status(job.co) ~= "dead" then return C_Timer.After(0, step) end
    if not ok then logErr(job.where, e) end
    table.remove(jobs, 1)
    if jobs[1] then C_Timer.After(0, step) end
end
-- runs fn() after the jobs queued before it, errors logged under `where`
function GM.Run(where, fn)
    jobs[#jobs + 1] = { where = where, co = coroutine.create(fn) }
    if #jobs == 1 then step() end
end

-- "25 min", "3 h 05"
local function duration(s)
    local m = math.floor(s / 60 + 0.5)
    return m < 120 and string.format("%d min", m) or string.format("%d h %02d", math.floor(m / 60), m % 60)
end

local NOT_COMPARED = {
    first = function() return "premier scan, rien à comparer" end,
    otherHouse = function() return "autre hôtel des ventes que le précédent, ventes non mesurées" end,
    tooSoon = function() return "moins de 10 min après le précédent, ventes non mesurées" end,
    same = function() return "identique au précédent, ventes non mesurées" end,
    tooLate = function(s) return duration(s) .. " après le précédent (2 h au plus), ventes non mesurées" end,
}

-- one line after a full scan: what it gave, and when the next one would be compared
local function outcome(compared, reason, seconds)
    local what = compared and "ventes mesurées sur " .. duration(seconds) or NOT_COMPARED[reason](seconds)
    local from, to = M.NextScan()
    local when = from <= time() and string.format("Prochain scan utile avant %s.", date("%H:%M", to))
        or string.format("Prochain scan utile entre %s et %s.", date("%H:%M", from), date("%H:%M", to))
    return string.format("Scan complet enregistré : %d objets, %s. %s", M.Status().items, what, when)
end

-- Records the client's replicate list as a full scan, whichever addon asked for it. The game signals a list more
-- than once (repeated REPLICATE_ITEM_LIST_UPDATE, Goonberg Terminal: "these events are just the tail of it"): one
-- already being read, or read again with the same signature, is let go silently. `manual` (/vim relire) records the
-- same list again and says why it does nothing.
local lastScan -- signature of the last list recorded this session (the client's list is lost at each /reload)
local function record(manual)
    for _, job in ipairs(jobs) do
        if job.where == "scan" then
            return manual and GM.Say("un Scan complet est déjà en cours d'enregistrement.")
        end
    end
    GM.Run("scan", function()
        local scan, n = readReplicate()
        local sig = signature(scan)
        if sig == lastScan and not manual then return end
        lastScan = sig
        GM.Say(string.format("enregistrement du Scan complet en cours (%d enchères)…", n))
        local compared, reason, seconds = M.Ingest(scan.items, time(), GetRealmName(),
            UnitFactionGroup("player"), UnitName("player"))
        if compared == nil then return GM.Say("Scan complet vide : ignoré.") end
        GM.Say(outcome(compared, reason, seconds))
        GM.Alerts.Check(time())
        if compared then GM.Exchange.Announce() end
    end)
end

-- Dev: ingest again the last full scan the client keeps in memory, the server allowing one every 15 minutes
function GM.Reread()
    local AH = C_AuctionHouse
    local n = AH and AH.GetNumReplicateItems and AH.GetNumReplicateItems() or 0
    if n < 1 then
        return GM.Say("aucun Scan complet en mémoire (il est perdu à chaque /reload) : ouvre l'hôtel des ventes et "
            .. "attends le scan d'un addon (Goonberg Terminal, Auctionator...).")
    end
    record(true)
end

-- The Sync script's data file lives in an addon of its own, loaded on demand: the game reads its file when it loads,
-- so loading it when the auction house first opens catches a file written after the game started (#19).
local DATA_ADDON = ADDON .. "_Data"

-- The auction house's visit: opened at `opened`, a replicate list signalled since (`scanned`); SETUP told once a
-- session when one stayed open NO_SCAN seconds without any, although the server allowed one (M.NextScan).
local NO_SCAN = 120
local opened, scanned, dataLoaded, warned

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("AUCTION_HOUSE_SHOW")
f:RegisterEvent("AUCTION_HOUSE_CLOSED")
f:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
f:SetScript("OnEvent", function(_, event, arg)
    if event == "REPLICATE_ITEM_LIST_UPDATE" then
        -- an empty list is the auction house still getting ready (Goonberg Terminal): wait for the next update
        local AH = C_AuctionHouse
        if (AH.GetNumReplicateItems() or 0) == 0 then return end
        scanned = true
        record(false)
    elseif event == "AUCTION_HOUSE_SHOW" then
        opened, scanned = time(), false
        if dataLoaded then return end
        dataLoaded = true -- once a session: the game loads an addon once
        C_AddOns.LoadAddOn(DATA_ADDON) -- false when missing (no Sync script): nothing to do
        local file, items = VepIndustriesMarketData, 0
        for _ in pairs(file and file.daily or {}) do items = items + 1 end
        -- the file loaded, if any, for npm run report
        VepIndustriesMarketDB.dataFile = file and { generated = file.generated, items = items } or nil
        -- kept across sessions: until the auction house opens, the in-game exchange's data file time (Exchange.lua)
        VepIndustriesMarketDB.dataGenerated = file and file.generated or VepIndustriesMarketDB.dataGenerated
        local days = M.StaleDays()
        if days then
            GM.Say(string.format("les données partagées n'ont pas été renouvelées depuis %d jours : réinstalle le "
                .. "Script de synchro (double-clic sur installer.cmd, dans le dossier Interface\\AddOns\\%s).", days, ADDON))
        end
    elseif event == "AUCTION_HOUSE_CLOSED" then
        local from = M.NextScan()
        if opened and not scanned and not warned and time() - opened >= NO_SCAN and (not from or from <= opened) then
            warned = true
            GM.Say(SETUP)
        end
        opened = nil
    elseif event == "ADDON_LOADED" and arg == ADDON then
        VepIndustriesMarketDB = VepIndustriesMarketDB or {}
        VepIndustriesMarketDB.errors = {}
        VepIndustriesMarketDB.dataFile = nil -- this session's, set when the auction house opens
        VepIndustriesMarketDB.snaps = nil -- raw probe snapshots of 0.1.0 (~14 MB each)
        GM.Alerts.Seed() -- the Alertes given at the first load (#74), once
    elseif event == "PLAYER_LOGIN" and not Auctionator then
        GM.Say("Auctionator absent : pas de Tendance (elle lit son historique des prix).")
    end
end)
