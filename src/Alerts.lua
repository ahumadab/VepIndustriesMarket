-- VepIndustriesMarket alerts (#67): Conditions on items written by the player, checked after each full scan and each
-- Comparison received in game and kept. An Alerte fires once when its Condition turns true, and again only after its
-- Condition was evaluated false. No UI: A.Notify, the notifier, is set by UI.lua (chat, banner, sound) and replaced
-- in the tests. Saved in VepIndustriesMarketDB.alerts = { { name, text, enabled, fired } } (the whole account), the
-- Condition as text with item IDs ("[7080]"), shown with item names (A.Display) and parsed again when checked.
local GM = VepIndustriesMarket
local M = GM.Market
GM.Alerts = GM.Alerts or {}
local A = GM.Alerts

-- a Dernier relevé older than this is too old to act on (state "stale")
A.MAX_AGE = 86400

-- value of an item -> kind of number it gives (UI.lua formats each kind): prix and stock from the Dernier relevé,
-- the others from Market.Report
local FIELDS = { prix = "money", stock = "count", ventes = "perDay", verdict = "verdict", tendance = "percent",
    valeur = "money" }
local FIELD_LIST = "prix, stock, ventes, verdict, tendance ou valeur"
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
        if readings[id] == nil then readings[id] = M.LastReading(id, faction) or false end
        return readings[id] or nil
    end
    function ctx.report(id)
        reports[id] = reports[id] or M.Report(id)
        return reports[id]
    end
    return ctx
end

-- value of item `id`'s field from Market.Report; marks ctx.unreliable when not reliable (or absent)
local function reported(ctx, id, field)
    local r = ctx.report(id)
    local v
    if field == "tendance" then
        v = r.trend.price and math.floor(r.trend.price * 10000 + 0.5) / 100 -- in %, to the hundredth
    else
        if field == "ventes" then v = r.estimatedSalesPerDay
        elseif field == "valeur" then v = r.goldPerDay
        elseif r.verdict ~= "none" then v = r.verdict end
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
    if not r or r.time < ctx.now - A.MAX_AGE then ctx.stale = true end
    if node.field == "prix" then
        if r and not r.price then ctx.missing = true end
        return r and r.price
    elseif node.field == "stock" then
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

-- the saved Alertes, in order
function A.List() return VepIndustriesMarketDB and VepIndustriesMarketDB.alerts or {} end

-- adds Alerte `name` on Condition `text`, active: its index, or nil, the error
function A.Add(name, text)
    name = trim(name)
    if name == "" then return nil, "donne un nom à l'Alerte" end
    local cond, err = A.Parse(text)
    if not cond then return nil, err end
    local alerts = list()
    alerts[#alerts + 1] = { name = name, text = cond.text, enabled = true, fired = false }
    return #alerts
end

-- changes the name and Condition of Alerte `i`: true, or nil, the error. A new Condition is armed again.
function A.Update(i, name, text)
    local a = list()[i]
    if not a then return nil, "pas d'Alerte n° " .. tostring(i) end
    name = trim(name)
    if name == "" then return nil, "donne un nom à l'Alerte" end
    local cond, err = A.Parse(text)
    if not cond then return nil, err end
    if cond.text ~= a.text then a.fired = false end
    a.name, a.text = name, cond.text
    return true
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

-- state and values of Alerte `a` at time `now` (see A.Evaluate); nil, the error when its Condition no longer parses
function A.State(a, now, ctx)
    local cond, err = A.Parse(a.text)
    if not cond then return nil, err end
    return A.Evaluate(cond, now, ctx)
end

-- the notifier: { { alert, values }, ... } of the Alertes that just fired; UI.lua sets it
A.Notify = function() end

-- evaluates every active Alerte at time `now`: those turning true while not fired fire (A.Notify, once for all), those
-- evaluated false are armed again; "stale", "missing" and "unreliable" change nothing. Returns the list notified.
function A.Check(now)
    local fired, ctx = {}, context(now)
    for _, a in ipairs(A.List()) do
        if a.enabled then
            local state, values = A.State(a, now, ctx)
            if state == true and not a.fired then
                a.fired = true
                fired[#fired + 1] = { alert = a, values = values }
            elseif state == false then
                a.fired = false
            end
        end
    end
    if fired[1] then A.Notify(fired) end
    return fired
end
