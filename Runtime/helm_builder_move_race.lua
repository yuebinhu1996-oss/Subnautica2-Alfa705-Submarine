-- Observe the native F-triggered Builder Move race. No key registration or remapping.
local MoveRace={}
local MOVE="/Game/Blueprints/AbilitySystem/Abilities/Tools/Builder/BuilderActions/GA_Builder_Move.GA_Builder_Move_C"
local CLASS="BlueprintGeneratedClass "..MOVE

local function read(fn)
    local ok,value=pcall(fn)
    if ok then return value end
end
local function id(object)
    return read(function()
        if object:IsValid() then local a=object:GetAddress(); if a~=0 then return a end end
    end)
end
local function unwrap(object)
    if id(object) then return object end
    local resolved=read(function()return object:get()end)
    if id(resolved) then return resolved end
end
local function name(object)
    return read(function() if id(object) then return object:GetFullName() end end)
end
local function absent(get)
    local ok,value=pcall(get)
    if not ok then return false end
    if value==nil then return true end
    if id(value) then return false end
    local weak,resolved=pcall(function()return value:get()end)
    if weak then
        return resolved==nil or read(function()return resolved:IsValid()end)==false
    end
    return read(function()return value:IsValid()end)==false
end
-- Shipping exposes both reflected references as FWeakObjectPtr.
-- Do not trust a wrapper identity or an unconfirmed/ambiguous resolution.
local function confirmed_reference(get)
    local readable,value=pcall(get)
    if not readable then return nil,false end
    if value==nil or id(value) then return value,true end
    local lower,a=pcall(function()return value:get()end)
    local upper,b=pcall(function()return value:Get()end)
    if not lower or not upper then return nil,false end
    if a==nil and b==nil then return nil,true end
    local address=id(a)
    if address and address==id(b) then return a,true end
    return nil,false
end

local function extcam_target_evidence(tool,world_id,hull_id)
    local actor,readable=confirmed_reference(function()return tool.CurrentTarget end)
    if not readable then return nil,"target unreadable" end
    if not actor then return "empty","empty" end
    if id(actor)~=hull_id or id(read(function()return actor:GetWorld()end))~=world_id then
        return nil,"other target"
    end
    local hit=read(function()return tool.ConstructTraceResult end)
    local blocking=read(function()return hit.bBlockingHit end)
    if blocking~=true and blocking~=1 then return nil,"target trace not blocking" end
    local mesh,component_readable=confirmed_reference(function()return hit.Component end)
    local mesh_id=id(mesh)
    local mesh_class=read(function()return StaticFindObject("/Script/Engine.StaticMeshComponent")end)
    if not component_readable or not mesh_id or not id(mesh_class)
        or read(function()return mesh:IsA(mesh_class)end)~=true then return nil,"target mesh unreadable" end
    local owner=read(function()return mesh:GetOwner()end)
    if id(owner)~=hull_id or id(read(function()return owner:GetWorld()end))~=world_id then
        return nil,"target mesh owned elsewhere"
    end
    return "hull:"..tostring(mesh_id),"same hull and mesh"
end

local function keep_extcam_target(proof,s)
    if proof.extcam_target~=s.extcam_target then proof.extcam_target=nil end
end

local function clean(ability)
    return absent(function()return ability.MoveActor end)
        and absent(function()return ability.Ghost end)
        and absent(function()return ability.PlaceholderGhost end)
end
local function same(a,b)
    return a and b and a.w==b.w and a.p==b.p and a.c==b.c and a.t==b.t and a.h==b.h
end
local function clock_distance(new,old)
    return type(new)=="number" and type(old)=="number" and new>=old and new-old<=.25
end

function MoveRace.start(alfa,input,raw_serial)
    if not EngineTickAvailable or type(ExecuteInGameThreadAfterFrames)~="function"
        or type(RegisterHook)~="function" or type(UnregisterHook)~="function"
        or type(IsInGameThread)~="function" then return end
    if type(raw_serial)~="function" then return end
    local debug=false
    local debug_lines=0
    local function trace(reason,s)
        if not debug or debug_lines>=60 then return end
        debug_lines=debug_lines+1
        print("[ALFA-705][HELM BUILDER][QA] "..reason.." raw="..tostring(raw_serial())
            .." down="..tostring(s and s.down).." edge="..tostring(s and s.edge)
            .." release="..tostring(s and s.released).." target="..tostring(s and s.target_reason)
            .." target_key="..tostring(s and s.extcam_target).." native_t="..tostring(s and s.now))
    end
    local function qa_enable()
        local enabled,source=require("qa_mode").enabled()
        debug=enabled and source=="command-line"
    end
    pcall(qa_enable)
    local fkey={KeyName=FName("F")}
    local left={KeyName=FName("LeftMouseButton")}
    local frame,epoch=0,0
    local idle,mode,press,claimed,handles
    local pending_extcam,verify_extcam
    local retry_frame,hook_warned=0,false
    local idle_raw, idle_raw_frame
    local function game_thread() return IsInGameThread()==true end
    -- ASN2BuilderTool::CurrentTarget is a reflected TWeakObjectPtr<AActor>.
    local function snapshot()
        if not game_thread() or alfa._tour_running or not alfa.sub_actor then return end
        local pawn,world,pc=input.local_player(FindAllOf,false)
        if not pawn or not input.hull_in_world(alfa.sub_actor,world) then return end
        local animation=read(function()return pawn.BPC_CharacterAnimationComponent end)
        local tool=unwrap(read(function()return animation.CurrentTool end))
        if not id(tool) then return end
        local tool_class=StaticFindObject("/Script/Subnautica2.SN2BuilderTool")
        if not (id(tool_class) and read(function()return tool:IsA(tool_class)end)==true
            and read(function()return animation.bIsEquipped end)==true
            and read(function()return animation.bIsHolstering end)==false
            and read(function()return animation.bGAHolstering end)==false) then return end
        local s={w=id(world),p=id(pawn),c=id(pc),t=id(tool),h=id(alfa.sub_actor)}
        if not (s.w and s.p and s.c and s.t and s.h)
            or id(read(function()return tool:GetWorld()end))~=s.w then return end
        s.active=read(function()return tool:HasActiveAction()end)
        s.extcam_target,s.target_reason=extcam_target_evidence(tool,s.w,s.h)
        s.down=read(function()return pc:IsInputKeyDown(fkey)end)
        s.edge=read(function()return pc:WasInputKeyJustPressed(fkey)end)
        s.released=read(function()return pc:WasInputKeyJustReleased(fkey)end)
        local gameplay=StaticFindObject("/Script/Engine.Default__GameplayStatics")
        s.now=read(function()return gameplay:GetRealTimeSeconds(world)end)
        s.raw=raw_serial()
        s.held=read(function()return pc:GetInputKeyTimeDown(fkey)end)
        s.left_clear=read(function()
            return pc:IsInputKeyDown(left)==false and pc:WasInputKeyJustPressed(left)==false
                and pc:WasInputKeyJustReleased(left)==false
        end)==true
        return s
    end
    local function move_identity(ability,s)
        if name(read(function()return ability:GetClass()end))~=CLASS then return end
        local full=name(ability)
        if not full or full:find("Default__",1,true) then return end
        local avatar=unwrap(read(function()return ability:GetAvatarActorFromActorInfo()end))
        local builder=unwrap(read(function()return ability.builder end))
        if id(avatar)~=s.p or id(builder)~=s.t
            or id(read(function()return avatar:GetWorld()end))~=s.w
            or id(read(function()return builder:GetWorld()end))~=s.w then return end
        return id(ability),full
    end
    local function timely(s,proof,require_raw)
        if not (same(s,proof) and frame-proof.frame<=2 and epoch==proof.epoch
            and s.active==true and s.left_clear and clock_distance(s.now,proof.now)
            and type(s.edge)=="boolean" and type(s.released)=="boolean"
            and (s.raw==proof.expected_raw or (not require_raw and s.raw==proof.expected_raw-1))) then return false end

        local initial_frame=math.abs(s.now-proof.now)<.0001
        if s.edge and not initial_frame then return false end
        if s.down==true then
            return not proof.release_at and not s.released and clock_distance(s.held,0)
                and proof.press_at~=nil and math.abs(s.now-s.held-proof.press_at)<.003
        end
        if s.down~=false then return false end
        if s.released then
            if proof.release_at and math.abs(s.now-proof.release_at)>=.0001 then return false end
            proof.release_at=s.now
        end
        -- Only an observed release in this proof's two-frame window can extend an F already up.
        return proof.release_at~=nil
    end
    local function discard_extcam(reason,s)
        pending_extcam=nil
        trace("external camera deferred Move dropped: "..reason,s)
    end
    local function on_mode(context)
        if not game_thread() then return end
        local tool_id=id(unwrap(context))
        if not tool_id then return end
        if pending_extcam and tool_id==pending_extcam.proof.t then
            discard_extcam("stock mode changed")
        end
        if claimed and tool_id==claimed.t then epoch=epoch+1;claimed=nil;return end
        local s=snapshot()
        if not s or tool_id~=s.t then
            if mode and tool_id==mode.t then epoch=epoch+1;mode,press=nil,nil end
            return
        end
        epoch=epoch+1
        mode,press=nil,nil
        if not alfa.pilot.active and same(s,idle) and frame-idle.frame<=2
            and s.active==true and s.edge==true and s.left_clear and clock_distance(s.now,idle.now)
            and (s.raw==idle.raw or s.raw==idle.raw+1) then
            local held=s.down==true and s.released==false and clock_distance(s.held,0)
            local coalesced=s.down==false and s.released==true
            if held or coalesced then
                s.frame,s.epoch,s.expected_raw=frame,epoch,idle.raw+1
                keep_extcam_target(s,idle)
                if held then s.press_at=s.now-s.held else s.release_at=s.now end
                mode=s
                trace(coalesced and "mode coalesced press/release" or "mode held press",s)
            end
        end
        idle=nil
    end
    local function on_activate(context)
        if not game_thread() then return end
        if pending_extcam then
            local ability=unwrap(context)
            if move_identity(ability,pending_extcam.proof) then
                discard_extcam("stock Move reactivated")
            end
        end
        if not mode or alfa.pilot.active then return end
        local s=snapshot()
        if not timely(s,mode,false) or s.edge~=true then trace("activation rejected",s);return end
        local ability=unwrap(context)
        local aid,aname=move_identity(ability,s)
        if not aid or not clean(ability) then return end
        if press and press.ability~=aid then mode,press=nil,nil;return end
        mode.ability,mode.ability_name=aid,aname
        keep_extcam_target(mode,s)
        press=mode
        trace("exact native Move activation",s)
    end
    local function on_end(context)
        if not game_thread() then return end
        if pending_extcam and id(unwrap(context))==pending_extcam.proof.ability then
            discard_extcam("stock ended Move")
        end
        local current=claimed or press
        if current and id(unwrap(context))==current.ability then
            epoch=epoch+1
            mode,press,claimed=nil,nil,nil
        end
    end
    local function install()
        if not id(StaticFindObject(MOVE)) then return end
        local list={}
        for _,h in ipairs({
            {"/Script/Subnautica2.SN2BuilderTool:OnActiveActionChanged",on_mode},
            {MOVE..":K2_ActivateAbility",on_activate},
            {MOVE..":K2_OnEndAbility",on_end},
        }) do
            local ok,pre,post=pcall(RegisterHook,h[1],h[2])
            if not ok or type(pre)~="number" or type(post)~="number" then
                if not hook_warned then
                    hook_warned=true
                    print("[ALFA-705][HELM BUILDER] native Move observer waiting for "..h[1])
                end
                for _,registered in ipairs(list) do
                    pcall(UnregisterHook,registered[1],registered[2],registered[3])
                end
                return
            end
            list[#list+1]={h[1],pre,post}
        end
        handles=list
        print("[ALFA-705][HELM BUILDER] native Move observer ready")
    end
    local function resolve_move(candidate,s)
        local found
        for _,raw in ipairs(FindAllOf("GA_Builder_Move_C") or {}) do
            local ability=unwrap(raw)
            if id(ability)==candidate.ability then
                if found then return end
                found=ability
            end
        end
        local aid,aname=move_identity(found,s)
        if aid==candidate.ability and aname==candidate.ability_name and clean(found) then return found end
    end
    local function end_move(found,s,scope)
        epoch=epoch+1
        local called=pcall(function()found:K2_EndAbility()end)
        local after=snapshot()
        print("[ALFA-705][HELM BUILDER] same-press Move end invoked="..tostring(called)
            .." idle_restored="..tostring(same(s,after) and after.active==false or false).." scope="..scope)
        if scope=="extcam" and called then
            verify_extcam={w=s.w,p=s.p,c=s.c,t=s.t,h=s.h,raw=s.raw,frame=frame+2}
        end
    end
    local function still_committed(r)
        local tactical=alfa.tactical
        local fx=alfa.fx
        if not tactical or not fx then return false end
        local capture=fx.console_capture
        if r.index==4 then
            return tactical.ext_cam_active==false and tactical.ext_cam_index==1 and capture==nil
        end
        return r.rt and tactical.ext_cam_active==true and tactical.ext_cam_index==r.index
            and capture and id(capture.rt)==r.rt
    end
    local function service_extcam(s)
        local request=pending_extcam
        if not request then return end
        local proof=request.proof
        if not same(s,proof) or epoch~=request.epoch or s.raw~=proof.expected_raw or s.active~=true
            or not s.left_clear or s.extcam_target~=proof.extcam_target
            or type(s.now)~="number" or s.now>request.deadline or frame>request.last_frame
            or not still_committed(request.receipt) then
            return discard_extcam("expired or ownership/input changed",s)
        end

        if request.release_at then
            -- Let the stock input stack consume the release before ending its mode.
            if frame<=request.release_frame then return end
            if s.now<=request.release_at then return end
            if s.down~=false or s.edge~=false or type(s.released)~="boolean"
                or (s.released and s.now-request.release_at>=.0001) then
                return discard_extcam("changed input after release",s)
            end
            pending_extcam=nil
            local found=resolve_move(proof,s)
            if not found then trace("external camera Move no longer idle or owned",s);return end
            end_move(found,s,"extcam")
            return
        end
        if s.edge~=false then
            -- A duplicate observation of the original edge is permitted only on its native frame.
            if s.edge~=true or math.abs(s.now-proof.now)>=.0001 then
                return discard_extcam("new or unreadable F edge",s)
            end
        end
        if s.down==false and s.released==true then
            request.release_at,request.release_frame=s.now,frame
            trace("external camera same F release observed",s)
        elseif s.down~=true or s.released~=false or type(s.held)~="number"
            or not proof.press_at or math.abs(s.now-s.held-proof.press_at)>=.003 then
            discard_extcam("F release or held identity unavailable",s)
        end
    end
    local function sample()
        frame=frame+1
        claimed=nil
        local ok=pcall(function()
            if alfa.pilot.active then idle,pending_extcam,verify_extcam=nil,nil,nil;return end
            local s=snapshot()
            if not s then idle,mode,press,pending_extcam,verify_extcam=nil,nil,nil,nil,nil;return end
            service_extcam(s)
            if verify_extcam and frame>=verify_extcam.frame then
                if same(s,verify_extcam) and s.raw==verify_extcam.raw and s.down==false then
                    trace(s.active==false and "external camera Move remained idle post-release"
                        or "external camera Move still active post-release",s)
                end
                verify_extcam=nil
            end
            if not handles and frame>=retry_frame then retry_frame=frame+180;install() end
            if mode then
                keep_extcam_target(mode,s)
                if not timely(s,mode,false) then trace("frame proof retired",s);mode,press=nil,nil end
            end
            if handles and s.active==false and s.down==false and s.edge==false and s.released==false
                and s.left_clear and type(s.now)=="number" and type(s.raw)=="number" then
                if same(s,idle) and s.raw~=idle.raw then
                    if idle_raw~=s.raw then idle_raw,idle_raw_frame=s.raw,frame end
                    -- UE4SS can see the raw F before PlayerInput processes it. Do not
                    -- immediately roll the idle baseline across that unpaired ticket.
                    if frame-idle_raw_frame<2 then return end
                end
                idle_raw,idle_raw_frame=nil,nil
                s.frame=frame
                idle=s
            elseif not same(s,idle) or s.active~=false or not s.left_clear then idle=nil end
        end)
        if not ok then idle,mode,press,pending_extcam,verify_extcam=nil,nil,nil,nil,nil end
        ExecuteInGameThreadAfterFrames(1,sample)
    end
    ExecuteInGameThreadAfterFrames(1,sample)

    local gate={}
    function gate.claim(pawn,world)
        if not game_thread() then return end
        if pending_extcam then discard_extcam("another F interaction") end
        local candidate=press
        idle,mode,press,claimed=nil,nil,nil,nil
        if not candidate or alfa.pilot.active or id(pawn)~=candidate.p or id(world)~=candidate.w then return end
        local s=snapshot()
        if not timely(s,candidate,true) then trace("claim rejected",s);return end
        trace("claim",s)
        keep_extcam_target(candidate,s)
        claimed=candidate
        return candidate
    end
    function gate.finish(candidate,pawn,world,old_seat,interacted,receipt)
        if not game_thread() then return end
        local still_claimed=claimed==candidate
        claimed=nil
        if not candidate or not still_claimed or interacted~=true
            or id(pawn)~=candidate.p or id(world)~=candidate.w then return end
        local pilot,seat=alfa.pilot,alfa.pilot.seat
        local scope
        if pilot.active then
            if pilot.exiting or not seat or seat==old_seat or not seat.committed
                or seat.leaving or id(seat.pawn)~=candidate.p or id(pilot.controller)~=candidate.c
                or not pilot:owns_pilot_pair() or not pilot:has_seat_attachment() then return end
            scope="helm"
        elseif receipt and receipt.station=="INT_EXTCAM" and not pilot.exiting and not seat and not old_seat
            and receipt.world==candidate.w and receipt.hull==candidate.h
            and receipt.pc==candidate.c and receipt.pawn==candidate.p then
            scope="extcam"
        else trace("no verified outside-seat interaction receipt");return end
        local s=snapshot()
        if not timely(s,candidate,true) then trace("post-interaction proof rejected",s);return end
        if scope=="extcam" and (not candidate.extcam_target or candidate.extcam_target~=s.extcam_target) then
            trace("external camera Builder target not empty or same hull mesh throughout",s)
            return
        end
        local found=resolve_move(candidate,s)
        if not found then return end
        if scope=="helm" then end_move(found,s,scope);return end
        pending_extcam={proof=candidate,receipt=receipt,epoch=epoch,deadline=s.now+.65,
            last_frame=frame+90}
        if s.down==false and candidate.release_at then
            pending_extcam.release_at,pending_extcam.release_frame=candidate.release_at,frame
        end
        trace("external camera deferred Move armed",s)
    end
    return gate
end
return MoveRace

