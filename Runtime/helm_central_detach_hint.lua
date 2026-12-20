-- Scope the central native Detach hint to the current ALFA helm owner.
local CentralHint={}
local GameplayInput=require("gameplay_input")
local HIDDEN=2 -- ESlateVisibility::Hidden (keeps its layout slot).
local DETACH="InputAction /Game/Gameplay/Input/IA_Detach.IA_Detach"
local leases={}
local last_world, last_controller, replaced_seat

local function id(obj)
    local ok,pointer=pcall(function()
        if obj and obj:IsValid() then return obj:GetAddress() end
    end)
    if ok and type(pointer)=="number" and pointer~=0 then return pointer end
end

local function class(obj)
    if id(obj) then return obj:GetFullName():match("^([^ ]+) ") end
end

local function owned(widget,world,pc,pawn)
    return id(widget) and id(widget:GetWorld())==id(world)
        and id(widget:GetOwningPlayer())==id(pc) and id(widget:GetOwningPlayerPawn())==id(pawn)
end

local function anchor(world,pc,pawn)
    local hud=pc.MyHUD
    if not id(hud) or id(hud:GetWorld())~=id(world) or id(hud:GetOwningPlayerController())~=id(pc) then return end
    local statics=StaticFindObject("/Script/Subnautica2.Default__SN2Statics")
    local manager=statics:GetWindowManager(pc)
    if not id(manager) then return end
    local screen=manager:GetActiveWidget(1)
    if class(screen)~="WBP_HUDScreen_C" or not owned(screen,world,pc,pawn) then return end
    local hover=screen.WBP_HoverTargetInfo
    if class(hover)~="WBP_HoverTargetInfo_C" or not owned(hover,world,pc,pawn) then return end
    local tree=hover:GetOuter()
    if class(tree)~="WidgetTree" or id(tree:GetOuter())~=id(screen) then return end
    return hover,id(screen)
end

local function count(value,maximum)
    return type(value)=="number" and value>=0 and value<=maximum and value%1==0
end

local TOOL_CLASS="/Script/Subnautica2.SN2BuilderTool"
local TOOL_ACTIONS={
    {"builder_generic","InputAction /Game/Gameplay/Input/IA_ActivateToolGenericBool.IA_ActivateToolGenericBool"},
    {"builder_secondary","InputAction /Game/Gameplay/Input/IA_ActivateToolSecondary.IA_ActivateToolSecondary"},
}

local function read(fn)
    local ok,value=pcall(fn)
    if ok then return value end
end

local function unwrap(obj)
    if id(obj) then return obj end
    local value=read(function() return obj:get() end)
    if id(value) then return value end
end

local function array_count(array)
    local length=read(function() return array:GetArrayNum() end)
    if length~=nil then return length end
    return read(function() return #array end)
end

local function matches_action(row,expected,require_unmapped)
    local glyphs=row.Glyphs
    if array_count(glyphs)~=1 then return false end
    local glyph=unwrap(glyphs[1])
    if class(glyph)~="SN2InputGlyph" then return false end
    local action=glyph.EnhancedInputAction
    if not id(action) or action:GetFullName()~=expected then return false end
    if not require_unmapped then return true end
    if glyph:IsVisible()~=false then return false end
    local fallbacks=row.GlyphFallbacks
    local size=array_count(fallbacks)
    if not count(size,8) then return false end
    for i=1,size do
        local fallback=unwrap(fallbacks[i])
        if not fallback or fallback:IsVisible()~=false then return false end
    end
    return true
end

local function find_row(panel,expected_class,match,old_id)
    local n=panel:GetChildrenCount()
    if not count(n,16) then return nil,false end
    local chosen
    for i=0,n-1 do
        local row=panel:GetChildAt(i)
        if class(row)==expected_class then
            if old_id then
                if id(row)==old_id then return row end
            elseif match(row) then
                if chosen then return nil,true end
                chosen=row
            end
        end
    end
    return chosen,true
end

local function restore(key,panel,expected_class)
    local lease=leases[key]
    local row,complete=find_row(panel,expected_class,nil,lease.row)
    if not row then
        if complete then leases[key]=nil end
        return complete
    end
    if row:GetVisibility()==HIDDEN then
        row:SetVisibility(lease.visibility)
        if row:GetVisibility()~=lease.visibility then return false end
    end
    leases[key]=nil
    return true
end

local function update(key,panel,expected_class,expected_action,allow,require_unmapped,screen,hover,pawn,seat)
    local panel_id=id(panel)
    if not panel_id then return end
    local lease=leases[key]
    if lease and (screen~=lease.screen or hover~=lease.hover or panel_id~=lease.panel) then
        leases[key],lease=nil,nil
    end
    local row=allow and find_row(panel,expected_class,function(candidate)
        return matches_action(candidate,expected_action,require_unmapped)
    end)
    if lease and (not row or id(row)~=lease.row or pawn~=lease.pawn or seat~=lease.seat) then
        if not restore(key,panel,expected_class) then return end
    end
    if not row then return end
    local visibility=row:GetVisibility()
    if visibility~=0 and visibility~=3 and visibility~=4 then return end
    leases[key]={screen=screen,hover=hover,panel=panel_id,row=id(row),pawn=pawn,seat=seat,visibility=visibility}
    row:SetVisibility(HIDDEN)
    if row:GetVisibility()~=HIDDEN then leases[key]=nil end
end

local function owns_builder(pawn,world_id)
    local animation=pawn.BPC_CharacterAnimationComponent
    local tool=unwrap(animation.CurrentTool)
    local builder_class=StaticFindObject(TOOL_CLASS)
    return id(tool) and id(builder_class) and tool:IsA(builder_class)==true
        and id(tool:GetWorld())==world_id and id(tool:GetOwner())==id(pawn)
        and animation.bIsEquipped==true and animation.bIsHolstering==false and animation.bGAHolstering==false
end


-- Native Builder projection. Store identities only, never native object references.
-- The projector is pooled by WorldSettings, so OwnerNoSee cannot scope it to a pawn.
local projection,wait_for_probe=nil,0
local PROJECTOR="NiagaraSystem /Game/VFX/Tools/NS_Tools_HologramProjector.NS_Tools_HologramProjector"
local function screens(tool)
    local prim=StaticFindObject("/Script/Engine.PrimitiveComponent")
    if not id(prim) then return end
    local all=tool:K2_GetComponentsByClass(prim)
    local n=array_count(all)
    if not count(n,32) then return end
    local parts={}
    for i=1,n do
        local x=unwrap(all[i])
        if not x or id(x:GetOwner())~=id(tool) then return end
        local leaf=x:GetFullName():match("%.([^%.]+)$")
        local k=leaf=="HologramScreenBackground" and 1 or leaf=="HologramScreenForeground" and 2
            or leaf=="EquippedMesh" and 4
        if k then
            if parts[k] or class(x)~=(k==4 and "SkeletalMeshComponent" or "WidgetComponent") then return end
            parts[k]=x
        end
    end
    if not (parts[1] and parts[2] and parts[4]) then return end
    for i=1,2 do if id(parts[i]:GetAttachParent())~=id(parts[4]) then return end end
    return parts
end

local function projector(tool,mesh,w,p)
    local cues=FindAllOf("GC_BuilderOnline_C")
    if type(cues)~="table" or #cues>64 then return end
    local found
    for _,raw in ipairs(cues) do
        local cue=unwrap(raw)
        if cue and id(cue:GetWorld())==w and id(unwrap(cue.EnergyTool))==id(tool) then
            if found or class(cue)~="GC_BuilderOnline_C" or id(unwrap(cue.Target))~=id(tool)
                or id(unwrap(cue.ParametersInstigator))~=p then return end
            found=cue
        end
    end
    if not found or array_count(found.Particles)~=1 then return end
    local fx=unwrap(found.Particles[1])
    if class(fx)~="NiagaraComponent" or id(fx:GetAttachParent())~=id(mesh)
        or class(fx:GetOwner())~="WorldSettings" or id(fx:GetOwner():GetWorld())~=w
        or fx.Asset:GetFullName()~=PROJECTOR then return end
    return fx,id(found)
end

local function set_hidden(x,flag)
    -- Keep native visibility, activation, light, energy state and child components intact.
    local ok=pcall(function() x:SetHiddenInGame(flag,false) end)
    return ok and read(function() return x.bHiddenInGame end)==flag
end

local function restore_parts(old,parts,cue)
    if not parts or id(parts[4])~=old.mesh then return end
    local done=true
    for i=1,3 do
        local x=parts[i]
        if old[i] then
            if id(x)~=old[i] or (i==3 and cue~=old.cue) then
                done=false
            else
                local state=read(function() return x.bHiddenInGame end)
                if state==false or (state==true and set_hidden(x,false)) then
                    old[i]=nil
                else
                    done=false
                end
            end
        end
    end
    return done
end

local function release_projection(old,tool)
    if id(tool)~=old.tool then
        tool=nil
        -- A slot switch can leave the old actor equipped in inventory.
        for _,raw in ipairs(FindAllOf("BP_Builder_C") or {}) do
            local x=unwrap(raw)
            if id(x)==old.tool then tool=x break end
        end
    end
    if not tool or id(tool:GetWorld())~=old.w or id(tool:GetOwner())~=old.p
        or tool:GetFullName()~=old.name then return end
    local parts=screens(tool)
    if not parts then return end
    local ok,fx,cue=pcall(projector,tool,parts[4],old.w,old.p)
    if ok then parts[3]=fx end
    local done=restore_parts(old,parts,cue)
    if not done then
        print("[ALFA-PROJECTION] Partial restore: component unavailable, replaced or write unconfirmed")
    else
        print("[ALFA-PROJECTION] Restored tool="..old.tool)
        return true
    end
end

local function projection_tick(pawn,w,c,seat,allowed)
    local p=id(pawn)
    local tool=read(function() return unwrap(pawn.BPC_CharacterAnimationComponent.CurrentTool) end)
    local tid=id(tool)
    local active=allowed and tid and class(tool)=="BP_Builder_C" and read(function() return owns_builder(pawn,w) end)
    if projection then
        local old=projection
        if not old.retry and active and tid==old.tool and old.p==p and old.w==w and old.c==c and old.seat==seat then return end
        projection=nil
        if old.w==w and old.p==p and old.c==c then
            if old.pause and old.pause>0 then
                old.pause=old.pause-1
                projection=old
                return
            end
            local ok,done=pcall(release_projection,old,tool)
            if not ok or not done then
                old.retry=(old.retry or 0)+1
                if old.retry<=3 then
                    projection,old.pause=old,5
                else
                    print("[ALFA-PROJECTION] Retired unresolved component identities")
                end
                return
            end
        end
    end
    if not active then wait_for_probe=0 return end
    if wait_for_probe>0 then wait_for_probe=wait_for_probe-1 return end
    -- At most once per 40 ticks if an equipped tool is still initialising.
    wait_for_probe=39
    local parts=screens(tool)
    if not parts then return end
    local fx,cue=projector(tool,parts[4],w,p)
    if not fx or fx:IsActive()~=true then return end
    parts[3]=fx
    local old={w=w,c=c,p=p,seat=seat,tool=tid,name=tool:GetFullName(),mesh=id(parts[4]),cue=cue}
    for i=1,3 do
        local x=parts[i]
        if x:IsVisible()~=true or x.bHiddenInGame~=false or x.bOwnerNoSee~=false then return end
        old[i]=id(x)
    end
    for i=1,3 do
        if not set_hidden(parts[i],true) then
            for j=i+1,3 do old[j]=nil end
            if not restore_parts(old,parts,cue) then projection,old.retry=old,1 end
            print("[ALFA-PROJECTION] Hide failed. Rollback attempted.")
            return
        end
    end
    projection,wait_for_probe=old,0
    print("[ALFA-PROJECTION] Hidden tool="..tid.." bg="..old[1].." fg="..old[2].." fx="..old[3])
end

local function service(alfa,world,pc,allow)
    local world_id=id(world)
    if not world_id then return end
    if world_id~=last_world then
        leases,last_controller,replaced_seat={},nil,nil
        projection,wait_for_probe=nil,0
        last_world=world_id
    end
    local pilot=alfa.pilot
    local seat=pilot.seat
    if not (pilot.active and seat) and next(leases)==nil and not projection then
        replaced_seat=nil
        return
    end
    local pc_id=id(pc)
    if not pc_id or not pc:IsLocalPlayerController() or id(pc:GetWorld())~=world_id then return end
    if last_controller and pc_id~=last_controller then
        -- Remember only the Lua seat identity. Never restore or query a retired controller.
        projection,wait_for_probe=nil,0
        leases,replaced_seat={},seat and tostring(seat)
    end
    last_controller=pc_id
    if replaced_seat and seat and tostring(seat)==replaced_seat then return end
    replaced_seat=nil
    local should_hide=allow and pilot.active and not pilot.exiting and seat and seat.committed
        and not seat.leaving and pilot:ready_for_helm() and pilot:owns_pilot_pair() and pilot:has_seat_attachment()
    if not should_hide and next(leases)==nil and not projection then return end
    local pawn=pc.Pawn
    local pawn_id=id(pawn)
    if not pawn_id or id(pawn:GetWorld())~=world_id then return end
    should_hide=should_hide and id(pilot.controller)==pc_id and id(pilot.pawn)==pawn_id and id(seat.pawn)==pawn_id
        and id(alfa.sub_actor)~=nil and id(alfa.sub_actor:GetWorld())==world_id
        and GameplayInput.helm_ui_clear(pc,world)
    pcall(projection_tick,pawn,world_id,pc_id,tostring(seat),should_hide)
    local hover,screen=anchor(world,pc,pawn)
    if not hover then return end
    local hover_id,seat_id=id(hover),tostring(seat)
    local primary=read(function() return hover.Primary end)
    pcall(update,"detach",primary,"WBP_PrimaryHint_C",DETACH,should_hide,false,screen,hover_id,pawn_id,seat_id)
    local toolbar=read(function() return hover.ToolbarTexts end)
    local have_builder=should_hide and read(function() return owns_builder(pawn,world_id) end)
    for _,lane in ipairs(TOOL_ACTIONS) do
        pcall(update,lane[1],toolbar,"WBP_ToolbarHint_C",lane[2],have_builder,true,screen,hover_id,pawn_id,seat_id)
    end
end

function CentralHint.tick(alfa,world,pc,allow)
    pcall(service,alfa,world,pc,allow)
end

return CentralHint


