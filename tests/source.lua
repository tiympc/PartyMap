-- Reads the addon's source code for the tests and for tools/game_api.lua.
local source = {}

-- The files in the order the game loads them.
function source.Files(root)
    local files = {}
    for line in io.lines(root .. "/PartyMap/PartyMap.toc") do
        local file = line:match("^([%w_]+%.lua)%s*$")
        if file then files[#files + 1] = file end
    end
    return files
end

function source.Read(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("*a")
    file:close()
    return text
end

-- Returns the code with every comment and string emptied, and the strings themselves.
function source.Strip(text)
    local out, strings, at = {}, {}, 1
    while at <= #text do
        local rest = text:sub(at, at + 1)
        local char = rest:sub(1, 1)
        local long = text:match("^%-%-%[(=*)%[", at) or text:match("^%[(=*)%[", at)
        if long then
            local _, stop = text:find("]" .. long .. "]", at, true)
            at = (stop or #text) + 1
        elseif rest == "--" then
            at = text:find("\n", at, true) or #text + 1
        elseif char == '"' or char == "'" then
            local stop = at + 1
            while text:sub(stop, stop) ~= char do
                assert(stop <= #text, "unfinished string")
                stop = stop + (text:sub(stop, stop) == "\\" and 2 or 1)
            end
            strings[#strings + 1] = text:sub(at + 1, stop - 1)
            out[#out + 1] = '""'
            at = stop + 1
        else
            out[#out + 1] = char
            at = at + 1
        end
    end
    return table.concat(out), strings
end

-- The global names a file reads and writes, from the compiler's own listing. Nil without a Lua compiler.
function source.Globals(path)
    for _, compiler in ipairs({ "texluac", "luac" }) do
        local pipe = io.popen(compiler .. " -l -l -p '" .. path .. "' 2>/dev/null")
        local listing = pipe and pipe:read("*a") or ""
        if pipe then pipe:close() end
        if listing:find("_ENV", 1, true) then
            local reads, writes = {}, {}
            for line in listing:gmatch("[^\n]+") do
                local name = line:match('GETTABUP.-_ENV "([%w_]+)"')
                if name then reads[name] = true end
                name = line:match('SETTABUP.-_ENV "([%w_]+)"')
                if name then writes[name] = true end
            end
            return reads, writes
        end
    end
end

return source
