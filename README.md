# PartyMap

See your party's quests.

PartyMap adds a small panel to the world map in **WoW Forever**. Tick a party member and their accepted quests appear in their own color:

| Marker | Meaning |
|---|---|
| **?** | A quest they can turn in |
| Small colored diamond | An objective they still need on a quest you do not share |
| Larger colored diamond next to one of your own markers | They are on the same quest as you |

Hover over a marker for the quest, the player, its status and their progress. The quest's title has the game's usual difficulty color for your level, from gray for trivial to red for very hard. On a shared quest your own progress is listed first. When several players have quests in one place, they share one marker with a colored diamond for each player. Quest markers are never round, so they do not look like the dots that show where players are.

**Click** a marker for the quest's details, including quests you do not have. If it holds several quests, click again for the next one. **Shift-click** while typing a message to link the quest in chat. Clicking never accepts, abandons or changes a quest.

## Compatibility

| | |
|---|---|
| PartyMap | 0.1.1 |
| Game | WoW Forever 1.60.1 (interface 16001) only |
| Requires | Nothing else. [Questie](https://github.com/Questie/Questie/releases) is optional. |

An earlier test version worked in a live two-player session. **The newest changes have only passed simulated tests so far.**

## Install

Every party member who wants to share quests needs PartyMap. Installing the same version is best.

1. Download PartyMap from [CurseForge](https://www.curseforge.com/wow/addons/partymap) and unzip it.
2. Move the `PartyMap` folder into the Forever AddOns folder:
   - **Windows:** `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\`
   - **Mac:** `/Applications/World of Warcraft/_forever_/Interface/AddOns/`

   Create `Interface` and `AddOns` if they do not exist. The result must be `AddOns/PartyMap/PartyMap.toc`, not `AddOns/PartyMap-0.1.1/PartyMap/…`.
3. Restart the game. On the character screen, open **AddOns** and check that PartyMap is enabled.

To update, close the game, delete the old `PartyMap` folder and install the new one the same way. Your choices are kept.

## Use

Join a party and open the world map. The panel is in the lower left corner. Click a name to show or hide that player's quests; click the title to fold the panel away. Your choices are remembered.

- Party members are off until you tick them. Only other players are listed. Your own quests already have markers, from the game or Questie, and PartyMap leaves those as they are.
- **Share** appears beside a player whose PartyMap has not answered. It opens your chat box with an invitation for the party already written. Press Enter to send it, or change or close it first. PartyMap never sends chat messages itself.
- **(waiting)** means it is still loading. **(version)** means one of you has to update.
- `/partymap` prints the sync status.

## Report a problem

1. Open the world map to the zone with the problem and type `/partymap report`.
2. A window opens with the text selected. Press **Ctrl+C** (**Cmd+C** on a Mac) and paste it into your message.

The report has version numbers, sync status, quest numbers and positions, and any PartyMap errors. Players appear by color, not name. The addon cannot send it anywhere; you decide who gets it. After a `/reload` or logout, the latest report is also in `WTF/Account/<account>/SavedVariables/PartyMap.lua`, where your saved checkbox choices do include player names.

## Good to know

- PartyMap shows only quests a party member has accepted: what they still need and what they can turn in. It does not share quests they could pick up. If you use Questie, its own available quest markers stay exactly as they are.
- A marker that would cover another one moves to the nearest free spot, so it can sit slightly beside the real place.
- If you and a party member are at different steps of a quest, or need different objectives, they keep their own marker.
- Clicking opens the game's quest link window and not the quest log. Opening the log from an addon can make Forever block parts of the map during combat.
- PartyMap shows the positions the game gives for each quest, usually one point per area and not every single spawn.
- A quest without a position from the game cannot be shown. If all are missing, check that quest guidance is turned on in the game's options.
- Sharing works in parties of up to five and pauses in raids.
- PartyMap sends only quest numbers, progress counts and quest positions, and only to your party. It never sends where you are.

## Development

The tests run on `texlua` (part of TeX Live) or plain Lua 5.2 or later.

```bash
texlua tests/run.lua
tools/package.sh
```

## License

[MIT](LICENSE). PartyMap contains no code or artwork from other addons. If Questie is installed, PartyMap looks at where its icons are so that it does not cover them. PartyMap is not affiliated with Questie or Blizzard Entertainment.
