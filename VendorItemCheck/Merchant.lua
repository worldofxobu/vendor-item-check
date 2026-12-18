local _, VIC = ...

local MAX_AGE = 30 * 24 * 60 * 60

local function Call(api, ...)
    if type(api) ~= "function" then return nil end
    local ok, a, b, c, d, e, f, g, h = pcall(api, ...)
    if ok then return a, b, c, d, e, f, g, h end
end

local function ReadUnitString(api, unit)
    local value = Call(api, unit)
    if issecretvalue and issecretvalue(value) then return nil end
    if type(value) == "string" then return value end
end

local function Number(value, minimum)
    return type(value) == "number" and value == value and value < math.huge and value >= minimum
end

local function Integer(value, minimum)
    return Number(value, minimum) and value % 1 == 0
end

local function ValidLocation(mapID, x, y)
    return Integer(mapID, 1) and Number(x, 0) and Number(y, 0) and x > 0 and y > 0 and x <= 100 and y <= 100
end

local function LocationTime(record)
    local location = record and record.location
    if type(location) ~= "table" or not ValidLocation(location.mapId, location.x, location.y) then return nil end
    local seenAt = location.observedAt or record.observedAt
    if Integer(seenAt, 1) then return seenAt end
end

function VIC:ObservationNow()
    local now = Call(GetServerTime)
    if not Number(now, 1) then now = Call(time) end
    if Number(now, 1) then return math.floor(now) end
end

function VIC:IsObservationFresh(record, now)
    return type(record) == "table" and Number(record.observedAt, 1) and now and
        record.observedAt >= now - MAX_AGE and record.observedAt <= now
end

function VIC:InitializeObservations()
    if self.client ~= "forever" then return end
    local stored = VendorItemCheckDB.observations
    if stored == nil then
        local digits = {}
        for i = 1, 32 do digits[i] = string.format("%x", math.random(0, 15)) end
        stored = { schema = 1, reporterId = "vic-" .. table.concat(digits), characters = {} }
        VendorItemCheckDB.observations = stored
    end
    -- Preserve unsupported saved schemas instead of overwriting their contents.
    if type(stored) ~= "table" or stored.schema ~= 1 or type(stored.characters) ~= "table" or
        type(stored.reporterId) ~= "string" or #stored.reporterId ~= 36 or
        not string.match(stored.reporterId, "^vic%-%x+$") then return end
    self.observations = stored
    self:RebuildPersonalIndex()
end

function VIC:RebuildPersonalIndex()
    self.personalIndex = {}
    if not self.observations then return end
    for character, data in pairs(self.observations.characters) do
        if type(data) == "table" and type(data.offers) == "table" then
            for _, record in pairs(data.offers) do
                if type(record) == "table" and Integer(record.observedAt, 1) and
                    Integer(record.itemId, 1) and Integer(record.vendorId, 1) then
                    local index = self.personalIndex
                    index[record.itemId] = index[record.itemId] or {}
                    index[record.itemId][record.vendorId] = index[record.itemId][record.vendorId] or {}
                    index[record.itemId][record.vendorId][character] = record
                end
            end
        end
    end
end

local function MerchantIdentity()
    local guid = ReadUnitString(UnitGUID, "npc")
    if not guid then return nil end
    local kind, id = string.match(guid, "^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    if kind == "Creature" or kind == "Vehicle" then return guid, tonumber(id) end
end

local function ItemInfo(index)
    local modern = C_MerchantFrame and Call(C_MerchantFrame.GetItemInfo, index)
    if type(modern) == "table" then
        return modern.name, modern.price, modern.stackCount, modern.numAvailable,
            modern.isPurchasable, modern.hasExtendedCost
    end
    local name, _, price, quantity, stock, purchasable, _, extended = Call(GetMerchantItemInfo, index)
    return name, price, quantity, stock, purchasable, extended
end

local function CostInfo(index, extended)
    local costs = {}
    if not extended then return costs, extended == false end
    local count = Call(GetMerchantItemCostInfo, index)
    if not Number(count, 1) then return costs, false end
    local complete = true
    for slot = 1, math.min(count, 20) do
        local icon, quantity, link, name = Call(GetMerchantItemCostItem, index, slot)
        local itemID = type(link) == "string" and tonumber(string.match(link, "item:(%d+)"))
        local currencyID = type(link) == "string" and tonumber(string.match(link, "currency:(%d+)"))
        if Integer(quantity, 1) and (itemID or currencyID or type(name) == "string" and name ~= "") then
            costs[#costs + 1] = { itemId = itemID, currencyId = currencyID, quantity = quantity,
                name = type(name) == "string" and name or nil,
                icon = (type(icon) == "string" or type(icon) == "number") and icon or nil }
        else
            complete = false
        end
    end
    return costs, complete and count <= 20
end

function VIC:ScanMerchant()
    if self.client ~= "forever" or not self.observations or
        not self.settings.recordMerchants or not self.merchantGUID then return end
    local guid, vendorId = MerchantIdentity()
    if guid ~= self.merchantGUID then return end
    local character = ReadUnitString(UnitGUID, "player")
    local now = self:ObservationNow()
    local count = Call(GetMerchantNumItems)
    if not character or not now or not Number(count, 0) then return end
    local version, build, _, interface = Call(GetBuildInfo)
    if type(version) ~= "string" or not string.match(version, "^1%.60%.") or
        type(build) ~= "string" or not tonumber(interface) then return end
    local zone, x, y = Call(self.GetPlayerLocation, self)
    local mapID = C_Map and Call(C_Map.GetBestMapForUnit, "player")
    local location = ValidLocation(mapID, x, y) and
        { mapId = mapID, x = x, y = y, approximate = true, zone = zone, observedAt = now } or nil
    local testBuild = Call(IsTestBuild)
    local channel = testBuild == true and "test" or (testBuild == false and "live" or "unknown")
    local missing = false
    for index = 1, math.min(count, 1000) do
        local link = Call(GetMerchantItemLink, index)
        local itemId = type(link) == "string" and tonumber(string.match(link, "item:(%d+)"))
        local name, price, quantity, stock, purchasable, extended = ItemInfo(index)
        if itemId and type(name) == "string" and Integer(price, 0) and Integer(quantity, 1) then
            local costs, costsComplete = CostInfo(index, extended)
            local record = {
                vendorId = vendorId, itemId = itemId, vendorName = ReadUnitString(UnitName, "npc"),
                observedAt = now, build = version .. "." .. build, interface = tonumber(interface),
                channel = channel, playerFaction = Call(UnitFactionGroup, "player"),
                priceCopper = price, quantity = quantity, stock = stock,
                canPurchase = purchasable, hasExtendedCost = extended,
                costs = costs, costsComplete = costsComplete,
                discount = Call(GetMerchantPriceDiscount, "npc"),
            }
            local characters = self.observations.characters
            if type(characters[character]) ~= "table" or type(characters[character].offers) ~= "table" then
                characters[character] = { offers = {} }
            end
            local offers = characters[character].offers
            local key = vendorId .. ":" .. itemId
            record.location = location
            if not record.location and type(offers[key]) == "table" then
                local previous = offers[key]
                local seenAt = LocationTime(previous)
                if seenAt and seenAt <= now then
                    local old = previous.location
                    record.location = { mapId = old.mapId, x = old.x, y = old.y, approximate = old.approximate,
                        zone = old.zone, observedAt = seenAt }
                end
            end
            offers[key] = record
            self.personalIndex = self.personalIndex or {}
            self.personalIndex[itemId] = self.personalIndex[itemId] or {}
            self.personalIndex[itemId][vendorId] = self.personalIndex[itemId][vendorId] or {}
            self.personalIndex[itemId][vendorId][character] = record
        else
            missing = true
        end
    end
    if self.RefreshBrowser then self:RefreshBrowser(true) end
    self.merchantHasPending = missing
    if missing then self:ScheduleMerchantRetry() end
end

function VIC:ScheduleMerchantRetry()
    if self.merchantRetryPending or (self.merchantRetries or 0) >= 3 then return end
    self.merchantRetryPending = true
    self.merchantRetries = (self.merchantRetries or 0) + 1
    local generation = self.merchantGeneration
    local function Retry()
        if generation ~= VIC.merchantGeneration then return end
        VIC.merchantRetryPending = false
        VIC:ScanMerchant()
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(0.2, Retry)
    else
        local elapsed = 0
        self.merchantFrame:SetScript("OnUpdate", function(frame, delta)
            elapsed = elapsed + delta
            if elapsed >= 0.2 then
                frame:SetScript("OnUpdate", nil)
                Retry()
            end
        end)
    end
end

function VIC:MerchantInitialize()
    if self.client ~= "forever" then return end
    self:InitializeObservations()
    local frame = CreateFrame("Frame")
    self.merchantFrame = frame
    self.merchantGeneration = 0
    for _, event in ipairs({ "MERCHANT_SHOW", "MERCHANT_UPDATE", "MERCHANT_CLOSED", "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT", "PLAYER_LOGIN" }) do
        pcall(frame.RegisterEvent, frame, event)
    end
    frame:SetScript("OnEvent", function(_, event)
        if event == "MERCHANT_SHOW" or event == "MERCHANT_CLOSED" then
            VIC.merchantGeneration = VIC.merchantGeneration + 1
            VIC.merchantRetries = 0
            VIC.merchantRetryPending = false
            VIC.merchantHasPending = false
            frame:SetScript("OnUpdate", nil)
            VIC.merchantGUID = event == "MERCHANT_SHOW" and MerchantIdentity() or nil
            if event == "MERCHANT_SHOW" then VIC:RebuildPersonalIndex() end
        elseif event == "PLAYER_LOGIN" then
            VIC:RebuildPersonalIndex()
        elseif event == "GET_ITEM_INFO_RECEIVED" or event == "ITEM_DATA_LOAD_RESULT" then
            if not VIC.merchantHasPending or VIC.merchantRetryPending then return end
        end
        VIC:ScanMerchant()
    end)
end

local function ObservedCopper(record)
    if record.hasExtendedCost == false and Integer(record.quantity, 1) and Integer(record.priceCopper, 0) then
        return record.priceCopper
    end
end

local function HasUsablePrice(record)
    if ObservedCopper(record) ~= nil then return true end
    if record.hasExtendedCost ~= true or not Integer(record.priceCopper, 0) or not Integer(record.quantity, 1) or
        record.costsComplete ~= true or type(record.costs) ~= "table" or #record.costs == 0 then return false end
    for _, cost in ipairs(record.costs) do
        if type(cost) ~= "table" or not Integer(cost.quantity, 1) or
            not (Integer(cost.itemId, 1) or Integer(cost.currencyId, 1) or type(cost.name) == "string" and cost.name ~= "") then
            return false
        end
    end
    return true
end

function VIC:FormatOfferPrice(copper, quantity, formatMoney)
    if copper == nil then return nil end
    local function Money(amount)
        return formatMoney(self, amount) or "0c"
    end
    if not quantity then return Money(copper) end
    if copper % quantity == 0 then return Money(copper / quantity) .. " each" end
    return Money(copper) .. " / " .. quantity
end

-- Extended costs are totals for one merchant purchase, never per-item coin prices.
function VIC:FormatAlternateCost(vendor, formatMoney, compact)
    if not vendor.alternateCost then return nil end
    local parts, costCount = {}, 0
    if Integer(vendor.observedCopper, 1) then
        parts[#parts + 1] = (formatMoney or self.FormatMoney)(self, vendor.observedCopper)
    end
    for _, cost in ipairs(vendor.costs or {}) do
        if Integer(cost.quantity, 1) then
            local name, icon = cost.name, cost.icon
            if cost.itemId then
                name = Call(C_Item and C_Item.GetItemInfo or GetItemInfo, cost.itemId) or name
                icon = Call(C_Item and C_Item.GetItemIconByID or GetItemIcon, cost.itemId) or icon
                name = name or ("Item #" .. cost.itemId)
            elseif cost.currencyId then
                local currency = C_CurrencyInfo and Call(C_CurrencyInfo.GetCurrencyInfo, cost.currencyId)
                if type(currency) == "table" then
                    name, icon = currency.name or name, currency.iconFileID or icon
                elseif GetCurrencyInfo then
                    local legacyName, _, legacyIcon = Call(GetCurrencyInfo, cost.currencyId)
                    name, icon = legacyName or name, legacyIcon or icon
                end
                name = name or ("Currency #" .. cost.currencyId)
            end
            if name then
                costCount = costCount + 1
                if compact and (type(icon) == "string" or type(icon) == "number") then
                    parts[#parts + 1] = cost.quantity .. " |T" .. icon .. ":10:10|t"
                else
                    parts[#parts + 1] = cost.quantity .. " " .. name
                end
            end
        end
    end
    if vendor.costsComplete ~= true or costCount == 0 then parts[#parts + 1] = "Unknown cost" end
    local text = table.concat(parts, " + ")
    if Integer(vendor.quantity, 2) then text = text .. " / " .. vendor.quantity end
    return text
end

function VIC:MergePersonalVendors(itemID, info, hiddenVendors)
    local entries = self.personalIndex and self.personalIndex[itemID]
    local now = self:ObservationNow()
    local character = ReadUnitString(UnitGUID, "player")
    local byID = {}
    for i, vendor in ipairs(info.vendors) do byID[vendor.id] = i end
    for vendorId, characters in pairs(entries or {}) do
        local current = character and characters[character]
        if not self:IsObservationFresh(current, now) then current = nil end
        local ownPrice = current and HasUsablePrice(current) and current or nil
        local costType = current and current.hasExtendedCost
        local latest, newestFresh, sharedPrice, location, locationAt
        for owner, record in pairs(characters) do
            if not now or record.observedAt <= now then
                if not latest or record.observedAt > latest.observedAt then latest = record end
                local seenAt = LocationTime(record)
                if seenAt and (not now or seenAt <= now) and (not locationAt or seenAt > locationAt) then
                    location, locationAt = record.location, seenAt
                end
            end
            if self:IsObservationFresh(record, now) then
                if not newestFresh or record.observedAt > newestFresh.observedAt then newestFresh = record end
                if not ownPrice and owner ~= character and (not sharedPrice or record.observedAt > sharedPrice.observedAt) and
                    (type(costType) ~= "boolean" or costType == record.hasExtendedCost) and HasUsablePrice(record) then
                    sharedPrice = record
                end
            end
        end
        if latest and not (hiddenVendors and hiddenVendors[vendorId]) then
            local position = byID[vendorId] or #info.vendors + 1
            local vendor = info.vendors[position] or { id = vendorId, zone = "Location unknown", x = 0, y = 0, faction = "?" }
            info.vendors[position] = vendor
            vendor.name = latest.vendorName or vendor.name or ("Vendor " .. vendorId)
            vendor.personal, vendor.source = true, "personal"
            local quote = ownPrice or sharedPrice or current or newestFresh
            local stockRecord = current or quote
            vendor.observedAt = (stockRecord or latest).observedAt
            vendor.stock = stockRecord and stockRecord.stock
            vendor.accessObserved = current ~= nil and current.canPurchase == true

            -- Inventory timestamps do not determine which coordinates are still usable.
            local expires = locationAt and locationAt + MAX_AGE
            local hasLocation = ValidLocation(vendor.mapID, vendor.x, vendor.y)
            if expires and (expires >= (vendor.locationExpires or 0) or now and now <= expires and not hasLocation) then
                vendor.locationExpires = expires
                vendor.locationExpired = not now or now > expires
                if not vendor.locationExpired then
                    vendor.zone = location.zone or (vendor.mapID == location.mapId and vendor.zone) or "Location unknown"
                    vendor.mapID, vendor.x, vendor.y = location.mapId, location.x, location.y
                    vendor.approximate = true
                end
            end

            if quote then
                local discount = quote == current and quote.discount
                if Number(discount, 0.000001) and discount <= 1 then vendor.discount = discount end
                vendor.quantity = quote.quantity
                vendor.copper = ObservedCopper(quote)
                vendor.sharedQuote = quote ~= current
                vendor.quoteText = self:FormatOfferPrice(vendor.copper, quote.quantity, self.FormatMoney)
                vendor.alternateCost = quote.hasExtendedCost == true
                vendor.observedCopper, vendor.costs, vendor.costsComplete = quote.priceCopper, quote.costs, quote.costsComplete
            end
        end
    end
    table.sort(info.vendors, function(a, b) return a.id < b.id end)
    info.totalCount = #info.vendors
    if info.totalCount > 0 then info.enemyOnly = false end
    local quotes = 0
    for _, vendor in ipairs(info.vendors) do
        if vendor.quoteText and not vendor.sharedQuote and vendor.accessObserved and vendor.stock ~= 0 then
            quotes = quotes + 1
            info.observedPriceText = vendor.quoteText
        end
    end
    if quotes ~= 1 then info.observedPriceText = nil end
    return info
end

function VIC:CountPersonalItems()
    local items, vendors = {}, {}
    local offers, eligible, latest = 0, 0, nil
    local now = self:ObservationNow()
    for itemID, entries in pairs(self.personalIndex or {}) do
        for vendorID, characters in pairs(entries) do
            for _, record in pairs(characters) do
                if not now or record.observedAt <= now then
                    items[itemID], vendors[vendorID] = true, true
                    offers = offers + 1
                    latest = math.max(latest or 0, record.observedAt)
                    if self:IsObservationFresh(record, now) then eligible = eligible + 1 end
                end
            end
        end
    end
    local itemCount, vendorCount = 0, 0
    for _ in pairs(items) do itemCount = itemCount + 1 end
    for _ in pairs(vendors) do vendorCount = vendorCount + 1 end
    return itemCount, vendorCount, offers, latest, eligible
end
