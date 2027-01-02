-- /partymap report: one block of text that describes what PartyMap sees, for the player to copy.
-- Addons cannot use the internet. Nothing here leaves the computer unless the player sends it.
-- Players appear by color only. Quest numbers, positions and errors are included; names are not.
local _, ns = ...
local Report = {}
ns.Report = Report

local MAX_LISTED = 40
local frame

local function text(value)
    if ns.IsSecret(value) then return "<secret>" end
    if type(value) == "number" and value % 1 ~= 0 then return ("%.3f"):format(value) end
    return tostring(value)
end

local function count(t)
    local n = 0
    for _ in pairs(t or {}) do n = n + 1 end
    return n
end

-- Calls a game function and describes the outcome, including an error or a missing function.
local function probe(add, name, fn, ...)
    if type(fn) ~= "function" then
        add(name .. ": function missing")
        return nil
    end
    local ok, result = pcall(fn, ...)
    if not ok then
        add(name .. ": error " .. tostring(result))
        return nil
    end
    if type(result) ~= "table" then
        add(name .. ": " .. text(result))
        return nil
    end
    add(("%s: %d results"):format(name, count(result)))
    return result
end

-- Lists every simple field, because what these functions fill in on Forever is what we want to learn.
-- Text fields can hold quest titles but never player names, so only their presence is noted.
local function describe(entry)
    if type(entry) ~= "table" then return text(entry) end
    local fields = {}
    for key, value in pairs(entry) do
        if ns.IsSecret(value) or type(value) == "number" or type(value) == "boolean" then
            fields[#fields + 1] = tostring(key) .. "=" .. text(value)
        elseif type(value) == "string" then
            fields[#fields + 1] = tostring(key) .. "=<text>"
        end
    end
    table.sort(fields)
    return table.concat(fields, " ")
end

local function list(add, results)
    for i, entry in ipairs(results or {}) do
        if i > MAX_LISTED then
            add("  ...")
            break
        end
        add("  " .. describe(entry))
    end
end

local function currentMap()
    if WorldMapFrame:IsShown() then return WorldMapFrame:GetMapID() end
    return C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
end

local function build(map)
    local lines = {}
    local function add(line) lines[#lines + 1] = line end
    local function section(title, fn)
        add("")
        add("[" .. title .. "]")
        local ok, err = pcall(fn)
        if not ok then add("report section failed: " .. tostring(err)) end
    end

    add("PartyMap report")
    section("versions", function()
        local version, build, _, interface = GetBuildInfo()
        add(("PartyMap %s, game %s build %s interface %s, %s"):format(ns.version, text(version), text(build), text(interface), GetLocale()))
        local metadata = C_AddOns and C_AddOns.GetAddOnMetadata
        add(("Questie (optional) %s, QuestieDB %s, ready: %s"):format(metadata and text(metadata("Questie", "Version")) or "?",
            metadata and text(metadata("QuestieDB", "Version")) or "?", tostring(ns.questieReady == true)))
        -- The game's own quest guidance setting, which may decide what the functions below return.
        add("questPOI: " .. text(C_CVar and ns.Try(C_CVar.GetCVar, "questPOI")))
    end)
    section("now", function()
        local lockdown = C_ChatInfo.InChatMessagingLockdown
        add(("time %.1f, you on map %s, %s, messages blocked by the game: %s"):format(GetTime(),
            text(ns.Try(C_Map.GetBestMapForUnit, "player")), ns.Quests.GetDungeon() and "in " .. ns.Quests.GetDungeon() or "not in a dungeon", lockdown and text(ns.Try(lockdown)) or "?"))
    end)
    section("quests done", function()
        for _, place in ipairs(ns.Progress.GetPlaces(map)) do
            local open = {}
            ns.Progress.Get(place.kind, place.id, open)
            table.sort(open)
            add(("%s %d: %d of %d done, still open: %s"):format(place.kind, place.id, place.done, place.total, table.concat(open, " ")))
        end
    end)
    section("cannot take yet", function()
        local me = ns.Sync.members[1]
        for _, member in ipairs(me and me.active and ns.Sync.members or {}) do
            for id in pairs(not member.isSelf and ns.Sync.GetQuests(member) or {}) do
                local need = not me.active[id] and ns.Needs.Get(id)
                if need then
                    add(("%s member, quest %d: %s"):format(member.color.name, id, need.never and "not for your " .. need.never
                        or ("level %s, next %s%s, %d missing"):format(text(need.level), text(need.next), need.isActive and " (in your log)" or "", need.count)))
                end
            end
        end
    end)
    -- Nearby: whether the game lists them under the player's quests, and whether it shows the character itself.
    section("party", function()
        for _, member in ipairs(ns.Sync.members) do
            add(("%s: %s, shown %s, %d quests, %d in common, heard %s"):format(member.color.name, ns.Sync.GetStatus(member),
                tostring(ns.IsShown(member)), count(member.active), count(member.common),
                member.heardAt and ("%.0fs ago"):format(GetTime() - member.heardAt) or "never"))
            if not member.isSelf then
                add(("  listed by the game %s, visible %s, on map %s"):format(member.near == nil and "?" or tostring(member.near),
                    text(ns.Try(UnitIsVisible, member.unit)), text(ns.Try(C_Map.GetBestMapForUnit, member.unit))))
            end
        end
        add(("messages: sent %d, received %d, failed %d, queued %d"):format(ns.Sync.GetStats()))
    end)
    section("map", function()
        local stats = ns.Map.stats
        add(("draws %d, slowest %.1f ms, markers %d: %d on shared quests, %d moved aside; other markers here %d"):format(
            stats.draws, stats.slowest, stats.pins, stats.shared, stats.moved, stats.existing))
        local reads = ns.Quests.stats
        add(("position reads %d of %d zones, slowest %.1f ms"):format(reads.scans, reads.zones, reads.slowest))
    end)
    local active = ns.Quests.GetActive() or {}
    section("own quests", function()
        for id, quest in pairs(active) do
            local parts = {}
            for i, objective in ipairs(quest.objectives) do
                parts[i] = (objective.done and "+" or "") .. text(objective.have) .. "/" .. text(objective.need)
            end
            for _, point in ipairs(quest.points) do
                parts[#parts + 1] = ("@%d %.3f %.3f"):format(point.map, point.x, point.y)
            end
            if not quest.points[1] then parts[#parts + 1] = "no position" end
            add(("%d %s %s"):format(id, quest.ready and "ready" or "active", table.concat(parts, " ")))
        end
    end)
    section("share zone quests, map " .. text(map), function()
        local dungeon = ns.Quests.GetDungeon()
        if dungeon then add("in " .. dungeon) end
        for id, quest in pairs(active) do
            add(("%d %s, listed under %s"):format(id, ns.Panel.Explain(id, quest, map), text(quest.header)))
        end
    end)
    -- What the game itself tells about the party, unfiltered except for names.
    section("party on own quests", function()
        for id in pairs(active) do
            local parts = {}
            for _, member in ipairs(ns.Sync.members) do
                if not member.isSelf then
                    local ok, on = pcall(C_QuestLog.IsUnitOnQuest, member.unit, id)
                    parts[#parts + 1] = member.color.name .. " " .. (ok and text(on) or "error " .. tostring(on))
                end
            end
            add(id .. " " .. table.concat(parts, ", "))
            local data = ns.Try(C_TooltipInfo and C_TooltipInfo.GetQuestPartyProgress, id, true, true)
            if ns.IsSecret(data) then add("  <secret>") elseif type(data) == "table" and not ns.IsSecret(data.lines) then list(add, data.lines) end
        end
    end)
    -- What the game returns for one zone, unfiltered.
    section("game quest data for map " .. text(map), function()
        if not map then
            add("no map")
            return
        end
        local logApi = C_QuestLog
        list(add, probe(add, "GetQuestsOnMap", logApi.GetQuestsOnMap, map))
        list(add, probe(add, "TaskQuest.GetQuestsOnMap", C_TaskQuest and C_TaskQuest.GetQuestsOnMap, map))
        for id in pairs(active) do
            local ok, x, y = pcall(logApi.GetNextWaypointForMap, id, map)
            add(("next waypoint %d: %s %s"):format(id, ok and text(x) or "error " .. tostring(x), ok and text(y) or ""))
        end
    end)
    section("errors", function()
        for _, err in ipairs(ns.errors) do add(("%dx %s\n%s"):format(err.count, err.text, err.stack)) end
        if ns.lastError then add("failed call: " .. ns.lastError) end
        if #ns.errors == 0 and not ns.lastError then add("none") end
    end)
    section("history", function()
        for _, line in ipairs(ns.log) do add(line) end
    end)
    return table.concat(lines, "\n")
end

local function createWindow()
    frame = CreateFrame("Frame", "PartyMapReport", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    frame:SetSize(560, 400)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("FULLSCREEN_DIALOG") -- above an open world map
    frame:EnableMouse(true)
    if frame.SetBackdrop then
        frame:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        frame:SetBackdropColor(0, 0, 0, 0.95)
    end
    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -10)
    title:SetText("PartyMap report: Ctrl+C to copy, Esc to close")
    local scroll = CreateFrame("ScrollFrame", nil, frame)
    scroll:SetPoint("TOPLEFT", 12, -32)
    scroll:SetPoint("BOTTOMRIGHT", -12, 12)
    local box = CreateFrame("EditBox", nil, scroll)
    box:SetMultiLine(true)
    box:SetAutoFocus(false)
    box:SetFontObject("GameFontHighlightSmall")
    box:SetWidth(530)
    box:SetScript("OnEscapePressed", function() frame:Hide() end)
    scroll:SetScrollChild(box)
    frame.box = box
end

function Report.Show()
    local report = build(currentMap())
    PartyMapDB.report = report -- also written to disk at the next /reload or logout
    if not frame then createWindow() end
    frame.box:SetText(report)
    frame:Show()
    frame.box:SetFocus()
    frame.box:HighlightText()
end

SLASH_PARTYMAP1 = "/partymap"
SlashCmdList.PARTYMAP = ns.Guard(function(input)
    if (input or ""):lower():match("^%s*report") then
        Report.Show()
        return
    end
    ns.Print("v" .. ns.version)
    for _, member in ipairs(ns.Sync.members) do
        local quests, isCommon = ns.Sync.GetQuests(member)
        ns.Print(("%s: %s, %d quests%s"):format(member.name, ns.Sync.StatusText(member), count(quests), isCommon and " in common" or ""))
    end
    ns.Print("/partymap report makes a report you can copy.")
end)
