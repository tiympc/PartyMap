-- Writes tests/game_api.lua: what the game itself says about the functions, widgets and events PartyMap uses.
-- The tests then reject any call the game would not accept.
--
--   texlua tools/game_api.lua <folder with the game's interface code>
--
-- The folder is what the game's console command "ExportInterfaceFiles code" makes, or a copy of it. Run this
-- again after a game update, or when PartyMap starts to use another function.
local root = arg[0]:match("^(.*)/tools/[^/]*$") or "."
local source = dofile(root .. "/tests/source.lua")
local folder = assert(arg[1], "which folder?"):gsub("/$", "")
local shell = "'" .. folder .. "'"

local function lines(command)
    local pipe, list = assert(io.popen(command)), {}
    for line in pipe:lines() do list[#list + 1] = line end
    pipe:close()
    return list
end

---------------------------------------------------------------------------
-- What PartyMap uses
---------------------------------------------------------------------------
local words, called, texts, globals = {}, {}, {}, {}
for _, file in ipairs(source.Files(root)) do
    local path = root .. "/PartyMap/" .. file
    local code, strings = source.Strip(source.Read(path))
    for word in code:gmatch("[%a_][%w_]*") do words[word] = true end
    for name in code:gmatch(":%s*([%a_][%w_]*)") do called[name] = true end
    for _, text in ipairs(strings) do texts[text] = true end
    local reads = assert(source.Globals(path), "a Lua compiler is needed")
    for name in pairs(reads) do globals[name] = true end
end

---------------------------------------------------------------------------
-- What the game's documentation says
---------------------------------------------------------------------------
local anything = setmetatable({}, { __index = function(self) return self end, __call = function(self) return self end,
    __add = function(self) return self end })
local docs = {}
for _, path in ipairs(lines("find " .. shell .. " -path '*APIDocumentationGenerated/*.lua' | sort")) do
    -- The documentation is data. It gets no access to files or anything else.
    local env = { APIDocumentation = { AddDocumentationTable = function(_, t) docs[#docs + 1] = t end },
        Enum = anything, Constants = anything, CreateFromMixins = function() return {} end }
    local chunk = load(source.Read(path), path, "t", env)
    if chunk then pcall(chunk) end
end
assert(#docs > 100, "no API documentation in that folder")

local BASIC = { number = "number", luaIndex = "number", bool = "boolean", cstring = "string", string = "string", stringView = "string",
    table = "table", WOWGUID = "string", FrameEvent = "string", ScriptRegion = "table", CScriptObject = "table", SimpleFrame = "table" }
local kinds, enums, fields = {}, {}, {}
for _, doc in ipairs(docs) do
    for _, entry in ipairs(doc.Tables or {}) do
        kinds[entry.Name] = entry.Type == "Enumeration" and "number" or entry.Type == "Structure" and "table" or nil
        if entry.Type == "Structure" then
            local names = {}
            for i, field in ipairs(entry.Fields or {}) do names[i] = field.Name end
            fields[entry.Name] = table.concat(names, " ")
        elseif entry.Type == "Enumeration" and words[entry.Name] then
            for _, field in ipairs(entry.Fields or {}) do
                if words[field.Name] then enums[entry.Name .. "." .. field.Name] = field.EnumValue end
            end
        end
    end
end
local function values(list)
    local result = {}
    for i, value in ipairs(list or {}) do
        local kind = BASIC[value.Type] or kinds[value.Type] or (tostring(value.Type):find("^UnitToken") and "string") or "any"
        if value.StrideIndex then kind = kind .. "*" end
        result[i] = kind .. ((value.Nilable or value.Default ~= nil) and "?" or "")
    end
    return table.concat(result, " ")
end
-- The fields of the first result, or of each item in it if it is a list.
local function describe(entry)
    local hidden
    for key in pairs(entry) do
        if key:find("^SecretWhen") or key:find("^SecretIn") or key == "SecretReturns" or key == "SecretPayloads" then hidden = true end
    end
    local first = entry.Returns and entry.Returns[1] or {}
    return { hidden = hidden, item = fields[first.InnerType], fields = fields[first.Type], args = values(entry.Arguments), returns = values(entry.Returns),
        restricted = (entry.IsProtectedFunction or entry.HasRestrictions) and true or nil, mayReturnNothing = entry.MayReturnNothing }
end

local functions, objects, events = {}, {}, {}
for _, doc in ipairs(docs) do
    if doc.Type == "ScriptObject" then
        objects[doc.Name] = objects[doc.Name] or {}
        for _, entry in ipairs(doc.Functions or {}) do objects[doc.Name][entry.Name] = describe(entry) end
    else
        for _, entry in ipairs(doc.Functions or {}) do
            local wanted = words[entry.Name] and (not doc.Namespace or doc.Namespace:find("^C_") and words[doc.Namespace])
            if wanted then functions[(doc.Namespace and doc.Namespace .. "." or "") .. entry.Name] = describe(entry) end
        end
    end
    for _, entry in ipairs(doc.Events or {}) do
        if texts[entry.LiteralName] then events[entry.LiteralName] = { args = values(entry.Payload), hidden = describe(entry).hidden } end
    end
end

-- Each kind of widget also has everything of the kind it is based on.
local REGION = { "SimpleFrameScriptObjectAPI", "SimpleObjectAPI", "SimpleScriptRegionAPI", "SimpleScriptRegionResizingAPI" }
local WIDGETS = {
    Region = REGION, Frame = { "SimpleFrameAPI" }, Button = { "SimpleButtonAPI" }, EditBox = { "SimpleEditBoxAPI" },
    ScrollFrame = { "SimpleScrollFrameAPI" }, GameTooltip = { "FrameAPITooltip" },
    Texture = { "SimpleRegionAPI", "SimpleTextureBaseAPI", "SimpleTextureAPI" }, FontString = { "SimpleRegionAPI", "SimpleFontStringAPI" },
}
local widgets, isWidget = {}, {}
for widget, own in pairs(WIDGETS) do
    widgets[widget] = {}
    for _, object in ipairs(own) do
        assert(objects[object], "not documented: " .. object)
        for name, entry in pairs(objects[object]) do
            if words[name] then widgets[widget][name], isWidget[name] = entry, true end
        end
    end
end

---------------------------------------------------------------------------
-- The rest has no documentation. It counts if the game's own code defines or uses it.
---------------------------------------------------------------------------
local LUA = {}
for name in ("_G assert error getmetatable ipairs math next pairs pcall rawget rawset select setmetatable string table tonumber tostring type unpack xpcall"):gmatch("%S+") do
    LUA[name] = true
end
local everything = {}
for _, path in ipairs(lines("find " .. shell .. " -name '*.lua' -not -path '*APIDocumentationGenerated*'")) do
    for word in source.Read(path):gmatch("[%a_][%w_]*") do everything[word] = true end
end
local used, methods, unknown = {}, {}, {}
for name in pairs(globals) do
    if not LUA[name] and not functions[name] then
        if everything[name] then used[name] = true else unknown[#unknown + 1] = name end
    end
end
for name in pairs(called) do
    if not isWidget[name] and everything[name] then methods[name] = true end
end
table.sort(unknown)

---------------------------------------------------------------------------
-- Output
---------------------------------------------------------------------------
local out = {}
local function sorted(t)
    local keys = {}
    for key in pairs(t) do keys[#keys + 1] = key end
    table.sort(keys)
    return ipairs(keys)
end
local function add(...) out[#out + 1] = string.format(...) end
local function entry(indent, name, e)
    add('%s["%s"] = { args = "%s"%s%s%s%s%s },', indent, name, e.args, e.returns and (', returns = "%s"'):format(e.returns) or "",
        e.restricted and ", restricted = true" or "", e.mayReturnNothing and ", mayReturnNothing = true" or "",
        e.item and (', item = "%s"'):format(e.item) or e.fields and (', fields = "%s"'):format(e.fields) or "",
        e.hidden and ", hidden = true" or "")
end
local version = io.open(folder .. "/version.txt")
add("-- Written by tools/game_api.lua from the game's own API documentation. Do not edit.")
add('-- "?" can be nil, "*" any number of them, "any" is not checked. "restricted" can be refused by the game.')
add('-- "hidden": the game sometimes hides the result from addons, for example during fights.')
add('-- "fields" are those of the table it returns, "item" those of each entry in the list it returns.')
add("return {")
add('version = "%s",', version and version:read("l") or "unknown")
add("functions = {") for _, name in sorted(functions) do entry("    ", name, functions[name]) end add("},")
add("widgets = {")
for _, widget in sorted(widgets) do
    add("    %s = {", widget)
    for _, name in sorted(widgets[widget]) do entry("        ", name, widgets[widget][name]) end
    add("    },")
end
add("},")
add("events = {") for _, name in sorted(events) do entry("    ", name, events[name]) end add("},")
add("enums = {") for _, name in sorted(enums) do add('    ["%s"] = %d,', name, enums[name]) end add("},")
add("-- Not documented, but the game's own code has them.")
add("globals = {") for _, name in sorted(used) do add("    %s = true,", name) end add("},")
add("methods = {") for _, name in sorted(methods) do add("    %s = true,", name) end add("},")
add("}")
local file = assert(io.open(root .. "/tests/game_api.lua", "w"))
file:write(table.concat(out, "\n"), "\n")
file:close()
print("wrote tests/game_api.lua")
print("not in the game: " .. table.concat(unknown, ", "))
