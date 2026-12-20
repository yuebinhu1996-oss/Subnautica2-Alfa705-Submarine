local TourSession = {}
TourSession.__index = TourSession

local function name(object)
    local ok, identity = pcall(function()
        if object and object:IsValid() then return object:GetFullName() end
    end)
    return ok and identity or nil
end

local function controller()
    for _, pc in ipairs(FindAllOf("PlayerController") or {}) do
        local ok, local_player = pcall(function()
            local is_local = pc.IsLocalPlayerController or pc.IsLocalController
            return is_local and is_local(pc)
        end)
        if ok and local_player and name(pc) then return pc end
    end
end

local function in_world(object, world_name)
    return name(object) and name(object:GetWorld()) == world_name
end

function TourSession:owns_view()
    local current = controller()
    return name(current) == self.controller_name and name(current:GetWorld()) == self.world_name
        and name(current:GetViewTarget()) == self.camera_name
end

function TourSession:has_context()
    local current = controller()
    return name(current) == self.controller_name and name(current:GetWorld()) == self.world_name
        and name(self.alfa.sub_actor) == self.hull_name and name(current.Pawn) == self.pawn_name
        and in_world(current.Pawn,self.world_name) and in_world(self.alfa.sub_actor,self.world_name)
end

function TourSession:is_current()
    return self.alfa.tour_session == self and name(self.camera) and self:has_context() and self:owns_view()
end

function TourSession:cleanup_view()
    if self.cleaned then return end
    self.cleanup_attempts = (self.cleanup_attempts or 0) + 1
    local restored = pcall(function()
        if not self.camera_name or not self:owns_view() then return end
        local original = self.original_view
        local pawn = self.pc.Pawn
        if (self.original_view_name == self.pawn_name and name(pawn) ~= self.pawn_name)
            or not in_world(original, self.world_name) then
            original = pawn
        end
        if in_world(original, self.world_name) then
            self.pc:SetViewTargetWithBlend(original, 0.0, 0, 0.0, false)
            assert(not self:owns_view(), "Camera view could not be restored")
        end
    end)
    if not restored and self.cleanup_attempts < 20 then
        self.alfa.tour_view_cleanup = self
        return
    end
    self.cleaned = true
    if self.alfa.tour_view_cleanup == self then self.alfa.tour_view_cleanup = nil end
    local destroyed = pcall(function()
        if name(self.camera) then self.camera:K2_DestroyActor() end
    end)
    if not destroyed then
        pcall(function() self.camera:SetLifeSpan(0.1) end)
    end
    if not restored then print("[ALFA-705][TOUR] View restoration timed out.") end
end

function TourSession:close(reason)
    if self.closed then return end
    self.closed = true
    if self.alfa.tour_session == self then
        self.alfa.tour_session = nil
        if self.pause_sim then self.alfa._tour_running = false end
    end
    if reason then print("[ALFA-705][TOUR] " .. reason) end
    self:cleanup_view()
end

function TourSession.cancel(alfa, reason)
    if alfa.tour_session then alfa.tour_session:close(reason) end
end

function TourSession.start(alfa, mode, pause_sim)
    if alfa.tour_session then return nil, "A tour is already active" end
    if alfa.tour_view_cleanup then return nil, "Restoring the previous tour view" end
    local self = setmetatable({alfa=alfa,mode=mode,pause_sim=pause_sim},TourSession)
    local ok, err = pcall(function()
        local pc, hull = controller(), alfa.sub_actor
        assert(name(pc) and name(hull), "No live player or submarine")
        local world, pawn, previous = pc:GetWorld(), pc.Pawn, pc:GetViewTarget()
        local world_name = name(world)
        assert(world_name and in_world(hull, world_name) and in_world(pawn, world_name)
            and in_world(previous, world_name), "Tour view and hull must share the player world")
        self.pc,self.world,self.original_view = pc,world,previous
        self.controller_name,self.world_name,self.hull_name = name(pc),world_name,name(hull)
        self.pawn_name,self.original_view_name = name(pawn),name(previous)
        local cls = StaticFindObject("/Script/Engine.CameraActor")
        assert(name(cls), "CameraActor is unavailable")
        self.camera = world:SpawnActor(cls,previous:K2_GetActorLocation(),previous:K2_GetActorRotation())
        self.camera_name = name(self.camera)
        assert(self.camera_name, "Camera spawn failed")
        alfa.tour_session = self
        if pause_sim then alfa._tour_running = true end
        if pause_sim then
            local component = self.camera.CameraComponent
            if name(component) then component:SetFieldOfView(95.0) end
        end
        pc:SetViewTargetWithBlend(self.camera,0.0,0,0.0,false)
        assert(self:is_current(), "Camera view could not be acquired")
    end)
    if not ok then
        self:close()
        return nil, tostring(err)
    end
    return self
end

function TourSession:schedule(delay, action)
    if self.closed then return end
    local ok, err = pcall(ExecuteWithDelay, delay, function()
        if self.closed then return end
        local queued, queue_error = pcall(ExecuteInGameThread, function()
            if self.closed then return end
            local ran, error_text = pcall(function()
                if not self:is_current() then
                    self:close("Stopped because the world, character, submarine or view changed.")
                    return
                end
                action()
            end)
            if not ran then self:close("Stopped: " .. tostring(error_text)) end
        end)
        if not queued then
            -- This callback is outside GameThread. Retry dispatch at the next
            -- safe opportunity; no native calls are made here.
            self.cancel_reason = "Camera callback could not queue: " .. tostring(queue_error)
        end
    end)
    if not ok then self:close("Camera timer failed: " .. tostring(err)) end
    return ok
end

function TourSession.service(alfa)
    if alfa.tour_view_cleanup then alfa.tour_view_cleanup:cleanup_view() end
    local active = alfa.tour_session
    if not active then return end
    if active.cancel_reason then active:close(active.cancel_reason); return end
    local ok, current = pcall(active.is_current, active)
    if not ok or not current then active:close("Tour ownership expired.") end
end

function TourSession:place(local_stop, transform)
    local hull = self.alfa.sub_actor
    local location, rotation = hull:K2_GetActorLocation(), hull:K2_GetActorRotation()
    local pos = transform(location,rotation.Yaw,local_stop.lx,local_stop.ly,local_stop.lz)
    local rot = {Pitch=local_stop.pitch,Yaw=rotation.Yaw+local_stop.look_yaw,Roll=0}
    if self.camera:K2_SetActorLocationAndRotation(pos,rot,false,{},true) == false then
        local actual = self.camera:K2_GetActorLocation()
        local angle = self.camera:K2_GetActorRotation()
        local function near_angle(have,target)
            return math.abs((have-target+180)%360-180)<0.1
        end
        assert(actual and angle and math.abs(actual.X-pos.X)<1 and math.abs(actual.Y-pos.Y)<1
            and math.abs(actual.Z-pos.Z)<1 and near_angle(angle.Yaw,rot.Yaw)
            and near_angle(angle.Pitch,rot.Pitch) and near_angle(angle.Roll,rot.Roll), "Camera pose rejected")
    end
end

function TourSession:shot(command)
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    assert(name(ksl), "Screenshot command unavailable")
    ksl:ExecuteConsoleCommand(self.world, command, self.pc)
end

return TourSession
