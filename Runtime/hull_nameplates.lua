-- Local presentation names for the two existing exterior sail plates.
local Plates = {}
local MaterialBinder = require("material_binder")
local NAMES = {"ALFA-705", "TIDELINE", "SEAGLASS"}
-- R497 sail skin reaches 119.66 cm within the plaque footprint.
local EXTERIOR_BASE_Y = 121
local PRINT_SLOT = "m_alfa_p1_beadblastedtypography"

local function read(fn)
    local ok,value=pcall(fn)
    if ok then return value end
end

local function id(o)
    return read(function() if o and o:IsValid() then return o:GetFullName() end end)
end

local function resolve(o)
    if id(o) then return o end
    local native=read(function() return o:get() end) or read(function() return o:Get() end)
    if id(native) then return native end
end

local function length(array)
    return read(function() return array:GetArrayNum() end) or read(function() return #array end) or 0
end

-- The two mod-owned records alternate. A torn write leaves the last valid record intact.
local PREF_HEADER = "ALFA705-NAME-1"
local MAX_REVISION = 999999999

local function preference_root()
    local directory = read(function()
        local system = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
        if not id(system) then return end
        local native = system:GetProjectSavedDirectory()
        return type(native) == "string" and native or native:ToString()
    end)
    if type(directory) ~= "string" or directory == "" or #directory > 1024
        or directory:find("%z") then return end
    local root = directory:gsub("\\", "/"):gsub("/+$", "")
    if not (root:lower() == "saved" or root:lower():match("/saved$")) then return end
    return root .. "/ALFA705HullName."
end

local function read_record(root, slot)
    local file, _, errno = io.open(root .. slot .. ".pref", "rb")
    if not file then return nil, errno == 2 end
    local data = file:read(128)
    local closed = file:close()
    if not closed then return nil, false end
    if not data then return nil, true end
    local revision, label, suffix = data:match(
        "^ALFA705%-NAME%-1\n([1-9][0-9]*)\n([A-Z0-9-]+)\n([A-Z0-9:-]+)\n$")
    if not revision or #revision > 9 or suffix ~= revision .. ":" .. label then return nil, true end
    for index, name in ipairs(NAMES) do
        if label == name then
            return {revision=tonumber(revision), selected=index, slot=slot}, true
        end
    end
    return nil, true
end

local function current_record(root)
    local a, a_read = read_record(root, 1)
    local b, b_read = read_record(root, 2)
    if b and (not a or b.revision > a.revision) then return b, a_read and b_read end
    return a, a_read and b_read
end

local function restore_preference()
    local root = preference_root()
    local record = root and read(function() return current_record(root) end)
    return record and record.selected or 1
end

local function save_preference(selected)
    local root = preference_root()
    if not root then return false end
    return read(function()
        local previous, readable = current_record(root)
        if not readable then return false end
        local revision = previous and previous.revision + 1 or 1
        if revision > MAX_REVISION then return false end
        local slot = previous and 3 - previous.slot or 1
        local file = io.open(root .. slot .. ".pref", "wb")
        if not file then return false end
        local label = NAMES[selected]
        local bytes = string.format("%s\n%d\n%s\n%d:%s\n", PREF_HEADER, revision, label, revision, label)
        local written = file:write(bytes)
        local closed = file:close()
        if not written or not closed then return false end
        local actual = read_record(root, slot)
        return actual and actual.revision == revision and actual.selected == selected
    end) == true
end

local function fname(o)
    if type(o)=="string" then return o end
    return read(function() return o:ToString() end)
        or read(function() return o:get():ToString() end)
        or read(function() return o:Get():ToString() end)
        or ""
end

local function xyz(value) return {X=value.X,Y=value.Y,Z=value.Z} end

local function bounds_local(mesh,maths,hull_transform)
    local lower,upper={},{}
    mesh:GetLocalBounds(lower,upper)
    assert(lower.X and lower.Y and lower.Z and upper.X and upper.Y and upper.Z,"nameplate local bounds unavailable")
    local transform=mesh:K2_GetComponentToWorld()
    local mins={X=math.huge,Y=math.huge,Z=math.huge}
    local maxs={X=-math.huge,Y=-math.huge,Z=-math.huge}
    for _,x in ipairs({lower.X,upper.X}) do
        for _,y in ipairs({lower.Y,upper.Y}) do
            for _,z in ipairs({lower.Z,upper.Z}) do
                local world=maths:TransformLocation(transform,{X=x,Y=y,Z=z})
                local p=maths:InverseTransformLocation(hull_transform,xyz(world))
                for _,axis in ipairs({"X","Y","Z"}) do
                    mins[axis]=math.min(mins[axis],p[axis])
                    maxs[axis]=math.max(maxs[axis],p[axis])
                end
            end
        end
    end
    return mins,maxs
end

local function find_faces(hull,maths,transform)
    local class=StaticFindObject("/Script/Engine.StaticMeshComponent")
    assert(id(class),"static mesh component class unavailable")
    local meshes=hull:K2_GetComponentsByClass(class)
    local sides={}
    for i=1,length(meshes) do
        local mesh=resolve(meshes[i])
        local asset=mesh and id(read(function() return mesh.StaticMesh end))
        if asset and asset:lower():match("%.sm_alfa_hull_nameplate$") then
            local slots=mesh:GetMaterialSlotNames()
            local printed
            for index=1,length(slots) do
                if fname(slots[index]):lower()==PRINT_SLOT then
                    assert(printed==nil,"nameplate print slot is ambiguous")
                    printed=index-1
                end
            end
            assert(printed~=nil,"nameplate print slot unavailable")
            local lo,hi=bounds_local(mesh,maths,transform)
            local x,y,z=(lo.X+hi.X)/2,(lo.Y+hi.Y)/2,(lo.Z+hi.Z)/2
            local width,height=hi.X-lo.X,hi.Z-lo.Z
            assert(math.abs(x-1910)<25 and (math.abs(math.abs(y)-86)<9 or math.abs(math.abs(y)-EXTERIOR_BASE_Y)<9) and math.abs(z-495)<25
                and width>=100 and width<=165 and height>=20 and height<=50 and hi.Y-lo.Y<18,
                "nameplate bounds do not match the two exterior sail plaques")
            local side=y>0 and 1 or -1
            local index=side==1 and 1 or 2
            assert(not sides[index],"duplicate exterior nameplate on one side")
            local original=mesh:GetMaterial(printed)
            assert(id(original),"original nameplate material unavailable")
            sides[index]={mesh=mesh,index=printed,original=original,side=side,
                anchor={X=x,Y=side==1 and hi.Y+1 or lo.Y-1,Z=z},
                inboard=side==1 and lo.Y or hi.Y,glyph_height=math.min(16,height*.5),
                width=width,height=height}
        end
    end
    assert(sides[1] and sides[2],"both exterior nameplates are required")
    return sides
end

local function diagnose(error)
    print("[ALFA-705][NAME] "..tostring(error))
end

local function mount_pair(pair,maths,transform)
    local changed={}
    local ok, reason=pcall(function()
        for _,plate in ipairs(pair) do
            local target=plate.side*EXTERIOR_BASE_Y
            local offset=target-plate.inboard
            if math.abs(offset)>.25 then
                local mesh=plate.mesh
                local old=xyz(mesh:K2_GetComponentLocation())
                local new=maths:InverseTransformLocation(transform,old)
                changed[#changed+1]={mesh=mesh,location=old,mobility=mesh.Mobility}
                mesh:SetMobility(2)
                mesh:K2_SetWorldLocation(maths:TransformLocation(transform,{X=new.X,Y=new.Y+offset,Z=new.Z}),
                    false,{},true)
                local lo,hi=bounds_local(mesh,maths,transform)
                assert(math.abs((plate.side==1 and lo.Y or hi.Y)-target)<.25,
                    "nameplate mount did not read back")
                plate.anchor.Y=plate.side==1 and hi.Y+1 or lo.Y-1
                plate.inboard=target
            end
        end
    end)
    if not ok then
        for _,change in ipairs(changed) do
            local restored, error_message=pcall(function()
                change.mesh:K2_SetWorldLocation(change.location,false,{},true)
                if change.mobility~=nil then change.mesh:SetMobility(change.mobility) end
            end)
            if not restored then diagnose(error_message) end
        end
        error(reason,0)
    end
end

local function set_face(plate,material)
    assert(id(plate.mesh) and id(material),"nameplate or face material expired")
    plate.mesh:SetMaterial(plate.index,material)
    assert(id(plate.mesh:GetMaterial(plate.index))==id(material),"nameplate face did not read back")
end

local function set_text(plate,text,label)
    local display=plate.actor.TextRender
    assert(id(display),"native nameplate text component unavailable")
    display:SetWorldSize(plate.glyph_height)
    display:K2_SetText(text(label))
    assert(display.Text:ToString()==label,"exterior name did not read back")
    local size=display:GetTextLocalSize()
    assert(size and size.Y>0 and size.Z>0,"nameplate glyph bounds unavailable")
    local fit=math.min(1,plate.width*.85/size.Y,plate.height*.68/size.Z)
    if fit<1 then display:SetWorldSize(plate.glyph_height*fit) end
    size=display:GetTextLocalSize()
    assert(size.Y<=plate.width*.85+.5 and size.Z<=plate.height*.68+.5,
        "exterior text does not fit its plate")
end

local function destroy_text(plates)
    for _,plate in ipairs(plates or {}) do
        if id(plate.actor) then
            pcall(function() plate.actor:SetActorHiddenInGame(true) end)
            pcall(function() plate.actor:K2_DestroyActor() end)
        end
    end
end

local function restore_print(plates)
    local ok=true
    for _,plate in ipairs(plates) do
        if id(plate.mesh) then
            local restored,reason=pcall(set_face,plate,plate.original)
            if not restored then
                ok=false
                diagnose(reason)
            end
        end
    end
    return ok
end

function Plates.cleanup(fx,retired_hull)
    local state=fx.hull_nameplates
    if not state then return end
    if not retired_hull then restore_print(state.plates) end
    destroy_text(state.plates)
    fx.hull_nameplates=nil
end

function Plates.current(fx)
    local state=fx and fx.hull_nameplates
    return NAMES[state and state.selected or 1]
end

local function open_pair(hull,text,label)
    local world=hull:GetWorld()
    local maths=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    local class=StaticFindObject("/Script/Engine.TextRenderActor")
    local palette=MaterialBinder.discover_sn2_palette()
    local blank=palette and palette.hull_dark
    assert(id(world) and id(maths) and id(class) and id(blank),"native nameplate display or blank face material unavailable")
    local transform=hull:GetTransform()
    local pair=find_faces(hull,maths,transform)
    mount_pair(pair,maths,transform)
    local attempted={}
    local ok,reason=pcall(function()
        for _,plate in ipairs(pair) do
            local position=maths:TransformLocation(transform,plate.anchor)
            local actor=world:SpawnActor(class,position,{Pitch=0,Yaw=0,Roll=0})
            plate.actor=actor
            assert(id(actor),"native nameplate text actor unavailable")
            actor:SetActorEnableCollision(false)
            local display=actor.TextRender
            assert(id(display),"native nameplate text component unavailable")
            display:SetMobility(2)
            display:SetHorizontalAlignment(1)
            display:SetVerticalAlignment(1)
            display:SetTextRenderColor({R=232,G=244,B=250,A=255})
            display:SetVisibility(false,false)
            plate.visible=false
            assert(actor:K2_AttachToActor(hull,FName("None"),1,1,1,false),"nameplate attach failed")
            actor:K2_SetActorRelativeLocation(plate.anchor,false,{},true)
            actor:K2_SetActorRelativeRotation({Pitch=0,Yaw=plate.side*90,Roll=0},false,{},true)
            local p=maths:InverseTransformLocation(transform,xyz(display:K2_GetComponentLocation()))
            local facing=maths:InverseTransformDirection(transform,xyz(display:GetForwardVector()))
            local up=maths:InverseTransformDirection(transform,xyz(display:GetUpVector()))
            assert(id(actor:GetAttachParentActor())==id(hull) and math.abs(facing.Y-plate.side)<.01
                and up.Z>.999
                and math.abs(p.X-plate.anchor.X)<.25 and math.abs(p.Y-plate.anchor.Y)<.25
                and math.abs(p.Z-plate.anchor.Z)<.25,"nameplate pose or parent did not read back")
            set_text(plate,text,label)
            print(string.format("[ALFA-705][NAME] face=%+d center=(%.2f,%.2f,%.2f) normal_y=%.3f up_z=%.3f active=%s",
                plate.side,p.X,p.Y,p.Z,facing.Y,up.Z,label))
        end
        for _,plate in ipairs(pair) do
            attempted[#attempted+1]=plate
            set_face(plate,blank)
        end
    end)
    if not ok then
        restore_print(attempted)
        destroy_text(pair)
        error(reason,0)
    end
    return pair
end

function Plates.mount(fx,hull,text)
    if not id(hull) then return false end
    local state=fx.hull_nameplates
    if state and state.hull==id(hull) then return true end
    if state then Plates.cleanup(fx) end
    local selected=restore_preference()
    local mounted,pair=pcall(open_pair,hull,text,NAMES[selected])
    if not mounted then
        diagnose(pair)
        return false
    end
    fx.hull_nameplates={hull=id(hull),actor=hull,selected=selected,plates=pair}
    print(string.format("[ALFA-705][NAME] mounted active=%s plates=2", NAMES[selected]))
    return true
end

function Plates.update_view(fx,eye)
    local state=fx.hull_nameplates
    if not state then return end
    local maths=eye and StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    local point=id(maths) and read(function()
        return maths:InverseTransformLocation(state.actor:GetTransform(),xyz(eye))
    end)
    for _,plate in ipairs(state.plates) do
        local visible=point~=nil and (point.Y-plate.anchor.Y)*plate.side>1
        if visible~=plate.visible and id(plate.actor) then
            local ok=pcall(function() plate.actor.TextRender:SetVisibility(visible,false) end)
            if ok then plate.visible=visible end
        end
    end
end

function Plates.cycle(fx,hull,text)
    if not Plates.mount(fx,hull,text) then return false,"Hull name unavailable" end
    local state=fx.hull_nameplates
    local selected=state.selected%#NAMES+1
    local updated,failed=pcall(function()
        for _,plate in ipairs(state.plates) do set_text(plate,text,NAMES[selected]) end
    end)
    if not updated then
        local rollback=true
        for _,plate in ipairs(state.plates) do
            if not pcall(set_text,plate,text,NAMES[state.selected]) then rollback=false end
        end
        if not rollback then Plates.cleanup(fx) end
        diagnose(failed)
        return false,"Hull name unavailable"
    end
    state.selected=selected
    local persisted=save_preference(selected)
    print(string.format("[ALFA-705][NAME] hull=%s active=%s plates=2 persisted=%s",
        id(hull),Plates.current(fx),tostring(persisted)))
    return true,"Hull name " .. Plates.current(fx) .. (persisted and "" or " (session only)")
end

return Plates
