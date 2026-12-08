-- VepIndustriesMarket alerts (#67): Conditions on items written by the player, checked after each full scan and each
-- Comparison received in game and kept. An Alerte fires once when its Condition turns true, and again only after its
-- Condition was evaluated false; a Crafter ou vendre (#74) fires each time the better option changes. No UI: A.Notify,
-- the notifier, is set by UI.lua (chat, banner, sound) and replaced in the tests. Saved in VepIndustriesMarketDB.alerts
-- = { { name, type, text, lines / craft, note, enabled, fired, last } } (the whole account), the Condition as text with
-- item IDs ("[7080]"), shown with item names (A.Display, A.Explain) and parsed again when checked.
local GM = VepIndustriesMarket
local M = GM.Market
GM.Alerts = GM.Alerts or {}
local A = GM.Alerts

-- a Dernier relevé older than this is too old to act on (state "stale")
A.MAX_AGE = 86400

-- value of an item -> kind of number it gives (UI.lua formats each kind): prix and stock from the Dernier relevé,
-- the others from Market.Report, the last four TSM's (#87). Keys without capitals nor accents, as a Condition is
-- read (plain); FIELD_CODE: how a Condition writes those that have capitals.
local FIELDS = { prix = "money", stock = "count", ventes = "perDay", verdict = "verdict", tendance = "percent",
    valeur = "money", prixregion = "money", ventesregion = "perDay", tauxvente = "rate", prixmarche = "money" }
local FIELD_CODE = { prixregion = "prixRegion", ventesregion = "ventesRegion", tauxvente = "tauxVente",
    prixmarche = "prixMarche" }
-- TSM's values (Sources.TSM) behind the last four
local TSM_FIELD = { prixregion = "regionSaleAvg", ventesregion = "regionSoldPerDay", tauxvente = "regionSaleRate",
    prixmarche = "market" }
local FIELD_LIST = "prix, stock, ventes, verdict, tendance, valeur, prixRegion, ventesRegion, tauxVente ou prixMarche"
-- copper per unit of an amount: 7g50, 70s, 1g20s5c, 15po
local MONEY = { g = 10000, po = 10000, s = 100, pa = 100, c = 1, pc = 1 }
-- words: ET / OU, and the verdicts (accents dropped, any case)
local WORDS = { et = { "and" }, ou = { "or" }, demande = { "verdict", "demand" }, stable = { "verdict", "stable" },
    sature = { "verdict", "saturated" } }
-- symbols -> token kind and operator; the longest first (<= before <)
local SYMBOLS = {
    { "<=", "cmp", "<=" }, { ">=", "cmp", ">=" }, { "≤", "cmp", "<=" }, { "≥", "cmp", ">=" },
    { "<", "cmp", "<" }, { ">", "cmp", ">" }, { "=", "cmp", "=" },
    { "+", "add", "+" }, { "-", "add", "-" }, { "*", "mul", "*" }, { "/", "mul", "/" }, { "×", "mul", "*" },
    { "÷", "mul", "/" }, { "(", "open" }, { ")", "close" },
}
local VERDICT_HINT = "Demande, Stable ou Saturé"

-- position, in characters from 1, of byte `i` of `s` (accents take two bytes)
local function charPos(s, i)
    local _, n = s:sub(1, i - 1):gsub("[^\128-\191]", "")
    return n + 1
end

-- stops the parse with message `msg` at byte `i`
local function fail(s, i, msg)
    error({ msg = string.format("%s (position %d)", msg, charPos(s, i)), pos = charPos(s, i) }, 0)
end

-- itemID of an English item name the game knows (in its cache), nil otherwise
local function resolve(name)
    local id = C_Item and C_Item.GetItemInfoInstant and C_Item.GetItemInfoInstant(name)
    if not id then
        local info = C_Item and C_Item.GetItemInfo or GetItemInfo
        local _, link = info and info(name)
        id = type(link) == "string" and link:match("item:(%d+)")
    end
    return tonumber(id)
end

-- a number or an amount at byte `i` (7g50 = 7g 50s): value, true when an amount (copper), next byte
local function number(s, i)
    local total, last, j = 0, nil, i
    while true do
        local n = s:match("^%d+%.?%d*", j)
        if not n then return total, true, j end
        local after = j + #n
        local unit = s:match("^p[oac]", after) or s:match("^[gsc]", after)
        if unit and s:sub(after + #unit, after + #unit):match("%a") then unit = nil end
        if unit then
            if last and MONEY[unit] >= last then fail(s, j, "montant mal écrit : po, puis pa, puis pc") end
            total, last, j = total + tonumber(n) * MONEY[unit], MONEY[unit], after + #unit
        elseif last then -- digits right after a unit: the next one down (7g50 = 7g 50s)
            if last == 1 then fail(s, j, "montant mal écrit : rien après les pc") end
            return total + tonumber(n) * last / 100, true, after
        else
            return tonumber(n), false, after
        end
    end
end

-- a word without accents nor capitals: "Saturé" -> "sature"
local function plain(w) return (w:lower():gsub("\195[\168-\171\136-\139]", "e")) end

-- tokens of Condition `s`, each { kind, at = first byte }: "item" (id, field, from, to: its reference's bytes),
-- "num" (value, money), "verdict" (value), "and", "or", "cmp" / "add" / "mul" (op), "open", "close"
local function tokenize(s)
    local toks, i = {}, 1
    while true do
        i = i + #s:match("^%s*", i)
        if i > #s then return toks end
        local t, c = { at = i }, s:sub(i, i)
        -- shift-click: |c<colour>|Hitem:<id>:...|h[Name]|h|r, the colour part being optional
        local _, b, id = s:find("^|c[^|]*|Hitem:(%d+)[^|]*|h%[.-%]|h|r", i)
        if not b then _, b, id = s:find("^|Hitem:(%d+)[^|]*|h%[.-%]|h", i) end
        if not b and c == "[" then
            local name = s:match("^%[([^%]]*)%]", i)
            if not name then fail(s, i, "« ] » manquant") end
            id, b = tonumber(name) or resolve(name), i + #name + 1
            if not id then fail(s, i, "objet inconnu : fais un shift-clic dessus") end
        end
        local word = not b and s:match("^[%a\128-\255]+", i)
        if b then
            t.kind, t.id, t.from, t.to = "item", tonumber(id), i, b
            local dot, field = s:match("^(%s*%.%s*)([%a\128-\255]*)", b + 1)
            if not dot then fail(s, b + 1, "« .prix », « .stock »... attendu après l'objet") end
            t.field = plain(field)
            if not FIELDS[t.field] then fail(s, b + 1 + #dot, "valeur inconnue « " .. field .. " » : " .. FIELD_LIST) end
            i = b + 1 + #dot + #field
        elseif c:match("%d") then
            t.kind = "num"
            t.value, t.money, i = number(s, i)
        elseif word and WORDS[plain(word)] then
            local w = WORDS[plain(word)]
            t.kind, t.value, i = w[1], w[2], i + #word
        else
            for _, sym in ipairs(SYMBOLS) do
                if s:sub(i, i + #sym[1] - 1) == sym[1] then
                    t.kind, t.op, i = sym[2], sym[3], i + #sym[1]
                    break
                end
            end
            if not t.kind then
                fail(s, i, "caractère inattendu « " .. (word or s:match("^[\194-\244][\128-\191]+", i) or c) .. " »")
            end
        end
        toks[#toks + 1] = t
    end
end

-- kind of `a op b`: an amount stays one (× a number, ± an amount, ÷ a number), an amount ÷ an amount is a ratio
local function combine(op, ka, kb)
    if op == "+" or op == "-" then
        if ka == kb then return ka end
        return (ka == "money" or kb == "money") and "money" or "number"
    elseif op == "*" then
        if ka == "money" or kb == "money" then return "money" end
        return ka == "number" and kb or kb == "number" and ka or "number"
    end
    if kb == "number" then return ka end
    return ka ~= kb and ka == "money" and "money" or "number"
end

-- Condition `s` -> tree, tokens. Tree: { op = "or" / "and", a, b }, { op = "cmp", cmp, a, b }, { op = "+" / "-" /
-- "*" / "/", a, b, kind }, { op = "neg", a, kind }, { op = "ref", id, field, kind }, { op = "num" / "verdict", value,
-- kind }. Errors: see fail.
local function grammar(s)
    local toks, p, refs = tokenize(s), 1, 0
    local function at() return toks[p] and toks[p].at or #s + 1 end
    local function is(kind) return toks[p] ~= nil and toks[p].kind == kind end
    local expr, cond
    local function primary()
        local t = toks[p]
        if not t then fail(s, #s + 1, "objet ou nombre attendu") end
        p = p + 1
        if t.kind == "item" then
            refs = refs + 1
            return { op = "ref", id = t.id, field = t.field, kind = FIELDS[t.field] }
        elseif t.kind == "num" then
            return { op = "num", value = t.value, kind = t.money and "money" or "number" }
        elseif t.kind == "verdict" then
            return { op = "verdict", value = t.value, kind = "verdict" }
        elseif t.kind == "open" then
            local e = expr()
            if not is("close") then fail(s, at(), "« ) » attendue") end
            p = p + 1
            return e
        elseif t.kind == "add" and t.op == "-" then
            local e = primary()
            if e.kind == "verdict" then fail(s, t.at, "un verdict ne se calcule pas") end
            return { op = "neg", a = e, kind = e.kind }
        end
        fail(s, t.at, "objet ou nombre attendu")
    end
    -- a chain of operators of token kind `kind` over operands read by `operand`
    local function chain(kind, operand)
        local a = operand()
        while is(kind) do
            local t = toks[p]
            p = p + 1
            local b = operand()
            if a.kind == "verdict" or b.kind == "verdict" then
                fail(s, t.at, "un verdict ne se calcule pas : compare-le avec = à " .. VERDICT_HINT)
            end
            a = { op = t.op, a = a, b = b, kind = combine(t.op, a.kind, b.kind) }
        end
        return a
    end
    local function term() return chain("mul", primary) end
    function expr() return chain("add", term) end
    local function comparison()
        local a = expr()
        local t = toks[p]
        if not (t and t.kind == "cmp") then fail(s, at(), "comparaison attendue : <, >, <=, >= ou =") end
        p = p + 1
        local b = expr()
        if (a.kind == "verdict") ~= (b.kind == "verdict") then
            fail(s, t.at, "un verdict se compare à " .. VERDICT_HINT)
        elseif a.kind == "verdict" and t.op ~= "=" then
            fail(s, t.at, "le verdict se compare seulement avec =")
        end
        return { op = "cmp", cmp = t.op, a = a, b = b }
    end
    -- a comparison, or a Condition in parentheses: tried first when "(" opens it, the error reached furthest kept
    local function atom()
        if not is("open") then return comparison() end
        local start = p
        local okGroup, group = pcall(function()
            p = p + 1
            local c = cond()
            if not is("close") then fail(s, at(), "« ) » attendue") end
            p = p + 1
            if is("cmp") or is("add") or is("mul") then fail(s, at(), "Condition entre parenthèses") end
            return c
        end)
        if okGroup then return group end
        if type(group) ~= "table" then error(group, 0) end
        p = start
        local okCmp, cmp = pcall(comparison)
        if okCmp then return cmp end
        if type(cmp) ~= "table" then error(cmp, 0) end
        error(cmp.pos >= group.pos and cmp or group, 0)
    end
    local function both(kind, operand)
        local a = operand()
        while is(kind) do
            p = p + 1
            a = { op = kind, a = a, b = operand() }
        end
        return a
    end
    local function conj() return both("and", atom) end
    function cond() return both("or", conj) end
    local tree = cond()
    if toks[p] then fail(s, toks[p].at, "texte en trop") end
    if refs == 0 then fail(s, 1, "aucun objet dans la Condition") end
    return tree, toks
end

local parsed = {} -- [canonical text] = condition: stored texts hold item IDs only, so parse the same every time

-- Condition `text` -> its tree (see grammar) with .text (canonical: item IDs); nil, error message with its position
-- (in characters), position otherwise. ET binds tighter than OU; * and / tighter than + and -.
function A.Parse(text)
    if type(text) ~= "string" then return nil, "Condition vide", 1 end
    if parsed[text] then return parsed[text] end
    local ok, res, toks = pcall(grammar, text)
    if not ok then
        if type(res) == "table" then return nil, res.msg, res.pos end
        error(res, 0)
    end
    -- canonical text: each item reference as [itemID]
    local out, from = {}, 1
    for _, k in ipairs(toks) do
        if k.kind == "item" then
            out[#out + 1] = text:sub(from, k.from - 1) .. "[" .. k.id .. "]"
            from = k.to + 1
        end
    end
    res.text = table.concat(out) .. text:sub(from)
    parsed[res.text] = res
    return res
end

-- a stored Condition as the player reads it: item IDs as [English name], or as item links when `links` (an edit box)
function A.Display(text, links)
    return (text:gsub("%[(%d+)%]", function(id)
        id = tonumber(id)
        local info = C_Item and C_Item.GetItemInfo or GetItemInfo
        local name, link
        if info then name, link = info(id) end
        if links and link then return link end
        name = name or C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
        return name and "[" .. name .. "]" or nil
    end))
end

-- what one evaluation reads, cached: Dernier relevé and Market.Report per item
local function context(now)
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    local readings, reports = {}, {}
    local ctx = { now = now }
    function ctx.reading(id)
        if readings[id] == nil then readings[id] = M.LastReading(id, faction, now) or false end
        return readings[id] or nil
    end
    function ctx.report(id)
        reports[id] = reports[id] or M.Report(id)
        return reports[id]
    end
    return ctx
end

-- value of item `id`'s field from Market.Report; marks ctx.unreliable when not reliable (or absent). A verdict on
-- TSM's sales counts as reliable: the Prix du moment's stock against the region's sales.
local function reported(ctx, id, field)
    local r = ctx.report(id)
    local v
    if field == "tendance" then
        v = r.trend.price and math.floor(r.trend.price * 10000 + 0.5) / 100 -- in %, to the hundredth
    elseif TSM_FIELD[field] then
        v = r.tsm and r.tsm[TSM_FIELD[field]]
        if v and field == "tauxvente" then v = v * 100 end -- in %
    elseif field == "verdict" then
        if r.verdict ~= "none" then v = r.verdict end
        if r.source == "trend" then ctx.unreliable = true end
    else
        if field == "ventes" then v = r.estimatedSalesPerDay
        elseif field == "valeur" then v = r.goldPerDay end
        if r.confidence ~= "high" then ctx.unreliable = true end
    end
    if v == nil then ctx.unreliable = true end
    return v
end

local ARITH = {
    ["+"] = function(a, b) return a + b end,
    ["-"] = function(a, b) return a - b end,
    ["*"] = function(a, b) return a * b end,
    ["/"] = function(a, b) return a / b end,
}
local COMPARE = {
    ["<"] = function(a, b) return a < b end,
    [">"] = function(a, b) return a > b end,
    ["<="] = function(a, b) return a <= b end,
    [">="] = function(a, b) return a >= b end,
    ["="] = function(a, b) return a == b end,
}

-- value of expression `node` (nil when the data lacks it); marks ctx.stale / ctx.missing / ctx.unreliable
local function value(node, ctx)
    local op = node.op
    if op == "num" or op == "verdict" then return node.value end
    if op == "neg" then
        local a = value(node.a, ctx)
        return a and -a
    end
    if ARITH[op] then
        local a, b = value(node.a, ctx), value(node.b, ctx)
        return a and b and ARITH[op](a, b)
    end
    local r = ctx.reading(node.id)
    if node.field == "prix" or node.field == "stock" then
        -- an undated reading (TSM) is taken as current: the Prix du moment only falls back to it without a fresh one
        if not r or (r.time and r.time < ctx.now - A.MAX_AGE) then ctx.stale = true end
        -- the sources other than VIM's scans, named by the Explication
        if ctx.used then
            ctx.read[node.id] = true
            if r and not GM.Sources.VIM[r.source] then ctx.used[node.id] = r end
        end
        if node.field == "prix" then
            if r and not r.price then ctx.missing = true end
            return r and r.price
        end
        if r and not r.stock then ctx.unreliable = true end -- a source without the stock
        return r and r.stock
    end
    return reported(ctx, node.id, node.field)
end

-- truth of Condition node `node` (nil when a value is lacking); each comparison adds to `shown` { value, kind } of
-- its side that is not a plain number or verdict (the left one when both are not)
local function test(node, ctx, shown)
    if node.op == "and" or node.op == "or" then
        local a, b = test(node.a, ctx, shown), test(node.b, ctx, shown)
        if a == nil or b == nil then return nil end
        if node.op == "and" then return a and b end
        return a or b
    end
    local a, b = value(node.a, ctx), value(node.b, ctx)
    local constant = node.a.op == "num" or node.a.op == "verdict"
    shown[#shown + 1] = constant and { value = b, kind = node.b.kind } or { value = a, kind = node.a.kind }
    if a == nil or b == nil then return nil end
    return COMPARE[node.cmp](a, b)
end

-- Condition `cond` (A.Parse) at time `now`: state, values. state: true or false; "stale" when an item's Dernier relevé
-- is older than A.MAX_AGE or missing; "missing" when an item it reads the price of has none in sale; "unreliable"
-- when it reads estimated sales, a verdict or gold sold per day that are not reliable (or a trend the history lacks).
-- values: per comparison, in order, { value, kind } of its side that is not a plain number (see test).
function A.Evaluate(cond, now, ctx)
    ctx = ctx or context(now)
    ctx.stale, ctx.missing, ctx.unreliable = nil, nil, nil
    local shown = {}
    local result = test(cond, ctx, shown)
    local state = ctx.stale and "stale" or ctx.missing and "missing" or ctx.unreliable and "unreliable"
        or result == true
    return state, shown
end

local function list()
    local db = VepIndustriesMarketDB
    db.alerts = db.alerts or {}
    return db.alerts
end
local function trim(s) return (tostring(s or ""):match("^%s*(.-)%s*$")) end

---------------------------------------------------------------- names, amounts and values as text
-- English name of item `id` from the game's cache; "objet <id>" while the game has not loaded it yet (asked for: the
-- UI draws again on GET_ITEM_INFO_RECEIVED)
function A.ItemName(id)
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
    if not name then
        local info = C_Item and C_Item.GetItemInfo or GetItemInfo
        if info then name = info(id) end
    end
    if name then return name end
    if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
    return "objet " .. tostring(id)
end

-- itemID of what the player gave for an item: a link (shift-click), "[name]" or an English name the game knows, an
-- itemID; nil otherwise
function A.ResolveItem(text)
    text = trim(text)
    if text == "" then return nil end
    local id = text:match("|Hitem:(%d+)") or text:match("^%[?(%d+)%]?$")
    if id then return tonumber(id) end
    return resolve(text:match("^%[(.*)%]$") or text)
end

-- 23000 -> "2 po 30 pa", 480000 -> "48 po", 350 -> "3 pa 50 pc": to the pa from 1 po on, signed
function A.MoneyText(c)
    if c == nil then return "?" end
    local sign = c < 0 and "-" or ""
    c = math.floor(math.abs(c) + 0.5)
    if c >= 10000 then
        local pa = math.floor(c / 100 + 0.5)
        local g, s = math.floor(pa / 100), pa % 100
        return sign .. string.format("%d po", g) .. (s > 0 and string.format(" %d pa", s) or "")
    end
    local s, cu = math.floor(c / 100), c % 100
    if s > 0 then return sign .. string.format("%d pa", s) .. (cu > 0 and string.format(" %d pc", cu) or "") end
    return sign .. string.format("%d pc", cu)
end

-- an amount in copper as a Condition writes it: 75000 -> "7po50pa"
local function moneyCode(c)
    local neg = c < 0
    c = math.floor(math.abs(c) + 0.5)
    local g, s, cu = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    local out = (g > 0 and string.format("%dpo", g) or "") .. (s > 0 and string.format("%dpa", s) or "")
        .. (cu > 0 and string.format("%dpc", cu) or "")
    return (neg and "-" or "") .. (out == "" and "0pc" or out)
end
-- a plain number as a Condition writes it: 12.5 -> "12.5"
local function numberCode(v)
    if v == math.floor(v) then return GM.Market.Int(v) end
    return (string.format("%.4f", v):gsub("0+$", ""))
end
-- 2.5 -> "2,5"
local function decimal(v)
    if v == math.floor(v) then return GM.Market.Int(v) end
    return (string.format("%.2f", v):gsub("0+$", ""):gsub("%.", ","))
end

-- verdicts as the player reads them
A.VERDICTS = { demand = "Demande", stable = "Stable", saturated = "Saturé" }
-- kind of number of each value (prix, stock...), for the UI
A.KINDS = FIELDS
-- value `field` as a Condition writes it: "prixregion" -> "prixRegion"
function A.FieldCode(field) return FIELD_CODE[field] or field end

-- value `v` of kind `kind` (A.Evaluate) as text, without colours: amounts in po / pa / pc
function A.ValueText(v, kind)
    if v == nil then return "?" end
    if kind == "verdict" then return A.VERDICTS[v] or tostring(v) end
    if kind == "money" then return A.MoneyText(v) end
    if kind == "count" then return GM.Market.Int(math.floor(v + 0.5)) end
    if kind == "perDay" then return decimal(math.floor(v * 10 + 0.5) / 10) .. "/jour" end
    if kind == "percent" then return string.format("%+d %%", math.floor(v + 0.5)) end
    if kind == "rate" then return decimal(math.floor(v * 10 + 0.5) / 10) .. " %" end
    return decimal(math.floor(v * 100 + 0.5) / 100)
end

-- an amount typed in a field for value `field` -> number (copper for an amount; a plain number there counts in po),
-- or nil, the error
function A.ParseAmount(text, field)
    local s = tostring(text or ""):gsub("%s+", ""):gsub(",", ".")
    if s == "" then return nil, "montant manquant" end
    local neg = s:sub(1, 1) == "-"
    if neg then s = s:sub(2) end
    local ok, v, money, after = pcall(number, s, 1)
    if not ok or after ~= #s + 1 or after == 1 then return nil, "montant illisible « " .. trim(text) .. " » : ex. 7po50, 120" end
    if FIELDS[field] == "money" then
        if not money then v = v * 10000 end
    elseif money then
        return nil, "pas de po / pa / pc pour « " .. field .. " »"
    end
    return neg and -v or v
end

-- number `v` of value `field` as typed in its field: 75000 -> "7po50pa" for an amount, "12,5" otherwise
function A.AmountText(v, field)
    if v == nil then return "" end
    if FIELDS[field] == "money" then return moneyCode(v) end
    return (numberCode(v):gsub("%.", ","))
end

---------------------------------------------------------------- the types of Alerte: Seuil, Crafter ou vendre
-- an Alerte keeps its type and fields; a Seuil and a Crafter ou vendre are written as a Condition (a.text), evaluated
-- as any other
A.TYPES = { threshold = "Seuil", craft = "Crafter ou vendre", formula = "Formule libre" }
-- the directions of a Seuil line
A.DIRECTIONS = { { ">", "au-dessus de" }, { "<", "en dessous de" }, { "=", "égal à" } }
local DIRECTION = {}
for _, d in ipairs(A.DIRECTIONS) do DIRECTION[d[1]] = d[2] end
-- the values of an item, in menu order, with their name in a menu
A.FIELD_ORDER = { { "prix", "prix" }, { "stock", "stock" }, { "ventes", "ventes / jour" }, { "verdict", "verdict" },
    { "tendance", "tendance (%)" }, { "valeur", "valeur / jour" }, { "prixregion", "prix région (TSM)" },
    { "ventesregion", "ventes région (TSM)" }, { "tauxvente", "taux de vente (TSM)" }, { "prixmarche", "prix marché (TSM)" } }
-- the auction house's cut on a sale: a crafted item brings its price × CRAFT_CUT
A.CRAFT_CUT = 0.95

-- lines of a Seuil -> Condition text, or nil, the error. Line: { item, field, cmp, value, join = "et" / "ou" (from
-- the second) }; value: copper for an amount, a verdict key for the verdict
local function thresholdText(lines)
    if type(lines) ~= "table" or not lines[1] then return nil, "ajoute au moins une ligne" end
    local out = {}
    for k, l in ipairs(lines) do
        local where = #lines > 1 and string.format("ligne %d : ", k) or ""
        if not tonumber(l.item) then return nil, where .. "choisis un objet (shift-clic)" end
        if not FIELDS[l.field] then return nil, where .. "choisis une valeur" end
        if not DIRECTION[l.cmp] then return nil, where .. "choisis un sens" end
        local v
        if l.field == "verdict" then
            if l.cmp ~= "=" then return nil, where .. "le verdict se compare avec « égal à »" end
            if not A.VERDICTS[l.value] then return nil, where .. "choisis Demande, Stable ou Saturé" end
            v = A.VERDICTS[l.value]
        else
            if type(l.value) ~= "number" then return nil, where .. "montant manquant" end
            v = FIELDS[l.field] == "money" and moneyCode(l.value) or numberCode(l.value)
        end
        if k > 1 then out[#out + 1] = l.join == "ou" and "OU" or "ET" end
        out[#out + 1] = string.format("[%d].%s %s %s", l.item, A.FieldCode(l.field), l.cmp, v)
    end
    return table.concat(out, " ")
end

-- a recipe -> Condition text (its value: the margin of crafting), or nil, the error. Recipe: { item, ingredients =
-- { { item, qty, price = fixed price in copper or nil } } }
local function craftText(c)
    if type(c) ~= "table" or not tonumber(c.item) then return nil, "choisis l'objet fabriqué (shift-clic)" end
    local ings = c.ingredients
    if type(ings) ~= "table" or not ings[1] then return nil, "ajoute au moins un ingrédient" end
    local out = { string.format("[%d].prix * %s", c.item, numberCode(A.CRAFT_CUT)) }
    for k, g in ipairs(ings) do
        if not tonumber(g.item) then return nil, string.format("ingrédient %d : choisis un objet (shift-clic)", k) end
        local q = tonumber(g.qty)
        if not q or q <= 0 or q ~= math.floor(q) then
            return nil, string.format("ingrédient %d : quantité invalide (un nombre entier, ex. 4)", k)
        end
        if g.price ~= nil and (type(g.price) ~= "number" or g.price < 0) then
            return nil, string.format("ingrédient %d : prix fixe invalide", k)
        end
        out[#out + 1] = string.format("- %d * %s", q, g.price and moneyCode(g.price) or string.format("[%d].prix", g.item))
    end
    return table.concat(out, " ") .. " > 0"
end

local function copy(t)
    if type(t) ~= "table" then return t end
    local c = {}
    for k, v in pairs(t) do c[k] = copy(v) end
    return c
end

-- spec { name, type, text (Formule libre), lines (Seuil), craft (Crafter ou vendre), note } -> a new Alerte (not
-- saved), or nil, the error
function A.Build(spec)
    local name = trim(spec.name)
    if name == "" then return nil, "donne un nom à l'Alerte" end
    local kind = spec.type or "formula"
    local a = { name = name, type = kind }
    local note = trim(spec.note)
    if note ~= "" then a.note = note end
    local text, err
    if kind == "threshold" then
        text, err = thresholdText(spec.lines)
        if text then
            a.lines = {}
            for k, l in ipairs(spec.lines) do
                a.lines[k] = { item = l.item, field = l.field, cmp = l.cmp, value = l.value, join = k > 1 and (l.join or "et") or nil }
            end
        end
    elseif kind == "craft" then
        text, err = craftText(spec.craft)
        if text then
            a.craft = { item = spec.craft.item, ingredients = {} }
            for k, g in ipairs(spec.craft.ingredients) do
                a.craft.ingredients[k] = { item = g.item, qty = g.qty, price = g.price }
            end
        end
    elseif kind == "formula" then
        text = spec.text
    else
        return nil, "type d'Alerte inconnu"
    end
    if not text then return nil, err end
    local cond
    cond, err = A.Parse(text)
    if not cond then return nil, err end
    a.text = cond.text
    return a
end

-- the fields of Alerte `a` as a spec for A.Build (a copy)
function A.Spec(a)
    return { name = a.name, type = a.type or "formula", text = a.text, lines = copy(a.lines), craft = copy(a.craft),
        note = a.note }
end

-- saves spec (A.Build) as a new active Alerte, or in place of Alerte `i` (it keeps its active box; a new Condition is
-- armed again): its index, or nil, the error
function A.Save(spec, i)
    local a, err = A.Build(spec)
    if not a then return nil, err end
    local alerts = list()
    if i then
        local old = alerts[i]
        if not old then return nil, "pas d'Alerte n° " .. tostring(i) end
        a.enabled = old.enabled
        if old.text == a.text and (old.type or "formula") == a.type then
            a.fired, a.last = old.fired, old.last
        else
            a.fired = false
        end
        alerts[i] = a
        return i
    end
    a.enabled, a.fired = true, false
    alerts[#alerts + 1] = a
    return #alerts
end

-- the saved Alertes, in order
function A.List() return VepIndustriesMarketDB and VepIndustriesMarketDB.alerts or {} end

-- adds Alerte `name` on Condition `text` (Formule libre), active: its index, or nil, the error
function A.Add(name, text, note)
    return A.Save({ name = name, type = "formula", text = text, note = note })
end

-- changes Alerte `i` into Formule libre `name` on Condition `text`: true, or nil, the error. A new Condition is armed
-- again.
function A.Update(i, name, text, note)
    local ok, err = A.Save({ name = name, type = "formula", text = text, note = note }, i)
    return ok and true, err
end

-- removes Alerte `i`: the removed one, nil when there is none
function A.Remove(i)
    local alerts = list()
    if not alerts[i] then return nil end
    return table.remove(alerts, i)
end

function A.SetEnabled(i, on)
    local a = list()[i]
    if a then a.enabled = on and true or false end
    return a ~= nil
end

-- state and values of Alerte `a` at time `now` (see A.Evaluate); a Crafter ou vendre is "craft" (its margin > 0) or
-- "sell" instead of true / false, its value the margin. nil, the error when its Condition no longer parses.
function A.State(a, now, ctx)
    local cond, err = A.Parse(a.text)
    if not cond then return nil, err end
    local state, values = A.Evaluate(cond, now, ctx)
    if a.type == "craft" and type(state) == "boolean" then state = state and "craft" or "sell" end
    return state, values
end

---------------------------------------------------------------- Explication
A.STATE_TEXT = { stale = "données trop vieilles", missing = "pas en vente", unreliable = "données insuffisantes" }
-- the subject of a Seuil line: its text (%s: the item's name), its verb (singular or plural), the participle
local SUBJECT = {
    prix = { "%s", "est", "passée" },
    stock = { "le stock de %s", "est", "passé" },
    ventes = { "les ventes de %s", "sont", "passées" },
    tendance = { "la tendance du prix de %s", "est", "passée" },
    valeur = { "la valeur vendue par jour de %s", "est", "passée" },
    verdict = { "le verdict de %s", "est" },
    prixregion = { "le prix de vente moyen dans la région (TSM) de %s", "est", "passé" },
    ventesregion = { "les ventes dans la région (TSM) de %s", "sont", "passées" },
    tauxvente = { "le taux de vente (TSM) de %s", "est", "passé" },
    prixmarche = { "la valeur de marché (TSM) de %s", "est", "passée" },
}
-- the values a Condition rewritten to read names otherwise than by their code
local READABLE = { prixregion = "prix région (TSM)", ventesregion = "ventes région (TSM)", tauxvente = "taux de vente (TSM)",
    prixmarche = "prix marché (TSM)" }
local function capital(s) return (s:gsub("^%l", string.upper)) end

-- one line of a Seuil: its sentence (without capital nor full stop) at time `now`
local function lineText(l, now, ctx)
    local sub = SUBJECT[l.field]
    local subject = string.format(sub[1], A.ItemName(l.item))
    local kind = FIELDS[l.field]
    local target = l.field == "verdict" and (A.VERDICTS[l.value] or "?") or A.ValueText(l.value, kind)
    local cond = A.Parse(thresholdText({ l }) or "")
    local state, values = "stale", {}
    if cond then state, values = A.Evaluate(cond, now, ctx) end
    local now_ = values[1] and A.ValueText(values[1].value, kind) or "?"
    if A.STATE_TEXT[state] then
        return string.format("%s %s %s : %s", subject, DIRECTION[l.cmp], target, A.STATE_TEXT[state])
    end
    local neg = state ~= true and (sub[2] == "sont" and "ne sont pas" or "n'est pas")
    if l.field == "verdict" then
        return string.format("%s %s %s", subject, neg or sub[2], target) .. (neg and " (" .. now_ .. ")" or "")
    end
    if l.cmp == "=" then
        return string.format("%s %s à %s (%s)", subject, neg or sub[2], target, now_)
    end
    return string.format("%s %s %s (%s)", subject, neg or sub[2] .. " " .. sub[3], DIRECTION[l.cmp] .. " " .. target, now_)
end

-- the Condition `text` rewritten to read: "[7080].prix > 7g50" -> "prix de Essence of Water > 7 po 50 pa"
local REWRITE = { ["<="] = "≤", [">="] = "≥", ["*"] = "×", ["/"] = "÷" }
function A.Readable(text)
    local ok, toks = pcall(tokenize, text)
    if not ok then return text end
    local out = {}
    for _, t in ipairs(toks) do
        local w
        if t.kind == "item" then w = (READABLE[t.field] or t.field) .. " de " .. A.ItemName(t.id)
        elseif t.kind == "num" then w = t.money and A.MoneyText(t.value) or decimal(t.value)
        elseif t.kind == "verdict" then w = A.VERDICTS[t.value]
        elseif t.kind == "and" then w = "ET"
        elseif t.kind == "or" then w = "OU"
        elseif t.kind == "open" then w = "("
        elseif t.kind == "close" then w = ")"
        else w = REWRITE[t.op] or t.op end
        out[#out + 1] = w
    end
    return (table.concat(out, " "):gsub("%( ", "("):gsub(" %)", ")"))
end

-- the recipe's items that keep it from being compared: names of those too old (or never seen), of those not in sale
local function craftGaps(c, now, ctx)
    local stale, missing = {}, {}
    local function check(id)
        local r = ctx.reading(id)
        if not r or (r.time and r.time < now - A.MAX_AGE) then stale[#stale + 1] = A.ItemName(id)
        elseif not r.price then missing[#missing + 1] = A.ItemName(id) end
    end
    check(c.item)
    for _, g in ipairs(c.ingredients) do if not g.price then check(g.item) end end
    return stale, missing
end

-- " Source : Auctionator, aujourd'hui." after an Explication that read a price or stock from another source than VIM's
-- scans (used), the item's name before each when it read several items (read)
local function sourcesText(used, read, now)
    local ids, items = {}, 0
    for id in pairs(used) do ids[#ids + 1] = id end
    for _ in pairs(read) do items = items + 1 end
    if not ids[1] then return "" end
    table.sort(ids)
    if items == 1 then return " Source : " .. GM.Sources.Label(used[ids[1]], now) .. "." end
    local parts = {}
    for i, id in ipairs(ids) do parts[i] = A.ItemName(id) .. " : " .. GM.Sources.Label(used[id], now) end
    return " Sources : " .. table.concat(parts, " ; ") .. "."
end

local explain
-- the Explication of Alerte `a` at time `now`: a French sentence from its type and the values of the moment, then the
-- sources other than VIM's scans it read
function A.Explain(a, now, ctx)
    ctx = ctx or context(now)
    ctx.used, ctx.read = {}, {}
    local text = explain(a, now, ctx)
    local used, read = ctx.used, ctx.read
    ctx.used, ctx.read = nil, nil
    return text .. sourcesText(used, read, now)
end

function explain(a, now, ctx)
    local state, values = A.State(a, now, ctx)
    if state == nil then return "Condition illisible : " .. tostring(values) end
    if a.type == "craft" then
        local c = a.craft
        local name = A.ItemName(c.item)
        if state == "craft" then
            return string.format("Crafte la %s : elle rapporte %s de plus que ses ingrédients.", name,
                A.MoneyText(values[1].value))
        elseif state == "sell" then
            local r = ctx.reading(c.item)
            local margin = values[1].value
            return string.format("Vends tes ingrédients : une %s (%s) rapporte %s ses ingrédients vendus séparément.",
                name, A.MoneyText(r and r.price), margin == 0 and "autant que"
                    or A.MoneyText(-margin) .. " de moins que")
        end
        local stale, missing = craftGaps(c, now, ctx)
        local gaps = state == "stale" and stale or missing
        return string.format("Crafter ou vendre la %s : %s (%s).", name, A.STATE_TEXT[state] or tostring(state),
            table.concat(gaps, ", "))
    elseif a.type == "threshold" then
        local out = {}
        for k, l in ipairs(a.lines) do
            if k > 1 then out[#out + 1] = l.join == "ou" and "ou" or "et" end
            out[#out + 1] = lineText(l, now, ctx)
        end
        return capital(table.concat(out, " ")) .. "."
    end
    local shown = {} -- the values of a Condition evaluated only
    if type(state) == "boolean" then
        for k, v in ipairs(values) do shown[k] = A.ValueText(v.value, v.kind) end
    end
    local word = state == true and "vraie" or state == false and "fausse" or A.STATE_TEXT[state] or tostring(state)
    return capital(A.Readable(a.text)) .. " : " .. word .. (shown[1] and " (" .. table.concat(shown, " · ") .. ")" or "") .. "."
end

---------------------------------------------------------------- Modèles
-- A Modèle is an Alerte kept with its items as slots to fill (VepIndustriesMarketDB.alertModels, the whole account):
-- { name, type, spec = the Alerte's fields with a slot number in place of each item (a Formule libre: "[$n]"),
-- slots = { { label, example = the item it was made from } } }. The same item is one slot.
A.MAX_SLOTS = 10

local function modelList()
    local db = VepIndustriesMarketDB
    db.alertModels = db.alertModels or {}
    return db.alertModels
end

-- the saved Modèles, in order
function A.Models() return VepIndustriesMarketDB and VepIndustriesMarketDB.alertModels or {} end

-- saves Alerte `i` as Modèle `name` (the Alerte's name when empty): its index, or nil, the error
function A.SaveModel(i, name)
    local a = list()[i]
    if not a then return nil, "pas d'Alerte n° " .. tostring(i) end
    name = trim(name)
    if name == "" then name = a.name end
    local spec = A.Spec(a)
    spec.name = nil
    local slots, slotOf = {}, {}
    local function slot(id, label)
        if not slotOf[id] then
            slots[#slots + 1] = { label = label, example = id }
            slotOf[id] = #slots
        end
        return slotOf[id]
    end
    if spec.type == "threshold" then
        for k, l in ipairs(spec.lines) do l.item = slot(l.item, string.format("objet de la ligne %d", k)) end
    elseif spec.type == "craft" then
        spec.craft.item = slot(spec.craft.item, "objet fabriqué")
        for k, g in ipairs(spec.craft.ingredients) do
            g.item = slot(g.item, string.format("ingrédient %d (× %d)", k, g.qty))
        end
    else
        spec.text = spec.text:gsub("%[(%d+)%]", function(id)
            return "[$" .. slot(tonumber(id), string.format("objet %d", #slots + 1)) .. "]"
        end)
    end
    if #slots > A.MAX_SLOTS then return nil, string.format("trop d'objets pour un Modèle (%d au plus)", A.MAX_SLOTS) end
    local models = modelList()
    models[#models + 1] = { name = name, type = spec.type, spec = spec, slots = slots }
    return #models
end

-- removes Modèle `k`: the removed one, nil when there is none
function A.RemoveModel(k)
    local models = modelList()
    if not models[k] then return nil end
    return table.remove(models, k)
end

-- Modèle `k` filled with `items` (one itemID per slot), named `name` (else "<Modèle> : <first item>"): a spec for
-- A.Build, or nil, the error
function A.ModelSpec(k, items, name, note)
    local m = A.Models()[k]
    if not m then return nil, "pas de Modèle n° " .. tostring(k) end
    for n, slot in ipairs(m.slots) do
        if not tonumber(items[n]) then return nil, "choisis un objet pour « " .. slot.label .. " » (shift-clic)" end
    end
    local spec = copy(m.spec)
    if spec.type == "threshold" then
        for _, l in ipairs(spec.lines) do l.item = items[l.item] end
    elseif spec.type == "craft" then
        spec.craft.item = items[spec.craft.item]
        for _, g in ipairs(spec.craft.ingredients) do g.item = items[g.item] end
    else
        spec.text = spec.text:gsub("%[%$(%d+)%]", function(n) return "[" .. items[tonumber(n)] .. "]" end)
    end
    name = trim(name)
    spec.name = name ~= "" and name or m.name .. " : " .. A.ItemName(items[1])
    if note ~= nil then spec.note = note end
    return spec
end

-- a new active Alerte from Modèle `k` (see A.ModelSpec): its index, or nil, the error
function A.FromModel(k, items, name, note)
    local spec, err = A.ModelSpec(k, items, name, note)
    if not spec then return nil, err end
    return A.Save(spec)
end

---------------------------------------------------------------- the Alerte added at the first load
A.SEEDS = {
    robe = { name = "Robe of Winter Night ou ses ingrédients", type = "craft", craft = { item = 14136, ingredients = {
        { item = 14048, qty = 10 }, { item = 14256, qty = 12 }, { item = 12808, qty = 4 }, { item = 7080, qty = 4 },
        { item = 14341, qty = 1 } } } },
}

-- adds, once for the account, each Alerte of A.SEEDS (VepIndustriesMarketDB.alertSeeds): deleted, it does not come
-- back. Returns how many were added.
function A.Seed()
    local db = VepIndustriesMarketDB
    db.alertSeeds = db.alertSeeds or {}
    local added = 0
    for key, spec in pairs(A.SEEDS) do
        if not db.alertSeeds[key] then
            db.alertSeeds[key] = true
            if A.Save(copy(spec)) then added = added + 1 end
        end
    end
    return added
end

-- the notifier: { { alert, values, state, text = its Explication }, ... } of the Alertes that just fired; UI.lua sets it
A.Notify = function() end

-- evaluates every active Alerte at time `now`. A Seuil or a Formule libre fires when it turns true while not fired,
-- and is armed again when evaluated false; a Crafter ou vendre fires at its first state "craft" or "sell" and each
-- time it changes. "stale", "missing" and "unreliable" change nothing. A.Notify once for all; returns the list.
function A.Check(now)
    local fired, ctx = {}, context(now)
    for _, a in ipairs(A.List()) do
        if a.enabled then
            local state, values = A.State(a, now, ctx)
            local fire = false
            if a.type == "craft" then
                if (state == "craft" or state == "sell") and state ~= a.last then
                    a.last, fire = state, true
                end
            elseif state == true and not a.fired then
                a.fired, fire = true, true
            elseif state == false then
                a.fired = false
            end
            if fire then
                fired[#fired + 1] = { alert = a, values = values, state = state, text = A.Explain(a, now, ctx) }
            end
        end
    end
    if fired[1] then A.Notify(fired) end
    return fired
end
