-- Alertes (Alerts.lua, #67): Conditions parsed; evaluated on the Dernier relevé of real full scans and of a real
-- Comparison received; fired once through a fake notifier after a full scan (Capture.lua) and a Comparison received
-- in game (Exchange.lua); /vim alerte, /vim alertes, /vim alerte suppr; the Alertes tab of the /vim window.
dofile("fixtures/realdata.lua")
dofile("fixtures/fullscan.lua")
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
-- the game's shift-click (ChatFrameUtil.InsertLink) and the hooks the addon sets on it
local hooks = {}
ChatFrameUtil.InsertLink = function() end
hooksecurefunc = function(t, name, fn) if t == ChatFrameUtil then hooks[name] = fn end end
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
ok(err("[Silk Cloth]prix > 1") == "« .prix », « .stock »... attendu après l'objet (position 13) @13",
  "erreur : valeur de l'objet manquante " .. err("[Silk Cloth]prix > 1"))
ok(err("[Silk Cloth].cours > 1") == "valeur inconnue « cours » : prix, stock, ventes, verdict, tendance ou valeur (position 14) @14",
  "erreur : valeur inconnue " .. err("[Silk Cloth].cours > 1"))
ok(err("[Felcloth].prix > 1") == "objet inconnu : fais un shift-clic dessus (position 1) @1",
  "erreur : objet absent du cache refuse " .. err("[Felcloth].prix > 1"))
ok(err("[Silk Cloth.prix > 1") == "« ] » manquant (position 1) @1", "erreur : crochet non ferme")
ok(err("[Silk Cloth].prix 1s") == "comparaison attendue : <, >, <=, >= ou = (position 19) @19", "erreur : comparaison manquante")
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
  and listed:find("1. Vends la soie (Formule libre) — ", 1, true)
  and listed:find("    Prix de Silk Cloth > 1 pa 50 pc : vraie (1 pa 90 pc).", 1, true)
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
local EXPLAINED = "Essence of Water est passée au-dessus de 7 po 50 pa (7 po 52 pa)."
local okNotify, e2 = pcall(uiNotify, { { alert = { name = "Vends les essences", text = "[7080].prix > 7g50" },
  values = { { value = 75210, kind = "money" } }, text = EXPLAINED } })
ok(okNotify and banner and banner:IsShown() and sounds[#sounds] == 8959 and #said == before + 1
  and lastSaid():find("Vends les essences", 1, true) and lastSaid():find(EXPLAINED, 1, true),
  "notificateur de l'UI : ligne dans le chat avec l'Explication, bandeau affiche, son " .. tostring(e2) .. " " .. lastSaid())
for k = first, #timers do timers[k]() end
ok(not banner:IsShown(), "bandeau masque apres quelques secondes")

---------------------------------------------------------------- formulas (#69): values of Market.Report, operators
VepIndustriesMarketDB = {}
local NOW = time()
-- a trend of +15 % in the history (Auctionator days 2515 -> 2516)
FAKE["900001"] = { { rawDay = "2515", minSeen = 100, available = 100 }, { rawDay = "2516", minSeen = 115, available = 100 } }
M.Ingest({ [14136] = { tier(300000, 1, 2, 3) }, [7080] = { tier(40000, 1, 20, 3) }, [4306] = { tier(100, 1, 50, 3) },
  [900001] = { tier(115, 1, 3, 3) } }, NOW - 3600, "PvE", "Horde", "Boris")
-- state, value and kind of the first comparison of `text`, or the parse error
local function first(text, now)
  local c, msg = A.Parse(text)
  if not c then return msg end
  local s1, v = A.Evaluate(c, now or NOW)
  return s1, v[1].value, v[1].kind
end
local function is(text, state1, value1)
  local s1, v1 = first(text)
  return s1 == state1 and v1 == value1
end
ok(is("[4306].prix + 2 * 3 > 0", true, 106) and is("([4306].prix + 2) * 3 > 0", true, 306)
  and is("[4306].prix - 10 - 20 > 0", true, 70) and is("[4306].prix / 4 / 5 > 0", true, 5)
  and is("(([4306].prix)) > 0", true, 100), "formules : priorites, gauche a droite, parentheses")
ok(is("[4306].prix × 2 ÷ 4 ≥ 50", true, 50) and is("[4306].prix × 2 ÷ 4 ≤ 49", false, 50) and is("-[4306].prix < 0", true, -100),
  "formules : operateurs unicode × ÷ ≤ ≥, moins unaire")
ok(is("[4306].stock = 50", true, 50) and is("[4306].stock >= 51", false, 50) and is("[4306].stock <= 50", true, 50)
  and is("[4306].stock >= 50", true, 50) and is("49 < [4306].stock", true, 50), "formules : comparaisons < > <= >= =")
ok(first("[4306].stock > 1 OU [4306].stock > 100 ET [4306].stock > 100") == true
  and first("([4306].stock > 1 ou [4306].stock > 100) Et [4306].stock > 100") == false
  and first("[4306].stock > 1 et [4306].prix > 1") == true and first("[4306].stock > 100 oU [4306].prix > 1") == true,
  "formules : ET prioritaire sur OU, parentheses, insensibles a la casse")
local _, all = A.Evaluate(A.Parse("[4306].stock > 1 ET [4306].prix < 2s OU 3 < [7080].stock"), NOW)
ok(#all == 3 and all[1].value == 50 and all[2].value == 100 and all[2].kind == "money" and all[3].value == 20,
  "formules : une valeur par comparaison, dans l'ordre")
local function where(text) local c, msg, pos = A.Parse(text) return not c and msg .. " @" .. pos or "accepte" end
ok(where("[4306].verdict < Demande") == "le verdict se compare seulement avec = (position 16) @16"
  and where("[4306].verdict = 3") == "un verdict se compare à Demande, Stable ou Saturé (position 16) @16"
  and where("[4306].verdict + 1 = 2") == "un verdict ne se calcule pas : compare-le avec = à Demande, Stable ou Saturé (position 16) @16"
  and where("[4306].prix > Stable") == "un verdict se compare à Demande, Stable ou Saturé (position 13) @13",
  "formules : verdict compare avec autre chose que = ou calcule refuse " .. where("[4306].verdict < Demande"))
ok(where("[4306].verdict = Saturé") == "accepte" and where("demande = [4306].verdict") == "accepte"
  and where("[4306].verdict = SATURE ET [4306].prix > 1") == "accepte", "formules : verdict = Demande / Stable / Saturé")
ok(where("([4306].prix > 1") == "« ) » attendue (position 17) @17" and where("[4306].prix > 1 ET") == "objet ou nombre attendu (position 19) @19"
  and where("[4306].prix > 1 ET ET") == "objet ou nombre attendu (position 20) @20"
  and where("[4306].prix ** 2 > 1") == "objet ou nombre attendu (position 14) @14",
  "formules : erreurs avec position " .. where("([4306].prix > 1"))
-- the example of the spec, on known Dernier relevés: Robe 30g, Essence of Water 4g
local ROBE = "[Robe of Winter Night].prix * 0.95 - 4 * [Essence of Water].prix - 15g < 0"
local robe = A.Parse(ROBE)
local rs, rv = A.Evaluate(robe, NOW)
ok(robe.text == "[14136].prix * 0.95 - 4 * [7080].prix - 15g < 0" and rs == true and rv[1].value == -25000
  and rv[1].kind == "money", "exemple robe / essences : 30g x 0,95 - 4 x 4g - 15g = -2g50 < 0 " .. tostring(rv[1].value))
-- the trend of the history, in %
ok(is("[900001].tendance = 15", true, 15), "tendance en % : +15 % -> 15 " .. tostring(select(2, first("[900001].tendance = 15"))))
local ts = first("[7080].tendance > 0")
local vs1 = first("[7080].verdict = Stable")
local ves = first("[7080].ventes > 0")
ok(ts == "unreliable" and vs1 == "unreliable" and ves == "unreliable",
  "sans historique ni ventes estimees : tendance, verdict, ventes -> donnees insuffisantes")
-- /vim alertes: the formula's value in gold when an amount
VepIndustriesMarketDB.alerts = nil
A.Add("Robe pas rentable", ROBE)
A.Add("Essences", "[Essence of Water].prix > 3g ET [Essence of Water].stock > 10")
before = #said
vim("alertes")
listed = table.concat(said, "\n", before + 1)
ok(listed:find("1. Robe pas rentable (Formule libre) — ", 1, true)
  and listed:find("Prix de Robe of Winter Night × 0,95 - 4 × prix de Essence of Water - 15 po < 0 : vraie (-2 po 50 pa).", 1, true)
  and listed:find("vraie|r, -2|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t 50|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t", 1, true)
  and listed:find("vraie|r, 4|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t 0|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t · 20", 1, true),
  "/vim alertes : valeur de la formule en or, une valeur par comparaison\n" .. listed)
-- the essences dearer: the formula turns positive, false
M.Ingest({ [14136] = { tier(300000, 1, 2, 3) }, [7080] = { tier(30000, 1, 20, 3) } }, NOW - 1800, "PvE", "Horde", "Boris")
rs, rv = A.Evaluate(robe, NOW)
ok(rs == false and rv[1].value == 15000, "exemple robe / essences : Essence a 3g -> +1g50, fausse")

-- ventes, verdict, tendance, valeur on real full scans replayed (as in ui.test.lua): equal to Market.Report's. Soul
-- Dust (11083): 863 sold over the real pair, an Auctionator history
VepIndustriesMarketDB = {}
notified = {}
local function dayAt(day, sec) return DAY0 + day * 86400 + sec end
local function pair(day)
  M.Ingest(rowsToScan(FULLSCAN), dayAt(day, 72000), "PvE", "Horde", "Boris")
  M.Ingest(rowsToScan(FULLSCAN_1121_2023), dayAt(day, 75600), "PvE", "Horde", "Boris")
end
pair(TODAY - 3)
local soon = dayAt(TODAY - 3, 75600) + 60
local low = M.Report(11083)
local us, uv = first("[11083].ventes > 0", soon)
ok(low.confidence == "low" and low.estimatedSalesPerDay and us == "unreliable" and uv == low.estimatedSalesPerDay,
  "ventes estimees sur un seul jour (non fiables) : donnees insuffisantes, valeur montree " .. tostring(us))
ok(first("[11083].valeur > 0", soon) == "unreliable" and first("[11083].verdict = Stable", soon) == "unreliable"
  and first("[11083].prix > 0 ET [11083].ventes > 0", soon) == "unreliable",
  "valeur et verdict non fiables, et toute Condition qui s'en sert : donnees insuffisantes")
A.Add("Soul Dust vendue", "[11083].ventes > 0")
A.Add("Soul Dust invendue", "[11083].ventes < 0")
VepIndustriesMarketDB.alerts[1].fired = true
A.Check(soon)
ok(#notified == 0 and VepIndustriesMarketDB.alerts[1].fired == true and VepIndustriesMarketDB.alerts[2].fired == false,
  "donnees insuffisantes : ni declenchee ni rearmee")
pair(TODAY - 1)
local r = M.Report(11083)
local LABELS = { demand = "Demande", stable = "Stable", saturated = "Saturé" }
local vs, vv = first("[11083].ventes > 0")
local gs, gv, gk = first("[11083].valeur > 0")
local ds, dv = first("[11083].verdict = " .. LABELS[r.verdict])
local ts2, tv = first("[11083].tendance > -1000")
ok(r.confidence == "high" and vs == true and vv == r.estimatedSalesPerDay and gs == true and gv == r.goldPerDay
  and gk == "money" and ds == true and dv == r.verdict and ts2 == true
  and tv == math.floor(r.trend.price * 10000 + 0.5) / 100,
  string.format("ventes fiables : ventes %s, valeur %s, verdict %s, tendance %s egales a Market.Report", tostring(vv),
    tostring(gv), tostring(dv), tostring(tv)))
local other = r.verdict == "demand" and "Stable" or "Demande"
ok(first("[11083].verdict = " .. other) == false, "verdict different : fausse")
A.Check(NOW)
ok(#notified == 0 and VepIndustriesMarketDB.alerts[1].fired == true and VepIndustriesMarketDB.alerts[2].fired == false,
  "ventes fiables : deja declenchee, pas de nouvelle notification")

---------------------------------------------------------------- the Alertes tab of the /vim window (#70)
VepIndustriesMarketDB = {}
M.Ingest({ [14136] = { tier(300000, 1, 2, 3) }, [7080] = { tier(40000, 1, 20, 3) } }, NOW - 3600, "PvE", "Horde", "Boris")
local P = GM.AlertsPanel
local okTab, e3 = pcall(function() GM.ToggleWindow(true); P.tab:Click() end)
ok(okTab, "onglet Alertes ouvert " .. tostring(e3))
-- typing in the Condition field: the game calls OnTextChanged at each keystroke
local function typed(text)
  P.condition:SetText(text)
  rawget(P.condition, "OnTextChanged")(P.condition, true)
  return P.live.text or ""
end
local GOLD, SILVER = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t", "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
local live1 = typed("[Essence of Water].prix > 3g")
local live2 = typed("[Essence of Water].prix > 5g")
local live3 = typed("[Essence of Water].prix >")
ok(live1:find("vraie|r, 4" .. GOLD .. " 0" .. SILVER, 1, true) and live2:find("fausse|r, 4" .. GOLD, 1, true)
  and live3:find("objet ou nombre attendu (position 26)", 1, true),
  "onglet : la valeur et l'etat suivent la saisie, l'erreur s'affiche\n" .. live1 .. "\n" .. live2 .. "\n" .. live3)
P.name:SetText("Mauvaise")
P.add:Click()
ok(#A.List() == 0 and P.live.text:find("objet ou nombre attendu", 1, true), "onglet : Condition invalide pas ajoutee, erreur affichee")
P.name:SetText("")
typed("[Essence of Water].prix > 3g")
P.add:Click()
ok(#A.List() == 0 and P.live.text:find("donne un nom", 1, true), "onglet : Alerte sans nom pas ajoutee")
P.name:SetText("Essences")
P.add:Click()
local a1 = A.List()[1]
ok(#A.List() == 1 and a1.name == "Essences" and a1.text == "[7080].prix > 3g" and a1.enabled and P.name.text == ""
  and P.condition.text == "", "onglet : Ajouter stocke l'Alerte et vide les champs")
ok(P.rows[1].title.text:find("1. Essences — ", 1, true) and P.rows[1].title.text:find("vraie", 1, true)
  and P.rows[1].text.text:find("Prix de Essence of Water > 3 po : vraie (4 po).", 1, true) and P.rows[1].check.checked == true
  and P.rows[2].check:IsShown() == false, "onglet : la liste montre l'Alerte, son etat et sa Condition")
-- the example
P.example:Click()
ok(P.name.text == "Robe ou essences"
  and P.condition.text == "[Robe of Winter Night].prix * 0.95 - 4 * [Essence of Water].prix - 15g < 0"
  and P.live.text:find("vraie|r, -2" .. GOLD .. " 50" .. SILVER, 1, true), "onglet : exemple robe ou essences charge, valeur calculee " .. P.live.text)
P.add:Click()
ok(#A.List() == 2 and A.List()[2].text == "[14136].prix * 0.95 - 4 * [7080].prix - 15g < 0", "onglet : exemple ajoute")
-- Modifier: the fields take the Alerte, Enregistrer changes it in place
P.rows[1].edit:Click()
ok(P.name.text == "Essences" and P.condition.text == "[Essence of Water].prix > 3g" and P.add.text == "Enregistrer"
  and P.cancel:IsShown(), "onglet : Modifier remplit les champs")
P.name:SetText("Essences chères")
typed("[Essence of Water].prix >")
P.add:Click()
ok(A.List()[1].text == "[7080].prix > 3g" and A.List()[1].name == "Essences", "onglet : modification invalide refusee, Alerte inchangee")
typed("[Essence of Water].prix > 5g")
P.add:Click()
ok(#A.List() == 2 and A.List()[1].name == "Essences chères" and A.List()[1].text == "[7080].prix > 5g"
  and P.add.text == "Ajouter" and not P.cancel:IsShown(), "onglet : Enregistrer modifie l'Alerte a sa place")
-- the active box
P.rows[2].check:SetChecked(false)
P.rows[2].check:Click()
ok(A.List()[2].enabled == false and P.rows[2].title.text:find("désactivée", 1, true), "onglet : case decochee -> Alerte desactivee")
P.rows[2].check:SetChecked(true)
P.rows[2].check:Click()
ok(A.List()[2].enabled == true, "onglet : case cochee -> Alerte active")
-- Supprimer
P.rows[1].delete:Click()
ok(#A.List() == 1 and A.List()[1].name == "Robe ou essences" and P.rows[1].title.text:find("1. Robe ou essences", 1, true)
  and not P.rows[2].check:IsShown(), "onglet : Supprimer retire l'Alerte de la liste")
-- shift-click on an item while the Condition field has the focus: its link inserted, the value computed
typed("")
P.condition.focus = true
hooks.InsertLink("|cffffffff|Hitem:7080::::::::60:::::|h[Essence of Water]|h|r")
P.condition.focus = false
hooks.InsertLink("|cffffffff|Hitem:14136::::::::60:::::|h[Robe of Winter Night]|h|r")
ok(P.condition.text == "|cffffffff|Hitem:7080::::::::60:::::|h[Essence of Water]|h|r",
  "onglet : shift-clic insere le lien dans le champ qui a le focus, seulement lui")
local live4 = typed(P.condition.text .. ".stock > 10")
ok(live4:find("vraie|r, 20", 1, true), "onglet : lien insere puis valeur saisie -> valeur calculee " .. live4)
-- /vim alerte while the tab shows: the list follows
vim("alerte Robe chère : [Robe of Winter Night].prix > 20g")
ok(P.rows[2].title.text and P.rows[2].title.text:find("2. Robe chère", 1, true), "onglet : Alerte ajoutee par commande listee")
local okBack, e4 = pcall(function() GM.ShowTab("trend"); GM.ShowItem(7080, true) end)
ok(okBack, "retour a l'onglet Tendance " .. tostring(e4))


---------------------------------------------------------------- Crafter ou vendre, Explication, Alerte robe (#75)
for id, name in pairs({ [14048] = "Bolt of Runecloth", [14256] = "Felcloth", [12808] = "Essence of Undeath",
  [14341] = "Rune Thread" }) do NAMES[name], IDS[id] = id, name end
-- the Alerte robe: added once at the first load, not again after it is deleted
VepIndustriesMarketDB = {}
fire("ADDON_LOADED", "VepIndustriesMarket")
local seeded = A.List()[1]
ok(#A.List() == 1 and seeded.name == "Robe of Winter Night ou ses ingrédients" and seeded.type == "craft"
  and seeded.enabled == true and seeded.craft.item == 14136 and #seeded.craft.ingredients == 5
  and seeded.text == "[14136].prix * 0.95 - 10 * [14048].prix - 12 * [14256].prix - 4 * [12808].prix - 4 * [7080].prix"
    .. " - 1 * [14341].prix > 0", "Alerte robe creee active au premier chargement : " .. tostring(seeded and seeded.text))
fire("ADDON_LOADED", "VepIndustriesMarket")
ok(#A.List() == 1 and A.Seed() == 0, "Alerte robe pas recreee au chargement suivant")
A.Remove(1)
fire("ADDON_LOADED", "VepIndustriesMarket")
ok(#A.List() == 0, "Alerte robe supprimee : pas recreee")
local seeds = VepIndustriesMarketDB.alertSeeds
VepIndustriesMarketDB = { alertSeeds = seeds }
A.Seed()
ok(#A.List() == 0, "drapeau garde dans la sauvegarde : liste vide, pas recreee")

-- known Dernier relevés: Robe 48 po; Bolt, Felcloth 1 po 50 pa, Undeath 2 po, Water 1 po 50 pa, Rune Thread 90 pa:
-- ingredients 479000 c, the Robe brings 480000 x 0.95 = 456000 c: -2 po 30 pa, sell
VepIndustriesMarketDB = {}
notified = {}
local function readings(at, bolt, robe)
  local items = { [14048] = { tier(bolt, 1, 50, 3) }, [14256] = { tier(15000, 1, 50, 3) }, [12808] = { tier(20000, 1, 9, 3) },
    [7080] = { tier(15000, 1, 9, 3) }, [14341] = { tier(9000, 1, 9, 3) } }
  if robe then items[14136] = { tier(robe, 1, 2, 3) } end
  M.Ingest(items, at, "PvE", "Horde", "Boris")
end
A.Seed()
local robeAlert = A.List()[1]
local t0 = NOW - 20 * 3600
readings(t0, 15000, 480000)
local cs, cv = A.State(robeAlert, t0 + 60)
ok(cs == "sell" and cv[1].value == -23000 and cv[1].kind == "money", "crafter ou vendre : marge -2 po 30 pa -> vendre " .. tostring(cv[1].value))
A.Check(t0 + 60)
local SELL = "Vends tes ingrédients : une Robe of Winter Night (48 po) rapporte 2 po 30 pa de moins que ses ingrédients vendus séparément."
ok(#notified == 1 and notified[1] == robeAlert.name and robeAlert.last == "sell", "premier calcul : vendre, annonce")
ok(A.Explain(robeAlert, t0 + 60) == SELL, "Explication vendre : " .. A.Explain(robeAlert, t0 + 60))
readings(t0 + 1800, 15000, 480000)
A.Check(t0 + 1860)
ok(#notified == 1, "toujours vendre : pas de nouvelle annonce")
-- Bolt at 86 pa: ingredients 415000 c, +4 po 10 pa, craft
readings(t0 + 3600, 8600, 480000)
local fired = A.Check(t0 + 3660)
local CRAFT = "Crafte la Robe of Winter Night : elle rapporte 4 po 10 pa de plus que ses ingrédients."
ok(#notified == 2 and robeAlert.last == "craft" and fired[1].state == "craft" and fired[1].values[1].value == 41000
  and fired[1].text == CRAFT, "bascule vers crafter : annoncee avec son Explication " .. tostring(fired[1] and fired[1].text))
readings(t0 + 5400, 8600, 480000)
A.Check(t0 + 5460)
ok(#notified == 2, "toujours crafter : pas de nouvelle annonce")
-- the Robe not listed: pas en vente, nothing changes
readings(t0 + 7200, 8600, nil)
A.Check(t0 + 7260)
ok(#notified == 2 and robeAlert.last == "craft" and A.State(robeAlert, t0 + 7260) == "missing"
  and A.Explain(robeAlert, t0 + 7260) == "Crafter ou vendre la Robe of Winter Night : pas en vente (Robe of Winter Night).",
  "objet fabrique pas en vente : ni annonce ni bascule " .. A.Explain(robeAlert, t0 + 7260))
-- readings too old (an ingredient without a recent Dernier relevé nor fixed price): données trop vieilles
readings(t0 + 9000, 15000, 480000)
A.Check(t0 + 9000 + 86401)
local staleText = A.Explain(robeAlert, t0 + 9000 + 86401)
ok(#notified == 2 and robeAlert.last == "craft" and A.State(robeAlert, t0 + 9000 + 86401) == "stale"
  and staleText:find("^Crafter ou vendre la Robe of Winter Night : données trop vieilles %(Robe of Winter Night, Bolt of Runecloth"),
  "releves trop vieux : donnees trop vieilles, ni annonce ni bascule " .. staleText)
-- back to sell: announced again
A.Check(t0 + 9060)
ok(#notified == 3 and notified[3] == robeAlert.name and robeAlert.last == "sell", "retour a vendre : annonce dans l'autre sens")
-- a fixed price: the ingredient no longer read at the auction house
local fixed = A.Save({ name = "Robe, essences du vendeur", type = "craft", craft = { item = 14136, ingredients = {
  { item = 7080, qty = 4, price = 10000 }, { item = 14341, qty = 1 } } } })
local fa = A.List()[fixed]
local fs1, fv1 = A.State(fa, t0 + 9060)
readings(t0 + 10800, 15000, 480000)
VepIndustriesMarketDB.fullScan.items[7080] = nil -- Essence of Water no longer in sale
local fs2, fv2 = A.State(fa, t0 + 10860)
ok(fa.text == "[14136].prix * 0.95 - 4 * 1po - 1 * [14341].prix > 0" and fs1 == "craft" and fv1[1].value == 456000 - 40000 - 9000
  and fs2 == "craft" and fv2[1].value == fv1[1].value, "prix fixe : ingredient lu a son prix fixe, meme absent de l'HV " .. fa.text)
ok(A.State(fa, t0 + 10860 + 86401) == "stale", "prix fixe : les autres objets restent soumis au Dernier releve")
ok(select(2, A.Save({ name = "x", type = "craft", craft = { item = 14136, ingredients = {} } })) == "ajoute au moins un ingrédient"
  and select(2, A.Save({ name = "x", type = "craft", craft = { ingredients = { { item = 7080, qty = 1 } } } })) == "choisis l'objet fabriqué (shift-clic)"
  and select(2, A.Save({ name = "x", type = "craft", craft = { item = 14136, ingredients = { { item = 7080, qty = 1.5 } } } }))
    == "ingrédient 1 : quantité invalide (un nombre entier, ex. 4)", "crafter ou vendre : recette incomplete refusee en francais")

-- Seuil: Explication for each state, the same result as the equivalent formula
VepIndustriesMarketDB = {}
M.Ingest({ [7080] = { tier(78000, 1, 20, 3) }, [4306] = { tier(100, 1, 50, 3) } }, NOW - 3600, "PvE", "Horde", "Boris")
local function seuil(lines, note)
  local i = A.Save({ name = "Seuil", type = "threshold", lines = lines, note = note })
  return A.List()[i]
end
local up = seuil({ { item = 7080, field = "prix", cmp = ">", value = 75000 } })
local down = seuil({ { item = 7080, field = "prix", cmp = "<", value = 75000 } })
ok(up.text == "[7080].prix > 7po50pa" and A.State(up, NOW) == true and A.State(down, NOW) == false,
  "Seuil construit par champs -> Condition " .. up.text)
ok(A.Explain(up, NOW) == "Essence of Water est passée au-dessus de 7 po 50 pa (7 po 80 pa)."
  and A.Explain(down, NOW) == "Essence of Water n'est pas en dessous de 7 po 50 pa (7 po 80 pa).",
  "Explication Seuil vraie / fausse : " .. A.Explain(up, NOW) .. " / " .. A.Explain(down, NOW))
local both = seuil({ { item = 7080, field = "stock", cmp = ">", value = 10 },
  { item = 4306, field = "prix", cmp = "=", value = 100, join = "ou" } }, "  pour mes sacs  ")
ok(A.Explain(both, NOW) == "Le stock de Essence of Water est passé au-dessus de 10 (20) ou Silk Cloth est à 1 pa (1 pa)."
  and both.note == "pour mes sacs", "Explication Seuil a deux lignes OU, note perso gardee : " .. A.Explain(both, NOW))
ok(A.Explain(up, NOW + 86400) == "Essence of Water au-dessus de 7 po 50 pa : données trop vieilles.",
  "Explication Seuil sans donnees recentes : " .. A.Explain(up, NOW + 86400))
local verdictLine = seuil({ { item = 7080, field = "verdict", cmp = "=", value = "demand" } })
ok(A.Explain(verdictLine, NOW) == "Le verdict de Essence of Water égal à Demande : données insuffisantes.",
  "Explication Seuil verdict non fiable : " .. A.Explain(verdictLine, NOW))
ok(select(2, A.Save({ name = "x", type = "threshold", lines = { { item = 7080, field = "verdict", cmp = ">", value = "demand" } } }))
    == "le verdict se compare avec « égal à »"
  and select(2, A.Save({ name = "x", type = "threshold", lines = { { field = "prix", cmp = ">", value = 1 } } }))
    == "choisis un objet (shift-clic)", "Seuil incomplet refuse en francais")
-- Formule libre: the formula rewritten with the names, its state and values
local formula = A.List()[A.Add("Formule", "[Essence of Water].prix * 2 >= 15g ET [4306].stock < 100", "à revoir")]
ok(A.Explain(formula, NOW) == "Prix de Essence of Water × 2 ≥ 15 po ET stock de Silk Cloth < 100 : vraie (15 po 60 pa · 50)."
  and formula.note == "à revoir", "Explication Formule libre vraie, note gardee : " .. A.Explain(formula, NOW))
ok(A.Explain(formula, NOW + 86400) == "Prix de Essence of Water × 2 ≥ 15 po ET stock de Silk Cloth < 100 : données trop vieilles.",
  "Explication Formule libre sans donnees recentes : " .. A.Explain(formula, NOW + 86400))
A.Update(#A.List(), "Formule", "[4306].stock > 100", "à revoir")
ok(A.List()[#A.List()].note == "à revoir" and A.Explain(A.List()[#A.List()], NOW)
  == "Stock de Silk Cloth > 100 : fausse (50).", "Formule libre modifiee : note gardee, Explication fausse")
-- names the game has not loaded yet: "objet <id>"
ok(A.ItemName(999999) == "objet 999999", "nom pas encore charge : objet <id>")
-- /vim alertes, the tab's rows (text and hover) show the Explication and the note
before = #said
vim("alertes")
listed = table.concat(said, "\n", before + 1)
ok(listed:find("2. Seuil (Seuil) — ", 1, true) and listed:find("Essence of Water n'est pas en dessous de 7 po 50 pa (7 po 80 pa).", 1, true)
  and listed:find("Note : pour mes sacs", 1, true), "/vim alertes : type, Explication et note\n" .. listed)
GM.ShowTab("alerts")
local tip = {}
local addLine = GameTooltip.AddLine
GameTooltip.AddLine = function(_, text) tip[#tip + 1] = text end
local okHover, e5 = pcall(rawget(P.rows[3].hover, "OnEnter"), P.rows[3].hover)
GameTooltip.AddLine = addLine
ok(okHover and P.rows[1].text.text:find("Essence of Water est passée au-dessus de 7 po 50 pa", 1, true)
  and table.concat(tip, "\n"):find("Note : pour mes sacs", 1, true) and table.concat(tip, "\n"):find("Silk Cloth est à 1 pa", 1, true),
  "onglet : Explication dans la ligne, Explication et note au survol " .. tostring(e5) .. "\n" .. table.concat(tip, "\n"))
