# PartyMap

**Open your map. Quest together.**

### [Download PartyMap 0.1.16](https://github.com/tiympc/PartyMap/releases/download/v0.1.16/PartyMap-0.1.16.zip)

See your party's shared quests and progress at a glance, directly on your world map. No need to check quests one by one in your quest log.

If your party members have PartyMap, you'll see all their quests. If they don't, you'll still see the quests you share with them when they're nearby.

See how much of a zone or dungeon you've finished, and how far along your party members with PartyMap are.

**Bonus:** Share all eligible quests in a zone or dungeon with your entire party in one click, even if they don't have PartyMap.

**Requires:** WoW Forever 1.60.1.

To report an issue, type `/partymap report`.

Found a bug, have a suggestion, or noticed something incorrect? [Open an issue](https://github.com/tiympc/PartyMap/issues) or leave a comment on [CurseForge](https://www.curseforge.com/wow/addons/partymap). Diagnostic reports from `/partymap report` are especially helpful.

![See which quests each party member has, and how much of the zone you've finished.](https://raw.githubusercontent.com/tiympc/PartyMap/main/docs/screenshots/party-quests.png)

*See which quests each party member has, and how much of the zone you've finished.*

![Send your zone or dungeon quests to your whole party. They don't need PartyMap.](https://raw.githubusercontent.com/tiympc/PartyMap/main/docs/screenshots/share-quests.png)

*Send your zone or dungeon quests to your whole party. They don't need PartyMap.*

## Install

You can use PartyMap alone. Party members who install it too share all of their quests with you. Installing the same version is best.

1. [Download PartyMap](https://github.com/tiympc/PartyMap/releases/download/v0.1.16/PartyMap-0.1.16.zip) and unzip it.
2. Move the `PartyMap` folder into the Forever AddOns folder:
   - **Windows:** `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\`
   - **Mac:** `/Applications/World of Warcraft/_forever_/Interface/AddOns/`

   Create `Interface` and `AddOns` if they do not exist. The result must be `AddOns/PartyMap/PartyMap.toc`, not `AddOns/PartyMap-0.1.16/PartyMap/…`.
3. Restart the game. On the character screen, open **AddOns** and check that PartyMap is enabled.

To update, close the game, delete the old `PartyMap` folder and install the new one the same way.

## Use

Join a party and open the world map. The panel is in the lower left corner. Click a name to show or hide that player's quests; click the title to fold the panel away.

- Everyone is ticked when you join a party. Whoever you untick stays hidden as long as they are in your party. Only other players are listed. Your own quests already have markers, and PartyMap leaves those as they are.
- Without PartyMap on their side, you see the quests you both have and how far they are, because the game itself tells that to your quest log. The game does so only while they are near you. With PartyMap on their side, you see all of their quests, and PartyMap itself sends them to the whole party.
- **(no PartyMap)** means that player's addon has not answered. **(too far away)** means the same, and that the game tells nothing about their quests because they are not near you; the quests you both have come back when you are closer. **(waiting)** means it is still loading. **(version)** means one of you has to update.
- **Share addon**, at the top right of the panel, invites your party to PartyMap. It is there from the start and disappears once everyone's PartyMap has answered, or while the panel is folded. One click posts a short invitation in party chat, and the button is then locked for 10 seconds. PartyMap never posts in chat unless you click a share button.
- **Share zone quests**, at the bottom of the panel, shares every quest you have on the map you are looking at, or under that zone in your quest log (on a continent or the whole world: for the zone you are in). It goes by the map inside a dungeon too. It uses the game's own quest sharing, so it also works for players without PartyMap. Quests go out one at a time, because each opens a window for the others: the next one follows as soon as everyone has answered, or after 3 seconds. Someone who was busy gets that quest once more at the end. You can close the map while it runs. It leaves out dungeon quests, quests the game does not let you share and quests everyone is known to have. When nothing is left to share, the button is grey and says why.
- **Share dungeon quests** does the same for dungeon quests only, so a party that is there for the dungeon does not get the zone's quests too. It appears on the map of the zone with the dungeon's entrance, and inside the dungeon, where it shares only the quests for that dungeon, whatever map is open.
- When you share quests with either button and someone in your party has no PartyMap, one short line such as "Shared 5 quests via PartyMap" appears in party chat, so they know where the quests came from. It counts only quests that someone accepted, and does not appear if nobody accepted any. It comes once everyone has answered, at most 15 seconds after the last quest. It appears at most once a minute, and not while the game limits chat during a fight.
- **Zone quests: 62% done** is how much of the zone on the map you have finished yourself. In a dungeon it is about the dungeon. Point at it for the numbers, also for the dungeons in the zone. It counts only quests your character can do, and leaves out repeatable, seasonal and profession quests. The percentage next to a party member is how much of the same place they have finished. They need PartyMap 0.1.13 or newer for that, because the game does not tell it.
- **Quests you cannot take yet:** point at a party member's quest that you do not have, and PartyMap tells you what you still need, such as "Needs level 18" or "First do: A Dark Threat Looms". A gold **!** on the map shows where to pick up the next quest you need. These hints are still being checked against the live game, so some may be wrong. If one is, please report the quest's name and what PartyMap said. No hint does not mean that you can take the quest.
- `/partymap` prints the sync status.

## Report a problem

1. Open the world map to the zone with the problem and type `/partymap report`.
2. A window opens with the text selected. Press **Ctrl+C** (**Cmd+C** on a Mac) and paste it into your message.

The report has version numbers, sync status, quest numbers and positions, the map numbers of where you and your party are, whether they are near you, when you shared quests, which quests of the zone or dungeon you have not finished, what you still need for your party's quests, and any PartyMap errors. Players appear by color, not name. The addon cannot send it anywhere; you decide who gets it. After a `/reload` or logout, the latest report is also in `WTF/Account/<account>/SavedVariables/PartyMap.lua`, where your saved checkbox choices do include player names.

## Good to know

- PartyMap shows only quests a party member has accepted: what they still need and what they can turn in. It does not share quests they could pick up.
- When several players have quests in one place, they share one marker with a symbol in each player's color: a diamond while they are working on the quest, a **?** once they can turn it in. If a marker holds several quests, click again for the next one.
- **Shift-click** a marker while typing a message to link the quest in chat. Clicking never accepts, abandons or changes a quest.
- Quest titles have the game's usual difficulty color for your level.
- A marker that would cover another one moves to the nearest free spot, so it can sit slightly beside the real place.
- If you and a party member are at different steps of a quest, or need different objectives, they keep their own marker. Without PartyMap on their side, the place of their step is not known, so their symbol stays at your marker. Hover over it to see how far they are.
- **On this quest** means the game does not say how far they are.
- Clicking opens the game's quest link window and not the quest log. Opening the log from an addon can make Forever block parts of the map during combat.
- PartyMap shows the positions the game gives for each quest, usually one point per area and not every single spawn.
- A quest without a position from the game cannot be shown. If all are missing, check that quest guidance is turned on in the game's options.
- Sharing works in parties of up to five and pauses in raids.
- In the background, PartyMap sends only quest numbers, progress counts, quest positions and how many quests you have finished in each zone and dungeon, and only to your party. It never sends where you are.

## Development

The tests run on `texlua` (part of TeX Live) or plain Lua 5.2 or later.

```bash
texlua tests/run.lua
tools/package.sh
```

`tools/package.sh` runs the tests first and builds nothing if one fails. The tests compare every call PartyMap makes with the game's own documentation, kept in `tests/game_api.lua`. After a game update, or when PartyMap starts to use another game function, make that file again with `tools/game_api.lua`. The tests also play random games with a full party. If one of those fails, it names its number, and `PARTYMAP_SEED=<number> texlua tests/run.lua` plays it again. Passing tests do not replace a look at the real game.

## License

[MIT](LICENSE). PartyMap contains no code or artwork from other addons. Its list of quests, with the levels and earlier quests they need, comes from [AllTheThings](https://github.com/ATTWoWAddon/AllTheThings), also under the MIT license. PartyMap is not affiliated with Blizzard Entertainment.
