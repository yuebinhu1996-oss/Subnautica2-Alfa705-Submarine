local HullSpawn = {}
HullSpawn.__index = HullSpawn

local function valid(actor)
    local ok, result = pcall(function() return actor and actor:IsValid() end)
    return ok and result == true
end

local function name(actor)
    if not valid(actor) then return nil end
    local ok, value = pcall(function() return actor:GetFullName() end)
    return ok and value or nil
end

local function present(world, class, actor)
    if not valid(actor) then return false end
    local ok, result = pcall(function()
        local wanted = assert(name(actor))
        local statics = StaticFindObject("/Script/Engine.Default__GameplayStatics")
        assert(valid(statics) and valid(world))
        local members = {}
        statics:GetAllActorsOfClass(world, class, members)
        local count = type(members.GetArrayNum) == "function" and members:GetArrayNum() or #members
        for i=1,count do
            local entry = members[i]
            local read, member = pcall(function() return entry:get() end)
            if name(read and member or entry) == wanted then return true end
        end
        return false
    end)
    if ok then return result end
    return nil
end

local function read(fn)
    local ok, value = pcall(fn)
    if ok then return value end
end

local function address(object)
    if valid(object) then
        local value = read(function() return object:GetAddress() end)
        if value and value ~= 0 then return value end
    end
end

local function unwrap(object)
    if address(object) then return object end
    return read(function() return object:get() end) or read(function() return object:Get() end)
end

local function has_hull_support(pawn, world, hull)
    local world_id, hull_id = address(world), address(hull)
    if not world_id or not hull_id or address(read(function() return pawn:GetWorld() end)) ~= world_id then
        return false
    end
    local visited = {}
    local function belongs(actor, depth)
        actor = unwrap(actor)
        local actor_id = address(actor)
        if depth > 8 or not actor_id or visited[actor_id]
            or address(read(function() return actor:GetWorld() end)) ~= world_id then return false end
        if actor_id == hull_id then return true end
        visited[actor_id] = true
        return belongs(read(function() return actor:GetAttachParentActor() end), depth + 1)
            or belongs(read(function() return actor:GetOwner() end), depth + 1)
    end

    if belongs(read(function() return pawn:GetAttachParentActor() end), 0) then return true end

    local movement = read(function() return pawn.CharacterMovement end)
    local mode = read(function() return movement.MovementMode end)
    if mode ~= 1 and mode ~= 2 then return false end -- MOVE_Walking or MOVE_NavWalking
    local floor = read(function() return movement.CurrentFloor end)
    local walkable = read(function() return floor.bWalkableFloor end)
    local blocking = read(function() return floor.bBlockingHit end)
    if not ((walkable == true or walkable == 1) and (blocking == true or blocking == 1)) then return false end
    local component = unwrap(read(function() return floor.HitResult.Component end))
    if not address(component) then return false end
    return belongs(read(function() return component:GetOwner() end), 0)
end

-- Sample the rotated keel line at the bounds midpoint and two separated sections.
-- A single dry/pressure volume must not veto otherwise verified water contact.
local function verify_keel_water(world,pawn,location,rotation)
    local unavailable="Could not verify native water for ALFA-705."
    local dry="No water detected below ALFA-705. Move into open water and try F6 again."
    local world_id=address(world)
    if not world_id or address(read(function() return pawn:GetWorld() end))~=world_id then
        return false,unavailable
    end
    local tracker=read(function()
        return StaticFindObject("/Script/UWEVolumeTracker.Default__UWEVolumeTrackerStatics")
    end)
    if not valid(tracker) then return false,unavailable end
    local angle=math.rad(rotation.Yaw)
    local cos_yaw,sin_yaw=math.cos(angle),math.sin(angle)
    local media={}
    local wet,air=0,0
    for _,x in ipairs({1100,2895,4750}) do
        local point={X=location.X+x*cos_yaw,Y=location.Y+x*sin_yaw,Z=location.Z-440}
        local medium=read(function()
            local sample={}
            tracker:QueryVolumes(world,sample,pawn,point,10)
            return sample.CurrentVolumeType
        end)
        if medium==2 then wet=wet+1 elseif medium==1 then air=air+1 end
        media[#media+1]=tostring(medium or "unavailable")
    end
    print(("[ALFA-705][F6 WATER] keel_z=%.2f media=%s result=%s"):format(location.Z-440,
        table.concat(media,"/"),wet>0 and "water" or air==3 and "air" or "unavailable"))
    if wet>0 then return true end
    return false,air==3 and dry or unavailable
end

local function validate_spawn_clearance(world, location, rotation, previous)
    local system = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    local unavailable = "Could not verify terrain clearance for ALFA-705."
    if not valid(system) or not valid(world) then return false, unavailable end

    -- Modular asset limits (cm), rounded outward for clearance:
    -- X [-235,6025], Y [-430,430], Z [-440,660]. F6 creates a level hull.
    if rotation.Pitch ~= 0 or rotation.Roll ~= 0 then return false, unavailable end
    local angle = math.rad(rotation.Yaw)
    local center = {
        X = location.X + 2895 * math.cos(angle),
        Y = location.Y + 2895 * math.sin(angle),
        Z = location.Z + 110,
    }
    local finish = {X=center.X, Y=center.Y, Z=center.Z + 1}
    local half_extent = {X=3130, Y=430, Z=550}
    local ignore = previous and {previous} or {}
    local ok,parts=pcall(require("workshop").clearance_members,world)
    if ok then for _,a in ipairs(parts) do ignore[#ignore+1]=a end end
    local object_types = {0} -- ObjectTypeQuery1 / WorldStatic, matching the driving hull traces.
    local red = {R=1, G=0, B=0, A=1}
    local green = {R=0, G=1, B=0, A=1}
    for _, trace_complex in ipairs({false, true}) do
        local ok, hit = pcall(function()
            return system:BoxTraceSingleForObjects(world, center, finish, half_extent, rotation,
                object_types, trace_complex, ignore, 0, {}, true, red, green, 0)
        end)
        if not ok or type(hit) ~= "boolean" then return false, unavailable end
        if hit then
            return false, "Not enough clear space for ALFA-705. Move into open water and try F6 again."
        end
    end
    return true
end

function HullSpawn.new(alfa, deps)
    return setmetatable({alfa=alfa,deps=deps},HullSpawn)
end

local RearPIP=require("rear_pip")

function HullSpawn:sync_world(world)
    local world_key = world and world:GetAddress()
    if not world_key or world_key == 0 then return false end
    local world_name = name(world)
    if not world_name then return false end
    if self.world_key and (self.world_key ~= world_key or self.world_name ~= world_name) then
        local alfa = self.alfa
        -- The old native world already owns teardown. Drop only the Lua references.
        if self.pending then self.pending.scope.pressure_owner = nil end
        self.pending, self.retiring = nil, nil
        for _, field in ipairs({
            "sub_actor", "pressure_owner", "air_volume", "air_volume_tracker", "pressure_air_actors",
            "flood_air_volume", "dynamic_lights", "c6_air", "c6_air_configured", "c6_air_elapsed",
            "c6_air_retired", "_dry_bubbles_pawn", "_dry_bubbles_changed", "_was_inside_hull",
            "_dry_air_tick_accum", "on_native_pressure_hull_removed", "ar_capture_actor", "ar_render_target", "ar_low_light",
        }) do
            alfa[field] = nil
        end
        RearPIP.retire(alfa)
        self.deps.materials.ar_dome_mids = nil
        if alfa.pilot then
            alfa.pilot.lift_motion = nil
            alfa.pilot:all_stop(true)
            alfa.pilot:release_hover_hold()
        end
        alfa.pilot, alfa.fx = self.deps.pilot.new(alfa), self.deps.fx.new(alfa)
        alfa.piloting = false
        if self.deps.on_world_changed then self.deps.on_world_changed() end
        require("workshop").reset_world(alfa)
        self.deps.log("Released local hull references after world travel.")
    end
    self.world_key, self.world_name = world_key, world_name
    return true
end

function HullSpawn:cleanup(scope,retired_hull)
    local deps=self.deps
    pcall(deps.interior.cleanup,scope)
    if scope.rear_pip then
        pcall(function()RearPIP.stop(scope,scope.sub_actor:GetWorld(),true)end)
    end
    pcall(deps.ar.cleanup,scope)
    if scope.fx then
        if scope.fx.clear_upper_d48_gate then pcall(scope.fx.clear_upper_d48_gate,scope.fx) end
        pcall(scope.fx.cleanup_projectiles,scope.fx,retired_hull)
    end
end

function HullSpawn:discard(request, reason)
    if self.pending==request then self.pending=nil end
    self:cleanup(request.scope)
    self.deps.materials.ar_dome_mids=request.old_mids
    local actor=request.scope.sub_actor
    if valid(actor) then
        pcall(function() actor:SetActorHiddenInGame(true); actor:SetActorEnableCollision(false) end)
        pcall(function() actor:K2_DestroyActor() end)
        if present(request.world,request.class,actor)~=false then
            self.retiring={actor=actor,world=request.world,class=request.class}
        end
    end
    self.deps.log("Submarine setup aborted: "..tostring(reason))
end

function HullSpawn:commit(request)
    local alfa,scope,deps=self.alfa,request.scope,self.deps
    scope.sub_actor:SetActorEnableCollision(true)
    scope.sub_actor:SetActorHiddenInGame(false)
    -- Replacement commits only after the previous hull leaves the active world.
    self:cleanup(alfa,request.old~=nil)
    if alfa.pilot.active then
        if alfa.pilot.finish_piloting then
            alfa.pilot:finish_piloting()
        else
            alfa.pilot:all_stop()
            alfa.pilot.active=false
        end
    end
    alfa.sub_actor=scope.sub_actor
    alfa.pilot.loc,alfa.pilot.yaw_deg=scope.pilot.loc,scope.pilot.yaw_deg
    alfa.pilot.pawn=nil
    alfa.fx=scope.fx
    alfa.fx.alfa=alfa
    if alfa.drydock and alfa.drydock.bind_hull then
        alfa.drydock:bind_hull(alfa.fx.d48_generation)
    end
    scope.sub_actor,scope.pilot,scope.fx=nil,nil,nil
    for key,value in pairs(scope) do
        alfa[key]=value
        scope[key]=nil
    end
    -- The pressure-owner timer captured this staging table. After handoff
    -- it follows the live state, and the owner's existing token guards respawns.
    setmetatable(scope,{__index=alfa,__newindex=alfa})
    self.pending=nil
    if deps.interior.tick_c6_air then
        local ok, err = pcall(deps.interior.tick_c6_air,alfa,0)
        if not ok then deps.log("Native dry dock initialization deferred: "..tostring(err)) end
    end
    local info=request.info
    self.deps.log(string.format("Spawned ALFA-705: Meshes=%d, Colliders=%d, AnimParts=%d, LiveAR=%s, DryAir=%s, Lights=%d+%d",
        info.meshes,info.colliders,info.anim,tostring(info.ar),tostring(info.air),info.points,info.spots))
    local marked = false
    if self.deps.on_commit then
        local ok, result = pcall(self.deps.on_commit, alfa.sub_actor)
        marked = ok and result == true
    end
    if alfa.hud and not marked then
        pcall(function() alfa.hud:notify("ALFA-705 spawned. Compass marker pending.",4.0) end)
    end
    return true
end

function HullSpawn:service()
    local retired=self.retiring
    if retired then
        if present(retired.world,retired.class,retired.actor)~=false then
            pcall(function() retired.actor:K2_DestroyActor() end)
        end
        if present(retired.world,retired.class,retired.actor)==false then self.retiring=nil end
    end
    local request=self.pending
    if not request then return end
    if self.deps.current_world then
        local current_world=name(self.deps.current_world())
        if current_world and current_world~=name(request.world) then
            self:discard(request,"world changed before replacement committed")
            return
        end
    end
    local old_present=present(request.world,request.class,request.old)
    if old_present==false then return self:commit(request) end
    request.observations=(request.observations or 0)+1
    if request.observations>=20 then
        local reason = old_present == nil and "previous hull membership could not be verified"
            or "previous hull could not be retired"
        self:discard(request,reason)
    end
end

function HullSpawn:spawn(world,class,pawn,location,rotation,lobby)
    if not self:sync_world(world) then return false, "Unable to identify the active world" end
    if self.pending or self.retiring then return false, "Previous hull cleanup is pending" end
    local alfa,deps=self.alfa,self.deps
    local old=alfa.sub_actor
    if valid(old) and name(old:GetWorld())~=name(world) then old=nil end
    if valid(old) then
        local membership=present(world,class,old)
        if membership==nil then return false,"Previous hull membership is unavailable" end
        if membership==false then
            old=nil
        else
            if alfa.pilot.active then return false,"Leave the command chair before replacing the submarine" end
            if alfa.drydock and alfa.drydock.can_replace_hull and not alfa.drydock:can_replace_hull() then
                return false,"Drain the active dry dock before replacing the submarine"
            end
            if not lobby and has_hull_support(pawn,world,old) then
                local reason="Move off ALFA-705 before replacing it."
                if alfa.hud and alfa.hud.notify_spawn_rejected then
                    pcall(alfa.hud.notify_spawn_rejected,alfa.hud,world,pawn,reason,4.0)
                end
                return false,reason
            end
            local old_pose=deps.pilot.new({sub_actor=old})
            if not old_pose:sync_from_actor() or old_pose:is_point_inside_hull(pawn:K2_GetActorLocation()) then
                return false,"Leave the current submarine before replacing it"
            end
        end
    end
    -- The menu showcase has its own authored placement.
    if not lobby then
        local clear, reason = validate_spawn_clearance(world, location, rotation, old)
        if clear then clear,reason=verify_keel_water(world,pawn,location,rotation) end
        if not clear then
            if alfa.hud and alfa.hud.notify_spawn_rejected then
                pcall(alfa.hud.notify_spawn_rejected,alfa.hud,world,pawn,reason,4.0)
            end
            return false, reason
        end
    end
    if not lobby and alfa.hud and alfa.hud.cancel_spawn_rejection then
        alfa.hud:cancel_spawn_rejection()
    end
    local stage={}
    local request={scope=stage,old=old,world=world,class=class,old_mids=deps.materials.ar_dome_mids}
    local created,err=pcall(function()
        stage.sub_actor=world:SpawnActor(class,location,rotation)
        local actor=stage.sub_actor
        assert(valid(actor),"SpawnActor did not return a submarine")
        actor:SetActorHiddenInGame(true)
        actor:SetActorEnableCollision(false)
        stage.pilot=deps.pilot.new(stage)
        assert(stage.pilot:sync_from_actor(),"Candidate pose could not be read")
        stage.fx=deps.fx.new(stage)
        local meshes,colliders=deps.materials.apply_to_submarine(actor,deps.walkable)
        assert(meshes>0 and colliders>0,"Candidate has no usable structure")
        local air,points,spots=deps.interior.apply_all(stage,world,actor,location,rotation.Yaw)
        assert(air or lobby,"Native dry air failed to initialize")
        local anim=stage.fx:bind_submarine(actor)
        assert(anim>0,"Candidate world interactions could not bind")
        local ar=deps.ar.setup(stage,world,actor,location,rotation.Yaw,deps.materials.ar_dome_mids,pawn)
        request.info={meshes=meshes,colliders=colliders,air=air,points=points,spots=spots,ar=ar,anim=anim}
        -- Validate all activation calls before touching the old hull.
        actor:SetActorEnableCollision(true)
        actor:SetActorHiddenInGame(false)
        actor:SetActorHiddenInGame(true)
        actor:SetActorEnableCollision(false)
    end)
    if not created then self:discard(request,err); return false,err end
    if not valid(old) then return self:commit(request) end
    local detached,ready=pcall(require("workshop").before_hull_retire,self.alfa)
    if not detached or not ready then
        self:discard(request,"Workshop retirement deferred")
        return false,"Workshop still attaching"
    end
    local retired=pcall(function() old:K2_DestroyActor() end)
    local old_present=present(world,class,old)
    if old_present==false then return self:commit(request) end
    if not retired and old_present==true then
        self:discard(request,"previous hull destruction failed")
        return false,"Previous hull destruction failed"
    end
    self.pending=request
    return false,"Waiting for native removal of previous hull"
end

return HullSpawn
