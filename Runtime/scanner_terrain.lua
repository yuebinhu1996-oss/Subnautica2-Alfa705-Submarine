-- Coarse sampled bathymetry. The map reports only loaded WorldStatic collision,
-- not an inferred seabed; missing or unreadable traces stay unreported.
local Terrain={}
local function valid(obj)
    local ok,result=pcall(function() return obj and obj:IsValid() end)
    return ok and result==true
end
local function read_trace(system,world,hull,x,y,top,bottom)
    local zero={R=0,G=0,B=0,A=0}
    local ok,hit=pcall(function()
        return system:LineTraceSingleForObjects(world,{X=x,Y=y,Z=top},{X=x,Y=y,Z=bottom},
            {0},false,{hull},0,{},true,zero,zero,0)
    end)
    if ok and type(hit)=="boolean" then return hit end
end
-- Binary refinement of the nearest vertical collision using the same verified
-- stock trace signature as the active sonar. At most 7 casts per sample.
function Terrain.sample(hull,origin,row,transform)
    local world=hull:GetWorld()
    local system=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local mathlib=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    if not valid(system) or not valid(mathlib) or not valid(world) then return end
    local cells={}
    transform=transform or hull:GetTransform()
    local top=origin.Z-500
    local bottom=top-50000
    for column=-2,2 do
        local local_point={X=row*10000,Y=column*10000,Z=0}
        local point=mathlib:TransformLocation(transform,local_point)
        local hit=read_trace(system,world,hull,point.X,point.Y,top,bottom)
        local depth
        if hit==true then
            local upper,lower=top,bottom
            for step=1,6 do
                local middle=(upper+lower)*.5
                local result=read_trace(system,world,hull,point.X,point.Y,top,middle)
                if result==nil then hit=nil; break end
                if result then lower=middle else upper=middle end
            end
            if hit==true then depth=(origin.Z-(upper+lower)*.5)/100 end
        end
        cells[#cells+1]={row=row,column=column,depth=depth,known=hit~=nil,hit=hit==true}
    end
    return cells
end

return Terrain


