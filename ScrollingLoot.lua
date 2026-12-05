-- ScrollingLoot: Displays looted items as scrolling text with icons
-- Anniversary, with an optional Forever compatibility file

local addonName, addon = ...
local Compat = addon.Compat or {};

-- Configuration defaults
local DEFAULT_SETTINGS = {
    enabled = true,
    iconSize = 26,
    fontSize = 18,
    scrollSpeed = 3.5,          -- Duration in seconds
    fadeStartTime = 2.5,        -- When fade begins
    startOffsetX = 200,         -- Horizontal offset from screen center (negative = left, positive = right)
    startOffsetY = -20,         -- Vertical offset from screen center (negative = below)
    scrollDistance = 150,       -- How far text scrolls upward
    staticMode = false,         -- Static mode: no scrolling, just fade in place
    maxMessages = 10,           -- Maximum simultaneous messages
    showQuantity = true,        -- Show stack counts
    minQuality = 0,             -- Minimum quality to show (0 = all)
    showBackground = false,     -- Show background behind loot text
    backgroundOpacity = 0.7,    -- Background opacity (0.0 to 1.0)
    fastLoot = false,           -- Fast loot: auto-loot and hide loot window (hold SHIFT to show)
    bopFrameOffsetX = 0,        -- BoP confirmation frame X offset from center
    bopFrameOffsetY = 100,      -- BoP confirmation frame Y offset from center
    glowEnabled = false,        -- Enable glow effect on loot notifications
    glowMinQuality = 0,         -- Minimum quality for glow (0 = all)
    showMoney = true,           -- Show money pickups (gold, silver, copper)
    moneyColor = { r = 1.0, g = 0.82, b = 0.0 },     -- Money text color (default gold)
    coinIcons = true,           -- Money amounts with coin icons instead of g/s/c
    showHonor = true,           -- Show honor points gained
    honorColor = { r = 0.8, g = 0.2, b = 1.0 },  -- Honor text color (default purple)
    showSkillUps = false,       -- Show skill increases (Mining 189, Swords 218)
    skillColor = { r = 0.5, g = 0.6, b = 1.0 },      -- Skill-up text color (default light blue)
    showQuestItems = true,      -- Quest items always show, whatever the minimum quality, in their own color
    questItemColor = { r = 1.0, g = 0.93, b = 0.5 }, -- Quest item text color (default pale yellow)
    growDirection = "down",     -- Static mode: "down" puts new lines below older ones, "up" above
    textAlign = "left",         -- Text alignment: "left", "center", or "right"
    hoverTooltips = true,       -- Hovering a notification pauses the feed and shows its item tooltip
    showNewAppearances = true,  -- Forever: mark looted gear whose appearance is not collected yet
};

if Compat.ConfigureDefaults then Compat.ConfigureDefaults(DEFAULT_SETTINGS); end

-- Local references for performance
local CreateFrame = CreateFrame;
local GetTime = GetTime;
local pairs = pairs;
local ipairs = ipairs;
local tinsert = table.insert;
local tremove = table.remove;
local wipe = table.wipe;
local format = string.format;
local strmatch = string.match;
local tonumber = tonumber;
local floor = math.floor;
local min = math.min;
local max = math.max;
local gsub = string.gsub;

-- Build localized pattern for "You receive loot:" from LOOT_ITEM_SELF
-- LOOT_ITEM_SELF is "You receive loot: %s" in English, localized in other languages
local function BuildLootSelfPattern()
    -- LOOT_ITEM_SELF format: "You receive loot: %s" (where %s is the item link)
    local pattern = LOOT_ITEM_SELF or "You receive loot: %s";
    -- Escape Lua pattern special characters, then replace %s with (.+)
    pattern = gsub(pattern, "([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1");
    pattern = gsub(pattern, "%%%%s", "(.+)");
    return "^" .. pattern;
end
local LOOT_SELF_PATTERN = BuildLootSelfPattern();

-- Item quality colors (fallback if API unavailable)
local QUALITY_COLORS = {
    [0] = { r = 0.62, g = 0.62, b = 0.62, name = "Poor" },
    [1] = { r = 1.00, g = 1.00, b = 1.00, name = "Common" },
    [2] = { r = 0.12, g = 1.00, b = 0.00, name = "Uncommon" },
    [3] = { r = 0.00, g = 0.44, b = 0.87, name = "Rare" },
    [4] = { r = 0.64, g = 0.21, b = 0.93, name = "Epic" },
    [5] = { r = 1.00, g = 0.50, b = 0.00, name = "Legendary" },
    [6] = { r = 0.00, g = 0.80, b = 1.00, name = "Artifact" },
    [7] = { r = 0.90, g = 0.80, b = 0.50, name = "Heirloom" },
};

-- State
local messagePool = {};
local activeMessages = {};
local db;

-- Live preview state
local livePreviewActive = false;
local livePreviewTimer = 0;
local LIVE_PREVIEW_INTERVAL = 1.5; -- Spawn new preview every 1.5 seconds

-- The kind of line whose color picker is open ("money", "honor", "skill" or
-- "quest"); the live preview then shows only that kind
local colorPickerKind = nil;

-- Forever can hide some values from addons; Anniversary never does
local Accessible = Compat.Accessible or function() return true; end;


-- Draggable preview area frame
local PreviewAreaFrame = nil;

-- Main frame
local ScrollingLoot = CreateFrame("Frame", "ScrollingLootFrame", UIParent);
ScrollingLoot:SetAllPoints();
ScrollingLoot:SetFrameStrata("HIGH");

--------------------------------------------------------------------------------
-- Core Addon Functions
--------------------------------------------------------------------------------

-- Hover pause: hovering a notification freezes the feed at full opacity and
-- shows its item tooltip. Pickups that arrive meanwhile wait until the cursor
-- leaves, so the hovered line never moves or expires.
local feedPaused = false;
local hoveredMessage = nil;
local pausedQueue = {};

-- When a line starts to fade (on Forever, always before the line expires)
local function FadeStart()
    return Compat.isForever and min(db.fadeStartTime, db.scrollSpeed - 0.1) or db.fadeStartTime;
end

local function QueueWhilePaused(fn, ...)
    local entry = { ... };
    entry.fn = fn;
    entry.n = select("#", ...);
    pausedQueue[#pausedQueue + 1] = entry;
end

local function ResumeFeed()
    if hoveredMessage or not feedPaused then return; end
    feedPaused = false;
    -- Static lines restart their fade instead of dropping back to a faded alpha
    if db.staticMode then
        local fadeStart = FadeStart();
        for _, frame in ipairs(activeMessages) do
            frame.scrollTime = min(frame.scrollTime, fadeStart);
        end
    end
    local queued = pausedQueue;
    pausedQueue = {};
    for _, entry in ipairs(queued) do
        entry.fn(unpack(entry, 1, entry.n));
    end
end

local function MessageFrame_OnEnter(self)
    if not db.hoverTooltips then return; end
    hoveredMessage = self;
    feedPaused = true;
    if self.itemLink then
        GameTooltip:SetOwner(self, db.textAlign == "right" and "ANCHOR_LEFT" or "ANCHOR_RIGHT");
        GameTooltip:SetHyperlink(self.itemLink);
        GameTooltip:Show();
    end
end

local function MessageFrame_OnLeave(self)
    if hoveredMessage == self then hoveredMessage = nil; end
    if GameTooltip:IsOwned(self) then GameTooltip:Hide(); end
    -- Short delay so moving between lines keeps the feed paused
    C_Timer.After(0.1, ResumeFeed);
end

-- Create a message frame (icon + text + optional background)
local function CreateMessageFrame()
    local frame = CreateFrame("Frame", nil, ScrollingLoot);
    frame:SetSize(300, 32);
    frame:Hide();

    -- Hover only; clicks pass through to the game world
    frame:SetMouseClickEnabled(false);
    frame:SetMouseMotionEnabled(db.hoverTooltips and true or false);
    frame:SetHitRectInsets(-6, -6, -6, -6);
    frame:SetScript("OnEnter", MessageFrame_OnEnter);
    frame:SetScript("OnLeave", MessageFrame_OnLeave);

    -- Background texture (behind everything) - sized dynamically
    frame.background = frame:CreateTexture(nil, "BACKGROUND");
    frame.background:SetColorTexture(0, 0, 0, 0.7);
    frame.background:Hide();

    -- Icon texture
    frame.icon = frame:CreateTexture(nil, "ARTWORK");
    frame.icon:SetSize(DEFAULT_SETTINGS.iconSize, DEFAULT_SETTINGS.iconSize);
    frame.icon:SetPoint("LEFT", 0, 0);

    -- Item name text
    frame.text = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal");
    frame.text:SetPoint("LEFT", frame.icon, "RIGHT", 4, 0);
    frame.text:SetJustifyH("LEFT");

    -- Glow texture (for proc-style effect) - around icon only
    frame.glow = frame:CreateTexture(nil, "OVERLAY", nil, 7);
    frame.glow:SetTexture("Interface\\SpellActivationOverlay\\IconAlert");
    frame.glow:SetTexCoord(0.00781250, 0.50781250, 0.27734375, 0.52734375);
    frame.glow:SetBlendMode("ADD");
    frame.glow:SetAlpha(0);
    frame.glow:SetPoint("CENTER", frame.icon, "CENTER", 0, 0);

    -- Glow animation group
    frame.glowAnimGroup = frame.glow:CreateAnimationGroup();

    -- Fade in
    local fadeIn = frame.glowAnimGroup:CreateAnimation("Alpha");
    fadeIn:SetFromAlpha(0);
    fadeIn:SetToAlpha(0.8);
    fadeIn:SetDuration(0.2);
    fadeIn:SetOrder(1);

    -- Hold
    local hold = frame.glowAnimGroup:CreateAnimation("Alpha");
    hold:SetFromAlpha(0.8);
    hold:SetToAlpha(0.8);
    hold:SetDuration(0.4);
    hold:SetOrder(2);

    -- Fade out
    local fadeOut = frame.glowAnimGroup:CreateAnimation("Alpha");
    fadeOut:SetFromAlpha(0.8);
    fadeOut:SetToAlpha(0);
    fadeOut:SetDuration(0.4);
    fadeOut:SetOrder(3);

    frame.glowAnimGroup:SetScript("OnFinished", function()
        frame.glow:SetAlpha(0);
    end);

    -- Animation state
    frame.scrollTime = 0;
    frame.stackOffsetY = 0;  -- Offset from base spawn point (for stacking)
    frame.isPreview = false;

    return frame;
end

-- Get a frame from pool or create new one
local function AcquireMessageFrame()
    local frame = tremove(messagePool);
    if not frame then
        frame = CreateMessageFrame();
    end
    return frame;
end

-- Return frame to pool
local function ReleaseMessageFrame(frame)
    frame:Hide();
    frame:ClearAllPoints();
    frame.scrollTime = 0;
    frame.stackOffsetY = 0;
    frame.contentWidth = nil;
    frame.isPreview = false;
    frame.itemLink = nil;
    frame.msg = nil;
    if hoveredMessage == frame then
        hoveredMessage = nil;
        if GameTooltip:IsOwned(frame) then GameTooltip:Hide(); end
        C_Timer.After(0, ResumeFeed);
    end
    frame.background:Hide();
    frame.glowAnimGroup:Stop();
    frame.glow:SetAlpha(0);
    -- Reset icon anchor to default (in case it was modified by honor messages)
    frame.icon:ClearAllPoints();
    frame.icon:SetPoint("LEFT", 0, 0);
    -- Reset text anchor to default
    frame.text:ClearAllPoints();
    frame.text:SetPoint("LEFT", frame.icon, "RIGHT", 4, 0);
    tinsert(messagePool, frame);
end

-- Apply the hover setting to every existing notification frame
local function ApplyHoverSetting()
    local enabled = db.hoverTooltips and true or false;
    for _, frame in ipairs(activeMessages) do frame:SetMouseMotionEnabled(enabled); end
    for _, frame in ipairs(messagePool) do frame:SetMouseMotionEnabled(enabled); end
end

-- Get quality color
local function GetQualityColor(quality)
    -- Try API first (Classic TBC)
    if C_Item and C_Item.GetItemQualityColor then
        local r, g, b = C_Item.GetItemQualityColor(quality);
        if r then
            return r, g, b;
        end
    end

    -- Try global function
    if GetItemQualityColor then
        local r, g, b = GetItemQualityColor(quality);
        if r then
            return r, g, b;
        end
    end

    -- Fallback to local table
    local color = QUALITY_COLORS[quality] or QUALITY_COLORS[1];
    return color.r, color.g, color.b;
end

-- Static mode stacking direction: -1 puts new lines below older ones, 1 above
local function GrowSign()
    return db.growDirection == "up" and 1 or -1;
end

-- Calculate position based on scroll progress
-- Uses current db offset so messages follow when dragging the preview area
local function CalculatePosition(frame)
    local screenWidth = GetScreenWidth() * UIParent:GetEffectiveScale();
    local screenHeight = GetScreenHeight() * UIParent:GetEffectiveScale();
    local centerX = screenWidth / 2;
    local centerY = screenHeight / 2;

    -- Base position from current settings + message's stack offset
    local baseX = centerX + db.startOffsetX;
    local baseY = centerY + db.startOffsetY + frame.stackOffsetY;

    -- Adjust x position based on text alignment
    if frame.contentWidth then
        if db.textAlign == "center" then
            -- Center: offset by half the content width
            baseX = baseX - (frame.contentWidth / 2);
        elseif db.textAlign == "right" then
            -- Right: offset by full content width so right edge aligns with target
            baseX = baseX - frame.contentWidth;
        end
        -- Left: no offset needed (default)
    end

    -- Add scroll progress (only if not in static mode)
    if not db.staticMode then
        local progress = frame.scrollTime / db.scrollSpeed;
        local scrollOffset = db.scrollDistance * progress;
        baseY = baseY + scrollOffset;
    end

    return baseX, baseY;
end

-- Parse item link to extract info
local function ParseItemLink(itemLink)
    if not itemLink then return nil; end

    -- Extract item ID from link: |cff......|Hitem:12345:...|h[Item Name]|h|r
    local itemID = strmatch(itemLink, "item:(%d+)");
    if not itemID then return nil; end

    -- Get item info
    local itemName, _, itemQuality, _, _, _, _, _, _, itemIcon = GetItemInfo(itemLink);

    if not itemName then
        -- Item not cached, try with just the ID
        itemName, _, itemQuality, _, _, _, _, _, _, itemIcon = GetItemInfo(tonumber(itemID));
    end

    return itemName, itemIcon, itemQuality;
end

-- Parse loot message to extract item link and quantity
local function ParseLootMessage(message)
    if not message then return nil; end

    -- Pattern: "You receive loot: |cff......|Hitem:...|h[Item Name]|h|r"
    -- Or with quantity: "You receive loot: |cff......|Hitem:...|h[Item Name]|h|rx2"
    -- Forever colors the link by quality name instead of hex: "|cnIQ2:|Hitem:..."
    local itemLink = strmatch(message, "(|c[^|]+|Hitem:[^|]+|h%[[^%]]+%]|h|r)");
    if not itemLink then return nil; end

    -- Check for quantity
    local quantity = strmatch(message, "|rx(%d+)") or strmatch(message, "|r ?x(%d+)");
    quantity = quantity and tonumber(quantity) or 1;

    return itemLink, quantity;
end

--------------------------------------------------------------------------------
-- Money Display Functions
--------------------------------------------------------------------------------

-- Constants for money conversion
local COPPER_PER_SILVER = 100;
local SILVER_PER_GOLD = 100;
local COPPER_PER_GOLD = COPPER_PER_SILVER * SILVER_PER_GOLD;

-- Icons for currency (copper/silver/gold coins)
-- 01-02 = gold, 03-04 = silver, 05-06 = copper
local GOLD_ICON = "Interface\\Icons\\INV_Misc_Coin_01";
local SILVER_ICON = "Interface\\Icons\\INV_Misc_Coin_03";
local COPPER_ICON = "Interface\\Icons\\INV_Misc_Coin_05";

-- Honor icons (faction-specific square PvP banner icons from Icons folder)
local HORDE_HONOR_ICON = "Interface\\Icons\\INV_BannerPVP_01";
local ALLIANCE_HONOR_ICON = "Interface\\Icons\\INV_BannerPVP_02";

-- Get faction-appropriate honor icon
local function GetHonorIcon()
    local faction = UnitFactionGroup("player");
    if faction == "Horde" then
        return HORDE_HONOR_ICON;
    else
        return ALLIANCE_HONOR_ICON;
    end
end

-- Get appropriate coin icon based on amount
local function GetMoneyIcon(copper)
    if copper >= COPPER_PER_GOLD then
        return GOLD_ICON;
    elseif copper >= COPPER_PER_SILVER then
        return SILVER_ICON;
    else
        return COPPER_ICON;
    end
end

-- Money, honor, skill-up and quest item colors are configurable (db.moneyColor and so on)

-- Coin icons for money amounts, the game's own GOLD_AMOUNT_TEXTURE format (same in both games)
local COIN_TEXTURES = {
    "%d|TInterface\\MoneyFrame\\UI-GoldIcon:%d:%d:2:0|t",
    "%d|TInterface\\MoneyFrame\\UI-SilverIcon:%d:%d:2:0|t",
    "%d|TInterface\\MoneyFrame\\UI-CopperIcon:%d:%d:2:0|t",
};
local COIN_LETTERS = { "g", "s", "c" };

-- Track previous money for delta calculation
local previousMoney = nil;

-- Build localized patterns for parsing money from chat messages
-- GOLD_AMOUNT, SILVER_AMOUNT, COPPER_AMOUNT are localized strings like "%d Gold"
local function BuildMoneyPattern(formatString)
    -- Escape Lua pattern special characters, then replace %d with (%d+)
    local pattern = gsub(formatString, "([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1");
    pattern = gsub(pattern, "%%%%d", "(%%d+)");
    return pattern;
end

local GOLD_PATTERN = BuildMoneyPattern(GOLD_AMOUNT or "%d Gold");
local SILVER_PATTERN = BuildMoneyPattern(SILVER_AMOUNT or "%d Silver");
local COPPER_PATTERN = BuildMoneyPattern(COPPER_AMOUNT or "%d Copper");

-- Parse money from chat message text (e.g., "You loot 7 Silver, 23 Copper")
-- Returns total copper amount, or nil if parsing fails
local function ParseMoneyFromText(message)
    if not message then return nil; end

    local gold = tonumber(strmatch(message, GOLD_PATTERN)) or 0;
    local silver = tonumber(strmatch(message, SILVER_PATTERN)) or 0;
    local copper = tonumber(strmatch(message, COPPER_PATTERN)) or 0;

    local total = (gold * COPPER_PER_GOLD) + (silver * COPPER_PER_SILVER) + copper;

    return total > 0 and total or nil;
end

-- Format money amount into readable string ("1g 50s 25c", or with coin icons)
local function FormatMoneyText(copper)
    local gold = floor(copper / COPPER_PER_GOLD);
    local silver = floor((copper - (gold * COPPER_PER_GOLD)) / COPPER_PER_SILVER);
    local copperLeft = copper % COPPER_PER_SILVER;

    local parts = {};
    for i, amount in ipairs({ gold, silver, copperLeft }) do
        -- Zero amounts are left out; copper shows when nothing else does
        if amount > 0 or (i == 3 and #parts == 0) then
            if db.coinIcons then
                tinsert(parts, format(COIN_TEXTURES[i], amount, db.fontSize, db.fontSize));
            else
                tinsert(parts, amount .. COIN_LETTERS[i]);
            end
        end
    end

    return table.concat(parts, " ");
end

--------------------------------------------------------------------------------
-- Quest Items and Skill-Ups
--------------------------------------------------------------------------------

local QUEST_ITEM_CLASS = Enum and Enum.ItemClass and Enum.ItemClass.Questitem or 12;
local QUEST_BINDS = {
    [Enum and Enum.ItemBind and Enum.ItemBind.Quest or 4] = true,
};
if Enum and Enum.ItemBind and Enum.ItemBind.QuestMulti then  -- Anniversary only
    QUEST_BINDS[Enum.ItemBind.QuestMulti] = true;
end

-- True for a quest item: the Quest item class, or a quest binding
local function IsQuestItem(itemLink)
    if type(itemLink) ~= "string" then return false; end
    local getInstant = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant;
    if getInstant then
        local ok, _, _, _, _, _, classID = pcall(getInstant, itemLink);
        if ok and Accessible(classID) and classID == QUEST_ITEM_CLASS then return true; end
    end
    local getInfo = C_Item and C_Item.GetItemInfo or GetItemInfo;
    if getInfo then
        local ok, bindType = pcall(function() return (select(14, getInfo(itemLink))); end);
        if ok and Accessible(bindType) and bindType and QUEST_BINDS[bindType] then return true; end
    end
    return false;
end

-- Skill icons by skill line ID, from the client's SkillLine data (professions)
-- and its weapon skill spells (weapon skills, whose skill lines have no icon).
-- Every file ID was checked to exist in the Forever client (build 71309).
local SKILL_ICONS = {
    [43] = 132223, [44] = 132392, [45] = 135493, [46] = 135610, [54] = 133476,
    [55] = 132223, [95] = 132279, [136] = 135145, [160] = 133479, [162] = 132154,
    [172] = 132395, [173] = 132321, [176] = 135426, [226] = 135530, [228] = 132317,
    [229] = 135129, [473] = 132938, [3014] = 132276,
    [40] = 136242, [129] = 135966, [164] = 136241, [165] = 136247, [171] = 136240,
    [182] = 136246, [185] = 133971, [186] = 136248, [197] = 136249, [202] = 136243,
    [333] = 136244, [356] = 136245, [393] = 134366, [633] = 136058,
    [755] = "Interface\\Icons\\INV_Misc_Gem_02",  -- Jewelcrafting (Anniversary)
    -- Forever's profession child lines
    [2937] = 136240, [2938] = 136241, [2939] = 133971, [2940] = 136244, [2941] = 136243,
    [2942] = 135966, [2943] = 136245, [2944] = 136246, [2945] = 136247, [2946] = 136248,
    [2947] = 134366, [2948] = 136249, [2988] = 132273,
};
-- Anniversary's skill list gives names only; English names find their icon
local SKILL_ID_BY_NAME = {
    ["Swords"] = 43, ["Axes"] = 44, ["Bows"] = 45, ["Guns"] = 46, ["Maces"] = 54,
    ["Two-Handed Swords"] = 55, ["Defense"] = 95, ["Staves"] = 136, ["Two-Handed Maces"] = 160,
    ["Unarmed"] = 162, ["Two-Handed Axes"] = 172, ["Daggers"] = 173, ["Thrown"] = 176,
    ["Crossbows"] = 226, ["Wands"] = 228, ["Polearms"] = 229, ["Fist Weapons"] = 473,
    ["Feral Combat"] = 3014, ["Poisons"] = 40, ["First Aid"] = 129, ["Blacksmithing"] = 164,
    ["Leatherworking"] = 165, ["Alchemy"] = 171, ["Herbalism"] = 182, ["Cooking"] = 185,
    ["Mining"] = 186, ["Tailoring"] = 197, ["Engineering"] = 202, ["Enchanting"] = 333,
    ["Fishing"] = 356, ["Skinning"] = 393, ["Lockpicking"] = 633, ["Jewelcrafting"] = 755,
};
local DEFAULT_SKILL_ICON = 136235;  -- the game's own icon for skill lines without one

local skillRanks = {};  -- [skill name] = rank last seen, while skill-ups are shown
local skillIDs = {};    -- [skill name] = skill line ID, where the game lists it (Forever)

local function SkillIcon(name, skillID)
    local id = skillID or skillIDs[name] or SKILL_ID_BY_NAME[name];
    return SKILL_ICONS[id] or DEFAULT_SKILL_ICON;
end

-- Calls fn(name, rank, skillID) for each skill the character's skill list shows.
-- Skills under a header collapsed in the Skills window are not listed.
local function ForEachSkillLine(fn)
    if C_SkillInfo and C_SkillInfo.GetNumSkillLines and C_SkillInfo.GetSkillLineInfo then
        for index = 1, C_SkillInfo.GetNumSkillLines() or 0 do
            local info = C_SkillInfo.GetSkillLineInfo(index);
            if type(info) == "table" and Accessible(info.name) and Accessible(info.rank)
                and not info.isHeader and type(info.name) == "string" and type(info.rank) == "number" then
                fn(info.name, info.rank, info.skillID);
            end
        end
    elseif GetNumSkillLines and GetSkillLineInfo then
        for index = 1, GetNumSkillLines() or 0 do
            local name, isHeader, _, rank = GetSkillLineInfo(index);
            if not isHeader and type(name) == "string" and type(rank) == "number" then
                fn(name, rank);
            end
        end
    end
end

-- A Lua pattern for a localized message template, and the kinds ("s" or "d")
-- of its captures in the order they appear
local function TemplatePattern(template)
    local kinds = {};
    local pattern = gsub(template, "%%%d*%$?([sd])", function(kind)
        kinds[#kinds + 1] = kind;
        return kind == "s" and "\001" or "\002";
    end);
    pattern = gsub(pattern, "([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1");
    pattern = gsub(pattern, "\001", "(.+)");
    pattern = gsub(pattern, "\002", "(%%d+)");
    return "^" .. pattern .. "$", kinds;
end

-- "Your skill in %s has increased to %d."
local SKILL_UP_PATTERN, SKILL_UP_KINDS = TemplatePattern(
    type(SKILL_RANK_UP) == "string" and SKILL_RANK_UP or "Your skill in %s has increased to %d.");

-- Skill name and new rank from a skill-up chat message, or nil
local function ParseSkillUp(message)
    if type(message) ~= "string" then return nil; end
    local first, second = strmatch(message, SKILL_UP_PATTERN);
    if not first then return nil; end
    if SKILL_UP_KINDS[1] == "d" then first, second = second, first; end
    return first, tonumber(second);
end

--------------------------------------------------------------------------------
-- Feed lines: merging repeated pickups and queueing past the maximum
--------------------------------------------------------------------------------

-- A pickup of something already on screen adds to that line instead of opening
-- a new one: items by their item string, money and honor each in one line.
-- Previews and test messages never merge. Messages beyond the maximum number of
-- lines wait in overflowQueue, merging while they wait, and appear as lines expire.
local overflowQueue = {};

-- Fade-in duration for static mode (seconds)
local STATIC_FADE_IN_DURATION = 0.3;

-- Draw a line's icon, text, size and background from its message
local function ApplyMessage(frame, msg)
    local icon, text = msg.icon, msg.name;
    local r, g, b;
    local textGap = 4;
    if msg.kind == "money" then
        icon, text = GetMoneyIcon(msg.amount), FormatMoneyText(msg.amount);
        r, g, b = db.moneyColor.r, db.moneyColor.g, db.moneyColor.b;
    elseif msg.kind == "honor" then
        icon, text = GetHonorIcon(), "+" .. msg.amount .. " Honor";
        r, g, b = db.honorColor.r, db.honorColor.g, db.honorColor.b;
    elseif msg.kind == "skill" then
        text = format("%s %d", msg.name, msg.amount);
        r, g, b = db.skillColor.r, db.skillColor.g, db.skillColor.b;
    else
        if msg.quest then
            r, g, b = db.questItemColor.r, db.questItemColor.g, db.questItemColor.b;
        else
            r, g, b = GetQualityColor(msg.quality);
        end
        if db.showQuantity and msg.amount > 1 then
            text = format("%s x%d", msg.name, msg.amount);
        end
        -- The game's transmog icon after gear with an appearance not collected yet
        if msg.newLook and db.showNewAppearances then
            text = format("%s |A:lootroll-icon-transmog:%d:%d|a", text, db.fontSize, db.fontSize);
        end
        if db.glowEnabled and msg.quality >= db.glowMinQuality then
            textGap = 12; -- Extra space for glow
        end
    end

    frame.icon:SetTexture(icon);
    frame.icon:SetSize(db.iconSize, db.iconSize);
    frame.text:SetText(text);
    frame.text:SetTextColor(r, g, b);
    frame.text:SetFont(frame.text:GetFont(), db.fontSize, "OUTLINE");
    frame.text:ClearAllPoints();
    frame.text:SetPoint("LEFT", frame.icon, "RIGHT", textGap, 0);

    -- Content width (for alignment); the hover area matches the icon and text
    frame.contentWidth = db.iconSize + textGap + frame.text:GetStringWidth();
    local contentHeight = max(db.iconSize, db.fontSize + 4);
    frame:SetSize(frame.contentWidth, contentHeight);

    -- Background (hybrid: actual width, with a minimum unless centered)
    if db.showBackground then
        local padding = 6;
        local bgWidth = frame.contentWidth + 8 + (padding * 2); -- Extra 8px so the text is fully covered
        if db.textAlign ~= "center" then
            bgWidth = max(180, bgWidth);
        end
        frame.background:ClearAllPoints();
        if db.textAlign == "center" then
            frame.background:SetPoint("CENTER", frame, "LEFT", frame.contentWidth / 2, 0);
        elseif db.textAlign == "right" then
            -- Extends leftward from the content
            frame.background:SetPoint("RIGHT", frame, "LEFT", frame.contentWidth + padding, 0);
        else
            frame.background:SetPoint("LEFT", frame, "LEFT", -padding, 0);
        end
        frame.background:SetSize(bgWidth, contentHeight + (padding * 2));
        frame.background:SetColorTexture(0, 0, 0, db.backgroundOpacity);
        frame.background:Show();
    else
        frame.background:Hide();
    end
end

-- Glow around an item's icon, when enabled for its quality
local function PlayGlow(frame, msg)
    if msg.kind ~= "item" or not db.glowEnabled or msg.quality < db.glowMinQuality then return; end
    local glowSize = db.iconSize * 2.5; -- Chunky glow around icon
    frame.glow:SetSize(glowSize, glowSize);
    frame.glowAnimGroup:Stop();
    frame.glow:SetAlpha(0);
    frame.glowAnimGroup:Play();
end

-- Stack a new line clear of the others, then show it
-- Distance between stacked lines: content height plus margin (more with a background)
local function StackSpacing()
    return max(db.iconSize, db.fontSize + 4) + (db.showBackground and 14 or 6);
end

-- How fast a static line slides into a gap (ease out, about 0.2 s to settle)
local STATIC_SLIDE_RATE = 14;

local function PlaceNewMessage(frame)
    local stackSpacing = StackSpacing();

    frame.stackOffsetY = 0;
    -- Static lines keep arrival order: a new one goes past the newest line (below
    -- it, or above it when the feed grows up), and OnUpdate slides each line
    -- into its place as older lines expire
    local grow = GrowSign();
    if db.staticMode then frame.stackOffsetY = grow * #activeMessages * stackSpacing; end
    for _, existingFrame in ipairs(activeMessages) do
        if db.staticMode then
            if grow > 0 then
                frame.stackOffsetY = max(frame.stackOffsetY, existingFrame.stackOffsetY + stackSpacing);
            else
                frame.stackOffsetY = min(frame.stackOffsetY, existingFrame.stackOffsetY - stackSpacing);
            end
        end
        local existingY = existingFrame.stackOffsetY;
        if not db.staticMode then
            -- In scroll mode, account for scroll progress
            existingY = existingY + db.scrollDistance * (existingFrame.scrollTime / db.scrollSpeed);
        end
        local overlap = frame.stackOffsetY - existingY;
        if not db.staticMode and overlap > -stackSpacing and overlap < stackSpacing then
            frame.stackOffsetY = existingY - stackSpacing;
        end
    end

    frame.scrollTime = 0;
    local x, y = CalculatePosition(frame);
    frame:SetPoint("LEFT", UIParent, "BOTTOMLEFT", x, y);
    -- Static mode: start at 0 alpha for fade-in effect
    frame:SetAlpha(db.staticMode and 0 or 1);
    frame:Show();
    tinsert(activeMessages, frame);
end

-- Show a message: merge it into a matching line or queued message, queue it
-- while the feed is full, or give it a new line
local function ShowMessage(msg)
    if feedPaused then
        QueueWhilePaused(ShowMessage, msg);
        return;
    end

    if msg.key then
        for _, frame in ipairs(activeMessages) do
            local line = frame.msg;
            -- A scrolling line takes more only until it starts to fade; a static one always
            if line and line.key == msg.key and (db.staticMode or frame.scrollTime < FadeStart()) then
                -- A skill line shows the newest rank; other lines add up
                if msg.kind == "skill" then
                    line.amount = max(line.amount, msg.amount);
                else
                    line.amount = line.amount + msg.amount;
                end
                if msg.newLook then line.newLook = true; end
                if msg.itemLink then frame.itemLink = msg.itemLink; end
                ApplyMessage(frame, line);
                -- Static lines restart their time on screen without fading in again
                if db.staticMode then
                    frame.scrollTime = min(frame.scrollTime, STATIC_FADE_IN_DURATION);
                end
                PlayGlow(frame, line);
                return;
            end
        end
        for _, queued in ipairs(overflowQueue) do
            if queued.key == msg.key then
                if msg.kind == "skill" then
                    queued.amount = max(queued.amount, msg.amount);
                else
                    queued.amount = queued.amount + msg.amount;
                end
                if msg.newLook then queued.newLook = true; end
                return;
            end
        end
    end

    if #activeMessages >= db.maxMessages then
        tinsert(overflowQueue, msg);
        return;
    end

    local frame = AcquireMessageFrame();
    frame.isPreview = msg.isPreview;
    frame.itemLink = msg.itemLink;
    frame.msg = msg;
    ApplyMessage(frame, msg);
    PlaceNewMessage(frame);
    PlayGlow(frame, msg);
end

-- Bring queued messages on screen while there is room
local function DrainQueue()
    while overflowQueue[1] and #activeMessages < db.maxMessages and not feedPaused do
        ShowMessage(tremove(overflowQueue, 1));
    end
end

-- Add a loot message to display (internal, skips enabled check for preview)
-- questItem marks previews and test lines, which have no link; a real pickup is
-- checked from its link. Quest items skip the minimum quality, unless turned off.
local function AddLootMessageInternal(itemName, itemIcon, itemQuality, quantity, isPreview, itemLink, newLook, questItem)
    if not isPreview and not db.enabled then return; end
    if not isPreview and itemLink then questItem = IsQuestItem(itemLink); end
    if questItem and not isPreview then
        if not db.showQuestItems then return; end
    elseif not isPreview and itemQuality < db.minQuality then
        return;
    end
    local key;
    if not isPreview then
        key = "item:" .. ((itemLink and strmatch(itemLink, "|H(item:[^|]+)|h")) or itemName);
    end
    -- Checked now: the game may collect a soulbound piece's appearance soon after
    if itemLink and db.showNewAppearances and Compat.IsNewAppearance then
        newLook = Compat.IsNewAppearance(itemLink);
    end
    ShowMessage({ kind = "item", key = key, amount = quantity or 1, name = itemName, icon = itemIcon,
        quality = itemQuality, itemLink = itemLink, isPreview = isPreview, newLook = newLook or nil,
        quest = questItem or nil });
end

-- Add a loot message to display (public API)
local function AddLootMessage(itemName, itemIcon, itemQuality, quantity, itemLink)
    AddLootMessageInternal(itemName, itemIcon, itemQuality, quantity, false, itemLink);
end

-- Add a money notification
local function AddMoneyMessage(copperAmount, isPreview)
    if not isPreview and not db.enabled then return; end
    if not isPreview and not db.showMoney then return; end
    if copperAmount <= 0 then return; end
    ShowMessage({ kind = "money", key = (not isPreview) and "money" or nil, amount = copperAmount,
        isPreview = isPreview });
end

-- Add an honor notification
local function AddHonorMessage(honorAmount, isPreview)
    if not isPreview and not db.enabled then return; end
    if not isPreview and not db.showHonor then return; end
    if honorAmount <= 0 then return; end
    ShowMessage({ kind = "honor", key = (not isPreview) and "honor" or nil, amount = honorAmount,
        isPreview = isPreview });
end

-- Add a skill-up notification; repeats of one skill update its line to the newest rank
local function AddSkillMessage(skillName, rank, skillID, isPreview)
    if not isPreview and not (db.enabled and db.showSkillUps) then return; end
    ShowMessage({ kind = "skill", key = (not isPreview) and ("skill:" .. skillName) or nil, amount = rank,
        name = skillName, icon = SkillIcon(skillName, skillID), isPreview = isPreview });
end

-- Skill-ups come from two sources that guard each other against doubles: the
-- chat message, which Forever can hide from addons, and a rise in a skill's rank
-- in the skill list, which misses skills under a collapsed header. Whichever
-- comes first shows the skill-up and records the rank, so the other finds no rise.
local function ScanSkillLines(announce)
    local seen, ids, count = {}, {}, 0;
    ForEachSkillLine(function(skillName, rank, skillID)
        count = count + 1;
        local before = skillRanks[skillName];
        if announce and before and rank > before then
            AddSkillMessage(skillName, rank, skillID);
        end
        seen[skillName] = rank;
        ids[skillName] = skillID;
    end);
    -- Skills no longer listed are dropped, so expanding a header later never
    -- announces a rise that already happened; an empty list changes nothing
    if count > 0 then
        skillRanks, skillIDs = seen, ids;
    end
end

local function OnSkillUpChat(message)
    local skillName, rank = ParseSkillUp(message);
    if not skillName or not rank then return; end
    local before = skillRanks[skillName];
    if before and rank <= before then return; end
    skillRanks[skillName] = rank;
    AddSkillMessage(skillName, rank, skillIDs[skillName]);
end

-- Start or stop following skill ranks (on at login and when the option is turned on)
local function ResetSkillTracking()
    wipe(skillRanks);
    wipe(skillIDs);
    if db.showSkillUps then ScanSkillLines(false); end
end

-- Parse honor amount from chat message
local function ParseHonorMessage(message)
    if not message then return nil; end

    -- Honor messages typically look like "+15 Honor" or "You have gained 15 honor."
    -- Try to extract the number
    local honor = strmatch(message, "%+?(%d+)%s*[Hh]onor");
    if honor then
        return tonumber(honor);
    end

    -- Alternative pattern for "X honorable kill" or similar
    honor = strmatch(message, "(%d+)");
    if honor then
        return tonumber(honor);
    end

    return nil;
end

-- Add a preview message (always shows regardless of enabled state)
local function AddPreviewMessage()
    -- While a color picker is open, only that kind of line is shown
    local kind = colorPickerKind;
    if not kind then
        -- Weight towards items but show the other kinds that are turned on
        local roll = math.random(1, 10);
        if roll <= 2 and db.showMoney then
            kind = "money";
        elseif roll <= 4 and db.showHonor then
            kind = "honor";
        elseif roll == 5 and db.showSkillUps then
            kind = "skill";
        elseif roll == 6 and db.showQuestItems then
            kind = "quest";
        end
    end

    if kind == "money" then
        local moneyAmounts = {12345, 5000, 250, 50000, 100};
        AddMoneyMessage(moneyAmounts[math.random(1, #moneyAmounts)], true);
        return;
    elseif kind == "honor" then
        local honorAmounts = {15, 25, 50, 100, 200};
        AddHonorMessage(honorAmounts[math.random(1, #honorAmounts)], true);
        return;
    elseif kind == "skill" then
        local skills = { { "Swords", 218, 43 }, { "Mining", 189, 186 }, { "Skinning", 228, 393 } };
        local skill = skills[math.random(1, #skills)];
        AddSkillMessage(skill[1], skill[2], skill[3], true);
        return;
    elseif kind == "quest" then
        AddLootMessageInternal("[Preview Quest Item]", "Interface\\Icons\\INV_Misc_Note_01", 1, 1, true,
            nil, nil, true);
        return;
    end

    -- Default: show item preview
    local qualities = {2, 3, 4, 5};
    local quality = qualities[math.random(1, #qualities)];
    local icons = {
        "Interface\\Icons\\INV_Misc_Gem_01",
        "Interface\\Icons\\INV_Misc_Gem_02",
        "Interface\\Icons\\INV_Sword_04",
        "Interface\\Icons\\INV_Helmet_01",
        "Interface\\Icons\\INV_Jewelry_Ring_14",
    };
    local names = {
        "[Preview Epic Item]",
        "[Preview Rare Sword]",
        "[Preview Uncommon Helm]",
        "[Preview Legendary Ring]",
        "[Preview Blue Gem]",
    };

    local idx = math.random(1, #icons);
    -- The sword and helm icons show the new appearance mark where the game has one
    local newLook = Compat.IsNewAppearance and (idx == 3 or idx == 4);
    AddLootMessageInternal(names[idx], icons[idx], quality, 1, true, nil, newLook);
end

-- OnUpdate handler for animation
local function OnUpdate(self, elapsed)
    -- Hover pause: hold every line in place at full opacity
    if feedPaused then
        for _, frame in ipairs(activeMessages) do
            frame:SetAlpha(1);
        end
        return;
    end

    -- Handle live preview spawning
    if livePreviewActive then
        livePreviewTimer = livePreviewTimer + elapsed;
        if livePreviewTimer >= LIVE_PREVIEW_INTERVAL then
            livePreviewTimer = 0;
            AddPreviewMessage();
        end
    end

    -- Animate active messages
    if #activeMessages == 0 and not overflowQueue[1] then return; end

    local spacing = db.staticMode and StackSpacing();
    local grow = GrowSign();
    local i = 1;
    while i <= #activeMessages do
        local frame = activeMessages[i];
        frame.scrollTime = frame.scrollTime + elapsed;

        -- Check if animation complete
        if frame.scrollTime >= db.scrollSpeed then
            tremove(activeMessages, i);
            ReleaseMessageFrame(frame);
        else
            -- Static mode: slide toward this line's place in arrival order
            if spacing then
                local target = grow * (i - 1) * spacing;
                local offset = frame.stackOffsetY;
                if offset ~= target then
                    offset = offset + (target - offset) * min(1, elapsed * STATIC_SLIDE_RATE);
                    if math.abs(target - offset) < 0.5 then offset = target; end
                    frame.stackOffsetY = offset;
                end
            end

            -- Update position
            local x, y = CalculatePosition(frame);
            frame:ClearAllPoints();
            frame:SetPoint("LEFT", UIParent, "BOTTOMLEFT", x, y);

            -- Calculate alpha based on fade-in and fade-out
            local alpha = 1;

            -- Fade-in for static mode
            if db.staticMode and frame.scrollTime < STATIC_FADE_IN_DURATION then
                alpha = frame.scrollTime / STATIC_FADE_IN_DURATION;
            end

            -- Fade out near end (applies to both modes)
            local fadeStart = FadeStart();
            if frame.scrollTime >= fadeStart then
                local fadeProgress = (frame.scrollTime - fadeStart) /
                                    (db.scrollSpeed - fadeStart);
                alpha = alpha * (1 - fadeProgress);
            end

            frame:SetAlpha(alpha);

            i = i + 1;
        end
    end

    -- Queued messages take the places of expired lines
    if overflowQueue[1] then DrainQueue(); end
end

-- Start live preview
local function StartLivePreview()
    livePreviewActive = true;
    livePreviewTimer = LIVE_PREVIEW_INTERVAL; -- Spawn one immediately
end

-- Stop live preview
local function StopLivePreview()
    livePreviewActive = false;
    livePreviewTimer = 0;
    -- Clear any preview messages, queued ones included
    for i = #overflowQueue, 1, -1 do
        if overflowQueue[i].isPreview then tremove(overflowQueue, i); end
    end
    local i = 1;
    while i <= #activeMessages do
        if activeMessages[i].isPreview then
            local frame = tremove(activeMessages, i);
            ReleaseMessageFrame(frame);
        else
            i = i + 1;
        end
    end
end

-- Create the draggable preview area frame (one large frame covering the preview area)
local function CreatePreviewAreaFrame()
    if PreviewAreaFrame then return PreviewAreaFrame; end

    local frame = CreateFrame("Frame", "ScrollingLootPreviewArea", UIParent);
    frame:SetSize(380, db.scrollDistance + 60); -- Wide enough for text + glow, tall enough for scroll distance
    frame:SetFrameStrata("DIALOG");
    frame:SetFrameLevel(50);
    frame:EnableMouse(true);
    frame:SetMovable(true);
    frame:SetClampedToScreen(true);
    frame:Hide();

    -- Light blue hover highlight (covers the whole area)
    frame.highlight = frame:CreateTexture(nil, "BACKGROUND");
    frame.highlight:SetAllPoints();
    frame.highlight:SetColorTexture(0.2, 0.5, 0.8, 0.25);
    frame.highlight:Hide();

    -- Border (shows on hover)
    frame.border = frame:CreateTexture(nil, "BORDER");
    frame.border:SetPoint("TOPLEFT", -2, 2);
    frame.border:SetPoint("BOTTOMRIGHT", 2, -2);
    frame.border:SetColorTexture(0.3, 0.6, 1.0, 0.6);
    frame.border:Hide();

    -- Inner area (to create border effect)
    frame.inner = frame:CreateTexture(nil, "BORDER", nil, 1);
    frame.inner:SetAllPoints();
    frame.inner:SetColorTexture(0, 0, 0, 0);
    frame.inner:Hide();

    -- Hover handlers
    frame:SetScript("OnEnter", function(self)
        self.highlight:Show();
        self.border:Show();
        self.inner:Show();
        SetCursor("Interface\\CURSOR\\UI-Cursor-Move");
    end);

    frame:SetScript("OnLeave", function(self)
        if not self.isDragging then
            self.highlight:Hide();
            self.border:Hide();
            self.inner:Hide();
        end
        SetCursor(nil);
    end);

    -- Drag handlers
    frame:RegisterForDrag("LeftButton");

    frame:SetScript("OnDragStart", function(self)
        self.isDragging = true;
        self.highlight:Show();
        self.border:Show();
        self.inner:Show();
        -- Store initial position and offsets for delta-based movement
        self.dragStartLeft = self:GetLeft();
        self.dragStartTop = self:GetTop();
        self.dragStartOffsetX = db.startOffsetX;
        self.dragStartOffsetY = db.startOffsetY;
        self:StartMoving();
    end);

    -- Real-time update while dragging (delta-based to avoid jitter)
    frame:SetScript("OnUpdate", function(self)
        if self.isDragging then
            local deltaX = self:GetLeft() - self.dragStartLeft;
            local deltaY = self:GetTop() - self.dragStartTop;
            db.startOffsetX = self.dragStartOffsetX + deltaX;
            db.startOffsetY = self.dragStartOffsetY + deltaY;
        end
    end);

    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing();
        self.isDragging = false;

        if not self:IsMouseOver() then
            self.highlight:Hide();
            self.border:Hide();
            self.inner:Hide();
        end

        -- Final delta calculation
        local deltaX = self:GetLeft() - self.dragStartLeft;
        local deltaY = self:GetTop() - self.dragStartTop;
        db.startOffsetX = self.dragStartOffsetX + deltaX;
        db.startOffsetY = self.dragStartOffsetY + deltaY;

        -- Round to nearest 5 for cleaner saved values
        db.startOffsetX = floor(db.startOffsetX / 5 + 0.5) * 5;
        db.startOffsetY = floor(db.startOffsetY / 5 + 0.5) * 5;
    end);

    PreviewAreaFrame = frame;
    return frame;
end

-- Update preview area frame position based on current db settings
local function UpdatePreviewAreaPosition()
    if not PreviewAreaFrame then return; end

    -- Use exact same coordinate calculation as messages do
    local screenWidth = GetScreenWidth() * UIParent:GetEffectiveScale();
    local screenHeight = GetScreenHeight() * UIParent:GetEffectiveScale();
    local centerX = screenWidth / 2;
    local centerY = screenHeight / 2;

    local x = centerX + db.startOffsetX;
    local y = centerY + db.startOffsetY;

    local frameWidth = 380;

    if db.staticMode and GrowSign() > 0 then
        -- Static mode growing up: items spawn at y and stack UPWARD
        -- Anchor from the bottom so the frame extends upward to contain all items
        PreviewAreaFrame:SetSize(frameWidth, 150);
        PreviewAreaFrame:ClearAllPoints();
        if db.textAlign == "center" then
            PreviewAreaFrame:SetPoint("BOTTOM", UIParent, "BOTTOMLEFT", x, y - 30);
        elseif db.textAlign == "right" then
            PreviewAreaFrame:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMLEFT", x + 25, y - 30);
        else
            PreviewAreaFrame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x - 25, y - 30);
        end
    elseif db.staticMode then
        -- Static mode: items spawn at y and stack DOWNWARD (negative Y)
        -- Anchor from TOPLEFT so frame extends downward to contain all items
        local staticHeight = 150; -- Enough for ~4 stacked items + padding for glow/background
        PreviewAreaFrame:SetSize(frameWidth, staticHeight);
        PreviewAreaFrame:ClearAllPoints();
        if db.textAlign == "center" then
            -- Center the frame horizontally around the target position
            PreviewAreaFrame:SetPoint("TOP", UIParent, "BOTTOMLEFT", x, y + 30);
        elseif db.textAlign == "right" then
            -- Right-align: frame extends leftward from target position
            PreviewAreaFrame:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", x + 25, y + 30);
        else
            -- Left-align (default): frame extends rightward from target position
            PreviewAreaFrame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x - 25, y + 30);
        end
    else
        -- Scroll mode: frame covers the scroll distance
        PreviewAreaFrame:SetSize(frameWidth, db.scrollDistance + 60);
        PreviewAreaFrame:ClearAllPoints();
        if db.textAlign == "center" then
            -- Center the frame horizontally around the target position
            PreviewAreaFrame:SetPoint("BOTTOM", UIParent, "BOTTOMLEFT", x, y - 20);
        elseif db.textAlign == "right" then
            -- Right-align: frame extends leftward from target position
            PreviewAreaFrame:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMLEFT", x + 25, y - 20);
        else
            -- Left-align (default): frame extends rightward from target position
            PreviewAreaFrame:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x - 25, y - 20);
        end
    end
end

-- Show preview area frame
local function ShowPreviewArea()
    if not PreviewAreaFrame then
        CreatePreviewAreaFrame();
    end
    UpdatePreviewAreaPosition();
    PreviewAreaFrame:Show();
end

-- Hide preview area frame
local function HidePreviewArea()
    if PreviewAreaFrame then
        PreviewAreaFrame:Hide();
    end
end

--------------------------------------------------------------------------------
-- Fast Loot System
--------------------------------------------------------------------------------

local FastLootFrame = CreateFrame("Frame");
local fastLootDelay = 0;
-- Track when loot window is shown due to exception (master loot or full inventory)
-- When true, use default BoP popup instead of custom one
local usingDefaultLootBehavior = false;
-- Track which slot FastLoot last attempted to loot (for BoP confirmation)
local lastFastLootSlot = nil;

-- Check if player has at least one free inventory slot
local function HasFreeInventorySlot()
    local GetNumFreeSlots = C_Container and C_Container.GetContainerNumFreeSlots or GetContainerNumFreeSlots;
    for bag = 0, 4 do
        local freeSlots = GetNumFreeSlots(bag);
        if freeSlots and freeSlots > 0 then
            return true;
        end
    end
    return false;
end

-- Check if the open loot has an item (money, currency and empty loot need no bag space)
local LOOT_SLOT_TYPE_ITEM = Enum and Enum.LootSlotType and Enum.LootSlotType.Item or LOOT_SLOT_ITEM or 1;
local function LootHasItem()
    for i = 1, GetNumLootItems() do
        if GetLootSlotType(i) == LOOT_SLOT_TYPE_ITEM then
            return true;
        end
    end
    return false;
end

-- Perform fast looting of all items
-- The 0.3s throttle only guards against repeated LOOT_READY in one loot window.
-- Retries (skipThrottle) leave it untouched, and LOOT_CLOSED clears it: a stale
-- throttle made the next corpse's window hide with nothing looted.
local function DoFastLoot(skipThrottle)
    if skipThrottle or GetTime() - fastLootDelay >= 0.3 then
        if not skipThrottle then fastLootDelay = GetTime(); end
        -- Fast Loot is already gated by db.fastLoot check in event handler
        -- No need to check auto-loot CVar - addon setting takes precedence
        local lootMethod = C_PartyInfo and C_PartyInfo.GetLootMethod and C_PartyInfo.GetLootMethod();
        if lootMethod == 2 then
            -- Master loot enabled: only fast loot items below threshold
            local lootThreshold = GetLootThreshold();
            for i = GetNumLootItems(), 1, -1 do
                local _, _, _, _, quality, locked = GetLootSlotInfo(i);
                if quality and lootThreshold and quality < lootThreshold and not locked then
                    lastFastLootSlot = i;
                    LootSlot(i);
                end
            end
        else
            -- Normal loot: fast loot everything
            for i = GetNumLootItems(), 1, -1 do
                local _, _, _, _, _, locked = GetLootSlotInfo(i);
                if not locked then
                    lastFastLootSlot = i;
                    LootSlot(i);
                end
            end
        end
    end
end

-- Handle loot events
-- Forever uses this unchanged: its loot window also ends the loot session when
-- hidden, and LOOT_READY (looting) still comes before LOOT_OPENED (hiding).
local function FastLoot_OnEvent(self, event, ...)
    if event == "LOOT_CLOSED" then
        -- Reset state when loot window closes, so the next window loots at once
        usingDefaultLootBehavior = false;
        fastLootDelay = 0;
        return;
    end

    if not db.fastLoot then return; end

    -- SHIFT override: show loot window normally
    if IsShiftKeyDown() then
        usingDefaultLootBehavior = true;
        return;
    end

    if event == "LOOT_OPENED" then
        -- Reset throttle for new loot window so fast successive loots aren't blocked
        fastLootDelay = 0;

        -- Check if master loot has items to distribute
        local hasMasterLootItems = false;
        local lootMethod = C_PartyInfo and C_PartyInfo.GetLootMethod and C_PartyInfo.GetLootMethod();
        if lootMethod == 2 then
            local lootThreshold = GetLootThreshold();
            for i = 1, GetNumLootItems() do
                local _, _, _, _, quality = GetLootSlotInfo(i);
                if quality and lootThreshold and quality >= lootThreshold then
                    hasMasterLootItems = true;
                    break;
                end
            end
        end

        -- Check if inventory is full
        local inventoryFull = LootHasItem() and not HasFreeInventorySlot();

        -- If master loot items or inventory full, show loot window normally
        if hasMasterLootItems or inventoryFull then
            usingDefaultLootBehavior = true;
            return;
        end

        -- Safe to hide the loot frame
        usingDefaultLootBehavior = false;
        if LootFrame and LootFrame:IsShown() then
            LootFrame:Hide();
        end
    elseif event == "LOOT_READY" then
        DoFastLoot();
    elseif event == "LOOT_SLOT_CLEARED" then
        -- Retry after each slot clears (e.g. containers with multiple items)
        DoFastLoot(true);
    end
end

FastLootFrame:RegisterEvent("LOOT_OPENED");
FastLootFrame:RegisterEvent("LOOT_READY");
FastLootFrame:RegisterEvent("LOOT_SLOT_CLEARED");
FastLootFrame:RegisterEvent("LOOT_CLOSED");
FastLootFrame:SetScript("OnEvent", FastLoot_OnEvent);

--------------------------------------------------------------------------------
-- BoP Confirmation Frame (Enhanced)
--------------------------------------------------------------------------------

local BoPConfirmFrame = nil;
local BoPPreviewAreaFrame = nil;
local pendingBoPSlot = nil;

-- Create the BoP confirmation frame
local function CreateBoPConfirmFrame()
    if BoPConfirmFrame then return BoPConfirmFrame; end

    local frame = CreateFrame("Frame", "ScrollingLootBoPConfirmFrame", UIParent, "BackdropTemplate");
    frame:SetSize(280, 150);
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 100);
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 8, right = 8, top = 8, bottom = 8 }
    });
    frame:SetBackdropColor(0, 0, 0, 1);
    frame:SetFrameStrata("DIALOG");
    frame:SetFrameLevel(100);
    frame:SetMovable(true);
    frame:SetClampedToScreen(true);
    frame:EnableMouse(true);
    frame:Hide();

    -- Item icon
    frame.icon = frame:CreateTexture(nil, "ARTWORK");
    frame.icon:SetSize(36, 36);
    frame.icon:SetPoint("TOPLEFT", 15, -15);

    -- Item name
    frame.itemName = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge");
    frame.itemName:SetPoint("TOPLEFT", frame.icon, "TOPRIGHT", 10, -2);
    frame.itemName:SetPoint("RIGHT", frame, "RIGHT", -15, 0);
    frame.itemName:SetJustifyH("LEFT");
    frame.itemName:SetWordWrap(false);

    -- Warning text
    frame.warning = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight");
    frame.warning:SetPoint("TOPLEFT", frame.icon, "BOTTOMLEFT", 0, -10);
    frame.warning:SetPoint("RIGHT", frame, "RIGHT", -15, 0);
    frame.warning:SetJustifyH("LEFT");
    frame.warning:SetText("This item will bind to you when picked up.\nAre you sure you want to loot it?");
    frame.warning:SetTextColor(1, 0.82, 0);

    -- OK button
    frame.okButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate");
    frame.okButton:SetSize(80, 22);
    frame.okButton:SetPoint("BOTTOMRIGHT", frame, "BOTTOM", -5, 18);
    frame.okButton:SetText("Loot");
    frame.okButton:SetScript("OnClick", function()
        if pendingBoPSlot then
            ConfirmLootSlot(pendingBoPSlot);
            pendingBoPSlot = nil;
        end
        frame:Hide();
    end);

    -- Cancel button
    frame.cancelButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate");
    frame.cancelButton:SetSize(80, 22);
    frame.cancelButton:SetPoint("BOTTOMLEFT", frame, "BOTTOM", 5, 18);
    frame.cancelButton:SetText("Cancel");
    frame.cancelButton:SetScript("OnClick", function()
        pendingBoPSlot = nil;
        frame:Hide();
    end);

    -- ESC to close
    frame:SetScript("OnKeyDown", function(self, key)
        if key == "ESCAPE" then
            self:SetPropagateKeyboardInput(false);
            pendingBoPSlot = nil;
            self:Hide();
        else
            self:SetPropagateKeyboardInput(true);
        end
    end);

    BoPConfirmFrame = frame;
    return frame;
end

-- Update BoP frame position from saved settings
local function UpdateBoPFramePosition()
    if not BoPConfirmFrame then return; end

    local screenWidth = GetScreenWidth() * UIParent:GetEffectiveScale();
    local screenHeight = GetScreenHeight() * UIParent:GetEffectiveScale();
    local centerX = screenWidth / 2;
    local centerY = screenHeight / 2;

    BoPConfirmFrame:ClearAllPoints();
    BoPConfirmFrame:SetPoint("CENTER", UIParent, "BOTTOMLEFT",
        centerX + db.bopFrameOffsetX,
        centerY + db.bopFrameOffsetY);
end

-- Show BoP confirmation for an item
local function ShowBoPConfirmation(slot, itemName, itemIcon, itemQuality)
    if not BoPConfirmFrame then
        CreateBoPConfirmFrame();
    end

    pendingBoPSlot = slot;

    -- Set item info
    BoPConfirmFrame.icon:SetTexture(itemIcon);

    local r, g, b = GetQualityColor(itemQuality or 1);
    BoPConfirmFrame.itemName:SetText(itemName or "Unknown Item");
    BoPConfirmFrame.itemName:SetTextColor(r, g, b);

    UpdateBoPFramePosition();
    BoPConfirmFrame:Show();
    BoPConfirmFrame:SetFrameStrata("DIALOG");
    BoPConfirmFrame:Raise();
end

-- Show preview BoP frame (for options panel)
local function ShowBoPPreview()
    if not BoPConfirmFrame then
        CreateBoPConfirmFrame();
    end

    pendingBoPSlot = nil;

    -- Set preview item info
    BoPConfirmFrame.icon:SetTexture("Interface\\Icons\\INV_Sword_04");
    BoPConfirmFrame.itemName:SetText("[Preview Epic Sword]");
    local r, g, b = GetQualityColor(4); -- Epic
    BoPConfirmFrame.itemName:SetTextColor(r, g, b);

    UpdateBoPFramePosition();
    BoPConfirmFrame:Show();
end

-- Hide BoP frame
local function HideBoPFrame()
    if BoPConfirmFrame then
        BoPConfirmFrame:Hide();
        pendingBoPSlot = nil;
    end
end

-- Create draggable preview area for BoP frame
local function CreateBoPPreviewAreaFrame()
    if BoPPreviewAreaFrame then return BoPPreviewAreaFrame; end

    local frame = CreateFrame("Frame", "ScrollingLootBoPPreviewArea", UIParent);
    frame:SetSize(280, 150);
    frame:SetFrameStrata("DIALOG");
    frame:SetFrameLevel(150);
    frame:EnableMouse(true);
    frame:SetMovable(true);
    frame:SetClampedToScreen(true);
    frame:Hide();

    -- Light blue hover highlight
    frame.highlight = frame:CreateTexture(nil, "BACKGROUND");
    frame.highlight:SetAllPoints();
    frame.highlight:SetColorTexture(0.2, 0.5, 0.8, 0.25);
    frame.highlight:Hide();

    -- Border
    frame.border = frame:CreateTexture(nil, "BORDER");
    frame.border:SetPoint("TOPLEFT", -2, 2);
    frame.border:SetPoint("BOTTOMRIGHT", 2, -2);
    frame.border:SetColorTexture(0.3, 0.6, 1.0, 0.6);
    frame.border:Hide();

    -- Inner area
    frame.inner = frame:CreateTexture(nil, "BORDER", nil, 1);
    frame.inner:SetAllPoints();
    frame.inner:SetColorTexture(0, 0, 0, 0);
    frame.inner:Hide();

    -- Hover handlers
    frame:SetScript("OnEnter", function(self)
        self.highlight:Show();
        self.border:Show();
        self.inner:Show();
        SetCursor("Interface\\CURSOR\\UI-Cursor-Move");
    end);

    frame:SetScript("OnLeave", function(self)
        if not self.isDragging then
            self.highlight:Hide();
            self.border:Hide();
            self.inner:Hide();
        end
        SetCursor(nil);
    end);

    -- Drag handlers
    frame:RegisterForDrag("LeftButton");

    frame:SetScript("OnDragStart", function(self)
        self.isDragging = true;
        self.highlight:Show();
        self.border:Show();
        self.inner:Show();
        self:StartMoving();
    end);

    local function UpdateOffsetFromFrame(self)
        local screenWidth = GetScreenWidth() * UIParent:GetEffectiveScale();
        local screenHeight = GetScreenHeight() * UIParent:GetEffectiveScale();
        local centerX = screenWidth / 2;
        local centerY = screenHeight / 2;

        local left = self:GetLeft();
        local bottom = self:GetBottom();
        local width = self:GetWidth();
        local height = self:GetHeight();

        local frameCenterX = left + width / 2;
        local frameCenterY = bottom + height / 2;

        db.bopFrameOffsetX = frameCenterX - centerX;
        db.bopFrameOffsetY = frameCenterY - centerY;

        -- Update actual BoP frame position
        UpdateBoPFramePosition();
    end

    frame:SetScript("OnUpdate", function(self)
        if self.isDragging then
            UpdateOffsetFromFrame(self);
        end
    end);

    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing();
        self.isDragging = false;

        if not self:IsMouseOver() then
            self.highlight:Hide();
            self.border:Hide();
            self.inner:Hide();
        end

        UpdateOffsetFromFrame(self);

        -- Round to nearest 5
        db.bopFrameOffsetX = floor(db.bopFrameOffsetX / 5 + 0.5) * 5;
        db.bopFrameOffsetY = floor(db.bopFrameOffsetY / 5 + 0.5) * 5;
    end);

    BoPPreviewAreaFrame = frame;
    return frame;
end

-- Update BoP preview area position
local function UpdateBoPPreviewAreaPosition()
    if not BoPPreviewAreaFrame then return; end

    local screenWidth = GetScreenWidth() * UIParent:GetEffectiveScale();
    local screenHeight = GetScreenHeight() * UIParent:GetEffectiveScale();
    local centerX = screenWidth / 2;
    local centerY = screenHeight / 2;

    BoPPreviewAreaFrame:ClearAllPoints();
    BoPPreviewAreaFrame:SetPoint("CENTER", UIParent, "BOTTOMLEFT",
        centerX + db.bopFrameOffsetX,
        centerY + db.bopFrameOffsetY);
end

-- Show BoP preview area
local function ShowBoPPreviewArea()
    if not BoPPreviewAreaFrame then
        CreateBoPPreviewAreaFrame();
    end
    UpdateBoPPreviewAreaPosition();
    BoPPreviewAreaFrame:Show();
    ShowBoPPreview();
end

-- Hide BoP preview area
local function HideBoPPreviewArea()
    if BoPPreviewAreaFrame then
        BoPPreviewAreaFrame:Hide();
    end
    HideBoPFrame();
end

-- Hook the LOOT_BIND StaticPopup to use our custom frame
local originalLootBindOnShow = nil;

local function SetupBoPHook()
    if Compat.nativeBindConfirm then return; end
    if not StaticPopupDialogs or not StaticPopupDialogs["LOOT_BIND"] then
        return;
    end

    -- Store original OnShow if it exists
    originalLootBindOnShow = StaticPopupDialogs["LOOT_BIND"].OnShow;

    -- Hook StaticPopup_Show for LOOT_BIND
    hooksecurefunc("StaticPopup_Show", function(which, text_arg1, text_arg2, data)
        -- Only use custom popup when Fast Loot is enabled AND we're not in default behavior mode
        -- (default behavior = loot window shown due to master loot, full inventory, or SHIFT override)
        if which == "LOOT_BIND" and db.fastLoot and not usingDefaultLootBehavior then
            -- Hide the default popup
            StaticPopup_Hide("LOOT_BIND");

            -- Get the slot from LootFrame (or from FastLoot tracking)
            local slot = LootFrame.selectedSlot or lastFastLootSlot;
            if slot then
                local texture, item, quantity, currencyID, quality = GetLootSlotInfo(slot);
                ShowBoPConfirmation(slot, item, texture, quality);
            end
        end
    end);
end

--------------------------------------------------------------------------------
-- Options GUI (Ace3-Style)
--------------------------------------------------------------------------------

local OptionsFrame;

-- Put every setting back to its default (tables such as colors are copied)
local function ResetSettings()
    for key, value in pairs(DEFAULT_SETTINGS) do
        if type(value) == "table" then
            db[key] = {};
            for k, v in pairs(value) do
                db[key][k] = v;
            end
        else
            db[key] = value;
        end
    end
end

-- Backdrop templates
local FrameBackdrop = {
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 8, right = 8, top = 8, bottom = 8 }
};

local SliderBackdrop = {
    bgFile = "Interface\\Buttons\\UI-SliderBar-Background",
    edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
    tile = true, tileSize = 8, edgeSize = 8,
    insets = { left = 3, right = 3, top = 6, bottom = 6 }
};

local EditBoxBackdrop = {
    bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
    edgeFile = "Interface\\ChatFrame\\ChatFrameBackground",
    tile = true, edgeSize = 1, tileSize = 5,
};

local PaneBackdrop = {
    bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 3, right = 3, top = 5, bottom = 3 }
};

-- Create a slider widget (Ace3 style)
local function CreateSlider(parent, label, minVal, maxVal, step, width)
    local container = CreateFrame("Frame", nil, parent);
    container:SetSize(width or 200, 50);

    -- Label
    local labelText = container:CreateFontString(nil, "OVERLAY", "GameFontNormal");
    labelText:SetPoint("TOPLEFT");
    labelText:SetPoint("TOPRIGHT");
    labelText:SetJustifyH("CENTER");
    labelText:SetHeight(15);
    labelText:SetText(label);
    labelText:SetTextColor(1, 0.82, 0);

    -- Slider frame
    local slider = CreateFrame("Slider", nil, container, "BackdropTemplate");
    slider:SetOrientation("HORIZONTAL");
    slider:SetSize(width or 200, 15);
    slider:SetPoint("TOP", labelText, "BOTTOM", 0, -2);
    slider:SetBackdrop(SliderBackdrop);
    slider:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal");
    slider:SetMinMaxValues(minVal, maxVal);
    slider:SetValueStep(step or 1);
    slider:SetObeyStepOnDrag(true);

    -- Min/Max labels
    local lowText = slider:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall");
    lowText:SetPoint("TOPLEFT", slider, "BOTTOMLEFT", 2, 3);
    lowText:SetText(minVal);

    local highText = slider:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall");
    highText:SetPoint("TOPRIGHT", slider, "BOTTOMRIGHT", -2, 3);
    highText:SetText(maxVal);

    -- Editable value box
    local editBox = CreateFrame("EditBox", nil, container, "BackdropTemplate");
    editBox:SetAutoFocus(false);
    editBox:SetFontObject(GameFontHighlightSmall);
    editBox:SetPoint("TOP", slider, "BOTTOM", 0, -2);
    editBox:SetSize(60, 14);
    editBox:SetJustifyH("CENTER");
    editBox:EnableMouse(true);
    editBox:SetBackdrop(EditBoxBackdrop);
    editBox:SetBackdropColor(0, 0, 0, 0.5);
    editBox:SetBackdropBorderColor(0.3, 0.3, 0.3, 0.8);

    -- Wire up slider <-> editbox sync
    slider:SetScript("OnValueChanged", function(self, value)
        value = floor(value / step + 0.5) * step;
        editBox:SetText(value);
        if container.OnValueChanged then
            container:OnValueChanged(value);
        end
    end);

    editBox:SetScript("OnEnterPressed", function(self)
        local value = tonumber(self:GetText());
        if value then
            value = max(minVal, min(maxVal, value));
            slider:SetValue(value);
        end
        self:ClearFocus();
    end);

    editBox:SetScript("OnEscapePressed", function(self)
        self:SetText(floor(slider:GetValue() / step + 0.5) * step);
        self:ClearFocus();
    end);

    -- API
    container.slider = slider;
    container.editBox = editBox;
    container.labelText = labelText;

    function container:SetValue(value)
        slider:SetValue(value);
        editBox:SetText(floor(value / step + 0.5) * step);
    end

    function container:GetValue()
        return slider:GetValue();
    end

    function container:SetMinMax(newMin, newMax)
        slider:SetMinMaxValues(newMin, newMax);
        lowText:SetText(newMin);
        highText:SetText(newMax);
        -- Clamp current value if needed
        local currentVal = slider:GetValue();
        if currentVal < newMin then
            slider:SetValue(newMin);
        elseif currentVal > newMax then
            slider:SetValue(newMax);
        end
    end

    return container;
end

-- Create a checkbox widget (Ace3 style)
local function CreateCheckbox(parent, label, width)
    local container = CreateFrame("Frame", nil, parent);
    container:SetSize(width or 200, 24);

    local checkbox = CreateFrame("CheckButton", nil, container, "UICheckButtonTemplate");
    checkbox:SetPoint("LEFT");
    checkbox:SetSize(24, 24);

    local labelText = container:CreateFontString(nil, "OVERLAY", "GameFontHighlight");
    labelText:SetPoint("LEFT", checkbox, "RIGHT", 2, 0);
    labelText:SetText(label);

    checkbox:SetScript("OnClick", function(self)
        PlaySound(self:GetChecked() and 856 or 857);
        if container.OnValueChanged then
            container:OnValueChanged(self:GetChecked());
        end
    end);

    container.checkbox = checkbox;
    container.labelText = labelText;

    function container:SetValue(value)
        checkbox:SetChecked(value);
    end

    function container:GetValue()
        return checkbox:GetChecked();
    end

    return container;
end

-- Create a color swatch widget that opens the color picker
local function CreateColorSwatch(parent, label, width)
    local container = CreateFrame("Frame", nil, parent);
    container:SetSize(width or 200, 24);

    -- Color swatch button
    local swatch = CreateFrame("Button", nil, container);
    swatch:SetSize(20, 20);
    swatch:SetPoint("LEFT");

    -- Solid color fill (the main color display)
    local swatchColor = swatch:CreateTexture(nil, "BACKGROUND");
    swatchColor:SetPoint("TOPLEFT", 2, -2);
    swatchColor:SetPoint("BOTTOMRIGHT", -2, 2);
    swatchColor:SetColorTexture(1, 1, 1, 1);

    -- Border frame (dark outline around the color)
    local borderTop = swatch:CreateTexture(nil, "ARTWORK");
    borderTop:SetColorTexture(0.3, 0.3, 0.3, 1);
    borderTop:SetPoint("TOPLEFT", 0, 0);
    borderTop:SetPoint("TOPRIGHT", 0, 0);
    borderTop:SetHeight(2);

    local borderBottom = swatch:CreateTexture(nil, "ARTWORK");
    borderBottom:SetColorTexture(0.3, 0.3, 0.3, 1);
    borderBottom:SetPoint("BOTTOMLEFT", 0, 0);
    borderBottom:SetPoint("BOTTOMRIGHT", 0, 0);
    borderBottom:SetHeight(2);

    local borderLeft = swatch:CreateTexture(nil, "ARTWORK");
    borderLeft:SetColorTexture(0.3, 0.3, 0.3, 1);
    borderLeft:SetPoint("TOPLEFT", 0, 0);
    borderLeft:SetPoint("BOTTOMLEFT", 0, 0);
    borderLeft:SetWidth(2);

    local borderRight = swatch:CreateTexture(nil, "ARTWORK");
    borderRight:SetColorTexture(0.3, 0.3, 0.3, 1);
    borderRight:SetPoint("TOPRIGHT", 0, 0);
    borderRight:SetPoint("BOTTOMRIGHT", 0, 0);
    borderRight:SetWidth(2);

    -- Label
    local labelText = container:CreateFontString(nil, "OVERLAY", "GameFontHighlight");
    labelText:SetPoint("LEFT", swatch, "RIGHT", 6, 0);
    labelText:SetText(label);

    container.swatch = swatch;
    container.swatchColor = swatchColor;
    container.labelText = labelText;

    -- Current color storage
    container.r = 1;
    container.g = 1;
    container.b = 1;

    function container:SetColor(r, g, b)
        self.r = r;
        self.g = g;
        self.b = b;
        swatchColor:SetColorTexture(r, g, b, 1);
    end

    function container:GetColor()
        return self.r, self.g, self.b;
    end

    -- Track if we've hooked the OnHide
    local onHideHooked = false;

    -- Click handler to open color picker
    swatch:SetScript("OnClick", function()
        local info = {
            r = container.r,
            g = container.g,
            b = container.b,
            swatchFunc = function()
                local r, g, b = ColorPickerFrame:GetColorRGB();
                container:SetColor(r, g, b);
                if container.OnColorChanged then
                    container:OnColorChanged(r, g, b);
                end
            end,
            cancelFunc = function()
                local r, g, b = ColorPickerFrame:GetPreviousValues();
                container:SetColor(r, g, b);
                if container.OnColorChanged then
                    container:OnColorChanged(r, g, b);
                end
            end,
            hasOpacity = false,
        };
        ColorPickerFrame:SetupColorPickerAndShow(info);

        -- Notify that the color picker is open (for preview filtering). After the
        -- setup, so a picker switching from another swatch keeps this one's kind.
        if container.OnPickerOpened then
            container:OnPickerOpened();
        end

        -- Hook the OnHide once to detect when picker closes
        if not onHideHooked then
            onHideHooked = true;
            ColorPickerFrame:HookScript("OnHide", function()
                if container.OnPickerClosed then
                    container:OnPickerClosed();
                end
            end);
        end
    end);

    -- Highlight on hover (brighten border)
    swatch:SetScript("OnEnter", function(self)
        borderTop:SetColorTexture(0.6, 0.6, 0.4, 1);
        borderBottom:SetColorTexture(0.6, 0.6, 0.4, 1);
        borderLeft:SetColorTexture(0.6, 0.6, 0.4, 1);
        borderRight:SetColorTexture(0.6, 0.6, 0.4, 1);
    end);
    swatch:SetScript("OnLeave", function(self)
        borderTop:SetColorTexture(0.3, 0.3, 0.3, 1);
        borderBottom:SetColorTexture(0.3, 0.3, 0.3, 1);
        borderLeft:SetColorTexture(0.3, 0.3, 0.3, 1);
        borderRight:SetColorTexture(0.3, 0.3, 0.3, 1);
    end);

    return container;
end

-- Create a dropdown widget (Ace3 style)
local function CreateDropdown(parent, label, options, width)
    local container = CreateFrame("Frame", nil, parent);
    container:SetSize(width or 200, 50);

    -- Label
    local labelText = container:CreateFontString(nil, "OVERLAY", "GameFontNormal");
    labelText:SetPoint("TOPLEFT");
    labelText:SetPoint("TOPRIGHT");
    labelText:SetJustifyH("CENTER");
    labelText:SetHeight(15);
    labelText:SetText(label);
    labelText:SetTextColor(1, 0.82, 0);

    -- Dropdown frame (simple button-based)
    local dropdown = CreateFrame("Frame", nil, container, "BackdropTemplate");
    dropdown:SetSize(width or 200, 24);
    dropdown:SetPoint("TOP", labelText, "BOTTOM", 0, -2);
    dropdown:SetBackdrop(PaneBackdrop);
    dropdown:SetBackdropColor(0.1, 0.1, 0.1);
    dropdown:SetBackdropBorderColor(0.4, 0.4, 0.4);

    local selectedText = dropdown:CreateFontString(nil, "OVERLAY", "GameFontHighlight");
    selectedText:SetPoint("LEFT", 8, 0);
    selectedText:SetPoint("RIGHT", -24, 0);
    selectedText:SetJustifyH("LEFT");

    local expandButton = CreateFrame("Button", nil, dropdown);
    expandButton:SetSize(20, 20);
    expandButton:SetPoint("RIGHT", -2, 0);
    expandButton:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up");
    expandButton:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Down");
    expandButton:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD");

    -- Menu frame (no gap so mouse doesn't lose hover)
    local menuFrame = CreateFrame("Frame", nil, dropdown, "BackdropTemplate");
    menuFrame:SetBackdrop(PaneBackdrop);
    menuFrame:SetBackdropColor(0.1, 0.1, 0.1);
    menuFrame:SetBackdropBorderColor(0.4, 0.4, 0.4);
    menuFrame:SetPoint("TOP", dropdown, "BOTTOM", 0, 2); -- Overlap slightly to prevent gap
    menuFrame:SetFrameStrata("TOOLTIP");
    menuFrame:SetFrameLevel(200);
    menuFrame:Hide();

    local menuButtons = {};
    local buttonHeight = 20;
    local menuHeight = 4;

    for i, opt in ipairs(options) do
        local btn = CreateFrame("Button", nil, menuFrame);
        btn:SetSize((width or 200) - 6, buttonHeight);
        btn:SetPoint("TOPLEFT", 3, -2 - (i - 1) * buttonHeight);

        local btnText = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlight");
        btnText:SetPoint("LEFT", 4, 0);
        btnText:SetText(opt.text);

        local highlight = btn:CreateTexture(nil, "HIGHLIGHT");
        highlight:SetAllPoints();
        highlight:SetColorTexture(0.3, 0.3, 0.5, 0.5);

        btn:SetScript("OnClick", function()
            container.selectedValue = opt.value;
            selectedText:SetText(opt.text);
            menuFrame:Hide();
            PlaySound(856);
            if container.OnValueChanged then
                container:OnValueChanged(opt.value);
            end
        end);

        menuButtons[i] = btn;
        menuHeight = menuHeight + buttonHeight;
    end

    menuFrame:SetSize((width or 200), menuHeight + 4);

    local function ToggleMenu()
        if menuFrame:IsShown() then
            menuFrame:Hide();
        else
            menuFrame:Show();
        end
    end

    expandButton:SetScript("OnClick", ToggleMenu);
    dropdown:EnableMouse(true);
    dropdown:SetScript("OnMouseDown", ToggleMenu);

    -- Close menu when clicking elsewhere
    menuFrame:SetScript("OnShow", function()
        menuFrame:SetScript("OnUpdate", function()
            if not dropdown:IsMouseOver() and not menuFrame:IsMouseOver() then
                menuFrame:Hide();
            end
        end);
    end);

    menuFrame:SetScript("OnHide", function()
        menuFrame:SetScript("OnUpdate", nil);
    end);

    container.dropdown = dropdown;
    container.expandButton = expandButton;
    container.selectedText = selectedText;
    container.options = options;

    function container:SetValue(value)
        container.selectedValue = value;
        for _, opt in ipairs(options) do
            if opt.value == value then
                selectedText:SetText(opt.text);
                break;
            end
        end
    end

    function container:GetValue()
        return container.selectedValue;
    end

    return container;
end

-- Grey out a checkbox, color swatch or dropdown and stop it taking clicks
local function SetWidgetEnabled(widget, enabled)
    enabled = enabled and true or false;
    widget:SetAlpha(enabled and 1 or 0.5);
    for _, part in ipairs({ "checkbox", "swatch", "dropdown", "expandButton" }) do
        local child = rawget(widget, part);
        if type(child) == "table" then child:EnableMouse(enabled); end
    end
end

-- Hover tooltip for a widget's clickable part
local function AddTooltip(target, text)
    target.tooltipText = text;
    target:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
        GameTooltip:SetText(self.tooltipText, nil, nil, nil, nil, true);
        GameTooltip:Show();
    end);
    target:SetScript("OnLeave", function()
        GameTooltip:Hide();
    end);
end

-- Color swatch for one kind of line, stored in db[key]; while its picker is
-- open the live preview shows only that kind
local function CreateKindColorSwatch(parent, label, key, kind, tooltip)
    local swatch = CreateColorSwatch(parent, label, 200);
    swatch:SetColor(db[key].r, db[key].g, db[key].b);
    swatch.OnColorChanged = function(self, r, g, b)
        db[key].r, db[key].g, db[key].b = r, g, b;
    end;
    swatch.OnPickerOpened = function() colorPickerKind = kind; end;
    swatch.OnPickerClosed = function() colorPickerKind = nil; end;
    AddTooltip(swatch.swatch, tooltip);
    return swatch;
end

-- Create the main options frame
local function CreateOptionsFrame()
    if OptionsFrame then return OptionsFrame; end

    -- Main frame
    local frame = CreateFrame("Frame", "ScrollingLootOptionsFrame", UIParent, "BackdropTemplate");
    -- Three columns. The right edge stays where the old two-column window's was
    -- (250 right of center), so the default feed positions stay in view.
    frame:SetSize(720, 590);
    frame:SetPoint("CENTER", -110, 0);
    frame:SetBackdrop(FrameBackdrop);
    frame:SetBackdropColor(0, 0, 0, 1);
    frame:SetMovable(true);
    frame:EnableMouse(true);
    frame:SetToplevel(true);
    frame:SetFrameStrata("DIALOG");
    frame:SetFrameLevel(100);
    frame:Hide();

    -- Title bar
    local titleBg = frame:CreateTexture(nil, "OVERLAY");
    titleBg:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header");
    titleBg:SetTexCoord(0.31, 0.67, 0, 0.63);
    titleBg:SetPoint("TOP", 0, 12);
    titleBg:SetSize(200, 40);

    local titleText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal");
    titleText:SetPoint("TOP", titleBg, "TOP", 0, -14);
    titleText:SetText("ScrollingLoot Options");

    local titleBgL = frame:CreateTexture(nil, "OVERLAY");
    titleBgL:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header");
    titleBgL:SetTexCoord(0.21, 0.31, 0, 0.63);
    titleBgL:SetPoint("RIGHT", titleBg, "LEFT");
    titleBgL:SetSize(30, 40);

    local titleBgR = frame:CreateTexture(nil, "OVERLAY");
    titleBgR:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header");
    titleBgR:SetTexCoord(0.67, 0.77, 0, 0.63);
    titleBgR:SetPoint("LEFT", titleBg, "RIGHT");
    titleBgR:SetSize(30, 40);

    -- Make title draggable
    local titleArea = CreateFrame("Frame", nil, frame);
    titleArea:SetAllPoints(titleBg);
    titleArea:EnableMouse(true);
    titleArea:SetScript("OnMouseDown", function() frame:StartMoving(); end);
    titleArea:SetScript("OnMouseUp", function() frame:StopMovingOrSizing(); end);

    -- Close button
    local closeBtn = CreateFrame("Button", nil, frame, "UIPanelCloseButton");
    closeBtn:SetPoint("TOPRIGHT", -5, -5);

    -- Content area
    local content = CreateFrame("Frame", nil, frame);
    content:SetPoint("TOPLEFT", 20, -30);
    content:SetPoint("BOTTOMRIGHT", -20, 50);

    -- Left column - General Settings
    local leftCol = CreateFrame("Frame", nil, content);
    leftCol:SetPoint("TOPLEFT");
    leftCol:SetSize(220, 420);

    local generalLabel = leftCol:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge");
    generalLabel:SetPoint("TOPLEFT");
    generalLabel:SetText("General Settings");
    generalLabel:SetTextColor(1, 0.82, 0);

    local yOffset = -25;

    -- Enabled checkbox
    local enabledCheckbox = CreateCheckbox(leftCol, "Enable ScrollingLoot", 200);
    enabledCheckbox:SetPoint("TOPLEFT", 0, yOffset);
    enabledCheckbox:SetValue(db.enabled);
    enabledCheckbox.OnValueChanged = function(self, value)
        db.enabled = value;
    end;
    yOffset = yOffset - 30;

    -- Show quantity checkbox
    local quantityCheckbox = CreateCheckbox(leftCol, "Show Stack Counts", 200);
    quantityCheckbox:SetPoint("TOPLEFT", 0, yOffset);
    quantityCheckbox:SetValue(db.showQuantity);
    quantityCheckbox.OnValueChanged = function(self, value)
        db.showQuantity = value;
    end;
    yOffset = yOffset - 30;

    -- Show background checkbox
    local bgCheckbox = CreateCheckbox(leftCol, "Show Background", 200);
    bgCheckbox:SetPoint("TOPLEFT", 0, yOffset);
    bgCheckbox:SetValue(db.showBackground);
    bgCheckbox.OnValueChanged = function(self, value)
        db.showBackground = value;
    end;
    yOffset = yOffset - 30;

    -- Fast loot checkbox
    local fastLootCheckbox = CreateCheckbox(leftCol, "Fast Loot (hide window)", 200);
    fastLootCheckbox:SetPoint("TOPLEFT", 0, yOffset);
    fastLootCheckbox:SetValue(db.fastLoot);
    fastLootCheckbox.OnValueChanged = function(self, value)
        db.fastLoot = value;
        -- Show/hide BoP preview based on Fast Loot state (Forever uses the game's prompt)
        if Compat.nativeBindConfirm then return; end
        if value then
            ShowBoPPreviewArea();
        else
            HideBoPPreviewArea();
        end
    end;
    if Compat.nativeBindConfirm then
        fastLootCheckbox.checkbox.tooltipText = "Auto-loot items instantly and hide the loot window.\nHold SHIFT while looting to show the window normally.";
    else
        fastLootCheckbox.checkbox.tooltipText = "Auto-loot items instantly and hide the loot window.\nBind-on-Pickup confirmations show item icon and name.\nHold SHIFT while looting to show the window normally.";
    end
    fastLootCheckbox.checkbox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
        GameTooltip:SetText(self.tooltipText, nil, nil, nil, nil, true);
        GameTooltip:Show();
    end);
    fastLootCheckbox.checkbox:SetScript("OnLeave", function()
        GameTooltip:Hide();
    end);
    yOffset = yOffset - 35;

    -- Background opacity slider
    local bgOpacitySlider = CreateSlider(leftCol, "Background Opacity", 0, 100, 5, 200);
    bgOpacitySlider:SetPoint("TOPLEFT", 0, yOffset);
    bgOpacitySlider:SetValue(db.backgroundOpacity * 100);
    bgOpacitySlider.OnValueChanged = function(self, value)
        db.backgroundOpacity = value / 100;
    end;
    yOffset = yOffset - 55;

    -- Forward declare glowQualityDropdown so checkbox can reference it
    local glowQualityDropdown;

    -- Glow effect checkbox
    local glowCheckbox = CreateCheckbox(leftCol, "Glow Effect", 200);
    glowCheckbox:SetPoint("TOPLEFT", 0, yOffset);
    glowCheckbox:SetValue(db.glowEnabled);
    glowCheckbox.OnValueChanged = function(self, value)
        db.glowEnabled = value;
        -- Grey out glow quality dropdown when disabled
        if glowQualityDropdown then
            if value then
                glowQualityDropdown:SetAlpha(1);
                glowQualityDropdown.dropdown:EnableMouse(true);
            else
                glowQualityDropdown:SetAlpha(0.5);
                glowQualityDropdown.dropdown:EnableMouse(false);
            end
        end
    end;
    glowCheckbox.checkbox.tooltipText = "Show a glowing effect around the item icon.";
    glowCheckbox.checkbox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
        GameTooltip:SetText(self.tooltipText, nil, nil, nil, nil, true);
        GameTooltip:Show();
    end);
    glowCheckbox.checkbox:SetScript("OnLeave", function()
        GameTooltip:Hide();
    end);
    yOffset = yOffset - 30;

    -- Glow min quality dropdown
    local glowQualityOptions = {};
    for i = 0, 5 do
        tinsert(glowQualityOptions, { value = i, text = QUALITY_COLORS[i].name });
    end
    glowQualityDropdown = CreateDropdown(leftCol, "Glow Min Quality", glowQualityOptions, 200);
    glowQualityDropdown:SetPoint("TOPLEFT", 0, yOffset);
    glowQualityDropdown:SetValue(db.glowMinQuality);
    glowQualityDropdown.OnValueChanged = function(self, value)
        db.glowMinQuality = value;
    end;
    -- Initialize greyed state
    if not db.glowEnabled then
        glowQualityDropdown:SetAlpha(0.5);
        glowQualityDropdown.dropdown:EnableMouse(false);
    end
    yOffset = yOffset - 55;

    -- Min quality dropdown
    local qualityOptions = {};
    for i = 0, 5 do
        tinsert(qualityOptions, { value = i, text = QUALITY_COLORS[i].name });
    end
    local qualityDropdown = CreateDropdown(leftCol, "Notifications Min Quality", qualityOptions, 200);
    qualityDropdown:SetPoint("TOPLEFT", 0, yOffset);
    qualityDropdown:SetValue(db.minQuality);
    qualityDropdown.OnValueChanged = function(self, value)
        db.minQuality = value;
    end;
    yOffset = yOffset - 55;

    -- Max messages slider
    local maxMsgSlider = CreateSlider(leftCol, "Max Simultaneous Messages", 1, 20, 1, 200);
    maxMsgSlider:SetPoint("TOPLEFT", 0, yOffset);
    maxMsgSlider:SetValue(db.maxMessages);
    maxMsgSlider.OnValueChanged = function(self, value)
        db.maxMessages = value;
    end;

    -- Right column - Appearance & Animation
    local rightCol = CreateFrame("Frame", nil, content);
    rightCol:SetPoint("TOPLEFT", 240, 0);
    rightCol:SetSize(220, 350);

    local appearLabel = rightCol:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge");
    appearLabel:SetPoint("TOPLEFT");
    appearLabel:SetText("Appearance");
    appearLabel:SetTextColor(1, 0.82, 0);

    yOffset = -25;

    -- Icon size slider
    local iconSlider = CreateSlider(rightCol, "Icon Size", 12, 48, 2, 200);
    iconSlider:SetPoint("TOPLEFT", 0, yOffset);
    iconSlider:SetValue(db.iconSize);
    iconSlider.OnValueChanged = function(self, value)
        db.iconSize = value;
    end;
    yOffset = yOffset - 55;

    -- Font size slider
    local fontSlider = CreateSlider(rightCol, "Font Size", 8, 32, 1, 200);
    fontSlider:SetPoint("TOPLEFT", 0, yOffset);
    fontSlider:SetValue(db.fontSize);
    fontSlider.OnValueChanged = function(self, value)
        db.fontSize = value;
    end;
    yOffset = yOffset - 55;

    -- Text alignment dropdown
    local alignOptions = {
        { value = "left", text = "Left" },
        { value = "center", text = "Center" },
        { value = "right", text = "Right" },
    };
    local alignDropdown = CreateDropdown(rightCol, "Text Alignment", alignOptions, 200);
    alignDropdown:SetPoint("TOPLEFT", 0, yOffset);
    alignDropdown:SetValue(db.textAlign);
    alignDropdown.OnValueChanged = function(self, value)
        db.textAlign = value;
        UpdatePreviewAreaPosition();
    end;
    alignDropdown.dropdown.tooltipText = "Left: notifications anchored to left edge.\nCenter: notifications centered on screen.\nRight: notifications anchored to right edge.";
    alignDropdown.dropdown:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
        GameTooltip:SetText(self.tooltipText, nil, nil, nil, nil, true);
        GameTooltip:Show();
    end);
    alignDropdown.dropdown:SetScript("OnLeave", function()
        GameTooltip:Hide();
    end);
    yOffset = yOffset - 55;

    -- Animation section
    local animLabel = rightCol:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge");
    animLabel:SetPoint("TOPLEFT", 0, yOffset);
    animLabel:SetText("Animation");
    animLabel:SetTextColor(1, 0.82, 0);
    yOffset = yOffset - 25;

    -- Forward declare sliders so staticModeCheckbox can reference them
    local fadeSlider;
    local distSlider;
    local growDropdown;

    -- Static mode checkbox
    local staticModeCheckbox = CreateCheckbox(rightCol, "Static Mode (no scrolling)", 200);
    staticModeCheckbox:SetPoint("TOPLEFT", 0, yOffset);
    staticModeCheckbox:SetValue(db.staticMode);
    staticModeCheckbox.OnValueChanged = function(self, value)
        db.staticMode = value;
        -- Grey out Scroll Distance when static mode is enabled
        if distSlider then
            if value then
                distSlider.slider:SetAlpha(0.5);
                distSlider.slider:EnableMouse(false);
                distSlider.editBox:SetAlpha(0.5);
                distSlider.editBox:EnableMouse(false);
                distSlider.labelText:SetAlpha(0.5);
            else
                distSlider.slider:SetAlpha(1);
                distSlider.slider:EnableMouse(true);
                distSlider.editBox:SetAlpha(1);
                distSlider.editBox:EnableMouse(true);
                distSlider.labelText:SetAlpha(1);
            end
        end
        -- Growth direction applies to static mode only
        if growDropdown then SetWidgetEnabled(growDropdown, value); end
        -- Update preview area size/position for the new mode
        UpdatePreviewAreaPosition();
    end;
    staticModeCheckbox.checkbox.tooltipText = "Items appear in place and fade out without scrolling upward.";
    staticModeCheckbox.checkbox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
        GameTooltip:SetText(self.tooltipText, nil, nil, nil, nil, true);
        GameTooltip:Show();
    end);
    staticModeCheckbox.checkbox:SetScript("OnLeave", function()
        GameTooltip:Hide();
    end);
    yOffset = yOffset - 30;

    -- Growth direction (static mode)
    local growOptions = {
        { value = "down", text = "Down (new lines below)" },
        { value = "up", text = "Up (new lines above)" },
    };
    growDropdown = CreateDropdown(rightCol, "Static Growth Direction", growOptions, 200);
    growDropdown:SetPoint("TOPLEFT", 0, yOffset);
    growDropdown:SetValue(db.growDirection == "up" and "up" or "down");
    growDropdown.OnValueChanged = function(self, value)
        db.growDirection = value;
        UpdatePreviewAreaPosition();
    end;
    AddTooltip(growDropdown.dropdown, "Static mode only.\nDown: new lines appear below older ones.\nUp: new lines appear above older ones, so the feed grows upward from its position.");
    SetWidgetEnabled(growDropdown, db.staticMode);
    yOffset = yOffset - 55;

    -- Scroll speed slider (renamed label based on mode would be nice but keeping simple)
    local speedSlider = CreateSlider(rightCol, "Display Duration (seconds)", 1, 10, 0.5, 200);
    speedSlider:SetPoint("TOPLEFT", 0, yOffset);
    speedSlider:SetValue(db.scrollSpeed);
    speedSlider.OnValueChanged = function(self, value)
        db.scrollSpeed = value;
        -- Update fadeSlider max to be scrollSpeed - 0.5
        if fadeSlider then
            local newMax = value - 0.5;
            fadeSlider:SetMinMax(0.5, newMax);
            -- Clamp fade start time if needed
            if db.fadeStartTime > newMax then
                db.fadeStartTime = newMax;
            end
        end
    end;
    yOffset = yOffset - 55;

    -- Fade start slider (max is scrollSpeed - 0.5)
    fadeSlider = CreateSlider(rightCol, "Fade Start Time (seconds)", 0.5, db.scrollSpeed - 0.5, 0.5, 200);
    fadeSlider:SetPoint("TOPLEFT", 0, yOffset);
    fadeSlider:SetValue(db.fadeStartTime);
    fadeSlider.OnValueChanged = function(self, value)
        db.fadeStartTime = value;
    end;
    yOffset = yOffset - 55;

    -- Scroll distance slider
    distSlider = CreateSlider(rightCol, "Scroll Distance (pixels)", 50, 400, 10, 200);
    distSlider:SetPoint("TOPLEFT", 0, yOffset);
    distSlider:SetValue(db.scrollDistance);
    distSlider.OnValueChanged = function(self, value)
        db.scrollDistance = value;
        -- Update preview area size to match new scroll distance
        UpdatePreviewAreaPosition();
    end;
    -- Grey out if static mode is already enabled
    if db.staticMode then
        distSlider.slider:SetAlpha(0.5);
        distSlider.slider:EnableMouse(false);
        distSlider.editBox:SetAlpha(0.5);
        distSlider.editBox:EnableMouse(false);
        distSlider.labelText:SetAlpha(0.5);
    end
    yOffset = yOffset - 55;

    -- Hover pause checkbox
    local hoverCheckbox = CreateCheckbox(rightCol, "Hover to Pause + Tooltip", 200);
    hoverCheckbox:SetPoint("TOPLEFT", 0, yOffset);
    hoverCheckbox:SetValue(db.hoverTooltips);
    hoverCheckbox.OnValueChanged = function(self, value)
        db.hoverTooltips = value and true or false;
        ApplyHoverSetting();
    end;
    hoverCheckbox.checkbox.tooltipText = "Hovering a notification pauses the feed and shows the item's tooltip.\nClicks still pass through to the game world.";
    hoverCheckbox.checkbox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
        GameTooltip:SetText(self.tooltipText, nil, nil, nil, nil, true);
        GameTooltip:Show();
    end);
    hoverCheckbox.checkbox:SetScript("OnLeave", function()
        GameTooltip:Hide();
    end);

    -- Third column - kinds of notification, each with its own color
    local typesCol = CreateFrame("Frame", nil, content);
    typesCol:SetPoint("TOPLEFT", 480, 0);
    typesCol:SetSize(220, 350);

    local typesLabel = typesCol:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge");
    typesLabel:SetPoint("TOPLEFT");
    typesLabel:SetText("Categories");
    typesLabel:SetTextColor(1, 0.82, 0);

    yOffset = -25;

    -- Sub-options (indented) follow their category's checkbox
    local moneyColorSwatch, coinIconsCheckbox, honorColorSwatch, skillColorSwatch, questColorSwatch;
    local function SyncCategoryStates()
        SetWidgetEnabled(moneyColorSwatch, db.showMoney);
        SetWidgetEnabled(coinIconsCheckbox, db.showMoney);
        SetWidgetEnabled(honorColorSwatch, db.showHonor);
        SetWidgetEnabled(skillColorSwatch, db.showSkillUps);
        SetWidgetEnabled(questColorSwatch, db.showQuestItems);
    end

    -- Money
    local moneyCheckbox = CreateCheckbox(typesCol, "Show Money Pickups", 200);
    moneyCheckbox:SetPoint("TOPLEFT", 0, yOffset);
    moneyCheckbox:SetValue(db.showMoney);
    moneyCheckbox.OnValueChanged = function(self, value)
        db.showMoney = value and true or false;
        SyncCategoryStates();
    end;
    AddTooltip(moneyCheckbox.checkbox, "Display gold, silver, and copper pickups as scrolling notifications.");
    yOffset = yOffset - 30;

    moneyColorSwatch = CreateKindColorSwatch(typesCol, "Money Text Color", "moneyColor", "money",
        "Click to choose the color for money pickups.");
    moneyColorSwatch:SetPoint("TOPLEFT", 20, yOffset);
    yOffset = yOffset - 30;

    coinIconsCheckbox = CreateCheckbox(typesCol, "Coin Icons", 180);
    coinIconsCheckbox:SetPoint("TOPLEFT", 20, yOffset);
    coinIconsCheckbox:SetValue(db.coinIcons);
    coinIconsCheckbox.OnValueChanged = function(self, value)
        db.coinIcons = value and true or false;
    end;
    AddTooltip(coinIconsCheckbox.checkbox, "Show money amounts with gold, silver and copper coin icons instead of g, s and c.");
    yOffset = yOffset - 30;

    -- Honor
    local honorCheckbox = CreateCheckbox(typesCol, "Show Honor Points", 200);
    honorCheckbox:SetPoint("TOPLEFT", 0, yOffset);
    honorCheckbox:SetValue(db.showHonor);
    honorCheckbox.OnValueChanged = function(self, value)
        db.showHonor = value and true or false;
        SyncCategoryStates();
    end;
    AddTooltip(honorCheckbox.checkbox, "Display honor point gains as scrolling notifications.");
    yOffset = yOffset - 30;

    honorColorSwatch = CreateKindColorSwatch(typesCol, "Honor Text Color", "honorColor", "honor",
        "Click to choose the color for honor point notifications.");
    honorColorSwatch:SetPoint("TOPLEFT", 20, yOffset);
    yOffset = yOffset - 30;

    -- Skill-ups
    local skillCheckbox = CreateCheckbox(typesCol, "Show Skill Ups", 200);
    skillCheckbox:SetPoint("TOPLEFT", 0, yOffset);
    skillCheckbox:SetValue(db.showSkillUps);
    skillCheckbox.OnValueChanged = function(self, value)
        db.showSkillUps = value and true or false;
        ResetSkillTracking();
        SyncCategoryStates();
    end;
    AddTooltip(skillCheckbox.checkbox, "Show skill increases, such as Mining 189 or Swords 218. More increases of the same skill update its line.");
    yOffset = yOffset - 30;

    skillColorSwatch = CreateKindColorSwatch(typesCol, "Skill Up Text Color", "skillColor", "skill",
        "Click to choose the color for skill increases.");
    skillColorSwatch:SetPoint("TOPLEFT", 20, yOffset);
    yOffset = yOffset - 30;

    -- Quest items
    local questCheckbox = CreateCheckbox(typesCol, "Show Quest Items", 200);
    questCheckbox:SetPoint("TOPLEFT", 0, yOffset);
    questCheckbox:SetValue(db.showQuestItems);
    questCheckbox.OnValueChanged = function(self, value)
        db.showQuestItems = value and true or false;
        SyncCategoryStates();
    end;
    AddTooltip(questCheckbox.checkbox, "Always show quest items in their own color, whatever the minimum quality.\nUnchecked, quest items are not shown.");
    yOffset = yOffset - 30;

    questColorSwatch = CreateKindColorSwatch(typesCol, "Quest Item Text Color", "questItemColor", "quest",
        "Click to choose the color for quest items.");
    questColorSwatch:SetPoint("TOPLEFT", 20, yOffset);
    yOffset = yOffset - 30;

    SyncCategoryStates();

    -- New appearance mark (Forever, which has an appearance collection)
    local newLookCheckbox;
    if Compat.IsNewAppearance then
        newLookCheckbox = CreateCheckbox(typesCol, "Mark New Appearances", 200);
        newLookCheckbox:SetPoint("TOPLEFT", 0, yOffset);
        newLookCheckbox:SetValue(db.showNewAppearances);
        newLookCheckbox.OnValueChanged = function(self, value)
            db.showNewAppearances = value and true or false;
        end;
        AddTooltip(newLookCheckbox.checkbox, "Adds the transmog icon to looted gear whose appearance this character can collect and has not collected yet.");
    end

    -- Bottom buttons
    local closeButton = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate");
    closeButton:SetSize(100, 22);
    closeButton:SetPoint("BOTTOMRIGHT", -20, 15);
    closeButton:SetText("Close");
    closeButton:SetScript("OnClick", function()
        frame:Hide();
    end);

    local resetBtn = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate");
    resetBtn:SetSize(100, 22);
    resetBtn:SetPoint("BOTTOMLEFT", 20, 15);
    resetBtn:SetText("Reset Defaults");
    -- Show the current settings in every widget (after a reset)
    local function SyncWidgets()
        enabledCheckbox:SetValue(db.enabled);
        quantityCheckbox:SetValue(db.showQuantity);
        bgCheckbox:SetValue(db.showBackground);
        moneyCheckbox:SetValue(db.showMoney);
        moneyColorSwatch:SetColor(db.moneyColor.r, db.moneyColor.g, db.moneyColor.b);
        coinIconsCheckbox:SetValue(db.coinIcons);
        honorCheckbox:SetValue(db.showHonor);
        honorColorSwatch:SetColor(db.honorColor.r, db.honorColor.g, db.honorColor.b);
        skillCheckbox:SetValue(db.showSkillUps);
        skillColorSwatch:SetColor(db.skillColor.r, db.skillColor.g, db.skillColor.b);
        questCheckbox:SetValue(db.showQuestItems);
        questColorSwatch:SetColor(db.questItemColor.r, db.questItemColor.g, db.questItemColor.b);
        SyncCategoryStates();
        fastLootCheckbox:SetValue(db.fastLoot);
        if newLookCheckbox then newLookCheckbox:SetValue(db.showNewAppearances); end
        bgOpacitySlider:SetValue(db.backgroundOpacity * 100);
        glowCheckbox:SetValue(db.glowEnabled);
        glowQualityDropdown:SetValue(db.glowMinQuality);
        glowQualityDropdown:SetAlpha(db.glowEnabled and 1 or 0.5);
        glowQualityDropdown.dropdown:EnableMouse(db.glowEnabled and true or false);
        qualityDropdown:SetValue(db.minQuality);
        maxMsgSlider:SetValue(db.maxMessages);
        iconSlider:SetValue(db.iconSize);
        fontSlider:SetValue(db.fontSize);
        alignDropdown:SetValue(db.textAlign);
        staticModeCheckbox:SetValue(db.staticMode);
        growDropdown:SetValue(db.growDirection == "up" and "up" or "down");
        SetWidgetEnabled(growDropdown, db.staticMode);
        speedSlider:SetValue(db.scrollSpeed);
        fadeSlider:SetValue(db.fadeStartTime);
        distSlider:SetValue(db.scrollDistance);
        -- Scroll Distance is greyed in static mode (Forever's default)
        local distAlpha = db.staticMode and 0.5 or 1;
        distSlider.slider:SetAlpha(distAlpha);
        distSlider.slider:EnableMouse(not db.staticMode);
        distSlider.editBox:SetAlpha(distAlpha);
        distSlider.editBox:EnableMouse(not db.staticMode);
        distSlider.labelText:SetAlpha(distAlpha);
        hoverCheckbox:SetValue(db.hoverTooltips);
        ApplyHoverSetting();
        ResetSkillTracking();
        -- Update preview area positions
        UpdatePreviewAreaPosition();
        UpdateBoPPreviewAreaPosition();
        UpdateBoPFramePosition();
    end
    frame.SyncWidgets = SyncWidgets;

    resetBtn:SetScript("OnClick", function()
        ResetSettings();
        SyncWidgets();
        print("|cff00ff00ScrollingLoot|r settings reset to defaults.");
    end);

    -- Live preview info text - big text at top center of screen with background
    local previewInfoFrame = CreateFrame("Frame", nil, UIParent, "BackdropTemplate");
    previewInfoFrame:SetPoint("TOP", UIParent, "TOP", 0, -50);
    previewInfoFrame:SetSize(500, 40);
    previewInfoFrame:SetFrameStrata("DIALOG");
    previewInfoFrame:SetBackdrop({
        bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
        edgeFile = "Interface\\ChatFrame\\ChatFrameBackground",
        edgeSize = 1,
    });
    previewInfoFrame:SetBackdropColor(0, 0, 0, 0.8);
    previewInfoFrame:SetBackdropBorderColor(0.3, 0.6, 1.0, 0.8);
    previewInfoFrame:Hide();

    local previewInfo = previewInfoFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge");
    previewInfo:SetPoint("CENTER");
    previewInfo:SetText("Hover over preview elements to reveal draggable areas");
    previewInfo:SetTextColor(1, 0.82, 0); -- Yellow/gold color
    previewInfo:SetFont(previewInfo:GetFont(), 16, "OUTLINE");

    -- OnShow/OnHide for live preview and draggable areas
    frame:SetScript("OnShow", function()
        StartLivePreview();
        ShowPreviewArea();
        previewInfoFrame:Show();
        -- Only show BoP preview if Fast Loot is enabled and the custom dialog is used
        if db.fastLoot and not Compat.nativeBindConfirm then
            ShowBoPPreviewArea();
        end
    end);

    frame:SetScript("OnHide", function()
        StopLivePreview();
        HidePreviewArea();
        HideBoPPreviewArea();
        previewInfoFrame:Hide();
    end);

    -- ESC to close
    tinsert(UISpecialFrames, "ScrollingLootOptionsFrame");

    OptionsFrame = frame;
    return frame;
end

-- Toggle options frame
local function ToggleOptionsFrame()
    if not OptionsFrame then
        CreateOptionsFrame();
    end

    if OptionsFrame:IsShown() then
        OptionsFrame:Hide();
    else
        OptionsFrame:Show();
    end
end

-- Open options frame (from the game's AddOns settings entry)
local function ShowOptionsFrame()
    if not OptionsFrame then
        CreateOptionsFrame();
    end
    OptionsFrame:Show();
end

--------------------------------------------------------------------------------
-- Event Handling
--------------------------------------------------------------------------------

-- Event handler
local function OnEvent(self, event, ...)
    if Compat.Accessible and (event == "CHAT_MSG_LOOT" or event == "CHAT_MSG_MONEY"
        or event == "CHAT_MSG_COMBAT_HONOR_GAIN" or event == "CHAT_MSG_SKILL") then
        local message = ...;
        if not Compat.Accessible(message) then return; end
    end
    if event == "CHAT_MSG_LOOT" then
        local message = ...;

        -- Only show items that enter YOUR inventory
        -- Uses localized LOOT_ITEM_SELF pattern (e.g., "You receive loot: %s" in English)
        -- This filters out: other players looting, items being rolled on, etc.
        if Compat.IsOwnLoot then
            if not Compat.IsOwnLoot(message) then return; end
        elseif not strmatch(message, LOOT_SELF_PATTERN) then
            return;
        end

        local itemLink, quantity = ParseLootMessage(message);
        if not itemLink then return; end

        -- Forever: skip pickups the loot window source already showed
        if Compat.ConsumeChatLoot and Compat.ConsumeChatLoot(itemLink) then return; end

        if Compat.EmitItem then
            Compat.EmitItem(itemLink, quantity, AddLootMessage);
        else
            local itemName, itemIcon, itemQuality = ParseItemLink(itemLink);
            if itemName and itemIcon then
                AddLootMessage(itemName, itemIcon, itemQuality or 1, quantity, itemLink);
            end
        end

    elseif event == "CHAT_MSG_MONEY" then
        -- Money looted - parse amount from chat message text
        if db.showMoney then
            local message = ...;
            local moneyAmount = ParseMoneyFromText(message);
            if moneyAmount and moneyAmount > 0
                and not (Compat.ConsumeChatMoney and Compat.ConsumeChatMoney(moneyAmount)) then
                AddMoneyMessage(moneyAmount, false);
            end
        end

    elseif event == "PLAYER_MONEY" then
        -- Track money changes (kept for potential future use)
        previousMoney = GetMoney();

    elseif event == "CHAT_MSG_COMBAT_HONOR_GAIN" then
        -- Honor gained
        if db.showHonor then
            local message = ...;
            local honor = ParseHonorMessage(message);
            if honor and honor > 0 then
                AddHonorMessage(honor, false);
            end
        end

    elseif event == "CHAT_MSG_SKILL" then
        -- "Your skill in Mining has increased to 189."
        if db.showSkillUps then
            OnSkillUpChat((...));
        end

    elseif event == "SKILL_LINES_CHANGED" then
        -- A skill's rank rose (also covers chat that Forever hides)
        if db.showSkillUps then
            ScanSkillLines(true);
        end

    elseif event == "ADDON_LOADED" then
        local loadedAddon = ...;
        if loadedAddon == addonName then
            -- Initialize saved variables
            if not ScrollingLootDB then
                ScrollingLootDB = {};
            end

            -- Migrate old anchorPoint setting to free-form X offset
            if ScrollingLootDB.anchorPoint then
                if ScrollingLootDB.anchorPoint == "LEFT" then
                    -- Convert LEFT anchor to negative offset
                    local oldOffset = ScrollingLootDB.startOffsetX or DEFAULT_SETTINGS.startOffsetX;
                    ScrollingLootDB.startOffsetX = -(oldOffset + 200);
                end
                ScrollingLootDB.anchorPoint = nil; -- Remove deprecated setting
            end

            -- Copy defaults for any missing values; a color table missing
            -- (or missing a field) gets the default for what is missing
            for key, value in pairs(DEFAULT_SETTINGS) do
                if type(value) == "table" then
                    if type(ScrollingLootDB[key]) ~= "table" then
                        ScrollingLootDB[key] = {};
                    end
                    for k, v in pairs(value) do
                        if ScrollingLootDB[key][k] == nil then
                            ScrollingLootDB[key][k] = v;
                        end
                    end
                elseif ScrollingLootDB[key] == nil then
                    ScrollingLootDB[key] = value;
                end
            end

            db = ScrollingLootDB;

            self:UnregisterEvent("ADDON_LOADED");
            print("|cff00ff00ScrollingLoot|r loaded. Type |cff00ffff/sloot|r for options.");
        end

    elseif event == "PLAYER_LOGIN" then
        -- Setup BoP confirmation hook
        SetupBoPHook();
        -- Forever: also read pickups from the loot window, in case chat text is hidden
        if Compat.StartLootWindowSource then
            Compat.StartLootWindowSource(AddLootMessage, function(amount)
                AddMoneyMessage(amount, false);
            end);
        end
        -- Forever: the game's AddOns settings entry opens the options window
        if Compat.RegisterSettingsLauncher then
            Compat.RegisterSettingsLauncher(ShowOptionsFrame);
        end
        -- Initialize money tracker for accurate delta calculation
        previousMoney = GetMoney();
        -- Skill ranks to compare against, when skill-ups are shown
        ResetSkillTracking();
    end
end

--------------------------------------------------------------------------------
-- Slash Commands
--------------------------------------------------------------------------------

local function SlashCommandHandler(msg)
    msg = msg and msg:lower():trim() or "";

    if msg == "" or msg == "options" or msg == "config" then
        ToggleOptionsFrame();

    elseif msg == "on" or msg == "enable" then
        db.enabled = true;
        print("|cff00ff00ScrollingLoot|r enabled.");

    elseif msg == "off" or msg == "disable" then
        db.enabled = false;
        print("|cff00ff00ScrollingLoot|r disabled.");

    elseif msg == "test" then
        AddLootMessage("[Test Epic Item]", "Interface\\Icons\\INV_Misc_Gem_01", 4, 1);
        AddLootMessage("[Test Rare Item]", "Interface\\Icons\\INV_Misc_Gem_02", 3, 5);
        AddLootMessage("[Test Uncommon Item]", "Interface\\Icons\\INV_Misc_Gem_03", 2, 1);
        if Compat.IsNewAppearance then
            AddLootMessageInternal("[Test New Appearance]", "Interface\\Icons\\INV_Helmet_01", 2, 1, false, nil, true);
        end
        AddLootMessageInternal("[Test Quest Item]", "Interface\\Icons\\INV_Misc_Note_01", 1, 1, false,
            nil, nil, true);

    elseif msg == "testskill" then
        -- Shown even with skill-ups turned off, so the look can be checked
        AddSkillMessage("Swords", 218, 43, true);
        AddSkillMessage("Mining", 189, 186, true);
        AddSkillMessage("Skinning", 228, 393, true);

    elseif msg == "testmoney" then
        AddMoneyMessage(12345, true);   -- 1g 23s 45c
        AddMoneyMessage(500, true);      -- 5s
        AddMoneyMessage(15, true);       -- 15c

    elseif msg == "testhonor" then
        AddHonorMessage(15, true);
        AddHonorMessage(50, true);
        AddHonorMessage(100, true);

    elseif msg == "reset" then
        ResetSettings();
        if OptionsFrame then
            OptionsFrame.SyncWidgets();
        else
            ApplyHoverSetting();
            ResetSkillTracking();
        end
        print("|cff00ff00ScrollingLoot|r settings reset to defaults.");

    elseif msg == "help" then
        print("|cff00ff00ScrollingLoot|r commands:");
        print("  |cff00ffff/sloot|r - Open options panel (with live preview)");
        print("  |cff00ffff/sloot test|r - Show test loot messages");
        print("  |cff00ffff/sloot testmoney|r - Show test money messages");
        print("  |cff00ffff/sloot testhonor|r - Show test honor messages");
        print("  |cff00ffff/sloot testskill|r - Show test skill-up messages");
        print("  |cff00ffff/sloot on/off|r - Enable/disable addon");
        print("  |cff00ffff/sloot reset|r - Reset to defaults");

    else
        print("|cff00ff00ScrollingLoot|r: Unknown command. Use |cff00ffff/sloot help|r for commands.");
    end
end

-- Register slash commands
SLASH_SCROLLINGLOOT1 = "/scrollingloot";
SLASH_SCROLLINGLOOT2 = "/sloot";
SlashCmdList["SCROLLINGLOOT"] = SlashCommandHandler;

-- Set up event handling
ScrollingLoot:SetScript("OnUpdate", OnUpdate);
ScrollingLoot:SetScript("OnEvent", OnEvent);
ScrollingLoot:RegisterEvent("CHAT_MSG_LOOT");
ScrollingLoot:RegisterEvent("CHAT_MSG_MONEY");
ScrollingLoot:RegisterEvent("PLAYER_MONEY");
ScrollingLoot:RegisterEvent("CHAT_MSG_COMBAT_HONOR_GAIN");
ScrollingLoot:RegisterEvent("CHAT_MSG_SKILL");
ScrollingLoot:RegisterEvent("SKILL_LINES_CHANGED");
ScrollingLoot:RegisterEvent("ADDON_LOADED");
ScrollingLoot:RegisterEvent("PLAYER_LOGIN");

-- Initialize db with defaults (will be overwritten on ADDON_LOADED)
db = DEFAULT_SETTINGS;

-- Initialize money tracker
previousMoney = GetMoney and GetMoney() or 0;
