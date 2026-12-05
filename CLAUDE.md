# ScrollingLoot - Development Guide

## Project Overview

**ScrollingLoot** is a WoW Forever addon that displays looted items, money, honor and skill-ups as animated text with icons near the center of the screen (similar to Diablo-style loot notifications). It began as a WoW Classic Anniversary addon, gained Forever support in v1.1.0, and is Forever only from v2.0.0.

### Key Files
- `ScrollingLoot.lua` - Main addon code (all logic in single file); its Anniversary paths (no adapter loaded) stay in the code and tests but no longer ship
- `ScrollingLoot.toc` - Forever manifest (interface 16001, `AllowLoadGameType: camelot`); loads `Compat_Forever.lua` before the shared source. From v2.0.0 the package is Forever only (user decision 2026-12-05): the Anniversary base TOC and `ScrollingLoot_Camelot.toc` were replaced by this one camelot base TOC, the LFG Expanded v2.0.0 layout, so Anniversary players stay on v1.2.2. A packager dry run reported `Game version: 1.60.1` only
- `Compat_Forever.lua` - Forever adapter: settings launcher, defaults, self-loot matching, restricted-message guards, asynchronous C_Item lookup and the loot window source
- `tests/forever.lua` - Standalone Lua adapter/event tests with frame stand-ins; excluded from packages
- `README.md` - Documentation and the source for the CurseForge description. A release upload does not change the project page; update its description (and summary, if needed) separately once the release is live
- Deployed to: `/mnt/data/games/World of Warcraft/_forever_/Interface/AddOns/ScrollingLoot/` only. Anniversary is no longer tested and its client is uninstalled (user, 2026-12-05). The `_anniversary_` folder that remains is a leftover: do not deploy there

### Features
- Scrolling loot notifications with item icons and quality-colored text
- **Money notifications**: Gold/silver/copper pickups with a coin icon; the amount uses inline coin icons (`coinIcons`, on by default, the game's `GOLD_AMOUNT_TEXTURE` format at the font size) or g/s/c; color `moneyColor`
- **Honor notifications**: Honor point gains with faction PvP icons (Horde/Alliance); color `honorColor`
- **Skill-ups** (`showSkillUps`, off by default; v2.0.0): "Mining 189" with the skill's icon; color `skillColor`. Repeats of one skill update its line to the newest rank
- **Quest items** (`showQuestItems`, on by default; v2.0.0): Quest class (12) or quest binding; they skip `minQuality` and use `questItemColor`. Off hides them
- **Growth direction** (`growDirection`, "down" by default; v2.0.0): static mode only; "up" stacks new lines above older ones from the feed's position. Feedback request (CurseForge, 2026-12-05), as were skill-ups, category colors, quest items and coin icons
- **New appearances** (`showNewAppearances`, on by default): transmog icon after looted gear with an appearance the character can collect and has not
- Ace3-style options GUI (`/sloot` command), three columns: General Settings, Appearance/Animation, Categories (money, honor, skill-up and quest item toggles with their color swatches, coin icons, new appearances)
- Live preview while configuring (auto-spawns test messages)
- **Repeats add up and lines queue** (v1.2.0, user confirmed in game on Forever 2026-11-05): a pickup of something already on screen adds to its line; past the maximum, new lines wait instead of pushing the oldest out
- **Hover to pause** (`hoverTooltips`, on by default): hovering a notification freezes the feed at full opacity and shows the item tooltip
- **Drag-to-position**: Blue highlighted areas appear over previews; drag to reposition in real-time
- **Fast Loot mode**: Loots every slot on `LOOT_READY` and hides the loot window (SHIFT shows it); the window stays open under master loot or when bags are full and the loot has an item
- **BoP confirmation (Anniversary code path, no longer shipped)**: Custom Bind-on-Pickup dialog shows item icon and name (replaces the generic popup when Fast Loot is enabled; Forever keeps the game's prompt)
- Optional background rectangle behind loot text (on by default on Forever, hybrid width: min 180px, max 320px)
- Configurable: icon/font size, scroll speed/distance, fade timing, quality filter, background toggle

### Architecture
- Uses object pooling for message frames
- OnUpdate-based animation (no XML AnimationGroups)
- Custom widget factory functions for sliders, checkboxes, dropdowns
- Draggable preview area frames for real-time positioning (loot notifications + BoP dialog)
- Messages store relative `stackOffsetY` (not absolute positions) so they follow when dragging. In static mode `PlaceNewMessage` puts a new line past the newest one and `OnUpdate` eases each line toward slot `GrowSign() * (index - 1) * StackSpacing()` (`STATIC_SLIDE_RATE`), so lines keep arrival order and close the gap an expired line leaves (v1.2.2). `GrowSign()` is -1 (down) or 1 (up, v2.0.0); growing up, the preview area is anchored by its bottom edge instead of its top. Scrolling lines keep their spawn offset
- Hover pause: message frames are motion-enabled and click-disabled (clicks reach the world), sized to icon plus text with 6px hit insets. `MessageFrame_OnEnter` sets `feedPaused`, which stops `OnUpdate` timers and holds alpha at 1; new loot, money and honor messages are queued (`QueueWhilePaused`) so the hovered line never moves or expires. `MessageFrame_OnLeave` resumes after 0.1s unless another line is hovered; static-mode lines restart their fade. Item lines carry `itemLink` for `GameTooltip:SetHyperlink` (`Compat.EmitItem` passes the link on Forever). `ApplyHoverSetting` turns motion off on every frame when the option is off
- Feed lines (`ShowMessage`): every loot, money, honor and skill message is a table (`kind`, `key`, `amount`, display fields; `quest` marks a quest item) drawn by `ApplyMessage`. A message whose `key` matches a visible line (`item:<item string>`, `money`, `honor`, `skill:<name>`) adds its amount to that line (a skill line takes the higher rank instead); static lines then restart their time (scrollTime back to the fade-in end), scrolling lines merge only before `FadeStart()`. Options-window samples and the `testmoney`/`testhonor` messages have no key and never merge; `/sloot test` items have one, so a second run adds to the first. Past `maxMessages`, messages wait in `overflowQueue` (merging there too) and `DrainQueue` shows them at the end of `OnUpdate` as lines expire
- Fast Loot system: `FastLootFrame` handles `LOOT_OPENED` (hide window) and `LOOT_READY` (auto-loot) events
- Fast Loot throttle (0.3s) guards only against repeated `LOOT_READY` in one window. It clears on `LOOT_CLOSED`, and `LOOT_SLOT_CLEARED` retries bypass it without refreshing it. Hiding the window ends the loot session, so a stale throttle used to hide the next corpse's window before anything was taken, and the corpse needed a second loot (fixed in v1.1.0; commit `bec17db`'s reset on `LOOT_OPENED` came too late)
- Full bags: `LOOT_OPENED` leaves the loot window up only when no bag slot is free and the loot has an item slot (`LootHasItem`), so empty and money-only loot stays hidden
- Skill-ups (v2.0.0) have two sources that guard each other against doubles: `CHAT_MSG_SKILL` (`SKILL_RANK_UP`, parsed by `TemplatePattern`; Forever marks it `SecretInChatMessagingLockdown`, so it is checked with `Compat.Accessible` first) and a rank rise on `SKILL_LINES_CHANGED` (`C_SkillInfo` on Forever, the `GetSkillLineInfo` globals on Anniversary). Whichever comes first shows it and records the rank in `skillRanks`, so the other finds no rise. A scan replaces `skillRanks` with the listed skills, so expanding a header later announces nothing; an empty read changes nothing. Skills under a header collapsed in the Skills window are not listed, so in a chat lockdown they have no source. Tracking is reset (and seeded without announcing) at login and when the option turns on. Icons: `SKILL_ICONS` by skill line ID, file IDs from Forever's SkillLine table (professions) and weapon skill spells (weapon skills, whose skill lines carry the generic 136235), each checked to exist in build 71309; `SKILL_ID_BY_NAME` maps English names for chat-only skills
- Quest items: `IsQuestItem` checks `C_Item.GetItemInfoInstant` class 12, then `GetItemInfo`'s bind type (`Enum.ItemBind.Quest`, 4), both in `pcall` with `Accessible` checks
- Options: `SetWidgetEnabled` greys a widget and stops its clicks; `SyncCategoryStates` greys each category's color (and coin icons) while the category is off; the growth dropdown greys outside static mode. `CreateKindColorSwatch` sets `colorPickerKind` while its picker is open, and `AddPreviewMessage` then shows only that kind. The window is 720 wide at `CENTER -110`, so its right edge stays 250 right of center, where the old 500-wide window's was, and the default feed position stays visible. Reset (button and `/sloot reset`) uses `ResetSettings` (copies color tables) and `frame.SyncWidgets`
- BoP confirmation: hooks `StaticPopup_Show("LOOT_BIND")` to show custom dialog with item icon/name (Anniversary path only)
- SavedVariables: `ScrollingLootDB`. At load, missing settings and missing fields of color tables get their defaults

### WoW Forever (from v1.1.0)

Started as a local experiment on 2026-10-31; packaged for release with v1.1.0.
From v1.1.0 to v1.2.2 one package served both games: Anniversary loaded the base
`ScrollingLoot.toc` and Forever loaded `ScrollingLoot_Camelot.toc`. From v2.0.0
the base TOC is the camelot TOC and the package is Forever only (see Key Files);
the BigWigs packager maps interface 16xxx to CurseForge's Forever game version.
The TOC loads `Compat_Forever.lua` before the shared source. Without the
adapter, the shared source follows the Anniversary path, which stays in the code
and tests but no longer ships. v1.1.0 labeled Forever support
"Experimental" in the TOC title, the Options > AddOns entry, the README and the
changelog; v1.2.0 dropped the label (user decision 2026-11-05). Solo dungeons and
open-world groups work (user report 2026-11-08). Group dungeon, raid and
battleground behavior is still untested, and the README says so without the technical reasons (user decision
2026-11-08). Untested gaps: group roll wins and master loot never pass through
the player's loot window, so where Forever hides loot chat they have no source;
battleground honor is chat only. v2.0.0's features were tried in game in the open
world (user, 2026-12-05); skill-ups inside dungeons, where only the skill list
source works, are untested.

Forever defaults: static feed, five messages, 22px icons, 14px text, four-second
duration and a dark background. Native loot toasts are unchanged.

Options (2026-11-04, user request for the old live preview): Forever uses the same
custom options window as Anniversary (`CreateOptionsFrame`), with its live sample
feed and draggable position area. It replaced an earlier native Settings page,
because the game's settings panel (920x724, centered) covers the feed's default
position. The only Forever difference in the window is that Fast Loot never shows
the custom bind-on-pickup preview. `Compat.RegisterSettingsLauncher` adds an
Options > AddOns entry (a canvas category) whose button closes the game's panel
and opens the window.

Restored on 2026-11-04 (user request: restore what Forever does not already do):

- Fast Loot runs unchanged on Forever (off by default; saved settings are kept).
  Forever's loot window, like Anniversary's, calls `CloseLoot()` when hidden, and
  Fast Loot already loots on `LOOT_READY` before hiding the window on
  `LOOT_OPENED`.
- The custom bind-on-pickup dialog stays off (`Compat.nativeBindConfirm`): Forever's
  own `LOOT_BIND` prompt already names the item in its quality color and is
  driven by the bind event, not the loot window.
- Loot window source (`Compat_Forever.lua`): Forever can hide loot and money chat
  text from addons. Pickups are also recorded from the loot window: slots
  requested through `LootSlot` (hooked) confirm when the slot clears or the bag
  count rises; with auto loot, every cleared slot counts; money comes from the
  `GetMoney()` change after a money slot is taken. A record shows at once during
  `C_ChatInfo.InChatMessagingLockdown()`, otherwise after 1.5s unless a readable
  chat message for the same item ID or amount arrives. Records and readable chat
  messages cancel each other in either order within 4s (`ConsumeChatLoot`,
  `ConsumeChatMoney`). The adapter registers its loot events at load so it runs
  before Fast Loot's `LOOT_READY` handler.
- Forever item links color by quality name (`|cnIQ1:|Hitem:...`), not hex
  (`|cffffffff|Hitem:...`), so `ParseLootMessage` matches `|c[^|]+`. Before
  v1.2.1 it matched only hex: on Forever every chat pickup was dropped and shown
  1.5s late by the loot window source. The tests' item links use the Forever form.
- Battleground honor still has only the chat source.

Run `luac5.1 -p ScrollingLoot.lua Compat_Forever.lua` and `lua5.1 tests/forever.lua`.
The 43 tests cover merging repeated pickups, static lines sliding into the gap an expired line leaves, the overflow queue, `testhonor` lines not merging, hover pause (tooltip, held pickups, resume), async item lookup, message ownership, restricted input, Fast
Loot event order, a corpse opened within the throttle of the previous one, the
full-bags window rule (kept only when the loot has an item), the
loot window source and its duplicate suppression (both
arrival orders, lockdown and hidden chat), money, the settings launcher, the
options window's live preview without the bind-on-pickup preview, the new
appearance mark, growth direction (both ways, sliding down), coin icons and the
money color, quest items (class, binding, minimum quality, off), skill-ups (off
by default, chat, list rise, no doubles either way, hidden chat text that would
parse, collapsed headers, empty list, icons), category greying, reset copying
colors, and Anniversary defaults, Fast Loot events, bind dialog and name-only
skill list. A hidden string is a plain string that `issecretvalue` flags, so a
missing event guard is caught even where the parser would accept the text. They
do not validate rendering, the real event order in the client, or Blizzard's
runtime restrictions. The frame stand-ins intentionally do not emulate every UI
method.

Test installs: copy the packaged folder (`ScrollingLoot.toc`, `ScrollingLoot.lua`,
`Compat_Forever.lua`, `LICENSE.md`) into the Forever client's
`Interface/AddOns/ScrollingLoot/`, unchanged. A new or renamed TOC file is only
picked up after a client restart, not a `/reload`. `.pkgmeta` excludes `tests/`.
To check a package locally without uploading, run the BigWigs packager's
`release.sh -d -z -t <repo> -r <outdir>` from outside the repo.

### Slash Commands
- `/sloot` - Open options GUI (live preview + drag-to-position active)
- `/sloot test` - Show test loot messages
- `/sloot testmoney` - Show test money messages
- `/sloot testhonor` - Show test honor messages
- `/sloot testskill` - Show test skill-up messages (shown even with skill-ups off)
- `/sloot on/off` - Enable/disable
- `/sloot reset` - Reset to defaults
- `/sloot help` - Show commands

### Development Workflow

See the `wow-dev` skill for the standard development workflow (test, version, commit, deploy).

### Manual Zip (Deprecated - use CI/CD instead)

```bash
cd ~/git/mine && \
rm -f ~/ScrollingLoot-*.zip && \
zip -r ~/ScrollingLoot-$(grep "## Version:" ScrollingLoot/ScrollingLoot.toc | cut -d' ' -f3 | tr -d '\r').zip \
    ScrollingLoot/ScrollingLoot.toc ScrollingLoot/Compat_Forever.lua ScrollingLoot/ScrollingLoot.lua ScrollingLoot/LICENSE.md
```



## WoW API Reference

For WoW Forever API documentation, patterns, and development workflow, use the `wow-dev` skill (Forever flavor).
