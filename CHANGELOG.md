# Changelog

## 0.1.16

- Fixed: **Share zone quests** could still disappear. In a party, it now stays there and says "No zone quests to share" when there is nothing to share.
- Fixed: folding the box could make it narrower, which moved the fold button away from the mouse.

## 0.1.15

- **Share zone quests** no longer disappears when everyone already has your quests there. It turns grey and says "Everyone has your zone quests".

## 0.1.14

- New: point at a party member's quest that you don't have, and PartyMap tells you what you still need, such as "Needs level 18" or "First do: A Dark Threat Looms".
- New: a gold ! on the map shows where to pick up the next quest you need to catch up with them. If that quest takes a higher level, or you already have it, there is no !.
- Fixed: about 100 quests were missing from the zone and dungeon percentages.
- Early version: the "Needs level", "First do" and gold ! hints are still being checked against the live game, so some may be wrong. If one is, please report the quest's name and what PartyMap said.

## 0.1.13

- New: each party member with PartyMap 0.1.13 or newer has a percentage next to their name: how much of the same zone or dungeon they have finished.

## 0.1.12

- New: the box shows how much of a zone you have finished, such as "Zone quests: 62% done". In a dungeon it shows the dungeon instead. Point at it to see the numbers, also for the dungeons in the zone.

## 0.1.11

- Fixed: a player you had unticked could still be unticked in your next party if you left the old one soon after logging in or a `/reload`.

## 0.1.10

- Everyone in your party is now ticked from the start. Click a name to hide that player's quests. In your next party, everyone is ticked again.
- "Shared 5 quests via PartyMap" now counts only quests that someone accepted. Quests they declined or could not take no longer count, and if nobody accepted any, the line does not appear. It comes a little later than before, because it waits for the answers.
- The **Share addon** invitation is a little shorter.

## 0.1.9

- A player without PartyMap who is not near you now has **(too far away)** behind their name. The game tells about the quests you both have only while they are nearby, so those leave the map until you are closer. Hover over the name to read why.
- `/partymap report` now says who is near you, on which map everyone is, when you shared quests, when someone left and when the game blocked addon messages.
- **Share addon** is now hidden while the PartyMap box is folded.

## 0.1.8

- Fixed: **Share zone quests** was missing while you were inside a dungeon, whatever map you had open. It now goes by the zone on your map there too, next to **Share dungeon quests** for the dungeon you are in.

## 0.1.7

- The PartyMap box is now as wide as its longest name, so "(no PartyMap)" is no longer cut off.
- **Share zone quests** and **Share dungeon quests** now also work while the map shows a continent or the whole world. They share the quests for the zone you are in.
- Fixed: a quest you share with a player always had a diamond, even after they finished it. It now changes to a **?** in their color when they can turn it in.

## 0.1.6

- The line "Shared 5 quests via PartyMap" now appears in party chat after the last quest has been shared, so it no longer gets lost above the game's messages about each quest.

## 0.1.5

- PartyMap now works without anyone else installing it: tick a party member to see the quests you both have, with their progress, on your map. Once they have PartyMap too, you see all of their quests.
- The share buttons leave out quests that the game says everyone already has, also for players without PartyMap.

## 0.1.4

- Fixed: inside a dungeon whose name includes the name of its zone, **Share dungeon quests** also counted and shared the zone's quests.

## 0.1.3

- When you share a zone's or dungeon's quests and someone in your party has no PartyMap, one short line such as "Shared 5 quests via PartyMap" appears in party chat, so they know where the quests come from. It appears at most once a minute.

## 0.1.2

- **Share dungeon quests** is now a separate button, so a party that is there for the dungeon does not get the zone's quests too. It is there at the entrance and inside the dungeon. **Share zone quests** no longer includes dungeon quests.

## 0.1.1

- **Share addon** button at the top right of the PartyMap box while someone in your party has no PartyMap. One click posts a short invitation in party chat.
- **Share zone quests** button: shares every quest you have on the map you are looking at, or in the dungeon you are in, one at a time. It uses the game's own quest sharing, so the others do not need PartyMap.

## 0.1.0

First version.

- Your party's accepted quests on the world map: diamonds for objectives and **?** for turn-ins, in each player's color.
- Larger diamonds mark quests you share. Hover to compare progress.
- Quest titles use the game's difficulty colors for your level.
- Click a marker for the quest's details, and shift-click to link it in chat.
- `/partymap report` collects what is needed to report a problem.
