-- Sources (#85): the Prix du moment merged from every source (Market.LastReading), its source and age (Sources.Label),
-- the Alertes reading it, /vim status's Sources line, the tooltip and the window. #86: VIM's full scans and
-- Comparisons, Auctionator's day as a fallback.
dofile("fixtures/realdata.lua")
local NAMES = { [4306] = "Silk Cloth", [7080] = "Essence of Water" }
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
