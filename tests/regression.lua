-- Guards against bugs that would only show up in the game. Run by tests/run.lua.
local wow, test, eq, client, count = ...
local strict, source, root = wow.strict, wow.source, wow.root
local api, Quest, SECRET = strict.api, wow.Quest, wow.SECRET

---------------------------------------------------------------------------
-- The source code, including lines that no other test reaches
---------------------------------------------------------------------------
local files = {}
for _, name in ipairs(source.Files(root)) do
    local code, strings = source.Strip(source.Read(root .. "/PartyMap/" .. name))
    files[#files + 1] = { name = name, path = root .. "/PartyMap/" .. name, code = code, strings = strings }
end
local function times(pattern)
    local n = 0
    for _, file in ipairs(files) do n = n + select(2, file.code:gsub(pattern, "")) end
    return n
end

test("every game function, value and global in the code exists in the game", function()
    for _, file in ipairs(files) do
        for space, name in file.code:gmatch("%f[%w_](C_%w+)%.(%w+)") do
            assert(api.functions[space .. "." .. name], file.name .. ": the game has no " .. space .. "." .. name)
        end
        for enum, name in file.code:gmatch("%f[%w_]Enum%.(%w+)%.(%w+)") do
            local value = api.enums[enum .. "." .. name]
            assert(value, file.name .. ": the game has no Enum." .. enum .. "." .. name)
        end
        local reads, writes = source.Globals(file.path)
        if not reads then print("  (no Lua compiler found, so globals were only checked while running)"); break end
        for name in pairs(reads) do assert(strict.IsKnownGlobal(name), file.name .. ": the game has no global " .. name) end
        for name in pairs(writes) do assert(name == "PartyMapDB" or name == "SLASH_PARTYMAP1", file.name .. " makes a global: " .. name) end
    end
    local a = client("Alex")
    for name, value in pairs(api.enums) do
        local enum, key = name:match("^(.-)%.(.*)$")
        local simulated = a.env.Enum[enum][key]
        if simulated then eq(simulated, value, "simulated Enum." .. name) end
    end
end)

test("the code uses only what Lua 5.1 has", function()
    for _, file in ipairs(files) do
        for what, pattern in pairs({ ["goto"] = "%f[%w_]goto%s+[%a_]", ["::label::"] = "::", ["//"] = "//", ["&"] = "&", ["|"] = "|", ["~"] = "~[^=]",
            ["<<"] = "<<", [">>"] = ">>", ["<const>"] = "local%s+[%w_]+%s*<" }) do
            assert(not file.code:find(pattern), file.name .. " uses " .. what)
        end
        for _, text in ipairs(file.strings) do assert(not text:gsub("\\\\", ""):find("\\[xzu]"), file.name .. ": " .. text) end
    end
end)

test("the package is complete and has one version number", function()
    local toc, listed = source.Read(root .. "/PartyMap/PartyMap.toc"), {}
    local version = toc:match("## Version: (%S+)")
    eq(client("Alex").ns.version, version, "Core.lua"); eq(source.Read(root .. "/CHANGELOG.md"):match("\n## (%S+)"), version, "CHANGELOG.md")
    eq(toc:match("## Interface: (%d+)"), "16001"); assert(toc:find("## SavedVariables: PartyMapDB\n", 1, true))
    assert(api.version:find("^1%.60%.1%."), "run tools/game_api.lua for the new game version")
    for _, file in ipairs(files) do
        listed[file.name] = true
        for _, text in ipairs(file.strings) do
            local texture = text:match("^Interface\\\\AddOns\\\\PartyMap\\\\(.+)$")
            if texture then assert(#source.Read(root .. "/PartyMap/" .. texture) > 0) end
        end
    end
    for path in io.popen("ls '" .. root .. "/PartyMap'"):lines() do
        assert(not path:find("%.lua$") or listed[path], path .. " is missing in PartyMap.toc")
    end
end)

test("only the two share buttons can post or share anything", function()
    eq(times("SendChatMessage"), 1); eq(times("QuestLogPushQuest"), 1); eq(times("Panel%.Share%f[^%w]"), 2, "its definition and its button")
    eq(times("ShareQuests"), 2, "its definition and its buttons")
    for _, name in ipairs({ "AcceptQuest", "AbandonQuest", "SetAbandonQuest", "CompleteQuest", "InviteUnit", "RunMacroText", "SendMail" }) do eq(times(name), 0, name) end
    -- Blizzard can refuse these. A new one needs a look at when the game allows it.
    local reviewed = { ["C_ChatInfo.SendChatMessage"] = true }
    for name, entry in pairs(api.functions) do assert(not entry.restricted or reviewed[name], name .. " is restricted by the game") end
end)

---------------------------------------------------------------------------
-- A short session that touches every feature
---------------------------------------------------------------------------
local function button(c, name)
    local b = c.env.PartyMapPanel[name]
    if b.shown and not b.disabled then b.scripts.OnClick(b, "LeftButton"); return true end
end
local function rows(c)
    local list = {}
    for _, frame in ipairs(c.frames) do if frame.member and frame.check and frame.shown then list[#list + 1] = frame end end
    return list
end
local function tickAll(c) -- whoever was unticked
    for _, row in ipairs(rows(c)) do if not c.ns.IsShown(row.member) then row.scripts.OnClick(row, "LeftButton") end end
end

local function session(change)
    local a = client("Alex", { { isHeader = true, title = "Westfall", questID = 0 }, Quest(100, false, { 3, 8 }), Quest(102, false, { 1, 5 }), Quest(103, false, { 0, 1 }) })
    a.log[4].tag = 81
    local b, plain = client("TheNos", { Quest(100, false, { 0, 8 }), Quest(101, true, { 1, 1 }) }), wow.NewClient({ name = "Plain" })
    plain.answer, b.answer = function() return "accepted" end, function() return "declined" end
    if change then change(a, b) end
    wow.SetParty(a, b, plain); wow.Run(25); tickAll(a)
    for _, pin in ipairs(a:OpenMap()) do a:Tooltip(pin); if pin.clickable then a:Click(pin) end end
    button(a, "share"); button(a, "dungeon"); wow.Run(3)
    wow.Run(12); button(a, "zone"); wow.Run(12)
    b.log[1] = Quest(100, true, { 8, 8 }); b:Fire("QUEST_LOG_UPDATE"); wow.Run(5); a:OpenMap()
    a.env.SlashCmdList.PARTYMAP(""); a.env.SlashCmdList.PARTYMAP("report")
    return a, b
end
local function noErrors(what)
    for _, c in ipairs(wow.clients) do assert(not c.errors[1], what .. ": " .. tostring(c.errors[1])) end
    assert(not strict.problems[1], what .. ": " .. tostring(strict.problems[1]))
end

test("no report section fails", function()
    local a = session()
    assert(not a.env.PartyMapDB.report:find("section failed", 1, true), a.env.PartyMapDB.report)
    eq(#a.said, 2, "the invitation and one note"); eq(#a.pushed, 3)
end)

-- Replaces one game function for a client, or puts it back.
local function replace(c, name, fn)
    local space, short = name:match("^(.-)%.(.*)$")
    local owner = space and c.env[space] or c.env
    local old = owner[short or name]
    owner[short or name] = fn(old)
end

test("nothing breaks when the game hides a value", function()
    local tried = 0
    for name, entry in pairs(api.functions) do
        if entry.hidden then
            tried = tried + 1
            wow.Reset()
            -- Hidden from the start, and hidden later on.
            session(function(a) replace(a, name, function() return function() return SECRET, SECRET end end) end); noErrors(name)
            wow.Reset()
            local a = session(); replace(a, name, function() return function() return SECRET, SECRET end end)
            a:Fire("GROUP_ROSTER_UPDATE"); a:Fire("QUEST_LOG_UPDATE"); wow.Run(20); a:OpenMap(); noErrors(name .. " later")
        end
    end
    assert(tried >= 2, "the list of hidden values is missing")
    for event, entry in pairs(api.events) do
        if entry.hidden or event:find("^CHAT_MSG") or event == "UI_INFO_MESSAGE" then
            wow.Reset()
            local a = session(); button(a, "zone")
            local payload = {}
            for i = 1, select(2, entry.args:gsub("%S+", "")) do payload[i] = SECRET end
            a:Fire(event, table.unpack(payload)); wow.Run(10); noErrors(event)
        end
    end
end)

test("nothing breaks when the game has no answer", function()
    for name, entry in pairs(api.functions) do
        local first = entry.returns:match("^%S+")
        local space, short = name:match("^(.-)%.(.*)$")
        local simulated = not space or client("Alex").env[space] and wow.clients[#wow.clients].env[space][short]
        if simulated and (entry.mayReturnNothing or first and first:find("?", 1, true)) then
            for _, late in ipairs({ false, true }) do
                wow.Reset()
                local silent = not late
                session(function(a) replace(a, name, function(old) return function(...) if silent then return nil end return old(...) end end) end)
                silent = not silent
                wow.clients[1]:Fire("QUEST_LOG_UPDATE"); wow.Run(20); wow.clients[1]:OpenMap(); noErrors(name)
            end
        end
    end
end)

test("old, damaged or foreign saved settings never break the addon", function()
    for i, saved in ipairs({ "text", 5, true, {}, { shown = "x" }, { shown = { TheNos = "yes", [5] = true, Gone = true } }, { shown = {}, collapsed = "x", report = 5 }, { hidden = "x" }, { hidden = { [5] = true, Gone = "yes" } },
        { version = "0.4.2", players = {}, shown = { TheNos = true }, available = true } }) do
        wow.Reset()
        local a, b = client("Alex", { Quest(100, false, { 3, 8 }) }), client("TheNos", { Quest(102, false, { 1, 5 }) })
        a.env.PartyMapDB = saved; a.frames = {}; a:Load()
        wow.SetParty(a, b); wow.Run(8); a.env.SlashCmdList.PARTYMAP("report"); a:OpenMap(); noErrors("saved settings " .. i)
        eq(a.ns.Sync.GetStatus(a:Member("TheNos")), "synced")
        for _, value in pairs(a.env.PartyMapDB) do assert(type(value) ~= "function") end
    end
end)

-- Written with 0.1.1. If this fails, players with different versions can no longer read each other's quests.
test("messages look the same as in 0.1.1, so versions keep sharing", function()
    local P = client("Alex", { Quest(100, false, { 3, 8 }), Quest(101, true, { 1, 1 }) }).ns.Protocol
    eq(P.PREFIX, "PartyMap1"); eq(P.VERSION, 2)
    eq(P.Hello():match("^H:2:%d+%.%d+%.%d+$") ~= nil, true); eq(P.Heartbeat(12345), "B:9ix:0")
    eq(P.EncodeActive(wow.clients[1].ns.Quests.GetActive()), "2s.3/8@1eeee@1llee;2t!+1/1@1ssss")
    eq(table.concat(P.Split(12345, "2s.4/8@1eeee"), " "), "S:A:9ix:1:1:2s.4/8@1eeee")
    local quests = P.DecodeActive("2s.4/8@1eeee;2t!+1/1@1ssss")
    eq(quests[100].objectives[1].have, 4); eq(quests[100].points[1].map, 1); eq(quests[101].ready, true); eq(P.Parse("H:1:0.2.0").protocol, 1)
end)

test("quest answers are understood in every language's wording", function()
    for _, text in ipairs({ "%s has accepted your quest.", "%1$s a accepté (votre) quête !", "Quest von %s angenommen? [Ja] - 100", "%s님이 퀘스트를 수락했습니다.", "(+) %s - ok." }) do
        wow.Reset()
        local a = client("Alex", { Quest(100, false, { 3, 8 }), Quest(103, false, { 0, 1 }) })
        a.env.ERR_QUEST_PUSH_ACCEPTED_S = text
        wow.SetParty(a, wow.NewClient({ name = "Plain" })); wow.Run(5); button(a, "zone"); eq(#a.pushed, 1)
        wow.Run(1); a:Fire("CHAT_MSG_SYSTEM", (text:gsub("%%1?%$?s", "Plain"))); wow.Run(0.5)
        eq(#a.pushed, 2, text)
    end
end)

test("someone who leaves and comes back starts fresh, without their old quests", function()
    local a, b, c = client("Alex"), client("TheNos", { Quest(100, false, { 3, 8 }) }), client("Mira")
    wow.SetParty(a, b, c); wow.Run(8); assert(a:Member("TheNos").active[100])
    wow.SetParty(a, c); wow.Run(2); eq(a:Member("TheNos"), nil)
    b.log[1] = Quest(102, false, { 1, 5 }); wow.SetParty(a, b, c)
    eq(a:Member("TheNos").active, nil, "quests from before they left"); eq(a.ns.Sync.GetStatus(a:Member("TheNos")), "waiting")
    wow.Run(12); local quests = a:Member("TheNos").active; eq(quests[100], nil); eq(quests[102].objectives[1].have, 1)
end)

---------------------------------------------------------------------------
-- Rough play: five players, one without PartyMap, who do everything in any order. Whatever happens, nothing may
-- break, nothing may be posted or shared without a click, and in the end everyone must see the truth.
---------------------------------------------------------------------------
local NAMES = { "Alex", "TheNos", "Mira Stone", "Bo-Realm" }
local QUESTS = { 100, 101, 102, 103, 500, 501 }
local HEADERS = { [500] = "The Deadmines", [501] = "The Deadmines" }

local function pick(list) return list[1] and list[math.random(#list)] end

local function newQuest(id)
    local q = Quest(id, false, { math.random(0, 7), 8 })
    if id >= 500 then q.tag = 81 end
    return q
end
-- Keeps the log as the game does: quests below the heading of their zone or dungeon.
local function setLog(c, quests)
    local groups, log = {}, {}
    for _, q in ipairs(quests) do
        local header = HEADERS[q.questID] or "Westfall"
        groups[header] = groups[header] or {}
        table.insert(groups[header], q)
    end
    for _, header in ipairs({ "Westfall", "The Deadmines" }) do
        if groups[header] then
            log[#log + 1] = { isHeader = true, title = header, questID = 0 }
            for _, q in ipairs(groups[header]) do log[#log + 1] = q end
        end
    end
    for i in ipairs(c.log) do c.log[i] = nil end
    for i, q in ipairs(log) do c.log[i] = q end
end
local function questsOf(c)
    local list = {}
    for _, q in ipairs(c.log) do if not q.isHeader then list[#list + 1] = q end end
    return list
end

local clicked -- what the current step clicked, "share" or "quests"
local gained = {} -- quest -> when somebody last got it
local steps; steps = {
    accept = function(c)
        local id, quests = pick(QUESTS), questsOf(c)
        for _, q in ipairs(quests) do if q.questID == id then return end end
        quests[#quests + 1] = newQuest(id); setLog(c, quests); gained[id] = wow.now; c:Fire("QUEST_ACCEPTED", id); c:Fire("QUEST_LOG_UPDATE")
    end,
    progress = function(c)
        local q = pick(questsOf(c)); if not q then return end
        local o = q.objectives[1]; o.numFulfilled = math.min(8, o.numFulfilled + 1); o.finished = o.numFulfilled == 8; q.complete = o.finished
        c:Fire("QUEST_LOG_UPDATE")
    end,
    drop = function(c)
        local quests = questsOf(c); if not quests[1] then return end
        local q = table.remove(quests, math.random(#quests)); setLog(c, quests)
        c:Fire("QUEST_REMOVED", q.questID, false); if math.random(2) == 1 then c:Fire("QUEST_LOG_UPDATE") end
    end,
    offline = function(c, world) c.online = not c.online; for _, o in ipairs(world.addons) do o:Fire("UNIT_CONNECTION", "party1", c.online) end end,
    leave = function(c, world)
        local party = {}
        for _, o in ipairs(world.all) do if (o == c) ~= (world.party[o] == true) then party[#party + 1] = o end end
        world.party = {}
        for _, o in ipairs(party) do world.party[o] = true end
        wow.SetParty(table.unpack(party))
    end,
    reload = function(c) c.frames = {}; c:Load() end,
    loading = function(c)
        c:Fire("PLAYER_LEAVING_WORLD"); for _, q in ipairs(questsOf(c)) do q.saved, q.objectives = q.objectives, {} end
        c:Fire("QUEST_LOG_UPDATE"); wow.Run(1.5); for _, q in ipairs(questsOf(c)) do q.objectives = q.saved or q.objectives end
        c:Fire("PLAYER_ENTERING_WORLD", false, false)
    end,
    combat = function(c) c.combat = not c.combat; if not c.combat then c:Fire("PLAYER_REGEN_ENABLED") end end,
    lockdown = function(c) c.lockdown = not c.lockdown end,
    hidden = function(c) c.secret = not c.secret; c:Fire("GROUP_ROSTER_UPDATE") end,
    far = function(_, world) local c = pick(world.all); c.far = not c.far or nil end,
    raid = function(_, world) if math.random(3) == 1 or wow.raid then wow.raid = not wow.raid; for _, o in ipairs(world.addons) do o:Fire("GROUP_ROSTER_UPDATE") end end end,
    dungeon = function(c) c.dungeon = not c.dungeon and pick({ "Deadmines", "Wailing Caverns" }) or nil; c.map = pick({ 1, 2, 947 }) end,
    map = function(c) c.map = pick({ 1, 2, 1414, 947 }); c.here = pick({ 1, 2, 11, 947 }); c.scale = pick({ 0.5, 1, 2.5 }); c:OpenMap(5) end,
    tick = function(c) local row = pick(rows(c)); if row then row.scripts.OnClick(row, "LeftButton") end end,
    fold = function(c) local header = c.env.PartyMapPanel.arrow.parent; header.scripts.OnClick(header, "LeftButton") end,
    plain = function(_, world) -- the one without PartyMap plays too
        local c = world.all[#world.all]; steps[pick({ "accept", "progress", "drop" })](c)
        for _, o in ipairs(world.addons) do o:Fire("UNIT_QUEST_LOG_CHANGED", "party1") end
    end,
    share = function(c) if button(c, "share") and not c.lockdown and c.env.IsInGroup() then clicked = "share" end end,
    zone = function(c) if button(c, "zone") then clicked = "quests" end end,
    dungeonQuests = function(c) if button(c, "dungeon") then clicked = "quests" end end,
    answer = function(c) c:Fire(pick({ "CHAT_MSG_SYSTEM" }), pick(NAMES) .. pick({ " has accepted your quest.", " has declined your quest.", " is busy.", " is already on that quest." })) end,
    hover = function(c) for _, pin in ipairs(c:OpenMap(5)) do c:Tooltip(pin); if pin.clickable then c.shift = math.random(2) == 1; c:Click(pin) end end end,
    report = function(c) c.env.SlashCmdList.PARTYMAP(pick({ "", "report" })) end,
    garbage = function(c)
        local text = pick({ "S:A:9ix:1:1:2s.4/8@1eeee", "S:A:9ix:2:9:2s", "B:9ix:0", "H:2:9.9.9", "2s.3/8;;@@" })
        local at = math.random(#text)
        c:Fire("CHAT_MSG_ADDON", "PartyMap1", text:sub(1, at - 1) .. string.char(math.random(32, 126)) .. text:sub(at + 1), "PARTY", pick({ "Plain", "Stranger" }))
    end,
}
local stepNames = {}
for name in pairs(steps) do stepNames[#stepNames + 1] = name end
table.sort(stepNames)

-- What must be true at every moment.
local function checkPanel(c)
    local panel = c.env.PartyMapPanel
    local bottoms = {}
    for _, name in ipairs({ "zone", "dungeon" }) do
        local b = panel[name]
        if b.shown then
            assert(not c.env.PartyMapDB.collapsed, name .. " button on the folded box")
            local bottom = b.points[#b.points][3]
            for _, other in ipairs(bottoms) do assert(math.abs(other - bottom) >= b.h, "the buttons overlap") end
            bottoms[#bottoms + 1] = bottom
            for _, row in ipairs(rows(c)) do assert(panel.h - bottom - b.h >= -row.points[1][3] + row.h, name .. " button covers a name") end
        end
    end
    assert(not (panel.share.shown and c.env.PartyMapDB.collapsed), "Share addon on the folded box")
    eq(#rows(c), c.env.PartyMapDB.collapsed and 0 or math.max(0, #c.ns.Sync.members - 1), "names in the box")
    local others = false
    for _, m in ipairs(c.ns.Sync.members) do others = others or not m.isSelf and m.online end
    -- While the game hides names, the box waits with the old list of players.
    if others and not c.secret and c.ns.Sync.members[1].active and c.env.IsInGroup() and not c.env.IsInRaid() and not c.env.PartyMapDB.collapsed then assert(panel.zone.shown, "no zone button in a party") end
    if panel.zone.shown and not panel.zone.text:find("^Shar") and not panel.zone.text:find("^Quests shared") then
        assert(panel.zone.disabled, "a button with nothing to share"); assert(panel.zone.w >= panel.zone:GetTextWidth() + 15, "its text does not fit")
    end
    for _, row in ipairs(rows(c)) do assert(row.name:GetStringWidth() + 49 <= c.env.PartyMapPanel.w, "a name does not fit in the box") end
    -- Being in a dungeon never takes a quest away from the zone button, except for that dungeon's own.
    local me, inside = c.ns.Sync.members[1], c.dungeon
    for id, quest in pairs(inside and me and me.active or {}) do
        local now = c.ns.Panel.Explain(id, quest, c.map)
        c.dungeon = nil
        local outside = c.ns.Panel.Explain(id, quest, c.map)
        c.dungeon = inside
        assert(now == outside or outside:find("(dungeon)", 1, true) or now:find("(dungeon)", 1, true) and quest.header ~= "Westfall",
            id .. " in " .. inside .. ": " .. now .. ", outside: " .. outside)
    end
end

-- Every symbol on the map belongs to a player whose quest there is in that state: ? finished, diamond in progress.
local function checkSymbols(c)
    for _, pin in ipairs(c.frames) do
        for i = 1, pin.shown and pin.entries and pin.dotCount or 0 do
            local dot, found = pin.dots[i], false
            local ready = not dot.texture:find("Diamond", 1, true)
            for _, e in ipairs(pin.entries) do
                found = found or (e.quest.ready or false) == ready and e.member.color[1] == dot.color[1] and e.member.color[2] == dot.color[2]
            end
            assert(found, "a symbol for nobody"); eq(dot.border.shown, not ready)
        end
    end
end

local function play(seed, length)
    math.randomseed(seed)
    local world, history = { addons = {}, all = {}, party = {} }, {}
    for i, name in ipairs(NAMES) do
        local c = client(name, {}); world.addons[i], world.all[i] = c, c
        for _ = 1, 3 do steps.accept(c) end
    end
    local plain = wow.NewClient({ name = "Plain", log = {} })
    world.all[#world.all + 1] = plain
    for _ = 1, 4 do steps.accept(plain) end
    for _, c in ipairs(world.all) do
        world.party[c] = true
        c.answer = function() return pick({ "accepted", "declined", "invalid", "" }) end
        c.delay = pick({ 0.5, 1, 2, 5, 12 })
        c.receive = function(id) local quests = questsOf(c); quests[#quests + 1] = newQuest(id); setLog(c, quests); gained[id] = wow.now end
    end
    wow.SetParty(table.unpack(world.all)); wow.Run(5)

    local function check()
        for _, c in ipairs(world.addons) do
            assert(not c.errors[1], c.errors[1]); assert(not strict.problems[1], strict.problems[1]); checkPanel(c); checkSymbols(c)
        end
    end
    local ok, err = xpcall(function()
        local allowed, since, from = {}, {}, {} -- who may still post a note; when they clicked, and their first quest since
        for _ = 1, length do
            local c, name = pick(world.addons), pick(stepNames)
            history[#history + 1] = name .. " " .. c.name
            local before = {}
            for _, o in ipairs(world.addons) do before[o] = { said = #o.said, pushed = #o.pushed } end
            clicked = nil
            steps[name](c, world)
            if clicked == "quests" then
                if not allowed[c] then since[c], from[c] = wow.now, before[c].pushed + 1 end
                allowed[c] = true
            elseif name == "reload" then allowed[c] = nil end
            for _, o in ipairs(world.addons) do if #o.pushed > before[o].pushed then o.lastPush = wow.now end end
            wow.Run(pick({ 0.1, 0.5, 2, 6 }))
            for _, o in ipairs(world.addons) do
                local said = #o.said - before[o].said
                assert(#o.pushed == before[o].pushed or allowed[o], o.name .. " shared quests without a click")
                for i = before[o].said + 1, #o.said do -- one note for each click on a quest button, after its last quest
                    if o.said[i].text:find("^Shared [1-9]%d* quests? via PartyMap$") then
                        assert(allowed[o], o.name .. " posted a note without a click"); eq(o.said[i].after, #o.pushed, "note before the last quest")
                        -- Never more than the quests it sent that somebody really got. The poll can be 3 seconds behind.
                        local got, seen = 0, {}
                        for k = from[o], #o.pushed do
                            local id = o.pushed[k]
                            if not seen[id] and gained[id] and gained[id] >= since[o] - 4 then got = got + 1 end
                            seen[id] = true
                        end
                        local noted = tonumber(o.said[i].text:match("%d+"))
                        assert(noted <= got, ("%s says %d quests were accepted, but it was %d"):format(o.name, noted, got))
                        wow.notes = (wow.notes or 0) + 1
                        allowed[o], said = nil, said - 1
                    end
                end
                assert(said == (o == c and clicked == "share" and 1 or 0), o.name .. " posted without a click, or a click posted " .. said)
                if #o.pushed > before[o].pushed then o.lastPush = wow.now end
                -- The note can follow up to 15 seconds after the last quest has been through, when the buttons work again.
                if not o.env.PartyMapPanel.zone.disabled and wow.now - (o.lastPush or 0) > 25 then allowed[o] = nil end
            end
            check()
        end

        -- Everything calms down. Within three minutes everyone has the right quests of everyone else.
        history[#history + 1] = "calm"
        wow.raid = nil
        -- Distance matters only for the player without PartyMap, so some of the others stay far away.
        plain.far = nil
        for _, c in ipairs(world.addons) do
            c.combat, c.lockdown, c.secret, c.dungeon, c.online, c.map, c.scale = nil, nil, nil, nil, true, 1, 1
            c:Fire("PLAYER_REGEN_ENABLED"); c:Fire("PLAYER_ENTERING_WORLD", false, false)
        end
        for _, c in ipairs(world.all) do world.party[c] = true end
        wow.SetParty(table.unpack(world.all))
        for _, c in ipairs(world.addons) do for _, o in ipairs(world.addons) do if o ~= c then c:Fire("UNIT_CONNECTION", "party1", true) end end end
        wow.Run(180); check()
        for _, c in ipairs(world.addons) do
            c.env.PartyMapDB.collapsed = nil; c.ns.Refresh(); tickAll(c)
            local pins = c:OpenMap()
            for _, o in ipairs(world.addons) do
                if o ~= c then
                    local member = assert(c:Member((o.name:gsub("%-.*", ""))), c.name .. " does not list " .. o.name)
                    local quests = questsOf(o)
                    eq(c.ns.Sync.GetStatus(member), "synced", c.name .. " about " .. o.name); eq(count(member.active), #quests, c.name .. ": quests of " .. o.name)
                    for _, q in ipairs(quests) do
                        local known = assert(member.active[q.questID], c.name .. " misses a quest of " .. o.name)
                        eq(known.ready, q.complete or false); if not known.ready then eq(known.objectives[1].have, q.objectives[1].numFulfilled) end
                        local onMap = false
                        for _, place in ipairs(wow.places[q.questID] and (q.complete and { wow.places[q.questID].finish } or wow.places[q.questID].targets) or {}) do onMap = onMap or place[1] == 1 end
                        local drawn = false
                        for _, pin in ipairs(pins) do for _, e in ipairs(pin.entries) do drawn = drawn or e.member == member and e.questId == q.questID end end
                        eq(drawn, onMap, c.name .. ": marker for " .. q.questID .. " of " .. o.name)
                    end
                end
            end
            -- Of the player without PartyMap they see the quests in common, and nothing else.
            local member, mine, expected = c:Member("Plain"), c.ns.Sync.members[1].active, 0
            eq(c.ns.Sync.GetStatus(member), "missing")
            for _, q in ipairs(questsOf(plain)) do
                local known = member.common[q.questID]
                eq(known ~= nil, mine[q.questID] ~= nil, c.name .. ": quest in common " .. q.questID)
                if known then expected = expected + 1; eq(known.ready, q.complete or false); eq(known.unknown, false); eq(known.objectives[1].have, q.objectives[1].numFulfilled) end
            end
            eq(count(member.common), expected, c.name .. ": quests in common")
            for _, pin in ipairs(pins) do for _, e in ipairs(pin.entries) do if e.member == member then assert(mine[e.questId] and member.common[e.questId], "a quest that is not in common") end end end
        end
        check()
    end, debug.traceback)
    if not ok then
        error(("seed %d, after: %s\n%s"):format(seed, table.concat(history, ", ", math.max(1, #history - 12)), tostring(err)), 0)
    end
end

-- A failure names its seed. PARTYMAP_SEED=<seed> plays only that one, PARTYMAP_GAMES=<n> plays more of them.
local only, games = tonumber(os.getenv("PARTYMAP_SEED") or nil), tonumber(os.getenv("PARTYMAP_GAMES") or nil) or 12
for seed = only or 1, only or games do
    test("rough play " .. seed, function() play(seed, 120) end)
end
