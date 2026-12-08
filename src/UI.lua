-- VepIndustriesMarket UI: trend line in item tooltips + a small window with price (line), stock and estimated sales
-- per day (bars, each on its own scale) over the history.
local GM = VepIndustriesMarket
local M = GM.Market

local LABEL = { demand = "Demande", stable = "Stable", saturated = "Saturé", none = "Pas assez de données" }
local COLOR = {
    demand = { 0.30, 1.00, 0.30 },
    stable = { 1.00, 0.85, 0.20 },
    saturated = { 1.00, 0.35, 0.35 },
    none = { 0.60, 0.60, 0.60 },
}
local PRICE, STOCK, SALES = { 1.00, 0.82, 0.00 }, { 0.45, 0.70, 1.00 }, { 0.30, 0.90, 0.40 }
local TITLE = { 1.00, 0.82, 0.00 } -- tooltip label, the game's gold
-- text only: muted (not reliable, day counts), bright (reliable values), a % change (neutral, good, bad), coins
local TEXT = { muted = { 0.616, 0.616, 0.616 }, bright = { 1.00, 1.00, 1.00 }, neutral = { 0.80, 0.80, 0.80 },
    good = { 0.40, 1.00, 0.40 }, bad = { 1.00, 0.40, 0.40 } }
local COIN_ICON = {
    g = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t",
    s = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t",
    c = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t",
}
local function hex(c) return string.format("|cff%02x%02x%02x", math.floor(c[1] * 255), math.floor(c[2] * 255),
        math.floor(c[3] * 255)) end
-- invert: for stock, more is bad for a seller (red)
local function pct(x, invert)
    if not x then return "?" end
    local v = math.floor(x * 100 + (x >= 0 and 0.5 or -0.5))
    local good = invert and v < 0 or (not invert and v > 0)
    local c = hex(v == 0 and TEXT.neutral or (good and TEXT.good or TEXT.bad))
    return string.format("%s%+d%%|r", c, v)
end

-- 2.5 -> "2,5", 72.4 -> "72": one decimal below 10, French comma
local function perDayText(perDay)
    return perDay < 10 and (string.format("%.1f", perDay):gsub("%.0$", ""):gsub("%.", ",")) or
        string.format("%d", math.floor(perDay + 0.5))
end

-- 8100000 copper -> "810<gold icon>", 4500 -> "45<silver icon>": an order of magnitude
local function roughMoney(c)
    if c >= 10000 then return string.format("%d", math.floor(c / 10000 + 0.5)) .. COIN_ICON.g end
    return string.format("%d", math.floor(c / 100 + 0.5)) .. COIN_ICON.s
end

-- the estimated sales and gold per day alone, as in TrendText (tooltip, under the advice)
function GM.SalesText(r)
    local c = hex(r.confidence == "high" and TEXT.bright or TEXT.muted)
    return c .. "≈ " .. perDayText(r.estimatedSalesPerDay or 0) .. "/jour|r"
        .. (r.goldPerDay and c .. " · ≈ " .. roughMoney(r.goldPerDay) .. "/jour|r" or "")
end

-- 600 -> "< 1 h", 3 h -> "~3 h", 2 days -> "~2 j", beyond a week (or no sale measured) -> "> 7 j"
local function sellDuration(s)
    if s < 3600 then return "< 1 h" end
    if s < 86400 then return string.format("~%d h", math.floor(s / 3600 + 0.5)) end
    if s <= 7 * 86400 then return string.format("~%d j", math.floor(s / 86400 + 0.5)) end
    return "> 7 j"
end

-- Time to sell from r.selling (Market.Report): the lowest price only (tooltip), or the three prices one per line,
-- indented under "Vendu en :" (window, all); greyed while the estimated sales are not reliable. nil without it.
function GM.SellText(r, all)
    local s = r.selling
    if not s then return nil end
    local c = hex(r.confidence == "high" and TEXT.bright or TEXT.muted)
    local function line(i) return GM.Money(s[i].price) .. c .. "  " .. sellDuration(s[i].seconds) .. "|r" end
    if not all then return line(1) end
    local lines = {}
    for i = 1, #s do lines[i] = "    - " .. line(i) end
    return table.concat(lines, "\n")
end

-- the longest a seller is advised to wait: a 12 h auction
local ADVICE_WAIT = 12 * 3600

-- One sentence for a player who doesn't read figures (r: a Market.Report): the verdict, the price to sell at (the
-- highest of r.selling that sells within ADVICE_WAIT, else just under the lowest), how long it takes, and, while the
-- estimated sales are not reliable, how many hours of scans it rests on.
function GM.AdviceText(r)
    local s = r.selling
    if not s then return hex(TEXT.muted) .. "Pas encore assez de scans pour conseiller|r" end
    local txt
    if r.verdict == "saturated" then
        local stock = 0
        for _, t in ipairs(r.tiers or {}) do stock = stock + t.size * t.count end
        local perDay = r.estimatedSalesPerDay or 0
        txt = hex(COLOR.saturated) .. "Marché saturé|r : " .. (perDay > 0
            and sellDuration(stock / perDay * 86400) .. " de stock devant toi, attends ou vends moins cher"
            or "rien ne se vend, attends ou vends ailleurs")
    else
        local pick = s[1]
        for i = 2, #s do if s[i].seconds <= ADVICE_WAIT then pick = s[i] end end
        local head = r.verdict == "demand" and hex(COLOR.demand) .. "Bonne vente|r"
            or r.verdict == "stable" and hex(COLOR.stable) .. "Vente correcte|r" or "À tester"
        txt = head .. " : vends à " .. GM.Money(pick.price) .. ", parti en " .. sellDuration(pick.seconds)
    end
    if r.confidence ~= "high" then
        txt = txt .. " " .. hex(TEXT.muted) .. string.format("(%d h de mesures, à confirmer)|r",
            math.floor((r.estimatedSalesSeconds or 0) / 3600 + 0.5))
    end
    return txt
end

-- r: a Market.Report; sep: between the verdict and the estimated sales, "  " by default (tooltip), a line break in
-- the window, too narrow for both on one line
function GM.TrendText(r, sep)
    sep = sep or "  "
    local v, trend = r.verdict, r.trend
    local txt = hex(COLOR[v]) .. LABEL[v] .. "|r"
    local sales = r.source == "sales"
    if trend.price then -- nil when the trend has no verdict, even under a verdict from the sales
        txt = txt .. "  prix " .. pct(trend.price) .. "  stock " .. pct(trend.stock, true)
    elseif v == "none" and trend.age and trend.age > M.WINDOW then
        txt = hex(COLOR.none) .. "Données vieilles de " .. trend.age .. " j|r"
    end
    txt = txt .. string.format(" %s(%d j)|r", hex(TEXT.muted), (sales and r.estimatedSalesDays or trend.days) or 0)
    local perDay = r.estimatedSalesPerDay
    if r.scarce then -- a few minutes compared: "0/jour" would read as "does not sell"
        txt = txt .. sep .. hex(TEXT.muted) .. "pas assez de scans|r"
    elseif perDay then -- grey while not reliable
        local c = hex(r.confidence == "high" and TEXT.bright or TEXT.muted)
        txt = txt .. sep .. c .. "≈ " .. perDayText(perDay) .. "/jour|r"
        if r.goldPerDay then txt = txt .. c .. " · ≈ " .. roughMoney(r.goldPerDay) .. "/jour|r" end
    end
    return txt
end

---------------------------------------------------------------- window
local W, H, SPAN = 340, 120, 21
local f = CreateFrame("Frame", "VepIndustriesMarketTrendFrame", UIParent, "BackdropTemplate")
f:SetSize(W + 30, H + 238) -- fit() resizes it to its text
f:SetPoint("CENTER", 300, 100)
f:SetFrameStrata("DIALOG")
f:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true,
    tileSize = 16,
    edgeSize = 14,
    insets = { left = 3, right = 3, top = 3, bottom = 3 }
})
f:SetBackdropColor(0.05, 0.05, 0.08, 0.92)
f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
local function startMoving() f:StartMoving() end
local function stopMoving()
    f:StopMovingOrSizing()
    local p, _, rp, x, y = f:GetPoint()
    VepIndustriesMarketDB.ui = { p, rp, x, y, shown = true }
end
f:SetScript("OnDragStart", startMoving)
f:SetScript("OnDragStop", stopMoving)
f:Hide()
tinsert(UISpecialFrames, "VepIndustriesMarketTrendFrame")

local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -2, -2)

local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
title:SetPoint("TOPLEFT", 14, -12); title:SetText("VepIndustries Market - tendance")
local nameFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
nameFS:SetPoint("TOPLEFT", 14, -30); nameFS:SetWidth(W - 20); nameFS:SetJustifyH("LEFT")
local verdictFS = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
verdictFS:SetPoint("TOPLEFT", 14, -52); verdictFS:SetJustifyH("LEFT"); verdictFS:SetText("")
local hintFS = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
hintFS:SetPoint("BOTTOMLEFT", 14, 8)
hintFS:SetText("Survole un objet.  /vim item <lien> pour figer, /vim unpin")

local graph = CreateFrame("Frame", nil, f)
graph:SetSize(W, H); graph:SetPoint("TOPLEFT", 15, -184)
local gbg = graph:CreateTexture(nil, "BACKGROUND"); gbg:SetAllPoints(); gbg:SetColorTexture(1, 1, 1, 0.04)
local maxPFS = graph:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); maxPFS:SetPoint("BOTTOMLEFT", graph,
    "TOPLEFT", 0, 2)
local maxSFS = graph:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); maxSFS:SetPoint("BOTTOMRIGHT", graph,
    "TOPRIGHT", 0, 2)
maxSFS:SetTextColor(STOCK[1], STOCK[2], STOCK[3])
local maxSalesFS = graph:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
maxSalesFS:SetPoint("BOTTOM", graph, "TOP", 0, 2); maxSalesFS:SetTextColor(SALES[1], SALES[2], SALES[3])
local legendFS = graph:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
legendFS:SetPoint("TOP", graph, "BOTTOM", 0, -20)
legendFS:SetText(hex(PRICE) .. "Prix minimum|r   " .. hex(STOCK) .. "Stock|r   " .. hex(SALES) .. "Ventes estimées|r   "
    .. hex(COLOR.none) .. "(gris : pas fiables)|r")
local emptyFS = graph:CreateFontString(nil, "OVERLAY", "GameFontDisable"); emptyFS:SetPoint("CENTER")

-- day axis, column i = SPAN - i days ago: a tick under each day, a line and a label every week back from today
local BW = W / SPAN
local function dayLabel(ago) return ago == 0 and "aujourd'hui" or ("il y a " .. ago .. " j") end
for i = 1, SPAN do
    local ago, x = SPAN - i, (i - 1) * BW + BW / 2
    local tick = graph:CreateTexture(nil, "BORDER"); tick:SetColorTexture(1, 1, 1, 0.3)
    tick:SetSize(1, 3); tick:SetPoint("TOP", graph, "BOTTOMLEFT", x, 0)
    if ago % 7 == 0 and ago > 0 then
        local week = graph:CreateTexture(nil, "BORDER"); week:SetColorTexture(1, 1, 1, 0.12)
        week:SetSize(1, H); week:SetPoint("BOTTOM", graph, "BOTTOMLEFT", x, 0)
    end
    if ago % 7 == 0 or i == 1 then
        local label = graph:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); label:SetText(dayLabel(ago))
        if i == 1 then label:SetPoint("TOPLEFT", graph, "BOTTOMLEFT", 0, -5)
        elseif ago == 0 then label:SetPoint("TOPRIGHT", graph, "BOTTOMRIGHT", 0, -5)
        else label:SetPoint("TOP", graph, "BOTTOMLEFT", x, -5) end
    end
end

local bars, salesBars, lines, dots = {}, {}, {}, {}
local function bar(i)
    if not bars[i] then
        bars[i] = graph:CreateTexture(nil, "ARTWORK"); bars[i]:SetColorTexture(STOCK[1], STOCK[2], STOCK[3], 0.45)
    end
    return bars[i]
end
local function salesBar(i)
    if not salesBars[i] then salesBars[i] = graph:CreateTexture(nil, "ARTWORK") end
    return salesBars[i]
end
local function line(i)
    if not lines[i] then
        lines[i] = graph:CreateLine(nil, "OVERLAY"); lines[i]:SetThickness(2); lines[i]:SetColorTexture(PRICE[1], PRICE[2], PRICE[3], 1)
    end
    return lines[i]
end
local function dot(i)
    if not dots[i] then
        dots[i] = graph:CreateTexture(nil, "OVERLAY"); dots[i]:SetColorTexture(1, 0.9, 0.3, 1); dots[i]:SetSize(5, 5)
    end
    return dots[i]
end
local function hideAll()
    for _, t in ipairs(bars) do t:Hide() end
    for _, t in ipairs(salesBars) do t:Hide() end
    for _, t in ipairs(lines) do t:Hide() end
    for _, t in ipairs(dots) do t:Hide() end
end

-- 123456 -> "12<gold icon> 34<silver icon> 56<copper icon>": the game's coin icons, which Auctionator uses on Forever
-- too (GetCoinTextureString is missing there); letters read as units of time next to "~2 h"
function GM.Money(c)
    if not c then return "?" end
    c = math.floor(c)
    local g, s, cu = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    local out = {}
    if g > 0 then out[#out + 1] = g .. COIN_ICON.g end
    if s > 0 or g > 0 then out[#out + 1] = s .. COIN_ICON.s end
    if cu > 0 or #out == 0 then out[#out + 1] = cu .. COIN_ICON.c end
    return table.concat(out, " ")
end
local money = GM.Money

-- hovering a day lists its values: view = { first = Auctionator day of column 1, hist = { [day] = entry }, daily }
local view = { hist = {}, daily = {} }
local function showDay(col)
    local ago = SPAN - col.index
    GameTooltip:SetOwner(col, "ANCHOR_RIGHT")
    GameTooltip:AddLine(date("%d/%m", time() - ago * 86400) .. " (" .. dayLabel(ago) .. ")")
    local day = view.first and view.first + col.index - 1
    local h, d = view.hist[day] or {}, view.daily[day] or {}
    if h.price then GameTooltip:AddDoubleLine("Prix minimum", money(h.price), PRICE[1], PRICE[2], PRICE[3], 1, 1, 1) end
    if h.stock then GameTooltip:AddDoubleLine("Stock", tostring(h.stock), STOCK[1], STOCK[2], STOCK[3], 1, 1, 1) end
    if d.scarce then
        GameTooltip:AddDoubleLine("Ventes estimées", hex(TEXT.muted) .. "pas assez de scans|r",
            SALES[1], SALES[2], SALES[3])
    elseif d.estimatedSalesPerDay then
        GameTooltip:AddDoubleLine("Ventes estimées", hex(d.reliable and TEXT.bright or TEXT.muted) .. "≈ "
            .. perDayText(d.estimatedSalesPerDay) .. "/jour" .. (d.reliable and "" or " (pas fiable)") .. "|r",
            SALES[1], SALES[2], SALES[3])
    end
    if not (h.price or h.stock or d.estimatedSalesPerDay) then
        GameTooltip:AddLine("Aucune donnée ce jour", COLOR.none[1], COLOR.none[2], COLOR.none[3])
    end
    GameTooltip:Show()
end
for i = 1, SPAN do
    local col = CreateFrame("Button", nil, graph)
    col.index = i
    col:SetSize(BW, H); col:SetPoint("BOTTOMLEFT", graph, "BOTTOMLEFT", (i - 1) * BW, 0)
    local hl = col:CreateTexture(nil, "HIGHLIGHT"); hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)
    col:RegisterForDrag("LeftButton") -- the columns cover the graph: dragging them still moves the window
    col:SetScript("OnDragStart", startMoving)
    col:SetScript("OnDragStop", stopMoving)
    col:SetScript("OnEnter", showDay)
    col:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local current, pinned
local tab = "trend" -- the window's tab: "trend" (an item's graph) or "alerts"
-- the window to its text: as wide as the longest line (never under the graph's width), the graph centred just under
-- the last line
local function fit()
    local w = math.max(W + 30, verdictFS:GetStringWidth() + 28)
    local top = 52 + verdictFS:GetStringHeight() + 22
    nameFS:SetWidth(w - 50)
    graph:ClearAllPoints(); graph:SetPoint("TOP", f, "TOP", 0, -top)
    f:SetSize(w, top + H + 54)
end

function GM.ShowItem(itemID, force)
    if not itemID then return end
    if pinned and not force then return end
    current = itemID
    if tab ~= "trend" then return end -- drawn when its tab shows again
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID) or ("item " .. itemID)
    nameFS:SetText((name or "?") .. (pinned and " " .. hex(TEXT.muted) .. "(figé)|r" or ""))
    local r = M.Report(itemID)
    local hist, today = r.history, r.today
    hideAll()
    local first = today and today - SPAN + 1
    view = { first = first, hist = {}, daily = r.daily }
    if #hist == 0 or not today then
        verdictFS:SetText(hex(COLOR.none) .. "Aucune donnée Auctionator pour cet objet.|r")
        emptyFS:SetText("Fais un Full Scan à l'hôtel des ventes"); emptyFS:Show()
        maxPFS:SetText(""); maxSFS:SetText(""); maxSalesFS:SetText("")
        fit()
        return
    end
    emptyFS:Hide()
    local last = hist[#hist]
    local sell = GM.SellText(r, true)
    verdictFS:SetText(GM.AdviceText(r) .. "\n" .. GM.TrendText(r, "\n") .. "\n" .. hex(TEXT.bright) .. "Min actuel|r " .. money(last.price) ..
        "  " .. hex(STOCK) .. "stock|r " .. (last.stock or "?")
        .. (sell and "\n" .. hex(TEXT.bright) .. "Vendu en :|r\n" .. sell or ""))
    fit()

    local pts, maxP, minP, maxS = {}, 0, math.huge, 0
    for _, e in ipairs(hist) do
        if e.day >= first then
            pts[#pts + 1] = e
            view.hist[e.day] = e
            if e.price then
                maxP = math.max(maxP, e.price); minP = math.min(minP, e.price)
            end
            if e.stock then maxS = math.max(maxS, e.stock) end
        end
    end
    local compared, maxSales = {}, 0 -- days with estimated sales
    for day, d in pairs(r.daily) do
        if day >= first and day <= today and d.estimatedSalesPerDay then
            compared[day] = d
            maxSales = math.max(maxSales, d.estimatedSalesPerDay)
        end
    end
    maxPFS:SetText(maxP > 0 and ("max " .. money(maxP)) or "")
    maxSFS:SetText(maxS > 0 and ("stock max " .. maxS) or "")
    maxSalesFS:SetText(next(compared) and ("max " .. perDayText(maxSales) .. "/j") or "")
    local half = math.max(1, (BW - 2) / 2) -- stock bar on the left of the day, estimated sales on the right
    local si = 0
    for day, d in pairs(compared) do
        si = si + 1
        local b, c = salesBar(si), d.reliable and SALES or COLOR.none
        b:SetColorTexture(c[1], c[2], c[3], d.reliable and 0.70 or 0.45)
        b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT", graph, "BOTTOMLEFT", (day - first) * BW + 1 + half, 0)
        b:SetSize(half, math.max(1, maxSales > 0 and d.estimatedSalesPerDay / maxSales * H or 0)); b:Show()
    end
    local function px(day) return (day - first) * BW + BW / 2 end
    -- price axis starts at 0 so a small move does not look like a crash/explosion
    local function py(p)
        if maxP <= 0 then return H / 2 end
        return 4 + p / (maxP * 1.1) * (H - 8)
    end
    local prevX, prevY, li = nil, nil, 0
    for i, e in ipairs(pts) do
        if e.stock and maxS > 0 then
            local b = bar(i)
            b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT", graph, "BOTTOMLEFT", (e.day - first) * BW + 1, 0)
            b:SetSize(half, math.max(1, e.stock / maxS * H)); b:Show()
        end
        if e.price then
            local x, y = px(e.day), py(e.price)
            local d = dot(i); d:ClearAllPoints(); d:SetPoint("CENTER", graph, "BOTTOMLEFT", x, y); d:Show()
            if prevX then
                li = li + 1
                local l = line(li)
                l:SetStartPoint("BOTTOMLEFT", graph, prevX, prevY); l:SetEndPoint("BOTTOMLEFT", graph, x, y); l:Show()
            end
            prevX, prevY = x, y
        end
    end
end

function GM.ToggleWindow(show)
    if show == nil then show = not f:IsShown() end
    if show then
        f:Show(); GM.ShowTab(tab)
    else f:Hide() end
    VepIndustriesMarketDB.ui = VepIndustriesMarketDB.ui or {}
    VepIndustriesMarketDB.ui.shown = show
end

---------------------------------------------------------------- tooltip
local function onItemTooltip(tooltip, itemID)
    if not itemID or not tooltip.AddDoubleLine then return end
    if VepIndustriesMarketDB and VepIndustriesMarketDB.tooltip == false then return end
    local r = M.Report(itemID)
    if #r.history > 0 or r.source == "sales" then
        -- the advice first; with it, the sales figures alone (the trend's percentages stay in the /vim window)
        tooltip:AddDoubleLine(hex(TITLE) .. "Conseil|r", GM.AdviceText(r))
        tooltip:AddDoubleLine(hex(TITLE) .. (r.source == "sales" and "Ventes estimées " or "Tendance ") .. M.WINDOW
            .. " j|r", r.selling and GM.SalesText(r) or GM.TrendText(r))
    end
    if f:IsShown() and tooltip == GameTooltip then GM.ShowItem(itemID) end
end

if TooltipDataProcessor and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
        if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
        local id = data and data.id
        if not id and tooltip.GetItem then
            local _, link = tooltip:GetItem()
            id = link and tonumber(link:match("item:(%d+)"))
        end
        onItemTooltip(tooltip, id)
    end)
else
    GameTooltip:HookScript("OnTooltipSetItem", function(tt)
        local _, link = tt:GetItem()
        onItemTooltip(tt, link and tonumber(link:match("item:(%d+)")))
    end)
end

---------------------------------------------------------------- alerts
local AL = GM.Alerts
-- an Alerte's state (Alerts.Evaluate): its label and colour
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
    if v.kind == "count" then return string.format("%d", math.floor(x + 0.5)) end
    if v.kind == "perDay" and x >= 0 then return perDayText(x) .. "/jour" end
    if v.kind == "percent" then return string.format("%+d %%", math.floor(x + 0.5)) end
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

-- banner at the top of the screen: the Alerte's name (or how many fired), its Explication under it
local banner = CreateFrame("Frame", "VepIndustriesMarketAlertBanner", UIParent)
banner:SetSize(700, 90); banner:SetPoint("TOP", UIParent, "TOP", 0, -150); banner:SetFrameStrata("HIGH")
banner:Hide()
local bannerTitle = banner:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
bannerTitle:SetPoint("TOP", banner, "TOP", 0, 0)
local bannerDetail = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
bannerDetail:SetPoint("TOP", bannerTitle, "BOTTOM", 0, -6); bannerDetail:SetWidth(680)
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

local ALERT_USAGE = "/vim alerte <nom> : <condition> (ex. : /vim alerte Vends les essences : [Essence of Water].prix > 7g50)"
    .. " | /vim alertes | /vim alerte suppr <n>"

local function listAlerts()
    local alerts, now = AL.List(), time()
    if not alerts[1] then return GM.Say("aucune Alerte. " .. ALERT_USAGE) end
    GM.Say(#alerts .. (#alerts > 1 and " Alertes :" or " Alerte :"))
    for i, a in ipairs(alerts) do
        GM.Say(string.format("%d. %s%s (%s) — %s", i, a.name, a.enabled and "" or hex(TEXT.muted) .. " (désactivée)|r",
            AL.TYPES[a.type or "formula"], GM.AlertStateText(AL.State(a, now))))
        GM.Say("    " .. GM.AlertExplanation(a, now))
    end
end

-- /vim alerte <name> : <condition>, /vim alerte suppr <n>
local function alertCommand(rest)
    local n = rest:match("^suppr%s+(%d+)%s*$")
    if n then
        local a = AL.Remove(tonumber(n))
        GM.RefreshAlerts()
        return GM.Say(a and string.format("Alerte « %s » supprimée.", a.name)
            or "pas d'Alerte n° " .. n .. " : /vim alertes les liste.")
    end
    -- the name first: no item link nor bracket before the colon
    local name, text = rest:match("^([^:|%[]-)%s*:%s*(.-)%s*$")
    if not name or name == "" or text == "" then return GM.Say(ALERT_USAGE) end
    local i, err = AL.Add(name, text)
    if not i then return GM.Say(hex(TEXT.bad) .. "Condition refusée|r : " .. err) end
    local a = AL.List()[i]
    GM.Say(string.format("Alerte %d « %s » ajoutée : %s — %s", i, a.name, AL.Display(a.text),
        GM.AlertStateText(AL.State(a, time()))))
    GM.RefreshAlerts()
end

---------------------------------------------------------------- alerts tab of the window
-- tabs under the window, as the game's. The tab: name and Condition fields (shift-click inserts an item link), the state and value computed at each
-- keystroke, Ajouter / Enregistrer, the example, and the list of Alertes (active box, Modifier, Supprimer)
local PANEL_W, PANEL_H, ROW_H, ROWS = 480, 430, 34, 6
local EXAMPLE_NAME, EXAMPLE = "Robe ou essences", "[14136].prix * 0.95 - 4 * [7080].prix - 15g < 0"

local tabTrend = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
tabTrend:SetSize(90, 22); tabTrend:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 10, 2); tabTrend:SetText("Tendance")
local tabAlerts = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
tabAlerts:SetSize(90, 22); tabAlerts:SetPoint("LEFT", tabTrend, "RIGHT", 4, 0); tabAlerts:SetText("Alertes")

local panel = CreateFrame("Frame", nil, f)
panel:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -36); panel:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 10)
panel:Hide()

local function label(text, y)
    local fs = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fs:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, y); fs:SetText(text)
    return fs
end
local function editBox(name, w, y)
    local e = CreateFrame("EditBox", name, panel, "InputBoxTemplate")
    e:SetSize(w, 20); e:SetPoint("TOPLEFT", panel, "TOPLEFT", 80, y); e:SetAutoFocus(false); e:SetMaxLetters(2000)
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    return e
end
local function button(text, w, ...)
    local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    b:SetSize(w, 22); b:SetPoint(...); b:SetText(text)
    return b
end
label("Nom", -4)
local nameBox = editBox("VepIndustriesMarketAlertName", 300, 0)
label("Condition", -32)
local condBox = editBox("VepIndustriesMarketAlertCondition", 370, -28)
local hintAlerts = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
hintAlerts:SetPoint("TOPLEFT", panel, "TOPLEFT", 80, -52)
hintAlerts:SetText("Shift-clic sur un objet pour l'insérer. prix stock ventes verdict tendance valeur, + - * /, < > =, ET OU")
local liveFS = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
liveFS:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -72); liveFS:SetWidth(PANEL_W - 28); liveFS:SetJustifyH("LEFT")
local addBtn = button("Ajouter", 100, "TOPLEFT", panel, "TOPLEFT", 0, -98)
local cancelBtn = button("Annuler", 80, "LEFT", addBtn, "RIGHT", 6, 0)
local exampleBtn = button("Exemple : robe ou essences", 190, "TOPRIGHT", panel, "TOPRIGHT", 0, -98)
cancelBtn:Hide()
local listFS = label("Alertes", -132)
local moreFS = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
moreFS:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -150 - ROWS * ROW_H)

local editing -- index of the Alerte in the fields, nil for a new one

-- the state and value of the Condition being written, or why it does not parse
local function refreshLive()
    local text = condBox:GetText() or ""
    if text:match("^%s*$") then
        return liveFS:SetText(hex(TEXT.muted) .. "Écris une Condition, ex. [Essence of Water].prix > 7g50|r")
    end
    local cond, err = AL.Parse(text)
    if not cond then return liveFS:SetText(hex(TEXT.bad) .. err .. "|r") end
    liveFS:SetText(GM.AlertStateText(AL.Evaluate(cond, time())))
end

local function clearFields()
    editing = nil
    nameBox:SetText(""); condBox:SetText("")
    addBtn:SetText("Ajouter"); cancelBtn:Hide()
    refreshLive()
end

local rows, refreshList = {}, nil
for i = 1, ROWS do
    local y = -150 - (i - 1) * ROW_H
    local row = {}
    row.check = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    row.check:SetSize(24, 24); row.check:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, y)
    row.title = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.title:SetPoint("TOPLEFT", panel, "TOPLEFT", 28, y - 2); row.title:SetWidth(PANEL_W - 210)
    row.title:SetJustifyH("LEFT"); row.title:SetWordWrap(false)
    row.text = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.text:SetPoint("TOPLEFT", panel, "TOPLEFT", 28, y - 17); row.text:SetWidth(PANEL_W - 210)
    row.text:SetJustifyH("LEFT"); row.text:SetWordWrap(false)
    -- hovering the row's text shows its whole Explication, note and Condition
    row.hover = CreateFrame("Button", nil, panel)
    row.hover:SetPoint("TOPLEFT", panel, "TOPLEFT", 28, y); row.hover:SetSize(PANEL_W - 210, ROW_H - 4)
    row.hover:SetScript("OnEnter", function(self)
        local a = AL.List()[i]
        if not a then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(a.name, TITLE[1], TITLE[2], TITLE[3])
        GameTooltip:AddLine(AL.Explain(a, time()), 1, 1, 1, true)
        if a.note then GameTooltip:AddLine("Note : " .. a.note, TEXT.neutral[1], TEXT.neutral[2], TEXT.neutral[3], true) end
        GameTooltip:AddLine(AL.Display(a.text), TEXT.muted[1], TEXT.muted[2], TEXT.muted[3], true)
        GameTooltip:Show()
    end)
    row.hover:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row.edit = button("Modifier", 74, "TOPRIGHT", panel, "TOPRIGHT", -88, y)
    row.delete = button("Supprimer", 84, "TOPRIGHT", panel, "TOPRIGHT", 0, y)
    row.check:SetScript("OnClick", function(self)
        AL.SetEnabled(i, self:GetChecked() and true or false)
        refreshList()
    end)
    row.edit:SetScript("OnClick", function()
        local a = AL.List()[i]
        if not a then return end
        editing = i
        nameBox:SetText(a.name); condBox:SetText(AL.Display(a.text, true))
        addBtn:SetText("Enregistrer"); cancelBtn:Show()
        refreshLive()
    end)
    row.delete:SetScript("OnClick", function()
        if not AL.Remove(i) then return end
        if editing == i then clearFields() elseif editing and editing > i then editing = editing - 1 end
        refreshList()
    end)
    rows[i] = row
end

function refreshList()
    local alerts, now = AL.List(), time()
    listFS:SetText(#alerts == 0 and "Aucune Alerte" or "Alertes")
    for i, row in ipairs(rows) do
        local a = alerts[i]
        for _, part in pairs(row) do if a then part:Show() else part:Hide() end end
        if a then
            row.check:SetChecked(a.enabled)
            row.title:SetText(string.format("%d. %s — %s", i, a.name, a.enabled and GM.AlertStateText(AL.State(a, now))
                or hex(TEXT.muted) .. "désactivée|r"))
            row.text:SetText(hex(TEXT.muted) .. AL.Explain(a, now) .. "|r")
            -- the formula field edits a Formule libre only
            row.edit:SetEnabled((a.type or "formula") == "formula")
        end
    end
    moreFS:SetText(#alerts > ROWS and string.format("… et %d autres : /vim alertes", #alerts - ROWS) or "")
end

-- the tab's list again, after an Alerte changed elsewhere (command, notification)
function GM.RefreshAlerts()
    if panel:IsShown() then refreshList() end
end

-- item names the game loads later ("objet <id>" until then): the list drawn again, at most once per second
local namesFrame, namesPending = CreateFrame("Frame"), false
namesFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
namesFrame:SetScript("OnEvent", function()
    if namesPending or not panel:IsShown() then return end
    namesPending = true
    C_Timer.After(1, function() namesPending = false; GM.RefreshAlerts() end)
end)

condBox:SetScript("OnTextChanged", refreshLive)
condBox:SetScript("OnEnterPressed", function() addBtn:Click() end)
addBtn:SetScript("OnClick", function()
    local ok, err
    if editing then ok, err = AL.Update(editing, nameBox:GetText(), condBox:GetText())
    else ok, err = AL.Add(nameBox:GetText(), condBox:GetText()) end
    if not ok then return liveFS:SetText(hex(TEXT.bad) .. err .. "|r") end
    clearFields()
    refreshList()
end)
cancelBtn:SetScript("OnClick", clearFields)
exampleBtn:SetScript("OnClick", function()
    nameBox:SetText(EXAMPLE_NAME); condBox:SetText(AL.Display(EXAMPLE, true))
    refreshLive()
end)

-- a shift-click on an item goes into the Condition field while it has the focus (as AceGUI edit boxes do)
local function insertLink(link)
    if type(link) == "string" and condBox:HasFocus() then
        condBox:Insert(link)
        refreshLive()
    end
end
if ChatFrameUtil and ChatFrameUtil.InsertLink then
    hooksecurefunc(ChatFrameUtil, "InsertLink", insertLink)
elseif ChatEdit_InsertLink then
    hooksecurefunc("ChatEdit_InsertLink", insertLink)
end

-- shows tab `which` ("trend" or "alerts") of the window
function GM.ShowTab(which)
    tab = which or tab
    local alerts = tab == "alerts"
    for _, part in ipairs({ nameFS, verdictFS, hintFS, graph }) do if alerts then part:Hide() else part:Show() end end
    if alerts then
        panel:Show()
        title:SetText("VepIndustries Market - alertes")
        f:SetSize(PANEL_W, PANEL_H)
        refreshLive(); refreshList()
    else
        panel:Hide()
        title:SetText("VepIndustries Market - tendance")
        if current then GM.ShowItem(current, true) else fit() end
    end
end
tabTrend:SetScript("OnClick", function() GM.ShowTab("trend") end)
tabAlerts:SetScript("OnClick", function() GM.ShowTab("alerts") end)

-- the tab's parts, for the tests
GM.AlertsPanel = { name = nameBox, condition = condBox, live = liveFS, add = addBtn, cancel = cancelBtn,
    example = exampleBtn, rows = rows, more = moreFS, tab = tabAlerts, insertLink = insertLink }

---------------------------------------------------------------- restore + slash
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function()
    local ui = VepIndustriesMarketDB and VepIndustriesMarketDB.ui
    if ui and ui[1] then
        f:ClearAllPoints(); f:SetPoint(ui[1], UIParent, ui[2], ui[3], ui[4])
    end
    if ui and ui.shown then f:Show() end
end)

local function status()
    local s = M.Status()
    if not s then
        GM.Say("Aucun Scan complet enregistré : ouvre l'hôtel des ventes (Auctionator en mode replicate).")
        return
    end
    GM.Say(string.format("Dernier Scan complet : %s (%s), %d objets, %d Ko de données.", date("%d/%m %H:%M", s.time),
        tostring(s.faction), s.items, math.floor(s.bytes / 1024 + 0.5)))
end

SLASH_VEPINDUSTRIESMARKET1 = "/vim"
SlashCmdList.VEPINDUSTRIESMARKET = function(arg)
    local cmd, rest = (arg or ""):match("^(%S*)%s*(.-)$")
    cmd = cmd:lower()
    if cmd == "" or cmd == "trend" or cmd == "t" then
        GM.ToggleWindow()
    elseif cmd == "item" then
        local id = tonumber(rest:match("item:(%d+)") or rest)
        if id then
            pinned, tab = id, "trend"; GM.ToggleWindow(true); GM.ShowItem(id, true)
        else GM.Say("/vim item <lien>") end
    elseif cmd == "unpin" then
        pinned = nil; GM.Say("fenêtre de nouveau liée au survol.")
    elseif cmd == "tooltip" then
        VepIndustriesMarketDB.tooltip = VepIndustriesMarketDB.tooltip == false
        GM.Say("ligne d'infobulle " ..
        (VepIndustriesMarketDB.tooltip and "activée" or "désactivée"))
    elseif cmd == "status" then
        status()
    elseif cmd == "relire" then
        GM.Reread()
    elseif cmd == "echange" then
        GM.Exchange.Send(rest ~= "" and rest or nil)
    elseif cmd == "alerte" then
        alertCommand(rest)
    elseif cmd == "alertes" then
        listAlerts()
    else
        GM.Say("/vim (fenêtre) | /vim item <lien> | /vim unpin | /vim tooltip | /vim status | /vim relire"
            .. " | /vim echange [Prénom-Nom] | " .. ALERT_USAGE)
    end
end
