-- PartyMap: see your party's quests on the world map.
local ADDON, ns = ...

ns.version = "0.1.0"

-- Slot 1 is always the local player. The others stay with a member for the whole party session.
ns.COLORS = {
    { name = "Yellow", 1.00, 0.85, 0.10 },
    { name = "Blue",   0.25, 0.60, 1.00 },
    { name = "Green",  0.25, 0.90, 0.30 },
    { name = "Purple", 0.78, 0.42, 1.00 },
    { name = "Orange", 1.00, 0.48, 0.05 },
}

-- Forever hides some values from addons ("secret" values). They error when compared, so test first.
function ns.IsSecret(value)
    return (issecretvalue and issecretvalue(value)) and true or false
end

-- Reads Questie's internal modules without ImportModule, which would create missing ones.
function ns.Module(name)
    local modules = QuestieLoader and QuestieLoader._modules
    local module = type(modules) == "table" and modules[name]
    return type(module) == "table" and module or nil
end

-- Calls into Questie internals can break when Questie updates. Fail to nil and remember why.
function ns.Try(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c = pcall(fn, ...)
    if ok then return a, b, c end
    ns.lastError = tostring(a)
    return nil
end

function ns.Print(text)
    DEFAULT_CHAT_FRAME:AddMessage("|cffffd91aPartyMap|r: " .. text)
end

function ns.IsShown(member)
    return PartyMapDB.shown[member.name] == true
end

function ns.SetShown(member, shown)
    PartyMapDB.shown[member.name] = shown and true or nil
    ns.Refresh()
end

-- Anything that affects the panel or the markers ends up here.
function ns.Refresh()
    if ns.Panel then ns.Panel.Update() end
    if ns.Map then ns.Map.dirty = true end
end

local events = CreateFrame("Frame")
local handlers = {}

function ns.On(event, handler)
    handlers[event] = handlers[event] or {}
    table.insert(handlers[event], handler)
    -- An event this client does not know raises an error. Treat it as one that never fires.
    pcall(events.RegisterEvent, events, event)
end

events:SetScript("OnEvent", function(_, event, ...)
    for _, handler in ipairs(handlers[event]) do handler(...) end
end)

ns.On("ADDON_LOADED", function(name)
    if name ~= ADDON then return end
    if type(PartyMapDB) ~= "table" then PartyMapDB = {} end
    if type(PartyMapDB.shown) ~= "table" then PartyMapDB.shown = {} end
end)

ns.On("PLAYER_LOGIN", function()
    ns.Map.Create()
    ns.Panel.Create()
    ns.Sync.Start()
    local api = Questie and Questie.API
    if api and api.RegisterOnReady then
        api.RegisterOnReady(function()
            ns.questieReady = true
            ns.Sync.QuestsChanged()
            ns.Refresh()
        end)
    else
        ns.Print("this version of Questie is not supported. Please update Questie.")
    end
end)

SLASH_PARTYMAP1 = "/partymap"
SlashCmdList.PARTYMAP = function()
    local active, available = 0, 0
    for _ in pairs(ns.Quests.GetActive() or {}) do active = active + 1 end
    for _ in pairs(ns.Quests.GetAvailable() or {}) do available = available + 1 end
    ns.Print(("v%s, Questie %s, sharing %d active and %d available quests"):format(
        ns.version, ns.questieReady and "ready" or "not ready", active, available))
    ns.Print(("messages sent %d, received %d, failed %d, queued %d"):format(ns.Sync.GetStats()))
    for _, member in ipairs(ns.Sync.members) do
        local quests, offers = 0, 0
        for _ in pairs(member.active or {}) do quests = quests + 1 end
        for _ in pairs(member.available or {}) do offers = offers + 1 end
        ns.Print(("%s: %s, %d active, %d available"):format(
            member.name, ns.Sync.StatusText(member), quests, offers))
    end
    if ns.lastError then ns.Print("last error: " .. ns.lastError) end
end
