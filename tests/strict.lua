-- Makes the simulated client as strict as the game. Every call the addon makes is compared with
-- tests/game_api.lua, which comes from the game's own documentation. PartyMap catches some errors itself, so
-- everything that is wrong is also collected in strict.problems, and the test that caused it fails.
return function(root)
    local api = dofile(root .. "/tests/game_api.lua")
    local strict = { api = api, problems = {} }

    function strict.Problem(...)
        local text = string.format(...)
        for line in debug.traceback("", 2):gmatch("[^\n]+") do
            local where = line:match("PartyMap/(%w+%.lua:%d+)")
            if where then text = text .. " at " .. where; break end
        end
        if #strict.problems < 20 then strict.problems[#strict.problems + 1] = text end
        return text
    end
    local function fail(...) error(strict.Problem(...), 0) end

    ---------------------------------------------------------------------------
    -- Hidden values: the game lets an addon pass them around but raises an error when it uses one.
    ---------------------------------------------------------------------------
    local function used() fail("a hidden value was used") end
    strict.SECRET = setmetatable({}, { __tostring = used, __index = used, __newindex = used, __concat = used, __len = used,
        __call = used, __lt = used, __le = used, __add = used, __sub = used, __mul = used, __div = used, __unm = used })

    ---------------------------------------------------------------------------
    -- Values
    ---------------------------------------------------------------------------
    local function parse(list)
        local kinds = {}
        for word in list:gmatch("%S+") do
            kinds[#kinds + 1] = { type = word:match("^%a+"), optional = word:find("?", 1, true) ~= nil, many = word:find("*", 1, true) ~= nil }
        end
        return kinds
    end
    local function fits(value, kind)
        return kind.type == "any" or type(value) == kind.type or kind.type == "string" and type(value) == "number"
    end

    local parsed = setmetatable({}, { __index = function(self, list) local kinds = parse(list); self[list] = kinds; return kinds end })

    function strict.CheckArguments(name, entry, ...)
        local kinds, count = parsed[entry.args], select("#", ...)
        for i = 1, math.max(count, #kinds) do
            local kind, value = kinds[i] or kinds[#kinds], (select(i, ...))
            if value == strict.SECRET and not entry.takesSecrets then fail("%s got a hidden value", name) end
            if not kinds[i] and not (kind and kind.many) then
                if value ~= nil then fail("%s takes only %d arguments", name, #kinds) end
            elseif value == nil then
                if not kind.optional and kind.type ~= "any" then fail("%s needs argument %d (%s)", name, i, kind.type) end
            elseif not fits(value, kind) then
                fail("%s argument %d must be a %s, not a %s", name, i, kind.type, type(value))
            end
        end
    end

    -- The addon gets only the fields the game documents, and reading any other is an error.
    local function only(name, value, fields)
        if type(value) ~= "table" or value == strict.SECRET then return value end
        local copy = {}
        for field in fields:gmatch("%S+") do copy[field] = value[field] end
        return setmetatable(copy, { __index = function(_, field)
            if not (" " .. fields .. " "):find(" " .. tostring(field) .. " ", 1, true) then fail("%s has no field %s", name, tostring(field)) end
        end })
    end

    -- Also checks the simulation itself, so that it cannot answer in a way the game never would.
    local function checkResults(name, entry, ...)
        local kinds, first = parsed[entry.returns], ...
        if first == nil and kinds[1] and kinds[1].type ~= "any" and not kinds[1].optional and not entry.mayReturnNothing then fail("simulated %s returned nothing", name) end
        for i, kind in ipairs(kinds) do
            local value = select(i, ...)
            if value ~= nil and value ~= strict.SECRET and not fits(value, kind) then
                fail("simulated %s returned a %s, not a %s", name, type(value), kind.type)
            end
        end
        if entry.fields then return only(name, first, entry.fields), select(2, ...) end
        if entry.item and type(first) == "table" then
            local list = {}
            for i, item in ipairs(first) do list[i] = only(name, item, entry.item) end
            return list, select(2, ...)
        end
        return ...
    end

    ---------------------------------------------------------------------------
    -- Widgets
    ---------------------------------------------------------------------------
    local BASE = { Frame = "Region", Button = "Frame", EditBox = "Frame", ScrollFrame = "Frame", GameTooltip = "Frame", Texture = "Region", FontString = "Region" }
    local BACKDROP = { SetBackdrop = true, SetBackdropColor = true, SetBackdropBorderColor = true }
    -- The documentation gives only the longest form of these, or does not know the game's own Lua code for them.
    local FREE_FORM = { SetPoint = true, SetAllPoints = true }

    function strict.WidgetMethod(widget, name, fn)
        if BACKDROP[name] then
            if widget.template ~= "BackdropTemplate" then fail("%s needs the BackdropTemplate", name) end
            return fn
        end
        local kind, entry = widget.kind, nil
        while kind and not entry do
            entry = assert(api.widgets[kind], "unknown widget " .. tostring(kind))[name]
            kind = BASE[kind]
        end
        if not entry then
            if widget.kind == "GameTooltip" and api.methods[name] then return fn end
            fail("a %s has no %s", widget.kind, name)
        end
        if FREE_FORM[name] then return fn end
        return function(self, ...)
            strict.CheckArguments(widget.kind .. ":" .. name, entry, ...)
            if name == "SetScript" and ... == "OnClick" and widget.kind ~= "Button" then fail("a %s has no OnClick", widget.kind) end
            return fn(self, ...)
        end
    end

    ---------------------------------------------------------------------------
    -- Globals
    ---------------------------------------------------------------------------
    -- The game runs Lua 5.1, so the addon must not see what newer versions added.
    local lua = { _G = false }
    for name in ("assert error getmetatable ipairs next pairs pcall rawget rawset select setmetatable tonumber tostring type"):gmatch("%S+") do lua[name] = _G[name] end
    lua.xpcall = function(fn, handler) return xpcall(fn, handler) end
    local function library(from, names)
        local copy = {}
        for name in names:gmatch("%S+") do copy[name] = assert(from[name], name) end
        return setmetatable(copy, { __index = function(_, name) fail("Lua 5.1 has no %s", tostring(name)) end })
    end
    lua.string = library(string, "byte char find format gmatch gsub len lower match rep reverse sub upper")
    lua.table = library(table, "concat insert remove sort")
    lua.math = library(math, "abs acos asin atan ceil cos exp floor fmod huge max min modf pi rad deg random sin sqrt tan")

    -- Lua 5.1 raises an error for nil, true and tables in %s. Newer versions print them.
    local format = string.format
    local function strictFormat(pattern, ...)
        local index = 0
        for directive in pattern:gsub("%%%%", ""):gmatch("%%[%-%+ #0]*%d*%.?%d*(%a)") do
            index = index + 1
            local value = (select(index, ...))
            if directive == "s" and type(value) ~= "string" and type(value) ~= "number" then
                fail("format: argument %d for %%s is a %s", index, type(value))
            end
        end
        return format(pattern, ...)
    end
    lua.string.format = strictFormat

    -- ("text"):format(...) goes to the shared string table. Only calls from the addon get the strict version.
    function string.format(...)
        local caller = debug.getinfo(2, "S")
        if caller and caller.source:find("PartyMap/%w+%.lua$") and not caller.source:find("/tests/") then return strictFormat(...) end
        return format(...)
    end

    local MAY_BE_MISSING = { Questie = true, QuestieLoader = true, PartyMapDB = true }
    local MAY_BE_SET = { PartyMapDB = true, SLASH_PARTYMAP1 = true }
    local namespaces = {}
    for name in pairs(api.functions) do
        local space, short = name:match("^(.-)%.(.*)$")
        if space then namespaces[space] = true else namespaces[name], short = true, nil end
    end

    function strict.IsKnownGlobal(name)
        return lua[name] ~= nil or name == "unpack" or api.globals[name] or namespaces[name] or MAY_BE_MISSING[name]
            or MAY_BE_SET[name] or tostring(name):find("^ERR_QUEST_PUSH_%u+") or false
    end

    -- Checks every documented function of a finished environment and then guards the environment itself.
    function strict.Seal(env)
        for name, entry in pairs(api.functions) do
            local space, short = name:match("^(.-)%.(.*)$")
            local owner = env
            if space then owner = rawget(env, space) end
            local fn = type(owner) == "table" and rawget(owner, short or name)
            if type(fn) == "function" then
                if name == "issecretvalue" then entry.takesSecrets = true end
                owner[short or name] = function(...)
                    strict.CheckArguments(name, entry, ...)
                    return checkResults(name, entry, fn(...))
                end
            end
        end
        setmetatable(env, {
            __index = function(_, name)
                if lua[name] then return lua[name] end
                if not strict.IsKnownGlobal(name) then fail("the game has no global %s", tostring(name)) end
            end,
            __newindex = function(_, name, value)
                if not MAY_BE_SET[name] then fail("a global was made: %s", tostring(name)) end
                rawset(env, name, value)
            end,
        })
    end

    function strict.CheckRegister(event)
        if not api.events[event] then fail("the game has no event %s", tostring(event)) end
    end

    -- A test must not send an event with contents the game would never send.
    function strict.CheckEvent(event, ...)
        local entry = api.events[event]
        if not entry then return end -- PartyMap does not listen to it
        for i, kind in ipairs(parsed[entry.args]) do
            local value = (select(i, ...))
            if value ~= nil and value ~= strict.SECRET and not fits(value, kind) then
                fail("simulated %s has a %s, not a %s", event, type(value), kind.type)
            end
        end
    end

    return strict
end
