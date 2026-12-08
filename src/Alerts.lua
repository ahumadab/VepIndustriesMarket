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

-- value of an item -> kind of number it gives (UI.lua formats each kind)
local FIELDS = { prix = "money", stock = "count" }
local FIELD_LIST, FIELD_HINT = "prix ou stock", "« .prix » ou « .stock »"
-- copper per unit of an amount: 7g50, 70s, 1g20s5c, 15po
local MONEY = { g = 10000, po = 10000, s = 100, pa = 100, c = 1, pc = 1 }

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

-- tokens of Condition `s`: { kind = "item" (id, field, from, to: its reference's bytes), "num" (value, money),
-- "cmp" (value), at = first byte }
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
        if b then
            t.kind, t.id, t.from, t.to = "item", tonumber(id), i, b
            local dot, field = s:match("^(%s*%.%s*)([%a\128-\255]*)", b + 1)
            if not dot then fail(s, b + 1, FIELD_HINT .. " attendu après l'objet") end
            t.field = field:lower()
            if not FIELDS[t.field] then fail(s, b + 1 + #dot, "valeur inconnue « " .. field .. " » : " .. FIELD_LIST) end
            i = b + 1 + #dot + #field
        elseif c:match("%d") then
            t.kind = "num"
            t.value, t.money, i = number(s, i)
        elseif c == "<" or c == ">" then
            t.kind, t.value, i = "cmp", c, i + 1
        else
            fail(s, i, "caractère inattendu « " .. (s:match("^[\194-\244][\128-\191]+", i) or c) .. " »")
        end
        toks[#toks + 1] = t
    end
end

local parsed = {} -- [canonical text] = condition: stored texts hold item IDs only, so parse the same every time

-- Condition `text` -> { op = "cmp", cmp, a, b, text (canonical: item IDs) } with operands { op = "ref", id, field,
-- kind } or { op = "num", value, kind }; nil, error message with its position (in characters), position otherwise.
function A.Parse(text)
    if type(text) ~= "string" then return nil, "Condition vide", 1 end
    if parsed[text] then return parsed[text] end
    local ok, res = pcall(function()
        local s = text
        local toks, p, refs = tokenize(s), 1, 0
        local function operand()
            local t = toks[p]
            if not t or (t.kind ~= "item" and t.kind ~= "num") then
                fail(s, t and t.at or #s + 1, "objet ou nombre attendu")
            end
            p = p + 1
            if t.kind == "item" then
                refs = refs + 1
                return { op = "ref", id = t.id, field = t.field, kind = FIELDS[t.field] }
            end
            return { op = "num", value = t.value, kind = t.money and "money" or "number" }
        end
        local a = operand()
        local t = toks[p]
        if not t or t.kind ~= "cmp" then fail(s, t and t.at or #s + 1, "comparaison attendue : < ou >") end
        p = p + 1
        local cond = { op = "cmp", cmp = t.value, a = a, b = operand() }
        if toks[p] then fail(s, toks[p].at, "texte en trop") end
        if refs == 0 then fail(s, 1, "aucun objet dans la Condition") end
        -- canonical text: each item reference as [itemID]
        local out, from = {}, 1
        for _, k in ipairs(toks) do
            if k.kind == "item" then
                out[#out + 1] = s:sub(from, k.from - 1) .. "[" .. k.id .. "]"
                from = k.to + 1
            end
        end
        cond.text = table.concat(out) .. s:sub(from)
        return cond
    end)
    if not ok then
        if type(res) == "table" then return nil, res.msg, res.pos end
        error(res, 0)
    end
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

-- what one evaluation reads, cached: Dernier relevé per item, flags of the values read
local function context(now)
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    local readings = {}
    local ctx = { now = now }
    function ctx.reading(id)
        if readings[id] == nil then readings[id] = M.LastReading(id, faction) or false end
        return readings[id] or nil
    end
    return ctx
end

-- value of operand `node`: number (nil when the data lacks it), its kind; marks ctx.stale / ctx.missing
local function value(node, ctx)
    if node.op == "num" then return node.value, node.kind end
    local r = ctx.reading(node.id)
    if not r or r.time < ctx.now - A.MAX_AGE then ctx.stale = true end
    if not r then return nil, node.kind end
    if node.field == "prix" then
        if not r.price then ctx.missing = true end
        return r.price, node.kind
    end
    return r.stock, node.kind
end

local COMPARE = {
    ["<"] = function(a, b) return a < b end,
    [">"] = function(a, b) return a > b end,
}

-- Condition `cond` (A.Parse) at time `now`: state, values. state: true or false; "stale" when an item's Dernier relevé
-- is older than A.MAX_AGE or missing; "missing" when an item it reads the price of has none in sale. values: per
-- comparison, { value, kind } of its side that is not a plain number (the left one when both are not).
function A.Evaluate(cond, now, ctx)
    ctx = ctx or context(now)
    ctx.stale, ctx.missing = nil, nil
    local a, ka = value(cond.a, ctx)
    local b, kb = value(cond.b, ctx)
    local shown = cond.a.op == "num" and { value = b, kind = kb } or { value = a, kind = ka }
    local result = a ~= nil and b ~= nil and COMPARE[cond.cmp](a, b)
    local state = ctx.stale and "stale" or ctx.missing and "missing" or result
    return state, { shown }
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
-- evaluated false are armed again; "stale" and "missing" change nothing. Returns the list notified.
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
