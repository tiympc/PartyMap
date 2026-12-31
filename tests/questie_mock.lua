-- The parts of Questie that PartyMap reads. Anything else is an error, above all its available quests.
return function()
    local modules = setmetatable({
        QuestieMap = { questIdFrames = {}, manualFrames = {} },
        QuestieDB = { QueryQuestSingle = function(id) return "Questie name " .. id end },
    }, { __index = function(_, name) error("Questie module was read: " .. name) end })
    return {
        QuestieLoader = { _modules = modules },
        Questie = { API = { RegisterOnReady = function(fn) fn() end } },
    }, modules
end
