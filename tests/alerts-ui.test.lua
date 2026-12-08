-- The Alertes tab of the /vim window (AlertsUI.lua, #70, #75, #76), on WoW doubles: the list (Explication, hover, active
-- box, Modifier, Supprimer, pages), the assistant (type first, Seuil by fields and ET / OU lines, Crafter ou vendre by
-- shift-clicks, Formule libre with insert buttons and help, live Explication, French validation), and that every text
-- of the tab has a width inside the window and wraps, the window growing with it. Rendering itself: in game only.
local NAMES = { ["Silk Cloth"] = 4306, ["Essence of Water"] = 7080, ["Robe of Winter Night"] = 14136,
  ["Bolt of Runecloth"] = 14048 }
local IDS = {}
for name, id in pairs(NAMES) do IDS[id] = name end
C_Item.GetItemInfoInstant = function(x) return NAMES[x] end
C_Item.GetItemNameByID = function(id) return IDS[id] end
C_Timer = { After = function(delay, fn) if delay == 0 then fn() end end }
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
local A, M = GM.Alerts, GM.Market
A.Notify = function() end
local function vim(text) SlashCmdList.VEPINDUSTRIESMARKET(text) return lastSaid() end

VepIndustriesMarketDB = {} -- without the Alerte robe
local NOW = time()
M.Ingest({ [14136] = { tier(480000, 1, 2, 3) }, [7080] = { tier(78000, 1, 20, 3) }, [4306] = { tier(100, 1, 50, 3) },
  [14048] = { tier(15000, 1, 50, 3) } }, NOW - 3600, "PvE", "Horde", "Boris")
local P = GM.AlertsPanel
local W = GM.Window
local okTab, e1 = pcall(function() GM.ToggleWindow(true); P.tab:Click() end)
ok(okTab and P.list:IsShown() and not P.editor:IsShown() and P.count.text == "Aucune Alerte" and W.width == P.windowWidth,
  "onglet Alertes : la liste, vide " .. tostring(e1))

-- the player typing in a field: the game calls OnTextChanged(self, true)
local function typed(box, text)
  box:SetText(text)
  rawget(box, "OnTextChanged")(box, true)
  return P.live.text or ""
end
local function link(id) return "|cffffffff|Hitem:" .. id .. "::::::::60:::::|h[" .. IDS[id] .. "]|h|r" end
-- a shift-click on item `id` while `box` has the focus
local function shift(box, id)
  box:SetFocus()
  hooks.InsertLink(link(id))
  box:ClearFocus()
  return P.live.text or ""
end
local function has(s, part) return (s or ""):find(part, 1, true) ~= nil end

---------------------------------------------------------------- the type first
P.new:Click()
ok(P.editor:IsShown() and not P.list:IsShown() and P.types.threshold:IsShown() and P.types.craft:IsShown()
  and P.types.formula:IsShown() and not P.name:IsShown() and P.typeHelp.text == "Choisis d'abord le type d'Alerte.",
  "assistant : d'abord le choix du type, aucun autre champ")

---------------------------------------------------------------- Seuil by fields
P.types.threshold:Click()
local L = P.lines
ok(P.name:IsShown() and L[1].item:IsShown() and L[1].field.frame:IsShown() and L[1].cmp.frame:IsShown()
  and L[1].amount:IsShown() and not L[1].verdict.frame:IsShown() and not L[2].item:IsShown() and not L[1].remove:IsShown()
  and P.types.threshold.locked and has(P.typeHelp.text, "Seuil :") and not P.condition:IsShown(),
  "Seuil : objet, valeur, sens, montant ; une seule ligne")
ok(has(P.live.text, "À compléter : choisis un objet (shift-clic)"), "Seuil : ce qui manque, en francais " .. P.live.text)
local live = shift(L[1].item, 7080)
ok(L[1].item.item == 7080 and L[1].item.text == "Essence of Water" and P.name.text == "Essence of Water prix"
  and has(live, "montant manquant"), "Seuil : shift-clic dans le champ objet, nom propose " .. live)
live = typed(L[1].amount, "7po50")
ok(has(live, "vraie") and has(live, "Essence of Water est passée au-dessus de 7 po 50 pa (7 po 80 pa)."),
  "Explication en direct pendant la saisie : " .. live)
live = typed(L[1].amount, "8")
ok(has(live, "fausse") and has(live, "Essence of Water n'est pas au-dessus de 8 po (7 po 80 pa)."),
  "montant sans unite = po, Explication suit la saisie : " .. live)
ok(has(typed(L[1].amount, "abc"), "À compléter : montant illisible « abc »"), "montant illisible signale")
typed(L[1].amount, "7po50")
-- a second line OU
P.addLine:Click()
ok(L[2].item:IsShown() and L[2].join.frame:IsShown() and L[1].remove:IsShown() and L[2].remove:IsShown()
  and L[1].item.text == "Essence of Water" and L[1].amount.text == "7po50", "ajout d'une ligne : ET / OU, la premiere gardee")
L[2].join:Pick("ou")
shift(L[2].item, 4306)
L[2].field:Pick("stock")
L[2].cmp:Pick("<")
live = typed(L[2].amount, "10")
ok(has(live, "vraie") and has(live, "Essence of Water est passée au-dessus de 7 po 50 pa (7 po 80 pa) ou le stock de Silk Cloth "
  .. "n'est pas en dessous de 10 (50)."), "ligne OU : Explication des deux lignes " .. live)
-- a third line, removed
P.addLine:Click()
ok(L[3].item:IsShown(), "troisieme ligne ajoutee")
L[3].remove:Click()
ok(not L[3].item:IsShown() and L[2].item.text == "Silk Cloth" and L[2].amount.text == "10", "ligne retiree, les autres gardees")
typed(P.name, "Essences ou soie")
-- typing letter by letter keeps the focus: every keystroke relays out the assistant, which hides and shows the fields
local function typeKeys(box, s)
  box:SetFocus(); box:SetText("")
  for k = 1, #s do box:SetText(s:sub(1, k)); box:SetCursorPosition(k); rawget(box, "OnTextChanged")(box, true) end
end
typeKeys(P.name, "Essences ou soie")
typeKeys(L[1].amount, "7po50")
ok(L[1].amount:HasFocus() and L[1].amount.text == "7po50" and not P.name:HasFocus(),
  "saisie lettre par lettre : le champ garde le focus a chaque frappe")
P.save:Click()
local seuil = A.List()[1]
ok(P.list:IsShown() and #A.List() == 1 and seuil.type == "threshold" and seuil.name == "Essences ou soie"
  and seuil.text == "[7080].prix > 7po50pa OU [4306].stock < 10" and seuil.lines[2].join == "ou",
  "Seuil enregistre : " .. tostring(seuil and seuil.text))
local s1, v1 = A.State(seuil, NOW)
local s2, v2 = A.Evaluate(A.Parse("[Essence of Water].prix > 7g50 OU [Silk Cloth].stock < 10"), NOW)
ok(s1 == s2 and v1[1].value == v2[1].value and v1[2].value == v2[2].value and s1 == true,
  "Seuil construit par champs : meme resultat que la formule equivalente")
-- Modifier: back to the Seuil, its fields loaded
P.rows[1].edit:Click()
ok(P.editor:IsShown() and P.types.threshold.locked and P.name.text == "Essences ou soie" and L[1].item.text == "Essence of Water"
  and L[1].item.item == 7080 and L[1].amount.text == "7po50pa" and L[2].join.value == "ou" and L[2].field.value == "stock"
  and L[2].cmp.value == "<" and L[2].amount.text == "10" and L[2].item:IsShown(), "Modifier recharge les champs du Seuil")
L[2].remove:Click()
L[1].field:Pick("verdict")
ok(L[1].verdict.frame:IsShown() and not L[1].amount:IsShown() and L[1].cmp.value == "=", "valeur verdict : menu Demande / Stable / Saturé")
L[1].cmp:Pick(">")
ok(has(P.live.text, "le verdict se compare avec « égal à »"), "verdict avec un autre sens que egal : refuse " .. P.live.text)
L[1].cmp:Pick("=")
L[1].verdict:Pick("stable")
P.save:Click()
ok(#A.List() == 1 and A.List()[1].text == "[7080].verdict = Stable" and #A.List()[1].lines == 1,
  "Seuil modifie a sa place : " .. A.List()[1].text)

---------------------------------------------------------------- Crafter ou vendre by shift-clicks
P.new:Click()
P.types.craft:Click()
local G = P.ingredients
ok(P.craftItem:IsShown() and G[1].qty:IsShown() and G[1].item:IsShown() and G[1].price:IsShown() and not G[2].item:IsShown()
  and not L[1].item:IsShown(), "Crafter ou vendre : objet fabrique, un ingredient (quantite, objet, prix fixe)")
shift(P.craftItem, 14136)
typed(G[1].qty, "10")
live = shift(G[1].item, 14048)
ok(P.name.text == "Robe of Winter Night ou ses ingrédients" and has(live, "Crafte la Robe of Winter Night : elle rapporte 30 po 60 pa de plus que ses ingrédients."),
  "Crafter ou vendre : nom propose, Explication en direct " .. live)
P.addIngredient:Click()
typed(G[2].qty, "4")
shift(G[2].item, 7080)
live = typed(G[2].price, "1po")
ok(has(live, "elle rapporte 26 po 60 pa de plus"), "prix fixe d'un ingredient pris en compte : " .. live)
P.addIngredient:Click()
ok(G[3].item:IsShown(), "troisieme ingredient ajoute")
G[3].remove:Click()
ok(not G[3].item:IsShown() and G[2].price.text == "1po" and G[2].item.text == "Essence of Water", "ingredient retire, les autres gardes")
live = typed(G[1].qty, "dix")
ok(has(live, "ingrédient 1 : quantité invalide"), "quantite invalide signalee : " .. live)
typed(G[1].qty, "10")
P.save:Click()
local craft = A.List()[2]
ok(#A.List() == 2 and craft.type == "craft" and craft.text == "[14136].prix * 0.95 - 10 * [14048].prix - 4 * 1po > 0"
  and craft.craft.ingredients[2].price == 10000 and craft.craft.ingredients[1].qtyText == nil,
  "Crafter ou vendre enregistre sans formule ecrite : " .. tostring(craft and craft.text))
P.rows[2].edit:Click()
ok(P.types.craft.locked and P.craftItem.text == "Robe of Winter Night" and G[1].qty.text == "10" and G[1].item.text == "Bolt of Runecloth"
  and G[2].price.text == "1po" and G[2].qty.text == "4" and not G[3].item:IsShown(), "Modifier recharge la recette")
P.cancel:Click()
ok(P.list:IsShown() and #A.List() == 2, "Annuler : retour a la liste, rien change")

---------------------------------------------------------------- Formule libre: insert buttons and help
-- where each value button is placed (SetPoint's offsets recorded)
for _, b in ipairs(P.values) do b.SetPoint = function(self, _, _, _, x, y) self.x, self.y = x, y end end
P.new:Click()
P.types.formula:Click()
local inside, rowsOf, nRows = true, {}, 0
for _, b in ipairs(P.values) do
  if b.x + b.width > P.width then inside = false end
  if not rowsOf[b.y] then rowsOf[b.y], nRows = true, nRows + 1 end
end
ok(#P.values == 10 and inside and nRows == 2 and P.values[7].insert == ".prixRegion " and P.values[10].insert == ".prixMarche ",
  "Formule libre : 10 boutons de valeur dans la largeur, sur deux lignes, valeurs TSM ecrites comme la Condition")
ok(P.condition:IsShown() and P.values[1]:IsShown() and P.operators[1]:IsShown() and not P.helpText:IsShown(),
  "Formule libre : champ, boutons d'insertion, aide cachee " .. tostring(P.condition:IsShown()) .. tostring(P.values[1]:IsShown())
  .. tostring(P.operators[1]:IsShown()) .. tostring(P.helpText:IsShown()))
P.help:Click()
ok(P.helpText:IsShown() and P.helpText:GetStringHeight() > 14, "Aide : syntaxe affichee, sur plusieurs lignes")
P.help:Click()
shift(P.condition, 7080)
P.values[1]:Click() -- prix
P.operators[6]:Click() -- >
P.condition:Insert("3g")
live = typed(P.condition, P.condition.text)
ok(P.condition.text == link(7080) .. ".prix  > 3g" and has(live, "vraie") and has(live, "Prix de Essence of Water > 3 po : vraie (7 po 80 pa)."),
  "insertion objet, valeur, operateur : " .. tostring(P.condition.text) .. " " .. live)
shift(P.name, 4306) -- a field that is not for items: nothing
ok(P.condition.text == link(7080) .. ".prix  > 3g" and P.name.text ~= link(4306), "shift-clic hors d'un champ objet : rien insere")
typed(P.name, "")
P.save:Click()
ok(#A.List() == 2 and has(P.live.text, "À corriger : donne un nom à l'Alerte"), "sans nom : refusee, en francais")
typed(P.name, "Mauvaise")
typed(P.condition, "[Essence of Water].prix >")
P.save:Click()
ok(#A.List() == 2 and P.editor:IsShown() and has(P.live.text, "objet ou nombre attendu (position 26)"), "formule invalide : refusee avec sa position")
typed(P.name, "Essences")
typed(P.condition, "[Essence of Water].prix > 3g")
typed(P.note, "relancer le farm")
P.save:Click()
ok(#A.List() == 3 and A.List()[3].text == "[7080].prix > 3g" and A.List()[3].note == "relancer le farm", "Formule libre et note enregistrees")
P.rows[3].edit:Click()
ok(P.types.formula.locked and P.condition.text == "[Essence of Water].prix > 3g" and P.note.text == "relancer le farm",
  "Modifier rouvre la Formule libre")
typed(P.condition, "[Essence of Water].prix > 5g")
P.save:Click()
ok(#A.List() == 3 and A.List()[3].text == "[7080].prix > 5g", "Formule libre modifiee a sa place")

---------------------------------------------------------------- the list
local row = P.rows[3]
ok(has(row.title.text, "3. Essences") and has(row.state.text, "vraie") and has(row.text.text, "Prix de Essence of Water > 5 po : vraie (7 po 80 pa).")
  and has(row.text.text, "Note : relancer le farm") and row.check.checked == true, "liste : nom, etat, Explication et note "
  .. tostring(row.title.text) .. " / " .. tostring(row.state.text) .. " / " .. tostring(row.text.text))
local tip = {}
local addLine = GameTooltip.AddLine
GameTooltip.AddLine = function(_, s) tip[#tip + 1] = s end
local okHover, e5 = pcall(rawget(row.hover, "OnEnter"), row.hover)
GameTooltip.AddLine = addLine
ok(okHover and has(table.concat(tip, "\n"), "Note : relancer le farm") and has(table.concat(tip, "\n"), "[Essence of Water].prix > 5g"),
  "survol : Explication, note et Condition " .. tostring(e5))
P.rows[1].check:SetChecked(false)
P.rows[1].check:Click()
ok(A.List()[1].enabled == false and has(P.rows[1].state.text, "désactivée"), "case decochee : desactivee")
P.rows[1].check:SetChecked(true)
P.rows[1].check:Click()
ok(A.List()[1].enabled == true, "case cochee : active")
P.rows[1].delete:Click()
ok(#A.List() == 2 and has(P.rows[1].title.text, "1. Robe of Winter Night ou ses ingrédients") and not P.rows[3].title:IsShown(),
  "Supprimer : la suivante remonte " .. tostring(P.rows[1].title.text) .. tostring(P.rows[3].title:IsShown()))
vim("alerte Robe chère : [Robe of Winter Night].prix > 20g")
ok(has(P.rows[3].title.text, "3. Robe chère"), "Alerte ajoutee par commande listee dans l'onglet")

---------------------------------------------------------------- nothing past the window's border
local outside = {}
for _, fs in ipairs(P.texts) do
  local w = rawget(fs, "width")
  if not w or w > P.width or rawget(fs, "wrap") == false then outside[#outside + 1] = tostring(rawget(fs, "text")) end
end
ok(#P.texts > 20 and #outside == 0, "chaque texte de l'onglet a une largeur dans la fenetre et passe a la ligne ("
  .. #P.texts .. ") " .. table.concat(outside, " | "))
local h1, rowH = W.height, P.rows[2].text:GetStringHeight()
A.List()[2].note = string.rep("une note bien trop longue pour une seule ligne ", 4)
GM.RefreshAlerts()
ok(P.rows[2].text:GetStringHeight() > rowH and W.height > h1, string.format(
  "texte long : la ligne passe a la ligne, la fenetre grandit (%d -> %d px)", h1, W.height))
for k = 1, 4 do A.Add("Seuil " .. k, "[4306].stock > " .. k) end
GM.RefreshAlerts()
ok(P.next:IsShown() and P.page.text == "Page 1 sur 2" and not P.prev.enabled, "plus de 5 Alertes : pages")
P.next:Click()
ok(has(P.rows[1].title.text, "6. Seuil 3") and P.page.text == "Page 2 sur 2", "page suivante")
P.prev:Click()

---------------------------------------------------------------- Modèles (#77)
ok(P.fromModel.enabled == false, "aucun Modele : bouton Depuis un Modele inactif")
ok(has(P.rows[1].title.text, "1. Robe of Winter Night ou ses ingrédients"), "ligne 1 : la recette")
P.rows[1].model:Click()
ok(#A.Models() == 1 and has(P.message.text, "Modèle « Robe of Winter Night ou ses ingrédients » enregistré (3 objets à choisir)")
  and P.fromModel.enabled == true, "Enregistrer comme Modele depuis la liste : " .. tostring(P.message.text))
P.fromModel:Click()
local MR = P.modelRows
ok(P.models:IsShown() and not P.list:IsShown() and MR[1].title.text == "1. Robe of Winter Night ou ses ingrédients"
  and MR[1].text.text == "Crafter ou vendre — à choisir : objet fabriqué, ingrédient 1 (× 10), ingrédient 2 (× 4)"
  and not MR[2].title:IsShown(), "Depuis un Modele : la liste des Modeles et ce qu'ils demandent")
MR[1].use:Click()
ok(P.slots[1]:IsShown() and P.slots[3]:IsShown() and not P.slots[4]:IsShown() and P.slotLabels[1].text == "objet fabriqué"
  and has(P.modelLive.text, "À compléter : choisis un objet pour « objet fabriqué » (shift-clic)"),
  "Modele choisi : un champ objet par emplacement " .. tostring(P.modelLive.text))
shift(P.slots[1], 14048)
shift(P.slots[2], 4306)
P.slots[3].focus = true
hooks.InsertLink(link(7080))
P.slots[3].focus = false
ok(has(P.modelLive.text, "Robe of Winter Night ou ses ingrédients : Bolt of Runecloth")
  and has(P.modelLive.text, "Vends tes ingrédients : une Bolt of Runecloth (1 po 50 pa) rapporte"),
  "emplacements remplis par shift-clic : Alerte et Explication en direct\n" .. tostring(P.modelLive.text))
typed(P.modelName, "Bolt ou soie")
P.create:Click()
local made = A.List()[#A.List()]
ok(P.list:IsShown() and made.name == "Bolt ou soie" and made.type == "craft" and made.text == "[14048].prix * 0.95 - 10 * [4306].prix - 4 * 1po > 0",
  "Creer l'Alerte depuis le Modele : " .. tostring(made.text))
P.fromModel:Click()
MR[1].delete:Click()
ok(#A.Models() == 0 and not MR[1].title:IsShown(), "Modele supprime")
P.back:Click()
ok(P.list:IsShown() and P.fromModel.enabled == false, "Retour a la liste, plus de Modele")
local okBack, e4 = pcall(function() GM.ShowTab("trend"); GM.ShowItem(7080, true) end)
ok(okBack, "retour a l'onglet Tendance " .. tostring(e4))
