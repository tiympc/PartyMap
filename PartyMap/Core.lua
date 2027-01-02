-- PartyMap: see your party's quests on the world map.
local ADDON, ns = ...

ns.version = "0.1.15"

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

-- Questie is optional. Reads Questie's internal modules without ImportModule, which would create missing ones.
function ns.Module(name)
    local modules = QuestieLoader and QuestieLoader._modules
    local module = type(modules) == "table" and modules[name]
    return type(module) == "table" and module or nil
end

-- Calls into the game or Questie that may fail. Fail to nil and remember why.
function ns.Try(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c = pcall(fn, ...)
    if ok then return a, b, c end
    ns.lastError = tostring(a)
    return nil
end

-- A short history for /partymap report. It never contains names or chat and stays on this computer.
local MAX_LOG, MAX_ERRORS = 80, 10
ns.log, ns.errors = {}, {}

function ns.Log(text)
    table.insert(ns.log, ("%.1f %s"):format(GetTime(), text))
    if #ns.log > MAX_LOG then table.remove(ns.log, 1) end
end

local function onError(err)
    local text = tostring(err)
    local known = ns.errors[text]
    if known then
        known.count = known.count + 1
    elseif #ns.errors < MAX_ERRORS then
        known = { text = text, stack = debugstack and debugstack(2, 8, 0) or "", count = 1 }
        ns.errors[text] = known
        table.insert(ns.errors, known)
    end
    -- Still show it the way the player has chosen to see Lua errors.
    if geterrorhandler then geterrorhandler()(err) end
end

-- Wraps a callback so that its errors also end up in the report.
function ns.Guard(fn)
    return function(...)
        local args, count = { ... }, select("#", ...)
        xpcall(function() fn(unpack(args, 1, count)) end, onError)
    end
end

function ns.Print(text)
    DEFAULT_CHAT_FRAME:AddMessage("|cffffd91aPartyMap|r: " .. text)
end

-- Everyone is ticked until the player unticks them.
function ns.IsShown(member)
    return not PartyMapDB.hidden[member.name]
end

function ns.SetShown(member, shown)
    PartyMapDB.hidden[member.name] = not shown or nil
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
    table.insert(handlers[event], ns.Guard(handler))
    -- An event this client does not know raises an error. Treat it as one that never fires.
    pcall(events.RegisterEvent, events, event)
end

events:SetScript("OnEvent", function(_, event, ...)
    for _, handler in ipairs(handlers[event]) do handler(...) end
end)

ns.On("ADDON_LOADED", function(name)
    if name ~= ADDON then return end
    if type(PartyMapDB) ~= "table" then PartyMapDB = {} end
    if type(PartyMapDB.hidden) ~= "table" then PartyMapDB.hidden = {} end
    PartyMapDB.shown = nil -- up to 0.1.9, where everyone was off until ticked
end)

ns.On("PLAYER_LOGIN", function()
    ns.Map.Create()
    ns.Panel.Create()
    ns.Sync.Start()
    local api = Questie and Questie.API
    if api and api.RegisterOnReady then
        api.RegisterOnReady(function()
            ns.questieReady = true
            ns.Log("Questie ready")
            ns.Refresh()
        end)
    end
end)
