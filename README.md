# PartyMap

See your party's quests on the World of Warcraft map.

PartyMap adds a small panel to the world map in **WoW Forever**. Tick a party member and their quests appear in their own color:

| Marker | Meaning |
|---|---|
| **!** | A quest they can pick up |
| **?** | A quest they can turn in |
| Icon on a colored disc | An objective they still need |

Hover over a marker for the quest, the player, its status and their progress. When several players have quests in one place, they share one marker with a colored dot for each player.

## Compatibility

| | |
|---|---|
| PartyMap | 0.1.1 |
| Game | WoW Forever 1.60.1 (interface 16001) only |
| Requires | [Questie](https://www.curseforge.com/wow/addons/questie) with QuestieDB. Developed against Questie 12.23.0. |

**0.1.1 has not yet been tested in the live game.** It passes simulated two-client tests, and runs against the complete Questie 12.23.0 Forever database.

## Install

Every party member who wants to share quests needs both addons.

1. Install **Questie** from CurseForge or its [GitHub releases](https://github.com/Questie/Questie/releases). Its download contains `Questie` and `QuestieDB`; you need both.
2. Download [PartyMap-0.1.1.zip](https://github.com/tiympc/PartyMap/releases/download/v0.1.1/PartyMap-0.1.1.zip) and unzip it.
3. Move the `PartyMap` folder into the Forever AddOns folder:
   - **Windows:** `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\`
   - **Mac:** `/Applications/World of Warcraft/_forever_/Interface/AddOns/`

   Create `Interface` and `AddOns` if they do not exist. The result must be `AddOns/PartyMap/PartyMap.toc`, not `AddOns/PartyMap-0.1.1/PartyMap/…`.
4. Restart the game. On the character screen, open **AddOns** and check that PartyMap, Questie and QuestieDB are enabled.

## Use

Join a party and open the world map. The panel is in the lower left corner. Click a name to show or hide that player's quests; click the title to fold the panel away. Your choices are remembered.

- You are always yellow. Your own markers are Questie's normal icons, so your checkbox is the same switch as "Show Map Icons" on Questie's map button.
- Party members are off until you tick them.
- **(no PartyMap)** means that player's addon has not answered. **(waiting)** means it is still loading.
- `/partymap` prints the sync status.

## Report a problem

1. Open the world map to the zone with the problem and type `/partymap report`.
2. After two seconds a window opens with the text selected. Press **Ctrl+C** (**Cmd+C** on a Mac) and paste it into your message.

The report has version numbers, sync status, quest numbers and positions, and any PartyMap errors. Players appear by color, not name. The addon cannot send it anywhere; you decide who gets it. After a `/reload` or logout, the latest report is also in `WTF/Account/<account>/SavedVariables/PartyMap.lua`, where your saved checkbox choices do include player names.

## Good to know

- Available quests come from each player's own Questie, so their Questie filters (low-level quests, dungeon quests and so on) decide what you see. PartyMap never guesses.
- Questie can also draw party members' objectives, uncolored and regardless of the PartyMap checkboxes. If you see such icons, turn off party objectives in Questie's options.
- Sharing works in parties of up to five and pauses in raids.
- Some quests have no known location in Questie's database and cannot be shown.
- PartyMap sends only quest numbers and progress counts, and only to your party.

## Development

The tests need `texlua` (part of TeX Live). The first also runs on plain Lua 5.2 or later.

```bash
texlua tests/run.lua
texlua tests/integration.lua "<folder with Questie and QuestieDB>"
tools/package.sh
```

## License

[MIT](LICENSE). PartyMap contains no code or artwork from other addons. It reads quest data and icons from the player's own copy of Questie, which has [its own license](https://github.com/Questie/Questie/blob/master/LICENSE.md). PartyMap is not affiliated with Questie or Blizzard Entertainment.
