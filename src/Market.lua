-- VepIndustriesMarket market: the single entry point the UI reads. No UI, testable outside the game.
-- Saved in VepIndustriesMarketDB: fullScan = { time, items = { [itemID] = tiers string } } (latest full scan only)
-- daily = { [itemID] = { [Auctionator day] = "price stock scans[ estimatedSales seconds]" } } (daily summary, its estimated
-- sales merged by Tranche from the Comparisons) and comparisons = { { author, realm, faction, start, finish, items =
-- "itemID sold stock price,..." }, ... } (the latest, ours and those received in game, see addComparison and
-- tests/merge-cases.json), seen = { [M.Id] = finish } (every Comparison kept in the last KEEP_COMPARISONS, even one the
-- cap dropped since: not taken again from a friend), author = their author for the whole account.
-- scripts/saved.mjs (npm run report, npm run fixture) parses these formats from the save: change it with them.
local GM = VepIndustriesMarket
local T = GM.Trend
GM.Market = GM.Market or {}
local M = GM.Market

M.WINDOW = T.WINDOW
-- verdict from reliable estimated sales, by the days the current stock lasts at that pace: demand below DEMAND_DAYS,
-- saturated above SATURATED_DAYS (stock left without any sale included), stable between.
-- ponytail: provisional, picked on one evening of scans (2026-11-21); calibrate with Boris on 3 days of scans (#7)
M.DEMAND_DAYS, M.SATURATED_DAYS = 2, 7
-- compared time over the window below which estimated sales are scarce: too little to tell, even "0 sold"
M.MIN_SALES_SECONDS = 3600
-- daily summary kept, the span of the /vim window: ~170 KB per day of scans, ~55 KB more with estimated sales,
-- ~5.6 MB in all after 21 days (accepted)
local KEEP_DAYS = 21
-- Comparisons kept a day at most, the MAX_COMPARISONS latest only, those the data file counts dropped first, then
-- other players' (their author keeps them too)
-- ponytail: count cap for the size of the save, drops uncounted ones past 6 h of scans without a Sync script
M.MAX_COMPARISONS = 24
local KEEP_COMPARISONS = 86400
-- Tranche: a fixed half hour of the day, unit of the merge of Comparisons
local TRANCHE = 1800
-- days a data file may lag behind the stored full scan before the Sync script counts as stopped
M.STALE_DAYS = 3

-- The Sync script's data file (VepIndustriesMarket_Data, loaded on demand when the auction house opens), nil before:
-- VepIndustriesMarketData = { generated (Unix seconds), daily (the server's merge of every author, laid out as ours,
-- its price, stock and third number from Comparisons only), counted = { [author] = { [start] = true } }, the
-- Comparisons that summary counts }. Written by vepindustries-api: packages/contract/src/market.ts.
local function counted(c)
    local f = VepIndustriesMarketData
    return f and f.counted and f.counted[c.author] and f.counted[c.author][c.start]
end

-- a Comparison's identity, its author and start: "author start"
function M.Id(c) return c.author .. " " .. string.format("%d", c.start) end

-- A tier (one per price, lot size and time left) is one token "<timeLeft><price>[.<size>][*<count>]", numbers in
-- base 36, size and count omitted when 1, price as the gap from the previous tier of the item (sorted by price),
-- price and size both omitted when equal to the previous tier's: the real full scan (136 222 tiers) takes
-- ~0.95 MB with its daily summary, ~1.6 MB in plain decimal.
local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
local function b36(n)
    local s = ""
    repeat
        local d = n % 36
        s = DIGITS:sub(d + 1, d + 1) .. s
        n = (n - d) / 36
    until n == 0
    return s
end

local function encode(t, prev)
    local same = prev and prev.price == t.price and prev.size == t.size
    return t.timeLeft .. (same and "" or b36(t.price - (prev and prev.price or 0))
            .. (t.size > 1 and "." .. b36(t.size) or ""))
        .. (t.count > 1 and "*" .. b36(t.count) or "")
end

local function decode(s)
    local tiers, price, lot = {}, 0, 1
    for tok in s:gmatch("%S+") do
        local tl, gap, size, count = tok:match("^(%d)(%w*)%.?(%w*)%*?(%w*)$")
        if gap ~= "" then price, lot = price + tonumber(gap, 36), tonumber(size, 36) or 1 end
        tiers[#tiers + 1] = { timeLeft = tonumber(tl), price = price, size = lot, count = tonumber(count, 36) or 1 }
    end
    return tiers
end

-- daily summary of one day: "price stock scans[ estimatedSales seconds]" <-> { price, stock, scans, estimatedSales,
-- seconds }. price "-" when the item sold out (absent from a scan after being in the previous one); estimatedSales:
-- units bought over `seconds` of compared scans, both 0 (omitted) when no scan of the day was compared.
-- Both may hold decimals: they are averages over the authors of each Tranche.
local function readDay(v)
    local p, s, n, u, e = (v or ""):match("^(%S+) (%d+) (%d+) ?([%d.]*) ?([%d.]*)$")
    return { price = tonumber(p), stock = tonumber(s), scans = tonumber(n), estimatedSales = tonumber(u) or 0,
        seconds = tonumber(e) or 0 }
end

-- at most 2 decimals, trailing zeros dropped
local function num(x) return (string.format("%.2f", math.max(0, x)):gsub("%.?0+$", "")) end

-- integer `n` as decimal text: string.format("%d") only takes 32-bit integers in game (a lot listed at the maximum
-- buyout, 99 999 999 999 copper, lost a whole full scan) and in Fengari
local function int(n) return string.format("%.0f", n) end
M.Int = int

local function writeDay(daily, id, day, d)
    daily[id] = daily[id] or {}
    daily[id][day] = string.format("%s %s %s", d.price and int(d.price) or "-", int(d.stock or 0),
            int(d.scans or 0))
        .. (d.seconds >= 0.005 and " " .. num(d.estimatedSales) .. " " .. num(d.seconds) or "")
end

-- adds one scan of item `id` to its day (price nil: sold out)
local function addDay(daily, id, day, price, stock)
    local d = readDay(daily[id] and daily[id][day])
    if price and not (d.price and d.price <= price) then d.price = price end
    d.stock, d.scans = math.max(d.stock or 0, stock), (d.scans or 0) + 1
    writeDay(daily, id, day, d)
end

local function addSales(daily, id, day, units, seconds)
    local d = readDay(daily[id] and daily[id][day])
    d.estimatedSales, d.seconds = d.estimatedSales + units, d.seconds + seconds
    writeDay(daily, id, day, d)
end

-- least time left of each band (1 Short, 2 Medium, 3 Long, 4 Very long), in seconds: retail's values, assumed on
-- Forever. An auction of a band whose least time left is below the gap between two scans may have expired meanwhile.
local BAND_MIN = { 0, 1800, 7200, 43200 }
-- scans closer than this are the same data read again (the server allows one every 15 min): not compared
local MIN_GAP = 600
-- scans further apart than this are not compared: Long auctions could expire in between and pass for sold
local MAX_GAP = 7200

-- Units probably bought over `gap` seconds, buyers taking the cheapest first; possible expiry is excluded.
-- Normally count disappearances up to the new lowest price. If undercut, also consider the OLD lowest price,
-- discounting all visible increases at ANY price as possible reposts. Keep the larger of that conservative net
-- estimate and the usual estimate, never add them (same disappearances). Dearer cancellations stay excluded:
-- counting every tier gone once produced 38 897 bogus arrow sales. Lot sizes are ignored (partial purchases).
-- No auction IDs: cancellations at the cheapest price remain indistinguishable from purchases.
local function estimatedSales(before, after, gap)
    local low = after[1] and after[1].price or math.huge -- sorted by price
    local oldLow = before[1] and before[1].price or math.huge
    local limit, left, gone, units, candidates = math.max(low, oldLow), {}, {}, 0, 0
    for _, t in ipairs(after) do left[t.price] = (left[t.price] or 0) + t.size * t.count end
    for _, t in ipairs(before) do
        local g = gone[t.price] or { units = 0, expired = 0 }
        gone[t.price] = g
        g.units = g.units + t.size * t.count
        if (BAND_MIN[t.timeLeft] or 0) < gap then g.expired = g.expired + t.size * t.count end
    end
    for price, g in pairs(gone) do
        local missing = math.max(0, g.units - (left[price] or 0) - g.expired)
        if price <= low then units = units + missing end
        if price <= limit then candidates = candidates + missing end
    end
    if low < oldLow then
        local added = 0
        for price, n in pairs(left) do added = added + math.max(0, n - (gone[price] and gone[price].units or 0)) end
        units = math.max(units, candidates - added)
    end
    return units
end

local function sameItems(a, b)
    for id, s in pairs(a) do if b[id] ~= s then return false end end
    for id in pairs(b) do if not a[id] then return false end end
    return true
end

-- Inside a coroutine (the capture spreading a big scan over frames), hand control back; no-op otherwise.
-- Lua 5.1: running() is nil on the main thread; 5.3 (tests): it returns the main thread and true.
local function pause()
    local co, main = coroutine.running()
    if co and not main then coroutine.yield() end
end

-- day of Tranche `k` (half hours from day0)
local function trancheDay(k) return math.floor(k * TRANCHE / 86400) end

-- first and last Tranche (half hours from day0) Comparison `c` covers
local function tranches(c, day0)
    return math.floor((c.start - day0) / TRANCHE), math.floor((c.finish - 1 - day0) / TRANCHE)
end

-- Merge by Tranche of `comparisons` (the Tranches first..last only, when given), day0 the start of day 0:
-- { [itemID] = { [tranche] = { units, seconds } } }. Each Comparison spreads an item's units over the Tranches it
-- covers, prorata of its time in each; an author's Comparisons in a Tranche add up (they never overlap), and authors
-- average out, units and seconds alike: players scanning at once see the same purchases. Items not compared ignored.
-- Same rule on the server: tests/merge-cases.json; after changing it, npm run merge-case rewrites its real case.
function M.Merge(comparisons, day0, first, last)
    local byAuthor, done = {}, 0 -- [itemID][tranche][author] = { units, seconds }
    for _, c in ipairs(comparisons) do
        local from, to = tranches(c, day0)
        for k = math.max(from, first or from), math.min(to, last or to) do
            local at = day0 + k * TRANCHE
            local share = math.min(c.finish, at + TRANCHE) - math.max(c.start, at)
            for id, sold in c.items:gmatch("(%d+) (%S+) %d+ [^,]+") do
                done = done + 1
                if done % 200 == 0 then pause() end
                sold, id = tonumber(sold), tonumber(id)
                if sold then
                    byAuthor[id] = byAuthor[id] or {}
                    byAuthor[id][k] = byAuthor[id][k] or {}
                    local a = byAuthor[id][k][c.author] or { 0, 0 }
                    byAuthor[id][k][c.author] = a
                    a[1], a[2] = a[1] + sold * share / (c.finish - c.start), a[2] + share
                end
            end
        end
    end
    local merged = {}
    for id, ks in pairs(byAuthor) do
        merged[id] = {}
        for k, authors in pairs(ks) do
            local n, units, seconds = 0, 0, 0
            for _, a in pairs(authors) do n, units, seconds = n + 1, units + a[1], seconds + a[2] end
            merged[id][k] = { units / n, seconds / n }
        end
    end
    return merged
end

-- Keeps Comparison `c` (once per author and start) and adds to the daily summary what it changes in the merge of
-- the Tranches it covers, against the kept Comparisons of the same auction house.
local function addComparison(db, c, day0)
    local kept, near = db.comparisons or {}, {}
    local first, last = tranches(c, day0)
    for _, o in ipairs(kept) do
        if o.author == c.author and o.start == c.start then return end
        if o.realm == c.realm and o.faction == c.faction and o.finish > day0 + first * TRANCHE
            and o.start < day0 + (last + 1) * TRANCHE then near[#near + 1] = o end
    end
    local before = M.Merge(near, day0, first, last)
    near[#near + 1] = c
    for id, ks in pairs(M.Merge(near, day0, first, last)) do
        for k, v in pairs(ks) do
            local b = before[id] and before[id][k] or { 0, 0 }
            addSales(db.daily, id, trancheDay(k), v[1] - b[1], v[2] - b[2])
        end
    end
    kept[#kept + 1] = c
    db.comparisons = kept
end

-- Drops the Comparisons past KEEP_COMPARISONS, then beyond MAX_COMPARISONS (counted by the data file first, then
-- other players', then the oldest); remembers the kept ones in db.seen.
local function prune(db, now)
    local kept, seen = {}, db.seen or {}
    for _, c in ipairs(db.comparisons or {}) do
        if c.finish > now - KEEP_COMPARISONS then
            kept[#kept + 1] = c
            seen[M.Id(c)] = c.finish
        end
    end
    while #kept > M.MAX_COMPARISONS do
        local drop, other
        for i, c in ipairs(kept) do
            if counted(c) then drop = i; break end
            if not other and c.author ~= db.author then other = i end
        end
        table.remove(kept, drop or other or 1)
    end
    for id, finish in pairs(seen) do
        if finish <= now - KEEP_COMPARISONS then seen[id] = nil end
    end
    db.comparisons, db.seen = kept, seen
end

-- { [M.Id] = finish } of the Comparisons known to the account: kept, or kept in the last KEEP_COMPARISONS
function M.Seen()
    local db, seen = VepIndustriesMarketDB or {}, {}
    for id, finish in pairs(db.seen or {}) do seen[id] = finish end
    for _, c in ipairs(db.comparisons or {}) do seen[M.Id(c)] = c.finish end -- saves older than db.seen
    return seen
end

-- Comparison `c` of another player, received in game (Exchange.lua) at time `now`: kept and merged by Tranche as ours,
-- unless already known, malformed, or too old to keep. true when kept.
function M.Receive(c, now)
    local db, day0 = VepIndustriesMarketDB, T.Day0()
    if not (db and day0 and type(c.author) == "string" and c.author ~= "" and type(c.realm) == "string"
        and type(c.faction) == "string" and type(c.items) == "string" and type(c.start) == "number" and type(c.finish) == "number") then
        return false
    end
    local gap = c.finish - c.start
    if c.start % 1 ~= 0 or c.finish % 1 ~= 0 or gap < MIN_GAP or gap > MAX_GAP or c.finish <= now - KEEP_COMPARISONS
        or M.Seen()[M.Id(c)] or (("," .. c.items):gsub(",%d+ [%d-]+ %d+ [%d-]+", "")) ~= "" then
        return false
    end
    -- sharing a Tranche with a Comparison the cap dropped, its sales would add to that one's instead of averaging
    local first, last = tranches(c, day0)
    local kept = {}
    for _, o in ipairs(db.comparisons or {}) do kept[M.Id(o)] = true end
    for id, finish in pairs(db.seen or {}) do
        local start = tonumber(id:match(" (%d+)$"))
        if start and not kept[id] then
            local a, b = tranches({ start = start, finish = finish }, day0)
            if a <= last and b >= first then return false end
        end
    end
    db.daily = db.daily or {}
    addComparison(db, { author = c.author, realm = c.realm, faction = c.faction, start = c.start, finish = c.finish,
        items = c.items }, day0)
    prune(db, now)
    return true
end

local function byPrice(a, b)
    if a.price ~= b.price then return a.price < b.price end
    if a.size ~= b.size then return a.size < b.size end
    return a.timeLeft < b.timeLeft
end

-- Full scan: { [itemID] = { { price (unit, integer copper), size, count, timeLeft }, ... } } taken at time `now`
-- by character `author` on the auction house of `realm` and `faction` (one per faction: scans to compare must share
-- both). The account's Comparisons all take the first author's name (db.author).
-- Replaces the stored full scan and adds it to the daily summary (lowest price, highest stock of the day). Compared
-- with the stored scan when it is from the same auction house, at most MAX_GAP older: a Comparison, kept and merged
-- by Tranche into the estimated sales of the daily summary. A scan
-- without any auction is ignored; one less than MIN_GAP newer, or holding the same data (/vim relire), is not
-- compared and keeps the stored scan's time, so that the next comparison spans the real time.
-- Returns true, nil, the seconds compared when it recorded a Comparison; otherwise false, the reason ("first": no
-- stored scan, "otherHouse", "tooSoon": under MIN_GAP, "same": same data, "tooLate": over MAX_GAP) and the
-- seconds since the stored scan (nil for "first" and "otherHouse"). nil when the scan is ignored (no auction).
function M.Ingest(scan, now, realm, faction, author)
    local db, day, day0 = VepIndustriesMarketDB, T.Today(now), T.Day0()
    if not db or not day then return end
    local items, stocks, done = {}, {}, 0
    for id, tiers in pairs(scan) do
        done = done + 1
        if done % 200 == 0 then pause() end
        if tiers[1] then
            table.sort(tiers, byPrice)
            local tokens, stock = {}, 0
            for i, t in ipairs(tiers) do
                tokens[i] = encode(t, tiers[i - 1])
                stock = stock + t.size * t.count
            end
            items[id], stocks[id] = table.concat(tokens, " "), stock
        end
    end
    if next(items) == nil then return end
    -- the account's author: its full scans form one chain whatever the character scanning
    db.author = db.author or author
    db.daily = db.daily or {}
    local prev, daily = db.fullScan, db.daily
    local reason = not prev and "first" or (prev.realm ~= realm or prev.faction ~= faction) and "otherHouse" or nil
    local elapsed = not reason and now - prev.time or nil
    local gap = elapsed
    if gap and sameItems(prev.items, items) then
        reason, now, gap = "same", prev.time, nil
    elseif gap and gap < MIN_GAP then
        reason, now, gap = "tooSoon", prev.time, nil
    elseif gap and gap > MAX_GAP then
        reason, gap = "tooLate", nil
    end
    local before, entries = gap and prev.items or {}, {}
    local function entry(id, sold, stock, price)
        entries[#entries + 1] = string.format("%s %s %s %s", int(id), sold and int(sold) or "-", int(stock),
            price and int(price) or "-")
    end
    done = 0
    for id in pairs(items) do
        done = done + 1
        if done % 200 == 0 then pause() end
        local tiers = scan[id]
        addDay(daily, id, day, tiers[1].price, stocks[id])
        if gap then entry(id, before[id] and estimatedSales(decode(before[id]), tiers, gap), stocks[id], tiers[1].price) end
    end
    for id, encoded in pairs(before) do -- sold out
        if not items[id] then
            addDay(daily, id, day, nil, 0)
            entry(id, estimatedSales(decode(encoded), {}, gap), 0, nil)
        end
    end
    if gap then
        addComparison(db, { author = db.author, realm = realm, faction = faction, start = prev.time, finish = now,
            items = table.concat(entries, ",") }, day0)
    end
    prune(db, now)
    for id, days in pairs(daily) do
        for d in pairs(days) do
            if d <= day - KEEP_DAYS then days[d] = nil end
        end
        if next(days) == nil then daily[id] = nil end
    end
    db.fullScan = { time = now, realm = realm, faction = faction, items = items }
    if gap then return true, nil, gap end
    return false, reason, elapsed
end

-- the server's least gap between two full scans
local SERVER_GAP = 900

-- first and last time a full scan would be compared with the stored one (Unix seconds), nil without one
function M.NextScan()
    local fs = VepIndustriesMarketDB and VepIndustriesMarketDB.fullScan
    if fs then return fs.time + math.max(MIN_GAP, SERVER_GAP), fs.time + MAX_GAP end
end

-- { time, realm, faction, items, bytes } of the stored full scan (bytes: rough size on disk, daily summary and
-- Comparisons included), nil without one
function M.Status()
    local fs = VepIndustriesMarketDB and VepIndustriesMarketDB.fullScan
    if not fs then return nil end
    local items, bytes = 0, 0
    for _, s in pairs(fs.items) do items, bytes = items + 1, bytes + #s + 16 end
    for _, days in pairs(VepIndustriesMarketDB.daily or {}) do
        bytes = bytes + 16
        for _, v in pairs(days) do bytes = bytes + #v + 14 end
    end
    for _, c in ipairs(VepIndustriesMarketDB.comparisons or {}) do bytes = bytes + #c.items + 120 end
    return { time = fs.time, realm = fs.realm, faction = fs.faction, items = items, bytes = bytes }
end

-- Days since the data file was generated, when the stored full scan is more than STALE_DAYS newer: the Sync script
-- answers a save within 15 min. nil otherwise, and without a file or a full scan.
-- ponytail: warns wrongly on a relaunch within 15 min of a first session after STALE_DAYS away; tell the time of the
-- save the file answers in the file if that bothers anyone
function M.StaleDays()
    local file, fs = VepIndustriesMarketData, VepIndustriesMarketDB and VepIndustriesMarketDB.fullScan
    if file and file.generated and fs and fs.time - file.generated > M.STALE_DAYS * 86400 then
        return math.floor((time() - file.generated) / 86400)
    end
end

-- the entry "itemID sold stock price" of item `id` in a Comparison's items, nil when it holds none
local function itemEntry(items, id)
    local key = id .. " "
    if items:sub(1, #key) == key then return items:match("^[^,]+") end
    local at = items:find("," .. key, 1, true)
    return at and items:match("^[^,]+", at + 1)
end

-- a reading of an exact time this recent is the Prix du moment; older, the day-level and undated sources stand in
M.FRESH = 86400

-- VIM's own most recent reading of item `id` on the auction house of `faction`: the stored full scan or a kept
-- Comparison of that faction (its second scan), whichever is newer; nil without any. source "scan" (the stored full
-- scan, or a Comparison of the account's author) or "friend" (detail: its author).
local function ownReading(db, id, faction)
    local best
    local fs = db.fullScan
    if fs and fs.faction == faction then
        local tiers, stock = fs.items[id] and decode(fs.items[id]) or {}, 0
        for _, t in ipairs(tiers) do stock = stock + t.size * t.count end
        best = { time = fs.time, price = tiers[1] and tiers[1].price, stock = stock, source = "scan" }
    end
    for _, c in ipairs(db.comparisons or {}) do
        if c.faction == faction and not (best and best.time >= c.finish) then
            local stock, price = (itemEntry(c.items, id) or ""):match("^%d+ %S+ (%d+) (%S+)$")
            best = { time = c.finish, price = tonumber(price), stock = tonumber(stock) or 0,
                source = c.author == db.author and "scan" or "friend", detail = c.author }
        end
    end
    return best
end

-- Dernier relevé (the Prix du moment) of item `id` on the auction house of `faction` at `now` (default: now):
-- { time (nil: undated), price (nil: none listed), stock (nil: unknown), source, detail }, nil without any. The most
-- recent reading of an exact time (full scan, Comparison, Goonberg Terminal's scans, a guildmate's included) when
-- under M.FRESH old; otherwise Auctionator's day of `now`; otherwise TSM's price (undated, stock unknown); otherwise
-- the most recent of all, too old. An item a reading does not list has none in sale then: no price, stock 0. source:
-- "scan", "friend", "goonberg", "auctionator", "tsm" (Sources.lua names them).
function M.LastReading(id, faction, now)
    now = now or time()
    local best = ownReading(VepIndustriesMarketDB or {}, id, faction)
    local goon = GM.Sources.Goonberg(id, faction)
    if goon and not (best and best.time >= goon.time) then best = goon end
    if best and best.time >= now - M.FRESH then return best end
    local day = GM.Sources.Auctionator(id, now)
    if day and day.time >= now - M.FRESH then return day end
    local tsm = GM.Sources.TSMReading(id)
    if tsm then return tsm end
    if day and not (best and best.time >= day.time) then return day end
    return best
end

-- Daily summary of item `id`: ours alone without a data file. With one, up to the day it was generated, its estimated
-- sales (every author's Comparisons it counts) and our Comparisons it doesn't count merged on top; after that day, ours,
-- which it counts none of. A day the file holds no sales for the item (absent, or no compared time: scans before the
-- Sync script ran) keeps ours too. Prices and stocks: both the file's and those of our own full scans.
-- ponytail: added, not averaged by Tranche with the counted ones (the file holds days only); ours start after the
-- save the file answers, so share at most a Tranche or two with them. Tranches in the file if that double counts.
local function dailyOf(db, id)
    local daily = {}
    for d, v in pairs(db.daily and db.daily[id] or {}) do daily[d] = readDay(v) end
    local file = VepIndustriesMarketData
    if not file then return daily end
    local fileDay, fileDaily = T.Today(file.generated or 0), file.daily and file.daily[id] or {}
    local function fromFile(d)
        return not (fileDay and d > fileDay) and fileDaily[d] ~= nil and readDay(fileDaily[d]).seconds > 0
    end
    for d, e in pairs(daily) do
        if fromFile(d) then e.estimatedSales, e.seconds = 0, 0 end
    end
    for d, v in pairs(fileDaily) do
        local f, e = readDay(v), daily[d]
        if e and f.stock then
            e.price = e.price and f.price and math.min(e.price, f.price) or e.price or f.price
            e.stock, e.scans = math.max(e.stock, f.stock), math.max(e.scans, f.scans)
            if fromFile(d) then e.estimatedSales, e.seconds = f.estimatedSales, f.seconds end
        elseif f.stock then
            daily[d] = f
        end
    end
    local mine, day0 = {}, T.Day0()
    for _, c in ipairs(db.comparisons or {}) do
        local entry = not counted(c) and itemEntry(c.items, id)
        if entry then mine[#mine + 1] = { author = c.author, start = c.start, finish = c.finish, items = entry } end
    end
    for _, ks in pairs(day0 and M.Merge(mine, day0) or {}) do
        for k, v in pairs(ks) do
            local d = trancheDay(k)
            if fromFile(d) then
                local e = daily[d] or readDay("- 0 0") -- a day without a scan
                daily[d], e.estimatedSales, e.seconds = e, e.estimatedSales + v[1], e.seconds + v[2]
            end
        end
    end
    return daily
end

-- Time to sell at `price`: { price, ahead (units of the full scan's tiers at or below that price), seconds (ahead plus
-- one lot of `lot` units, at `perDay`; math.huge without any sale measured) }
local function sellAt(tiers, perDay, price, lot)
    local ahead = 0
    for _, t in ipairs(tiers) do
        if t.price <= price then ahead = ahead + t.size * t.count end
    end
    return { price = price, ahead = ahead, seconds = perDay > 0 and (ahead + lot) * 86400 / perDay or math.huge }
end

-- the lot size most units of the full scan are listed in: what a seller of that item usually posts
local function commonLot(tiers)
    local units, best = {}, nil
    for _, t in ipairs(tiers) do
        units[t.size] = (units[t.size] or 0) + t.size * t.count
        if not best or units[t.size] > units[best] then best = t.size end
    end
    return best or 1
end

-- verdict of `stock` against `perDay` units sold per day: demand when it lasts under DEMAND_DAYS, saturated over
-- SATURATED_DAYS (stock left without any sale included), stable between
local function byStock(stock, perDay)
    return stock < M.DEMAND_DAYS * perDay and "demand" or stock > M.SATURATED_DAYS * perDay and "saturated" or "stable"
end

-- { verdict, source, salesPerDay (the sales per day the verdict rests on, nil from the trend), reading (the Prix du
-- moment: M.LastReading of the player's faction, now), tsm (Sources.TSM: TSM's values, nil without), goonberg
-- (Sources.GoonbergSales: Goonberg Terminal's estimated sales, nil without), trend = { price, stock, days, age }, estimatedSalesPerDay, estimatedSalesDays (compared days in
-- the window), estimatedSalesSeconds (compared time in the window), scarce, goldPerDay (copper: estimatedSalesPerDay x
-- the lowest price of the latest full scan, nil without either), selling (time to sell one lot of the usual size just
-- under the lowest price, at +5 % and +10 %: see sellAt; nil without estimated sales or when scarce), confidence, history, today, tiers, daily }. verdict from the estimated sales when their confidence is "high" (source "sales"),
-- set against the item's stock in the latest full scan (0 when absent); otherwise from TSM's region sold per day
-- (source "tsm"), else Goonberg's sold per day (source "goonberg"), against the stock of a fresh Prix du moment; from
-- the trend otherwise (source "trend").
-- price/stock: relative change of the latest day vs the median of the window; history: ascending { day, price, stock }
-- tiers: the item in the latest full scan, by price, lot size, time left; daily: { [day] = { price, stock, scans,
-- estimatedSales, seconds, estimatedSalesPerDay, reliable, scarce } }, the last three on compared days only. estimatedSalesPerDay
-- over the window, nil before two compared scans; confidence "high" from 2 days of comparisons in the window (so at
-- least 3 scans) and M.MIN_SALES_SECONDS compared, "low" below; scarce (item, or day of the daily summary) when some
-- time was compared but less than M.MIN_SALES_SECONDS; a day is reliable when it is in the window of a "high" confidence.
function M.Report(itemID)
    local hist = T.History(itemID) or {}
    local today = T.Today()
    local r = T.Compute(hist, today) or { verdict = "none", days = 0 }
    local db = VepIndustriesMarketDB or {}
    local encoded = db.fullScan and db.fullScan.items[itemID]
    local daily, days, units, seconds = dailyOf(db, itemID), 0, 0, 0
    local function inWindow(d) return today and d > today - M.WINDOW end
    for d in pairs(daily) do
        if inWindow(d) and daily[d].seconds > 0 then
            days, units, seconds = days + 1, units + daily[d].estimatedSales, seconds + daily[d].seconds
        end
    end
    local scarce = seconds > 0 and seconds < M.MIN_SALES_SECONDS
    local perDay, reliable = seconds > 0 and units * 86400 / seconds or nil, days >= 2 and not scarce
    for d, e in pairs(daily) do
        if e.seconds > 0 then
            e.estimatedSalesPerDay, e.reliable = e.estimatedSales * 86400 / e.seconds, reliable and inWindow(d)
            e.scarce = e.seconds < M.MIN_SALES_SECONDS
        end
    end
    local tiers, verdict, source = encoded and decode(encoded) or {}, r.verdict, "trend"
    -- time to sell one lot just under the lowest price, at +5 % and at +10 %
    local selling
    if perDay and not scarce and tiers[1] then
        local low, lot = tiers[1].price, commonLot(tiers)
        selling = { sellAt(tiers, perDay, math.max(1, low - 1), lot), sellAt(tiers, perDay, math.floor(low * 1.05), lot),
            sellAt(tiers, perDay, math.floor(low * 1.10), lot) }
    end
    local now = time()
    local reading = M.LastReading(itemID, UnitFactionGroup and UnitFactionGroup("player"), now)
    -- the stock of the Prix du moment, when fresh, for a verdict on another source's sales
    local current = reading and reading.stock and not (reading.time and reading.time < now - M.FRESH) and reading.stock
    local tsm = GM.Sources.TSM(itemID)
    local goonberg = GM.Sources.GoonbergSales(itemID, UnitFactionGroup and UnitFactionGroup("player"), now)
    local salesPerDay
    if perDay and reliable then
        local stock = 0
        for _, t in ipairs(tiers) do stock = stock + t.size * t.count end
        verdict, source, salesPerDay = byStock(stock, perDay), "sales", perDay
    elseif current and tsm and tsm.regionSoldPerDay then
        verdict, source, salesPerDay = byStock(current, tsm.regionSoldPerDay), "tsm", tsm.regionSoldPerDay
    elseif current and goonberg then
        verdict, source, salesPerDay = byStock(current, goonberg.soldPerDay), "goonberg", goonberg.soldPerDay
    end
    return {
        verdict = verdict,
        source = source,
        salesPerDay = salesPerDay,
        reading = reading,
        tsm = tsm,
        goonberg = goonberg,
        trend = { price = r.price, stock = r.stock, days = r.days, age = r.age },
        estimatedSalesPerDay = perDay,
        estimatedSalesDays = days,
        estimatedSalesSeconds = seconds,
        goldPerDay = perDay and tiers[1] and perDay * tiers[1].price or nil,
        selling = selling,
        scarce = scarce,
        confidence = perDay and (reliable and "high" or "low") or nil,
        history = hist,
        today = today,
        tiers = tiers,
        daily = daily,
    }
end
