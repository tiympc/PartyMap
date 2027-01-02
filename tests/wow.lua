-- A small stand-in for the WoW Forever client. Each client runs the addon in its own environment.
-- tests/strict.lua makes it reject whatever the game's documentation does not allow. It cannot show how
-- things look, or how the real client behaves beyond that documentation.
local wow = { now = 1000, clients = {}, wire = {} }

local start, finish = { 1, 0.2, 0.2 }, { 1, 0.8, 0.8 }
-- The game's colors for trivial, easy, fair, difficult and impossible quests
wow.difficultyColors = {
    [0] = { r = 0.5, g = 0.5, b = 0.5 }, { r = 0.25, g = 0.75, b = 0.25 }, { r = 1, g = 0.82, b = 0 },
    { r = 1, g = 0.5, b = 0.25 }, { r = 1, g = 0.1, b = 0.1 },
}
wow.places = {
    [100] = { name = "Wolves", target = "Wolf slain", start = start, finish = finish, targets = { { 1, 0.4, 0.4 }, { 1, 0.6, 0.4 } } },
    [101] = { name = "Delivery", target = "Parcel", start = start, finish = finish, targets = { { 1, 0.8, 0.8 } } },
    [102] = { name = "Rats", target = "Rat slain", start = start, finish = finish, targets = { { 2, 0.5, 0.5 } } },
    [103] = { name = "Boss", target = "Boss slain", start = start, finish = finish, targets = { { 1, 0.6, 0.1 } } },
}

local root = arg[0]:match("^(.*)/tests/[^/]*$") or "."
local strict = dofile(root .. "/tests/strict.lua")(root)
local source = dofile(root .. "/tests/source.lua")
wow.strict, wow.source, wow.root = strict, source, root

---------------------------------------------------------------------------
-- Widgets: a method that this kind of widget does not have is an error.
---------------------------------------------------------------------------
local Widget = {}
local Checked = { __index = function(self, name)
    local fn = Widget[name]
    if not fn then
        -- The game's own map pins have methods from its Lua code, which PartyMap looks for before it uses them.
        if type(name) == "string" and name:find("^[SGEICH]%l+%u") and not strict.api.methods[name] then
            error(strict.Problem("a %s has no %s", self.kind, name), 0)
        end
        return nil -- a field of the addon's own
    end
    local method = strict.WidgetMethod(self, name, fn)
    rawset(self, name, method)
    return method
end }
local function newWidget(kind, parent, template)
    return setmetatable({ kind = kind, parent = parent, template = template, shown = true, scripts = {}, points = {}, children = {}, lines = {} }, Checked)
end
for _, name in ipairs({ "SetFrameStrata", "EnableMouse", "SetMouseMotionEnabled",
    "SetFixedFrameLevel", "SetBackdrop", "SetBackdropColor", "SetBackdropBorderColor", "SetJustifyH", "SetWordWrap",
    "SetHighlightTexture", "SetMultiLine", "SetAutoFocus", "SetFontObject", "SetScrollChild",
    "SetFocus", "HighlightText", "SetNormalFontObject", "SetHighlightFontObject", "SetDisabledFontObject" }) do
    Widget[name] = function() end
end
function Widget:CreateTexture() return newWidget("Texture", self) end
function Widget:CreateFontString() return newWidget("FontString", self) end
function Widget:SetTexture(t) self.texture = t; return true end
function Widget:SetDesaturated(v) self.desaturated = v end
function Widget:SetVertexColor(...) self.color = { ... } end
function Widget:SetText(t) self.text = t end
function Widget:SetSize(w, h) self.w, self.h = w, h end
function Widget:GetSize() return self.w, self.h end
function Widget:SetHeight(h) self.h = h end
function Widget:SetWidth(w) self.w = w end
function Widget:GetStringWidth() return #(self.text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") * 6.1 end
Widget.GetTextWidth = Widget.GetStringWidth
function Widget:SetScale(s) self.scale = s end
function Widget:SetAlpha(a) self.alpha = a end
function Widget:SetFrameLevel(l) self.level = l end
function Widget:SetPoint(...) self.points[#self.points + 1] = { ... } end
function Widget:SetAllPoints() end
function Widget:ClearAllPoints() self.points = {} end
function Widget:SetScript(name, fn) self.scripts[name] = fn end
function Widget:RegisterEvent(event) strict.CheckRegister(event); self.client.events[event] = self; return true end
function Widget:SetEnabled(v) self.disabled = not v end
function Widget:Show() self.shown = true end
function Widget:SetMouseClickEnabled(v) self.clicks = v end
function Widget:SetPassThroughButtons(...) assert(not self.client.combat, "blocked in combat"); self.passes = { ... } end
function Widget:Hide() self.shown = false end
function Widget:SetShown(v) self.shown = v and true or false end
function Widget:IsShown() return self.shown end

---------------------------------------------------------------------------
-- Clients
---------------------------------------------------------------------------
local SECRET = strict.SECRET
wow.SECRET = SECRET

-- options: name, fullName, sender, questie (table of globals), log, offers (quests the game says can be picked up)
function wow.NewClient(options)
    local client = { options = options, name = options.name, events = {}, tickers = {}, prints = {},
        log = options.log or {}, offers = options.offers or {}, online = true, sentAt = {}, allowance = 10, allowanceAt = wow.now, errors = {} }
    local env = {}
    client.env = env
    env._G = env

    local party = function() return wow.party and wow.party[client] and wow.party or nil end
    local function unit(token)
        if token == "player" then return client end
        local index = tonumber(token:match("^party(%d)$"))
        local others = {}
        for _, other in ipairs(party() or {}) do if other ~= client then others[#others + 1] = other end end
        return others[index]
    end
    env.UnitExists = function(token) return unit(token) ~= nil end
    env.UnitName = function(token) local u = unit(token); if client.secret then return SECRET end; return u and u.name end
    env.GetUnitName = function(token) local u = unit(token); if client.secret then return SECRET end; return u and (u.options.fullName or u.name) end
    env.UnitGUID = function(token) local u = unit(token); if client.secret then return SECRET end; return u and "Player-1-" .. u.name end
    env.UnitIsConnected = function(token) local u = unit(token); return u ~= nil and u.online end
    env.UnitIsVisible = function(token) local u = unit(token); return u ~= nil and u.online and not u.far end
    env.IsInGroup = function(category) return party() ~= nil and category == nil end
    env.IsInRaid = function() return party() ~= nil and wow.raid == true end
    env.LE_PARTY_CATEGORY_INSTANCE = 2
    env.UNKNOWNOBJECT = "Unknown"
    env.issecretvalue = function(v) return v == SECRET end
    env.GetTime = function() return wow.now end
    env.GetServerTime = function() return math.floor(1798000000 + wow.now) end
    env.debugprofilestop = function() return os.clock() * 1000 end
    env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
    env.unpack, env.UIParent = table.unpack, newWidget("Frame")
    env.debugstack = function() return "stack" end
    env.geterrorhandler = function() return function(err) client.errors[#client.errors + 1] = err end end
    env.GetLocale = function() return "enUS" end
    env.GetBuildInfo = function() return "1.60.1", "71346", "", 16001 end
    env.C_QuestLine = setmetatable({}, { __index = function(_, key) error("available quests were read: " .. key) end })
    env.C_Timer = { After = function(delay, fn) client.tickers[#client.tickers + 1] = { period = math.huge, at = wow.now + delay, fn = fn } end,
        NewTicker = function(period, fn) client.tickers[#client.tickers + 1] = { period = period, at = wow.now + period, fn = fn } end }
    env.SlashCmdList, env.SOUNDKIT, env.PlaySound = {}, { IG_MAINMENU_OPTION_CHECKBOX_ON = 1 }, function() end
    env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, text) client.prints[#client.prints + 1] = text end }
    env.Enum = { UIMapType = { Cosmic = 0, World = 1, Continent = 2, Zone = 3 }, QuestTag = { Group = 1, Dungeon = 81 },
        TooltipDataLineType = { QuestObjective = 8, QuestTitle = 17, QuestPlayer = 18 } }
    -- World 947 holds continent 1414, which holds zones 1 (its left half) and 2 (its right half).
    local maps = { [947] = { 0, 1 }, [1414] = { 947, 2 }, [1] = { 1414, 3 }, [2] = { 1414, 3 }, [11] = { 1, 5 }, [1437] = { 1414, 3 }, [1426] = { 1414, 3 } }
    env.C_Map = {
        GetMapInfo = function(id) return maps[id] and { mapID = id, name = ({ "Westfall", "Duskwood", [1414] = "Kalimdor", [947] = "Azeroth", [1437] = "Wetlands", [1426] = "Dun Morogh" })[id], parentMapID = maps[id][1], mapType = maps[id][2] } end,
        GetBestMapForUnit = function(token) local u = unit(token); return u and (u.here or u.map) end,
        GetFallbackWorldMapID = function() return 947 end,
        GetMapChildrenInfo = function(id, kind, deep)
            assert(id == 947 and kind == 3 and deep)
            local list = { { mapID = 1 }, { mapID = 2 } }
            for _, map in ipairs(client.moreZones or {}) do list[#list + 1] = { mapID = map } end
            return list
        end,
        GetMapRectOnMap = function(map, top)
            if top == 1414 and map == 1 then return 0, 0.5, 0, 1 elseif top == 1414 and map == 2 then return 0.5, 1, 0, 1 end
            return 0, 0, 0, 0
        end,
    }
    env.InCombatLockdown = function() return client.combat or false end
    env.IsModifiedClick = function(what) return what == "CHATLINK" and client.shift or false end
    env.SetItemRef = function(target, link) client.opened, client.link = target, link end
    env.ERR_QUEST_PUSH_ACCEPTED_S, env.ERR_QUEST_PUSH_DECLINED_S = "%s has accepted your quest.", "%s has declined your quest."
    env.ERR_QUEST_PUSH_BUSY_S, env.ERR_QUEST_PUSH_SUCCESS_S = "%s is busy.", "Sharing quest with %s..."
    env.ERR_QUEST_PUSH_ONQUEST_S = "%1$s is already on that quest."
    client.said, client.pushed, client.unshareable = {}, {}, {}
    env.ERR_QUEST_PUSH_INVALID_S = "%s is not eligible for that quest."
    -- Each other player near this one answers a second later: client.answer(id) gives "accepted", "declined", "invalid"
    -- or nil for someone who leaves the window open. Only accepting puts the quest in their log.
    env.QuestLogPushQuest = function(index)
        local id = client.log[index].questID
        client.pushed[#client.pushed + 1] = id
        for _, other in ipairs(assert(party())) do
            if other ~= client and other.online and not other.far and other.answer then env.C_Timer.After(other.delay or 1, function()
                local has
                for _, q in ipairs(other.log) do has = has or q.questID == id end
                local answer = has and "onquest" or other.answer(id)
                if not answer or answer == "" or not other.online or not party() then return end
                if answer == "accepted" then
                    if other.receive then other.receive(id) else other.log[#other.log + 1] = wow.Quest(id, false, { 0, 8 }) end
                    for _, c in ipairs(wow.party) do if c.ns then c:Fire("UNIT_QUEST_LOG_CHANGED", c == other and "player" or "party1") end end
                    if other.ns then other:Fire("QUEST_ACCEPTED", id); other:Fire("QUEST_LOG_UPDATE") end
                end
                client:Fire("CHAT_MSG_SYSTEM", (env["ERR_QUEST_PUSH_" .. answer:upper() .. "_S"]:gsub("%%1?%$?s", other.name)))
            end) end
        end
    end
    env.ChatFrameUtil = { InsertLink = function(link) client.inserted = link end }
    env.GetInstanceInfo = function() return client.dungeon or "Azeroth", client.dungeon and "party" or "none", 1, "", 5, 0, false, client.dungeonMap or 0, 5 end
    -- A human warrior, unless the test says otherwise.
    env.UnitFactionGroup = function() return client.faction or "Alliance", client.faction or "Alliance" end
    env.UnitLevel = function() return client.level end
    env.UnitRace = function() if client.secret then return SECRET, SECRET, SECRET end return "Human", "Human", client.race or 1 end
    env.UnitClass = function() if client.secret then return SECRET, SECRET, SECRET end return "Warrior", "WARRIOR", client.class or 1 end
    env.C_CVar = { GetCVar = function() return "1" end }
    env.BackdropTemplateMixin = {}
    client.frames = {}
    env.CreateFrame = function(kind, name, parent, template)
        local w = newWidget(kind, parent, template)
        w.client = client
        client.frames[#client.frames + 1] = w
        if name then assert(name:find("^PartyMap")); rawset(env, name, w) end
        return w
    end
    local tip = newWidget("GameTooltip")
    env.GameTooltip = tip
    function tip:SetOwner(owner) self.owner, self.lines = owner, {} end
    function tip:IsOwned(owner) return self.shown and self.owner == owner end
    function tip:Hide() self.owner, self.shown = nil, false end
    function tip:AddLine(text, r, g, b)
        self.lines[#self.lines + 1] = text
        self.colors = self.colors or {}
        self.colors[text] = { r, g, b }
    end
    tip.SetText = tip.AddLine
    function tip:AddDoubleLine(a, b) self.lines[#self.lines + 1] = a .. " | " .. b end

    local canvas = newWidget("Frame")
    canvas:SetSize(1002, 668)
    client.canvas, client.map, client.scale = canvas, options.map or 1, 1
    function canvas:GetLeft() return 0 end
    function canvas:GetTop() return 0 end
    function canvas:GetEffectiveScale() return client.scale * 0.5 end
    env.WorldMapFrame = newWidget("Frame")
    -- A marker drawn by the game or Questie, at a position on the open map. Its own scale is 0.5.
    client.gamePins = {}
    function client:Marker(x, y, size, fields)
        local m = newWidget("Frame")
        m.x, m.y = x, y
        function m:GetCenter() return self.x * 1002 * client.scale, -self.y * 668 * client.scale end
        function m:GetWidth() return size end
        function m:GetEffectiveScale() return 0.5 end
        function m:IsVisible() return self.shown end
        for key, value in pairs(fields) do m[key] = value end
        return m
    end
    env.WorldMapFrame.EnumeratePinsByTemplate = function(_, template)
        assert(template == "QuestPinTemplate" or template == "QuestOfferPinTemplate")
        local i, list = 0, template == "QuestPinTemplate" and client.gamePins or client.offerPins or {}
        return function() i = i + 1; return list[i] end
    end
    env.WorldMapFrame.GetCanvas = function() return canvas end
    env.WorldMapFrame.GetCanvasContainer = function() return canvas end
    env.WorldMapFrame.GetMapID = function() return client.map end
    env.WorldMapFrame.GetCanvasScale = function() return client.scale end

    -- Difficulty follows the quest's level, as in the game. A quest without loaded data always looks fair.
    client.level, client.notLoaded = 10, {}
    env.HaveQuestData = function(id) return not client.notLoaded[id] end
    env.C_PlayerInfo = { GetContentDifficultyQuestForPlayer = function(id)
        local gap = (wow.places[id] and wow.places[id].level or client.level) - client.level
        if client.notLoaded[id] then return 2 end
        return gap >= 5 and 4 or gap >= 3 and 3 or gap >= -2 and 2 or gap >= -5 and 1 or 0
    end }
    env.GetDifficultyColor = function(difficulty) return wow.difficultyColors[difficulty] end
    env.C_EncounterJournal = { GetDungeonEntrancesForMap = function(map)
        local list = {}
        for i, name in ipairs(client.entrances and client.entrances[map] or {}) do list[i] = type(name) == "table" and name or { name = name } end
        return list
    end, GetInstanceForGameMap = function(map) return ({ [90] = 231, [36] = 63 })[map] end }
    env.C_QuestLog = {
        GetNumQuestLogEntries = function() return #client.log end,
        GetInfo = function(i) return client.log[i] end,
        IsComplete = function(id) for _, q in ipairs(client.log) do if q.questID == id then return q.complete or false end end return false end,
        ReadyForTurnIn = function() return nil end,
        IsOnQuest = function(id) for _, q in ipairs(client.log) do if q.questID == id then return true end end return false end,
        IsQuestFlaggedCompleted = function(id) return client.completed and client.completed[id] or false end,
        GetTitleForQuestID = function(id) return wow.places[id] and wow.places[id].name end,
        RequestLoadQuestByID = function(id) client.asked = id end,
        -- As in the real game, the position moves to the turn-in once the quest is complete.
        GetQuestsOnMap = function(map)
            local list = {}
            for _, q in ipairs(client.log) do
                local place = wow.places[q.questID]
                for _, at in ipairs(place and (q.complete and { place.finish } or place.targets) or {}) do
                    if at[1] == map then list[#list + 1] = { questID = q.questID, mapID = map, x = at[2], y = at[3], inProgress = not q.complete } end
                end
            end
            for id in pairs(client.offers) do
                local at = wow.places[id].start
                if at[1] == map then list[#list + 1] = { questID = id, mapID = map, x = at[2], y = at[3], isQuestStart = true } end
            end
            return list
        end,
        -- The game answers from the other player's real log, unless they are too far away.
        IsUnitOnQuest = function(token, id)
            local u = unit(token)
            for _, q in ipairs(u and u.online and not u.far and u.log or {}) do if q.questID == id then return true end end
            return false
        end,
        IsPushableQuest = function(id) return not client.unshareable[id] end,
        GetQuestTagInfo = function(id) for _, q in ipairs(client.log) do if q.questID == id and q.tag then return { tagID = q.tag, tagName = "x" } end end end,
        GetLogIndexForQuestID = function(id) for i, q in ipairs(client.log) do if q.questID == id then return i end end end,
        IsFailed = function(id) for _, q in ipairs(client.log) do if q.questID == id then return q.failed or false end end return false end,
        GetQuestObjectives = function(id) for _, q in ipairs(client.log) do if q.questID == id then return q.objectives end end
            local place = wow.places[id] -- a quest that is not in this player's own log
            return place and { { text = "0/8 " .. place.target, numFulfilled = 0, numRequired = 8, finished = false } } or {}
        end,
    }
    env.C_TooltipInfo = { GetQuestPartyProgress = function(id, omitTitle, ignoreActivePlayer)
        assert(omitTitle and ignoreActivePlayer)
        local lines = {}
        for _, other in ipairs(party() or {}) do
            if other ~= client and other.online and not other.far then
                -- As in players' reports: everyone near is listed under every quest, whether they have it or not.
                lines[#lines + 1] = { type = 18, leftText = "|cffffd100" .. (other.options.fullName or other.name) .. "|r", guid = "Player-1-" .. other.name }
                local has = false
                for _, q in ipairs(other.log) do
                    if q.questID == id then
                        has = true
                        for _, o in ipairs(q.objectives) do
                            lines[#lines + 1] = { type = 8, leftText = ("- %d/%d %s"):format(o.numFulfilled, o.numRequired, wow.places[id] and wow.places[id].target or "Thing"), completed = o.finished }
                        end
                    end
                end
                if not has then lines[#lines + 1] = { type = 8, leftText = "- Not on quest", completed = false } end
            end
        end
        return lines[1] and { type = 24, lines = lines } or nil
    end }
    -- The limits the real client applies: 255 bytes, a burst of 10, then one message per second.
    env.C_ChatInfo = {
        InChatMessagingLockdown = function() return client.lockdown or false end,
        SendChatMessage = function(text, kind) client.said[#client.said + 1] = { text = text, type = kind, after = #client.pushed } end,
        RegisterAddonMessagePrefix = function(prefix) assert(#prefix <= 16); client.prefix = prefix; return 0 end,
        SendAddonMessage = function(prefix, text, channel)
            assert(#text <= 255, "message too long: " .. #text)
            assert(not text:find("[%z\1-\31|]"), "control character in message")
            if client.lockdown then return 11 end
            client.allowance = math.min(10, client.allowance + (wow.now - client.allowanceAt))
            client.allowanceAt = wow.now
            if client.allowance < 1 then client.throttled = (client.throttled or 0) + 1; return 3 end
            client.allowance = client.allowance - 1
            if not party() then return 5 end
            client.messages = client.messages or {}
            client.messages[#client.messages + 1] = text
            wow.wire[#wow.wire + 1] = { from = client, prefix = prefix, text = text, channel = channel }
            return 0
        end,
    }
    for key, value in pairs(options.questie or {}) do env[key] = value end
    strict.Seal(env)

    function client:Fire(event, ...)
        strict.CheckEvent(event, ...)
        local frame = self.events[event]
        if frame then frame.scripts.OnEvent(frame, event, ...) end
    end
    function client:Load()
        self.events, self.tickers = {}, {}
        local ns = {}
        self.ns = ns
        for _, file in ipairs(source.Files(root)) do assert(loadfile(root .. "/PartyMap/" .. file, "t", env))("PartyMap", ns) end
        self:Fire("ADDON_LOADED", "PartyMap")
        self:Fire("PLAYER_LOGIN")
        self:Fire("PLAYER_ENTERING_WORLD")
    end
    -- Runs the map's OnUpdate as if the world map were open.
    function client:OpenMap(frames)
        for _ = 1, frames or 50 do
            wow.now = wow.now + 0.02
            for _, frame in ipairs(self.frames) do
                if frame.parent == canvas and frame.scripts.OnUpdate then frame.scripts.OnUpdate(frame, 0.02) end
            end
        end
        local pins = {}
        for _, frame in ipairs(self.frames) do
            if frame.entries and frame.shown then pins[#pins + 1] = frame end
        end
        return pins
    end
    function client:Member(name)
        for _, member in ipairs(self.ns.Sync.members) do if member.name == name then return member end end
    end
    -- Where a marker is on screen, in pixels.
    function client:At(pin) return pin.points[1][4], -pin.points[1][5] end
    function client:Click(pin, button) pin.scripts.OnMouseUp(pin, button or "LeftButton") end
    function client:Tooltip(pin)
        pin.scripts.OnEnter(pin)
        env.GameTooltip:Show()
        return table.concat(env.GameTooltip.lines, "\n")
    end
    wow.clients[#wow.clients + 1] = client
    return client
end

function wow.SetParty(...)
    local previous = wow.party
    wow.party = nil
    local list = { ... }
    if #list > 1 then
        for _, client in ipairs(list) do list[client] = true end
        wow.party = list
    end
    local told = {}
    for _, group in ipairs({ previous or {}, list }) do
        for _, client in ipairs(group) do
            if not told[client] and client.ns then told[client] = true; client:Fire("GROUP_ROSTER_UPDATE") end
        end
    end
end

function wow.Run(seconds)
    local stop = wow.now + seconds
    while wow.now < stop do
        wow.now = wow.now + 0.05
        for _, client in ipairs(wow.clients) do
            for _, ticker in ipairs(client.online and client.tickers or {}) do
                if wow.now >= ticker.at then ticker.at = ticker.at + ticker.period; ticker.fn() end
            end
        end
        local wire = wow.wire
        wow.wire = {}
        for _, message in ipairs(wire) do
            wow.total = (wow.total or 0) + 1
            if not (wow.drop and wow.drop(message)) then
                for _, client in ipairs(wow.party or {}) do
                    if client.online and client.prefix == message.prefix then
                        client:Fire("CHAT_MSG_ADDON", message.prefix, message.text, message.channel,
                            message.from.options.sender or message.from.options.fullName or message.from.name)
                    end
                end
            end
        end
    end
end

function wow.Reset()
    wow.clients, wow.wire, wow.party, wow.drop, wow.raid, wow.total = {}, {}, nil, nil, nil, 0
end

-- A quest log row.
function wow.Quest(id, complete, ...)
    local objectives = {}
    for i, o in ipairs({ ... }) do
        objectives[i] = { type = o[3] or "monster", numFulfilled = o[1], numRequired = o[2], finished = o[1] >= o[2], text = "x" }
    end
    return { questID = id, isHeader = false, isHidden = false, complete = complete, objectives = objectives }
end

return wow
