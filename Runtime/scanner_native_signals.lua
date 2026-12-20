-- Native scanner signal components form the resource map when they are loaded
-- in the active world. Their authoritative gameplay tags are the filter keys.
-- Never use arbitrary actor-name matching to invent a resource classification.
local Signals={}
local function read(fn)
    local ok,value=pcall(fn)
    if ok then return value end
end
local function address(object)
    return read(function()
        if object and object:IsValid() then return object:GetAddress() end
    end)
end
local function unpack(raw)
    return read(function() return raw:get() end) or raw
end
local function tag_name(raw)
    local tag=unpack(raw)
    return read(function() return tag.TagName:ToString() end)
end
local function list(raw)
    if type(raw)=="table" then return raw end
    local result={}
    local count=read(function() return raw:GetArrayNum() end)
    if type(count)~="number" then return end
    for i=1,count do result[i]=raw[i] end
    return result
end
function Signals.sample(hull,world,range_m,transform)
    local components=read(function() return FindAllOf("SN2BaseScannerStationSignalComponent") end)
    local population=read(function() return FindAllOf("UWEWorldPopResourceBaseActor") end)
    if type(components)~="table" and type(population)~="table" then return nil,"NO DATA" end
    local wid=address(world)
    if not wid then return nil,"NO DATA" end
    local mathlib=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    transform=transform or hull:GetTransform()
    local result,seen={},{}
    local partial=type(components)~="table" or type(population)~="table"
    for _,raw in pairs(type(components)=="table" and components or {}) do
        local component=unpack(raw)
        local owner=read(function() return component:GetOwner() end)
        local owner_id=address(owner)
        local owner_world=address(read(function() return owner:GetWorld() end))
        if owner_id and owner_world==wid then
            local location=read(function() return mathlib:InverseTransformLocation(transform,owner:K2_GetActorLocation()) end)
            local tags=list(read(function() return component.ExplicitTags end))
            if location and tags then
                local distance=math.sqrt(location.X^2+location.Y^2+location.Z^2)/100
                if distance<=range_m then
                    for _,entry in pairs(tags) do
                        local name=tag_name(entry)
                        if type(name)=="string" and name~="" and name~="None" then
                            local key=tostring(owner_id)..name
                            if not seen[key] then
                                seen[key]=true
                                result[#result+1]={tag=name,x=location.X,y=location.Y,z=location.Z,dist_m=distance}
                            end
                        else partial=true end
                    end
                end
            else partial=true end
        elseif owner_id and not owner_world then partial=true end
    end
    -- Real, currently spawned resource actors also participate. The native
    -- bHasBeenGathered state prevents showing a harvested resource as available.
    for _,raw in pairs(type(population)=="table" and population or {}) do
        local owner=unpack(raw)
        local owner_id=address(owner)
        local owner_world=address(read(function() return owner:GetWorld() end))
        if owner_id and owner_world==wid then
            local gathered=read(function() return owner.bHasBeenGathered end)
            if gathered==false or gathered==0 then
                local location=read(function() return mathlib:InverseTransformLocation(transform,owner:K2_GetActorLocation()) end)
                local class=read(function() return owner:GetClass():GetFullName() end)
                if location and type(class)=="string" then
                    local name=class:match("%.([%w_]+)$")
                    local distance=math.sqrt(location.X^2+location.Y^2+location.Z^2)/100
                    if name and distance<=range_m then
                        local tag="RESOURCE."..name:gsub("^BP_",""):gsub("_C$","")
                        local key=tostring(owner_id)..tag
                        if not seen[key] then
                            seen[key]=true
                            result[#result+1]={tag=tag,x=location.X,y=location.Y,z=location.Z,dist_m=distance}
                        end
                    end
                else partial=true end
            elseif gathered~=true and gathered~=1 then
                partial=true
            end
        elseif owner_id and not owner_world then partial=true end
    end
    table.sort(result,function(a,b)
        if a.dist_m==b.dist_m then return a.tag<b.tag end
        return a.dist_m<b.dist_m
    end)
    return result,partial and "PARTIAL" or "LOADED"
end
return Signals



