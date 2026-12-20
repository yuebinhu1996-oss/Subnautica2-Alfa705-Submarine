-- Pure regression, no game or operating-system input.
package.loaded.gameplay_input={}
package.loaded.helm_panel_ui={}
package.loaded.qa_mode={enabled=function()return false end}
local Click=require('helm_native_click')
local function fixture()
 local state=Click.new_state()
 local n=0
 local function step(raw_down,raw_press,raw_release,event,gate,frame)
  n=n+1
  return Click.advance(state,{down=raw_down,pressed=raw_press,released=raw_release,action_event=event,action_id=55,frame=frame or n},gate or 'ready')
 end
 local function neutral(gate,event)return step(false,false,false,event or 0,gate)end
 return state,step,neutral
end
local state,s,n=fixture()
assert(not s(true,true,false,1).dispatch,'initial held action blocked')
n();n()
assert(s(true,true,false,1).dispatch,'first click accepted')
assert(not s(true,true,false,1).dispatch,'held repeated press ignored')
assert(not s(true,false,false,1).dispatch)
assert(not s(true,true,false,1).dispatch,'intermittent repeated flags ignored')
assert(not s(false,false,true,1).dispatch)
assert(s(true,true,false,1).dispatch,'raw re-press accepted despite old action echo')
assert(s(false,true,true,16).dispatch,'a new complete pulse after earlier held click is accepted')
assert(s(false,true,true,0).dispatch,'adjacent frame complete pulse is accepted')
n()
assert(s(false,true,true,0,'ready',1000).dispatch)
assert(not s(false,true,true,0,'ready',1000).dispatch,'same engine frame cannot dispatch twice')
-- Action-only input on an independent route, separate from the physical state.
local q,qs,qn=fixture();qn('qa-ready');qn('qa-ready')
assert(qs(false,false,false,1,'qa-ready').dispatch)
assert(not qs(false,false,false,1,'qa-ready').dispatch)
assert(not qs(false,false,false,16,'qa-ready').dispatch)
assert(qs(false,false,false,1,'qa-ready').dispatch)
-- Physical click followed by same mapped action on later engine frame goes once.
state,s,n=fixture();n();n()
assert(s(false,true,true,0).dispatch)
assert(not s(false,false,false,1).dispatch,'mapped echo next frame suppressed')
assert(not s(false,false,false,16).dispatch)
assert(s(false,true,true,0).dispatch,'new raw click not lost behind previous action state')
-- Focus and modal revocation keep independent neutral requirements.
state,s,n=fixture();n();n()
local blocked=s(true,true,false,1,'focus');assert(blocked.blocked=='focus' and not blocked.dispatch)
assert(not s(true,true,false,1,'ready').dispatch,'stale held through foreground regain rejected')
n();assert(not s(true,true,false,0).dispatch,'first neutral alone cannot rearm refocus')
n();n();assert(s(false,true,true,0).dispatch)
assert(s(false,true,true,0,'modal').blocked=='modal')
n();n();assert(s(false,true,true,0).dispatch)
print('PASS: consecutive short complete pulses, same frame dedup, held repeat, stale action echo, focus/modal rearm, separate QA action')
