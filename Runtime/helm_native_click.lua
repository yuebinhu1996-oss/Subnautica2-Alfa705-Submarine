-- ALFA cockpit LMB is sampled from the owning Unreal PlayerInput, not a Windows hotkey.
-- This module deliberately keeps the production foreground, modal and seat-lease gates.
local Click={}
local Input=require('gameplay_input')
local Helm=require('helm_panel_ui')
local QA=require('qa_mode')
local function read(fn)
    local ok,value=pcall(fn)
    if ok then return value end
end
local function id(o)
    return read(function() if o and o:IsValid() then return o:GetAddress() end end)
end
local function stats(alfa)
    if not alfa.helm_native_click_stats then
        alfa.helm_native_click_stats={pressed=0,released=0,enhanced_pressed=0,enhanced_released=0,blocked_focus=0,blocked_modal=0,blocked_lease=0,dispatched=0,accepted=0}
    end
    alfa.helm_native_click_stats.enhanced_pressed=alfa.helm_native_click_stats.enhanced_pressed or 0
    alfa.helm_native_click_stats.enhanced_released=alfa.helm_native_click_stats.enhanced_released or 0
    return alfa.helm_native_click_stats
end
function Click.status(alfa)
    local copy={}
    for k,v in pairs(stats(alfa)) do copy[k]=v end
    local state=alfa.helm_native_click_state
    copy.armed=state~=nil and state.armed==true
    copy.last_reason=state and state.last_reason or 'inactive'
    copy.action_event=state and state.action_event or nil
    return copy
end
function Click.reset(alfa)
    alfa.helm_native_click_state=nil
end
local function active_owner(alfa)
    local pilot=alfa.pilot
    local seat=pilot and pilot.seat
    local pc=pilot and pilot.controller
    local hull=alfa.sub_actor
    if not (pilot and pilot.active and not pilot.exiting and seat and seat.committed and not seat.leaving
        and id(pc) and id(seat.pawn) and id(hull)) then return end
    local pawn,world=pc.Pawn,pc:GetWorld()
    if not (id(pawn)==id(seat.pawn) and id(world) and id(pawn:GetWorld())==id(world)
        and pc:IsLocalPlayerController() and Input.hull_in_world(hull,world)
        and pilot:ready_for_helm() and pilot:owns_pilot_pair() and pilot:has_seat_attachment()) then return end
    return pilot,seat,pc,pawn,world,hull
end
local function dispatch(alfa,pc,pawn,world,stats_,state)
    -- The same production activation entry is used for F and LMB.
    if not Input.ready_reserved_helm(alfa.pilot,alfa.sub_actor,pawn,world) then
        stats_.blocked_lease=stats_.blocked_lease+1
        state.last_reason='lease'
        return
    end
    stats_.dispatched=stats_.dispatched+1
    local ok,used,message=pcall(Helm.activate,alfa.fx,pawn,world,pc)
    if not ok then
        state.last_reason='activation_error'
        print('[ALFA-NATIVE-CLICK] activation error: '..tostring(used))
        return
    end
    if used==true then stats_.accepted=stats_.accepted+1 end
    state.last_reason=used==nil and 'no_optical_tile' or used and 'accepted' or 'control_rejected'
    if used~=nil and message and message~='' then alfa.hud:notify(message,2.5) end
    if QA.enabled() then print('[ALFA-NATIVE-CLICK] '..state.last_reason..' message='..tostring(message)) end
end
-- Pure frame sampler. "qa-ready" is used only by an independent test state;
-- production derives its gate from the real foreground and native modal status.
-- This function never changes a game object or invokes an ALFA action.
function Click.new_state()
    return {armed=false,neutral_frames=0,needs_neutral=true,press_latched=false}
end
function Click.advance(state,sample,gate)
    local decision={pressed=false,released=false,enhanced_pressed=false,enhanced_released=false,dispatch=false}
    local frame=sample.frame
    if type(frame)=='number' and state.last_frame==frame then return decision end
    state.last_frame=frame
    state.frame=(state.frame or 0)+1
    local previous_raw_down=state.last_raw_down
    local raw_paired=sample.pressed and sample.released
    -- A full down/up can occur inside one engine frame. A release followed by
    -- a new press while the prior button was held is another real press, too.
    -- Repeated IE_Pressed during a continuous hold is ignored.
    local raw_edge=raw_paired or previous_raw_down~=true and
        (sample.pressed or sample.down and previous_raw_down==false)
    state.last_raw_down=sample.down
    if raw_edge then state.last_raw_frame=state.frame end
    local event,action_id=sample.action_event,sample.action_id
    state.action_event=event
    local action_active=event==1 or event==2 or event==4
    if action_id and state.action_id~=action_id then
        if state.action_id then
            state.armed=false;state.neutral_frames=0;state.needs_neutral=true
        end
        state.action_id=action_id
        state.action_active=nil
    end
    local enhanced_edge=action_active and state.action_active~=true
    local enhanced_release=event~=nil and not action_active and state.action_active==true
    if event~=nil then state.action_active=action_active end
    decision.enhanced_pressed=enhanced_edge
    decision.enhanced_released=enhanced_release
    -- A raw click and its mapped action can appear on different sampling
    -- frames. Raw edges are never discarded due to a delayed action echo.
    local action_only_edge=enhanced_edge and not sample.down and
        (not state.last_raw_frame or state.frame-state.last_raw_frame>2)
    local new_press=raw_edge or (action_only_edge and not state.press_latched)
    local down=sample.down or action_active
    local pressed=sample.pressed or action_only_edge
    local released=sample.released or enhanced_release
    decision.pressed=new_press
    decision.released=released and (not state.release_latched or raw_paired)
    decision.source=raw_edge and 'raw LeftMouseButton' or action_only_edge and 'dedicated Enhanced Input LMB action' or nil
    state.release_latched=released
    if new_press or down then state.press_latched=true else state.press_latched=false end
    if gate~='ready' and gate~='qa-ready' then
        state.armed=false;state.neutral_frames=0;state.needs_neutral=true
        state.last_reason=gate
        decision.blocked=new_press and gate or nil
        return decision
    end
    if new_press then
        -- Raw re-press after a confirmed physical release remains valid even
        -- if the prior mapped action is still Triggered for one frame.
        local repressed=not state.needs_neutral and raw_edge and (previous_raw_down==false or raw_paired)
        decision.dispatch=state.armed or repressed
        if not decision.dispatch then state.last_reason='await_neutral' end
        state.armed=false;state.neutral_frames=0
        if not down and not state.needs_neutral then state.armed=true end
    elseif not down and not pressed then
        state.neutral_frames=math.min(2,state.neutral_frames+1)
        if not state.needs_neutral or state.neutral_frames>=2 then
            state.armed=true
            state.needs_neutral=false
        end
    elseif down then
        state.neutral_frames=0
    end
    return decision
end

function Click.sample(alfa)
    local ok,pilot,seat,pc,pawn,world,hull=pcall(active_owner,alfa)
    if not ok or not pilot then Click.reset(alfa);return end
    local owner={seat=seat,pc=id(pc),pawn=id(pawn),world=id(world),hull=id(hull)}
    local state=alfa.helm_native_click_state
    if not state or state.seat~=owner.seat or state.pc~=owner.pc or state.pawn~=owner.pawn
        or state.world~=owner.world or state.hull~=owner.hull then
        state=Click.new_state()
        for k,v in pairs(owner) do state[k]=v end
        alfa.helm_native_click_state=state
    end
    local key={KeyName=FName('LeftMouseButton')}
    local down,pressed,released
    local sampled=pcall(function()
        down=pc:IsInputKeyDown(key)
        pressed=pc:WasInputKeyJustPressed(key)
        released=pc:WasInputKeyJustReleased(key)
    end)
    if not sampled or type(down)~='boolean' or type(pressed)~='boolean' or type(released)~='boolean' then
        state.armed=false;state.neutral_frames=0;state.needs_neutral=true;state.last_reason='native_read_unavailable';return
    end
    local action_event,action_id
    if type(Input.native_helm_click_event)=='function' then
        action_event,action_id=Input.native_helm_click_event(pilot,hull,pawn,world)
    end
    local frame=read(function()
        local lib=StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
        return lib:GetFrameCount()
    end)
    local foreground=Input.helm_is_foreground()
    local modal_clear=Input.helm_ui_clear(pc,world)
    local gate=not foreground and 'focus' or not modal_clear and 'modal' or 'ready'
    local decision=Click.advance(state,{down=down,pressed=pressed,released=released,
        action_event=action_event,action_id=action_id,frame=frame},gate)
    local s=stats(alfa)
    if decision.pressed then s.pressed=s.pressed+1 end
    if decision.released then s.released=s.released+1 end
    if decision.enhanced_pressed then s.enhanced_pressed=s.enhanced_pressed+1 end
    if decision.enhanced_released then s.enhanced_released=s.enhanced_released+1 end
    if decision.blocked then
        local field=decision.blocked=='focus' and 'blocked_focus' or 'blocked_modal'
        s[field]=s[field]+1
        if QA.enabled() then print('[ALFA-NATIVE-CLICK] '..decision.blocked..' '..tostring(decision.source)..' blocked') end
    elseif decision.dispatch then
        dispatch(alfa,pc,pawn,world,s,state)
    end
end
return Click
