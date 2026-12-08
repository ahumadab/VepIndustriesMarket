-- Capture.lua: every replicate full scan (REPLICATE_ITEM_LIST_UPDATE), whichever addon asked for it, read once its
-- auctions are all loaded, recorded once however many times it is signalled, over game frames; /vim status and
-- /vim relire, the data file loaded when the auction house opens, the hint when no addon scans.
dofile("fixtures/fullscan.lua")
VepIndustriesMarketDB = {}
loadAddon()
local M = VepIndustriesMarket.Market
fire("ADDON_LOADED", "VepIndustriesMarket")
AUCTIONATOR_CONFIG.autoscan_2 = false -- no longer needed: not told at login
local before = #said
fire("PLAYER_LOGIN")
ok(#said == before and not LISTENERS["replicate_scan_complete"],
  "connexion : rien demande a Auctionator, pas de message " .. lastSaid())
SlashCmdList.VEPINDUSTRIESMARKET("status")
ok(lastSaid():find("Aucun Scan complet"), "/vim status sans scan : " .. lastSaid())

-- the client's replicate list (0-based), as the game hands it to every addon: { info, timeLeft } per auction.
-- hasAllInfo ([18]) false until the item is asked for (C_Item.RequestLoadItemDataByID), then true LOAD_FRAMES frames
-- later, unless the item is in neverLoads; an auction's buyout held back in `buyout` until then shows a list still
-- loading
local list, loading, neverLoads, LOAD_FRAMES = {}, {}, {}, 3
local function auction(id, size, buyout, timeLeft, loaded)
  return { info = { [3] = size, [10] = buyout, [17] = id, [18] = loaded ~= false }, timeLeft = timeLeft }
end
local function fullScanList()
  local l = {}
  for _, r in ipairs(FULLSCAN) do
    for _ = 1, r[5] do l[#l + 1] = auction(r[1], r[2], r[3], r[4]) end
  end
  return l
end
C_AuctionHouse = {
  GetNumReplicateItems = function() return #list end,
  GetReplicateItemInfo = function(i) return table.unpack(list[i + 1].info, 1, 18) end,
  GetReplicateItemTimeLeft = function(i) return list[i + 1].timeLeft end,
}
C_Item.DoesItemExistByID = function(id) return id ~= 999999 end -- Blizzard's glitch skipped by Auctionator
C_Item.RequestLoadItemDataByID = function(id)
  if not neverLoads[id] then loading[id] = loading[id] or LOAD_FRAMES end
end
-- one game frame per queued timer, 0.1 s each, to see the scan spread over frames; items asked for load meanwhile
local nextFrame = {}
C_Timer = { After = function(_, fn) nextFrame[#nextFrame + 1] = fn end }
local function oneFrame()
  chat.clock = chat.clock + 0.1
  for id, left in pairs(loading) do
    loading[id] = left - 1
    if left <= 1 then
      loading[id] = nil
      for _, a in ipairs(list) do
        if a.info[17] == id then a.info[18], a.info[10] = true, a.info[10] or a.buyout end
      end
    end
  end
  table.remove(nextFrame, 1)()
end
local function runFrames()
  local n = 0
  while #nextFrame > 0 do n = n + 1; oneFrame() end
  return n
end
local clock = time()
time = function() return clock end

-- a full scan asked by another addon (Goonberg Terminal): no Auctionator event at all
list = fullScanList()
local okScan, e4 = pcall(fire, "REPLICATE_ITEM_LIST_UPDATE")
local early = M.Status()
fire("REPLICATE_ITEM_LIST_UPDATE") -- signalled again while it is read: let go silently
local spread = runFrames()
local started = said[#said - 1] or ""
ok(okScan and not early and started:find("en cours %(" .. #list .. " enchères%)") and spread > #list / 2000,
  string.format("scan complet reel d'un autre addon ingere sur %d images %s", spread, tostring(e4)))
ok(lastSaid():find("premier scan, rien à comparer") and lastSaid():find("Prochain scan utile entre %d%d:%d%d et %d%d:%d%d"),
  "fin de scan : resultat et plage du prochain scan utile " .. lastSaid())
local checked = { -- itemID = tiers, price, stock, cheapest tier (price, size, count, timeLeft), counted by hand in the raw scan
  [5500] = { 389, 811, 1517, { 811, 1, 3, 3 } },
  [4306] = { 401, 194, 21599, { 194, 20, 1, 2 } },
  [20746] = { 18, 1074, 604, { 1074, 1, 1, 3 } },
}
for id, e in pairs(checked) do
  local r = M.Report(id)
  local t, day = r.tiers[1] or {}, r.daily[TODAY] or {}
  ok(#r.tiers == e[1] and day.price == e[2] and day.stock == e[3] and day.scans == 1 and t.price == e[4][1]
    and t.size == e[4][2] and t.count == e[4][3] and t.timeLeft == e[4][4],
    string.format("%d: %d paliers, prix min %s, stock %s", id, #r.tiers, tostring(day.price), tostring(day.stock)))
end
local mixed = {} -- 20746 at 1088 per unit: 161 auctions of one, 28 Short, 108 Long, 25 Very long
for _, t in ipairs(M.Report(20746).tiers) do
  if t.price == 1088 and t.size == 1 then mixed[t.timeLeft] = t.count end
end
ok(mixed[1] == 28 and mixed[3] == 108 and mixed[4] == 25 and not mixed[2], "palier reel separe par temps restant")
local st = M.Status()
local fullSize = st.bytes * FULLSCAN_TOTAL_ITEMS / FULLSCAN_ITEMS
ok(st.realm == "PvE" and st.faction == "Horde", "scan rattache au royaume et a la faction")
ok(st.items == FULLSCAN_ITEMS and fullSize < 1e6,
  string.format("%d objets, %d Ko extrapoles a %d objets", st.items, math.floor(fullSize / 1000), FULLSCAN_TOTAL_ITEMS))
SlashCmdList.VEPINDUSTRIESMARKET("status")
ok(lastSaid():find(FULLSCAN_ITEMS .. " objets"), "/vim status : " .. lastSaid())

-- the same list signalled again later (the event repeated, Auctionator's own end of scan): nothing recorded or said
before = #said
fire("REPLICATE_ITEM_LIST_UPDATE"); runFrames()
fire("REPLICATE_ITEM_LIST_UPDATE"); runFrames()
ok(#said == before and M.Report(5500).daily[TODAY].scans == 1, "meme releve signale encore : ignore en silence")

-- an empty list is the auction house getting ready: waited for silently
local kept = list
list = {}
fire("REPLICATE_ITEM_LIST_UPDATE")
ok(#nextFrame == 0 and #said == before, "liste vide : attendue sans message")
list = kept

-- /vim relire: the same scan read again from the client's memory counts as a second scan of the day
SlashCmdList.VEPINDUSTRIESMARKET("relire"); runFrames()
local again = M.Report(5500)
ok(lastSaid():find(FULLSCAN_ITEMS .. " objets, identique au précédent") and #again.tiers == 389 and again.daily[TODAY].scans == 2
  and again.daily[TODAY].stock == 1517, "/vim relire : scan en memoire enregistre, 2 scans dans la journee")
C_AuctionHouse.GetNumReplicateItems = function() return 0 end
SlashCmdList.VEPINDUSTRIESMARKET("relire")
ok(lastSaid():find("aucun Scan complet en mémoire") and lastSaid():find("Goonberg"), "/vim relire sans scan en memoire")
C_AuctionHouse.GetNumReplicateItems = function() return #list end

-- 30 min later, a new list (5500's three cheapest auctions sold) signalled twice, then again after it is recorded (the
-- event repeated, as when Auctionator asked for it and ends its own scan): one full scan, one Comparison
clock = clock + 1800
list = {}
local sold = 0
for _, a in ipairs(fullScanList()) do
  if a.info[17] == 5500 and a.info[10] == 811 and sold < 3 then sold = sold + 1 else list[#list + 1] = a end
end
fire("REPLICATE_ITEM_LIST_UPDATE"); fire("REPLICATE_ITEM_LIST_UPDATE")
runFrames()
fire("REPLICATE_ITEM_LIST_UPDATE"); runFrames()
local comparisons = VepIndustriesMarketDB.comparisons or {}
local day = M.Report(5500).daily[TODAY]
ok(sold == 3 and #comparisons == 1 and day.scans == 3 and lastSaid():find("ventes mesurées sur 30 min"),
  string.format("releve signale trois fois : %d Comparaison(s), %d scans %s", #comparisons, day.scans, lastSaid()))

-- 30 min later, a list whose items are still loading (5500's buyouts not there yet): recorded once they are all in,
-- an item that never loads read as it is after the wait, one that does not exist skipped
clock = clock + 1800
list = {}
for _, a in ipairs(fullScanList()) do
  if a.info[17] == 5500 then a.info[18], a.buyout, a.info[10] = false, a.info[10], nil end
  if a.info[17] == 4306 then a.info[18] = false end
  list[#list + 1] = a
end
neverLoads[4306] = true
list[#list + 1] = auction(999999, 1, 500, 2, false)
local okWait, e6 = pcall(fire, "REPLICATE_ITEM_LIST_UPDATE")
local partial
while #nextFrame > 0 do
  if loading[5500] then partial = partial or M.Status().time end -- still loading: the previous scan stays
  oneFrame()
end
local r5500, r4306 = M.Report(5500), M.Report(4306)
ok(okWait and partial == clock - 1800 and M.Status().time == clock and #r5500.tiers == 389
  and r5500.daily[TODAY].scans == 4 and #r4306.tiers == 401 and not M.Report(999999).tiers[1],
  string.format("releve en chargement : enregistre une fois complet (%d paliers pour 5500, %d pour 4306) %s",
    #r5500.tiers, #r4306.tiers, tostring(e6)))
neverLoads = {}

-- opening the auction house loads the data file (VepIndustriesMarket_Data, load on demand) once, and tells a file
-- that a stopped Sync script left behind
local loads = {}
C_AddOns.LoadAddOn = function(name)
  loads[#loads + 1] = name
  VepIndustriesMarketData = { generated = time() - 5 * 86400, daily = {}, counted = {} }
  return true
end
fire("AUCTION_HOUSE_SHOW"); fire("AUCTION_HOUSE_CLOSED"); fire("AUCTION_HOUSE_SHOW")
ok(#loads == 1 and loads[1] == "VepIndustriesMarket_Data" and lastSaid():find("5 jours")
  and lastSaid():find("installer.cmd"), "Script de synchro arrete signale a l'ouverture de l'hotel des ventes " .. lastSaid())
local seen = VepIndustriesMarketDB.dataFile
ok(seen and seen.generated == time() - 5 * 86400 and seen.items == 0, "fichier charge note dans la sauvegarde (npm run report)")
ok(M.Report(5500).daily[TODAY].scans == 4, "fichier de donnees vide : notre resume journalier garde")
VepIndustriesMarketData = nil
fire("AUCTION_HOUSE_CLOSED")

-- the auction house left open without any full scan although the server allowed one: told once a session to turn
-- on an addon's autoscan; not when a scan came, the visit was short or the server's 15 minutes were not over
local function visit(minutes, scan)
  fire("AUCTION_HOUSE_SHOW")
  if scan then fire("REPLICATE_ITEM_LIST_UPDATE"); runFrames() end
  clock = clock + minutes * 60
  before = #said
  fire("AUCTION_HOUSE_CLOSED")
  return #said > before and lastSaid() or nil
end
ok(not visit(5), "hotel des ventes ouvert avant la fin des 15 min du serveur : pas de conseil")
clock = clock + 1800
ok(not visit(5, true), "scan recu pendant la visite : pas de conseil")
clock = clock + 1800
ok(not visit(1), "visite courte : pas de conseil")
local hint = visit(5)
ok(hint and hint:find("Goonberg Terminal") and hint:find("Run autoscan"),
  "aucun scan pendant la visite : conseil " .. tostring(hint))
ok(not visit(5), "conseil une seule fois par session")

-- Auctionator not loaded: only the Trend is missing
local auctionator = Auctionator
Auctionator = nil
local okNo, e5 = pcall(fire, "PLAYER_LOGIN")
ok(okNo and lastSaid():find("Auctionator absent : pas de Tendance"), "sans Auctionator : message sans erreur " .. tostring(e5))
Auctionator = auctionator
