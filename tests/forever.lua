-- Run from the repository root: lua5.1 tests/forever.lua
-- Frame and API stand-ins exercise the adapter and the shared file's event
-- routing. They do not establish template availability, rendering or the
-- client's runtime restrictions.
local passed = 0
local function test(name, run)
    run()
    passed = passed + 1
    print("PASS " .. name)
end

-- ---------------------------------------------------------------------------
-- Stand-ins
-- ---------------------------------------------------------------------------
LOOT_ITEM_SELF = "You receive loot: %s."
LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d."
LOOT_ITEM_PUSHED_SELF = "You receive item: %s."
LOOT_ITEM_CREATED_SELF = "You create: %s."
LOOT_ITEM_CREATED_SELF_MULTIPLE = "You create: %1$s x%2$d."
SKILL_RANK_UP = "Your skill in %s has increased to %d."

-- Skill list (Forever's C_SkillInfo); a collapsed header's skills are left out
local skillLines = {}
local function skillLine(name, rank, id, isHeader)
    return { name = name, rank = rank, skillID = id or 0, isHeader = isHeader or false }
end
C_SkillInfo = {
    GetNumSkillLines = function() return #skillLines end,
    GetSkillLineInfo = function(index) return skillLines[index] end,
}

table.wipe = function(t) for key in pairs(t) do t[key] = nil end return t end
wipe = table.wipe
string.trim = function(s) return s:match("^%s*(.-)%s*$") end

local now = 100
GetTime = function() return now end
local money = 0
GetMoney = function() return money end

local timers = {}
C_Timer = { After = function(delay, callback) timers[#timers + 1] = { at = now + delay, run = callback } end }
local function advance(seconds)
    now = now + seconds
    local due = {}
    for i = #timers, 1, -1 do
        if timers[i].at <= now then due[#due + 1] = table.remove(timers, i) end
    end
    for i = #due, 1, -1 do due[i].run() end
    -- Feed lines age with the clock once the main file is loaded
    if ScrollingLootFrame and ScrollingLootFrame.scripts.OnUpdate then
        ScrollingLootFrame.scripts.OnUpdate(ScrollingLootFrame, seconds)
    end
end

local lockdown = false
C_ChatInfo = { InChatMessagingLockdown = function() return lockdown end }

local secret = setmetatable({}, { __tostring = function() error("secret escaped") end })
-- A hidden string reads like any other string; only issecretvalue tells
local hiddenStrings = {}
issecretvalue = function(value) return rawequal(value, secret) or hiddenStrings[value] == true end

-- Items: the async loader completes immediately once an item is cached
local itemNames = { [123] = "Sample Item", [2589] = "Linen Cloth", [4306] = "Silk Cloth",
    [7001] = "Rough Helm", [7002] = "Bound Gloves", [7003] = "Plain Boots", [7004] = "Plate Legs",
    [5001] = "Gnoll Paw", [5002] = "Bound Quest Tool" }
-- Quest items: 5001 is of the Quest class, 5002 only has a quest binding
local itemClasses = { [5001] = 12 }
local itemBinds = { [5002] = 4 }

-- Appearance collection: item -> source -> appearance. Source 513 is a second,
-- already collected source of the boots' appearance; the legs are plate this
-- character cannot collect.
local transmogSources = { [7001] = 501, [7002] = 502, [7003] = 503, [7004] = 504 }
local appearanceOf = { [501] = 51, [502] = 52, [503] = 53, [513] = 53, [504] = 54 }
local collectedSources = { [513] = true }
local collectable = { [501] = true, [502] = true, [503] = true, [513] = true }
C_TransmogCollection = {
    GetItemInfo = function(itemLink)
        local source = transmogSources[tonumber(itemLink:match("item:(%d+)"))]
        if source then return appearanceOf[source], source end
    end,
    GetAppearanceInfoBySource = function(source)
        local appearance = appearanceOf[source]
        if not appearance then return nil end
        local collected = false
        for s, a in pairs(appearanceOf) do
            if a == appearance and collectedSources[s] then collected = true end
        end
        return { appearanceID = appearance, appearanceIsCollected = collected }
    end,
    GetAllAppearanceSources = function(appearance)
        local list = {}
        for s, a in pairs(appearanceOf) do if a == appearance then list[#list + 1] = s end end
        return list
    end,
    GetSourceInfo = function(source) return { sourceID = source, isCollected = collectedSources[source] or false } end,
    PlayerCanCollectSource = function(source) return true, collectable[source] or false end,
}
local cached, completion, requestedLink = false
local bagCounts = {}
Item = { CreateFromItemLink = function(_, itemLink)
    requestedLink = itemLink
    return { IsItemEmpty = function() return false end,
        ContinueOnItemLoad = function(_, callback) completion = callback end }
end }
C_Item = {
    GetItemInfo = function(itemLink)
        local id = tonumber(itemLink:match("item:(%d+)"))
        if cached and itemNames[id] then
            return itemNames[id], itemLink, 2, nil, nil, nil, nil, nil, nil, 1000 + id, 0,
                itemClasses[id] or 7, 0, itemBinds[id] or 0
        end
    end,
    GetItemInfoInstant = function(itemLink)
        local id = tonumber(itemLink:match("item:(%d+)"))
        if id then return id, "Type", "Subtype", "", 1000 + id, itemClasses[id] or 7, 0 end
    end,
    GetItemCount = function(id) return bagCounts[id] or 0 end,
}
-- Forever writes the quality as a named color (|cnIQ1:), Anniversary as hex (|cffffffff)
local function itemLink(id) return "|cnIQ1:|Hitem:" .. id .. "::::::::::::::::::|h[" .. itemNames[id] .. "]|h|r" end

-- Frames
local objects, messages, hooks = {}, {}, {}
local methods = {}
local function object(name)
    local value = setmetatable({ scripts = {}, events = {}, shown = false }, { __index = methods })
    objects[#objects + 1] = value
    if name then _G[name] = value end
    return value
end
setmetatable(methods, { __index = function(_, key)
    if key:match("^Get") then return function() return 1 end end
    return function() end
end })
function methods:SetScript(event, callback) self.scripts[event] = callback end
function methods:RegisterEvent(event) self.events[event] = true end
function methods:UnregisterEvent(event) self.events[event] = nil end
function methods:CreateTexture() return object() end
function methods:CreateFontString()
    local value = object()
    value.owner = self
    return value
end
function methods:CreateAnimationGroup() return object() end
function methods:CreateAnimation() return object() end
function methods:SetText(text) self.textValue = text; messages[#messages + 1] = text end
function methods:SetTextColor(r, g, b) self.color = { r, g, b } end
function methods:SetTexture(texture) self.textureValue = texture end
function methods:SetAlpha(alpha) self.alpha = alpha end
-- Show and Hide run OnShow and OnHide when the state changes, as the client does
function methods:Show()
    if self.shown then return end
    self.shown = true
    if self.scripts.OnShow then self.scripts.OnShow(self) end
end
function methods:Hide()
    if not self.shown then return end
    self.shown = false
    if self.scripts.OnHide then self.scripts.OnHide(self) end
end
function methods:IsShown() return self.shown end
function methods:GetFont() return "font", 12 end
function methods:GetStringWidth() return 100 end
CreateFrame = function(_, name, parent)
    local value = object(name)
    value.parent = parent
    return value
end
UIParent = object()
GetScreenWidth = function() return 1920 end
GetScreenHeight = function() return 1080 end
SlashCmdList = {}
UISpecialFrames = {}
IsShiftKeyDown = function() return false end
PlaySound = function() end
UnitFactionGroup = function() return "Alliance" end
-- The game's settings panel: the AddOns entry is a canvas with one button
local launcherPanel, launcherCategory
Settings = {
    RegisterCanvasLayoutCategory = function(frame, name)
        launcherPanel = frame
        return { name = name }
    end,
    RegisterAddOnCategory = function(category) launcherCategory = category end,
}
SettingsPanel = object("SettingsPanel")
GameTooltip = object("GameTooltip")
function GameTooltip:SetOwner(owner) self.owner = owner end
function GameTooltip:SetHyperlink(link) self.link = link end
function GameTooltip:IsOwned(owner) return self.owner == owner end
HideUIPanel = function(frame) frame:Hide() end
local freeBagSlots = 10
C_Container = { GetContainerNumFreeSlots = function() return freeBagSlots end }
-- Wraps the global like the real hooksecurefunc, so hooked calls run the hook
hooksecurefunc = function(name, hook)
    hooks[#hooks + 1] = name
    local original = _G[name]
    _G[name] = function(...)
        local a, b, c = original(...)
        hook(...)
        return a, b, c
    end
end

-- Event dispatch in registration (creation) order, as the client does
local function fire(event, ...)
    for _, frame in ipairs(objects) do
        if frame.events[event] and frame.scripts.OnEvent then
            frame.scripts.OnEvent(frame, event, ...)
        end
    end
end

-- Loot window: a list of slots; LootSlot takes one
local lootSlots = {}
local lootRequests = {}
GetNumLootItems = function() return #lootSlots end
GetLootSlotType = function(slot) return lootSlots[slot] and lootSlots[slot].type or 0 end
GetLootSlotLink = function(slot) return lootSlots[slot] and lootSlots[slot].link end
GetLootSlotInfo = function(slot)
    local s = lootSlots[slot]
    if s then return 1, "name", s.quantity or 0, nil, 1, false end
end
LootSlot = function(slot) lootRequests[#lootRequests + 1] = slot end
LootFrame = object("LootFrame")

-- ---------------------------------------------------------------------------
-- Adapter
-- ---------------------------------------------------------------------------
local addon = {}
assert(loadfile("Compat_Forever.lua"))("ScrollingLoot", addon)
local Compat = addon.Compat
local link = "|cff1eff00|Hitem:123:0:0:0|h[Sample Item]|h|r"

test("only own loot and reward messages match", function()
    assert(Compat.IsOwnLoot("You receive loot: " .. link .. "."))
    assert(Compat.IsOwnLoot("You receive loot: " .. link .. "x3."))
    assert(Compat.IsOwnLoot("You receive item: " .. link .. "."))
    assert(not Compat.IsOwnLoot("Otherplayer receives loot: " .. link .. "."))
end)
test("numbered placeholders and literal punctuation match", function()
    assert(Compat.IsOwnLoot("You create: " .. link .. " x4."))
    assert(not Compat.IsOwnLoot("You create: " .. link .. " x4!"))
end)
test("restricted chat is discarded before parsing", function()
    assert(not Compat.IsOwnLoot(secret))
end)
test("uncached item waits and emits its full-link details once loaded", function()
    local emitted = 0
    Compat.EmitItem(link, 3, function(name, icon, quality, quantity)
        assert(name == "Sample Item" and icon == 1123 and quality == 2 and quantity == 3)
        emitted = emitted + 1
    end)
    assert(requestedLink == link and emitted == 0)
    cached = true
    completion()
    assert(emitted == 1)
end)
test("failed item load is not replaced with invented data", function()
    cached = false
    Compat.EmitItem(link, 1, function() error("unexpected notification") end)
    completion()
end)

-- ---------------------------------------------------------------------------
-- Shared file on the Forever path
-- ---------------------------------------------------------------------------
local function loadMain(namespace)
    local first = #objects + 1
    assert(loadfile("ScrollingLoot.lua"))("ScrollingLoot", namespace)
    ScrollingLootFrame.scripts.OnEvent(ScrollingLootFrame, "ADDON_LOADED", "ScrollingLoot")
    ScrollingLootFrame.scripts.OnEvent(ScrollingLootFrame, "PLAYER_LOGIN")
    return first
end
local function hooked(name)
    for _, n in ipairs(hooks) do if n == name then return true end end
    return false
end

test("Forever keeps Fast Loot and the game's bind-on-pickup prompt", function()
    GetItemInfo = nil
    ScrollingLootDB = { fastLoot = true }
    loadMain(addon)
    assert(ScrollingLootDB.fastLoot == true, "saved Fast Loot setting must be kept")
    assert(ScrollingLootDB.staticMode and ScrollingLootDB.iconSize == 22)
    assert(hooked("LootSlot"), "loot window source must watch LootSlot")
    assert(not hooked("StaticPopup_Show"), "custom bind-on-pickup dialog must stay off")
end)

-- Helper: the visible notifications since a mark
local function shownSince(mark)
    local out = {}
    for i = mark + 1, #messages do out[#out + 1] = messages[i] end
    return table.concat(out, "\n")
end
-- Runs the item loader's callback only if this step started a new item load
local function finishLoad(step)
    completion = nil
    step()
    if completion then completion() end
end
local function chatLoot(id, quantity)
    local text = "You receive loot: " .. itemLink(id) .. (quantity and ("x" .. quantity) or "") .. "."
    finishLoad(function() fire("CHAT_MSG_LOOT", text) end)
end

test("real loot event preserves quantity through async notification", function()
    cached = true
    local mark = #messages
    ScrollingLootFrame.scripts.OnEvent(ScrollingLootFrame, "CHAT_MSG_LOOT", "You receive loot: " .. link .. "x3.")
    completion()
    local shown = shownSince(mark)
    assert(shown:find("Sample Item", 1, true) and shown:find("3", 1, true))
end)

test("restricted events never reach parsers", function()
    for _, event in ipairs({ "CHAT_MSG_LOOT", "CHAT_MSG_MONEY", "CHAT_MSG_COMBAT_HONOR_GAIN" }) do
        ScrollingLootFrame.scripts.OnEvent(ScrollingLootFrame, event, secret)
    end
end)

test("Fast Loot takes every slot on LOOT_READY and hides the window afterwards", function()
    lootSlots = { { type = 1, link = itemLink(2589), quantity = 2 }, { type = 1, link = itemLink(4306), quantity = 1 } }
    lootRequests = {}
    LootFrame.shown = true
    fire("LOOT_READY", false)
    assert(#lootRequests == 2, "both slots requested")
    fire("LOOT_OPENED", false)
    assert(not LootFrame.shown, "window hidden after looting")
    fire("LOOT_CLOSED")
    advance(10)
end)

test("Fast Loot takes a corpse opened right after another before hiding its window", function()
    local function openCorpse()
        lootSlots = { { type = 1, link = itemLink(2589), quantity = 1 }, { type = 1, link = itemLink(4306), quantity = 1 } }
        lootRequests = {}
        LootFrame.shown = true
        fire("LOOT_READY", false)
    end
    -- First corpse; its slot-cleared retry and close arrive in the same instant
    openCorpse()
    fire("LOOT_OPENED", false)
    fire("LOOT_SLOT_CLEARED", 1)
    fire("LOOT_CLOSED")
    -- Second corpse within the 0.3 s throttle
    openCorpse()
    assert(#lootRequests == 2, "second corpse looted: " .. #lootRequests)
    fire("LOOT_OPENED", false)
    fire("LOOT_CLOSED")
    -- A late slot-cleared retry after the close must not block the next corpse
    fire("LOOT_SLOT_CLEARED", 2)
    openCorpse()
    assert(#lootRequests == 2, "third corpse looted: " .. #lootRequests)
    fire("LOOT_OPENED", false)
    fire("LOOT_CLOSED")
    advance(10)
end)

test("with full bags, Fast Loot shows the window only when there is an item to pick up", function()
    freeBagSlots = 0
    local function open(slots)
        lootSlots = slots
        LootFrame.shown = true
        fire("LOOT_READY", false)
        fire("LOOT_OPENED", false)
        local shown = LootFrame.shown
        fire("LOOT_CLOSED")
        return shown
    end
    assert(not open({}), "empty corpse: window hidden")
    assert(not open({ { type = 2 } }), "money only: window hidden")
    assert(open({ { type = 1, link = itemLink(2589), quantity = 1 } }), "item with full bags: window kept")
    freeBagSlots = 10
    advance(10)
end)

test("in a chat lockdown, a loot window pickup shows at once and its chat copy is skipped", function()
    lockdown = true
    cached = true
    local mark = #messages
    lootSlots = { { type = 1, link = itemLink(2589), quantity = 2 } }
    fire("LOOT_READY", false)       -- Fast Loot requests slot 1
    fire("LOOT_OPENED", false)
    fire("LOOT_CLOSED")             -- window gone before the slot reported clearing
    bagCounts[2589] = 2
    finishLoad(function() fire("BAG_UPDATE_DELAYED") end)  -- pickup confirmed by the bag count
    assert(shownSince(mark):find("Linen Cloth", 1, true), "shown from the loot window")
    local before = #messages
    chatLoot(2589, 2)               -- the same pickup, readable after all
    assert(#messages == before, "chat copy skipped")
    lockdown = false
    advance(10)
end)

test("outside a lockdown, readable chat shows the pickup and the record stays hidden", function()
    local mark = #messages
    lootSlots = { { type = 1, link = itemLink(4306), quantity = 1 } }
    fire("LOOT_READY", false)
    fire("LOOT_SLOT_CLEARED", 1)
    chatLoot(4306)
    local afterChat = #messages
    assert(shownSince(mark):find("Silk Cloth", 1, true))
    finishLoad(function() advance(2) end)  -- record's wait ends; it must not show again
    assert(#messages == afterChat, "no duplicate")
    fire("LOOT_CLOSED")
    advance(10)
end)

test("when chat text never arrives readable, the record shows after the wait", function()
    local mark = #messages
    lootSlots = { { type = 1, link = itemLink(2589), quantity = 4 } }
    fire("LOOT_READY", false)
    fire("LOOT_SLOT_CLEARED", 1)
    fire("CHAT_MSG_LOOT", secret)   -- hidden chat text is ignored
    assert(#messages == mark)
    finishLoad(function() advance(2) end)
    assert(shownSince(mark):find("Linen Cloth", 1, true))
    fire("LOOT_CLOSED")
    advance(10)
end)

test("chat arriving before the slot clears still prevents a duplicate", function()
    local mark = #messages
    lootSlots = { { type = 1, link = itemLink(4306), quantity = 1 } }
    fire("LOOT_READY", false)
    chatLoot(4306)
    local afterChat = #messages
    finishLoad(function()
        fire("LOOT_SLOT_CLEARED", 1)
        advance(2)
    end)
    assert(#messages == afterChat and shownSince(mark):find("Silk Cloth", 1, true))
    fire("LOOT_CLOSED")
    advance(10)
end)

test("looted money shows once, from chat or from the money change", function()
    local mark = #messages
    lootSlots = { { type = 2 } }
    fire("LOOT_READY", false)       -- Fast Loot requests the money slot
    money = money + 150
    fire("PLAYER_MONEY")
    fire("CHAT_MSG_MONEY", "You loot 1 Silver, 50 Copper")
    advance(2)
    local shown = shownSince(mark)
    local silver = "1|TInterface\\MoneyFrame\\UI-SilverIcon:"
    local first = shown:find(silver, 1, true)
    assert(first and not shown:find(silver, first + 1, true) and not shown:find("3|TInterface", 1, true),
        "money must show exactly once: " .. shown)
    fire("LOOT_CLOSED")
    advance(10)
    -- hidden chat: the money change alone shows it
    mark = #messages
    fire("LOOT_READY", false)
    money = money + 25
    fire("PLAYER_MONEY")
    fire("CHAT_MSG_MONEY", secret)
    advance(2)
    assert(shownSince(mark):find("25|TInterface\\MoneyFrame\\UI-CopperIcon:", 1, true),
        "money shown from the change in GetMoney")
    fire("LOOT_CLOSED")
    advance(10)
end)

-- The widget container whose label has this text
local function labelled(text)
    for _, value in ipairs(objects) do
        if value.textValue == text and value.owner then return value.owner end
    end
end

test("the game's AddOns entry opens the options window and closes the game's panel", function()
    assert(launcherCategory and launcherCategory.name == "Scrolling Loot")
    local button
    for _, value in ipairs(objects) do
        if value.parent == launcherPanel and value.scripts.OnClick then button = value end
    end
    assert(button, "launcher button")
    SettingsPanel.shown = true
    button.scripts.OnClick(button)
    assert(not SettingsPanel.shown, "game's panel closed")
    assert(ScrollingLootOptionsFrame and ScrollingLootOptionsFrame.shown, "options window shown")
end)

test("the options window runs the live preview, without the custom bind-on-pickup preview", function()
    assert(ScrollingLootPreviewArea and ScrollingLootPreviewArea.shown, "draggable position area")
    local mark = #messages
    ScrollingLootFrame.scripts.OnUpdate(ScrollingLootFrame, 0.01)  -- the first sample spawns at once
    ScrollingLootFrame.scripts.OnUpdate(ScrollingLootFrame, 1.6)
    assert(#messages >= mark + 2, "samples spawn while the window is open")

    local fastLoot = labelled("Fast Loot (hide window)")
    fastLoot.checkbox.scripts.OnClick(fastLoot.checkbox)
    assert(ScrollingLootDB.fastLoot, "Fast Loot set from the window")
    assert(ScrollingLootBoPPreviewArea == nil and ScrollingLootBoPConfirmFrame == nil,
        "the game's prompt is used, so no custom dialog preview")

    SlashCmdList.SCROLLINGLOOT("")  -- toggles the window closed
    assert(not ScrollingLootOptionsFrame.shown and not ScrollingLootPreviewArea.shown)
    mark = #messages
    ScrollingLootFrame.scripts.OnUpdate(ScrollingLootFrame, 2)
    assert(#messages == mark, "no samples once the window is closed")
end)

test("hovering a notification pauses the feed, shows its tooltip and holds new pickups", function()
    cached = true
    chatLoot(2589)
    local line
    for _, value in ipairs(objects) do
        if value.shown and value.scripts.OnEnter and value.text and value.text.textValue
            and value.text.textValue:find("Linen Cloth", 1, true) then line = value end
    end
    assert(line, "feed line for the pickup")
    line.scripts.OnEnter(line)
    assert(GameTooltip.link == itemLink(2589) and GameTooltip.shown, "item tooltip shown")
    ScrollingLootFrame.scripts.OnUpdate(ScrollingLootFrame, 100)
    assert(line.shown, "paused line does not expire")
    local mark = #messages
    chatLoot(4306)
    assert(#messages == mark, "new pickup waits while paused")
    line.scripts.OnLeave(line)
    assert(not GameTooltip.shown, "tooltip hidden on leave")
    finishLoad(function() advance(0.2) end)
    assert(shownSince(mark):find("Silk Cloth", 1, true), "held pickup shown after leaving")
    ScrollingLootFrame.scripts.OnUpdate(ScrollingLootFrame, 100)
    assert(not line.shown, "feed runs again")
    advance(10)
end)

-- The visible feed lines whose text contains a string
local function linesWith(text)
    local found = {}
    for _, value in ipairs(objects) do
        if value.shown and value.scripts.OnEnter and value.text and value.text.textValue
            and value.text.textValue:find(text, 1, true) then found[#found + 1] = value end
    end
    return found
end

test("a repeated pickup adds to its line on screen and keeps the line up", function()
    cached = true
    advance(100)                    -- an empty feed
    chatLoot(2589)
    advance(3)                      -- Forever lines last 4 s
    chatLoot(2589, 2)
    local lines = linesWith("Linen Cloth")
    assert(#lines == 1 and lines[1].text.textValue == "Linen Cloth x3", "one line, counted up")
    advance(3)                      -- 6 s after the first pickup, 3 s after the second
    assert(lines[1].shown, "the second pickup restarted the line's time")
    chatLoot(4306)
    assert(#linesWith("Silk Cloth") == 1 and #linesWith("Linen Cloth") == 1, "another item gets its own line")
    advance(100)
end)

test("pickups past the maximum wait for a free line instead of pushing out the oldest", function()
    local saved = ScrollingLootDB.maxMessages
    ScrollingLootDB.maxMessages = 2
    chatLoot(123)
    chatLoot(2589)
    chatLoot(4306)
    chatLoot(4306, 2)
    assert(#linesWith("Sample Item") == 1, "the oldest line stays")
    assert(#linesWith("Silk Cloth") == 0, "the third item waits")
    advance(100)                    -- both lines expire and the queued one takes a place
    local lines = linesWith("Silk Cloth")
    assert(#lines == 1 and lines[1].text.textValue == "Silk Cloth x3", "queued pickups merge while they wait")
    ScrollingLootDB.maxMessages = saved
    advance(100)
end)

test("in the static feed, lines slide up into the place an expired line leaves", function()
    assert(ScrollingLootDB.staticMode, "Forever defaults to the static feed")
    advance(100)                    -- an empty feed
    chatLoot(123)                   -- Forever lines last 4 s
    advance(1)
    chatLoot(2589)
    advance(1)
    chatLoot(4306)
    local first, second, third = linesWith("Sample Item")[1], linesWith("Linen Cloth")[1], linesWith("Silk Cloth")[1]
    local spacing = second.stackOffsetY - third.stackOffsetY
    assert(spacing > 0 and first.stackOffsetY == 0, "lines stack downward in arrival order")
    advance(2.1)                    -- the first line expires
    assert(not first.shown, "the oldest line is gone")
    for _ = 1, 20 do advance(0.02) end
    assert(math.abs(second.stackOffsetY) < 0.01, "the next line slid up into the top place")
    assert(math.abs(third.stackOffsetY + spacing) < 0.01, "the line after it followed")
    chatLoot(123)                   -- the same item again, now a new line
    local newest = linesWith("Sample Item")[1]
    assert(newest.stackOffsetY < third.stackOffsetY - spacing / 2, "a new line goes below the others, not into the old top place")
    advance(100)
end)

local NEW_LOOK = "|A:lootroll-icon-transmog:"
local function marked(name)
    local lines = linesWith(name)
    assert(#lines == 1, name .. " has one line")
    return lines[1].text.textValue:find(NEW_LOOK, 1, true) ~= nil
end

test("looted gear with an appearance this character can collect is marked", function()
    advance(100)
    chatLoot(7001)
    assert(marked("Rough Helm"))
    advance(100)
end)

test("soulbound gear the game collected before its line was drawn is still marked", function()
    collectedSources[502] = true
    fire("TRANSMOG_COLLECTION_SOURCE_ADDED", 502)
    advance(1)
    chatLoot(7002)
    assert(marked("Bound Gloves"))
    advance(100)
    chatLoot(7002)                  -- long after, the appearance is simply collected
    assert(not marked("Bound Gloves"))
    advance(100)
end)

test("known appearances, gear this character cannot collect and other items are not marked", function()
    collectedSources[503] = true
    fire("TRANSMOG_COLLECTION_SOURCE_ADDED", 503)   -- another source of an appearance already known
    chatLoot(7003)
    chatLoot(7004)
    chatLoot(2589)
    assert(not marked("Plain Boots") and not marked("Plate Legs") and not marked("Linen Cloth"))
    advance(100)
end)

test("the option turns the mark off, and /sloot test shows a marked line", function()
    ScrollingLootDB.showNewAppearances = false
    chatLoot(7001)
    assert(not marked("Rough Helm"))
    ScrollingLootDB.showNewAppearances = true
    advance(100)
    SlashCmdList.SCROLLINGLOOT("test")
    assert(marked("[Test New Appearance]") and not marked("[Test Epic Item]"))
    advance(100)
end)

test("test messages keep a line each", function()
    local mark = #messages
    SlashCmdList.SCROLLINGLOOT("testhonor")
    local shown = shownSince(mark)
    assert(shown:find("+15 Honor", 1, true) and shown:find("+50 Honor", 1, true)
        and shown:find("+100 Honor", 1, true), shown)
    advance(100)
end)

-- ---------------------------------------------------------------------------
-- Growth direction, coin icons, quest items, skill-ups, category colors
-- ---------------------------------------------------------------------------
local function lineWith(text)
    local lines = linesWith(text)
    assert(#lines == 1, text .. ": expected one line, found " .. #lines)
    return lines[1]
end

test("static lines grow down by default: each new line below the last", function()
    advance(100)
    cached = true
    chatLoot(123)
    chatLoot(2589)
    advance(0.5)
    local first, second = lineWith("Sample Item"), lineWith("Linen Cloth")
    assert(first.stackOffsetY == 0 and second.stackOffsetY < 0, "second line below the first")
    advance(100)
end)

test("growing up, new lines stack above and slide down as the oldest expires", function()
    ScrollingLootDB.growDirection = "up"
    chatLoot(123)
    advance(1)
    chatLoot(2589)
    advance(1)
    chatLoot(4306)
    advance(0.5)
    local a, b, c = lineWith("Sample Item"), lineWith("Linen Cloth"), lineWith("Silk Cloth")
    assert(a.stackOffsetY == 0, "first line at the feed's position")
    assert(b.stackOffsetY > 0 and c.stackOffsetY > b.stackOffsetY, "newer lines above older ones")
    local spacing = b.stackOffsetY
    advance(1.6)                    -- the first line's 4 s are up
    assert(not a.shown, "oldest line expired")
    assert(b.stackOffsetY == 0 and c.stackOffsetY == spacing, "remaining lines slid down into place")
    ScrollingLootDB.growDirection = "down"
    advance(100)
end)

test("money shows coin icons sized to the text, or g s c with the option off", function()
    local mark = #messages
    SlashCmdList.SCROLLINGLOOT("testmoney")
    local shown = shownSince(mark)
    assert(shown:find("1|TInterface\\MoneyFrame\\UI-GoldIcon:14:14:2:0|t 23|TInterface\\MoneyFrame\\UI-SilverIcon:14:14:2:0|t 45|TInterface\\MoneyFrame\\UI-CopperIcon:14:14:2:0|t", 1, true), shown)
    assert(shown:find("5|TInterface\\MoneyFrame\\UI-SilverIcon:14:14:2:0|t", 1, true), "zero amounts left out")
    advance(100)
    ScrollingLootDB.coinIcons = false
    mark = #messages
    SlashCmdList.SCROLLINGLOOT("testmoney")
    shown = shownSince(mark)
    assert(shown:find("1g 23s 45c", 1, true) and shown:find("5s", 1, true) and shown:find("15c", 1, true), shown)
    ScrollingLootDB.coinIcons = true
    advance(100)
end)

local function colorOf(line) return line.text.color[1], line.text.color[2], line.text.color[3] end

test("money lines use the money color setting", function()
    local saved = ScrollingLootDB.moneyColor
    ScrollingLootDB.moneyColor = { r = 0.1, g = 0.2, b = 0.3 }
    SlashCmdList.SCROLLINGLOOT("testmoney")
    local r, g, b = colorOf(lineWith("15|TInterface"))
    assert(r == 0.1 and g == 0.2 and b == 0.3)
    ScrollingLootDB.moneyColor = saved
    advance(100)
end)

test("quest items show past the minimum quality, in the quest item color", function()
    ScrollingLootDB.minQuality = 3     -- every stand-in item is quality 2
    chatLoot(5001)                     -- Quest class
    chatLoot(5002)                     -- quest binding only
    chatLoot(2589)                     -- an ordinary item stays filtered
    assert(#linesWith("Linen Cloth") == 0, "ordinary item below the minimum quality")
    local r, g, b = colorOf(lineWith("Gnoll Paw"))
    assert(r == 1.0 and g == 0.93 and b == 0.5, "quest item color")
    lineWith("Bound Quest Tool")
    advance(100)
    ScrollingLootDB.minQuality = 0
    chatLoot(2589)
    r, g, b = colorOf(lineWith("Linen Cloth"))
    assert(not (r == 1.0 and g == 0.93 and b == 0.5), "ordinary items keep their quality color")
    advance(100)
end)

test("with quest items turned off, quest items are not shown", function()
    ScrollingLootDB.showQuestItems = false
    chatLoot(5001)
    assert(#linesWith("Gnoll Paw") == 0)
    ScrollingLootDB.showQuestItems = true
    SlashCmdList.SCROLLINGLOOT("test")
    lineWith("[Test Quest Item]")
    advance(100)
end)

local function skillUpChat(name, rank)
    fire("CHAT_MSG_SKILL", "Your skill in " .. name .. " has increased to " .. rank .. ".")
end

test("skill-ups are off by default", function()
    assert(ScrollingLootDB.showSkillUps == false)
    skillLines = { skillLine("Weapon Skills", 0, 0, true), skillLine("Swords", 217, 43) }
    local mark = #messages
    skillUpChat("Swords", 218)
    skillLines[2].rank = 218
    fire("SKILL_LINES_CHANGED")
    assert(#messages == mark, "nothing shown")
end)

test("turned on, a skill-up shows the skill and rank, and more increases update its line", function()
    skillLines = { skillLine("Weapon Skills", 0, 0, true), skillLine("Swords", 217, 43),
        skillLine("Professions", 0, 0, true), skillLine("Mining", 188, 186) }
    local box = labelled("Show Skill Ups")
    box.checkbox.scripts.OnClick(box.checkbox)
    assert(ScrollingLootDB.showSkillUps, "turned on from the options window")
    local mark = #messages
    fire("SKILL_LINES_CHANGED")        -- same ranks as when it was turned on
    assert(#messages == mark, "turning it on announces nothing")
    skillUpChat("Swords", 218)
    local line = lineWith("Swords")
    assert(line.text.textValue == "Swords 218", line.text.textValue)
    assert(line.icon.textureValue == 132223, "the Swords icon")
    local r, g, b = colorOf(line)
    assert(r == 0.5 and g == 0.6 and b == 1.0, "skill-up color")
    skillLines[2].rank = 218
    fire("SKILL_LINES_CHANGED")        -- the list catches up: no second line
    assert(#linesWith("Swords") == 1)
    skillUpChat("Swords", 219)
    assert(#linesWith("Swords") == 1 and line.text.textValue == "Swords 219", "one line, newest rank")
    skillLines[2].rank = 219
    fire("SKILL_LINES_CHANGED")
    assert(line.text.textValue == "Swords 219")
    advance(100)
end)

test("when the chat message is hidden, the rank rise in the skill list shows the skill-up once", function()
    fire("CHAT_MSG_SKILL", secret)     -- never reaches the parser
    local hidden = "Your skill in Mining has increased to 250."
    hiddenStrings[hidden] = true
    fire("CHAT_MSG_SKILL", hidden)     -- hidden text that would parse is not read either
    hiddenStrings[hidden] = nil
    assert(#linesWith("Mining") == 0, "hidden chat text was read")
    skillLines[4].rank = 189
    fire("SKILL_LINES_CHANGED")
    local line = lineWith("Mining")
    assert(line.text.textValue == "Mining 189" and line.icon.textureValue == 136248)
    local mark = #messages
    skillUpChat("Mining", 189)         -- a late readable copy
    assert(#messages == mark and #linesWith("Mining") == 1, "no double")
    advance(100)
end)

test("a skill under a collapsed header still shows from chat, with its icon by name", function()
    skillUpChat("Skinning", 228)
    local line = lineWith("Skinning")
    assert(line.text.textValue == "Skinning 228" and line.icon.textureValue == 134366)
    fire("SKILL_LINES_CHANGED")        -- the list still lacks it: nothing more
    assert(#linesWith("Skinning") == 1)
    advance(100)
end)

test("new skills, an empty skill list and unknown messages announce nothing", function()
    local mark = #messages
    skillLines[#skillLines + 1] = skillLine("Fishing", 1, 356)
    fire("SKILL_LINES_CHANGED")
    local saved = skillLines
    skillLines = {}                    -- the list is empty during a loading screen
    fire("SKILL_LINES_CHANGED")
    skillLines = saved
    fire("SKILL_LINES_CHANGED")
    fire("CHAT_MSG_SKILL", "You have gained the Fishing skill.")
    assert(#messages == mark, shownSince(mark))
    -- the empty read did not forget the ranks: a rise right after it still shows
    skillLines = {}
    fire("SKILL_LINES_CHANGED")
    skillLines = saved
    skillLines[#skillLines].rank = 2
    fire("SKILL_LINES_CHANGED")
    assert(lineWith("Fishing").text.textValue == "Fishing 2")
    advance(100)
    SlashCmdList.SCROLLINGLOOT("testskill")
    assert(lineWith("Swords").text.textValue == "Swords 218")
    advance(100)
end)

test("the Categories column greys a category's options while it is off", function()
    for _, label in ipairs({ "Show Money Pickups", "Money Text Color", "Coin Icons", "Show Honor Points",
        "Honor Text Color", "Show Skill Ups", "Skill Up Text Color", "Show Quest Items",
        "Quest Item Text Color", "Mark New Appearances", "Static Growth Direction" }) do
        assert(labelled(label), "missing option: " .. label)
    end
    local quest, swatch = labelled("Show Quest Items"), labelled("Quest Item Text Color")
    assert(swatch.alpha == 1)
    quest.checkbox.GetChecked = function() return false end
    quest.checkbox.scripts.OnClick(quest.checkbox)
    assert(ScrollingLootDB.showQuestItems == false and swatch.alpha == 0.5)
    quest.checkbox.GetChecked = nil
    quest.checkbox.scripts.OnClick(quest.checkbox)
    assert(ScrollingLootDB.showQuestItems == true and swatch.alpha == 1)
    -- Forever's default is static mode, so the growth direction can be set
    assert(labelled("Static Growth Direction").alpha == 1)
end)

test("Reset Defaults copies default colors instead of sharing them", function()
    local reset
    for _, value in ipairs(objects) do
        if value.textValue == "Reset Defaults" and value.scripts.OnClick then reset = value end
    end
    assert(reset, "reset button")
    ScrollingLootDB.questItemColor.r = 0
    reset.scripts.OnClick(reset)
    assert(ScrollingLootDB.questItemColor.r == 1.0 and ScrollingLootDB.showSkillUps == false)
    ScrollingLootDB.questItemColor.r = 0  -- must not change the defaults
    SlashCmdList.SCROLLINGLOOT("reset")
    assert(ScrollingLootDB.questItemColor.r == 1.0, "slash reset restores the default")
    assert(ScrollingLootDB.coinIcons == true and ScrollingLootDB.growDirection == "down")
    advance(100)
end)

test("Anniversary retains its defaults, Fast Loot events and custom bind dialog", function()
    ScrollingLootDB = nil
    StaticPopupDialogs = { LOOT_BIND = {} }
    StaticPopup_Show = function() end
    local first = loadMain({})
    assert(ScrollingLootDB.staticMode == false and ScrollingLootDB.iconSize == 26)
    local registered = false
    for index = first, #objects do
        if objects[index].events.LOOT_READY then registered = true end
    end
    assert(registered)
    assert(hooked("StaticPopup_Show"), "Anniversary installs its bind-on-pickup dialog")
end)

test("Anniversary defaults: scrolling feed, coin icons, quest items on, skill-ups off", function()
    assert(ScrollingLootDB.coinIcons == true and ScrollingLootDB.showQuestItems == true)
    assert(ScrollingLootDB.showSkillUps == false and ScrollingLootDB.growDirection == "down")
end)

test("Anniversary reads skill-ups from its name-only skill list and from chat", function()
    C_SkillInfo = nil
    local lines = { { "Professions", true, true, 0 }, { "Mining", false, nil, 150 } }
    GetNumSkillLines = function() return #lines end
    GetSkillLineInfo = function(index)
        local l = lines[index]
        return l[1], l[2], l[3], l[4]
    end
    ScrollingLootDB.showSkillUps = true
    local handler = ScrollingLootFrame.scripts.OnEvent
    handler(ScrollingLootFrame, "SKILL_LINES_CHANGED")  -- first look: ranks recorded
    local mark = #messages
    assert(#messages == mark)
    lines[2][4] = 151
    handler(ScrollingLootFrame, "SKILL_LINES_CHANGED")
    local line = lineWith("Mining")
    assert(line.text.textValue == "Mining 151" and line.icon.textureValue == 136248, line.text.textValue)
    handler(ScrollingLootFrame, "CHAT_MSG_SKILL", "Your skill in Mining has increased to 152.")
    assert(#linesWith("Mining") == 1 and line.text.textValue == "Mining 152")
    handler(ScrollingLootFrame, "CHAT_MSG_SKILL", "Your skill in Mining has increased to 152.")
    assert(line.text.textValue == "Mining 152", "the same rank twice is not added")
end)

print(string.format("%d tests passed", passed))
