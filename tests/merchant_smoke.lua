-- Synthetic merchant events, using the same UI harness as the existing smoke tests.
dofile("tests/smoke.lua")
assert(VendorItemCheck.observations == nil, "Classic must not initialize recording")

local now = 1793847600
local character = "Player-1-PRIVATECHARACTER"
local merchant = "Creature-0-1-2-3-100001-0000000001"
local delayed = {}
local alt = false
function time() return now end
date = os.date
function GetBuildInfo() return "1.60.1", "70790", "", 16001 end
function UnitGUID(unit) return unit == "player" and character or merchant end
function UnitName(unit) return unit == "npc" and "Observed Vendor" or "PRIVATE NAME" end
function IsTestBuild() return false end
function IsAltKeyDown() return alt end
function GetMerchantPriceDiscount() return 0.95 end
C_Timer = { After = function(_, callback) delayed[#delayed + 1] = callback end }

local slots = { { itemId = 100002, price = 20, quantity = 5, stock = -1, purchasable = true, extended = false } }
function GetMerchantNumItems() return #slots end
function GetMerchantItemLink(index)
    local slot = slots[index]
    if slot and not slot.pending then return "item:" .. slot.itemId end
end
function GetMerchantItemInfo(index)
    local slot = slots[index]
    return "Item", nil, slot.price, slot.quantity, slot.stock, slot.purchasable, true, slot.extended
end
C_MerchantFrame = { GetItemInfo = function(index)
    local slot = slots[index]
    return { name = "Item", price = slot.price, stackCount = slot.quantity, numAvailable = slot.stock,
        isPurchasable = slot.purchasable, hasExtendedCost = slot.extended }
end }

local VIC = {}
for _, file in ipairs({ "Data", "DataForever", "Core", "Merchant", "Export", "Tooltip", "Options" }) do
    assert(loadfile("VendorItemCheck/" .. file .. ".lua"))("VendorItemCheck", VIC)
end
VendorItemCheckDB = { enabled = true, modifierKey = "ALT", customSetting = "preserve" }
VIC:SelectDataset()
VIC:InitializeDB()
VIC:MerchantInitialize()
VIC:TooltipInitialize()
VIC:OptionsInitialize()
local function Event(event)
    VIC.merchantFrame.scripts.OnEvent(VIC.merchantFrame, event)
end
Event("MERCHANT_SHOW")
local info = VIC:GetItemVendors(100002)
assert(info.totalCount == 1 and info.vendors[1].personal)
assert(info.vendors[1].quoteText:find("4c") and info.vendors[1].accessObserved)
assert(VIC.settings.customSetting == "preserve" and VIC.settings.recordMerchants)
assert(VIC.observations.schema == 1 and VIC.observations.reporterId:match("^vic%-%x+$"))
assert(VIC.Datasets.forever.items[100002] == nil, "Personal records must not mutate bundled data")
local tip = CreateFrame("GameTooltip", "PersonalTestTooltip")
tip:SetHyperlink("item:100002")
assert(tip.lines[2].left:find("4 |T", 1, true) and tip.lines[2].left:find("UI-CopperIcon", 1, true))
alt = true
tip:SetHyperlink("item:100002")
local observed, access, quote = false, false, false
for _, line in ipairs(tip.lines) do
    local text = (line.left or "") .. (line.right or "")
    observed = observed or text:find("Observed 2026", 1, true)
    access = access or text:find("Observed access", 1, true)
    quote = quote or text:find("4 |T", 1, true) and text:find("UI-CopperIcon", 1, true)
    assert(not text:find("Everloot", 1, true), "Personal facts must not be attributed to Everloot")
end
assert(not observed and not access and quote)

-- A newer bundled offer and a mapless merchant update can each contribute independent evidence.
local originalItems, originalVendors = VIC.Items, VIC.Vendors
local mapAPI = C_Map
local recordKey = "100001:100002"
VIC.observations.characters[character].offers[recordKey].location = nil
VIC.Items = { [100002] = { v = { 100001 }, offers = { [100001] = {
    reporters = 3, expires = now + 100, lastSeenEpoch = now + 1, observedCopper = 999,
} } } }
VIC.Vendors = { [100001] = { "Bundled Vendor", "Bundled Zone", "?", 30, 40, mapID = 7, approximate = true,
    locationExpires = now + 100 } }
now = now + 2
info = VIC:GetItemVendors(100002)
local merged = info.vendors[1]
assert(info.totalCount == 1 and merged.copper == 20 and merged.quantity == 5 and merged.accessObserved,
    "A newer bundled inventory record must preserve the merchant price")
assert(merged.mapID == 7 and merged.x == 30 and merged.y == 40 and merged.zone == "Bundled Zone")
assert(VIC:GetItemVendors(100002, { source = "bundled" }).vendors[1].copper == nil)
assert(VIC:GetItemVendors(100002, { source = "personal" }).vendors[1].mapID == nil)
C_Map = nil
Event("MERCHANT_UPDATE")
merged = VIC:GetItemVendors(100002).vendors[1]
assert(merged.copper == 20 and merged.mapID == 7 and merged.x == 30 and not merged.locationExpired,
    "A newer mapless scan must preserve fresh bundled coordinates")
assert(VIC.Vendors[100001][1] == "Bundled Vendor" and VIC.Vendors[100001][4] == 30)
VIC.Items, VIC.Vendors = originalItems, originalVendors

-- Older saves dated locations by the offer. A mapless revisit carries that date forward.
C_Map = mapAPI
Event("MERCHANT_UPDATE")
local capturedAt = now
local firstLocation = VIC.observations.characters[character].offers[recordKey].location
firstLocation.observedAt = nil
now = now + 3
local revisitAt = now
C_Map = nil
slots[1].price = 25
Event("MERCHANT_UPDATE")
VIC:RebuildPersonalIndex()
local retained = VIC:GetItemVendors(100002).vendors[1]
assert(retained.copper == 25 and retained.mapID == firstLocation.mapId and retained.x == firstLocation.x)
assert(retained.locationExpires == capturedAt + 30 * 86400)
assert(not assert(VIC:BuildContribution()):find('"location"', 1, true), "Exports cannot redate carried coordinates")
now = capturedAt + 30 * 86400 + 1
retained = VIC:GetItemVendors(100002).vendors[1]
assert(retained.locationExpired and retained.mapID == nil and retained.copper == 25)
now, C_Map = revisitAt, mapAPI

-- Legacy API fallback and exact batch quotes, including zero-price offers.
C_MerchantFrame = nil
slots[1].price, slots[1].quantity = 3, 2
now = now + 1
Event("MERCHANT_UPDATE")
assert(VIC:GetItemVendors(100002).vendors[1].quoteText:find(" / 2", 1, true))
slots[1].price = 0
Event("MERCHANT_UPDATE")
assert(VIC:GetItemVendors(100002).observedPriceText == "0c each")

-- Alternate costs are captured without inventing a pure-gold price.
slots[1].extended = true
function GetMerchantItemCostInfo() return 1 end
function GetMerchantItemCostItem() return nil, 2, "item:999" end
Event("MERCHANT_UPDATE")
info = VIC:GetItemVendors(100002)
assert(info.observedPriceText == nil and info.vendors[1].alternateCost)
local saved = VIC.observations.characters[character].offers["100001:100002"]
assert(saved.costsComplete and saved.costs[1].itemId == 999)
assert(VIC:FormatAlternateCost(info.vendors[1]):find("2 Item #999", 1, true))
-- Item tokens, currency IDs, and legacy named-only currencies can coexist with coins.
function GetMerchantItemCostInfo() return 3 end
function GetMerchantItemCostItem(_, index)
    if index == 1 then return 134400, 2, "item:999" end
    if index == 2 then return 134401, 40, "currency:1901" end
    return 134402, 100, nil, "Honor"
end
C_CurrencyInfo = { GetCurrencyInfo = function() return { name = "Test Currency", iconFileID = 134401 } end }
Event("MERCHANT_UPDATE")
info = VIC:GetItemVendors(100002)
local costText = VIC:FormatAlternateCost(info.vendors[1])
assert(costText:find("2 Item #999", 1, true) and costText:find("40 Test Currency", 1, true))
assert(costText:find("100 Honor", 1, true) and costText:find(" / 2", 1, true))
assert(info.vendors[1].costsComplete and not info.vendors[1].copper)
local namedExport = assert(VIC:BuildContribution())
assert(namedExport:find('"currencyId":1901', 1, true) and namedExport:find('"costsComplete":false', 1, true))
assert(not namedExport:find('"Honor"', 1, true), "Named-only currencies must not invent export IDs")
function GetMerchantItemCostInfo() return 4 end
function GetMerchantItemCostItem(_, index)
    if index == 1 then return nil, 2, "item:999" end
end
Event("MERCHANT_UPDATE")
info = VIC:GetItemVendors(100002)
assert(not info.vendors[1].costsComplete and VIC:FormatAlternateCost(info.vendors[1]):find("Unknown cost", 1, true))
C_CurrencyInfo = nil

slots[1].extended = false

-- Missing slots never delete previously observed inventory. Delayed links are retried.
slots[2] = { itemId = 100004, price = 5, quantity = 1, stock = 0, purchasable = false, extended = false, pending = true }
Event("MERCHANT_UPDATE")
assert(VIC:GetItemVendors(100004) == nil and #delayed > 0)
slots[2].pending = false
table.remove(delayed, 1)()
assert(VIC:GetItemVendors(100004).vendors[1].stock == 0)
assert(VIC:GetItemVendors(100004).vendors[1].copper == 5)
assert(not VIC:GetItemVendors(100004).vendors[1].accessObserved and not VIC:GetItemVendors(100004).observedPriceText,
    "A recorded price must not establish access or advertise a purchasable offer")
slots = { slots[1] }
Event("MERCHANT_UPDATE")
assert(VIC:GetItemVendors(100004), "Filtered/absent slots cannot prove removal")

-- A retry cannot write a different merchant or run after the window closes.
slots[1].pending = true
Event("MERCHANT_UPDATE")
Event("MERCHANT_CLOSED")
merchant = "Creature-0-1-2-3-100005-0000000002"
slots[1].pending = false
for _, callback in ipairs(delayed) do callback() end
assert(VIC:GetItemVendors(100002).totalCount == 1)
delayed = {}
Event("MERCHANT_SHOW")
assert(VIC:GetItemVendors(100002).totalCount == 2)

-- Recorded prices are shared; observed access stays with the observing character.
character = "Player-1-OTHERPRIVATECHARACTER"
info = VIC:GetItemVendors(100002)
assert(info.observedPriceText == nil and not info.vendors[1].accessObserved)
assert(info.vendors[1].personal and info.vendors[1].quoteText and info.vendors[1].sharedQuote)

-- Shared quotes preserve zero and batch prices, but never turn alternate costs into gold.
local savedIndex = VIC.personalIndex
local sharedRecord = { observedAt = now, vendorName = "Shared vendor", quantity = 2,
    priceCopper = 0, hasExtendedCost = false, canPurchase = true, stock = -1, discount = 0.9 }
VIC.personalIndex = { [100008] = { [100009] = { ["another-character"] = sharedRecord } } }
local shared = VIC:GetItemVendors(100008)
assert(shared.vendors[1].copper == 0 and shared.vendors[1].sharedQuote)
assert(not shared.vendors[1].accessObserved and not shared.vendors[1].discount)
sharedRecord.priceCopper = 3
shared = VIC:GetItemVendors(100008)
assert(shared.vendors[1].quoteText:find(" / 2", 1, true))
for _, expanded in ipairs({ false, true }) do
    tip.lines = {}
    VIC:AddVendorSection(tip, 100008, shared, expanded)
    local showsBatch = false
    for _, line in ipairs(tip.lines) do
        local text = (line.left or "") .. (line.right or "")
        showsBatch = showsBatch or text:find(" / 2", 1, true)
        assert(not text:find("(observed)", 1, true), "The amount should appear without a provenance suffix")
    end
    assert(showsBatch, "Shared batch prices must render in collapsed and expanded tooltips")
end
sharedRecord.hasExtendedCost = true
shared = VIC:GetItemVendors(100008)
assert(shared.vendors[1].alternateCost and not shared.vendors[1].copper)

local currentRecord = { observedAt = now, vendorName = "Shared vendor", quantity = 1,
    priceCopper = 99, stock = 2, canPurchase = true, discount = 0.8 }
local records = VIC.personalIndex[100008][100009]
records[character] = currentRecord
records["another-character"] = { observedAt = now - 10, hasExtendedCost = false, priceCopper = 35,
    quantity = 5, stock = 8, canPurchase = true, discount = 0.9 }
records["older-character"] = { observedAt = now - 20, hasExtendedCost = false, priceCopper = 50, quantity = 2 }
records["expired-character"] = { observedAt = now - 31 * 86400, hasExtendedCost = false, priceCopper = 1, quantity = 1 }
records["incomplete-character"] = { observedAt = now - 5, hasExtendedCost = false, priceCopper = 60 }
shared = VIC:GetItemVendors(100008)
local fallback = shared.vendors[1]
assert(fallback.copper == 35 and fallback.quantity == 5 and fallback.sharedQuote, "Use the latest usable price")
assert(fallback.accessObserved and fallback.stock == 2 and not fallback.discount and not shared.observedPriceText,
    "Current-character access and stock stay independent of the shared price")
currentRecord.canPurchase = false
assert(not VIC:GetItemVendors(100008).vendors[1].accessObserved, "Other characters cannot grant purchase access")
currentRecord.hasExtendedCost, currentRecord.priceCopper = false, 0
local own = VIC:GetItemVendors(100008).vendors[1]
assert(own.copper == 0 and not own.sharedQuote, "A usable price from the current character still wins")
currentRecord.hasExtendedCost = true
assert(VIC:GetItemVendors(100008).vendors[1].alternateCost and not VIC:GetItemVendors(100008).vendors[1].copper,
    "A shared coin price cannot stand in for known alternate costs")
records["another-character"].hasExtendedCost = true
records["another-character"].costs = { { currencyId = 8, quantity = 3 } }
records["another-character"].costsComplete = true
fallback = VIC:GetItemVendors(100008).vendors[1]
assert(fallback.alternateCost and fallback.sharedQuote and fallback.quantity == 5 and not fallback.accessObserved)
assert(VIC:FormatAlternateCost(fallback):find("3 Currency #8", 1, true))
records["another-character"].observedAt = now - 31 * 86400
fallback = VIC:GetItemVendors(100008).vendors[1]
assert(fallback.alternateCost and not fallback.sharedQuote and not fallback.copper, "Expired compatible prices stay hidden")
VIC.personalIndex = savedIndex

-- Recording off and addon off both stop collection; old observations remain readable.
SlashCmdList.VENDORITEMCHECK("recording off")
slots[1].itemId = 100006
Event("MERCHANT_UPDATE")
assert(VIC:GetItemVendors(100006) == nil and VIC:GetItemVendors(100002))
SlashCmdList.VENDORITEMCHECK("recording on")
assert(VIC:GetItemVendors(100006))
VIC.settings.enabled = false
slots[1].itemId = 100007
Event("MERCHANT_UPDATE")
assert(VIC:GetItemVendors(100007), "Tooltip settings do not stop merchant learning")
VIC.settings.enabled = true

-- Missing optional map/timer APIs: unknown location, event-driven retry fallback.
C_Map, C_Timer = nil, nil
slots[1].itemId = 100010
slots[1].pending = true
Event("MERCHANT_SHOW")
assert(VIC.merchantFrame.scripts.OnUpdate)
slots[1].pending = false
VIC.merchantFrame.scripts.OnUpdate(VIC.merchantFrame, 1)
assert(VIC:GetItemVendors(100010).vendors[1].x == 0)
slots[1].itemId = 100007
local items, vendors = VIC:CountPersonalItems()
assert(items > 0 and vendors == 2)
now = now + 31 * 86400
VIC:RebuildPersonalIndex()
local keptItems, keptVendors, _, _, eligible = VIC:CountPersonalItems()
assert(keptItems == items and keptVendors == vendors and eligible == 0)
local lastSeen = VIC:GetItemVendors(100002).vendors[1]
assert(lastSeen.name == "Observed Vendor" and not lastSeen.copper and not lastSeen.alternateCost and
    lastSeen.stock == nil and not lastSeen.accessObserved and not lastSeen.discount,
    "Old inventory stays listed without stale transaction details")
assert(not VIC:BuildContribution(), "Old purchases are not eligible for a new export")
Event("MERCHANT_SHOW")
assert(VIC:GetItemVendors(100007).vendors[1].copper ~= nil, "Revisiting refreshes the quote")
VendorItemCheckDB.observations = { schema = 999, characters = { future = true } }
local fresh = {}
assert(loadfile("VendorItemCheck/Core.lua"))("VendorItemCheck", fresh)
assert(loadfile("VendorItemCheck/Merchant.lua"))("VendorItemCheck", fresh)
fresh.client = "forever"
fresh:InitializeDB()
fresh:InitializeObservations()
assert(fresh.observations == nil and VendorItemCheckDB.observations.schema == 999)
print("=== ALL MERCHANT RECORDING SMOKE TESTS PASSED ===")
