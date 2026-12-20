local atan2 = math.atan2 or function(y,x) return math.atan(y,x) end
local Gate = require("cover_gate")
local Door = require("door_motion")
local Cover = {}
local dock_id = "comp6_drydock_wetwell"
local torp_id = "sk_alfa_torpedo_doors_tt"
local function vector(x,y,z) return {X=x,Y=y,Z=z} end
local function add(a,b) return vector(a.X+b.X,a.Y+b.Y,a.Z+b.Z) end
local function sub(a,b) return vector(a.X-b.X,a.Y-b.Y,a.Z-b.Z) end
local function scale(a,s) return vector(a.X*s,a.Y*s,a.Z*s) end
local function dot(a,b) return a.X*b.X+a.Y*b.Y+a.Z*b.Z end
local function cross(a,b) return vector(a.Y*b.Z-a.Z*b.Y,a.Z*b.X-a.X*b.Z,a.X*b.Y-a.Y*b.X) end

local function rotate(at,axis,angle)
    local q = math.rad(angle)
    return add(add(scale(at,math.cos(q)),scale(cross(axis,at),math.sin(q))),
               scale(axis,dot(axis,at)*(1-math.cos(q))))
end

local function axis_rotator(axis, angle)
    local x = rotate(vector(1,0,0),axis,angle)
    local y = rotate(vector(0,1,0),axis,angle)
    local z = rotate(vector(0,0,1),axis,angle)
    return {Pitch=math.deg(math.asin(math.max(-1,math.min(x.Z,1)))),
            Yaw=math.deg(atan2(x.Y,x.X)),
            Roll=math.deg(atan2(-y.Z,z.Z))}
end

local function angle_error(a,b)
    return math.abs((a-b+180)%360-180)
end

local function place(part, location, rotation)
    if not part or not part.comp or not part.comp:IsValid() then return false end
    local ok, at_target = pcall(function()
        if location then part.comp:K2_SetRelativeLocation(location,false,{},true) end
        part.comp:K2_SetRelativeRotation(rotation,false,{},true)
        local actual = part.comp.RelativeRotation
        if angle_error(actual.Pitch,rotation.Pitch) > 0.35 or angle_error(actual.Yaw,rotation.Yaw) > 0.35
            or angle_error(actual.Roll,rotation.Roll) > 0.35 then return false end
        if not location then return true end
        local delta = sub(part.comp.RelativeLocation,location)
        return dot(delta,delta) <= 0.09
    end)
    return ok and at_target == true
end

function Cover.new()
    return {dock={},dogs={},ports={},belly=0,stroke=0}
end

function Cover.bind(state, mesh, component, location, rotation)
    local part = {comp=component,at=vector(location.X,location.Y,location.Z),base_rot=rotation}
    if mesh == "sk_alfa_airlock_sail_hatch_leaf" then
        state.sail = part
    elseif mesh == dock_id.."_port_leaf" or mesh == dock_id.."_starboard_leaf" then
        local side = mesh == dock_id.."_port_leaf" and "port" or "starboard"
        state.dock[side] = part
    elseif mesh:find(dock_id.."_dog_",1,true) == 1 then
        state.dogs[tonumber(mesh:sub(-2))] = part
    elseif mesh:find(torp_id,1,true) == 1 then
        local index = tonumber(mesh:sub(#torp_id+1,#torp_id+2))
        if not index then return end
        local kind = mesh:match("_(%a+)$")
        state.ports[index] = state.ports[index] or {angle=0}
        state.ports[index][kind] = part
    end
end

local function native_part_ready(part, collision_mode)
    if not (part and part.comp) then return false end
    local ok, ready = pcall(function()
        return part.comp:IsValid()
            and (collision_mode == nil or part.comp:GetCollisionEnabled() == collision_mode)
    end)
    return ok and ready == true
end

function Cover.belly_ready(state)
    if not (state and native_part_ready(state.dock.port,3)
        and native_part_ready(state.dock.starboard,3)) then return false end
    for i=1,5 do
        if not native_part_ready(state.dogs[i]) then return false end
    end
    return true
end

function Cover.step_belly(state, opening, dt, clear)
    if not Cover.belly_ready(state) then return false end
    local safe = clear == true
    local command = Gate.drydock(opening,true,state.belly==88,state.belly==0,
        state.stroke==39,state.stroke==0,safe)
    if command == "hold" then return false end
    local a,s = state.belly,state.stroke
    if command == "open" then a=Door.step(a,88,80,dt)
    elseif command == "close" then a=Door.step(a,0,80,dt)
    elseif command == "retract" then s=Door.step(s,39,85,dt)
    elseif command == "seat" then s=Door.step(s,0,85,dt) end
    local rotations = {
        port={axis=vector(0.971060,0.002236,0.238824),a=-a},
        starboard={axis=vector(0.971060,-0.002236,0.238824),a=a},
    }
    for side,data in pairs(rotations) do
        data.r = axis_rotator(data.axis,data.a)
        if not place(state.dock[side],nil,data.r) then return false end
    end
    for i,dog in ipairs(state.dogs) do
        local port=i%2==1
        local side=port and "port" or "starboard"
        local data=rotations[side]
        local pivot=state.dock[side].at
        local base=add(dog.at,vector(0,port and -s or s,0))
        local at=add(pivot,rotate(sub(base,pivot),data.axis,data.a))
        if not place(dog,at,data.r) then return false end
    end
    state.belly,state.stroke=a,s
    return command == "transfer" or command == "drain"
end

local function heading(at)
    return math.deg(atan2(at.Y,at.X))
end

function Cover.step_port(port, index, angle)
    local leaf, cylinder, rod = port.leaf, port.cylinder, port.rod
    local axis = vector(0,0,1)
    local yaw = (index<=2 and 1 or -1)*angle
    local at = add(leaf.at,rotate(sub(rod.at,leaf.at),axis,yaw))
    local direction = heading(sub(at,cylinder.at))-heading(sub(rod.at,cylinder.at))
    local function rot(y) return {Pitch=0,Yaw=y,Roll=0} end
    if not place(leaf,nil,rot(yaw)) or not place(cylinder,nil,rot(direction)) or not place(rod,at,rot(direction)) then
        return false
    end
    port.angle=angle
    return true
end

function Cover.queue_port(state, callback)
    if not next(state.ports) then callback() return true end
    local i=state.next_port or 1
    local p=state.ports[i]
    if state.pending_port then return false,"Cover cycle busy" end
    if not (p and p.leaf and p.rod and p.cylinder) then return false,"Cover unavailable" end
    state.pending_port={index=i,phase="opening",callback=callback,elapsed=0}
    return true
end

function Cover.tick_port(state,dt,clear)
    local pending=state.pending_port
    if not pending then return end
    local index=pending.index
    local port=state.ports[index]
    pending.elapsed=pending.elapsed+dt
    if pending.phase=="opening" and pending.elapsed>3 then
        pending.phase="closing"
        pending.callback=nil
    end
    if not clear(index,port.leaf.at) then return end
    if pending.phase=="opening" then
        if not Cover.step_port(port,index,Door.step(port.angle,90,150,dt)) then
            pending.callback=nil
            pending.phase="closing"
            return
        end
        if Gate.port(index,index,port.angle==90,true)=="release" then
            local callback=pending.callback
            pending.callback=nil
            pending.phase="closing"
            state.next_port=1+index%4
            callback(index)
        end
        return
    end
    if Cover.step_port(port,index,Door.step(port.angle,0,150,dt)) and port.angle==0 then
        state.pending_port=nil
    end
end

return Cover


