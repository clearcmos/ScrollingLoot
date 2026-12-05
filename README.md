# ScrollingLoot

**ScrollingLoot** shows each item, money, honor and skill-up as a short notification with its icon, in a feed you can place anywhere on screen, so you do not have to read the chat log to see what you picked up.

Built for **WoW Forever**.

TBC Classic Anniversary is no longer supported. Version 1.2.2 is the last release for Anniversary and stays available there.

**Not yet tested in group dungeons, raids or battlegrounds.** ScrollingLoot works in the open world, solo or in a group, and in solo dungeons. Skill-ups inside dungeons, where the game hides skill-up chat text from addons, have not been tried yet.

- Pickups are also read from the loot window, so they still appear where the game hides loot chat text from addons. Each pickup is shown once.
- Forever's own loot toasts are unchanged. If they overlap with the feed, turn off the game's Show Item Toasts setting.
- The game's Options > AddOns > Scrolling Loot entry has a button that opens the options window.

![Options - Drag Frame](https://github.com/clearcmos/ScrollingLoot/blob/main/assets/image1.png?raw=true)

---

## Features

- **Floating notifications** - A compact static feed by default, where lines fade in place and the others slide over as one expires; or lines that scroll upward. Positionable anywhere on screen
- **Growth direction** - In the static feed, new lines appear below older ones (down) or above them (up), so the feed can grow upward from the bottom of the screen
- **Item icons** - Each notification includes the item's icon for quick recognition
- **Quality colors** - Text is colored by item rarity (grey, white, green, blue, purple, orange)
- **Stack counts** - Shows quantity for multi-item loots (e.g., "Wool Cloth x5")
- **Repeats add up** - Looting the same item again while its line is on screen adds to that line instead of opening a new one; gold and honor add up the same way
- **No lost lines** - When the feed is full, new pickups wait and appear as older lines expire, instead of pushing the oldest line out
- **Money notifications** - Gold, silver and copper pickups, with coin icons in the amount (or g, s and c) and a text color you choose
- **Honor notifications** - Honor point gains with faction PvP icons (Horde/Alliance) and a text color you choose
- **Skill-ups** - Optional (off by default): skill increases such as "Mining 189" or "Swords 218", with the skill's icon and a text color you choose. More increases of the same skill update its line
- **Quest items** - Quest items always show, whatever the minimum quality, in a text color you choose; or turn them off
- **New appearances** - Looted gear whose appearance you can collect and have not collected yet gets the transmog icon
- **Fast Loot mode** - Takes every item at once and hides the loot window (hold SHIFT to show it). The window still opens when your bags are full and there is an item to take, or when items are left for the master looter. Bind-on-pickup items use the game's own prompt
- **Drag-to-position** - Drag the preview area to place the notifications
- **Live preview** - Sample notifications show while the options window is open, so changes are visible as you make them. While a color picker is open, only that kind of notification is shown
- **Quality filter** - Hide low-quality items to reduce clutter
- **Optional background** - A dark background behind the text (on by default)
- **Glow effect** - Optional glowing highlight around item icons based on quality threshold
- **Hover to pause** - Hovering a notification pauses the feed and shows the item's tooltip; clicks pass through to the game world
- **Settings** - Icon size, font size, display duration, fade timing, and more

---

## Usage

Type `/sloot` to open the options panel. A blue highlighted area appears over the sample notifications; drag it to set where the notifications appear.

### Slash Commands

- `/sloot` - Open options panel
- `/sloot test` - Show test notifications
- `/sloot testmoney` - Show test money notifications
- `/sloot testhonor` - Show test honor notifications
- `/sloot testskill` - Show test skill-up notifications
- `/sloot help` - List the commands
- `/sloot on` - Enable addon
- `/sloot off` - Disable addon
- `/sloot reset` - Reset to defaults

---

## Configuration Options

**General Settings**
- Enable/Disable addon
- Show stack counts
- Show background behind text
- Fast Loot (hide window) - auto-loot and hide loot window; hold SHIFT to show normally
- Background opacity
- Glow effect toggle
- Glow minimum quality threshold
- Notifications minimum quality filter
- Max simultaneous messages

**Appearance**
- Icon size
- Font size
- Text alignment (Left, Center, Right)

**Animation**
- Static Mode (items fade in place without scrolling; on by default)
- Static growth direction (Down or Up; Static Mode only)
- Display duration (how long messages stay visible)
- Fade start time
- Scroll distance (disabled in Static Mode)
- Hover to pause + tooltip (on by default)

**Categories**
- Show money pickups, money text color, coin icons (on by default)
- Show honor points, honor text color
- Show skill-ups (off by default), skill-up text color
- Show quest items (on by default), quest item text color
- Mark new appearances (on by default)

**Position**
- Drag the preview area to set the position

---

## License

MIT License - Open source and free to use.

---

## Feedback & Issues

Found a bug or have a suggestion? Post a comment / message me on CurseForge, or open an issue on GitHub: https://github.com/clearcmos/ScrollingLoot
