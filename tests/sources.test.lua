-- Sources (#85): the Prix du moment merged from every source (Market.LastReading), its source and age (Sources.Label),
-- the Alertes reading it, /vim status's Sources line, the tooltip and the window. #86: VIM's full scans and
-- Comparisons, Auctionator's day as a fallback. #87: TradeSkillMaster (its public API over its real values).
dofile("fixtures/realdata.lua")
dofile("fixtures/tsm.lua")
local NAMES = { [4306] = "Silk Cloth", [7080] = "Essence of Water", [14136] = "Robe of Winter Night" }
C_Item.GetItemNameByID = function(id) return NAMES[id] end
VepIndustriesMarketDB = {}
local okLoad, e = pcall(loadAddon)
ok(okLoad, "chargement des fichiers de l'addon " .. tostring(e))
fire("ADDON_LOADED", "VepIndustriesMarket")
fire("PLAYER_LOGIN")
local GM = VepIndustriesMarket
local M, S, A = GM.Market, GM.Sources, GM.Alerts
local NOW = time() -- TODAY, 01:00
local DAY_START = DAY0 + TODAY * 86400
local function vim(text) SlashCmdList.VEPINDUSTRIESMARKET(text) return lastSaid() end

---------------------------------------------------------------- ages and labels
ok(S.Age(30) == "à l'instant" and S.Age(720) == "il y a 12 min" and S.Age(3 * 3600 + 5) == "il y a 3 h"
  and S.Age(2 * 86400 + 60) == "il y a 2 j", "age : a l'instant, minutes, heures, jours")

---------------------------------------------------------------- the Prix du moment (Market.LastReading)
-- Silk Cloth (4306) in the real Auctionator history: day TODAY 120c, 23491 listed; day TODAY - 1 90c, 46558
local r = M.LastReading(4306, "Horde", NOW)
ok(r and r.source == "auctionator" and r.price == 120 and r.stock == 23491 and r.time == DAY_START
  and S.Label(r, NOW) == "Auctionator, aujourd'hui", "sans Scan complet : la journee Auctionator du jour, son age "
  .. tostring(r and S.Label(r, NOW)))
r = M.LastReading(4306, "Horde", NOW + 86400)
ok(r.source == "auctionator" and r.price == 120 and S.Label(r, NOW + 86400) == "Auctionator, hier",
  "le lendemain : la derniere journee Auctionator, d'hier " .. S.Label(r, NOW + 86400))
r = M.LastReading(4306, "Horde", NOW - 86400)
ok(r.price == 90 and r.stock == 46558, "releve a une date passee : les journees Auctionator suivantes ignorees")
ok(M.LastReading(900001, "Horde", NOW) == nil, "ni Scan complet ni historique : aucun releve, sans erreur")

-- our full scan 2 h ago: of an exact time and under 24 h, it beats Auctionator's day
M.Ingest({ [4306] = { tier(150, 1, 40, 3) }, [900003] = { tier(500, 1, 2, 3) } }, NOW - 7200, "PvE", "Horde", "Boris")
r = M.LastReading(4306, "Horde", NOW)
ok(r.source == "scan" and r.price == 150 and r.stock == 40 and r.time == NOW - 7200
  and S.Label(r, NOW) == "Scan complet, il y a 2 h", "Scan complet de 2 h : il gagne sur Auctionator " .. S.Label(r, NOW))
-- a friend's Comparison, newer: the most recent of an exact time wins, its author named
ok(M.Receive({ author = "Ami Epice", realm = "PvE", faction = "Horde", start = NOW - 3000, finish = NOW - 720,
  items = "4306 2 30 140" }, NOW), "Comparaison d'un ami gardee")
r = M.LastReading(4306, "Horde", NOW)
ok(r.source == "friend" and r.price == 140 and r.stock == 30 and r.detail == "Ami Epice"
  and S.Label(r, NOW) == "Comparaison de Ami Epice, il y a 12 min",
  "Comparaison d'un ami plus recente : elle gagne, son auteur et son age " .. S.Label(r, NOW))
-- the Horde's readings don't tell the Alliance's auction house: Auctionator's day for it
ok(M.LastReading(4306, "Alliance", NOW).source == "auctionator", "autre faction : pas nos releves de la Horde")

-- the fallback only past 24 h: a scan exactly 24 h old still counts, one second more and Auctionator's day takes over
VepIndustriesMarketDB = {}
M.Ingest({ [4306] = { tier(150, 1, 40, 3) }, [900003] = { tier(500, 1, 2, 3) } }, NOW - 86400, "PvE", "Horde", "Boris")
ok(M.LastReading(4306, "Horde", NOW).source == "scan" and M.LastReading(4306, "Horde", NOW + 1).source == "auctionator",
  "repli Auctionator seulement sans releve de moins de 24 h")
-- without Auctionator's day for the item: the old scan stays its reading, too old for an Alerte
r = M.LastReading(900003, "Horde", NOW + 1)
ok(r.source == "scan" and r.time == NOW - 86400 and r.price == 500, "sans journee Auctionator : le releve trop vieux reste")
-- an Auctionator day older than our old scan: the scan, the most recent
VepIndustriesMarketDB = {}
M.Ingest({ [4306] = { tier(150, 1, 40, 3) } }, DAY_START + 3 * 86400, "PvE", "Horde", "Boris")
ok(M.LastReading(4306, "Horde", DAY_START + 5 * 86400).source == "scan",
  "rien de frais : le plus recent des releves, ici notre Scan complet plus recent que la journee Auctionator")

---------------------------------------------------------------- Alertes on the Prix du moment
VepIndustriesMarketDB = {}
M.Ingest({ [4306] = { tier(150, 1, 40, 3) }, [7080] = { tier(78000, 1, 20, 3) } }, NOW - 86400 - 60, "PvE", "Horde",
  "Boris")
local silkI = A.Add("Soie", "[4306].prix > 1s")
local silk = A.List()[silkI]
local st, values = A.State(silk, NOW)
ok(st == true and values[1].value == 120, "Alerte prix sans Scan recent, avec Auctionator du jour : evaluee (120c), "
  .. "plus donnees trop vieilles " .. tostring(st))
ok(A.Explain(silk, NOW) == "Prix de Silk Cloth > 1 pa : vraie (1 pa 20 pc). Source : Auctionator, aujourd'hui.",
  "Explication : la source nommee quand ce n'est pas un scan VIM " .. A.Explain(silk, NOW))
local water = A.List()[A.Add("Eau", "[7080].prix > 7g")]
ok(A.State(water, NOW) == "stale" and A.Explain(water, NOW)
  == "Prix de Essence of Water > 7 po : données trop vieilles.", "sans journee Auctionator : donnees trop vieilles "
  .. A.Explain(water, NOW))
local bothI = A.Add("Deux", "[4306].prix > 1s ET [7080].stock > 1")
local both = A.List()[bothI]
ok(A.Explain(both, NOW) == "Prix de Silk Cloth > 1 pa ET stock de Essence of Water > 1 : données trop vieilles."
  .. " Sources : Silk Cloth : Auctionator, aujourd'hui.", "Explication : la source nommee par objet quand elle en lit "
  .. "plusieurs " .. A.Explain(both, NOW))
M.Ingest({ [4306] = { tier(150, 1, 40, 3) }, [7080] = { tier(79000, 1, 20, 3) } }, NOW - 60, "PvE", "Horde", "Boris")
ok(A.Explain(water, NOW) == "Prix de Essence of Water > 7 po : vraie (7 po 90 pa).",
  "Explication sur notre Scan complet : pas de source nommee " .. A.Explain(water, NOW))

---------------------------------------------------------------- tooltip and window
local lines = {}
GameTooltip.AddDoubleLine = function(_, a, b) lines[#lines + 1] = a .. " || " .. b end
GameTooltip.AddLine = function(_, a) lines[#lines + 1] = a end
local function tooltipOf(id)
  for k in pairs(lines) do lines[k] = nil end
  local okCall, err = pcall(TOOLTIP_POST_CALL, GameTooltip, { id = id })
  return okCall and table.concat(lines, "\n") or tostring(err)
end
VepIndustriesMarketDB = {}
local tip = tooltipOf(4306)
-- label colour: TITLE in src/UI.lua; grey source: TEXT.muted
ok(tip:find("|cffffd100Prix du moment|r || 1|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t 20|TInterface\\MoneyFrame\\"
  .. "UI-CopperIcon:0:0:2:0|t  |cff72b2ffstock|r 23491  |cff9d9d9d(Auctionator, aujourd'hui)|r", 1, true),
  "infobulle : prix du moment, stock et source a cote\n" .. tip)
ok(not tooltipOf(900001):find("Prix du moment", 1, true), "infobulle : pas de prix du moment sans releve")
local okWin, werr = pcall(function()
  SlashCmdList.VEPINDUSTRIESMARKET("item 4306")
end)
local shown
for _, fs in ipairs(fontStrings) do
  local text = rawget(fs, "text")
  if type(text) == "string" and text:find("Prix du moment", 1, true) then shown = text end
end
ok(okWin and shown and shown:find("Prix du moment|r 1|TInterface", 1, true)
  and shown:find("\n|cff9d9d9d(Auctionator, aujourd'hui)|r", 1, true),
  "fenetre : prix du moment, sa source et son age sur la ligne suivante " .. tostring(werr) .. "\n" .. tostring(shown))

---------------------------------------------------------------- /vim status: the Sources line
vim("status")
ok(said[#said - 1]:find("Sources : Auctionator présent", 1, true) and lastSaid():find("Aucun Scan complet", 1, true),
  "/vim status : ligne Sources, Auctionator present " .. said[#said - 1])
local auctionator = Auctionator
Auctionator = nil
vim("status")
ok(said[#said - 1]:find("Auctionator absent", 1, true) and M.LastReading(4306, "Horde", NOW) == nil,
  "/vim status : Auctionator absent, aucun releve sans erreur " .. said[#said - 1])
Auctionator = { Constants = auctionator.Constants, Database = {} }
local okOdd = pcall(M.LastReading, 4306, "Horde", NOW)
vim("status")
ok(okOdd and said[#said - 1]:find("Auctionator format non reconnu", 1, true),
  "/vim status : Auctionator d'un format inattendu, sans erreur " .. said[#said - 1])
Auctionator = auctionator

---------------------------------------------------------------- TradeSkillMaster (#87)
VepIndustriesMarketDB = {}
local X = GM.Exchange
ok(S.TSM(7080) == nil and M.LastReading(7080, "Horde", NOW) == nil and M.Report(7080).tsm == nil,
  "TSM non charge : aucune valeur, sans erreur")
useTSM(TSM_APPDATA)
local t = S.TSM(7080)
ok(t and t.market == 61520 and t.minBuyout == 58050 and t.regionSaleAvg == 62698 and t.regionSoldPerDay == 194.925
  and t.regionSaleRate == 0.671, "TSM : valeur de marche, prix minimum, prix de vente moyen, ventes par jour (194,925) "
  .. "et taux de vente (0,671) de la region lus")
local asked = table.concat(TSM_CALLS, "\n")
ok(asked:find("DBRegionSoldPerDay * 1000 i:7080", 1, true) and asked:find("DBRegionSaleRate * 1000 i:7080", 1, true)
  and asked:find("DBMarket i:7080", 1, true), "TSM : nombres demandes x 1000 (TSM arrondit a l'entier), item i:<id>")
ok(S.TSM(900001) == nil and M.Report(900001).tsm == nil, "objet que TSM ne connait pas : aucune valeur")
useTSM({ [7080] = { DBMarket = 61520 } })
t = S.TSM(7080)
ok(t.market == 61520 and t.minBuyout == nil and t.regionSoldPerDay == nil, "TSM : valeurs absentes laissees vides")
local r1 = M.LastReading(7080, "Horde", NOW)
ok(r1.source == "tsm" and r1.price == 61520 and S.Label(r1, NOW) == "TSM, valeur de marché",
  "sans prix minimum TSM : sa valeur de marche, nommee")
TSM_API = { GetCustomPriceValue = function() error("TSM interne") end }
ok(pcall(S.TSM, 7080) and S.TSM(7080) == nil, "TSM qui leve une erreur : ignore, sans erreur")
useTSM(TSM_APPDATA)

-- the Prix du moment: TSM's minimum buyout, after Auctionator's day, before an old reading
local r = M.LastReading(7080, "Horde", NOW)
ok(r.source == "tsm" and r.price == 58050 and r.stock == nil and r.time == nil and S.Label(r, NOW) == "TSM, prix minimum",
  "ni Scan recent ni Auctionator : prix minimum TSM, sans date ni stock " .. S.Label(r, NOW))
ok(M.LastReading(4306, "Horde", NOW).source == "auctionator", "Auctionator du jour avant TSM")
M.Ingest({ [7080] = { tier(75000, 1, 20, 3) }, [14136] = { tier(480000, 1, 2, 3) } }, NOW - 600, "PvE", "Horde", "Boris")
ok(M.LastReading(7080, "Horde", NOW).source == "scan", "Scan complet recent avant TSM")
ok(M.LastReading(7080, "Horde", NOW + 86400).source == "tsm", "Scan complet de plus de 24 h : TSM prend le relais")

-- Alertes: prix on TSM, the four new values
local function eval(text, at)
  local c, err = A.Parse(text)
  if not c then return err end
  local st1, v = A.Evaluate(c, at or NOW + 86400)
  return st1, v[1] and v[1].value, v[1] and v[1].kind
end
local s1, v1 = eval("[7080].prix > 5g")
ok(s1 == true and v1 == 58050, "Alerte prix sur le prix TSM : evaluee " .. tostring(s1))
ok(eval("[7080].stock > 1") == "unreliable", "Alerte stock sans stock (TSM) : donnees insuffisantes")
local ps, pv, pk = eval("[7080].prixRegion > 6g")
local vs, vv, vk = eval("[7080].ventesRegion > 100")
local ts, tv, tk = eval("[7080].tauxVente > 50")
local ms, mv, mk = eval("[7080].prixMarché > 6g")
ok(ps == true and pv == 62698 and pk == "money" and vs == true and vv == 194.925 and vk == "perDay"
  and ts == true and math.abs(tv - 67.1) < 1e-9 and tk == "rate" and ms == true and mv == 61520 and mk == "money",
  string.format("Alertes prixRegion %s, ventesRegion %s, tauxVente %s, prixMarche %s", tostring(pv), tostring(vv),
    tostring(tv), tostring(mv)))
ok(eval("[7080].tauxvente < 50") == false and eval("[900001].prixRegion > 1") == "unreliable"
  and eval("[900001].ventesRegion > 1") == "unreliable", "valeur TSM absente : donnees insuffisantes ; casse indifferente")
ok(A.ValueText(67.1, "rate") == "67,1 %" and A.ValueText(194.925, "perDay") == "194,9/jour", "taux de vente en %")
local seuilI = A.Save({ name = "Région", type = "threshold", lines = { { item = 7080, field = "prixregion", cmp = ">", value = 60000 },
  { item = 7080, field = "tauxvente", cmp = "<", value = 50, join = "ou" } } })
local seuil = A.List()[seuilI]
ok(seuil.text == "[7080].prixRegion > 6po OU [7080].tauxVente < 50" and A.Explain(seuil, NOW)
  == "Le prix de vente moyen dans la région (TSM) de Essence of Water est passé au-dessus de 6 po (6 po 27 pa) ou le "
  .. "taux de vente (TSM) de Essence of Water n'est pas en dessous de 50 % (67,1 %).",
  "Seuil sur des valeurs TSM : Condition et Explication " .. tostring(seuil.text) .. " / " .. A.Explain(seuil, NOW))
local formulaI = A.Add("Marché", "[7080].prixMarche - [7080].prix > 0")
ok(A.Explain(A.List()[formulaI], NOW + 86400) == "Prix marché (TSM) de Essence of Water - prix de Essence of Water > 0 : "
  .. "vraie (34 pa 70 pc). Source : TSM, prix minimum.", "Formule sur TSM : Explication, prix sur TSM nomme "
  .. A.Explain(A.List()[formulaI], NOW + 86400))

-- verdict: VIM's reliable estimated sales first, otherwise TSM's region sales against the Prix du moment's stock
local rep = M.Report(14136) -- fresh scan: 2 listed, 1,729 sold a day in the region: 1,2 day
ok(rep.verdict == "demand" and rep.source == "tsm" and rep.salesPerDay == 1.729,
  "sans ventes VIM fiables : verdict sur les ventes TSM de la region (2 en stock, 1,7/jour) -> demande " .. rep.verdict)
M.Ingest({ [7080] = { tier(75000, 1, 20, 3) }, [14136] = { tier(480000, 1, 20, 3) } }, NOW - 300, "PvE", "Horde", "Boris")
rep = M.Report(14136)
ok(rep.verdict == "saturated" and rep.source == "tsm", "20 en stock pour 1,7/jour : sature, source TSM")
ok(M.Report(7080).verdict == "demand" and M.Report(7080).source == "tsm", "20 en stock pour 195/jour : demande "
  .. M.Report(7080).verdict)
useTSM(nil)
ok(M.Report(14136).source == "trend", "TSM decharge : verdict de la tendance")
useTSM(TSM_APPDATA)
VepIndustriesMarketDB = {}
local t0, t2 = NOW - 86400, NOW - 3600
local before, after = { [14136] = { tier(480000, 1, 30, 3) } }, { [14136] = { tier(480000, 1, 29, 3) } }
M.Ingest(before, t0, "PvE", "Horde", "Boris"); M.Ingest(after, t0 + 3600, "PvE", "Horde", "Boris")
M.Ingest(before, t2, "PvE", "Horde", "Boris"); M.Ingest(after, t2 + 3600, "PvE", "Horde", "Boris")
rep = M.Report(14136)
ok(rep.source == "sales" and rep.confidence == "high" and rep.verdict == "demand" and rep.salesPerDay == rep.estimatedSalesPerDay,
  "ventes VIM fiables : prioritaires sur TSM " .. rep.source)
ok(eval("[14136].verdict = Demande", NOW) == true, "Alerte verdict : evaluee")

-- tooltip and window: the region's sales beside ours, the verdict's source
VepIndustriesMarketDB = {}
M.Ingest({ [14136] = { tier(480000, 1, 2, 3) } }, NOW - 600, "PvE", "Horde", "Boris")
tip = tooltipOf(14136)
ok(tip:find("|cffffd100Verdict|r || |cff4cff4cDemande|r |cff9d9d9d(ventes TSM région)|r", 1, true)
  and tip:find("|cffffd100Autres ventes|r || région ≈ 1,7/jour |cff9d9d9d(TSM)|r", 1, true),
  "infobulle : verdict et sa source TSM, ventes de la region\n" .. tip)
SlashCmdList.VEPINDUSTRIESMARKET("item 7080")
shown = nil
for _, fs in ipairs(fontStrings) do
  local text = rawget(fs, "text")
  if type(text) == "string" and text:find("Ventes région", 1, true) then shown = text end
end
ok(shown and shown:find("Ventes région|r ≈ 195/jour |cff9d9d9d(TSM, 67 % vendues)|r", 1, true),
  "fenetre : ventes de la region TSM et taux de vente\n" .. tostring(shown))

-- /vim status
vim("status")
ok(said[#said - 1]:find("TSM présent (sans date de téléchargement)", 1, true), "/vim status : TSM present " .. said[#said - 1])
useTSM(nil)
vim("status")
ok(said[#said - 1]:find("TSM absent", 1, true), "/vim status : TSM absent " .. said[#said - 1])
TSM_API = { GetCustomPriceValue = "?" }
vim("status")
ok(said[#said - 1]:find("TSM format non reconnu", 1, true) and pcall(M.Report, 7080),
  "/vim status : TSM d'un format inattendu, sans erreur " .. said[#said - 1])

-- nothing of TSM in the Comparisons nor in game exchange: the same scans give the same Comparisons and messages
local function shared(withTSM)
  useTSM(withTSM and TSM_APPDATA or nil)
  VepIndustriesMarketDB = {}
  M.Ingest({ [7080] = { tier(75000, 1, 20, 3) }, [14136] = { tier(480000, 1, 3, 3) } }, NOW - 1800, "PvE", "Horde", "Boris")
  M.Report(7080); M.Report(14136); A.Check(NOW - 1200)
  M.Ingest({ [7080] = { tier(74000, 1, 15, 3) }, [14136] = { tier(470000, 1, 2, 3) } }, NOW - 600, "PvE", "Horde", "Boris")
  M.Report(7080); M.Report(14136); A.Check(NOW)
  local out = {}
  for _, c in ipairs(VepIndustriesMarketDB.comparisons) do
    out[#out + 1] = table.concat(X.Pack("C", M.Id(c), X.Encode(c)), "|")
  end
  return table.concat(out, "\n"), VepIndustriesMarketDB.comparisons[1]
end
local withTSM, c = shared(true)
local without = shared(false)
ok(withTSM == without and (c.items == "14136 1 2 470000,7080 5 15 74000" or c.items == "7080 5 15 74000,14136 1 2 470000"),
  "TSM charge : Comparaison et messages d'echange identiques, aucune valeur TSM " .. tostring(c and c.items))
ok(not withTSM:find("58050", 1, true) and not withTSM:find("62698", 1, true), "aucun prix TSM dans les messages")
