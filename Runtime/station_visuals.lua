-- Live hull and bathymetry scene overlays. Every spawned actor is owned by the
-- currently bound hull; none has collision or casts a shadow.
local Visuals={}
local NativeScanner=require("native_scanner")
local function valid(obj)
    local ok,result=pcall(function() return obj and obj:IsValid() end)
    return ok and result==true
end
local function make_actor(hull,class,pos,rotation)
    local mathlib=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    local transform=hull:GetTransform()
    local actor=hull:GetWorld():SpawnActor(class,mathlib:TransformLocation(transform,pos),
        mathlib:TransformRotation(transform,rotation))
    assert(valid(actor),"hologram actor spawn")
    local ok,err=pcall(function()
        actor:SetActorEnableCollision(false)
        assert(valid(actor.RootComponent),"hologram root component")
        actor.RootComponent:SetMobility(2)
        assert(actor:K2_AttachToActor(hull,FName("None"),1,1,1,false),"hologram attach")
        actor:K2_SetActorRelativeLocation(pos,false,{},true)
        actor:K2_SetActorRelativeRotation(rotation,false,{},true)
        actor:SetActorHiddenInGame(true)
    end)
    if not ok then actor:K2_DestroyActor(); error(err) end
    return actor
end
local function text_actor(state,hull,pos,size,text,rotation)
    local actor=make_actor(hull,StaticFindObject("/Script/Engine.TextRenderActor"),
        pos,rotation or {Pitch=90,Yaw=90,Roll=0})
    state.actors[#state.actors+1]=actor
    local display=actor.TextRender
    display:SetMobility(2)
    display:SetWorldSize(size)
    display:SetHorizontalAlignment(1)
    display:SetVerticalAlignment(1)
    display:SetHiddenInSceneCapture(true)
    pcall(function() display:SetCastShadow(false) end)
    display:K2_SetText(text(""))
    return actor
end
local function set_text(state,actor,value,color)
    if not valid(actor) then return end
    local cached=state.display_cache[actor]
    if cached and cached.value==value and cached.color==color then return end
    state.display_cache[actor]={value=value,color=color}
    local display=actor.TextRender
    display:K2_SetText(state.text(value))
    display:SetTextRenderColor(color)
    actor:SetActorHiddenInGame(value=="")
end
local CYAN={R=115,G=240,B=255,A=255}
local AMBER={R=255,G=188,B=90,A=255}
local RED={R=255,G=110,B=90,A=255}

function Visuals.cleanup(fx)
    for _,actor in ipairs(fx.station_visuals and fx.station_visuals.actors or {}) do
        pcall(function() if valid(actor) then actor:K2_DestroyActor() end end)
    end
    fx.station_visuals=nil
end

local function mount_shell(state,hull)
    local components=hull:K2_GetComponentsByClass(StaticFindObject("/Script/Engine.StaticMeshComponent"))
    local count=type(components.GetArrayNum)=="function" and components:GetArrayNum() or #components
    local shell
    for i=1,count do
        local raw=components[i]
        local wrapped,comp=pcall(function() return raw:get() end)
        comp=wrapped and comp or raw
        if valid(comp) and valid(comp.StaticMesh)
            and comp.StaticMesh:GetFullName():lower():match("%.sm_alfa_outershellreceiver$") then
            shell=comp.StaticMesh
            break
        end
    end
    assert(valid(shell),"authored ALFA outer shell unavailable")
    local material=StaticFindObject("/Game/Art/Environment/Set/Alterra/Materials/MI_Alterra_Emissive_Fresnel_Blue_01.MI_Alterra_Emissive_Fresnel_Blue_01")
    assert(valid(material),"native Fresnel material unavailable")
    -- 1.6% scale of the actual 60m shell, centered above the diagnostics table.
    local scale=.015
    local actor=make_actor(hull,StaticFindObject("/Script/Engine.StaticMeshActor"),
        {X=742,Y=155-2895*scale,Z=137},{Pitch=0,Yaw=90,Roll=0})
    state.actors[#state.actors+1]=actor
    local comp=actor.StaticMeshComponent
    comp:SetMobility(2)
    assert(comp:SetStaticMesh(shell),"hologram shell binding failed")
    comp:SetCollisionEnabled(0)
    pcall(function() comp:SetCastShadow(false) end)
    comp:SetHiddenInSceneCapture(true)
    for i=0,comp:GetNumMaterials()-1 do comp:SetMaterial(i,material) end
    actor:SetActorScale3D({X=scale,Y=scale,Z=scale})
    state.shell=actor
end

local function terrain_element(state,hull,position)
    local mesh=StaticFindObject("/Engine/BasicShapes/Cube.Cube")
    local material=StaticFindObject("/Game/Art/Environment/Set/Alterra/Materials/MI_Alterra_Emissive_Fresnel_Blue_01.MI_Alterra_Emissive_Fresnel_Blue_01")
    assert(valid(mesh) and valid(material),"terrain assets unavailable")
    local actor=make_actor(hull,StaticFindObject("/Script/Engine.StaticMeshActor"),position,
        {Pitch=0,Yaw=0,Roll=0})
    state.actors[#state.actors+1]=actor
    local comp=actor.StaticMeshComponent
    comp:SetMobility(2)
    assert(comp:SetStaticMesh(mesh),"terrain mesh binding")
    comp:SetCollisionEnabled(0)
    comp:SetCastShadow(false)
    comp:SetHiddenInSceneCapture(true)
    comp:SetMaterial(0,material)
    return actor
end

function Visuals.bind(fx,hull,asset_names,text)
    Visuals.cleanup(fx)
    local state={actors={},text=text,hull=hull,diag={},terrain={},edges={},elapsed=0,display_cache={}}
    fx.station_visuals=state
    if asset_names.diag_holotable then
        local ok,err=pcall(mount_shell,state,hull)
        if not ok then print("[ALFA-HOLO] Hull projection unavailable: "..tostring(err)) end
        for i,x in ipairs({400,1200,2000,3200,4400,5350}) do
            local ok,actor=pcall(text_actor,state,hull,
                {X=718,Y=155+(x-2895)*.015,Z=159},3.5,text,{Pitch=0,Yaw=180,Roll=0})
            if ok then state.diag[i]=actor end
        end
    end
    if asset_names.native_scanner_table then
        for row=-2,2 do
            for column=-2,2 do
                local index=(row+2)*5+column+3
                local position={X=2000+row*34,Y=column*34,Z=-122}
                local ok,actor=pcall(terrain_element,state,hull,position)
                if ok then
                    state.terrain[index]=actor
                    actor:SetActorScale3D({X=.015,Y=.015,Z=.015})
                end
            end
        end
        for row=-2,2 do
            for column=-2,2 do
                local index=(row+2)*5+column+3
                for _,neighbor in ipairs({row<2 and index+5 or false,column<2 and index+1 or false}) do
                    if neighbor then
                        local ok,actor=pcall(terrain_element,state,hull,{X=2000,Y=0,Z=-122})
                        if ok then state.edges[#state.edges+1]={actor=actor,a=index,b=neighbor} end
                    end
                end
            end
        end
        -- Original scanner points and labels are owned by the native
        -- station. The additional layer contains measured terrain only.
        local ok,actor=pcall(text_actor,state,hull,{X=2000,Y=-87,Z=-112},3,text)
        if ok then state.legend=actor end
        local reverse,other=pcall(text_actor,state,hull,{X=2000,Y=87,Z=-112},3,text,{Pitch=90,Yaw=-90,Roll=0})
        if reverse then state.legend_reverse=other end
        local count=0
        for _ in pairs(state.terrain) do count=count+1 end
        print(string.format("[ALFA-HOLO] Terrain mesh nodes=%d edges=%d",count,#state.edges))
    end
end

local function service(fx,dt)
    local state=fx.station_visuals
    if not state then return end
    if not valid(state.hull) or not valid(fx.alfa.sub_actor) or state.hull:GetAddress()~=fx.alfa.sub_actor:GetAddress() then Visuals.cleanup(fx); return end
    state.elapsed=state.elapsed+dt
    if state.elapsed<.5 then return end
    state.elapsed=0
    local alfa=fx.alfa
    local power=alfa.pms:get_telemetry()
    local statuses=require("station_diagnostics").sections(alfa,power)
    if valid(state.shell) then state.shell:SetActorHiddenInGame(power.power_depleted==true) end
    for i,actor in pairs(state.diag) do
        local item=statuses[i]
        if item then
            local color=item.alarm and AMBER or CYAN
            if power.power_depleted then color=RED end
            set_text(state,actor,power.power_depleted and "" or item.text,color)
        end
    end
    local map=NativeScanner.map(fx)
    local cells=map and map.cells
    local origin=map and map.origin
    local version=map and map.version
    local powered=map and map.powered==true and not power.power_depleted or false
    local current=state.hull:K2_GetActorLocation()
    local fresh=origin and (current.X-origin.X)^2+(current.Y-origin.Y)^2+(current.Z-origin.Z)^2<=5000^2
    local show_map=powered and fresh==true
    if state.geometry_time~=version or state.geometry_powered~=show_map then
        state.geometry_time,state.geometry_powered=version,show_map
        local nodes={}
        for i,actor in pairs(state.terrain) do
            local cell=cells and cells[i]
            local shown=show_map and cell and cell.depth~=nil
            if shown then
                -- Shallow samples are high, deep samples low, over the table's
                -- real surface. No synthetic values fill missing collision points.
                local height=3+18*(1-math.min(cell.depth,500)/500)
                local position={X=2000+cell.row*34,Y=cell.column*34,Z=-125+height}
                nodes[i]=position
                actor:K2_SetActorRelativeLocation(position,false,{},true)
                actor:SetActorScale3D({X=.015,Y=.015,Z=.015})
            end
            actor:SetActorHiddenInGame(not shown)
        end
        local atan2=math.atan2 or math.atan
        for _,edge in ipairs(state.edges) do
            local a,b=nodes[edge.a],nodes[edge.b]
            if a and b then
                local dx,dy,dz=b.X-a.X,b.Y-a.Y,b.Z-a.Z
                local horizontal=math.sqrt(dx*dx+dy*dy)
                local length=math.sqrt(horizontal^2+dz^2)
                edge.actor:K2_SetActorRelativeLocation({X=(a.X+b.X)*.5,Y=(a.Y+b.Y)*.5,Z=(a.Z+b.Z)*.5},false,{},true)
                edge.actor:K2_SetActorRelativeRotation({Pitch=math.deg(atan2(dz,horizontal)),
                    Yaw=math.deg(atan2(dy,dx)),Roll=0},false,{},true)
                edge.actor:SetActorScale3D({X=length*.01,Y=.008,Z=.008})
            end
            edge.actor:SetActorHiddenInGame(not (a and b))
        end
    end
    local label=""
    if powered then
        label=show_map and "TERRAIN 400M" or "MAPPING TERRAIN..."
    end
    if valid(state.legend) then set_text(state,state.legend,label,CYAN) end
    if valid(state.legend_reverse) then set_text(state,state.legend_reverse,label,CYAN) end
end

function Visuals.tick(fx,dt)
    local ok,reason=pcall(service,fx,dt)
    if not ok then
        print("[ALFA-HOLO] Live update suspended: "..tostring(reason))
        Visuals.cleanup(fx)
    end
end

return Visuals













