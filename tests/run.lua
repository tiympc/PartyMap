-- Usage: texlua tests/run.lua   (or any Lua 5.2+)
local dir = arg[0]:match("^(.*)/[^/]*$") or "."
local wow = dofile(dir .. "/wow.lua")
local mock = dofile(dir .. "/questie_mock.lua")
local Quest = wow.Quest
local passed, failures = 0, 0

local function test(name, fn)
    wow.Reset()
    wow.strict.problems = {}
    local ok, err = xpcall(fn, debug.traceback)
    if wow.strict.problems[1] then ok, err = false, "The game would not accept this: " .. table.concat(wow.strict.problems, "\n  ") end
    for _, c in ipairs(ok and not name:find("^errors") and wow.clients or {}) do
        if c.errors[1] then ok, err = false, "Lua error in " .. c.name .. ": " .. tostring(c.errors[1]) end
    end
    if ok then passed = passed + 1 else failures = failures + 1; print("FAIL " .. name .. "\n  " .. err) end
end
local function eq(actual, expected, what)
    if actual ~= expected then error(("%s: expected %s, got %s"):format(what or "value", tostring(expected), tostring(actual)), 2) end
end
-- offers are quests the game says the player can pick up. PartyMap must ignore them.
-- Clients have no Questie unless options.withQuestie is set.
local function client(name, log, offers, options)
    options = options or {}
    options.name, options.log, options.offers = name, log, offers
    local modules
    if options.withQuestie then options.questie, modules = mock() end
    local c = wow.NewClient(options)
    c.modules = modules
    c:Load()
    return c
end
local function count(t) local n = 0 for _ in pairs(t or {}) do n = n + 1 end return n end
local function kinds(pins)
    local r = {}
    for _, pin in ipairs(pins) do local k = pin.entries[1].kind; r[k] = (r[k] or 0) + 1 end
    return r
end
-- Alex and TheNos in a party and synchronized.
local function pair(options)
    local a = client("Alex", { Quest(102, false, { 1, 5 }) }, {})
    local b = client("TheNos", { Quest(100, false, { 3, 8 }), Quest(101, true, { 1, 1 }) }, { [103] = true }, options)
    wow.SetParty(a, b)
    wow.Run(6)
    return a, b
end

test("protocol round trip", function()
    local P = client("Alex").ns.Protocol
    local spot = { map = 1429, x = 0.4213, y = 0 }
    local quests = { [1] = { ready = false, points = { spot, { map = 947, x = 1, y = 0.5 } }, objectives = { { have = 3, need = 8 }, { done = true }, { have = 5, need = 5, done = true } } },
        [94000] = { ready = true, objectives = {}, points = {} } }
    local decoded = P.DecodeActive(P.EncodeActive(quests))
    eq(count(decoded), 2); eq(decoded[1].objectives[1].have, 3); eq(decoded[1].objectives[1].need, 8)
    eq(decoded[1].objectives[2].need, nil); eq(decoded[1].objectives[2].done, true); eq(decoded[1].objectives[3].done, true)
    eq(decoded[94000].ready, true); eq(#decoded[94000].objectives, 0)
    local function near(a, b) assert(a.map == b.map and math.abs(a.x - b.x) < 0.0005 and math.abs(a.y - b.y) < 0.0005, "position") end
    eq(#decoded[1].points, 2); near(decoded[1].points[1], spot); near(decoded[1].points[2], quests[1].points[2]); eq(#decoded[94000].points, 0)
    eq(count(P.DecodeActive("")), 0)
    local many = {}
    math.randomseed(1)
    for _ = 1, 90 do many[math.random(1, 95000)] = { ready = false, objectives = { { have = 1, need = 8 } }, points = { { map = math.random(1411, 1460), x = math.random(), y = math.random() } } } end
    local parts = P.Split(5, P.EncodeActive(many))
    local data = ""
    for i, text in ipairs(parts) do assert(#text <= 255); local m = P.Parse(text); eq(m.part, i); data = data .. m.data end
    local back = P.DecodeActive(data)
    for id, quest in pairs(many) do near(back[id].points[1], quest.points[1]) end
    eq(count(back), count(many))
end)

test("malformed messages are rejected", function()
    local P = client("Alex").ns.Protocol
    for _, text in ipairs({ "", "X", "S:", "S:A:1:2:1:", "S:A:1:0:1:", "S:Q:1:1:1:", "S:A:1:1:zzz:", "H:x:1", "H:1:|cffff0000", "B:1", "S:A:-1:1:1:" }) do
        eq(P.Parse(text), nil, text)
    end
    for _, data in ipairs({ "x", ";", "1", "0.", "1.3/", "1.a", "1.3/8,", "zzzzzzz.", "1.\n", "1.@", "1.@1zz", "1.@0zzzz", "1.@1zz-z" }) do eq(P.DecodeActive(data), nil, data) end
end)

test("two clients synchronize; everyone is ticked by default", function()
    local a = pair()
    local nos = a:Member("TheNos")
    eq(a.ns.Sync.GetStatus(nos), "synced"); eq(count(nos.active), 2)
    eq(a.ns.IsShown(nos), true); eq(#a:OpenMap(), 3, "without any click")
    eq(nos.color.name, "Blue"); eq(a:Member("Alex").color.name, "Yellow")
end)

test("toggle shows and hides markers in the member's color", function()
    local a = pair()
    local nos = a:Member("TheNos")
    a.ns.SetShown(nos, true)
    local pins = a:OpenMap()
    local k = kinds(pins)
    eq(k.complete, 1); eq(k.objective, 2); eq(#pins, 3)
    for _, pin in ipairs(pins) do
        local tinted = pin.entries[1].kind == "objective" and pin.diamond or pin.icon
        eq(tinted.color[3], 1, "blue")
    end
    a.ns.SetShown(nos, false)
    eq(#a:OpenMap(), 0)
end)

test("tooltip has quest, member, status and progress", function()
    local a = pair()
    a.ns.SetShown(a:Member("TheNos"), true)
    for _, pin in ipairs(a:OpenMap()) do
        local text, kind = a:Tooltip(pin), pin.entries[1].kind
        assert(text:find("TheNos", 1, true))
        if kind == "objective" then assert(text:find("Wolves", 1, true) and text:find("Wolf slain | 3/8", 1, true) and text:find("In progress", 1, true), text) end
        if kind == "complete" then assert(text:find("Delivery", 1, true) and text:find("Ready to turn in", 1, true), text) end
    end
end)

test("progress, accept, complete, turn-in and abandon propagate", function()
    local a, b = pair()
    local nos = a:Member("TheNos")
    b.log[1].objectives[1].numFulfilled = 4; b:Fire("QUEST_LOG_UPDATE"); wow.Run(2)
    eq(nos.active[100].objectives[1].have, 4)
    b.log[1].objectives[1].numFulfilled = 8; b.log[1].objectives[1].finished = true; b.log[1].complete = true
    b:Fire("QUEST_LOG_UPDATE"); wow.Run(2)
    eq(nos.active[100].ready, true)
    table.remove(b.log, 1); b:Fire("QUEST_TURNED_IN"); wow.Run(2)
    eq(nos.active[100], nil)
    b.log[#b.log + 1] = Quest(103, false, { 0, 1 }); b:Fire("QUEST_ACCEPTED"); wow.Run(2)
    eq(nos.active[103].ready, false)
    b.log = {}; b:Fire("QUEST_REMOVED"); wow.Run(2)
    eq(count(nos.active), 0); eq(a.ns.Sync.GetStatus(nos), "synced")
end)

test("available quests are never read, shared or drawn", function()
    local a, b = pair() -- the game offers 103 to TheNos
    eq(b.offers[103], true)
    local nos = a:Member("TheNos")
    a.ns.SetShown(nos, true); b.ns.SetShown(b:Member("Alex"), true)
    b:Fire("PLAYER_LEVEL_UP"); wow.Run(20)
    eq(nos.active[103], nil); eq(nos.available, nil)
    for _, c in ipairs({ a, b }) do
        for _, pin in ipairs(c:OpenMap()) do for _, entry in ipairs(pin.entries) do assert(entry.questId ~= 103 and entry.kind ~= "available") end end
    end
    -- Once accepted, it appears like any other quest.
    b.offers[103] = nil; b.log[#b.log + 1] = Quest(103, false, { 0, 1 }); b:Fire("QUEST_ACCEPTED"); wow.Run(3)
    eq(#nos.active[103].points, 1)
end)

test("0.2.0 and 0.3.0 can still share with this version", function()
    local a = pair()
    local nos = a:Member("TheNos")
    a:Fire("CHAT_MSG_ADDON", "PartyMap1", "H:2:0.3.0", "PARTY", "TheNos")
    a:Fire("CHAT_MSG_ADDON", "PartyMap1", "S:V:9:1:1:1:2vzzzz", "PARTY", "TheNos") -- their available quests
    a:Fire("CHAT_MSG_ADDON", "PartyMap1", "S:A:zz:1:1:2s.1/8@1ff33", "PARTY", "TheNos")
    a:Fire("CHAT_MSG_ADDON", "PartyMap1", "B:zz:9", "PARTY", "TheNos")
    eq(a.ns.Sync.GetStatus(nos), "synced"); eq(count(nos.active), 1); eq(nos.active[100].objectives[1].have, 1)
    -- What this version sends has the form 0.3.0 expects.
    assert(a.ns.Protocol.Heartbeat(5):match("^B:%w+:%w+$")); assert(a.ns.Protocol.Split(5, "")[1]:match("^S:A:%w+:%w+:%w+:$"))
end)

test("leaving removes the member and their markers", function()
    local a, b = pair()
    a.ns.SetShown(a:Member("TheNos"), true)
    assert(#a:OpenMap() > 0)
    wow.SetParty(a)
    eq(#a:OpenMap(), 0); eq(#a.ns.Sync.members, 1); eq(b.ns.Sync.members[2], nil)
end)

test("a member without PartyMap is marked and never drawn", function()
    local a = client("Alex")
    local plain = wow.NewClient({ name = "Plain" })
    wow.SetParty(a, plain); wow.Run(5)
    eq(a.ns.Sync.GetStatus(a:Member("Plain")), "waiting")
    wow.Run(20)
    eq(a.ns.Sync.GetStatus(a:Member("Plain")), "missing")
    a.ns.SetShown(a:Member("Plain"), true); eq(#a:OpenMap(), 0)
end)

test("reload keeps preferences and resynchronizes both ways", function()
    local a, b = pair()
    a.ns.SetShown(a:Member("TheNos"), true)
    a:Load(); wow.Run(6)
    assert(a.ns.IsShown(a:Member("TheNos"))); assert(#a:OpenMap() > 0)
    b.log = {}; b:Load(); wow.Run(6)
    eq(count(a:Member("TheNos").active), 0, "quests after the other side reloads")
end)

test("offline members are hidden and come back", function()
    local a, b = pair()
    a.ns.SetShown(a:Member("TheNos"), true)
    b.online = false; a:Fire("UNIT_CONNECTION")
    eq(a.ns.Sync.GetStatus(a:Member("TheNos")), "offline"); eq(#a:OpenMap(), 0)
    b.online = true; a:Fire("UNIT_CONNECTION"); b:Load(); wow.Run(6)
    eq(a.ns.Sync.GetStatus(a:Member("TheNos")), "synced"); assert(#a:OpenMap() > 0)
end)

test("a lost message is noticed and repaired", function()
    local a, b = pair()
    wow.drop = function(m) return m.from == b and m.text:match("^S:A") end
    b.log[1].objectives[1].numFulfilled = 7; b:Fire("QUEST_LOG_UPDATE"); wow.Run(3)
    eq(a:Member("TheNos").active[100].objectives[1].have, 3)
    wow.drop = nil; wow.Run(60)
    eq(a:Member("TheNos").active[100].objectives[1].have, 7)
end)

test("a member who falls silent loses their markers", function()
    local a, b = pair()
    b.tickers = {}; wow.Run(200)
    eq(a.ns.Sync.GetStatus(a:Member("TheNos")), "missing"); eq(a:Member("TheNos").active, nil)
end)

test("chat lockdown delays messages but loses none", function()
    local a, b = pair()
    b.lockdown = true
    b.log[1].objectives[1].numFulfilled = 6; b:Fire("QUEST_LOG_UPDATE"); wow.Run(20)
    eq(a:Member("TheNos").active[100].objectives[1].have, 3)
    b.lockdown = false; wow.Run(5)
    eq(a:Member("TheNos").active[100].objectives[1].have, 6)
end)

test("first and last names match the roster", function()
    local a = pair({ fullName = "TheNos Darkwood" })
    eq(a.ns.Sync.GetStatus(a:Member("TheNos Darkwood")), "synced")
    wow.Reset()
    a = pair({ sender = "TheNos Darkwood" }) -- the roster shows only the first name
    eq(a.ns.Sync.GetStatus(a:Member("TheNos")), "synced")
    wow.Reset()
    a = pair({ sender = "TheNos-Realm" })
    eq(a.ns.Sync.GetStatus(a:Member("TheNos")), "synced")
end)

test("two members with one first name are never mixed up", function()
    local a = client("Alex")
    local b = client("Sam", { Quest(100, false, { 1, 8 }) }, {}, { fullName = "Sam Stone" })
    local c = client("Sam", { Quest(102, false, { 2, 5 }) }, {}, { fullName = "Sam River" })
    b.name, c.name = "SamA", "SamB" -- only to give them different GUIDs here
    wow.SetParty(a, b, c); wow.Run(8)
    assert(a:Member("Sam Stone").active[100]); assert(a:Member("Sam River").active[102])
    eq(a.ns.Sync.FindSender("Sam"), nil)
end)

test("strangers cannot inject quests", function()
    local a = pair()
    a:Fire("CHAT_MSG_ADDON", "PartyMap1", "S:A:zz:1:1:1.", "PARTY", "Stranger")
    a:Fire("CHAT_MSG_ADDON", wow.SECRET, wow.SECRET, "PARTY", wow.SECRET)
    a:Fire("CHAT_MSG_ADDON", "PartyMap1", "S:A:zz:1:1:1.", "PARTY", wow.SECRET)
    eq(count(a:Member("TheNos").active), 2)
end)

test("secret names during a restriction keep the current roster", function()
    local a = pair()
    a.secret = true; a:Fire("GROUP_ROSTER_UPDATE"); eq(#a.ns.Sync.members, 2)
    a.secret = false; wow.Run(2); eq(a.ns.Sync.GetStatus(a:Member("TheNos")), "synced")
end)

test("five players: distinct stable colors, no throttling", function()
    local list = {}
    local log = {}
    for i = 1, 25 do
        wow.places[1000 + i] = { name = "Q", targets = { { 1, i / 30, 0.5 } } }
        log[i] = Quest(1000 + i, false, { 1, 8 }, { 2, 9 })
    end
    for i, name in ipairs({ "A", "B", "C", "D", "E" }) do list[i] = client(name, log) end
    wow.SetParty(table.unpack(list)); wow.Run(40)
    local a, seen = list[1], {}
    for _, m in ipairs(a.ns.Sync.members) do assert(not seen[m.color]); seen[m.color] = true end
    for i = 2, 5 do eq(count(a.ns.Sync.members[i].active), 25) end
    for _, c in ipairs(list) do eq(c.throttled, nil, "throttled sends") end
    local d, color = a:Member("D"), a:Member("D").color
    wow.SetParty(list[1], list[3], list[4], list[5])
    eq(a:Member("D"), d); eq(a:Member("D").color, color)
    local before = wow.total
    wow.Run(120)
    assert(wow.total - before <= 40, "idle traffic " .. wow.total - before)
end)

test("quests in one place share a marker and show every member", function()
    local a = client("Alex")
    local b = client("Bo", { Quest(101, true, { 1, 1 }) })
    local c = client("Cy", { Quest(101, true, { 1, 1 }), Quest(100, true, { 8, 8 }) })
    wow.SetParty(a, b, c); wow.Run(8)
    a.ns.SetShown(a:Member("Bo"), true); a.ns.SetShown(a:Member("Cy"), true)
    local pins = a:OpenMap()
    eq(#pins, 1); eq(pins[1].dotCount, 2)
    local text = a:Tooltip(pins[1])
    assert(text:find("Bo", 1, true) and text:find("Cy", 1, true) and text:find("Wolves", 1, true), text)
    a.ns.SetShown(a:Member("Bo"), false)
    pins = a:OpenMap(); eq(#pins, 1); eq(pins[1].dotCount, 0)
end)

-- The panel row of a member, if it is visible.
local function row(c, name)
    for _, frame in ipairs(c.frames) do if frame.member and frame.shown and frame.member.name == name then return frame end end
end
-- Alex with TheNos, who has PartyMap, and Plain, who does not.
local function withPlain()
    local a, b = client("Alex"), client("TheNos", { Quest(100, false, { 3, 8 }) })
    local plain = wow.NewClient({ name = "Plain" })
    wow.SetParty(a, b, plain)
    return a, b, plain
end
local INVITE = "Hey btw, I'm using PartyMap. If you install it too, we can see each other's quests right on the map :D It's on CurseForge."

test("one Share button is there at once, until everyone has PartyMap", function()
    local a = client("Alex"); wow.Run(2)
    local share = a.env.PartyMapPanel.share
    eq(share.shown, false, "without a party"); eq(share.text, "Share addon")
    local b, plain = client("TheNos"), wow.NewClient({ name = "Plain" })
    wow.SetParty(a, b, plain)
    eq(share.shown, true, "the moment they join"); eq(a.ns.Sync.GetStatus(a:Member("Plain")), "waiting")
    wow.Run(25)
    eq(share.shown, true); assert(row(a, "Plain").name.text:find("no PartyMap", 1, true)); eq(row(a, "Plain").share, nil)
    plain.online = false; a:Fire("UNIT_CONNECTION"); eq(share.shown, false, "only an offline player is left")
    plain.online = true; a:Fire("UNIT_CONNECTION"); eq(share.shown, true, "back online")
    plain:Load(); wow.Run(15); eq(share.shown, false, "after installing")
    a:Fire("CHAT_MSG_ADDON", "PartyMap1", "H:1:0.1.1", "PARTY", "TheNos"); wow.Run(1)
    eq(a.ns.Sync.GetStatus(a:Member("TheNos")), "incompatible"); eq(share.shown, false, "another version")
    wow.SetParty(a); eq(share.shown, false, "after leaving")
end)

test("Share sits in the title bar and never changes the box's size", function()
    local a, _, plain = withPlain()
    wow.Run(25)
    local panel = a.env.PartyMapPanel
    local share, height = panel.share, panel.h
    eq(share.parent, panel.arrow.parent, "in the title bar"); eq(share.points[1][1], "RIGHT")
    assert((share.parent.h - share.h) / 2 >= 4, "space around the button")
    local last = row(a, "Plain")
    assert(height - (-last.points[1][3] + last.h) >= 10, "space under the last player")
    assert(-share.points[1][2] >= 16, "it covers the arrow")
    share.scripts.OnClick(share); eq(a.env.PartyMapDB.collapsed, nil, "a click must not fold the box")
    a.env.PartyMapDB.collapsed = true; a.ns.Refresh(); eq(share.shown, false, "hidden on the folded box")
    a.env.PartyMapDB.collapsed = nil; a.ns.Refresh(); eq(share.shown, true, "back when unfolded")
    plain:Load(); wow.Run(15); eq(share.shown, false); eq(panel.h, height)
end)

test("one click on Share addon posts the invitation once", function()
    local a = withPlain()
    local share, before = a.env.PartyMapPanel.share, wow.total
    wow.Run(5); eq(#a.said, 0, "sent without a click")
    share.scripts.OnClick(share, "LeftButton")
    eq(#a.said, 1); eq(a.said[1].text, INVITE); eq(a.said[1].type, "PARTY"); assert(#INVITE <= 255)
    eq(share.disabled, true)
    for _ = 1, 9 do share.scripts.OnClick(share); share.scripts.OnClick(share); wow.Run(1) end
    eq(#a.said, 1, "spam clicks must not post it again")
    wow.Run(2); eq(share.disabled, false); eq(#a.said, 1, "sent by itself")
    share.scripts.OnClick(share); eq(#a.said, 2, "a later click works again")
end)

test("Share addon waits while the game limits chat", function()
    local a = withPlain()
    wow.Run(25); a.lockdown = true
    local prints, share = #a.prints, a.env.PartyMapPanel.share
    share.scripts.OnClick(share)
    eq(#a.said, 0); eq(#a.prints, prints + 1); eq(share.disabled, nil, "still usable")
    a.lockdown = false; share.scripts.OnClick(share); eq(#a.said, 1, "after the fight")
end)

-- Alex has two quests in zone 1 and one in zone 2. Plain has no PartyMap.
local function zoneParty()
    local a = client("Alex", { Quest(100, false, { 3, 8 }), Quest(102, false, { 1, 5 }), Quest(103, false, { 0, 1 }) })
    a.map = 1
    local b, plain = client("TheNos", { Quest(100, false, { 0, 8 }) }), wow.NewClient({ name = "Plain" })
    return a, b, plain, a.env.PartyMapPanel.zone
end

test("Share zone quests offers each quest on this map, one at a time", function()
    local a, b, plain, zone = zoneParty()
    wow.Run(2); eq(zone.shown, false, "without a party")
    wow.SetParty(a, b, plain); wow.Run(6)
    eq(zone.shown, true); eq(zone.text, "Share zone quests (2)"); wow.Run(20); eq(#a.pushed, 0, "shared without a click")
    for _ = 1, 10 do zone.scripts.OnClick(zone) end
    eq(#a.pushed, 1, "only the first at once, also when spammed"); eq(a.pushed[1], 100); eq(zone.text, "Sharing (2 left)"); eq(zone.disabled, true)
    a.map = 2; wow.Run(3.5)
    eq(#a.pushed, 2); eq(a.pushed[2], 103, "the map that was open at the click counts"); eq(zone.text, "Sharing (1 left)")
    wow.Run(4); eq(zone.disabled, true, "still locked"); eq(zone.text, "Quests shared")
    wow.Run(5); eq(zone.disabled, false); eq(zone.text, "Share zone quests (1)", "zone 2"); wow.Run(20); eq(#a.pushed, 2)
    eq(#a.said, 0, "nobody accepted anything")
end)

test("on a continent or the whole world, the share buttons use the zone you are in", function()
    local a, b, plain, zone = zoneParty()
    a.here = 1; wow.SetParty(a, b, plain); wow.Run(6); eq(zone.text, "Share zone quests (2)")
    for _, map in ipairs({ 947, 1414 }) do a.map = map; a.ns.Refresh(); eq(zone.shown, true); eq(zone.text, "Share zone quests (2)", "map " .. map) end
    a.here = 11; a.ns.Refresh(); eq(zone.text, "Share zone quests (2)", "in a cave of the zone")
    a.env.SlashCmdList.PARTYMAP("report"); assert(a.env.PartyMapDB.report:find("100 can be shared", 1, true), a.env.PartyMapDB.report)
    a.here = 2; a.ns.Refresh(); eq(zone.text, "Share zone quests (1)", "the other zone")
    a.map = 1; a.ns.Refresh(); eq(zone.text, "Share zone quests (2)", "an open zone comes first")
    a.map, a.here = 947, 947; a.ns.Refresh(); eq(zone.text, "No zone quests to share", "the game does not say where you are"); eq(zone.shown, true); eq(zone.disabled, true)
    a.here = 1; a.ns.Refresh(); zone.scripts.OnClick(zone); wow.Run(12); eq(table.concat(a.pushed, " "), "100 103")
end)

test("the box is as wide as its longest row, also when folded", function()
    local a, long = client("Alex", {}), wow.NewClient({ name = "Theforbidden" })
    local panel = a.env.PartyMapPanel
    wow.Run(2); eq(panel.w, 150, "alone")
    wow.SetParty(a, wow.NewClient({ name = "Bo" })); wow.Run(6); local short = panel.w; eq(short, math.max(150, math.ceil(panel.zone:GetTextWidth()) + 36), "as wide as the button needs")
    wow.SetParty(a, wow.NewClient({ name = "Bo" }), long); wow.Run(25)
    local row
    for _, c in ipairs(a.frames) do if c.member and c.member.shortName == "Theforbidden" then row = c end end
    assert(row.name.text:find("(no PartyMap)", 1, true)); eq(#row.name.points, 1, "no right end that cuts off the text")
    local width = panel.w
    assert(width >= row.name:GetStringWidth() + 49 and width < row.name:GetStringWidth() + 56, "width " .. width)
    eq(panel.zone.w, width - 16); eq(panel.dungeon.w, width - 16)
    a.env.PartyMapDB.collapsed = true; a.ns.Refresh(); eq(panel.w, width, "folded"); eq(row.shown, false)
    a.env.PartyMapDB.collapsed = nil; a.ns.Refresh(); eq(row.shown, true)
    wow.SetParty(a, wow.NewClient({ name = "Bo" })); wow.Run(6); eq(panel.w, short, "after they left")
    a.env.PartyMapDB.collapsed = true; a.ns.Refresh(); eq(panel.zone.shown, false); eq(panel.w, short, "folded, with the button as the widest"); a.env.PartyMapDB.collapsed = nil
    wow.SetParty(a); wow.Run(1); eq(panel.w, 150, "alone again")
end)

test("sharing quests ends with one short note, only for players without PartyMap", function()
    local a, b, plain, zone = zoneParty()
    plain.answer, b.answer = function() return "accepted" end, function() return "declined" end
    wow.SetParty(a, b, plain); wow.Run(25); eq(#a.said, 0)
    zone.scripts.OnClick(zone); eq(#a.pushed, 1); eq(#a.said, 0, "not before the quests")
    wow.Run(4); eq(#a.pushed, 2); eq(#a.said, 0, "not while the last quest is still open")
    wow.Run(11); eq(#a.said, 1, "one note for the whole list"); eq(a.said[1].after, 2, "after the last quest")
    eq(a.said[1].text, "Shared 2 quests via PartyMap"); eq(a.said[1].type, "PARTY"); eq(#a.pushed, 2)
    plain.log = {}; wow.Run(4); zone.scripts.OnClick(zone); wow.Run(15); eq(#a.pushed, 4); eq(#a.said, 1, "not again within a minute")
    wow.Run(40); a.map = 2; a.ns.Refresh(); zone.scripts.OnClick(zone); wow.Run(12); eq(#a.said, 2); eq(a.said[2].text, "Shared 1 quest via PartyMap")
end)

test("the note counts a repeated quest once, and stays away after leaving the party", function()
    local a, b, plain, zone = zoneParty()
    local function forget() plain.log = {}; wow.Run(60) end
    local asked = 0
    plain.answer = function() asked = asked + 1; return asked > 1 and "accepted" or nil end -- too busy for the first one
    wow.SetParty(a, b, plain); wow.Run(6); zone.scripts.OnClick(zone)
    a:Fire("CHAT_MSG_SYSTEM", "Plain is busy."); wow.Run(25)
    eq(table.concat(a.pushed, " "), "100 103 100"); eq(#a.said, 1); eq(a.said[1].after, 3); eq(a.said[1].text, "Shared 2 quests via PartyMap", "a repeated quest counts once")
    forget(); zone.scripts.OnClick(zone); a.log = { Quest(100, false, { 3, 8 }) }; a:Fire("QUEST_LOG_UPDATE"); wow.Run(20)
    eq(#a.said, 2); eq(a.said[2].text, "Shared 1 quest via PartyMap", "the dropped quest never went out")
    forget(); zone.scripts.OnClick(zone); eq(#a.pushed, 5); wow.SetParty(a); wow.Run(20); eq(#a.said, 2, "left the party")
    wow.SetParty(a, b, plain); forget(); zone.scripts.OnClick(zone); eq(#a.pushed, 6); a.env.IsInRaid = function() return true end
    wow.Run(20); eq(#a.said, 2, "the party became a raid")
end)

-- What the note says after one click, when Plain and TheNos answer like this. Alex shares 100 and 103.
local function noteAfter(plainAnswer, nosAnswer, change)
    wow.Reset()
    local a, b, plain, zone = zoneParty()
    b.log = {}; plain.answer, b.answer = plainAnswer, nosAnswer
    if change then change(a, b, plain) end
    wow.SetParty(a, b, plain); wow.Run(25); zone.scripts.OnClick(zone); wow.Run(40)
    eq(#a.pushed, 2); eq(zone.disabled, zone.text == "Everyone has your zone quests", "it works again if there is something left")
    return a.said[1] and a.said[1].text, a, plain, zone
end
local function always(answer) return function() return answer end end
local function only(id, otherwise) return function(asked) return asked == id and "accepted" or otherwise end end

test("the note counts only quests that somebody accepted", function()
    local both, one = "Shared 2 quests via PartyMap", "Shared 1 quest via PartyMap"
    eq(noteAfter(always("accepted"), always("accepted")), both, "two players on the same quest count once")
    eq(noteAfter(always("accepted"), always("declined")), both); eq(noteAfter(always("invalid"), always("accepted")), both)
    for _, answer in ipairs({ "declined", "invalid" }) do
        eq(noteAfter(always(answer), always(answer)), nil, "all " .. answer)
        eq(noteAfter(only(100, answer), always(answer)), one); eq(noteAfter(only(103, answer), always(answer)), one)
    end
    eq(noteAfter(only(100, "declined"), only(103, "invalid")), both, "each took another one")
    eq(noteAfter(nil, nil), nil, "nobody answered"); eq(noteAfter(only(103), nil), one, "left one window open")
    -- Already on it, or too far away to get it: nothing was accepted.
    eq(noteAfter(only(103, "declined"), always("declined"), function(_, _, plain) plain.log = { Quest(100, false, { 0, 8 }) } end), one)
    eq(noteAfter(always("accepted"), always("declined"), function(_, _, plain) plain.far = true end), nil)
end)

test("a late answer still counts, for the right quest", function()
    -- Plain reads the first quest for 7 seconds. By then 103 has gone out too, and they decline that one.
    local text, a = noteAfter(only(100, "declined"), always("declined"), function(_, _, plain) plain.delay = 7 end)
    eq(text, "Shared 1 quest via PartyMap"); eq(a.said[1].after, 2)
    a.env.SlashCmdList.PARTYMAP("report"); local report = a.env.PartyMapDB.report
    assert(report:find("done, 2 sent", 1, true) and report:find("share zone quests: 1 accepted", 1, true), report)
    eq(noteAfter(always("accepted"), always("declined"), function(_, _, plain) plain.delay = 30 end), nil, "much too late")
end)

test("a quest someone already had does not count, also right after they joined", function()
    local a, b, plain, zone = zoneParty()
    b.log, b.answer, plain.answer = {}, always("declined"), always("declined")
    plain.log = { Quest(100, false, { 0, 8 }) }
    wow.SetParty(a, b); wow.Run(25); eq(zone.disabled, false)
    wow.SetParty(a, b, plain); zone.scripts.OnClick(zone); eq(a.pushed[1], 100); wow.Run(40); eq(#a.pushed, 2); eq(#a.said, 0)
end)

test("the buttons unlock while others still answer, and one note covers both lists", function()
    local a, b, plain, zone = zoneParty()
    plain.answer, plain.delay = always("accepted"), 9
    wow.SetParty(a, b, plain); wow.Run(25); zone.scripts.OnClick(zone); wow.Run(6.5); eq(zone.text, "Quests shared")
    wow.Run(5); eq(zone.disabled, false, "5 seconds after the last quest"); eq(#a.said, 0)
    a.map = 2; a.ns.Refresh(); eq(zone.text, "Share zone quests (1)"); zone.scripts.OnClick(zone); eq(#a.pushed, 3); eq(zone.disabled, true)
    wow.Run(40); eq(#a.said, 1); eq(a.said[1].text, "Shared 3 quests via PartyMap"); eq(a.said[1].after, 3)
end)

test("everyone is ticked in a new party, and unticking lasts as long as the party", function()
    local a, b = client("Alex"), client("TheNos", { Quest(100, false, { 3, 8 }) })
    local c = client("Mira", { Quest(103, false, { 0, 8 }) })
    local function ticked(name) return row(a, name).check.shown end
    wow.SetParty(a, b, c); eq(ticked("TheNos"), true, "at once"); eq(ticked("Mira"), true); wow.Run(40)
    local function click(name) local r = row(a, name); r.scripts.OnClick(r, "LeftButton") end
    click("TheNos"); eq(ticked("TheNos"), false); eq(ticked("Mira"), true); eq(#a:OpenMap(), 1, "only Mira's quest")
    wow.Run(60); eq(ticked("TheNos"), false, "stays off")
    a.frames = {}; a:Load(); wow.Run(60); eq(ticked("TheNos"), false, "after a reload"); eq(ticked("Mira"), true)
    b.online = false; a:Fire("UNIT_CONNECTION", "party1", false); wow.Run(60); eq(ticked("TheNos"), false, "offline"); b.online = true
    wow.raid = true; a:Fire("GROUP_ROSTER_UPDATE"); wow.Run(60); wow.raid = nil; a:Fire("GROUP_ROSTER_UPDATE"); wow.Run(2); eq(ticked("TheNos"), false, "after a raid")
    wow.SetParty(a, c); wow.Run(2); wow.SetParty(a, b, c); wow.Run(10); eq(ticked("TheNos"), false, "gone for only a moment")
    wow.SetParty(a); wow.Run(10); wow.SetParty(a, b, c); eq(ticked("TheNos"), true, "a new party"); eq(ticked("Mira"), true)
    click("Mira"); wow.Run(40); wow.SetParty(a, b); wow.Run(10); wow.SetParty(a, b, c); eq(ticked("Mira"), true, "left and came back")
end)

test("a slow login does not forget who was unticked, but a party that ended meanwhile does", function()
    local a, b = client("Alex"), client("TheNos", { Quest(100, false, { 3, 8 }) })
    a.env.PartyMapDB = { hidden = { TheNos = true } }; a.frames = {}; a:Load()
    wow.Run(15); wow.SetParty(a, b); eq(row(a, "TheNos").check.shown, false, "the party came 15 seconds late")
    wow.Run(60); eq(row(a, "TheNos").check.shown, false)
    wow.SetParty(a); a.env.PartyMapDB = { hidden = { TheNos = true } }; a.frames = {}; a:Load()
    wow.Run(45); wow.SetParty(a, b); eq(row(a, "TheNos").check.shown, true, "alone after logging in, so this is a new party")
end)

test("leaving soon after a reload still ends the choice to hide someone", function()
    for _, hasPartyMap in ipairs({ true, false }) do for _, stay in ipairs({ 0.5, 1, 5, 10, 20, 29, 31, 60 }) do
        wow.Reset()
        local a = client("Alex"); local b = hasPartyMap and client("TheNos") or wow.NewClient({ name = "TheNos" })
        local function ticked() return row(a, "TheNos").check.shown end
        wow.SetParty(a, b); wow.Run(8); eq(ticked(), true, "on joining")
        local r = row(a, "TheNos"); r.scripts.OnClick(r, "LeftButton"); wow.Run(5)
        a.frames = {}; a:Load(); wow.Run(stay); eq(ticked(), false, "after the reload")
        wow.SetParty(a); wow.Run(10); wow.SetParty(a, b); eq(ticked(), true, "regrouped, left after " .. stay .. " s"); wow.Run(40); eq(ticked(), true)
    end end
end)

test("choices from before 0.1.10 are dropped, so everyone is ticked", function()
    local a, b = client("Alex"), client("TheNos", { Quest(100, false, { 3, 8 }) })
    a.env.PartyMapDB = { shown = { Someone = true } }; a.frames = {}; a:Load()
    wow.SetParty(a, b); wow.Run(6); eq(a.ns.IsShown(a:Member("TheNos")), true); eq(a.env.PartyMapDB.shown, nil)
end)

-- Alex, a human warrior without a party, looks at a map. Gnomeregan (231 in the dungeon journal) is in Dun Morogh (1426).
local function looker(change)
    wow.Reset()
    local a = wow.NewClient({ name = "Alex", log = {} })
    a.map, a.completed, a.entrances = 1426, {}, { [1426] = { { name = "Gnomeregan", journalInstanceID = 231 }, { name = "Gnomeregan", journalInstanceID = 231 } } }
    if change then change(a) end
    a:Load(); wow.Run(3); a:OpenMap(); a.ns.Refresh()
    return a, a.env.PartyMapPanel.progress
end
local function finish(a, kind, place, want)
    local n = 0
    for who, ids in pairs(a.ns.QuestData[kind][place]) do for id in (want > 1 or who == "2//") and ids:gmatch("%d+") or function() end do
        if n < want and not a.completed[tonumber(id)] then a.completed[tonumber(id)] = true; n = n + 1 end
    end end
    a.ns.Refresh()
end

test("the box shows how much of the zone is done, also without a party", function()
    local a, line = looker()
    eq(line.shown, true); eq(line.text.text, "Zone quests: 0% done")
    local done, total = a.ns.Progress.Get("zones", 1426); eq(done, 0); assert(total > 40 and total < 80, total)
    finish(a, "zones", 1426, 1); eq(line.text.text, "Zone quests: 1% done", "one quest is never 0%")
    finish(a, "zones", 1426, 999); eq(line.text.text, "Zone quests: 100% done")
    a.map = 1; a.ns.Refresh(); eq(line.shown, false, "no quests known for this map")
    a.map, a.here = 1414, 1426; a.ns.Refresh(); eq(line.text.text, "Zone quests: 100% done", "a continent: the player's zone")
    local panel = a.env.PartyMapPanel; local high = panel.h
    a.map, a.here = 1, 1; a.ns.Refresh(); eq(panel.h, high - 18, "no empty line"); a.map = 1426
    a.env.PartyMapDB.collapsed = true; a.ns.Refresh(); eq(line.shown, false, "folded away")
end)

test("the percentage is 100 only when everything is done", function()
    local P = looker().ns.Progress
    eq(P.Percent(0, 45), 0); eq(P.Percent(1, 999), 1); eq(P.Percent(28, 45), 62); eq(P.Percent(998, 999), 99); eq(P.Percent(45, 45), 100)
end)

test("inside a dungeon the line is about the dungeon", function()
    local a, line = looker(function(a) a.dungeon, a.dungeonMap = "Gnomeregan", 90 end)
    eq(line.text.text, "Dungeon quests: 0% done"); local _, total = a.ns.Progress.Get("dungeons", 231); eq(total, 11)
    a.completed[2922] = true; a.ns.Refresh(); eq(line.text.text, "Dungeon quests: 9% done")
    a.dungeon, a.dungeonMap = "Somewhere new", 5555; a.ns.Refresh(); eq(line.text.text, "Zone quests: 0% done", "not in the list: the zone")
    a.dungeon, a.dungeonMap = nil, nil; a.ns.Refresh(); eq(line.text.text, "Zone quests: 0% done")
end)

test("only quests for this side, race and class count, and only one of each either-or", function()
    local function total(kind, place, change) return select(2, looker(change).ns.Progress.Get(kind, place)) end
    eq(total("dungeons", 231), 11); eq(total("dungeons", 231, function(a) a.faction, a.race = "Horde", 2 end), 7)
    local warrior = total("zones", 1432); eq(total("zones", 1432, function(a) a.race = 3 end), warrior + 2, "dwarf")
    eq(total("zones", 1432, function(a) a.race, a.class = 3, 7 end), warrior + 7, "dwarf shaman")
    -- 2841 is gone once 2842 is done.
    local a = looker(function(a) a.faction, a.race = "Horde", 2 end); a.completed[2842] = true
    local done, all = a.ns.Progress.Get("dungeons", 231); eq(done, 1); eq(all, 6)
    a.completed[2841] = true; done, all = a.ns.Progress.Get("dungeons", 231); eq(done, 2); eq(all, 7)
    -- One of a group is enough.
    a = looker(); a.ns.QuestData.zones[77] = { ["//"] = "324 526 1" }; local P = a.ns.Progress
    done, all = P.Get("zones", 77); eq(done, 0); eq(all, 2); a.completed[526] = true; done, all = P.Get("zones", 77); eq(done, 1); eq(all, 2)
    a.completed[324] = true; done, all = P.Get("zones", 77); eq(done, 1); eq(all, 2)
end)

test("pointing at the line lists the zone and its dungeons", function()
    local a, line = looker(); finish(a, "dungeons", 231, 0); a.completed[2922], a.completed[2924] = true, true
    line.scripts.OnEnter(line); local text = table.concat(a.env.GameTooltip.lines, "\n")
    assert(text:find("Dun Morogh: 0 of %d+") and text:find("Gnomeregan: 2 of 11", 1, true), text); eq(select(2, text:gsub("Gnomeregan", "")), 1)
end)

test("the report names the place and the quests still to do", function()
    local a = looker(); finish(a, "dungeons", 231, 0); a.completed[2922] = true
    a.env.SlashCmdList.PARTYMAP("report"); local report = a.env.PartyMapDB.report
    assert(report:find("zones 1426: 0 of %d+ done, still open: %d+ ") and report:find("dungeons 231: 1 of 11 done, still open: 2904 2924 2926", 1, true), report)
end)

-- Alex and TheNos look at Dun Morogh; TheNos has finished some of it, and 2 of 11 in Gnomeregan.
local function progressPair(change)
    wow.Reset()
    local a, b = looker(), wow.NewClient({ name = "TheNos", log = { Quest(100, false, { 0, 8 }) } })
    a.map, b.map, b.completed = 1426, 1426, { [2922] = true, [2924] = true }
    if change then change(a, b) end
    b:Load(); finish(b, "zones", 1426, 1); wow.SetParty(a, b); wow.Run(12)
    return a, b
end

test("party members with PartyMap show how much of the same place they have finished", function()
    local a, b = progressPair()
    local function shown() a.ns.Refresh(); return row(a, "TheNos").percent.text end
    eq(shown(), "1%"); eq(row(b, "Alex").percent.text, "0%")
    local r = row(a, "TheNos"); r.scripts.OnEnter(r); local text = table.concat(a.env.GameTooltip.lines, "\n"); assert(text:find("Dun Morogh: 1 of %d+ quests done"), text)
    a.dungeon, a.dungeonMap = "Gnomeregan", 90; eq(shown(), "18%", "2 of 11 in the dungeon")
    a.dungeon, a.dungeonMap = nil, nil; a.map = 1437; eq(shown(), "0%", "nothing in the Wetlands")
    r.scripts.OnEnter(r); text = table.concat(a.env.GameTooltip.lines, "\n"); assert(text:find("Wetlands: no quests done", 1, true), text)
    a.map = 1; eq(shown(), "", "no quests known here"); a.map = 1426
    -- A hand-in. The game calls the quest finished only two seconds later.
    b:Fire("QUEST_TURNED_IN", 1); wow.Run(2); finish(b, "zones", 1426, 999); wow.Run(12); eq(shown(), "100%")
    b.online = false; a:Fire("UNIT_CONNECTION", "party1", false); eq(shown(), "", "offline")
end)

test("a long list of finished quests counts only once all of it has arrived", function()
    local a = looker(); wow.SetParty(a, wow.NewClient({ name = "Plain", log = {} })); wow.Run(3)
    local P, them = a.ns.Protocol, a:Member("Plain")
    local first = P.EncodeProgress({ { kind = "zones", id = 1437, done = 5, total = 10 } })[1]:gsub("^D:0", "D:1")
    a:Fire("CHAT_MSG_ADDON", P.PREFIX, first, "PARTY", "Plain"); eq(row(a, "Plain").percent.text, "", "the rest is on its way")
    a:Fire("CHAT_MSG_ADDON", P.PREFIX, P.EncodeProgress({ { kind = "zones", id = 1426, done = 20, total = 50 } })[1], "PARTY", "Plain")
    eq(row(a, "Plain").percent.text, "40%"); eq(a.ns.Sync.GetProgress(them, "zones", 1437), 5)
end)

test("a member without PartyMap has no percentage", function()
    local a = looker(); wow.SetParty(a, wow.NewClient({ name = "Plain", log = {}, completed = { [2922] = true } })); wow.Run(40)
    a.ns.Refresh(); eq(row(a, "Plain").percent.text, ""); eq(a.ns.Sync.GetProgress(a:Member("Plain"), "zones", 1426), nil)
end)

test("percentages are sent only for a newcomer or after a hand-in", function()
    local _, b = progressPair()
    local function count() local n = 0; for _, text in ipairs(b.messages) do if text:find("^D:") then n = n + 1 end end return n end
    local first = count(); assert(first >= 1 and first <= 2, first); wow.Run(300); eq(count(), first, "nothing new")
    b:Fire("QUEST_TURNED_IN", 1); wow.Run(20); eq(count(), first, "a quest that does not count")
    b.completed[2926] = true; b:Fire("QUEST_TURNED_IN", 2926); wow.Run(20); eq(count(), first + 1)
end)

test("finished quests survive the trip, also for every place at once", function()
    local P, places = looker().ns.Protocol, {}
    for kind, list in pairs(looker().ns.QuestData) do if kind == "zones" or kind == "dungeons" then
        for id in pairs(list) do places[#places + 1] = { kind = kind, id = id, done = 100, total = 145 } end
    end end
    local messages, got = P.EncodeProgress(places), 0; assert(#messages <= 5, #messages)
    for i, text in ipairs(messages) do
        assert(#text <= 250, #text); local m = P.Parse(text); eq(m.type, "progress"); eq(m.left, #messages - i)
        for _, list in pairs(m.places) do for _, p in pairs(list) do eq(p.done, 100); eq(p.total, 145); got = got + 1 end end
    end
    eq(got, #places); eq(P.EncodeProgress({})[1], "D:0:"); eq(P.Parse("D:0:").type, "progress")
    for _, bad in ipairs({ "D:", "D:0", "D::", "D:0:x1/1/1", "D:0:z1/2/1", "D:0:z1/0/0", "D:0:z1/1", "D:0:z1/1/1/1", "D:zz:z1/1/1", "D:0:z-1/1/2", "D:0:z1234567/1/2" }) do eq(P.Parse(bad), nil, bad) end
end)

test("no line while the game hides who the player is, and it comes back", function()
    local a, line = looker(function(a) a.secret = true end); eq(line.shown, false)
    a.secret = nil; a.ns.Refresh(); eq(line.shown, true)
end)

test("the quest list is sound", function()
    local data, seen, n = looker().ns.QuestData, {}, 0
    for _, kind in ipairs({ "zones", "dungeons" }) do for place, groups in pairs(data[kind]) do for who, ids in pairs(groups) do
        assert(who:match("^[12]?/[%d ]*/[%d ]*$"), who)
        for id in ids:gmatch("%S+") do id = assert(tonumber(id)); assert(not seen[id], id .. " twice"); seen[id] = kind .. place; n = n + 1 end
    end end end
    assert(n > 3500, n)
    for _, list in ipairs({ data.either, data.locked }) do for _, ids in ipairs(list) do for id in ids:gmatch("%S+") do assert(seen[tonumber(id)], id) end end end
end)

-- Alex (level 10) has quest 102, TheNos has 100 and 101. 100 comes after 301, which comes after 300.
local CHAIN = "100:18::301:1 4000 4000\n300:5:::1 2000 2000\n301:5::300:1 3000 3000\n"
local function needsPair(text, change)
    wow.Reset()
    local a = wow.NewClient({ name = "Alex", log = { Quest(102, false, { 1, 5 }) } })
    local b = wow.NewClient({ name = "TheNos", log = { Quest(100, false, { 3, 8 }), Quest(101, true, { 1, 1 }) } })
    a.completed = {}
    if change then change(a, b) end
    a:Load(); b:Load(); a.ns.QuestData.needs = text or CHAIN; wow.SetParty(a, b); wow.Run(6)
    return a, b
end
local function nextPins(a)
    local list = {}
    for _, pin in ipairs(a:OpenMap()) do if pin.entries[1].kind == "next" then list[#list + 1] = pin end end
    return list
end
local function lines(a, id) return table.concat(a.ns.Needs.Describe(id), "; ") end
local function recheck(a) a:Fire("QUEST_LOG_UPDATE"); wow.Run(3); a.ns.Refresh() end

test("a party member's quest says what the player still needs for it", function()
    local a = needsPair()
    local tip
    for _, pin in ipairs(a:OpenMap()) do if pin.entries[1].questId == 100 then tip = a:Tooltip(pin) end end
    assert(tip:find("You | Needs level 18\n  | First do: " .. a.ns.Quests.GetName(300) .. ", then 1 more", 1, true), tip)
    eq(lines(a, 101), "", "nothing known"); eq(lines(a, 102), "", "the player has it")
    a.completed[300] = true; recheck(a); eq(lines(a, 100), "Needs level 18; First do: " .. a.ns.Quests.GetName(301))
    a.completed[301] = true; a.level = 18; recheck(a); eq(lines(a, 100), "", "ready for it, so nothing is claimed")
    a.completed[300] = nil; recheck(a); eq(lines(a, 100), "", "the last one is what counts")
end)

test("the next quest gets one marker where it starts", function()
    local a, b = needsPair(CHAIN .. "101:5::301:1 1 1\n")
    local pins = nextPins(a); eq(#pins, 1); eq(pins[1].entries[1].questId, 300); eq(pins[1].icon.shown, true)
    local x, y = a:At(pins[1]); assert(math.abs(x - 0.2 * 1002) < 1 and math.abs(y - 0.2 * 668) < 1, x .. " " .. y)
    local tip = a:Tooltip(pins[1]); assert(tip:find("Do this first, for:\nWolves | TheNos\nDelivery | TheNos", 1, true), tip)
    eq(#nextPins(b), 0, "TheNos can do quest 102")
    a.completed[300] = true; recheck(a); pins = nextPins(a); eq(#pins, 1); eq(pins[1].entries[1].questId, 301, "on to the next")
    a.map = 2; eq(#nextPins(a), 0, "another zone"); a.map = 1414; eq(#nextPins(a), 1, "its continent"); a.map = 1
    a.ns.SetShown(a:Member("TheNos"), false); a.ns.Refresh(); eq(#nextPins(a), 0, "unticked")
end)

test("the next quest's marker also shows where there is nothing else", function()
    local a = needsPair("100:5::300:\n300:5:::2 2000 2000\n"); a.map = 2
    local pins = a:OpenMap(); eq(#pins, 1); eq(pins[1].entries[1].kind, "next")
end)

test("no marker for a next quest the player has or is too low for", function()
    local a = needsPair(); a.log[2] = Quest(300, false, { 0, 1 }); recheck(a)
    eq(#nextPins(a), 0); eq(lines(a, 100), "Needs level 18; First finish: " .. a.ns.Quests.GetName(300) .. ", then 1 more")
    a = needsPair("100:18::301:1 4000 4000\n301:15:::1 3000 3000\n")
    eq(#nextPins(a), 0); eq(lines(a, 100), "Needs level 18; First do: " .. a.ns.Quests.GetName(301) .. " (level 15)")
    a.level = 15; a:Fire("PLAYER_LEVEL_UP", 15, 0, 0, 0, 0, 0, 0, 0, 0, 0); wow.Run(3); eq(#nextPins(a), 1, "after the level")
end)

test("with several quests missing, the one to pick up now comes first", function()
    local a = needsPair("100:5::300,301,302:1 1 1\n300:15:::1 2000 2000\n301:5:::1 3000 3000\n302:5:::1 4000 4000\n", function(a) a.log[2] = Quest(302, false, { 0, 1 }) end)
    eq(lines(a, 100), "First do: " .. a.ns.Quests.GetName(301) .. ", then 2 more")
    a.completed[301] = true; recheck(a); eq(lines(a, 100), "First finish: " .. a.ns.Quests.GetName(302) .. ", then 1 more")
end)

test("one of several quests is enough, and those for other characters do not count", function()
    local a = needsPair("100:5::300|301:1 1 1\n300:5:1//::1 2000 2000\n301:5:2//::1 3000 3000\n")
    eq(lines(a, 100), "First do: " .. a.ns.Quests.GetName(301)); a.completed[300] = true; recheck(a); eq(lines(a, 100), "")
    a = needsPair("100:5::300,301:1 1 1\n300:5:1//::1 2000 2000\n301:5:2//::1 3000 3000\n")
    a.completed[301] = true; recheck(a); eq(lines(a, 100), "", "300 is for the Horde")
end)

test("a quest for other characters says so and leads nowhere", function()
    for who, text in pairs({ ["1//"] = "Not for your faction", ["/3/"] = "Not for your race", ["//2"] = "Not for your class" }) do
        local a = needsPair("100:18:" .. who .. ":300:1 1 1\n300:5:::1 2000 2000\n"); eq(lines(a, 100), text); eq(#nextPins(a), 0)
    end
end)

test("no reason once it is done, ruled out or unknown, and none while the game hides who the player is", function()
    local a = needsPair(); a.completed[100] = true; recheck(a); eq(lines(a, 100), "")
    local one, other = needsPair().ns.QuestData.either[1]:match("^(%d+) (%d+)"); one = tonumber(one)
    a = needsPair(one .. ":18:::\n"); eq(lines(a, one), "Needs level 18"); a.completed[tonumber(other)] = true; recheck(a); eq(lines(a, one), "", "only one of the two can be done")
    a = needsPair(nil, function(a) a.secret = true end); eq(lines(a, 100), ""); eq(#nextPins(a), 0)
    a = needsPair("7:1::::\n"); eq(lines(a, 100), ""); eq(#nextPins(a), 0)
    a = needsPair("100:5::300:\n300:5:::\n"); assert(lines(a, 100):find("^First do: ")); eq(#nextPins(a), 0, "no known start")
end)

test("a hand-in moves the marker on, though the game counts it late", function()
    local a = needsPair(); eq(nextPins(a)[1].entries[1].questId, 300)
    a:Fire("QUEST_TURNED_IN", 300); wow.Run(1); a.completed[300] = true; wow.Run(3); eq(nextPins(a)[1].entries[1].questId, 301)
end)

test("the next quest's marker leaves the game's own ! visible", function()
    local a = needsPair(); a.offerPins = { a:Marker(0.2, 0.2, 24, {}) }; a.ns.Refresh()
    local x, y = a:At(nextPins(a)[1]); assert(math.sqrt((x - 0.2 * 1002) ^ 2 + (y - 0.2 * 668) ^ 2) > 12, "it covers the game's marker")
end)

test("nothing is said about a member without PartyMap", function()
    local a = needsPair(nil, function(_, b) b.Load = function() end end); wow.Run(10)
    eq(#nextPins(a), 0); for _, pin in ipairs(a:OpenMap()) do assert(not a:Tooltip(pin):find("First do")) end
end)

test("the report explains what the player cannot take yet", function()
    local a = needsPair(); a.env.SlashCmdList.PARTYMAP("report"); wow.Run(3); local report = a.env.PartyMapDB.report
    assert(report:find("Blue member, quest 100: level 18, next 300, 2 missing", 1, true), report)
end)

test("the real quest chains make sense", function()
    local a = looker(function(a) a.level = 20 end); local N, data = a.ns.Needs, a.ns.QuestData.needs
    local need = N.Get(278); eq(need.level, nil); eq(need.next, 250); eq(need.count, 4)
    for _, id in ipairs({ 250, 199, 161, 274 }) do a.completed[id] = true end
    wow.Run(11); eq(N.Get(278), nil, "Stormpike's chain is done")
    eq(a.ns.Needs.Describe(2841)[1], "Not for your faction")
    local after, n = {}, 0
    for line in data:gmatch("[^\n]+") do
        local id, needs, map, x, y = line:match("^(%d+):%d*:[%d /]*:([%d|,]*):(%d*) ?(%d*) ?(%d*)$"); assert(id, line)
        assert(not after[id], id .. " twice"); after[id] = needs; n = n + 1
        if map ~= "" then assert(tonumber(x) <= 10000 and tonumber(y) <= 10000, line) end
    end
    assert(n > 4000, n)
    local state = {}
    local function walk(id)
        assert(state[id] ~= "open", id .. " needs itself"); if state[id] or not after[id] then return end
        state[id] = "open"; for other in after[id]:gmatch("%d+") do walk(other) end; state[id] = "done"
    end
    for id in pairs(after) do walk(id) end
end)

test("no note when everyone has PartyMap or the game limits chat", function()
    local a, b, plain, zone = zoneParty()
    plain.answer = function() return "accepted" end; b.answer = plain.answer
    wow.SetParty(a, b); wow.Run(6); zone.scripts.OnClick(zone); wow.Run(12); eq(#a.pushed, 1); eq(#a.said, 0, "everyone has it")
    wow.SetParty(a, b, plain); wow.Run(6); a.lockdown = true
    local prints = #a.prints
    zone.scripts.OnClick(zone); wow.Run(12); eq(#a.pushed, 3, "the quests still go out"); eq(#a.said, 0); eq(#a.prints, prints)
    a.lockdown = false; wow.Run(5); eq(#a.said, 0, "not sent afterwards"); plain.log = {}; wow.Run(4); zone.scripts.OnClick(zone); wow.Run(12); eq(#a.said, 1, "a refused note does not count")
end)

test("Share zone quests leaves out what cannot be shared or everyone has", function()
    local a, b, _, zone = zoneParty()
    wow.SetParty(a, b); wow.Run(6)
    eq(zone.text, "Share zone quests (1)", "TheNos already has 100")
    a.unshareable[103] = true; a.ns.Refresh(); eq(zone.text, "No zone quests to share", "nothing left to share"); eq(zone.shown, true); eq(zone.disabled, true)
    a.unshareable[103] = nil; b.online = false; a:Fire("UNIT_CONNECTION"); eq(zone.shown, false, "nobody is online")
end)

test("the zone button says so when everyone already has the zone's quests", function()
    local HAS = "Everyone has your zone quests"
    local a, b, plain, zone = zoneParty()
    b.log = { Quest(100, false, { 0, 8 }), Quest(103, false, { 0, 1 }) }; b:Fire("QUEST_LOG_UPDATE")
    wow.SetParty(a, b); wow.Run(6)
    eq(zone.shown, true); eq(zone.text, HAS); eq(zone.disabled, true); assert(zone.w >= zone:GetTextWidth() + 15, "the text does not fit")
    zone.scripts.OnClick(zone); wow.Run(5); eq(#a.pushed, 0); eq(#a.said, 0)
    a.unshareable[100] = true; a.ns.Refresh(); eq(zone.text, HAS, "also one that cannot be shared")
    a.map = 1426; a.ns.Refresh(); eq(zone.text, "No zone quests to share", "no quests in that zone"); eq(zone.shown, true); eq(zone.disabled, true); a.map = 1
    a.env.PartyMapDB.collapsed = true; a.ns.Refresh(); eq(zone.shown, false, "folded"); a.env.PartyMapDB.collapsed = nil
    b.online = false; a:Fire("UNIT_CONNECTION", "party1", false); eq(zone.shown, false, "nobody is there"); b.online = true; a:Fire("UNIT_CONNECTION", "party1", true); wow.Run(6)
    a.unshareable = {}; table.remove(b.log, 2); b:Fire("QUEST_REMOVED", 103, false); b:Fire("QUEST_LOG_UPDATE"); wow.Run(6); eq(zone.text, "Share zone quests (1)"); eq(zone.disabled, false)
    a.unshareable[103] = true; a.ns.Refresh(); eq(zone.text, "No zone quests to share", "TheNos lacks one that cannot be shared"); eq(zone.shown, true); eq(zone.disabled, true)
    a.unshareable = {}; plain.log = { Quest(100, false, { 0, 8 }), Quest(103, false, { 0, 1 }) }
    wow.SetParty(a, plain); wow.Run(6); eq(zone.text, HAS, "without PartyMap, by what the game says")
    plain.far = true; wow.Run(6); eq(zone.text, "Share zone quests (2)", "too far away to know")
    wow.SetParty(a); eq(zone.shown, false, "alone")
end)

test("Share zone quests stops with the party and skips a dropped quest", function()
    local a, b, plain, zone = zoneParty()
    wow.SetParty(a, b, plain); wow.Run(6)
    zone.scripts.OnClick(zone); eq(#a.pushed, 1)
    table.remove(a.log, 3); wow.Run(10); eq(#a.pushed, 1, "103 was abandoned"); eq(zone.disabled, false)
    a.log[3] = Quest(103, false, { 0, 1 }); a:Fire("QUEST_LOG_UPDATE"); wow.Run(3)
    zone.scripts.OnClick(zone); eq(#a.pushed, 2); wow.SetParty(a); eq(zone.shown, false, "at once"); wow.Run(10)
    eq(#a.pushed, 2, "after leaving"); eq(zone.shown, false)
end)

test("the zone button keeps its space at the bottom of the box", function()
    local a, b, plain, zone = zoneParty()
    wow.SetParty(a, b, plain); wow.Run(6)
    local panel, last = a.env.PartyMapPanel, row(a, "Plain")
    eq(zone.points[1][1], "BOTTOM"); assert(zone.points[1][3] >= 10, "space under the button")
    assert(panel.h - zone.points[1][3] - zone.h >= -last.points[1][3] + last.h + 4, "it covers the last player")
    a.env.PartyMapDB.collapsed = true; a.ns.Refresh(); eq(zone.shown, false, "folded"); eq(panel.h, 24)
end)

test("quests listed under the zone are shared without a position on its map", function()
    local a, b, plain, zone = zoneParty()
    a.log = { { isHeader = true, title = "Westfall", questID = 0 }, Quest(100, false, { 3, 8 }), Quest(600, false, { 0, 1 }), Quest(601, false, { 0, 1 }), Quest(102, false, { 1, 5 }),
        { isHeader = true, title = "Duskwood", questID = 0 }, Quest(103, false, { 0, 1 }), Quest(602, false, { 0, 1 }) }
    a.unshareable[601] = true
    wow.SetParty(a, b, plain); wow.Run(6)
    -- 100 and 103 have a place in zone 1, 102 and 600 are only listed under it, 601 cannot be shared, 602 is elsewhere.
    eq(zone.text, "Share zone quests (4)")
    zone.scripts.OnClick(zone); wow.Run(21); eq(#a.pushed, 4)
    a.map = 1414; a.ns.Refresh(); eq(zone.text, "No zone quests to share", "a continent is not a zone"); eq(zone.shown, true); eq(zone.disabled, true); a.map = 1
    a.env.SlashCmdList.PARTYMAP("report"); wow.Run(1)
    local report = a.env.PartyMapDB.report
    for _, line in ipairs({ "600 can be shared, listed under Westfall", "601 not shareable in the game", "602 not in this zone, listed under Duskwood" }) do
        assert(report:find(line, 1, true), line .. " not in\n" .. report)
    end
    wow.SetParty(a, b); wow.Run(3); a.env.SlashCmdList.PARTYMAP("report"); assert(a.env.PartyMapDB.report:find("100 everyone has it", 1, true))
end)

test("the next quest follows the answers, also with the map closed", function()
    local a, b, plain, zone = zoneParty()
    wow.SetParty(a, b, plain); wow.Run(6)
    zone.scripts.OnClick(zone); a.env.WorldMapFrame.shown = false
    a:Fire("CHAT_MSG_SYSTEM", "Sharing quest with Plain..."); a:Fire("CHAT_MSG_SYSTEM", "Plain has accepted your quest.")
    a:Fire("UI_INFO_MESSAGE", 1, "Plain has accepted your quest."); wow.Run(1.5); eq(#a.pushed, 1, "TheNos has not answered")
    a:Fire("CHAT_MSG_SYSTEM", "TheNos is already on that quest."); wow.Run(0.6); eq(#a.pushed, 2, "well before 3 seconds")
    a:Fire("CHAT_MSG_SYSTEM", "Plain has declined your quest."); a:Fire("CHAT_MSG_SYSTEM", "TheNos has accepted your quest.")
    wow.Run(0.5); eq(#a.pushed, 2); wow.Run(1.5); eq(zone.text, "Quests shared"); wow.Run(20); eq(#a.pushed, 2); eq(zone.disabled, false)
end)

test("a running list cannot be changed by more clicks or another zone", function()
    local a, b, plain, zone = zoneParty()
    wow.SetParty(a, b, plain); wow.Run(6)
    zone.scripts.OnClick(zone); a.map = 2 -- zone 2 has only quest 102
    for _ = 1, 4 do zone.scripts.OnClick(zone); wow.Run(1) end
    eq(#a.pushed, 2); eq(a.pushed[1], 100); eq(a.pushed[2], 103)
    wow.Run(10); eq(#a.pushed, 2); zone.scripts.OnClick(zone); eq(a.pushed[3], 102, "a new list afterwards")
end)

test("a quest somebody was too busy for goes out once more", function()
    local a, b, plain, zone = zoneParty()
    wow.SetParty(a, b, plain); wow.Run(6)
    zone.scripts.OnClick(zone); wow.Run(3.5); eq(#a.pushed, 2)
    a:Fire("CHAT_MSG_SYSTEM", "Plain is busy."); a:Fire("UI_INFO_MESSAGE", 1, "Plain is busy.")
    wow.Run(3); eq(#a.pushed, 3); eq(a.pushed[3], a.pushed[2]); a:Fire("CHAT_MSG_SYSTEM", "Plain is busy.")
    wow.Run(20); eq(#a.pushed, 3, "only once more"); eq(zone.disabled, false)
end)

test("inside a dungeon the button shares that dungeon's quests", function()
    local a, b, plain, zone = zoneParty()
    -- Without a dungeon map the world map is shown and the dungeon's quests have no position.
    a.log = { { isHeader = true, title = "Westfall", questID = 0 }, Quest(100, false, { 3, 8 }),
        { isHeader = true, title = "The Deadmines", questID = 0 }, Quest(500, false, { 0, 1 }), Quest(501, false, { 0, 1 }) }
    a.dungeon, a.map = "Deadmines", 947
    wow.SetParty(a, b, plain); wow.Run(6)
    local dungeon = a.env.PartyMapPanel.dungeon
    eq(dungeon.shown, true); eq(dungeon.text, "Share dungeon quests (2)"); eq(zone.text, "No zone quests to share", "the whole world has no quests of its own"); eq(zone.shown, true); eq(zone.disabled, true)
    a.map = 1; a.ns.Refresh(); eq(zone.text, "Share zone quests (1)", "the zone's map"); eq(dungeon.text, "Share dungeon quests (2)"); a.map = 947
    dungeon.scripts.OnClick(dungeon); wow.Run(13)
    eq(#a.pushed, 2); eq(a.pushed[1], 500); eq(a.pushed[2], 501)
    a.dungeon = "Wailing Caverns"; a.ns.Refresh(); eq(dungeon.shown, false, "no quests for this one")
    a.dungeon, a.map = nil, 1; a.ns.Refresh(); eq(zone.text, "Share zone quests (1)", "outside again"); eq(dungeon.shown, false)
    local Q = a.ns.Quests
    a.dungeon = "Scarlet Monastery - Library"
    eq(Q.IsIn({ header = "Scarlet Monastery" }, Q.GetDungeon()), true); eq(Q.IsIn({ header = "Westfall" }, Q.GetDungeon()), false); eq(Q.IsIn({}, Q.GetDungeon()), false)
end)

-- As with "Stormwind" and "Stormwind Stockade": the heading of the zone is part of the dungeon's name.
test("inside a dungeon named after its zone the dungeon button leaves out the zone's quests", function()
    local a, b, plain, zone = zoneParty()
    a.log = { { isHeader = true, title = "Westfall", questID = 0 }, Quest(100, false, { 3, 8 }), Quest(600, false, { 0, 1 }), Quest(601, false, { 0, 1 }),
        { isHeader = true, title = "Westfall Mines", questID = 0 }, Quest(500, false, { 0, 1 }),
        { isHeader = true, title = "Dusk", questID = 0 }, Quest(102, false, { 0, 1 }) }
    a.log[4].tag = 81 -- a dungeon quest that is listed under the zone
    a.dungeon = "Westfall Mines"
    wow.SetParty(a, b, plain); wow.Run(6)
    local dungeon = a.env.PartyMapPanel.dungeon
    eq(dungeon.text, "Share dungeon quests (2)"); eq(zone.text, "Share zone quests (2)")
    a.env.SlashCmdList.PARTYMAP("report"); wow.Run(1)
    local report = a.env.PartyMapDB.report
    for _, line in ipairs({ "in westfall mines", "100 can be shared, listed under Westfall", "500 can be shared (dungeon)", "601 can be shared (dungeon)" }) do
        assert(report:find(line, 1, true), line .. " not in\n" .. report)
    end
    dungeon.scripts.OnClick(dungeon); wow.Run(20); eq(table.concat(a.pushed, " "), "500 601")
    a.dungeon = "Westfall"; a.ns.Refresh(); eq(dungeon.text, "Share dungeon quests (2)", "the game gives the zone's name")
    a.dungeon = "Duskwood Crypt"; a.ns.Refresh(); eq(dungeon.shown, false, "a heading that is only part of the zone's name")
end)

-- Westfall is zone 1. 100 and 600 are its own quests. 103 has a marker there but is marked as a dungeon quest,
-- and so is 601, which is listed under Westfall. 500 is listed under the dungeon and has no position.
local function dungeonParty()
    local a, b, plain, zone = zoneParty()
    a.log = { { isHeader = true, title = "Westfall", questID = 0 }, Quest(100, false, { 3, 8 }), Quest(600, false, { 0, 1 }), Quest(601, false, { 0, 1 }),
        { isHeader = true, title = "The Deadmines", questID = 0 }, Quest(103, false, { 0, 1 }), Quest(500, false, { 0, 1 }) }
    a.log[4].tag, a.log[6].tag, a.log[7].tag = 81, 81, 81
    wow.SetParty(a, b, plain); wow.Run(6)
    return a, zone, a.env.PartyMapPanel.dungeon, plain
end

test("outside a dungeon its quests have their own button", function()
    local a, zone, dungeon = dungeonParty()
    eq(zone.text, "Share zone quests (2)"); eq(dungeon.shown, true); eq(dungeon.text, "Share dungeon quests (2)")
    a.entrances = { { "Deadmines" } }; a.ns.Refresh(); eq(dungeon.text, "Share dungeon quests (3)", "500 belongs to the entrance on this map")
    dungeon.scripts.OnClick(dungeon); wow.Run(20)
    eq(table.concat(a.pushed, " "), "103 500 601", "none of the zone's quests")
    zone.scripts.OnClick(zone); wow.Run(20)
    eq(table.concat(a.pushed, " "), "103 500 601 100 600", "none of the dungeon's quests")
    a.map = 2; a.ns.Refresh(); eq(dungeon.shown, false, "another zone")
    a.map = 1; a.env.SlashCmdList.PARTYMAP("report"); wow.Run(1)
    assert(a.env.PartyMapDB.report:find("500 can be shared (dungeon), listed under The Deadmines", 1, true))
end)

-- From a player's report: inside Gnomeregan with the map of Wetlands open, the zone button was missing and the
-- report said "not in this zone" for every quest of Wetlands. Gnomeregan's entrance is in Dun Morogh, map 1426.
local function inGnomeregan()
    local a, _, plain, zone = zoneParty()
    a.moreZones = { 1437, 1426 }
    a.log = { { isHeader = true, title = "Wetlands", questID = 0 }, Quest(1132, true, { 1, 1 }), Quest(98072, false, { 0, 8 }), Quest(98282, false, { 0, 1 }),
        { isHeader = true, title = "Gnomeregan", questID = 0 }, Quest(2922, true, { 1, 1 }), Quest(2930, false, { 0, 1 }),
        { isHeader = true, title = "Scarlet Monastery", questID = 0 }, Quest(1050, false, { 0, 1 }),
        { isHeader = true, title = "Duskwood", questID = 0 }, Quest(173, false, { 0, 6 }) }
    for _, i in ipairs({ 6, 7, 9 }) do a.log[i].tag = 81 end
    a.entrances = { [1426] = { "Gnomeregan" } }
    a.map, a.here, a.dungeon = 1437, 1426, "Gnomeregan"
    wow.SetParty(a, plain); wow.Run(6)
    return a, zone, a.env.PartyMapPanel.dungeon
end

test("inside a dungeon the zone button goes by the map you look at", function()
    local a, zone, dungeon = inGnomeregan()
    eq(zone.text, "Share zone quests (3)"); eq(zone.shown, true); eq(dungeon.text, "Share dungeon quests (2)"); eq(dungeon.shown, true)
    a.env.SlashCmdList.PARTYMAP("report"); wow.Run(1)
    local report = a.env.PartyMapDB.report
    for _, line in ipairs({ "map 1437", "in gnomeregan", "1132 can be shared, listed under Wetlands", "98072 can be shared, listed under Wetlands",
        "98282 can be shared, listed under Wetlands", "2922 can be shared (dungeon)", "2930 can be shared (dungeon)",
        "1050 not in this zone", "173 not in this zone" }) do
        assert(report:find(line, 1, true), line .. " not in\n" .. report)
    end
    zone.scripts.OnClick(zone); wow.Run(25); eq(table.concat(a.pushed, " "), "1132 98072 98282", "only the zone's")
    dungeon.scripts.OnClick(dungeon); wow.Run(25); eq(table.concat(a.pushed, " "), "1132 98072 98282 2922 2930", "then only the dungeon's")
end)

test("the map changes only the zone button, and the dungeon only the dungeon button", function()
    local a, zone, dungeon = inGnomeregan()
    a.map = 2; a.ns.Refresh(); eq(zone.text, "Share zone quests (1)", "Duskwood"); eq(dungeon.text, "Share dungeon quests (2)")
    a.map = 1; a.ns.Refresh(); eq(zone.text, "No zone quests to share", "no quests in Westfall"); eq(zone.shown, true); eq(zone.disabled, true); eq(dungeon.text, "Share dungeon quests (2)")
    a.map = 1437; a.dungeon = "Scarlet Monastery - Library"; a.ns.Refresh()
    eq(zone.text, "Share zone quests (3)"); eq(dungeon.text, "Share dungeon quests (1)")
    a.dungeon = "Wailing Caverns"; a.ns.Refresh(); eq(zone.text, "Share zone quests (3)"); eq(dungeon.shown, false)
    a.dungeon = nil; a.ns.Refresh(); eq(zone.text, "Share zone quests (3)", "outside"); eq(dungeon.shown, false, "no entrance in Wetlands")
end)

test("inside a dungeon the quests of another dungeon on the map are for neither button", function()
    local a, zone, dungeon = inGnomeregan()
    a.entrances[1437] = { "Scarlet Monastery" }; a.log[2].tag = 81 -- listed under Wetlands but marked as a dungeon quest
    a.ns.Refresh(); eq(zone.text, "Share zone quests (2)"); eq(dungeon.text, "Share dungeon quests (2)")
    a.log[9].tag = nil; a.ns.Refresh(); eq(zone.text, "Share zone quests (2)", "without the game's mark"); eq(dungeon.text, "Share dungeon quests (2)")
    a.dungeon = nil; a.ns.Refresh(); eq(zone.text, "Share zone quests (2)"); eq(dungeon.text, "Share dungeon quests (2)", "outside: for the dungeon on this map")
end)

test("only one of the two buttons shares at a time", function()
    local a, zone, dungeon = dungeonParty()
    dungeon.scripts.OnClick(dungeon)
    eq(dungeon.text, "Sharing (2 left)"); eq(zone.text, "Share zone quests (2)"); eq(zone.disabled, true); eq(dungeon.disabled, true)
    for _ = 1, 5 do zone.scripts.OnClick(zone); wow.Run(1) end
    eq(#a.pushed, 2); wow.Run(10); eq(#a.pushed, 2, "clicks on the other button must not be kept for later")
    eq(zone.disabled, false); eq(dungeon.disabled, false)
end)

test("the two buttons do not overlap and the zone button stays in place", function()
    local a, zone, dungeon = dungeonParty()
    local panel, last = a.env.PartyMapPanel, row(a, "Plain")
    local bottom, height = zone.points[1][3], panel.h
    assert(dungeon.points[1][3] >= bottom + zone.h + 4, "they overlap")
    assert(height - dungeon.points[1][3] - dungeon.h >= -last.points[1][3] + last.h + 4, "it covers the last player")
    a.log[6], a.log[7], a.log[4].tag = nil, nil, nil; a:Fire("QUEST_LOG_UPDATE"); wow.Run(3)
    eq(dungeon.shown, false); eq(zone.points[1][3], bottom); eq(panel.h, height - 24)
end)

test("without the game's dungeon marks everything stays with the zone", function()
    local a, zone, dungeon = dungeonParty()
    a.env.C_EncounterJournal, a.env.C_QuestLog.GetQuestTagInfo = nil, nil
    a.ns.Refresh(); eq(zone.text, "Share zone quests (4)"); eq(dungeon.shown, false)
end)

test("the panel lists only other players and never draws the local player", function()
    local a = client("Alex", { Quest(100, false, { 3, 8 }) }, { [103] = true })
    local function rows()
        local n = 0
        for _, frame in ipairs(a.frames) do if frame.member and frame.shown then n = n + 1; eq(frame.member.isSelf, false) end end
        return n
    end
    wow.Run(5); eq(rows(), 0); eq(a.env.PartyMapPanel.alone.shown, true); eq(wow.total, 0, "messages while alone")
    eq(#a:OpenMap(), 0)
    local b = client("Bo"); wow.SetParty(a, b); wow.Run(5)
    eq(rows(), 1); eq(a.env.PartyMapPanel.alone.shown, false); eq(#a:OpenMap(), 0)
    assert(b:Member("Alex").active[100], "own quests are still shared")
end)

test("markers appear on their own zone and on the continent, not on other zones", function()
    local b = pair() -- Alex, whose quest 102 is in zone 2
    local a = wow.clients[2]
    a.ns.SetShown(a:Member("Alex"), true)
    eq(#a:OpenMap(), 0)
    a.map = 2; local pins = a:OpenMap(); eq(#pins, 1); eq(math.floor(pins[1].points[1][4]), 501)
    a.map = 1414; pins = a:OpenMap(); eq(#pins, 1); eq(math.floor(pins[1].points[1][4]), math.floor(1002 * 0.75))
    assert(b.ns.version)
end)

test("quests without a position still sync, and unknown text is requested", function()
    local a = client("Alex")
    local b = client("Bo", { Quest(777, false, { 1, 8 }) })
    wow.SetParty(a, b); wow.Run(6)
    eq(#a:Member("Bo").active[777].points, 0)
    a.ns.SetShown(a:Member("Bo"), true); eq(#a:OpenMap(), 0)
    eq(a.ns.Quests.GetName(777), "Quest 777"); eq(a.asked, 777); eq(a.ns.Quests.GetObjectiveName(777, 2), "Objective 2")
end)

test("an older PartyMap is named as the problem", function()
    local a = pair()
    a:Fire("CHAT_MSG_ADDON", "PartyMap1", "H:1:0.1.1", "PARTY", "TheNos")
    eq(a.ns.Sync.GetStatus(a:Member("TheNos")), "incompatible")
end)

test("a missing name at login is retried", function()
    local a = wow.NewClient({ name = "Alex", log = { Quest(100, false, { 1, 8 }) } })
    a.secret = true; a:Load(); wow.Run(5); eq(#a.ns.Sync.members, 0)
    a.secret = false; wow.Run(5); eq(count(a.ns.Sync.members[1].active), 1)
end)

test("loading screens and failed quests are not shared as changes", function()
    local a, b = pair()
    b:Fire("PLAYER_LEAVING_WORLD")
    for _, q in ipairs(b.log) do q.saved, q.objectives, q.complete = q.objectives, {}, false end
    b:Fire("QUEST_LOG_UPDATE"); wow.Run(4)
    eq(a:Member("TheNos").active[100].ready, false)
    for _, q in ipairs(b.log) do q.objectives = q.saved end
    b.log[1].failed = true
    b:Fire("PLAYER_ENTERING_WORLD"); wow.Run(3)
    eq(a:Member("TheNos").active[100], nil)
end)

test("raids pause sharing", function()
    local a = pair()
    wow.raid = true; a:Fire("GROUP_ROSTER_UPDATE")
    eq(#a.ns.Sync.members, 1)
end)

test("status command runs", function()
    local a = pair(); a.env.SlashCmdList.PARTYMAP(""); assert(#a.prints >= 4)
    eq(a.ns.lastError, nil); eq(#a.errors, 0)
end)

-- Alex and Bo, both with the given logs, and Bo ticked on Alex's map.
local function shared(mine, theirs, options)
    local a, b = client("Alex", mine, nil, options), client("Bo", theirs)
    wow.SetParty(a, b); wow.Run(8)
    a.ns.SetShown(a:Member("Bo"), true)
    return a, b
end
local function split(pins)
    local badges, markers = {}, {}
    for _, pin in ipairs(pins) do table.insert(pin.isBadge and badges or markers, pin) end
    return badges, markers
end

test("the quest title has the game's difficulty color for the reader's level", function()
    local a = shared({}, { Quest(103, false, { 1, 8 }) })
    local pin, name = a:OpenMap()[1], wow.places[103].name
    local function title(level)
        a.level, wow.places[103].level = level, 20
        a:Tooltip(pin)
        return table.concat(a.env.GameTooltip.colors[name], " ")
    end
    local function native(difficulty)
        local c = wow.difficultyColors[difficulty]
        return table.concat({ c.r, c.g, c.b }, " ")
    end
    eq(title(10), native(4)); eq(title(16), native(3)); eq(title(20), native(2)); eq(title(24), native(1)); eq(title(30), native(0))
    -- Until the game has loaded the quest its answer is wrong, so the title waits in white.
    a.notLoaded[103] = true; a.asked = nil
    eq(title(10), "1 1 1"); eq(a.asked, 103)
    a.notLoaded[103] = nil; a:Fire("QUEST_DATA_LOAD_RESULT", 103, true); a:OpenMap()
    eq(table.concat(a.env.GameTooltip.colors[name], " "), native(4), "an open tooltip follows")
    a.env.C_PlayerInfo.GetContentDifficultyQuestForPlayer = function() error("not available") end
    eq(title(10), "1 1 1")
    wow.places[103].level = nil
end)

test("a shared quest adds a large diamond to the game's own marker", function()
    local a = shared({ Quest(103, false, { 2, 8 }) }, { Quest(103, false, { 5, 8 }) })
    a.gamePins = { a:Marker(0.6, 0.1, 20, { questID = 103 }) }
    local badges, markers = split(a:OpenMap())
    eq(#badges, 1); eq(#markers, 0); eq(badges[1].dotCount, 1); eq(badges[1].icon.shown, false)
    local x, y = a:At(badges[1])
    eq(badges[1].dots[1].border.w, 21); eq(badges[1].dots[1].w, 18)
    assert(math.abs(x - 601.2) < 0.1 and y >= 66.8 + 10 + 10.4, "the diamond covers the marker: " .. x .. " " .. y)
    local text = a:Tooltip(badges[1])
    assert(text:find("You | In progress", 1, true) and text:find("2/8", 1, true) and text:find("Bo | In progress", 1, true) and text:find("5/8", 1, true), text)
    a.ns.SetShown(a:Member("Bo"), false); eq(#a:OpenMap(), 0, "toggle")
end)

test("a shared quest without an existing marker still gets its own", function()
    local a = shared({ Quest(103, false, { 2, 8 }) }, { Quest(103, false, { 5, 8 }) })
    local badges, markers = split(a:OpenMap()); eq(#badges, 0); eq(#markers, 1)
    a.gamePins = { a:Marker(0.6, 0.1, 20, { questID = 103 }) } -- it appears later, while the map is open
    wow.now = wow.now + 1
    badges, markers = split(a:OpenMap()); eq(#badges, 1); eq(#markers, 0)
    a.gamePins[1].shown = false; wow.now = wow.now + 1
    badges, markers = split(a:OpenMap()); eq(#badges, 0); eq(#markers, 1)
end)

test("different states of one quest keep separate markers", function()
    local a = shared({ Quest(103, false, { 2, 8 }) }, { Quest(103, true, { 8, 8 }) })
    a.gamePins = { a:Marker(0.6, 0.1, 20, { questID = 103 }) }
    local badges, markers = split(a:OpenMap()); eq(#badges, 0); eq(#markers, 1); eq(kinds(markers).complete, 1)
end)

test("an objective only the other player still needs keeps its marker", function()
    local a = shared({ Quest(103, false, { 8, 8 }, { 0, 1 }) }, { Quest(103, false, { 3, 8 }, { 1, 1 }) })
    a.gamePins = { a:Marker(0.6, 0.1, 20, { questID = 103 }) }
    local badges, markers = split(a:OpenMap()); eq(#badges, 0); eq(#markers, 1)
end)

test("one place of a shared quest merges, the other keeps its marker", function()
    local a, b = shared({ Quest(103, false, { 2, 8 }) }, { Quest(100, false, { 5, 8 }) })
    a.log[1] = Quest(100, false, { 1, 8 }); wow.Run(5)
    a.ns.Sync.members[1].active[100].points = { { map = 1, x = 0.4, y = 0.4 } }
    a.gamePins = { a:Marker(0.4, 0.4, 20, { questID = 100 }) }
    a.ns.Map.dirty = true
    local badges, markers = split(a:OpenMap()); eq(#badges, 1); eq(#markers, 1); assert(b)
end)

test("Questie's icons are left alone, and its available quests only take up space", function()
    local a = shared({ Quest(103, false, { 1, 8 }) }, { Quest(103, false, { 2, 8 }), Quest(101, true, { 1, 1 }) }, { withQuestie = true })
    local own = a:Marker(0.6, 0.1, 16, { data = { Id = 103, Type = "monster" } })
    local available = a:Marker(0.8, 0.8, 16, { data = { Id = 101, Type = "available" } }) -- where Bo turns in 101
    local party = a:Marker(0.5, 0.5, 16, { data = { Id = 100, Type = "monster", ObjectiveData = { IsPartyObjective = true } } })
    local mini = a:Marker(0.6, 0.1, 16, { miniMapIcon = true, data = { Id = 103, Type = "monster" } })
    for i, icon in ipairs({ own, available, party, mini }) do rawset(a.env, "QIcon" .. i, icon) end
    a.modules.QuestieMap = { questIdFrames = { [103] = { "QIcon1", "QIcon4" }, [101] = { "QIcon2" }, [100] = { "QIcon3" } }, manualFrames = { any = { [1] = {} } } }
    local before = {}
    for _, icon in ipairs({ own, available }) do before[icon] = {}; for key, value in pairs(icon) do before[icon][key] = value end end
    local badges, markers = split(a:OpenMap())
    eq(#badges, 1); eq(#markers, 1); eq(a.ns.Map.stats.existing, 3)
    local x, y = a:At(markers[1])
    assert(math.sqrt((x - 801.6) ^ 2 + (y - 534.4) ^ 2) >= 8 + 9, "the turn-in covers Questie's available quest")
    for icon, fields in pairs(before) do
        for key, value in pairs(icon) do eq(fields[key], value, "Questie icon field " .. key) end
        eq(#icon.points, 0); eq(icon.shown, true)
    end
    eq(a.ns.lastError, nil)
end)

test("no marker covers another at any zoom level", function()
    local mine, theirs = {}, {}
    for i = 1, 25 do
        wow.places[2000 + i] = { name = "Q" .. i, target = "x", finish = { 1, 0.5 + i % 5 * 0.012, 0.5 + i / 5 * 0.012 } }
        theirs[i] = Quest(2000 + i, true, { 1, 1 })
    end
    local a = shared(mine, theirs)
    a.gamePins = { a:Marker(0.5, 0.5, 24, { questID = 5 }), a:Marker(0.52, 0.52, 24, {}), a:Marker(0.55, 0.51, 24, {}) }
    for _, scale in ipairs({ 0.6, 1, 1.7, 3 }) do
        a.scale = scale
        local pins, quests, boxes = a:OpenMap(), {}, {}
        for _, m in ipairs(a.gamePins) do boxes[#boxes + 1] = { m.x * 1002 * scale, m.y * 668 * scale, 12 } end
        for _, pin in ipairs(pins) do
            local x, y = a:At(pin); boxes[#boxes + 1] = { x, y, 9 }
            for _, entry in ipairs(pin.entries) do quests[entry.questId] = true end
        end
        eq(count(quests), 25, "quests at scale " .. scale)
        for i = 1, #boxes do for j = i + 1, #boxes do
            local p, q = boxes[i], boxes[j]
            if j > 3 then assert(math.sqrt((p[1] - q[1]) ^ 2 + (p[2] - q[2]) ^ 2) >= p[3] + q[3], "overlap at scale " .. scale) end
        end end
    end
end)

test("diamonds of quests that are not shared are small and keep clear of other markers", function()
    local a = shared({}, { Quest(103, false, { 1, 8 }) })
    a.gamePins = { a:Marker(0.6, 0.1, 20, {}) }
    local pin = a:OpenMap()[1]
    eq(pin.border.w, 13); eq(pin.diamond.w, 10); eq(pin.w, 13, "area to hover over")
    local x, y = a:At(pin)
    assert(math.sqrt((x - 601.2) ^ 2 + (y - 66.8) ^ 2) >= 10 + 6.5, "overlap")
end)

test("a shared diamond takes a free side of its marker, and shrinks when the quest is dropped", function()
    local a = shared({ Quest(103, false, { 1, 8 }) }, { Quest(103, false, { 2, 8 }) })
    a.gamePins = { a:Marker(0.6, 0.1, 20, { questID = 103 }), a:Marker(0.6, 0.1 + 20 / 668, 20, {}) } -- one right below
    local badges = split(a:OpenMap())
    local x, y = a:At(badges[1])
    assert(x > 601.2 + 18 and math.abs(y - 66.8) < 0.1, "right side: " .. x .. " " .. y)
    a.log = {}; a.gamePins = {}; a:Fire("QUEST_REMOVED"); wow.Run(3)
    local none, markers = split(a:OpenMap())
    eq(#none, 0); eq(#markers, 1); eq(markers[1].border.w, 13); eq(markers[1].border.shown, true)
    for _, dot in ipairs(markers[1].dots) do eq(dot.shown, false) end
end)

test("quest markers are diamonds in the player's color, not round like player dots", function()
    local a = shared({ Quest(103, false, { 1, 8 }) }, { Quest(103, false, { 2, 8 }), Quest(100, false, { 0, 8 }) })
    a.gamePins = { a:Marker(0.6, 0.1, 20, { questID = 103 }) }
    local badges, markers = split(a:OpenMap())
    local color = a:Member("Bo").color
    for _, texture in ipairs({ badges[1].dots[1], markers[1].diamond }) do
        eq(texture.texture, "Interface\\AddOns\\PartyMap\\Diamond.tga"); eq(texture.shown, true)
        for i = 1, 3 do eq(texture.color[i], color[i]) end
    end
    local file = assert(io.open("PartyMap/Diamond.tga", "rb"))
    eq(#file:read("a"), 18 + 32 * 32 * 4); file:close()
end)

test("several members on one shared quest sit side by side", function()
    local a, b = client("Alex", { Quest(103, false, { 1, 8 }) }), client("Bo", { Quest(103, false, { 2, 8 }) })
    local c = client("Cy", { Quest(103, false, { 3, 8 }) })
    wow.SetParty(a, b, c); wow.Run(8)
    a.ns.SetShown(a:Member("Bo"), true); a.ns.SetShown(a:Member("Cy"), true)
    a.gamePins = { a:Marker(0.6, 0.1, 20, { questID = 103 }) }
    local badges, markers = split(a:OpenMap())
    eq(#badges, 1); eq(#markers, 0); eq(badges[1].dotCount, 2); eq(badges[1].w, 42)
    eq(badges[1].dots[2].points[1][2] - badges[1].dots[1].points[1][2], 21)
end)

-- What a marker's row of symbols shows: "?" for a finished quest, "<>" for one in progress.
local function symbols(pin)
    local list = {}
    for i = 1, pin.dotCount do
        local dot = pin.dots[i]
        local isDiamond = dot.texture:find("Diamond", 1, true) ~= nil
        eq(dot.shown, true); eq(dot.border.shown, isDiamond); eq(dot.desaturated or false, not isDiamond)
        list[i] = isDiamond and "<>" or "?"
    end
    return table.concat(list, " ")
end

test("a shared quest shows a ? once that player has finished it, and a diamond until then", function()
    local place = wow.places[103].finish
    local a, b = shared({ Quest(103, true, { 8, 8 }) }, { Quest(103, true, { 8, 8 }) })
    a.map = place[1]; a.gamePins = { a:Marker(place[2], place[3], 20, { questID = 103 }) }
    local badges, markers = split(a:OpenMap()); eq(#badges, 1); eq(#markers, 0); eq(symbols(badges[1]), "?")
    local blue = a:Member("Bo").color; eq(badges[1].dots[1].color[3], blue[3], "in their color"); eq(badges[1].dots[1].w, 21)
    -- The same marker goes back to a diamond.
    a.map = 1; a.log = { Quest(103, false, { 2, 8 }) }; b.log = { Quest(103, false, { 5, 8 }) }
    a:Fire("QUEST_LOG_UPDATE"); b:Fire("QUEST_LOG_UPDATE"); wow.Run(6)
    a.gamePins = { a:Marker(0.6, 0.1, 20, { questID = 103 }) }
    badges = split(a:OpenMap()); eq(#badges, 1); eq(symbols(badges[1]), "<>"); eq(badges[1].dots[1].w, 18)
end)

test("finished and unfinished quests in one place each have their own symbol", function()
    -- 101 is still to do at the place where 100 is handed in.
    local a = shared({}, { Quest(101, false, { 0, 1 }), Quest(100, true, { 8, 8 }) })
    local pins = a:OpenMap()
    eq(#pins, 1); eq(pins[1].icon.shown, true); eq(symbols(pins[1]), "? <>")
end)

-- Alex has PartyMap, Plain does not. The game still tells Alex about the quests they both have.
local function common(mine, theirs, options)
    local a = client("Alex", mine, nil, options)
    local plain = wow.NewClient({ name = "Plain", log = theirs })
    wow.SetParty(a, plain); wow.Run(3)
    a.ns.SetShown(a:Member("Plain"), true)
    return a, plain
end

test("without PartyMap on their side, quests in common show with their progress", function()
    local a, plain = common({ Quest(103, false, { 2, 8 }), Quest(100, false, { 1, 8 }) }, { Quest(103, false, { 5, 8 }), Quest(102, false, { 4, 5 }) })
    a.gamePins = { a:Marker(0.6, 0.1, 20, { questID = 103 }) }
    local badges, markers = split(a:OpenMap())
    eq(#badges, 1); eq(#markers, 0, "102 is not in common, and nothing may be made up about it")
    local text = a:Tooltip(badges[1])
    assert(text:find("You | In progress", 1, true) and text:find("2/8", 1, true) and text:find("Plain | In progress", 1, true) and text:find("5/8", 1, true), text)
    plain.log[1].objectives[1].numFulfilled = 6; a:Fire("UNIT_QUEST_LOG_CHANGED", "party1"); wow.Run(1)
    assert(a:Tooltip(a:OpenMap()[1]):find("6/8", 1, true), "progress follows")
    plain.log = {}; a:Fire("UNIT_QUEST_LOG_CHANGED", "party1"); wow.Run(1); eq(#a:OpenMap(), 0, "they dropped it")
    wow.Run(25); eq(a.ns.Sync.GetStatus(a:Member("Plain")), "missing")
    plain.log = { Quest(103, false, { 0, 8 }) }; wow.Run(4); eq(#a:OpenMap(), 1, "also without any event")
    assert(row(a, "Plain").name.text:find("no PartyMap", 1, true)); eq(row(a, "Plain").alpha, 1)
    plain.far = true; wow.Run(4); eq(#a:OpenMap(), 0, "the game stopped telling"); eq(row(a, "Plain").alpha, 0.65)
end)

test("a player without PartyMap who is too far away is marked as such", function()
    local a, plain = common({ Quest(103, false, { 2, 8 }) }, { Quest(103, false, { 5, 8 }) })
    local function label() return row(a, "Plain").name.text end
    local function hover() local r = row(a, "Plain"); r.scripts.OnEnter(r); return table.concat(a.env.GameTooltip.lines, "\n") end
    wow.Run(25); assert(label():find("(no PartyMap)", 1, true), label()); assert(hover():find("while they are near you", 1, true), hover())
    plain.far = true
    for _ = 1, 4 do a:Fire("QUEST_LOG_UPDATE"); wow.Run(1) end
    assert(label():find("(no PartyMap)", 1, true), "silent for a moment may be a loading screen")
    wow.Run(5); assert(label():find("(too far away)", 1, true), label()); eq(#a:OpenMap(), 0); eq(row(a, "Plain").alpha, 0.65)
    assert(hover():find("Too far away", 1, true) and hover():find("They come back when you are closer", 1, true), hover())
    eq(a.env.PartyMapPanel.share.shown, true, "they can still be invited")
    plain.far = false; wow.Run(4); assert(label():find("(no PartyMap)", 1, true), label()); eq(#a:OpenMap(), 1, "back again")
    -- Near, but without any quest in common, is not far away.
    plain.log = {}; wow.Run(10); eq(#a:OpenMap(), 0); assert(label():find("(no PartyMap)", 1, true), label())
    -- Nothing to ask the game about, or no way to ask, says nothing about the distance.
    plain.far, a.log = true, {}; a:Fire("QUEST_LOG_UPDATE"); wow.Run(10); assert(label():find("(no PartyMap)", 1, true), label())
    a.log = { Quest(103, false, { 2, 8 }) }; a:Fire("QUEST_LOG_UPDATE"); wow.Run(10); assert(label():find("(too far away)", 1, true), label())
    a.env.C_TooltipInfo = nil; wow.Run(10); assert(label():find("(no PartyMap)", 1, true), label()); eq(#a.errors, 0)
end)

test("only the far player is marked, and a new player first counts as waiting", function()
    local a, plain = common({ Quest(103, false, { 2, 8 }) }, { Quest(103, false, { 5, 8 }) })
    local other = wow.NewClient({ name = "Other", log = { Quest(103, false, { 1, 8 }) } }); other.far = true
    wow.SetParty(a, plain, other); wow.Run(10)
    assert(row(a, "Other").name.text:find("(waiting)", 1, true)); wow.Run(20)
    assert(row(a, "Other").name.text:find("(too far away)", 1, true)); assert(row(a, "Plain").name.text:find("(no PartyMap)", 1, true))
    eq(next(a:Member("Plain").common) ~= nil, true); eq(next(a:Member("Other").common), nil)
end)

-- What the game does with the messages between two zones is not simulated: they are party messages, which the
-- game sends to the whole party. This shows that PartyMap itself adds no limit.
test("with PartyMap on both sides, distance, zone and dungeon make no difference", function()
    local a = client("Alex", { Quest(103, false, { 2, 8 }) })
    local b = client("Bo", { Quest(103, false, { 5, 8 }), Quest(102, false, { 1, 5 }) })
    wow.SetParty(a, b); a.ns.SetShown(a:Member("Bo"), true); wow.Run(8)
    a.map, a.here, b.map, b.here, b.dungeon = 1, 1, 2, 2, "Gnomeregan"; a.far, b.far = true, true
    b:Fire("PLAYER_ENTERING_WORLD"); wow.Run(200)
    eq(a.ns.Sync.GetStatus(a:Member("Bo")), "synced"); eq(b.ns.Sync.GetStatus(b:Member("Alex")), "synced")
    eq(row(a, "Bo").name.text, "Bo", "no note behind the name"); eq(#a:OpenMap(), 1)
    b.log = { Quest(103, false, { 6, 8 }), Quest(102, false, { 1, 5 }), Quest(100, false, { 1, 8 }) }; b:Fire("QUEST_LOG_UPDATE"); wow.Run(5)
    local quests = a:Member("Bo").active
    eq(quests[103].objectives[1].have, 6, "progress from the other zone"); eq(quests[100] ~= nil, true, "a new quest from the other zone")
    a.map = 2; eq(#a:OpenMap(), 1, "on the map of their zone")
    a.env.SlashCmdList.PARTYMAP("report")
    local report = a.env.PartyMapDB.report
    assert(report:find("Blue: synced", 1, true) and report:find("listed by the game false, visible false, on map 2", 1, true), report)
end)

-- From a player's report: after sharing, leaving the dungeon and a boss fight, all markers were gone. Only the
-- distance to the others does that.
test("sharing, moving and blocked messages leave the quests in common alone", function()
    local a, zone = inGnomeregan()
    local mates = { wow.NewClient({ name = "One" }), wow.NewClient({ name = "Two" }), wow.NewClient({ name = "Three" }) }
    for _, mate in ipairs(mates) do mate.log = { Quest(1132, false, { 0, 1 }), Quest(2930, false, { 0, 1 }) } end
    wow.SetParty(a, table.unpack(mates)); wow.Run(25)
    local function check(expected, when)
        for _, member in ipairs(a.ns.Sync.members) do if not member.isSelf then eq(count(member.common), expected, when) end end
    end
    check(2, "together"); zone.scripts.OnClick(zone); wow.Run(30); eq(#a.pushed > 0, true); check(2, "after sharing")
    a.dungeon, a.map, a.here = nil, 2, 2; a:Fire("PLAYER_ENTERING_WORLD"); wow.Run(8); check(2, "another zone")
    wow.SetParty(a, mates[1], mates[2]); wow.Run(6); check(2, "someone left")
    a.lockdown = true; wow.Run(80); check(2, "blocked messages"); a.lockdown = false; wow.Run(10)
    for _, mate in ipairs(mates) do mate.far = true end; wow.Run(10); check(0, "far away")
    a.env.SlashCmdList.PARTYMAP("report")
    local report = a.env.PartyMapDB.report
    for _, line in ipairs({ "you on map 2, not in a dungeon, messages blocked by the game: false", ": far, shown", "listed by the game false, visible false",
        "you: map 1426, in a dungeon", "you: map 2\n", "share zone quests: 98072 98282", "share zone quests: done, 2 sent", "member: left", "member: far",
        "send failed: 11 (the game blocks addon messages", "sending works again after" }) do
        assert(report:find(line, 1, true), line .. " not in\n" .. report)
    end
    local _, times = report:gsub("send failed", ""); eq(times, 1, "one line for one block")
    for _, name in ipairs({ "One", "Two", "Three", "Alex" }) do eq(report:find(name, 1, true), nil, name) end
    for _, mate in ipairs(mates) do mate.far = false end; wow.Run(4); check(2, "together again")
end)

test("a quest in common at another step never claims a place it does not know", function()
    -- Alex can hand it in. Plain is still working on it, and the game does not tell Alex where.
    local a = common({ Quest(103, true, { 8, 8 }) }, { Quest(103, false, { 5, 8 }) })
    eq(#a:OpenMap(), 0, "no marker of its own")
    local place = wow.places[103].finish
    a.map = place[1]; a.gamePins = { a:Marker(place[2], place[3], 20, { questID = 103 }) }
    local badges, markers = split(a:OpenMap()); eq(#badges, 1); eq(#markers, 0)
    local text = a:Tooltip(badges[1])
    assert(text:find("You | Ready to turn in", 1, true) and text:find("Plain | In progress", 1, true) and text:find("5/8", 1, true), text)
    eq(symbols(badges[1]), "<>", "Plain has not finished it")
    wow.Reset()
    a = common({ Quest(103, false, { 5, 8 }) }, { Quest(103, true, { 8, 8 }) }); eq(#a:OpenMap(), 0)
    a.gamePins = { a:Marker(0.6, 0.1, 20, { questID = 103 }) }
    badges = split(a:OpenMap()); eq(#badges, 1); eq(symbols(badges[1]), "?", "Plain has finished it")
    assert(a:Tooltip(badges[1]):find("Plain | Ready to turn in", 1, true))
end)

test("progress the game does not give is not made up", function()
    for _, answer in ipairs({ function() return nil end, function() return {} end, function() return wow.SECRET end, function() return { lines = wow.SECRET } end,
        function() return { lines = { { type = 18, leftText = "Plain" }, { type = 0, leftText = "Something new" } } } end,
        function() return { lines = { { type = 18, leftText = wow.SECRET }, { type = 8, leftText = wow.SECRET, completed = wow.SECRET } } } end,
        function() return { lines = { { type = 18, leftText = "Somebody" }, { type = 8, leftText = "- 7/8 Wolf slain", completed = false } } } end }) do
        wow.Reset()
        local a = common({ Quest(103, false, { 2, 8 }) }, { Quest(103, false, { 5, 8 }) })
        a.env.C_TooltipInfo.GetQuestPartyProgress = answer
        wow.Run(4)
        a.gamePins = { a:Marker(0.6, 0.1, 20, { questID = 103 }) }
        local pins = a:OpenMap(); eq(#pins, 1)
        local text = a:Tooltip(pins[1])
        assert(text:find("Plain | On this quest", 1, true) and not text:find("7/8", 1, true), text)
        a.env.SlashCmdList.PARTYMAP("report"); eq(a.env.PartyMapDB.report:find("section failed", 1, true), nil)
    end
    wow.Reset()
    local a = common({ Quest(103, false, { 2, 8 }) }, { Quest(103, false, { 5, 8 }) })
    a.env.C_QuestLog.IsUnitOnQuest = function() return wow.SECRET end; wow.Run(4); eq(#a:OpenMap(), 0, "a hidden answer")
    a.env.C_TooltipInfo = nil; a.env.C_QuestLog.IsUnitOnQuest = nil; wow.Run(4); eq(#a:OpenMap(), 0, "a game without these functions")
end)

test("with several players on one quest, everyone gets their own progress", function()
    local a = client("Alex", { Quest(103, false, { 2, 8 }) })
    local one, two = wow.NewClient({ name = "Plain", log = { Quest(103, false, { 5, 8 }) } }), wow.NewClient({ name = "Mira", fullName = "Mira Stone", log = { Quest(103, true, { 8, 8 }) } })
    wow.SetParty(a, one, two); wow.Run(3)
    eq(a:Member("Plain").common[103].objectives[1].have, 5); eq(a:Member("Plain").common[103].ready, false)
    eq(a:Member("Mira Stone").common[103].ready, true); eq(a:Member("Mira Stone").common[103].objectives[1].have, 8)
end)

test("everything a member shares replaces the quests in common", function()
    local a = client("Alex", { Quest(103, false, { 2, 8 }) })
    local b = client("Bo", { Quest(103, false, { 5, 8 }), Quest(102, false, { 1, 5 }) })
    wow.drop = function() return true end
    wow.SetParty(a, b); wow.Run(4)
    eq(count(a:Member("Bo").common), 1); eq(a:Member("Bo").active, nil)
    wow.drop = nil; wow.Run(60)
    eq(count(a:Member("Bo").active), 2); eq(a:Member("Bo").common, nil)
    assert(a.env.IsInGroup()); eq(#a.errors, 0)
end)

test("the report shows what the game tells about the party, without names", function()
    local a = common({ Quest(103, false, { 2, 8 }) }, { Quest(103, false, { 5, 8 }) })
    a.env.SlashCmdList.PARTYMAP("report"); a.env.SlashCmdList.PARTYMAP("")
    local report = a.env.PartyMapDB.report
    for _, part in ipairs({ "103 Blue true", "1 in common", "leftText=<text> type=18", "completed=false leftText=<text> type=8" }) do assert(report:find(part, 1, true), part .. " not in\n" .. report) end
    eq(report:find("Plain", 1, true), nil)
    assert(table.concat(a.prints, "\n"):find("1 quests in common", 1, true), table.concat(a.prints, "\n"))
end)

test("a quest the other player already has is not shared again", function()
    local a, _, plain, zone = zoneParty()
    plain.log = { Quest(100, false, { 0, 8 }) }; plain.answer = function() return "accepted" end
    wow.SetParty(a, plain); wow.Run(6); eq(zone.text, "Share zone quests (1)")
    zone.scripts.OnClick(zone); wow.Run(12); eq(table.concat(a.pushed, " "), "103"); eq(a.said[1].text, "Shared 1 quest via PartyMap")
end)

test("clicking shows the quest and changes nothing", function()
    local a = shared({ Quest(102, false, { 1, 8 }) }, { Quest(100, true, { 8, 8 }), Quest(101, true, { 1, 1 }) })
    local pin = a:OpenMap()[1]
    eq(pin.clickable, true); eq(pin.passes[1], "RightButton")
    a:Click(pin, "RightButton"); eq(a.opened, nil)
    a:Click(pin); eq(a.opened, "quest:100:0"); eq(a.link, "|cffffff00|Hquest:100:0|h[Wolves]|h|r")
    a.ns.Map.dirty = true; a:OpenMap()
    a:Click(pin); eq(a.opened, "quest:101:0"); a:Click(pin); eq(a.opened, "quest:100:0")
    assert(a:Tooltip(pin):find("again for the next quest", 1, true))
    a.opened, a.shift = nil, true
    a:Click(pin); eq(a.opened, nil); assert(a.inserted:find("Hquest:", 1, true))
    eq(#a.log, 1); eq(a.log[1].questID, 102)
end)

test("markers made in combat become clickable afterwards", function()
    local a = shared({}, { Quest(103, false, { 1, 8 }) })
    a.combat = true
    local pin = a:OpenMap()[1]
    eq(pin.clickable, nil); eq(pin.clicks, false); assert(not a:Tooltip(pin):find("Click", 1, true))
    a.combat = false; a:Fire("PLAYER_REGEN_ENABLED"); eq(pin.clickable, true); eq(pin.clicks, true)
end)

test("a Questie that changed inside never hides markers", function()
    local a = shared({}, { Quest(103, false, { 1, 8 }) }, { withQuestie = true })
    a.modules.QuestieMap = { questIdFrames = 5 }
    eq(#a:OpenMap(), 1); eq(#a.errors, 0)
end)

test("report covers versions, party and game quest data, without names", function()
    local a = pair()
    a.ns.SetShown(a:Member("TheNos"), true); a:OpenMap()
    a.env.SlashCmdList.PARTYMAP("report"); wow.Run(3)
    local report = a.env.PartyMapDB.report
    for _, part in ipairs({ "PartyMap 0.1.16", "Blue: synced, shown true, 2 quests", "102 active 1/5 @2 0.500 0.500", "questPOI: 1",
        "GetQuestsOnMap: 0 results", "TaskQuest.GetQuestsOnMap: function missing", "Blue member: synced" }) do
        assert(report:find(part, 1, true), part .. " not in\n" .. report)
    end
    for _, private in ipairs({ "Alex", "TheNos", "section failed" }) do assert(not report:find(private, 1, true), private .. " in\n" .. report) end
    eq(report:find("vailable"), nil); eq(#a.errors, 0)
    eq(a.env.PartyMapReport.shown, true)
end)

test("errors reach both the game and the report", function()
    local a = pair()
    a.ns.Sync.FindSender = function() error("boom") end
    for _ = 1, 3 do a:Fire("CHAT_MSG_ADDON", "PartyMap1", "H:1:x", "PARTY", "TheNos") end
    a.env.SlashCmdList.PARTYMAP("report"); wow.Run(3)
    assert(#a.errors >= 3); assert(a.env.PartyMapDB.report:find("%dx .-boom"))
end)

assert(loadfile(dir .. "/regression.lua"))(wow, test, eq, client, count)

print(("%d passed, %d failed"):format(passed, failures))
os.exit(failures == 0 and 0 or 1)
