local QA = require("qa_mode")
local Trace = {}
local function checkpoint(kind, step, ...)
    if not QA.enabled() then return end
    local fields = {"[ALFA-705][PREF]", kind, step}
    for i = 1, select("#", ...) do fields[#fields+1] = tostring(select(i, ...)) end
    print(table.concat(fields, " ") .. "\n")
end
function Trace.root(kind)
    local ok, path = pcall(function()
        local cdo = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        if not cdo or not cdo:IsValid() then return end
        local value = cdo:GetProjectSavedDirectory()
        if type(value) == "string" then return value end
        return value:ToString()
    end)
    if not ok then checkpoint(kind, "native-exception", path); return end
    if type(path) ~= "string" or path == "" or #path > 1024 or path:find("%z") then
        checkpoint(kind, "native-invalid", type(path))
        return
    end
    path = path:gsub("\\", "/"):gsub("/+$", "")
    if QA.enabled() then
        checkpoint(kind, "native-root", path, "absolute", not not path:match("^%a:/"),
            "non-ascii", not not path:find("[\128-\255]"))
    end
    if path:lower() ~= "saved" and not path:lower():match("/saved$") then
        checkpoint(kind, "native-root-rejected")
        return
    end
    return path .. "/ALFA705Hull" .. kind .. "."
end

function Trace.open(kind, path, mode)
    local file, message, errno = io.open(path, mode)
    if QA.enabled() then
        checkpoint(kind, "io-open", mode, file ~= nil, errno, message)
    elseif not file and (mode == "wb" or errno ~= 2) then
        print("[ALFA-705][PREF] " .. kind .. " preference " .. (mode == "wb" and "write" or "read")
            .. " failed (errno " .. tostring(errno) .. ")\n")
    end
    return file, message, errno
end
return Trace