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

local function idList(ids)
    table.sort(ids)
    local shown = {}
    for i = 1, math.min(#ids, MAX_LISTED) do shown[i] = ids[i] end
    return #ids .. (#ids > 0 and " (" .. table.concat(shown, " ") .. (#ids > MAX_LISTED and " ..." or "") .. ")" or "")
end

local function startsOn(quests, map)
    local ids = {}
    for id, point in pairs(quests) do
        if point.map == map then ids[#ids + 1] = id end
    end
    return ids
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
    section("party", function()
        for _, member in ipairs(ns.Sync.members) do
            add(("%s: %s, shown %s, %d active, %d available, heard %s"):format(member.color.name, ns.Sync.GetStatus(member),
                tostring(ns.IsShown(member)), count(member.active), count(member.available),
                member.heardAt and ("%.0fs ago"):format(GetTime() - member.heardAt) or "never"))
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
    local active, available = ns.Quests.GetActive() or {}, ns.Quests.GetAvailable() or {}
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
        add(("available: %d, of which from the game: %d"):format(count(available), count(ns.Quests.Scan().available)))
    end)
    -- What the game returns for one zone, unfiltered.
    section("game quest data for map " .. text(map), function()
        if not map then
            add("no map")
            return
        end
        add("available here: " .. idList(startsOn(available, map)))
        local lineApi, logApi = C_QuestLine or {}, C_QuestLog
        list(add, probe(add, "GetAvailableQuestLines", lineApi.GetAvailableQuestLines, map))
        list(add, probe(add, "GetForceVisibleQuests", lineApi.GetForceVisibleQuests, map))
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
    local map = currentMap()
    -- The game loads a zone's available quests on request. Give it a moment to answer.
    if map and C_QuestLine and C_QuestLine.RequestQuestLinesForMap then pcall(C_QuestLine.RequestQuestLinesForMap, map) end
    ns.Print("preparing a report...")
    C_Timer.After(2, ns.Guard(function()
        local report = build(map)
        PartyMapDB.report = report -- also written to disk at the next /reload or logout
        if not frame then createWindow() end
        frame.box:SetText(report)
        frame:Show()
        frame.box:SetFocus()
        frame.box:HighlightText()
    end))
end

SLASH_PARTYMAP1 = "/partymap"
SlashCmdList.PARTYMAP = ns.Guard(function(input)
    if (input or ""):lower():match("^%s*report") then
        Report.Show()
        return
    end
    ns.Print(("v%s%s"):format(ns.version, ns.questieReady and ", with available quests from Questie" or ""))
    for _, member in ipairs(ns.Sync.members) do
        ns.Print(("%s: %s, %d active, %d available"):format(member.name, ns.Sync.StatusText(member),
            count(member.active), count(member.available)))
    end
    ns.Print("/partymap report makes a report you can copy.")
end)
