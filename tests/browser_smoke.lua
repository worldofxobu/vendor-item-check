-- Synthetic browser and waypoint behavior; no in-game verification implied.
dofile("tests/smoke.lua")
local originalCreateFrame = CreateFrame
function CreateFrame(...)
    local frame = originalCreateFrame(...)
    function frame:EnableMouseWheel() end
    function frame:SetMinMaxValues(minimum, maximum) self.minimum = minimum; self.maximum = maximum end
    function frame:SetValueStep() end
    function frame:SetValue(value) self.value = value end
    function frame:SetScale(value) self.scale = value end
    function frame:ClearAllPoints() end
    function frame:CreateTexture()
        local texture = {}
        function texture:SetPoint() end
        function texture:SetSize() end
        function texture:SetTexture(path) self.path = path end
        function texture:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } end
        function texture:Show() self.visible = true end
        function texture:Hide() self.visible = false end
        return texture
    end
    function frame:SetEnabled(value) self.enabled = value end
    function frame:SetMovable() end
    function frame:EnableMouse(enabled) self.mouseEnabled = enabled end
    function frame:SetHitRectInsets(...) self.hitInsets = { ... } end
    function frame:GetFrameLevel() return self.frameLevel or 1 end
    function frame:SetFrameLevel(level) self.frameLevel = level end
    function frame:RegisterForDrag(button) self.dragButton = button end
    function frame:StartMoving() self.moving = true end
    function frame:StopMovingOrSizing() self.moving = false end
    return frame
end
local VIC = VendorItemCheck
for _, file in ipairs({ "Tracking", "Browser" }) do
    assert(loadfile("VendorItemCheck/" .. file .. ".lua"))("VendorItemCheck", VIC)
end
local now = 1800000000
function time() return now end
function UnitGUID() return "owner" end
VIC.client = "forever"
VIC.Items = { [10] = { v = { 1 }, offers = { [1] = {
    expires = now + 100, reporters = 3, lastSeenEpoch = now - 10, observedCopper = 23, priceContext = "unknown",
} } } }
VIC.Vendors = { [1] = { "Bundled Vendor", "Zone", "?", 50, 60,
    mapID = 7, nameExpires = now + 100, locationExpires = now + 100 } }
local record = { observedAt = now - 20, vendorName = "Personal Vendor", location = { mapId = 7, zone = "Zone", x = 51, y = 61 },
    quantity = 5, priceCopper = 20, canPurchase = true, hasExtendedCost = false, stock = 3 }
VIC.personalIndex = { [10] = { [1] = { owner = record } }, [20] = { [2] = { other = record } } }
local index = VIC:BuildBrowserIndex()
assert(index.items[10] and #index.items[10].vendors == 1, "Deduplicate overlapping offers")
assert(index.vendors[1].name == "Personal Vendor" and #index.vendors[1].items == 1)
assert(index.vendors[1].items[1].vendor.quoteText:find("4c"))
assert(index.vendors[2].items[1].vendor.quoteText and index.vendors[2].items[1].vendor.sharedQuote, "Other characters can see recorded prices")
assert(not index.vendors[2].items[1].vendor.accessObserved, "Shared prices do not grant access")
assert(VIC:BuildBrowserIndex({ source = "bundled" }).vendors[1].name == "Bundled Vendor")
assert(VIC:BuildBrowserIndex({ source = "bundled" }).items[20] == nil)
assert(VIC:BuildBrowserIndex({ source = "personal" }).vendors[1].name == "Personal Vendor")
assert(next(VIC:BuildBrowserIndex({ zone = "Elsewhere" }).items) == nil)
assert(VIC:BrowserOfferText(index.vendors[1].items[1].vendor):find("Stock at visit: 3", 1, true))
assert(not VIC:CanTrackVendor({ x = 0, y = 20 }))
assert(not VIC:CanTrackVendor({ x = 101, y = 20 }))
C_Map = nil
assert(not VIC:TrackVendor(index.vendors[1].vendor), "Waypoint requires map APIs")
local waypoint
UiMapPoint = { CreateFromCoordinates = function(id, x, y)
    return { uiMapID = id, position = { GetXY = function() return x, y end } }
end }
C_Map = {
    CanSetUserWaypointOnMap = function() return true end,
    GetUserWaypoint = function() return waypoint end,
    SetUserWaypoint = function(point) waypoint = point end,
    ClearUserWaypoint = function() waypoint = nil end,
}
assert(VIC:TrackVendor(index.vendors[1].vendor))
local x, y = waypoint.position:GetXY()
assert(x == 0.51 and y == 0.61 and waypoint.uiMapID == 7)
waypoint = UiMapPoint.CreateFromCoordinates(99, 0.1, 0.2)
VIC:StopTrackingVendor()
assert(waypoint and waypoint.uiMapID == 99, "Keep user replacement waypoint")
VIC:TrackVendor(index.vendors[1].vendor)
assert(VIC:ShowTrackedVendorOnMap())
VIC:StopTrackingVendor()
assert(waypoint == nil, "Remove addon-owned waypoint")
VIC:TrackVendor(index.vendors[1].vendor)
now = now + 31 * 86400
assert(not VIC:CanMapVendor(index.vendors[1].vendor))
local historical = VIC:BuildBrowserIndex()
assert(historical.items[10] and historical.items[20], "Bundled and personal sellers remain discoverable")
assert(not historical.vendors[2].items[1].vendor.quoteText and historical.vendors[2].items[1].vendor.stock == nil)
now = 1800000000

-- UI navigation, source filtering, search, and asynchronous item-name refresh.
VIC:OpenBrowser()
local panel = VIC.browserPanel
for _, handle in ipairs({ panel, panel.titleBar, panel.resultsInset }) do
    assert(handle.dragButton == "LeftButton")
    handle.scripts.OnDragStart(handle)
    assert(panel.moving)
    handle.scripts.OnDragStop(handle)
    assert(not panel.moving)
end
panel.scripts.OnDragStart(panel)
panel.scripts.OnHide(panel)
assert(not panel.moving)
assert(panel.rows[1].name == "Item #10")
assert(panel.titleBar.surface.color[4] == 1 and panel.resultsInset.surface.color[4] == 1)
assert(panel.list[1].nameLabel:GetText():find("Item #10", 1, true))
assert(panel.list[1].icon.visible)
assert(panel.list[1].nameLabel.maxLines == 1 and panel.list[1].nameLabel.wordWrap == false)
assert(panel.details[1].location.maxLines == 1 and panel.details[1].offer.maxLines == 1)
assert(not panel.detailsScroll:IsVisible(), "A short seller list does not need a scrollbar")
local savedItemAPI = C_Item
C_Item = { GetItemIconByID = function(id) return id == 10 and 132891 or nil end }
VIC:RefreshBrowser()
assert(panel.list[1].icon.path == 132891, "Available artwork must display before the item name loads")
assert(not panel.list[1].question.visible, "An available icon must not be covered by a question mark")
panel.list[1].scripts.OnClick(panel.list[1])
assert(panel.itemIcon.path == 132891 and not panel.itemQuestion.visible, "Header artwork must not have a question overlay")
C_Item = savedItemAPI
function GetItemInfo(id) if id == 10 then return "Test Reagent" end end
panel.scripts.OnUpdate(panel, 0.3)
assert(VIC:BrowserItemName(10) == "Test Reagent")
panel.search:SetText("reagent")
VIC:RefreshBrowser()
assert(#panel.rows == 1 and panel.rows[1].id == 10)
panel.list[1].scripts.OnClick(panel.list[1])
assert(panel.details[1].row.id == 1)
assert(panel.details[1].summary.visible and not panel.details[1].info)
panel.details[1].vendorLink.scripts.OnClick()
assert(panel.tab == "vendors" and panel.selected == 1 and panel.details[1].row.id == 10)
panel.details[1].scripts.OnClick(panel.details[1])
assert(panel.tab == "items" and panel.selected == 10)
panel.back.scripts.OnClick()
assert(panel.tab == "vendors" and panel.selected == 1)
panel.back.scripts.OnClick()
assert(panel.tab == "items" and panel.search:GetText() == "reagent" and panel.selected == 10)
assert(#panel.history == 0)
panel.itemsTab.scripts.OnClick()
panel.vendorsTab.scripts.OnClick()
panel.search:SetText("Personal")
panel.itemsTab.scripts.OnClick()
assert(panel.search:GetText() == "reagent", "Each tab retains its search")
panel.vendorsTab.scripts.OnClick()
assert(panel.search:GetText() == "Personal")
panel.itemsTab.scripts.OnClick()
panel.source.scripts.OnClick(); panel.advanced.sources[2].scripts.OnClick()
assert(panel.filters.source == "personal")
panel.advanced.sources[3].scripts.OnClick()
assert(panel.filters.source == "bundled" and not panel.index.items[20])
assert(panel.details[1].offer:GetText() == "—")
assert(not panel.details[1].offer:GetText():find("23c", 1, true), "Unqualified bundled amounts must stay out of offer rows")
assert(VIC:BrowserOfferText(panel.details[1].row.vendor):find("unknown purchase quantity", 1, true))
panel.advanced.sources[1].scripts.OnClick()
assert(panel.filters.source == nil)
panel.search:SetText("")
panel.selected = 20; panel.tab = "items"; VIC:RefreshBrowser()
local renderedPrice = panel.details[1].offer:GetText()
assert(renderedPrice:find("UI-CopperIcon", 1, true) and renderedPrice:find("each", 1, true))
assert(not renderedPrice:find("(obs.)", 1, true) and not renderedPrice:find("Classic reference", 1, true))
local offerDetails = VIC:BrowserOfferText(panel.details[1].row.vendor)
assert(offerDetails:find("4c|r each", 1, true) and offerDetails:find("Last recorded", 1, true))
assert(not offerDetails:find("observed", 1, true) and not offerDetails:find("another character", 1, true))
VIC.personalIndex[20][2].owner = { observedAt = now, quantity = 1, priceCopper = 35,
    stock = 1, canPurchase = true, discount = 0.8 }
VIC:RefreshBrowser(true)
local fallback = panel.details[1].row.vendor
assert(panel.details[1].offer:GetText() == renderedPrice and fallback.accessObserved and fallback.stock == 1)
assert(not fallback.cheapest and not VIC:BuildBrowserIndex({ discounted = true }).items[20])
panel.search:SetText("no match")
VIC:RefreshBrowser()
assert(#panel.rows == 0)
-- Resolve a previously unavailable name after its completion event.
function GetItemInfo(id) return id == 20 and "Newly Cached" or "Test Reagent" end
panel.scripts.OnEvent(panel, "GET_ITEM_INFO_RECEIVED", 20, true)
panel.filters = {}; VIC:RefreshBrowser(true)
panel.scripts.OnUpdate(panel, 0.3)
assert(VIC:BrowserItemName(20) == "Newly Cached")
-- Unavailable data retries without an event, and name batches reuse vendor indexes.
local savedInfo, savedBuild = GetItemInfo, VIC.BuildBrowserIndex
local requests, builds = 0, 0
VIC.browserNames[20] = nil
panel.requested[20] = nil
function GetItemInfo(id)
    if id == 20 then requests = requests + 1; if requests == 1 then return nil end end
    return savedInfo(id)
end
function VIC:BuildBrowserIndex(...)
    builds = builds + 1
    return savedBuild(self, ...)
end
panel.scripts.OnUpdate(panel, 0.05)
assert(requests == 1)
panel.scripts.OnUpdate(panel, 0.05)
assert(requests == 1, "Pending requests must not flood the client")
panel.scripts.OnUpdate(panel, 5)
assert(VIC:BrowserItemName(20) == "Newly Cached", "Missing data must retry even without a completion event")
assert(builds == 0, "Name loading must not rebuild the vendor evidence index")
GetItemInfo, VIC.BuildBrowserIndex = savedInfo, savedBuild


-- Compact drill-in returns to results, direct tracking preserves item selection.
UIParent = { GetWidth = function() return 500 end, GetHeight = function() return 600 end }
panel.filters = {}; panel.search:SetText(""); panel.tab = "items"; panel.selected = nil
VIC:RefreshBrowser(true)
assert(panel.compact)
panel.list[1].scripts.OnClick(panel.list[1])
assert(panel.selected and panel.heading.visible and not panel.list[1]:IsVisible())
local selected = panel.selected
VIC:StopTrackingVendor()
panel.details[1].track.scripts.OnClick()
assert(VIC.trackedVendor and panel.selected == selected, "Direct tracking stays on the item")
panel.history = {}
panel.back.scripts.OnClick()
assert(not panel.selected and panel.list[1]:IsVisible())
UIParent = nil

-- Long result lists clamp scrolling; reset filters does not clear the query.
VIC.Items = {}
VIC.personalIndex = {}
for id = 100, 125 do
    VIC.Items[id] = { v = { 1 }, offers = { [1] = { expires = now + 100, reporters = 3 } } }
end
panel.search:SetText(""); panel.tab = "items"; panel.selected = nil
VIC:RefreshBrowser(true)
assert(#panel.rows == 26)
assert(panel.resultsScroll.mouseEnabled and panel.detailsScroll.mouseEnabled)
assert(panel.resultsScroll:GetFrameLevel() > panel.list[1]:GetFrameLevel(), "Rows must not intercept scrollbar input")
assert(panel.resultsScroll.hitInsets[1] < 0, "The thin scrollbar needs a wider grab area")
panel.list[1].scripts.OnMouseWheel(panel.list[1], -100)
assert(panel.page == 20 and panel.resultsScroll.value == 20)
panel.resultsScroll.scripts.OnValueChanged(panel.resultsScroll, 1)
assert(panel.page == 1)
panel.search:SetText("100"); panel.filters.zone = "missing"
VIC:RefreshBrowser(true)
if not panel.advanced:IsVisible() then panel.source.scripts.OnClick() end
panel.clearFilters.scripts.OnClick()
assert(panel.search:GetText() == "100" and #panel.rows == 1)
-- Menu choices are explicit and opening a menu has no filtering side effect.
assert(not panel.filters.source)
panel.advanced.sources[2].scripts.OnClick()
assert(panel.filters.source == "personal")

VIC.client = "classic"; VIC.personalIndex = nil
VIC.Items = { [30] = { v = { 3, 4 }, p = 25 } }
VIC.Vendors = { [3] = { "Friendly", "Zone", "A", 10, 20 }, [4] = { "Enemy", "Zone", "H", 20, 30 } }
index = VIC:BuildBrowserIndex()
assert(index.vendors[3] and not index.vendors[4])
assert(VIC:BuildBrowserIndex({ allFactions = true }).vendors[4])
assert(next(VIC:BuildBrowserIndex({ source = "personal" }).items) == nil)
assert(VIC:BrowserOfferText(index.vendors[3].items[1].vendor, 25):find("Classic reference"))
assert(not VIC:CanMapVendor(index.vendors[3].vendor), "Never guess a Classic map ID")
VIC.Items = {}; VIC.Vendors = {}
assert(next(VIC:BuildBrowserIndex().items) == nil)
print("=== ALL BROWSER AND TRACKING SMOKE TESTS PASSED ===")
