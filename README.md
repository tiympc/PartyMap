# PartyMap

**Open your map. Quest together.**

### [Download PartyMap 0.1.1](https://github.com/tiympc/PartyMap/releases/download/v0.1.1/PartyMap-0.1.1.zip)

See your party's quests at a glance.

No more asking party members what quests they're on or checking your quest log one quest at a time.

PartyMap displays your party's quests directly on your world map. Each party member has their own color and a simple checkbox. Tick it to show their quests. Turn it off anytime.

* **Diamonds:** Quest objectives.
* **Larger diamonds:** Quests you share.
* **Question marks:** Quests ready to turn in.

Hover to compare progress. Click to view quest details.

**Share zone/dungeon quests:** One click shares your quests in that zone or dungeon with your party, even if they don't have PartyMap.

## Designed to be simple.

No setup, complicated menus, accounts or external servers. Just install, join a party, open your map and tick who you want to see.

## Requirements

* WoW Forever 1.60.1.
* PartyMap installed by each participating player.

To report an issue, type `/partymap report`.

## Install

Every party member who wants to share quests needs PartyMap. Installing the same version is best.

1. [Download PartyMap](https://github.com/tiympc/PartyMap/releases/download/v0.1.1/PartyMap-0.1.1.zip) and unzip it.
2. Move the `PartyMap` folder into the Forever AddOns folder:
   - **Windows:** `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\`
   - **Mac:** `/Applications/World of Warcraft/_forever_/Interface/AddOns/`

   Create `Interface` and `AddOns` if they do not exist. The result must be `AddOns/PartyMap/PartyMap.toc`, not `AddOns/PartyMap-0.1.1/PartyMap/…`.
3. Restart the game. On the character screen, open **AddOns** and check that PartyMap is enabled.

To update, close the game, delete the old `PartyMap` folder and install the new one the same way. Your choices are kept.

## Use

Join a party and open the world map. The panel is in the lower left corner. Click a name to show or hide that player's quests; click the title to fold the panel away. Your choices are remembered.

- Party members are off until you tick them. Only other players are listed. Your own quests already have markers, and PartyMap leaves those as they are.
- **(no PartyMap)** means that player's addon has not answered. **(waiting)** means it is still loading. **(version)** means one of you has to update.
- **Share addon**, at the top right of the panel, invites your party to PartyMap. It is there from the start and disappears once everyone's PartyMap has answered. One click posts a short invitation in party chat, and the button is then locked for 10 seconds. PartyMap never posts in chat unless you click it.
- **Share zone quests**, at the bottom of the panel, shares every quest you have on the map you are looking at, or under that zone in your quest log, using the game's own quest sharing, so it also works for players without PartyMap. Inside a dungeon it shares your quests for that dungeon. Quests go out one at a time, because each opens a window for the others: the next one follows as soon as everyone has answered, or after 3 seconds. Someone who was busy gets that quest once more at the end. You can close the map while it runs. It leaves out quests the game does not let you share and quests everyone is known to have.
- `/partymap` prints the sync status.

## Report a problem

1. Open the world map to the zone with the problem and type `/partymap report`.
2. A window opens with the text selected. Press **Ctrl+C** (**Cmd+C** on a Mac) and paste it into your message.

The report has version numbers, sync status, quest numbers and positions, and any PartyMap errors. Players appear by color, not name. The addon cannot send it anywhere; you decide who gets it. After a `/reload` or logout, the latest report is also in `WTF/Account/<account>/SavedVariables/PartyMap.lua`, where your saved checkbox choices do include player names.

## Good to know

- PartyMap shows only quests a party member has accepted: what they still need and what they can turn in. It does not share quests they could pick up.
- When several players have quests in one place, they share one marker with a colored diamond for each player. If a marker holds several quests, click again for the next one.
- **Shift-click** a marker while typing a message to link the quest in chat. Clicking never accepts, abandons or changes a quest.
- Quest titles have the game's usual difficulty color for your level.
- A marker that would cover another one moves to the nearest free spot, so it can sit slightly beside the real place.
- If you and a party member are at different steps of a quest, or need different objectives, they keep their own marker.
- Clicking opens the game's quest link window and not the quest log. Opening the log from an addon can make Forever block parts of the map during combat.
- PartyMap shows the positions the game gives for each quest, usually one point per area and not every single spawn.
- A quest without a position from the game cannot be shown. If all are missing, check that quest guidance is turned on in the game's options.
- Sharing works in parties of up to five and pauses in raids.
- In the background, PartyMap sends only quest numbers, progress counts and quest positions, and only to your party. It never sends where you are.

## Development

The tests run on `texlua` (part of TeX Live) or plain Lua 5.2 or later.

```bash
texlua tests/run.lua
tools/package.sh
```

## License

[MIT](LICENSE). PartyMap contains no code or artwork from other addons. PartyMap is not affiliated with Blizzard Entertainment.
