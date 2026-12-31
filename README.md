# PartyMap

See your party's quests.

PartyMap adds a small panel to the world map in **WoW Forever**. Tick a party member and their quests appear in their own color:

| Marker | Meaning |
|---|---|
| **!** | A quest they can pick up ([see below](#available-quests)) |
| **?** | A quest they can turn in |
| Colored disc | An objective they still need |
| Small colored dot under one of your own markers | They are on the same quest as you |

Hover over a marker for the quest, the player, its status and their progress. On a shared quest your own progress is listed first. When several players have quests in one place, they share one marker with a colored dot for each player.

**Click** a marker for the quest's details, including quests you do not have. If it holds several quests, click again for the next one. **Shift-click** while typing a message to link the quest in chat. Clicking never accepts, abandons or changes a quest.

## Compatibility

| | |
|---|---|
| PartyMap | 0.3.0 |
| Game | WoW Forever 1.60.1 (interface 16001) only |
| Requires | Nothing else. [Questie](https://github.com/Questie/Questie/releases) is optional. |

An earlier version worked in a live two-player session. **The changes in 0.3.0 have only passed simulated tests so far.**

## Install

Every party member who wants to share quests needs PartyMap 0.2.0 or later. Versions 0.1.x cannot share with it. Installing the same version is best.

1. Download [PartyMap-0.3.0.zip](https://github.com/tiympc/PartyMap/releases/download/v0.3.0/PartyMap-0.3.0.zip) and unzip it.
2. Move the `PartyMap` folder into the Forever AddOns folder:
   - **Windows:** `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\`
   - **Mac:** `/Applications/World of Warcraft/_forever_/Interface/AddOns/`

   Create `Interface` and `AddOns` if they do not exist. The result must be `AddOns/PartyMap/PartyMap.toc`, not `AddOns/PartyMap-0.3.0/PartyMap/…`.
3. Restart the game. On the character screen, open **AddOns** and check that PartyMap is enabled.

To update, close the game, delete the old `PartyMap` folder and install the new one the same way. Your choices are kept.

## Use

Join a party and open the world map. The panel is in the lower left corner. Click a name to show or hide that player's quests; click the title to fold the panel away. Your choices are remembered.

- Party members are off until you tick them. Only other players are listed. Your own quests already have markers, from the game or Questie, and PartyMap leaves those as they are.
- **(no PartyMap)** means that player's addon has not answered. **(waiting)** means it is still loading. **(version)** means one of you has to update.
- `/partymap` prints the sync status.

## Report a problem

1. Open the world map to the zone with the problem and type `/partymap report`.
2. After two seconds a window opens with the text selected. Press **Ctrl+C** (**Cmd+C** on a Mac) and paste it into your message.

The report has version numbers, sync status, quest numbers and positions, and any PartyMap errors. Players appear by color, not name. The addon cannot send it anywhere; you decide who gets it. After a `/reload` or logout, the latest report is also in `WTF/Account/<account>/SavedVariables/PartyMap.lua`, where your saved checkbox choices do include player names.

## Available quests

Forever's own map covers the quests in your log, but guides report that it does not show quests you have yet to pick up. PartyMap shares every available quest the game does report, which may be few or none.

If a player also has Questie, PartyMap shares the available quests from their Questie too. Everyone else in the party sees those without installing Questie. PartyMap never guesses what someone could pick up.

## Good to know

- A marker that would cover another one moves to the nearest free spot, so it can sit slightly beside the real place.
- If you and a party member are at different steps of a quest, or need different objectives, they keep their own marker.
- Clicking opens the game's quest link window and not the quest log. Opening the log from an addon can make Forever block parts of the map during combat.
- PartyMap shows the positions the game gives for each quest, usually one point per area and not every single spawn.
- A quest without a position from the game cannot be shown. If all are missing, check that quest guidance is turned on in the game's options.
- Sharing works in parties of up to five and pauses in raids.
- PartyMap sends only quest numbers, progress counts and quest positions, and only to your party. It never sends where you are.

## Development

The tests need `texlua` (part of TeX Live). The first also runs on plain Lua 5.2 or later. The second checks the optional Questie support.

```bash
texlua tests/run.lua
texlua tests/integration.lua "<folder with Questie and QuestieDB>"
tools/package.sh
```

## License

[MIT](LICENSE). PartyMap contains no code or artwork from other addons. If Questie is installed, PartyMap reads that copy's data, which has [its own license](https://github.com/Questie/Questie/blob/master/LICENSE.md). PartyMap is not affiliated with Questie or Blizzard Entertainment.
