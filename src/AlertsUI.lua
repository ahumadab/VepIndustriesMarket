-- VepIndustriesMarket alerts UI: the notifier (chat, banner, sound), /vim alerte and /vim alertes, and the Alertes tab
-- of the /vim window (#70, #76, #77): the list of Alertes, an assistant that starts with the type of Alerte (Seuil,
-- Crafter ou vendre, Formule libre), its fields, a live state and Explication, and new Alertes from a Modèle. Every text has a width inside the
-- window and wraps; the window grows with its content.
local GM = VepIndustriesMarket
local AL = GM.Alerts
local S = GM.Style
local hex, TEXT, TITLE, LABEL, perDayText = S.hex, S.TEXT, S.TITLE, S.LABEL, S.perDayText
local money = GM.Money

-- an Alerte's state (Alerts.State): its label and colour
local STATE = {
    [true] = { "vraie", TEXT.good },
    [false] = { "fausse", TEXT.neutral },
    stale = { "données trop vieilles", TEXT.bad },
    missing = { "pas en vente", TEXT.bad },
    unreliable = { "données insuffisantes", TEXT.bad },
    craft = { "crafter", TEXT.good },
    sell = { "vendre les ingrédients", TEXT.neutral },
}
local BANNER_SECONDS = 8

-- one value of Alerts.Evaluate as the player reads it: an amount in coins (signed), units, estimated sales per day, a
-- trend in %, a verdict, or a number with a comma
local function alertValue(v)
    local x = v.value
    if x == nil then return "?" end
    if v.kind == "verdict" then return LABEL[x] or tostring(x) end
    if v.kind == "money" then return (x < 0 and "-" or "") .. money(math.abs(x)) end
    if v.kind == "count" then return GM.Market.Int(math.floor(x + 0.5)) end
    if v.kind == "perDay" and x >= 0 then return perDayText(x) .. "/jour" end
    if v.kind == "percent" then return string.format("%+d %%", math.floor(x + 0.5)) end
    if v.kind == "rate" then return AL.ValueText(x, "rate") end
    return (string.format("%.2f", x):gsub("%.?0+$", ""):gsub("%.", ","))
end
function GM.AlertValues(values)
    local t = {}
    for i, v in ipairs(values or {}) do t[i] = alertValue(v) end
    return table.concat(t, " · ")
end

-- state, values of Alerts.State -> "vraie, 7g 52s"; a Condition that no longer parses (err) told as such
function GM.AlertStateText(state, values)
    if state == nil then return hex(TEXT.bad) .. "Condition illisible|r : " .. tostring(values) end
    local s = STATE[state]
    return hex(s[2]) .. s[1] .. "|r, " .. GM.AlertValues(values)
end

-- an Alerte's Explication, then its note in grey
function GM.AlertExplanation(a, now)
    return AL.Explain(a, now or time()) .. (a.note and "  " .. hex(TEXT.muted) .. "Note : " .. a.note .. "|r" or "")
end

---------------------------------------------------------------- notifier
-- banner at the top of the screen: the Alerte's name (or how many fired), its Explication under it
local BANNER_W = 700
local banner = CreateFrame("Frame", "VepIndustriesMarketAlertBanner", UIParent)
banner:SetSize(BANNER_W, 90); banner:SetPoint("TOP", UIParent, "TOP", 0, -150); banner:SetFrameStrata("HIGH")
banner:Hide()
local bannerTitle = banner:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
bannerTitle:SetPoint("TOP", banner, "TOP", 0, 0); bannerTitle:SetWidth(BANNER_W)
local bannerDetail = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
bannerDetail:SetPoint("TOP", bannerTitle, "BOTTOM", 0, -6); bannerDetail:SetWidth(BANNER_W - 20)
local bannerShown = 0 -- the latest banner's number: an older one's timer does not hide it

-- Alerts.Notify: a chat line per Alerte, one banner for all, the raid warning sound
AL.Notify = function(fired)
    local lines = {}
    for i, f in ipairs(fired) do
        local text = f.text or AL.Explain(f.alert, time())
        GM.Say(hex(TITLE) .. "Alerte|r « " .. f.alert.name .. " » : " .. text)
        lines[i] = f.alert.name .. " : " .. text
    end
    if #fired == 1 then
        bannerTitle:SetText(hex(TITLE) .. fired[1].alert.name .. "|r")
        bannerDetail:SetText(fired[1].text or AL.Explain(fired[1].alert, time()))
    else
        bannerTitle:SetText(hex(TITLE) .. #fired .. " Alertes|r")
        bannerDetail:SetText(table.concat(lines, "\n"))
    end
    banner:Show()
    bannerShown = bannerShown + 1
    local mine = bannerShown
    C_Timer.After(BANNER_SECONDS, function() if bannerShown == mine then banner:Hide() end end)
    if PlaySound then PlaySound(SOUNDKIT and SOUNDKIT.RAID_WARNING or 8959, "Master") end
    GM.RefreshAlerts()
end

---------------------------------------------------------------- commands
GM.ALERT_USAGE = "/vim alerte <nom> : <condition> (ex. : /vim alerte Vends les essences : [Essence of Water].prix > 7g50)"
    .. " | /vim alertes | /vim alerte suppr <n>"

function GM.ListAlerts()
    local alerts, now = AL.List(), time()
    if not alerts[1] then return GM.Say("aucune Alerte. " .. GM.ALERT_USAGE) end
    GM.Say(#alerts .. (#alerts > 1 and " Alertes :" or " Alerte :"))
    for i, a in ipairs(alerts) do
        GM.Say(string.format("%d. %s%s (%s) — %s", i, a.name, a.enabled and "" or hex(TEXT.muted) .. " (désactivée)|r",
            AL.TYPES[a.type or "formula"], GM.AlertStateText(AL.State(a, now))))
        GM.Say("    " .. GM.AlertExplanation(a, now))
    end
end

-- /vim alerte <name> : <condition>, /vim alerte suppr <n>
function GM.AlertCommand(rest)
    local n = rest:match("^suppr%s+(%d+)%s*$")
    if n then
        local a = AL.Remove(tonumber(n))
        GM.RefreshAlerts()
        return GM.Say(a and string.format("Alerte « %s » supprimée.", a.name)
            or "pas d'Alerte n° " .. n .. " : /vim alertes les liste.")
    end
    -- the name first: no item link nor bracket before the colon
    local name, text = rest:match("^([^:|%[]-)%s*:%s*(.-)%s*$")
    if not name or name == "" or text == "" then return GM.Say(GM.ALERT_USAGE) end
    local i, err = AL.Add(name, text)
    if not i then return GM.Say(hex(TEXT.bad) .. "Condition refusée|r : " .. err) end
    local a = AL.List()[i]
    GM.Say(string.format("Alerte %d « %s » ajoutée : %s — %s", i, a.name, AL.Display(a.text),
        GM.AlertStateText(AL.State(a, time()))))
    GM.RefreshAlerts()
end

---------------------------------------------------------------- the Alertes tab: widgets
-- window width on this tab, inner width, its margins (the panel starts under the title), the tallest it gets
local PANEL_W, PAD, TOP, BOTTOM = 520, 14, 36, 14
local IW = PANEL_W - 2 * PAD
local GAP, EDIT_H, BUTTON_H, ROW_GAP = 6, 20, 22, 10
local ROWS, MAX_LINES, MAX_INGREDIENTS = 5, 4, 8
local LABEL_W = 86 -- labels on the left of a field

local f = GM.Window
local panel = CreateFrame("Frame", nil, f)
panel:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -TOP); panel:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PAD, BOTTOM)
panel:Hide()
local listView = CreateFrame("Frame", nil, panel)
listView:SetAllPoints()
local editor = CreateFrame("Frame", nil, panel)
editor:SetAllPoints(); editor:Hide()
local modelView = CreateFrame("Frame", nil, panel) -- Nouvelle Alerte depuis un Modèle
modelView:SetAllPoints(); modelView:Hide()

local texts = {} -- every font string of the tab, for the tests: each has a width within IW
-- a wrapped text `w` wide
local function text(parent, font, w)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
    fs:SetWidth(w); fs:SetJustifyH("LEFT"); fs:SetWordWrap(true)
    texts[#texts + 1] = fs
    return fs
end
local function label(parent, s, w)
    local fs = text(parent, "GameFontNormal", w or LABEL_W - 4)
    fs:SetText(s)
    return fs
end
local function editBox(parent, w, name)
    local e = CreateFrame("EditBox", name, parent, "InputBoxTemplate")
    e:SetSize(w, EDIT_H); e:SetAutoFocus(false); e:SetMaxLetters(2000)
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    return e
end
local function button(parent, s, w)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w, BUTTON_H); b:SetText(s)
    b.w = w
    return b
end
-- `widget` at x, y (down from the top) of `parent`, shown
local function place(widget, parent, x, y)
    widget:ClearAllPoints(); widget:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y); widget:Show()
end
local function height(fs) return math.max(fs:GetStringHeight() or 0, 12) end

-- Relayouts hide every widget then show those still in use: hiding an edit box takes its keyboard focus, so typing
-- stopped after one character (each keystroke relays out). The field being typed in gets its focus and cursor back.
local function keepingFocus(fn)
    return function(...)
        local box = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
        local cursor = box and box.GetCursorPosition and box:GetCursorPosition()
        fn(...)
        if box and box.IsShown and box:IsShown() and not box:HasFocus() then
            box:SetFocus()
            if cursor then box:SetCursorPosition(cursor) end
        end
    end
end

-- a menu of options { { value, label } }: the game's dropdown (WowStyle1DropdownTemplate + MenuUtil, as Auctionator
-- on Forever), else a button that goes to the next option. d.value; d:Set(v) shows it, d:Pick(v) also calls onPick.
local function dropdown(parent, w, options, onPick)
    local d = { options = options, value = options[1][1] }
    local function labelOf(v)
        for _, o in ipairs(options) do if o[1] == v then return o[2] end end
        return "?"
    end
    d.native = MenuUtil and MenuUtil.CreateRadioMenu and true or false
    if d.native then
        d.frame = CreateFrame("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
        d.frame:SetWidth(w)
        local entries = {}
        for i, o in ipairs(options) do entries[i] = { o[2], o[1] } end
        MenuUtil.CreateRadioMenu(d.frame, function(v) return v == d.value end, function(v) d:Pick(v) end,
            unpack(entries))
    else
        d.frame = button(parent, "", w)
        d.frame:SetScript("OnClick", function()
            for i, o in ipairs(options) do
                if o[1] == d.value then return d:Pick(options[i % #options + 1][1]) end
            end
        end)
    end
    function d:Set(v)
        self.value = v
        if self.native then self.frame:GenerateMenu() else self.frame:SetText(labelOf(v)) end
    end
    function d:Pick(v)
        self:Set(v)
        onPick(v)
    end
    function d:Show() self.frame:Show() end
    function d:Hide() self.frame:Hide() end
    d:Set(d.value)
    return d
end

---------------------------------------------------------------- the assistant
local draft -- the Alerte being written: a spec of Alerts.Build, type nil until chosen
local editing -- index of the Alerte being changed, nil for a new one
local loading = false -- fields being filled from draft: their changes are not read back
local refreshLive, layout, openList, fill
local messageFS -- the list's line on what the last action did, set below

local heading = text(editor, "GameFontNormalLarge", IW)
local typeLabel = label(editor, "Type")
local typeButtons, TYPE_ORDER = {}, { "threshold", "craft", "formula" }
local TYPE_W = { threshold = 110, craft = 150, formula = 120 }
local TYPE_HELP = {
    threshold = "Seuil : préviens-moi quand une valeur d'un objet passe au-dessus ou en dessous d'un montant. "
        .. "Plusieurs lignes se combinent avec ET / OU.",
    craft = "Crafter ou vendre : compare le prix de l'objet fabriqué (après la taxe de 5 % de l'hôtel des ventes) à ses "
        .. "ingrédients, et préviens-moi chaque fois que la meilleure option change.",
    formula = "Formule libre : écris toi-même la Condition, avec les boutons pour insérer valeurs et opérateurs.",
}
local typeHelp = text(editor, "GameFontDisableSmall", IW)
local nameLabel = label(editor, "Nom")
local nameBox = editBox(editor, IW - LABEL_W, "VepIndustriesMarketAlertName")
local noteLabel = label(editor, "Note")
local noteBox = editBox(editor, IW - LABEL_W, "VepIndustriesMarketAlertNote")
local noteHint = text(editor, "GameFontDisableSmall", IW - LABEL_W)
noteHint:SetText("Facultatif : pour te rappeler pourquoi tu as posé cette Alerte.")
local liveFS = text(editor, "GameFontHighlight", IW)
local saveBtn = button(editor, "Enregistrer", 110)
local cancelBtn = button(editor, "Annuler", 90)

-- item fields: a shift-click on an item while one has the focus fills it (see insertLink); onChange after a change
-- (the assistant's live state by default)
local itemBoxes = {}
local autoName -- the name the assistant proposed, replaced while the player has not typed one
local function itemBox(parent, w, onChange)
    local e = editBox(parent, w)
    e.item = false -- the itemID, false while none
    e.onChange = onChange or function() refreshLive() end
    function e:SetItem(id)
        self.item = id or false
        loading = true
        self:SetText(id and AL.ItemName(id) or "")
        loading = false
    end
    e:SetScript("OnTextChanged", function(self, user)
        if loading then return end
        if user then self.item = AL.ResolveItem(self:GetText()) or false end
        self.onChange()
    end)
    itemBoxes[#itemBoxes + 1] = e
    return e
end
local function changed(self) if not loading then refreshLive() end end

-- Seuil: per line, ET / OU (from the second), item, value, direction, amount or verdict, Retirer
local FIELD_OPTIONS, CMP_OPTIONS = {}, {}
for i, o in ipairs(AL.FIELD_ORDER) do FIELD_OPTIONS[i] = { o[1], o[2] } end
for i, d in ipairs(AL.DIRECTIONS) do CMP_OPTIONS[i] = { d[1], d[2] } end
local VERDICT_OPTIONS = { { "demand", "Demande" }, { "stable", "Stable" }, { "saturated", "Saturé" } }
local JOIN_OPTIONS = { { "et", "ET" }, { "ou", "OU" } }
local lineWidgets = {}
local collect
local function reload() -- fields read into draft, then placed again (a value that changes the line's fields)
    draft = collect()
    refreshLive()
end
for k = 1, MAX_LINES do
    local l = {}
    l.first = label(editor, "Si", 80)
    l.join = dropdown(editor, 80, JOIN_OPTIONS, function() refreshLive() end)
    l.item = itemBox(editor, 190)
    l.field = dropdown(editor, 150, FIELD_OPTIONS, function(v)
        if v == "verdict" then l.cmp:Set("=") end
        reload()
    end)
    l.cmp = dropdown(editor, 150, CMP_OPTIONS, function() refreshLive() end)
    l.amount = editBox(editor, 110)
    l.amount:SetScript("OnTextChanged", changed)
    l.verdict = dropdown(editor, 130, VERDICT_OPTIONS, function() refreshLive() end)
    l.remove = button(editor, "Retirer", 80)
    l.remove:SetScript("OnClick", function()
        local spec = collect()
        table.remove(spec.lines, k)
        draft = spec
        fill(); refreshLive()
    end)
    lineWidgets[k] = l
end
local addLineBtn = button(editor, "Ajouter une ligne (ET / OU)", 200)
local amountHint = text(editor, "GameFontDisableSmall", IW)
amountHint:SetText("Montants en or : 7po50, 7g50 ou 7 (= 7 po). Stock et ventes : un nombre. Tendance et taux de vente : "
    .. "en %. Les valeurs (TSM) viennent de TradeSkillMaster, ventes et prix de toute la région.")

-- Crafter ou vendre: the crafted item, then per ingredient quantity, item, fixed price, Retirer
local craftLabel = label(editor, "Objet fabriqué", 110)
local craftItem = itemBox(editor, IW - 114)
local qtyHead = text(editor, "GameFontNormalSmall", 44); qtyHead:SetText("Qté")
local ingHead = text(editor, "GameFontNormalSmall", 196); ingHead:SetText("Ingrédient (shift-clic)")
local priceHead = text(editor, "GameFontNormalSmall", 150); priceHead:SetText("Prix fixe (facultatif)")
local ingWidgets = {}
for k = 1, MAX_INGREDIENTS do
    local g = {}
    g.qty = editBox(editor, 40); g.qty:SetScript("OnTextChanged", changed)
    g.item = itemBox(editor, 196)
    g.price = editBox(editor, 100); g.price:SetScript("OnTextChanged", changed)
    g.remove = button(editor, "Retirer", 80)
    g.remove:SetScript("OnClick", function()
        local spec = collect()
        table.remove(spec.craft.ingredients, k)
        draft = spec
        fill(); refreshLive()
    end)
    ingWidgets[k] = g
end
local addIngBtn = button(editor, "Ajouter un ingrédient", 170)
local craftHint = text(editor, "GameFontDisableSmall", IW)
craftHint:SetText("Sans prix fixe, un ingrédient compte à son Prix minimum du Dernier relevé. Un prix fixe sert pour "
    .. "un ingrédient de vendeur (ex. 1po).")

-- Formule libre: the field, buttons to insert a value or an operator, the syntax help
local condBox = editBox(editor, IW, "VepIndustriesMarketAlertCondition")
local insertItemBtn = button(editor, "Objet…", 80)
local helpBtn = button(editor, "Aide", 70)
local insertHint = text(editor, "GameFontDisableSmall", IW - 160)
insertHint:SetText("Clique dans la formule puis shift-clic sur un objet.")
local valueLabel = label(editor, "Valeur")
local valueButtons = {}
for i, o in ipairs(AL.FIELD_ORDER) do
    local code = AL.FieldCode(o[1])
    local b = button(editor, code, math.max(64, #code * 7 + 14)) -- wide enough for its name
    b.insert = "." .. code .. " "
    valueButtons[i] = b
end
local opLabel = label(editor, "Opérateur")
local opButtons = {}
for i, op in ipairs({ "+", "-", "×", "÷", "<", ">", "=", "ET", "OU", "(", ")" }) do
    local b = button(editor, op, op:len() > 2 and 34 or 30)
    b.insert = (op == "(" or op == ")") and op or " " .. op .. " "
    opButtons[i] = b
end
local helpFS = text(editor, "GameFontHighlightSmall", IW)
helpFS:SetText("Un objet (shift-clic) suivi d'une valeur : .prix (Prix minimum), .stock, .ventes (par jour), "
    .. ".verdict (= Demande, Stable ou Saturé), .tendance (en %), .valeur (or vendu par jour) ; de TSM, pour toute la "
    .. "région : .prixRegion (prix de vente moyen), .ventesRegion (ventes par jour), .tauxVente (en %), et pour le "
    .. "royaume .prixMarche (valeur de marché). Montants : 7g50, 70s, "
    .. "1g20s5c ou 7po50. Calculs avec + - × ÷ et parenthèses, comparaisons < > <= >= =, reliées par ET / OU "
    .. "(ET d'abord). Exemple : [Robe of Winter Night].prix × 0.95 - 4 × [Essence of Water].prix > 0")
local showHelp = false

-- fields -> spec (A.Build), or spec, the first error of a field (an amount that does not read)
function collect()
    local spec = { name = nameBox:GetText(), note = noteBox:GetText(), type = draft and draft.type }
    local err
    if spec.type == "threshold" then
        spec.lines = {}
        for k = 1, #(draft.lines or {}) do
            local l = lineWidgets[k]
            local line = { item = l.item.item or nil, field = l.field.value, cmp = l.cmp.value }
            if k > 1 then line.join = l.join.value end
            if line.field == "verdict" then
                line.value = l.verdict.value
            else
                local v, e = AL.ParseAmount(l.amount:GetText(), line.field)
                line.value = v
                if not v and l.amount:GetText():match("%S") then
                    err = err or (#draft.lines > 1 and string.format("ligne %d : ", k) or "") .. e
                end
                line.amountText = l.amount:GetText() -- kept while the fields are drawn again
            end
            spec.lines[k] = line
        end
    elseif spec.type == "craft" then
        spec.craft = { item = craftItem.item or nil, ingredients = {} }
        for k = 1, #(draft.craft and draft.craft.ingredients or {}) do
            local g = ingWidgets[k]
            local ing = { item = g.item.item or nil, qty = tonumber((g.qty:GetText():gsub(",", "."))) }
            local p = g.price:GetText()
            if p:match("%S") then
                local v, e = AL.ParseAmount(p, "prix")
                ing.price = v
                if not v then err = err or string.format("ingrédient %d : ", k) .. e end
            end
            ing.qtyText, ing.priceText = g.qty:GetText(), p
            spec.craft.ingredients[k] = ing
        end
    elseif spec.type == "formula" then
        spec.text = condBox:GetText()
    end
    return spec, err
end

-- the name proposed from the first item, while the player has not typed one
local function proposeName(spec)
    local current = nameBox:GetText()
    if current:match("%S") and current ~= autoName then return end
    local proposed
    if spec.type == "craft" and spec.craft.item then
        proposed = AL.ItemName(spec.craft.item) .. " ou ses ingrédients"
    elseif spec.type == "threshold" and spec.lines[1] and spec.lines[1].item then
        local l = spec.lines[1]
        proposed = AL.ItemName(l.item) .. " " .. l.field
    end
    if proposed and proposed ~= current then
        autoName = proposed
        loading = true
        nameBox:SetText(proposed)
        loading = false
    end
end

-- the state and Explication of the Alerte being written, or the first thing to fix
function refreshLive()
    if not draft or not draft.type then return end
    local spec, err = collect()
    proposeName(spec)
    spec.name = nameBox:GetText()
    local a
    if not err then
        local preview = { name = spec.name:match("%S") and spec.name or "?" }
        for key, v in pairs(spec) do if key ~= "name" then preview[key] = v end end
        a, err = AL.Build(preview)
    end
    if not a then
        liveFS:SetText(hex(TEXT.bad) .. "À compléter : " .. tostring(err) .. "|r")
    else
        local now = time()
        liveFS:SetText(hex(TITLE) .. "Maintenant :|r " .. GM.AlertStateText(AL.State(a, now)) .. "\n" .. AL.Explain(a, now))
    end
    layout()
end

-- draft -> fields
function fill()
    loading = true
    nameBox:SetText(draft.name or ""); noteBox:SetText(draft.note or "")
    if draft.type == "threshold" then
        for k, line in ipairs(draft.lines) do
            local l = lineWidgets[k]
            l.join:Set(line.join or "et")
            l.item.item = line.item or false
            l.item:SetText(line.item and AL.ItemName(line.item) or "")
            l.field:Set(line.field or "prix")
            l.cmp:Set(line.cmp or ">")
            l.amount:SetText(line.amountText or AL.AmountText(line.field ~= "verdict" and line.value or nil, line.field))
            l.verdict:Set(line.field == "verdict" and line.value or "demand")
        end
    elseif draft.type == "craft" then
        craftItem.item = draft.craft.item or false
        craftItem:SetText(draft.craft.item and AL.ItemName(draft.craft.item) or "")
        for k, ing in ipairs(draft.craft.ingredients) do
            local g = ingWidgets[k]
            g.item.item = ing.item or false
            g.item:SetText(ing.item and AL.ItemName(ing.item) or "")
            g.qty:SetText(ing.qtyText or (ing.qty and tostring(ing.qty) or ""))
            g.price:SetText(ing.priceText or (ing.price and AL.AmountText(ing.price, "prix") or ""))
        end
    elseif draft.type == "formula" then
        condBox:SetText(draft.text and AL.Display(draft.text, true) or "")
    end
    loading = false
end

-- every widget of the assistant hidden, then those of draft placed top-down; the window to their height
local function hideEditor()
    for _, w in ipairs({ typeLabel, nameLabel, nameBox, noteLabel, noteBox, noteHint, liveFS, saveBtn, cancelBtn,
        addLineBtn, amountHint, craftLabel, craftItem, qtyHead, ingHead, priceHead, addIngBtn, craftHint, condBox,
        insertItemBtn, helpBtn, insertHint, valueLabel, opLabel, helpFS }) do w:Hide() end
    for _, l in ipairs(lineWidgets) do for _, w in pairs(l) do w:Hide() end end
    heading:Show()
    for _, g in ipairs(ingWidgets) do for _, w in pairs(g) do w:Hide() end end
    for _, b in ipairs(valueButtons) do b:Hide() end
    for _, b in ipairs(opButtons) do b:Hide() end
end

local function resize(contentH)
    if panel:IsShown() then f:SetSize(PANEL_W, TOP + contentH + BOTTOM) end
end

local function layoutNow()
    if not editor:IsShown() then return end
    hideEditor()
    local y = 0
    heading:SetText(editing and "Modifier l'Alerte" or "Nouvelle Alerte")
    place(heading, editor, 0, y); y = y + height(heading) + GAP
    place(typeLabel, editor, 0, y + 4)
    local x = LABEL_W
    for _, t in ipairs(TYPE_ORDER) do
        local b = typeButtons[t]
        place(b, editor, x, y)
        if draft.type == t then b:LockHighlight() else b:UnlockHighlight() end
        x = x + TYPE_W[t] + 4
    end
    y = y + BUTTON_H + GAP
    typeHelp:SetText(draft.type and TYPE_HELP[draft.type] or "Choisis d'abord le type d'Alerte.")
    place(typeHelp, editor, 0, y); y = y + height(typeHelp) + ROW_GAP
    if not draft.type then
        place(cancelBtn, editor, 0, y); y = y + BUTTON_H
        return resize(y)
    end
    place(nameLabel, editor, 0, y + 4); place(nameBox, editor, LABEL_W, y); y = y + EDIT_H + ROW_GAP

    if draft.type == "threshold" then
        for k = 1, #draft.lines do
            local l, line = lineWidgets[k], draft.lines[k]
            if k == 1 then place(l.first, editor, 0, y + 6) else place(l.join.frame, editor, 0, y) end
            place(l.item, editor, LABEL_W, y + 3); place(l.field.frame, editor, LABEL_W + 200, y)
            y = y + 26 + 2
            place(l.cmp.frame, editor, LABEL_W, y)
            if line.field == "verdict" then place(l.verdict.frame, editor, LABEL_W + 160, y)
            else place(l.amount, editor, LABEL_W + 166, y + 3) end
            if #draft.lines > 1 then place(l.remove, editor, IW - 80, y + 2) end
            y = y + 26 + ROW_GAP
        end
        if #draft.lines < MAX_LINES then place(addLineBtn, editor, LABEL_W, y); y = y + BUTTON_H + GAP end
        place(amountHint, editor, 0, y); y = y + height(amountHint) + ROW_GAP
    elseif draft.type == "craft" then
        place(craftLabel, editor, 0, y + 4); place(craftItem, editor, 114, y); y = y + EDIT_H + ROW_GAP
        place(qtyHead, editor, 0, y); place(ingHead, editor, 50, y); place(priceHead, editor, 256, y)
        y = y + height(ingHead) + 4
        local n = #draft.craft.ingredients
        for k = 1, n do
            local g = ingWidgets[k]
            place(g.qty, editor, 4, y); place(g.item, editor, 50, y); place(g.price, editor, 256, y)
            if n > 1 then place(g.remove, editor, IW - 80, y - 1) end
            y = y + EDIT_H + GAP
        end
        if n < MAX_INGREDIENTS then place(addIngBtn, editor, 50, y); y = y + BUTTON_H + GAP end
        place(craftHint, editor, 0, y); y = y + height(craftHint) + ROW_GAP
    else
        place(condBox, editor, 4, y); y = y + EDIT_H + GAP
        place(insertItemBtn, editor, 0, y); place(insertHint, editor, 86, y + 5); place(helpBtn, editor, IW - 70, y)
        y = y + BUTTON_H + 4
        place(valueLabel, editor, 0, y + 4)
        x = LABEL_W
        for _, b in ipairs(valueButtons) do -- as many per row as fit in the width
            if x + b.w > IW then x, y = LABEL_W, y + BUTTON_H + 2 end
            place(b, editor, x, y); x = x + b.w + 2
        end
        y = y + BUTTON_H + 4
        place(opLabel, editor, 0, y + 4)
        x = LABEL_W
        for _, b in ipairs(opButtons) do place(b, editor, x, y); x = x + b.w + 2 end
        y = y + BUTTON_H + GAP
        if showHelp then place(helpFS, editor, 0, y); y = y + height(helpFS) + GAP end
    end

    place(noteLabel, editor, 0, y + 4); place(noteBox, editor, LABEL_W, y); y = y + EDIT_H + 2
    place(noteHint, editor, LABEL_W, y); y = y + height(noteHint) + ROW_GAP
    place(liveFS, editor, 0, y); y = y + height(liveFS) + ROW_GAP
    place(saveBtn, editor, 0, y); place(cancelBtn, editor, 116, y); y = y + BUTTON_H
    resize(y)
end
layout = keepingFocus(layoutNow)

-- opens the assistant on spec (a copy of an Alerte for Modifier, an empty one for a new Alerte)
local function openEditor(spec, index)
    draft, editing, autoName, showHelp = spec, index, nil, false
    listView:Hide(); modelView:Hide(); editor:Show()
    messageFS:SetText("")
    fill()
    layout()
    refreshLive()
end

-- the type chosen: its fields with one empty line / ingredient; the name and note kept
local function chooseType(t)
    local spec = draft.type and collect() or { name = nameBox:GetText(), note = noteBox:GetText() }
    spec.type = t
    -- what the other types held stays, to come back to it
    spec.lines = spec.lines or draft.lines or { { field = "prix", cmp = ">" } }
    spec.craft = spec.craft or draft.craft or { ingredients = { { qty = 1 } } }
    spec.text = spec.text or draft.text
    if not spec.lines[1] then spec.lines[1] = { field = "prix", cmp = ">" } end
    if not spec.craft.ingredients[1] then spec.craft.ingredients[1] = { qty = 1 } end
    draft = spec
    fill()
    layout()
    refreshLive()
end
for _, t in ipairs(TYPE_ORDER) do
    local b = button(editor, AL.TYPES[t], TYPE_W[t])
    b:SetScript("OnClick", function() chooseType(t) end)
    typeButtons[t] = b
end

addLineBtn:SetScript("OnClick", function()
    local spec = collect()
    spec.lines[#spec.lines + 1] = { field = "prix", cmp = ">", join = "et" }
    draft = spec
    fill(); layout(); refreshLive()
end)
addIngBtn:SetScript("OnClick", function()
    local spec = collect()
    local ings = spec.craft.ingredients
    ings[#ings + 1] = { qty = 1 }
    draft = spec
    fill(); layout(); refreshLive()
end)

nameBox:SetScript("OnTextChanged", changed)
noteBox:SetScript("OnTextChanged", changed)
condBox:SetScript("OnTextChanged", changed)
condBox:SetScript("OnEnterPressed", function() saveBtn:Click() end)
local function insert(s)
    condBox:SetFocus()
    condBox:Insert(s)
    refreshLive()
end
for _, b in ipairs(valueButtons) do b:SetScript("OnClick", function(self) insert(self.insert) end) end
for _, b in ipairs(opButtons) do b:SetScript("OnClick", function(self) insert(self.insert) end) end
insertItemBtn:SetScript("OnClick", function()
    condBox:SetFocus()
    insertHint:SetText(hex(TITLE) .. "Shift-clic sur un objet (sacs, chat, hôtel des ventes) pour l'insérer.|r")
end)
helpBtn:SetScript("OnClick", function()
    showHelp = not showHelp
    layout()
end)

saveBtn:SetScript("OnClick", function()
    local spec, err = collect()
    local ok
    if not err then ok, err = AL.Save(spec, editing) end
    if not ok then
        liveFS:SetText(hex(TEXT.bad) .. "À corriger : " .. tostring(err) .. "|r")
        return layout()
    end
    openList()
end)
cancelBtn:SetScript("OnClick", function() openList() end)

---------------------------------------------------------------- the list
local newBtn = button(listView, "Nouvelle Alerte", 140)
local fromModelBtn = button(listView, "Depuis un Modèle", 150)
local countFS = text(listView, "GameFontNormal", IW - 306)
messageFS = text(listView, "GameFontHighlightSmall", IW) -- what the last action did (a Modèle saved)
local pageFS = text(listView, "GameFontDisableSmall", IW - 220)
local prevBtn = button(listView, "Précédentes", 100)
local nextBtn = button(listView, "Suivantes", 100)
local page = 1
local rows, refreshList = {}, nil
local TEXT_X = 28 -- the row's texts start right of its active box, and span the rest of the width
for i = 1, ROWS do
    local row = {}
    row.check = CreateFrame("CheckButton", nil, listView, "UICheckButtonTemplate")
    row.check:SetSize(24, 24)
    row.title = text(listView, "GameFontHighlight", IW - TEXT_X)
    row.state = text(listView, "GameFontHighlightSmall", IW - TEXT_X)
    row.text = text(listView, "GameFontDisableSmall", IW - TEXT_X)
    row.edit = button(listView, "Modifier", 80)
    row.delete = button(listView, "Supprimer", 90)
    row.model = button(listView, "Enregistrer comme Modèle", 190)
    -- hovering the row's texts shows its whole Explication, note and Condition
    row.hover = CreateFrame("Button", nil, listView)
    row.hover:SetScript("OnEnter", function(self)
        local a = AL.List()[row.index]
        if not a then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(a.name, TITLE[1], TITLE[2], TITLE[3])
        GameTooltip:AddLine(AL.Explain(a, time()), 1, 1, 1, true)
        if a.note then GameTooltip:AddLine("Note : " .. a.note, TEXT.neutral[1], TEXT.neutral[2], TEXT.neutral[3], true) end
        GameTooltip:AddLine(AL.Display(a.text), TEXT.muted[1], TEXT.muted[2], TEXT.muted[3], true)
        GameTooltip:Show()
    end)
    row.hover:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row.check:SetScript("OnClick", function(self)
        AL.SetEnabled(row.index, self:GetChecked() and true or false)
        refreshList()
    end)
    row.edit:SetScript("OnClick", function()
        local a = AL.List()[row.index]
        if a then openEditor(AL.Spec(a), row.index) end
    end)
    row.delete:SetScript("OnClick", function()
        if AL.Remove(row.index) then refreshList() end
    end)
    row.model:SetScript("OnClick", function()
        local k, err = AL.SaveModel(row.index)
        local m = k and AL.Models()[k]
        messageFS:SetText(m and string.format("Modèle « %s » enregistré (%d objet%s à choisir) : « Depuis un Modèle » pour "
            .. "l'appliquer à d'autres objets.", m.name, #m.slots, #m.slots > 1 and "s" or "")
            or hex(TEXT.bad) .. tostring(err) .. "|r")
        refreshList()
    end)
    rows[i] = row
end

-- the Alertes of the page, each its texts wrapped, its buttons on their own line under them; the window to their height
function refreshList()
    local alerts, now = AL.List(), time()
    local pages = math.max(1, math.ceil(#alerts / ROWS))
    page = math.min(page, pages)
    local y = 0
    place(newBtn, listView, 0, y)
    place(fromModelBtn, listView, 146, y)
    fromModelBtn:SetEnabled(AL.Models()[1] ~= nil)
    countFS:SetText(#alerts == 0 and "Aucune Alerte" or #alerts .. (#alerts > 1 and " Alertes" or " Alerte"))
    place(countFS, listView, 306, y + 4)
    y = y + BUTTON_H + ROW_GAP
    if (messageFS:GetText() or "") ~= "" then
        place(messageFS, listView, 0, y); y = y + height(messageFS) + ROW_GAP
    else
        messageFS:Hide()
    end
    for i, row in ipairs(rows) do
        local index = (page - 1) * ROWS + i
        local a = alerts[index]
        row.index = index
        for _, part in pairs(row) do if type(part) == "table" and part.Hide then part:Hide() end end
        if a then
            local top = y
            row.check:SetChecked(a.enabled)
            place(row.check, listView, 0, y - 2)
            row.title:SetText(string.format("%d. %s  %s(%s)|r", index, a.name, hex(TEXT.muted), AL.TYPES[a.type or "formula"]))
            place(row.title, listView, TEXT_X, y); y = y + height(row.title) + 2
            row.state:SetText(a.enabled and GM.AlertStateText(AL.State(a, now)) or hex(TEXT.muted) .. "désactivée|r")
            place(row.state, listView, TEXT_X, y); y = y + height(row.state) + 2
            row.text:SetText(GM.AlertExplanation(a, now))
            place(row.text, listView, TEXT_X, y); y = y + height(row.text) + 4
            place(row.hover, listView, TEXT_X, top); row.hover:SetSize(IW - TEXT_X, y - top)
            place(row.edit, listView, TEXT_X, y); place(row.delete, listView, TEXT_X + 86, y)
            place(row.model, listView, TEXT_X + 182, y)
            y = y + BUTTON_H + ROW_GAP
        end
    end
    if pages > 1 then
        pageFS:SetText(string.format("Page %d sur %d", page, pages))
        place(prevBtn, listView, 0, y); place(pageFS, listView, 106, y + 5); place(nextBtn, listView, IW - 100, y)
        prevBtn:SetEnabled(page > 1); nextBtn:SetEnabled(page < pages)
        y = y + BUTTON_H
    else
        prevBtn:Hide(); nextBtn:Hide(); pageFS:Hide()
    end
    if listView:IsShown() then resize(y) end
end
prevBtn:SetScript("OnClick", function() page = page - 1; refreshList() end)
nextBtn:SetScript("OnClick", function() page = page + 1; refreshList() end)
newBtn:SetScript("OnClick", function() openEditor({}, nil) end)

function openList()
    draft, editing = nil, nil
    editor:Hide(); modelView:Hide(); listView:Show()
    refreshList()
end

---------------------------------------------------------------- Nouvelle Alerte depuis un Modèle
-- the Modèles (choose one, or delete it), then the chosen one's slots: an item each (shift-click), name, note, live
-- state and Explication, Créer l'Alerte
local MODEL_ROWS = 6
local modelHeading = text(modelView, "GameFontNormalLarge", IW)
local modelHelp = text(modelView, "GameFontDisableSmall", IW)
local modelRows = {}
for i = 1, MODEL_ROWS do
    local r = {}
    r.title = text(modelView, "GameFontHighlight", IW)
    r.text = text(modelView, "GameFontDisableSmall", IW)
    r.use = button(modelView, "Utiliser", 90)
    r.delete = button(modelView, "Supprimer", 90)
    modelRows[i] = r
end
local modelMore = text(modelView, "GameFontDisableSmall", IW)
local chosen -- index of the Modèle being filled, nil while choosing
local refreshModel
local slotLabels, slotBoxes = {}, {}
for n = 1, AL.MAX_SLOTS do
    slotLabels[n] = text(modelView, "GameFontNormal", 180)
    slotBoxes[n] = itemBox(modelView, IW - 190, function() refreshModel() end)
end
local modelNameLabel = label(modelView, "Nom")
local modelName = editBox(modelView, IW - LABEL_W)
local modelNoteLabel = label(modelView, "Note")
local modelNote = editBox(modelView, IW - LABEL_W)
local modelLive = text(modelView, "GameFontHighlight", IW)
local createBtn = button(modelView, "Créer l'Alerte", 130)
local backBtn = button(modelView, "Retour", 90)
local modelLoading = false
modelName:SetScript("OnTextChanged", function() if not modelLoading then refreshModel() end end)
modelNote:SetScript("OnTextChanged", function() if not modelLoading then refreshModel() end end)

local function slotItems()
    local items = {}
    for n = 1, AL.MAX_SLOTS do items[n] = slotBoxes[n].item or nil end
    return items
end

-- a Modèle as the player reads it: its type and what it asks for
local function modelSummary(m)
    local labels = {}
    for n, slot in ipairs(m.slots) do labels[n] = slot.label end
    return AL.TYPES[m.type] .. " — à choisir : " .. table.concat(labels, ", ")
end

local layoutModels
local function layoutModelsNow()
    for _, r in ipairs(modelRows) do for _, w in pairs(r) do w:Hide() end end
    for n = 1, AL.MAX_SLOTS do slotLabels[n]:Hide(); slotBoxes[n]:Hide() end
    for _, w in ipairs({ modelMore, modelNameLabel, modelName, modelNoteLabel, modelNote, modelLive, createBtn }) do
        w:Hide()
    end
    local models, y = AL.Models(), 0
    local m = chosen and models[chosen]
    modelHeading:SetText(m and "Nouvelle Alerte depuis « " .. m.name .. " »" or "Nouvelle Alerte depuis un Modèle")
    place(modelHeading, modelView, 0, y); y = y + height(modelHeading) + GAP
    if not m then
        modelHelp:SetText(models[1] and "Choisis un Modèle : il demande un objet pour chacun de ses emplacements."
            or "Aucun Modèle : « Enregistrer comme Modèle » sur une Alerte de la liste.")
        place(modelHelp, modelView, 0, y); y = y + height(modelHelp) + ROW_GAP
        for i, r in ipairs(modelRows) do
            local mi = models[i]
            if mi then
                r.title:SetText(string.format("%d. %s", i, mi.name))
                place(r.title, modelView, 0, y); y = y + height(r.title) + 2
                r.text:SetText(modelSummary(mi))
                place(r.text, modelView, 0, y); y = y + height(r.text) + 4
                place(r.use, modelView, 0, y); place(r.delete, modelView, 96, y)
                y = y + BUTTON_H + ROW_GAP
            end
        end
        if #models > MODEL_ROWS then
            modelMore:SetText(string.format("… et %d autres : supprime ceux qui ne servent plus pour les voir.",
                #models - MODEL_ROWS))
            place(modelMore, modelView, 0, y); y = y + height(modelMore) + ROW_GAP
        end
        place(backBtn, modelView, 0, y); y = y + BUTTON_H
        return resize(y)
    end
    modelHelp:SetText(modelSummary(m) .. ". Clique dans un champ puis shift-clic sur un objet.")
    place(modelHelp, modelView, 0, y); y = y + height(modelHelp) + ROW_GAP
    for n, slot in ipairs(m.slots) do
        slotLabels[n]:SetText(slot.label)
        place(slotLabels[n], modelView, 0, y + 4)
        place(slotBoxes[n], modelView, 190, y)
        y = y + math.max(EDIT_H, height(slotLabels[n])) + GAP
    end
    y = y + GAP
    place(modelNameLabel, modelView, 0, y + 4); place(modelName, modelView, LABEL_W, y); y = y + EDIT_H + GAP
    place(modelNoteLabel, modelView, 0, y + 4); place(modelNote, modelView, LABEL_W, y); y = y + EDIT_H + ROW_GAP
    place(modelLive, modelView, 0, y); y = y + height(modelLive) + ROW_GAP
    place(createBtn, modelView, 0, y); place(backBtn, modelView, 136, y); y = y + BUTTON_H
    resize(y)
end
layoutModels = keepingFocus(layoutModelsNow)

-- the Alerte the Modèle gives with the items chosen: its state and Explication, or what is missing
function refreshModel()
    if not chosen then return layoutModels() end
    local spec, err = AL.ModelSpec(chosen, slotItems(), modelName:GetText(), modelNote:GetText())
    local a
    if spec then a, err = AL.Build(spec) end
    if not a then
        modelLive:SetText(hex(TEXT.bad) .. "À compléter : " .. tostring(err) .. "|r")
    else
        local now = time()
        modelLive:SetText(hex(TITLE) .. a.name .. "|r\n" .. GM.AlertStateText(AL.State(a, now)) .. "\n" .. AL.Explain(a, now))
    end
    layoutModels()
end

local function openModels()
    chosen = nil
    listView:Hide(); editor:Hide(); modelView:Show()
    messageFS:SetText("")
    layoutModels()
end
for i, r in ipairs(modelRows) do
    r.use:SetScript("OnClick", function()
        local m = AL.Models()[i]
        if not m then return end
        chosen = i
        for n = 1, AL.MAX_SLOTS do slotBoxes[n]:SetItem(nil) end
        modelLoading = true
        modelName:SetText(""); modelNote:SetText(m.spec.note or "")
        modelLoading = false
        refreshModel()
    end)
    r.delete:SetScript("OnClick", function()
        AL.RemoveModel(i)
        layoutModels()
    end)
end
createBtn:SetScript("OnClick", function()
    local i, err = AL.FromModel(chosen, slotItems(), modelName:GetText(), modelNote:GetText())
    if not i then
        modelLive:SetText(hex(TEXT.bad) .. "À corriger : " .. tostring(err) .. "|r")
        return layoutModels()
    end
    openList()
end)
backBtn:SetScript("OnClick", function()
    if chosen then
        chosen = nil
        layoutModels()
    else openList() end
end)
fromModelBtn:SetScript("OnClick", openModels)

-- the tab's list again, after an Alerte changed elsewhere (command, notification)
function GM.RefreshAlerts()
    if panel:IsShown() and listView:IsShown() then refreshList() end
end

-- item names the game loads later ("objet <id>" until then): the tab drawn again, at most once per second
local namesFrame, namesPending = CreateFrame("Frame"), false
namesFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
namesFrame:SetScript("OnEvent", function()
    if namesPending or not panel:IsShown() then return end
    namesPending = true
    C_Timer.After(1, function()
        namesPending = false
        if editor:IsShown() then
            local spec = collect()
            draft = spec
            fill(); refreshLive()
        elseif modelView:IsShown() then
            for n = 1, AL.MAX_SLOTS do slotBoxes[n]:SetItem(slotBoxes[n].item or nil) end
            refreshModel()
        else GM.RefreshAlerts() end
    end)
end)

-- a shift-click on an item goes into the item field that has the focus, or into the formula (as AceGUI edit boxes do)
local function insertLink(link)
    if type(link) ~= "string" or not panel:IsShown() then return end
    for _, box in ipairs(itemBoxes) do
        if box:IsShown() and box:HasFocus() then
            box:SetItem(AL.ResolveItem(link))
            return box.onChange()
        end
    end
    if editor:IsShown() and condBox:IsShown() and condBox:HasFocus() then
        condBox:Insert(link)
        refreshLive()
    end
end
if ChatFrameUtil and ChatFrameUtil.InsertLink then
    hooksecurefunc(ChatFrameUtil, "InsertLink", insertLink)
elseif ChatEdit_InsertLink then
    hooksecurefunc("ChatEdit_InsertLink", insertLink)
end

-- the tab shown (by GM.ShowTab): the list, or the assistant where it was
GM.AlertsTab = {}
function GM.AlertsTab.Show()
    panel:Show()
    if editor:IsShown() then layout() elseif modelView:IsShown() then layoutModels() else openList() end
end
function GM.AlertsTab.Hide() panel:Hide() end

-- the tab's parts, for the tests
GM.AlertsPanel = {
    tab = GM.WindowTabs.alerts, new = newBtn, rows = rows, count = countFS, prev = prevBtn, next = nextBtn, page = pageFS,
    list = listView, editor = editor, types = typeButtons, typeHelp = typeHelp, name = nameBox, note = noteBox,
    live = liveFS, save = saveBtn, cancel = cancelBtn, lines = lineWidgets, addLine = addLineBtn, craftItem = craftItem,
    ingredients = ingWidgets, addIngredient = addIngBtn, condition = condBox, values = valueButtons, operators = opButtons,
    insertItem = insertItemBtn, help = helpBtn, helpText = helpFS, texts = texts, insertLink = insertLink,
    width = IW, windowWidth = PANEL_W,
    fromModel = fromModelBtn, message = messageFS, models = modelView, modelRows = modelRows, slots = slotBoxes,
    slotLabels = slotLabels, modelName = modelName, modelNote = modelNote, modelLive = modelLive, create = createBtn,
    back = backBtn,
}
