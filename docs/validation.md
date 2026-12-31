# Validation plan

Two goals: finish testing PartyMap in real gameplay, and find out whether strangers install it when invited during normal play.

Version under test: **0.1.1**. Nothing here is ticked until it has been seen in the live game. Simulated tests do not count.

## Phase 1: next play session

- [ ] Test Share addon.
- [ ] Test Share zone quests inside a dungeon.
- [ ] Test sharing with players without PartyMap.
- [ ] Test functionality during combat.
- [ ] Test with a full party of five.
- [ ] Capture updated screenshots.
- [ ] Upload screenshots to CurseForge.

| Test | How | Passes if | Result |
|---|---|---|---|
| Share addon | With someone in the party who has no PartyMap, open the map and click **Share addon** several times quickly. | The message appears in party chat once, and the button stays grey for 10 seconds. | |
| Dungeon | Enter a dungeon you have quests for and open the map. Click the button at the bottom of the box. | It says **Share dungeon quests** with the right number, and the others are offered those quests. | |
| Without PartyMap | Click **Share zone quests** with someone who has no PartyMap and lacks at least two of the quests. | They are offered each quest, one after the other. | |
| Combat | During a fight, open and close the map, tick a name and click both share buttons. Try a boss fight too. | No error or "blocked" message appears and the markers still update. If the game limits chat, **Share addon** says so and works again after the fight. | |
| Party of five | Everyone installs 0.1.1 and ticks every name. | All four others are listed with different colors, their quests appear, and zone quests reach everyone. | |

If a test fails, type `/partymap report` with the map open and keep the text. Fix the defect, then repeat the test.

## Phase 2: after CurseForge approval

- [ ] Verify the public download page: open it signed out, install from it and check that the version is 0.1.1.
- [ ] Resolve the uncertainty about Blizzard's addon advertising policy. Do this before inviting strangers with Share addon.
- [ ] Invite strangers when PartyMap would genuinely benefit the party.
- [ ] Record unique players invited.
- [ ] Record confirmed installations.

The open question is whether an invitation to a free addon counts as an advertisement under rule 4 of the [UI Add-On Development Policy](https://us.forums.blizzard.com/en/wow/t/ui-add-on-development-policy/24534).

| Question | Answer | Date and source |
|---|---|---|
| May Share addon post its invitation in party chat? | Open | |

## Measurement

**Confirmed invitation conversion rate = confirmed installations ÷ unique players invited × 100**

Initial hypothesis: **50%**.

- **Invited:** a stranger who was online in the party without PartyMap when the invitation was sent. Count each player once, however often they are invited. One click can invite up to four players.
- **Confirmed:** you saw it yourself. **(no PartyMap)** disappears beside their name and their quests can be shown.
- **Unverified:** everyone else, including players who said they would install it. They stay in the number invited and never count as installations.
- **Left out:** friends, family and players who already had PartyMap.

| Date | Unique players invited | Confirmed installations | Unverified | Notes |
|---|---|---|---|---|
| | | | | |
| **Total** | 0 | 0 | 0 | Rate: no data yet |

This page is public, so do not write down player names. Keep any list you need for counting each player once on your own computer.

This measures how often an invitation leads to an installation. It is not the full viral coefficient, which also depends on how many people each new player invites. A small number of invitations gives only a rough answer: 5 installations from 10 invitations would fit a true rate anywhere from about 24% to 76%.

## Constraints

- No additional features unless testing reveals a defect.
- No telemetry or analytics infrastructure.
- No automated invitations.
- No paid marketing or growth targets.
- Testing happens through normal gameplay.

PartyMap remains a personal, noncommercial project. Organic adoption is a learning opportunity, not an obligation.
