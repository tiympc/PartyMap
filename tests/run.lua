-- Usage: texlua tests/run.lua   (or any Lua 5.2+)
local dir = arg[0]:match("^(.*)/[^/]*$") or "."
local wow = dofile(dir .. "/wow.lua")
local mock = dofile(dir .. "/questie_mock.lua")
local Quest = wow.Quest
local passed, failures = 0, 0

local function test(name, fn)
    wow.Reset()
    local ok, err = xpcall(fn, debug.traceback)
    for _, c in ipairs(ok and not name:find("^errors") and wow.clients or {}) do
        if c.errors[1] then ok, err = false, "Lua error in " .. c.name .. ": " .. tostring(c.errors[1]) end
    end
    if ok then passed = passed + 1 else failures = failures + 1; print("FAIL " .. name .. "\n  " .. err) end
end
local function eq(actual, expected, what)
    if actual ~= expected then error(("%s: expected %s, got %s"):format(what or "value", tostring(expected), tostring(actual)), 2) end
end
local function client(name, log, available, options)
    options = options or {}
    options.name, options.log = name, log
    local modules, profile
    options.questie, modules, profile = mock(available)
    local c = wow.NewClient(options)
    c.modules, c.profile = modules, profile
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
    local quests = { [1] = { ready = false, objectives = { { have = 3, need = 8 }, { done = true }, { have = 5, need = 5, done = true } } },
        [94000] = { ready = true, objectives = {} } }
    local decoded = P.DecodeActive(P.EncodeActive(quests))
    eq(count(decoded), 2); eq(decoded[1].objectives[1].have, 3); eq(decoded[1].objectives[1].need, 8)
    eq(decoded[1].objectives[2].need, nil); eq(decoded[1].objectives[2].done, true); eq(decoded[1].objectives[3].done, true)
    eq(decoded[94000].ready, true); eq(#decoded[94000].objectives, 0)
    eq(count(P.DecodeActive("")), 0); eq(count(P.DecodeAvailable("")), 0)
    local many = {}
    math.randomseed(1)
    for _ = 1, 800 do many[math.random(1, 95000)] = true end
    local parts = P.Split("V", 5, P.EncodeAvailable(many))
    local data = ""
    for i, text in ipairs(parts) do assert(#text <= 255); local m = P.Parse(text); eq(m.part, i); data = data .. m.data end
    local back = P.DecodeAvailable(data)
    for id in pairs(many) do assert(back[id]) end
    eq(count(back), count(many))
end)

test("malformed messages are rejected", function()
    local P = client("Alex").ns.Protocol
    for _, text in ipairs({ "", "X", "S:", "S:A:1:2:1:", "S:A:1:0:1:", "S:Q:1:1:1:", "S:A:1:1:zzz:", "H:x:1", "H:1:|cffff0000", "B:1", "S:A:-1:1:1:" }) do
        eq(P.Parse(text), nil, text)
    end
    for _, data in ipairs({ "x", ";", "1", "0.", "1.3/", "1.a", "1.3/8,", "zzzzzzz.", "1.\n" }) do eq(P.DecodeActive(data), nil, data) end
    for _, data in ipairs({ ",", "0", "-1", "1,,2", "zzzzzz,zzzzzz" }) do eq(P.DecodeAvailable(data), nil, data) end
end)

test("two clients synchronize; members are off by default", function()
    local a = pair()
    local nos = a:Member("TheNos")
    eq(a.ns.Sync.GetStatus(nos), "synced"); eq(count(nos.active), 2); eq(count(nos.available), 1)
    eq(#a:OpenMap(), 0, "pins before toggling")
    eq(nos.color.name, "Blue"); eq(a:Member("Alex").color.name, "Yellow")
end)

test("toggle shows and hides markers in the member's color", function()
    local a = pair()
    local nos = a:Member("TheNos")
    a.ns.SetShown(nos, true)
    local pins = a:OpenMap()
    local k = kinds(pins)
    eq(k.complete, 1); eq(k.available, 1); assert(k.objective >= 1 and k.objective < 60, "objective pins " .. k.objective)
    for _, pin in ipairs(pins) do
        local tinted = pin.entries[1].kind == "objective" and pin.disc or pin.icon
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
        if kind == "objective" then assert(text:find("Wolves", 1, true) and text:find("3/8", 1, true) and text:find("In progress", 1, true), text) end
        if kind == "complete" then assert(text:find("Delivery", 1, true) and text:find("Ready to turn in", 1, true), text) end
        if kind == "available" then assert(text:find("Boss", 1, true) and text:find("Available", 1, true), text) end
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
    b.modules.AvailableQuests.__availableQuests[103] = nil
    b.log[#b.log + 1] = Quest(103, false, { 0, 1 }); b:Fire("QUEST_ACCEPTED"); wow.Run(2)
    eq(nos.active[103].ready, false); eq(count(nos.available), 0)
    b.log = {}; b:Fire("QUEST_REMOVED"); wow.Run(2)
    eq(count(nos.active), 0); eq(a.ns.Sync.GetStatus(nos), "synced")
end)

test("a level-up shares new available quests without any quest event", function()
    local a, b = pair()
    b.modules.AvailableQuests.__availableQuests[102] = true
    b:Fire("PLAYER_LEVEL_UP"); wow.Run(3)
    eq(a:Member("TheNos").available[102], true)
    b.modules.AvailableQuests.__availableQuests[101] = true; wow.Run(5)
    eq(a:Member("TheNos").available[101], true, "found by polling")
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
    local big = {}
    for i = 1, 400 do big[1000 + i * 7] = true end
    for i, name in ipairs({ "A", "B", "C", "D", "E" }) do list[i] = client(name, { Quest(100, false, { i, 8 }) }, big) end
    wow.SetParty(table.unpack(list)); wow.Run(40)
    local a, seen = list[1], {}
    for _, m in ipairs(a.ns.Sync.members) do assert(not seen[m.color]); seen[m.color] = true end
    for i = 2, 5 do eq(count(a.ns.Sync.members[i].available), 400) end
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

test("dungeon targets point at the entrance", function()
    local a = client("Alex")
    local b = client("Bo", { Quest(103, false, { 0, 1 }) })
    wow.SetParty(a, b); wow.Run(6); a.ns.SetShown(a:Member("Bo"), true)
    local pins = a:OpenMap()
    eq(#pins, 1); eq(math.floor(pins[1].points[1][4]), math.floor(1002 * 0.6) + 5)
end)

test("the local checkbox drives Questie's own icon switch", function()
    local a = pair()
    local row
    for _, frame in ipairs(a.frames) do if frame.member and frame.member.isSelf then row = frame end end
    eq(row.check.shown, true); row.scripts.OnClick(row)
    eq(a.profile.enableMapIcons, false); eq(row.check.shown, false)
    row.scripts.OnClick(row); eq(a.profile.enableMapIcons, true)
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

test("report covers versions, party and game quest data, without names", function()
    local a = pair()
    a.ns.SetShown(a:Member("TheNos"), true); a:OpenMap()
    a.env.SlashCmdList.PARTYMAP("report"); wow.Run(3)
    local report = a.env.PartyMapDB.report
    for _, part in ipairs({ "PartyMap 0.1.1", "Blue: synced, shown true, 2 active, 1 available", "102 active 1/5",
        "GetAvailableQuestLines: 1 results", "questID=33", "x=0.250", "GetForceVisibleQuests: function missing", "Blue member: synced" }) do
        assert(report:find(part, 1, true), part .. " not in\n" .. report)
    end
    for _, private in ipairs({ "Alex", "TheNos", "section failed" }) do assert(not report:find(private, 1, true), private .. " in\n" .. report) end
    eq(a.requested, 1); eq(#a.errors, 0)
    eq(a.env.PartyMapReport.shown, true)
end)

test("errors reach both the game and the report", function()
    local a = pair()
    a.ns.Sync.FindSender = function() error("boom") end
    for _ = 1, 3 do a:Fire("CHAT_MSG_ADDON", "PartyMap1", "H:1:x", "PARTY", "TheNos") end
    a.env.SlashCmdList.PARTYMAP("report"); wow.Run(3)
    assert(#a.errors >= 3); assert(a.env.PartyMapDB.report:find("%dx .-boom"))
end)

print(("%d passed, %d failed"):format(passed, failures))
os.exit(failures == 0 and 0 or 1)
