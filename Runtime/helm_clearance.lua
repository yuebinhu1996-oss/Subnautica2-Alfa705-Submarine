-- A six-ray terrain display. It never changes drive, collision, or active sonar.
local Input=require("gameplay_input")
local Clearance={}
local NEAR,FAR=500,2500
local types,zero={0},{R=0,G=0,B=0,A=0}
-- Hull heads toward local -X. The pilot's right is local -Y.
-- Origins sit on the conservative F6 hull envelope, not inside the hull.
local directions={
    {"F",-235,0,0,-1,0,0},
    {"A",6025,0,0,1,0,0},
    {"L",2895,430,0,0,1,0},
    {"R",2895,-430,0,0,-1,0},
    {"U",2100,0,660,0,0,1},
    {"D",2895,0,-440,0,0,-1},
}
local function read(f)
    local ok,value=pcall(f)
    if ok then return value end
end
local function address(obj)
    return read(function()
        if obj:IsValid() then
            local n=obj:GetAddress()
            if type(n)=="number" and n~=0 then return n end
        end
    end)
end
local function bands_for(world,hull,pawn,fx)
    local system=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local mathlib=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    local data,casts={},0
    if not address(system) or not address(mathlib) then return data,casts end
    local transform=hull:GetTransform()
    local ignore={hull,pawn}
    local owned_gate=fx.upper_d48_actor
    if address(owned_gate) and address(read(function() return owned_gate:GetWorld() end))==address(world)
        and address(read(function() return owned_gate:GetAttachParentActor() end))==address(hull) then
        ignore[#ignore+1]=owned_gate
    end
    local function query(from,to)
        casts=casts+1
        local hit=read(function()
            return system:LineTraceSingleForObjects(world,from,to,types,false,ignore,0,{},true,zero,zero,0)
        end)
        if type(hit)=="boolean" then return hit end
    end
    for i,d in ipairs(directions) do
        data[i]=read(function()
            local function at(range)
                return mathlib:TransformLocation(transform,
                    {X=d[2]+d[5]*range,Y=d[3]+d[6]*range,Z=d[4]+d[7]*range})
            end
            local origin=at(0)
            local far=query(origin,at(FAR))
            if far==false then return ">25" end
            if far~=true then return "?" end
            local near=query(origin,at(NEAR))
            if near==true then return "<=5" end
            if near==false then return "5-25" end
            return "<=25?"
        end) or "?"
    end
    return data,casts
end

function Clearance.sample(fx)
    local alfa=fx.alfa
    local pilot=alfa.pilot
    if not pilot or not pilot.active or pilot.exiting or pilot.helm_wait_for_release or alfa.pms.power_depleted then
        return nil
    end
    local hull,seat,controller=alfa.sub_actor,pilot.seat,pilot.controller
    local world=read(function()
        if not seat or seat.committed~=true or not pilot:ready_for_helm()
            or not pilot:owns_pilot_pair() or not pilot:has_seat_attachment()
            or not address(controller) or not controller:IsLocalPlayerController() then return end
        local current=controller:GetWorld()
        local wid,pid=address(current),address(seat.pawn)
        if not wid or not pid or address(controller.Pawn)~=pid
            or address(seat.pawn:GetWorld())~=wid or not Input.can_simulate_hull(hull,current)
            or not Input.helm_is_foreground() or not Input.helm_ui_clear(controller,current) then return end
        return current
    end)
    if not world then return nil end
    local data,casts=bands_for(world,hull,pilot.seat.pawn,fx)
    local lines={}
    for i,d in ipairs(directions) do
        lines[i]=d[1]..(data[i] or "?")
    end
    local header="CLR m"
    return {world=address(world),hull=address(hull),seat=tostring(pilot.seat.input_token),
        casts=casts,bands=table.concat(lines,","),
        line1=header.." "..table.concat(lines," ",1,3),line2=table.concat(lines," ",4,6)}
end
return Clearance