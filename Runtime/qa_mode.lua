local QA = {}
local SWITCH = "-Alfa705QA"

-- Check complete Windows command-line tokens, respecting quotes within argument values.
local function has_switch(command_line)
    local index, limit = 1, #command_line
    while index <= limit do
        while index <= limit and command_line:sub(index,index):match("%s") do index=index+1 end
        local parts, quoted = {}, false
        while index <= limit do
            local char=command_line:sub(index,index)
            if not quoted and char:match("%s") then break end
            if char == "\\" then
                local start=index
                repeat index=index+1 until command_line:sub(index,index) ~= "\\"
                local count=index-start
                if command_line:sub(index,index) == '"' then
                    parts[#parts+1]=string.rep("\\",math.floor(count/2))
                    if count%2==1 then parts[#parts+1]='"' else quoted=not quoted end
                    index=index+1
                else
                    parts[#parts+1]=string.rep("\\",count)
                end
            else
                if char == '"' then quoted=not quoted else parts[#parts+1]=char end
                index=index+1
            end
        end
        if not quoted and table.concat(parts)==SWITCH then return true end
    end
    return false
end

local ready, command_line_enabled
function QA.enabled()
    if type(os.getenv)=="function" and os.getenv("ALFA705_QA")=="1" then return true,"environment" end
    if not ready then
        local ok, value=pcall(function()
            if type(StaticFindObject)~="function" then return end
            local kismet=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
            if not kismet or not kismet:IsValid() then return end
            local result=kismet:GetCommandLine()
            if type(result)=="string" then return result end
            return result:ToString()
        end)
        if ok and type(value)=="string" then
            command_line_enabled=has_switch(value)
            ready=true
        end
    end
    if command_line_enabled then return true,"command-line" end
    return false
end
-- Optional workstation-local flag directory for isolated QA runs.
function QA.directory()
    if QA.enabled() then
        local ok,custom=pcall(require,"alfa_qa_private")
        if ok and type(custom)=="string" and custom~="" then return custom end
    end
    return "./ALFA705_QA/"
end
return QA
