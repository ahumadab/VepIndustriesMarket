-- Alertes (Alerts.lua, #67): Conditions parsed; evaluated on the Dernier relevé of real full scans and of a real
-- Comparison received; fired once through a fake notifier after a full scan (Capture.lua) and a Comparison received
-- in game (Exchange.lua); /vim alerte, /vim alertes, /vim alerte suppr.
dofile("fixtures/fullscan-1121-2023.lua")
dofile("fixtures/fullscan-1121-2039.lua")
-- the game's item cache: English names of the items the tests type
local NAMES = { ["Silk Cloth"] = 4306, ["Essence of Water"] = 7080, ["Robe of Winter Night"] = 14136 }
local IDS = {}
for name, id in pairs(NAMES) do IDS[id] = name end
C_Item.GetItemInfoInstant = function(x) return NAMES[x] end
C_Item.GetItemNameByID = function(id) return IDS[id] end
-- timers: those of the next frame run at once, later ones are kept (the banner's)
local timers = {}
C_Timer = { After = function(delay, fn) if delay == 0 then fn() else timers[#timers + 1] = fn end end }
local sounds = {}
PlaySound = function(id) sounds[#sounds + 1] = id end
SOUNDKIT = { RAID_WARNING = 8959 }
VepIndustriesMarketDB = {}
local okLoad, e = pcall(loadAddon)
ok(okLoad, "chargement des fichiers de l'addon " .. tostring(e))
fire("ADDON_LOADED", "VepIndustriesMarket")
fire("PLAYER_LOGIN")
local GM = VepIndustriesMarket
local A, M, X = GM.Alerts, GM.Market, GM.Exchange
-- the fake notifier: names of the Alertes notified, in order
local uiNotify, notified = A.Notify, {}
A.Notify = function(fired) for _, f in ipairs(fired) do notified[#notified + 1] = f.alert.name end end
local function vim(text) SlashCmdList.VEPINDUSTRIESMARKET(text) return lastSaid() end

---------------------------------------------------------------- parsing
local function canon(text) local c, err = A.Parse(text) return c and c.text or err end
local function amount(text) local c = A.Parse("[4306].prix > " .. text) return c and c.b.value, c and c.b.kind end
ok(canon("[Silk Cloth].prix > 7g50") == "[4306].prix > 7g50", "analyse : nom anglais tape -> itemID")
ok(canon("|cffffffff|Hitem:4306::::::::60:::::|h[Silk Cloth]|h|r.stock < 100") == "[4306].stock < 100",
  "analyse : lien d'objet (shift-clic) -> itemID")
ok(canon("|cnIQ1:|Hitem:7080::::::::60:::::|h[Essence of Water]|h|r.Prix<3g") == "[7080].Prix<3g",
  "analyse : lien a couleur nommee, sans espaces, valeur en majuscule")
ok(canon("[4306] . stock > 10") == "[4306] . stock > 10", "analyse : itemID stocke, relu sans le cache du jeu")
ok(amount("7g50") == 75000 and amount("70s") == 7000 and amount("1g20s5c") == 12005 and amount("1po20pa5pc") == 12005
  and amount("15po") == 150000 and amount("3pc") == 3 and amount("2.5g") == 25000 and amount("7g50s") == 75000,
  "analyse : montants en or g/s/c et po/pa/pc en cuivre")
local n, kind = amount("12")
local _, money = amount("12c")
ok(n == 12 and kind == "number" and money == "money", "analyse : nombre seul, montant marque comme tel")
local function err(text) local c, msg, pos = A.Parse(text) return not c and msg .. " @" .. pos or "accepte" end
ok(err("[Silk Cloth].prix >") == "objet ou nombre attendu (position 20) @20", "erreur : valeur manquante en fin " .. err("[Silk Cloth].prix >"))
ok(err("[Silk Cloth]prix > 1") == "« .prix » ou « .stock » attendu après l'objet (position 13) @13",
  "erreur : valeur de l'objet manquante " .. err("[Silk Cloth]prix > 1"))
ok(err("[Silk Cloth].cours > 1") == "valeur inconnue « cours » : prix ou stock (position 14) @14",
  "erreur : valeur inconnue " .. err("[Silk Cloth].cours > 1"))
ok(err("[Felcloth].prix > 1") == "objet inconnu : fais un shift-clic dessus (position 1) @1",
  "erreur : objet absent du cache refuse " .. err("[Felcloth].prix > 1"))
ok(err("[Silk Cloth.prix > 1") == "« ] » manquant (position 1) @1", "erreur : crochet non ferme")
ok(err("[Silk Cloth].prix 1s") == "comparaison attendue : < ou > (position 19) @19", "erreur : comparaison manquante")
ok(err("[Silk Cloth].prix > 1s 2") == "texte en trop (position 24) @24", "erreur : texte en trop")
ok(err("[Silk Cloth].prix > 1s2g") == "montant mal écrit : po, puis pa, puis pc (position 23) @23",
  "erreur : montant dans le desordre " .. err("[Silk Cloth].prix > 1s2g"))
ok(err("5 > 3") == "aucun objet dans la Condition (position 1) @1", "erreur : Condition sans objet")
ok(err("[Silk Cloth].stock > é 3") == "caractère inattendu « é » (position 22) @22",
  "erreur : position comptee en caracteres " .. err("[Silk Cloth].stock > é 3"))

---------------------------------------------------------------- Dernier relevé (real scans and Comparison)
-- price and stock of `id` in fixture rows { itemID, lot size, buyout, timeLeft, auctions }, counted independently
local function expected(rows, id)
  local price, stock = nil, 0
  for _, r in ipairs(rows) do
    if r[1] == id then
      local p = math.floor(r[3] / r[2] + 0.5)
      price, stock = math.min(price or p, p), stock + r[2] * r[5]
    end
  end
  return price, stock
end
local T1, T2 = FULLSCAN_1121_2023_TIME, FULLSCAN_1121_2039_TIME
local PRIX, STOCK = A.Parse("[Silk Cloth].prix > 1"), A.Parse("[Silk Cloth].stock > 1")
local function reading(now) -- state, price, stock of Silk Cloth at `now`
  local s, p = A.Evaluate(PRIX, now)
  local _, st = A.Evaluate(STOCK, now)
  return s, p[1].value, st[1].value
end
local state = reading(T2)
ok(state == "stale", "aucun releve : donnees trop vieilles")
M.Ingest(rowsToScan(FULLSCAN_1121_2023), T1, "PvE", "Horde", "Boris")
M.Ingest(rowsToScan(FULLSCAN_1121_2039), T2, "PvE", "Horde", "Boris")
local price, stock = expected(FULLSCAN_1121_2039, 4306)
local s, p, st = reading(T2 + 60)
ok(s == true and p == price and st == stock and price == 197,
  string.format("Dernier releve : notre Scan complet reel, prix %s stock %s (attendus %d, %d)", tostring(p), tostring(st), price, stock))
-- a real Comparison of another player, newer: its second scan
local friend = REAL_COMPARISONS[1]
ok(M.Receive(friend, friend.finish + 60), "Comparaison reelle d'un ami gardee")
s, p, st = reading(friend.finish + 60)
ok(s == true and p == 190 and st == 32592, string.format("Dernier releve : Comparaison plus recente d'un ami, prix %s stock %s",
  tostring(p), tostring(st)))
-- a Neutral one, newer still: kept, ignored
local neutral = { author = "Neutre", realm = friend.realm, faction = "Neutral", start = friend.start + 600,
  finish = friend.finish + 600, items = "4306 3 5 150" }
ok(M.Receive(neutral, neutral.finish + 60), "Comparaison de l'hotel des ventes neutre gardee")
s, p, st = reading(neutral.finish + 60)
ok(p == 190 and st == 32592, "Dernier releve : Comparaison Neutral ignoree")
-- our full scan, newer than the friend's: ours again
local later = friend.finish + 1200
M.Ingest(rowsToScan(FULLSCAN_1121_2023), later, "PvE", "Horde", "Boris")
price, stock = expected(FULLSCAN_1121_2023, 4306)
s, p, st = reading(later + 60)
ok(p == price and st == stock and price ~= 190, "Dernier releve : notre Scan complet plus recent que la Comparaison de l'ami")
ok(reading(later + 86400) == true and reading(later + 86401) == "stale",
  "donnees trop vieilles au-dela de 24 h, pas avant")
-- an item the latest reading does not list: none in sale
local absent = A.Parse("[7080].prix > 1")
local sa, va = A.Evaluate(absent, later + 60)
local _, vs = A.Evaluate(A.Parse("[7080].stock < 1"), later + 60)
ok(sa == "missing" and va[1].value == nil and vs[1].value == 0, "objet absent du Dernier releve : pas en vente, stock 0")
local _, shown = A.Evaluate(A.Parse("1 < [Silk Cloth].stock"), later + 60)
ok(shown[1].value == stock and shown[1].kind == "count", "valeur montree : le cote qui n'est pas un simple nombre")

---------------------------------------------------------------- firing, after full scans (Capture.lua)
-- a full scan of Auctionator: rows { itemID, unit price, auctions } of 1 unit, at time `at`
local function scan(at, rows)
  local data = {}
  for _, r in ipairs(rows) do
    for _ = 1, r[3] do
      local info = {}
      info[3], info[10], info[17] = 1, r[2], r[1]
      data[#data + 1] = { replicateInfo = info, timeLeft = 3 }
    end
  end
  local clock = time
  time = function() return at end
  LISTENERS[Auctionator.FullScan.Events.ScanComplete]:ReceiveEvent(Auctionator.FullScan.Events.ScanComplete, data)
  time = clock
end
VepIndustriesMarketDB = {}
local t = T2
ok(A.Add("Soie chère", "[Silk Cloth].prix > 1s") == 1 and A.Add("Désactivée", "[Silk Cloth].prix > 1s") == 2
  and A.SetEnabled(2, false), "deux Alertes, la seconde desactivee")
local stored = VepIndustriesMarketDB.alerts[1]
ok(stored.name == "Soie chère" and stored.text == "[4306].prix > 1s" and stored.enabled == true and stored.fired == false,
  "Alerte stockee pour le compte : nom, Condition avec l'itemID, active, pas declenchee")
scan(t, { { 4306, 150, 5 } })
ok(#notified == 1 and notified[1] == "Soie chère", "Scan complet : la Condition devient vraie -> Alerte notifiee " .. #notified)
scan(t + 1200, { { 4306, 160, 4 } })
ok(#notified == 1, "Scan complet suivant, toujours vraie : pas de nouvelle notification")
scan(t + 2400, { { 4306, 90, 4 } })
ok(#notified == 1 and stored.fired == false, "Scan complet ou elle est fausse : rearmee, rien de notifie")
scan(t + 3600, { { 4306, 200, 4 } })
ok(#notified == 2 and notified[2] == "Soie chère" and stored.fired == true, "de nouveau vraie : notifiee une seconde fois")
scan(t + 4800, { { 7080, 200, 4 } })
ok(#notified == 2 and stored.fired == true, "objet plus en vente : ni notifiee ni rearmee")
A.Check(t + 4800 + 86401)
ok(#notified == 2 and stored.fired == true, "donnees trop vieilles : ni notifiee ni rearmee")
for _, name in ipairs(notified) do ok(name ~= "Désactivée", "Alerte desactivee jamais notifiee") end

---------------------------------------------------------------- firing, after a Comparison received (Exchange.lua)
VepIndustriesMarketDB = {}
notified = {}
M.Ingest(rowsToScan(FULLSCAN_1121_2023), T1, "PvE", "Horde", "Boris")
M.Ingest(rowsToScan(FULLSCAN_1121_2039), T2, "PvE", "Horde", "Boris")
A.Add("Soie sous 1s95", "[Silk Cloth].prix < 1s95")
A.Add("Soie sous 1s60", "[Silk Cloth].prix < 1s60")
A.Check(T2)
ok(#notified == 0, "notre Scan complet a 197c : rien")
-- a Comparison whispered by a guild member, at time `at`
local function whispered(c, at)
  local clock = time
  time = function() return at end
  for _, msg in ipairs(X.Pack("C", M.Id(c), X.Encode(c))) do fire("CHAT_MSG_ADDON", X.PREFIX, msg, "WHISPER", "Ami Epice") end
  time = clock
end
whispered(neutral, neutral.finish + 60)
ok(#notified == 0 and VepIndustriesMarketDB.comparisons[2] and VepIndustriesMarketDB.comparisons[2].author == "Neutre",
  "Comparaison Neutral recue a 150c : gardee, aucune Alerte")
whispered(friend, friend.finish + 60)
ok(#notified == 1 and notified[1] == "Soie sous 1s95" and #VepIndustriesMarketDB.comparisons == 3,
  "Comparaison reelle d'un ami recue a 190c : Alerte notifiee " .. #notified)
whispered(friend, friend.finish + 120)
ok(#notified == 1, "meme Comparaison recue de nouveau : pas gardee, pas de nouvelle notification")

---------------------------------------------------------------- commands
VepIndustriesMarketDB.alerts = nil
ok(vim("alertes"):find("aucune Alerte", 1, true), "/vim alertes sans Alerte : comment en creer une")
ok(vim("alerte"):find("/vim alerte <nom> : <condition>", 1, true), "/vim alerte sans rien : usage")
local added = vim("alerte Vends la soie : [Silk Cloth].prix > 1s50")
ok(added:find("Alerte 1 « Vends la soie » ajoutée : [Silk Cloth].prix > 1s50", 1, true) and added:find("vraie", 1, true)
  and A.List()[1].text == "[4306].prix > 1s50", "/vim alerte : ajoutee, etat et valeur actuels " .. added)
added = vim("alerte Stock : |cffffffff|Hitem:4306::::::::60:::::|h[Silk Cloth]|h|r.stock > 100000")
ok(added:find("ajoutée", 1, true) and A.List()[2].text == "[4306].stock > 100000", "/vim alerte : objet par shift-clic")
local refused = vim("alerte Mauvaise : [Silk Cloth].prix >")
ok(refused:find("Condition refusée", 1, true) and refused:find("position 20", 1, true) and #A.List() == 2,
  "/vim alerte : Condition invalide refusee avec sa position " .. refused)
ok(vim("alerte Inconnu : [Felcloth].prix > 1"):find("objet inconnu : fais un shift-clic dessus", 1, true) and #A.List() == 2,
  "/vim alerte : objet inconnu refuse")
ok(vim("alerte : [Silk Cloth].prix > 1"):find("/vim alerte <nom>", 1, true) and #A.List() == 2, "/vim alerte sans nom : usage")
A.SetEnabled(2, false)
local before = #said
vim("alertes")
local listed = table.concat(said, "\n", before + 1)
ok(listed:find("2 Alertes", 1, true)
  and listed:find("1. Vends la soie : [Silk Cloth].prix > 1s50 — ", 1, true)
  and listed:find("vraie|r, 1|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t 90|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t", 1, true)
  and listed:find("2. Stock", 1, true) and listed:find("(désactivée)", 1, true) and listed:find("fausse|r, 32592", 1, true),
  "/vim alertes : liste numerotee, etat, valeur en or\n" .. listed)
ok(vim("alerte suppr 1"):find("Alerte « Vends la soie » supprimée", 1, true) and #A.List() == 1
  and A.List()[1].name == "Stock", "/vim alerte suppr 1 : supprimee, la suivante prend sa place")
ok(vim("alerte suppr 9"):find("pas d'Alerte n° 9", 1, true) and #A.List() == 1, "/vim alerte suppr : numero inconnu")
-- the Condition kept as text is parsed again in a new session, without the item cache
local instant = C_Item.GetItemInfoInstant
C_Item.GetItemInfoInstant = nil
ok(A.Parse("[14136].stock > 3") and A.State(A.List()[1], T2 + 60) == false,
  "Condition stockee (itemID) relue sans le cache d'objets du jeu")
C_Item.GetItemInfoInstant = instant

---------------------------------------------------------------- the UI's notifier: chat, banner, sound
local banner
for _, f in ipairs(frames) do if f.frameName == "VepIndustriesMarketAlertBanner" then banner = f end end
before = #said
local first = #timers + 1
local okNotify, e2 = pcall(uiNotify, { { alert = { name = "Vends les essences", text = "[7080].prix > 7g50" },
  values = { { value = 75210, kind = "money" } } } })
ok(okNotify and banner and banner:IsShown() and sounds[#sounds] == 8959 and #said == before + 1
  and lastSaid():find("Vends les essences", 1, true) and lastSaid():find("[Essence of Water].prix > 7g50", 1, true),
  "notificateur de l'UI : ligne dans le chat, bandeau affiche, son " .. tostring(e2) .. " " .. lastSaid())
for k = first, #timers do timers[k]() end
ok(not banner:IsShown(), "bandeau masque apres quelques secondes")
