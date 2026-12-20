-- ALFA-705 Comp 6 Full-Height Flood/Drain Dry Dock Controller
-- Strict implementation of MASTER_PLAN_SN2.md Section 3.6:
--   - True Flood/Drain Dry Dock (NOT open moonpool), ~4.0s flood/drain cycle (120 E / cycle)
--   - Retractable dry-only crossover bridge interlocked with flood state
--   - Comp 5/6 bulkhead watertight lock + cyan pre-fade to 0% when 05/06 opens
--   - Single spare module quick-swap rack (EXACTLY 1 rack)
--   - Automatic umbilical fast-charge (55 E/s, 90 E/s upgraded), repair, and cargo/DNA extract

local DryDock = {}
DryDock.__index = DryDock

local PUMP_RATE = 30.0
local PUMP_PAUSED = "Pausing dry dock pump: insufficient power"

local function can_start_pump(self)
    return self.pms:can_supply_load("drydock_ops", PUMP_RATE, self.cycle_duration)
end

local function advance_pump(self, dt)
    local pumped = math.min(dt, self.cycle_timer)
    if pumped <= 0.0 then return 0.0 end
    local rate = PUMP_RATE * (pumped / dt)
    if not self.pms:can_supply_load("drydock_ops", rate, dt) then
        self:set_interlock_status(PUMP_PAUSED)
        self.pms:set_load("drydock_ops", 0.0)
        return nil
    end
    self.cycle_timer = math.max(0.0, self.cycle_timer - pumped)
    if self.cycle_timer < 1e-9 then self.cycle_timer = 0.0 end
    self:set_interlock_status(nil)
    return rate
end

DryDock.STATES = {
    DRY_EMPTY         = "DRY_EMPTY",
    FLOODING_ENTRY    = "FLOODING_ENTRY",
    OPEN_HOMING       = "OPEN_HOMING",
    DRAINING_TO_DRY   = "DRAINING_TO_DRY",
    CLOSING_TO_DRY    = "CLOSING_TO_DRY",
    DOCKED_DRY        = "DOCKED_DRY",
    FLOODING_EXIT     = "FLOODING_EXIT",
    RELEASING         = "RELEASING",
    DRAINING_EMPTY    = "DRAINING_EMPTY",
    WAITING_FOR_NATIVE_AIR = "WAITING_FOR_NATIVE_AIR",
}

function DryDock.new(pms)
    local self = setmetatable({}, DryDock)
    self.pms = pms
    self:bind_hull(nil)
    return self
end

function DryDock:bind_hull(generation)
    if self.hull_bound and generation == self.hull_generation then return end
    self.hull_bound = true
    self.hull_generation = generation
    self.pms:set_load("drydock_ops", 0.0)
    self.state = DryDock.STATES.DRY_EMPTY
    self.cycle_duration = 4.0 -- 4 seconds high-speed pump cycle
    self.cycle_timer = 0.0
    self.water_level = 0.0    -- 0.0 = completely dry, 1.0 = flooded

    self.belly_doors_open = false
    self.homing_cone_active = false
    self.crossover_deployed = true
    self.bulkhead_56_locked = false
    self.pending_flood_state = nil
    self.native_wet_pending = false
    self.pending_dry_state = nil
    self.interlock_status = nil
    self.hold_leaf_motion = false
    self.empty_drain_pending = false
    self.empty_drain_status = nil
    self.belly_sweep_blocker = nil

    -- Docked Tadpole vehicle state
    self.docked_vehicle_id = nil
    self.docked_vehicle_charge_pct = 100.0
    self.docked_vehicle_health_pct = 100.0
    self.docked_module_type = "STORAGE_POD"
    self.spare_rack_module_type = "MINING_DRILL" -- Single quick-swap rack

end

function DryDock:vehicle_build_readout()
    return "BUILD UNAVAILABLE"
end

function DryDock:start_vehicle_build()
    -- No native crafter, source inventory, or output receipt is bound to this dock.
    return false, "C6 cannot build vehicles yet. Use a Vehicle Fabricator at a base Moonpool."
end

function DryDock:set_flood_gate_check(check)
    self.flood_gate_ready = check
end

function DryDock:set_belly_motion(command,sweep_check,notice)
    self.belly_motion = command
    self.belly_sweep_check = sweep_check
    self.belly_pause_notice = notice
end

function DryDock:belly_pause_message()
    if self.belly_sweep_blocker=="player" then
        return "Doors paused: player in the door path. Move clear to resume."
    elseif self.belly_sweep_blocker=="tadpole" then
        return "Doors paused: native Tadpole in the door path. Move it clear to resume."
    end
end

function DryDock:set_belly_sweep_blocker(blocker)
    if self.belly_sweep_blocker==blocker then return end
    self.belly_sweep_blocker=blocker
    local message=self:belly_pause_message()
    if message and self.belly_pause_notice then pcall(self.belly_pause_notice,message) end
end

function DryDock:advance_belly(open,dt)
    if not self.belly_motion then return true end
    local ok,ready,blocker=pcall(self.belly_motion,open,dt)
    self:set_belly_sweep_blocker(ok and not open and blocker or nil)
    return ok and ready == true
end

function DryDock:set_empty_drain_guard(check)
    self.empty_drain_guard = check
end

function DryDock:set_native_air_check(check)
    self.native_air_check = check
end

function DryDock:expects_native_dry_air()
    return not self.native_wet_pending and self.water_level == 0.0
        and not self.belly_doors_open and (self.state == DryDock.STATES.DRY_EMPTY
        or self.state == DryDock.STATES.DOCKED_DRY or self.state == DryDock.STATES.WAITING_FOR_NATIVE_AIR)
end

function DryDock:confirm_native_medium(dry)
    if not self.native_air_check then return true end
    local ok, ready = pcall(self.native_air_check, dry)
    return ok and ready == true
end

function DryDock:_request_flood(next_state)
    if self.pending_flood_state then return false, "Dry dock is securing the bulkhead" end
    if not can_start_pump(self) then return false, "Insufficient power for 120E flood cycle" end
    if self.flood_gate_ready then
        if not self.hull_generation then return false, "No active dry dock" end
        self.pending_flood_state = next_state
        self:set_interlock_status("Checking doorway clearance")
        return true, "Checking Comp 5/6 doorway. Interact again to cancel."
    end

    -- Preserve headless and other existing callers without an Unreal gate.
    self.crossover_deployed = false
    self.bulkhead_56_locked = true
    self.state = next_state
    self.cycle_timer = self.cycle_duration
    return true
end

function DryDock:set_interlock_status(status)
    if self.interlock_status == status then return end
    self.interlock_status = status
    if status then print("[ALFA-705][D48] " .. status) end
end

function DryDock:can_replace_hull()
    return self.state == DryDock.STATES.DRY_EMPTY and self.water_level <= 0.0
        and not self.pending_flood_state and not self.pending_dry_state and not self.native_wet_pending
        and not self.belly_doors_open and not self.docked_vehicle_id
end

function DryDock:cancel_pending_flood()
    if not self.pending_flood_state or self.water_level > 0.0 then
        return false, "No dry flood request to cancel"
    end
    self.pending_flood_state = nil
    self.native_wet_pending = false
    self.bulkhead_56_locked = false
    self.crossover_deployed = true
    self.hold_leaf_motion = false
    self.pms:set_load("drydock_ops", 0.0)
    self:set_interlock_status(nil)
    return true, "Dry dock flood request cancelled"
end

function DryDock:request_open_for_entry()
    if self.state ~= DryDock.STATES.DRY_EMPTY then return false, "Dock not in DRY_EMPTY" end
    return self:_request_flood(DryDock.STATES.FLOODING_ENTRY)
end

local function can_close_and_drain(self)
    if self.state ~= DryDock.STATES.OPEN_HOMING then return false, "Dock not open for capture" end
    if self.flood_gate_ready then
        local ok, ready = pcall(self.flood_gate_ready, self.hull_generation, "wet")
        if not ok or ready ~= true then return false, "Bulkhead verification unavailable" end
    end
    if not self:confirm_native_medium(false) then return false, "Waiting for native wet chamber" end
    if not can_start_pump(self) then return false, "Insufficient power for 120E drain cycle" end
    return true
end

local function drain_state(self)
    return self.docked_vehicle_id and DryDock.STATES.DRAINING_TO_DRY or DryDock.STATES.DRAINING_EMPTY
end

local function close_for_drain(self)
    self.homing_cone_active = false
    if self.belly_motion and not self:advance_belly(false,0) then
        self.state = DryDock.STATES.CLOSING_TO_DRY
    else
        self.belly_doors_open = false
        self.state = drain_state(self)
        self.cycle_timer = self.cycle_duration
    end
end

local function empty_drain_clear(self)
    if not self.empty_drain_guard then return true end
    local ok, clear, message = pcall(self.empty_drain_guard)
    if ok and clear == true then return true end
    return false, (ok and type(message) == "string" and message) or "Could not verify that the dry dock is clear."
end

function DryDock:request_close_empty()
    if self.docked_vehicle_id then return false, "A vehicle is registered with the dry dock" end
    local ready, reason = can_close_and_drain(self)
    if not ready then return false, reason end
    local clear, why = empty_drain_clear(self)
    if not clear then return false, why end
    self.empty_drain_pending = true
    close_for_drain(self)
    return true, self:belly_pause_message() or "Closing dry dock for drainage. No native vehicle capture confirmed."
end

function DryDock:on_tadpole_captured(vehicle_id, charge_pct, health_pct, module_type)
    local ready, reason = can_close_and_drain(self)
    if not ready then return false, reason end
    self.docked_vehicle_id = vehicle_id or "Tadpole_01"
    self.docked_vehicle_charge_pct = charge_pct or 50.0
    self.docked_vehicle_health_pct = health_pct or 80.0
    self.docked_module_type = module_type or self.docked_module_type
    close_for_drain(self)
    return true
end

function DryDock:request_undock()
    if self.state ~= DryDock.STATES.DOCKED_DRY then return false, "No vehicle docked dry" end
    return self:_request_flood(DryDock.STATES.FLOODING_EXIT)
end

function DryDock:swap_single_rack_module()
    if self.state ~= DryDock.STATES.DOCKED_DRY then
        return false, "Vehicle must be DOCKED_DRY to swap module"
    end
    local old_v = self.docked_module_type
    self.docked_module_type = self.spare_rack_module_type
    self.spare_rack_module_type = old_v
    return true, self.docked_module_type
end

function DryDock:tick(dt)
    if dt <= 0.0 then return end
    local ops_load = 0.0

    if self.pending_flood_state or (self.bulkhead_56_locked and self.flood_gate_ready) then
        local phase = self.pending_flood_state and (self.bulkhead_56_locked and "securing" or "prepare") or "wet"
        local ok, ready, reason, allow_motion = pcall(self.flood_gate_ready, self.hull_generation, phase)
        self.hold_leaf_motion = not (ok and allow_motion == true)
        if not ok or ready ~= true then
            if self.pending_flood_state and self.hold_leaf_motion then
                self.native_wet_pending = false
                self.bulkhead_56_locked = false
                self.crossover_deployed = true
            end
            local message = ok and reason or "Bulkhead verification unavailable"
            self:set_interlock_status(message or "Waiting for bulkhead")
            self.pms:set_load("drydock_ops", 0.0)
            return
        end
        if phase == "prepare" then
            self.bulkhead_56_locked = true
            self.crossover_deployed = false
            self:set_interlock_status("Closing Comp 5/6 bulkhead")
            self.pms:set_load("drydock_ops", 0.0)
            return
        end
        if self.pending_flood_state then
            if not can_start_pump(self) then
                self:cancel_pending_flood()
                self:set_interlock_status("Flood cancelled: insufficient power")
                return
            end
            self.native_wet_pending = true
            if not self:confirm_native_medium(false) then
                self:set_interlock_status("Waiting for native wet chamber")
                self.pms:set_load("drydock_ops", 0.0)
                return
            end
            self.state = self.pending_flood_state
            self.cycle_timer = self.cycle_duration
            self.pending_flood_state = nil
            self.native_wet_pending = false
        elseif self.pending_dry_state then
            self.pms:set_load("drydock_ops", 0.0)
            if self:confirm_native_medium(true) then
                self.state = self.pending_dry_state
                self.pending_dry_state = nil
                self.bulkhead_56_locked = false
                self.crossover_deployed = true
                self:set_interlock_status(nil)
            else
                self:set_interlock_status("Waiting for native dry chamber")
            end
            return
        elseif not self:confirm_native_medium(false) then
            self:set_interlock_status("Pausing dock operations: native wet chamber unconfirmed")
            self.pms:set_load("drydock_ops", 0.0)
            return
        end
        if self.interlock_status ~= PUMP_PAUSED then self:set_interlock_status(nil) end
    end

    if self.empty_drain_pending and (self.state == DryDock.STATES.CLOSING_TO_DRY
        or self.state == DryDock.STATES.DRAINING_EMPTY) then
        local clear, why = empty_drain_clear(self)
        self.empty_drain_status = why
        if not clear then
            if self.state==DryDock.STATES.CLOSING_TO_DRY and self.belly_sweep_check then
                local checked,_,blocker=pcall(self.belly_sweep_check)
                self:set_belly_sweep_blocker(checked and blocker or nil)
            end
            self.pms:set_load("drydock_ops", 0.0)
            return
        end
    end

    if self.state == DryDock.STATES.FLOODING_ENTRY or self.state == DryDock.STATES.FLOODING_EXIT then
        ops_load = advance_pump(self, dt)
        if not ops_load then return end
        self.water_level = 1.0 - (self.cycle_timer / self.cycle_duration)
        if self.cycle_timer <= 0.0 and self:advance_belly(true,dt) then
            self.water_level = 1.0
            self.belly_doors_open = true
            if self.state == DryDock.STATES.FLOODING_ENTRY then
                self.homing_cone_active = true
                self.state = DryDock.STATES.OPEN_HOMING
            else
                self.docked_vehicle_id = nil
                self.state = DryDock.STATES.RELEASING
                self.cycle_timer = 1.5
            end
        end
    elseif self.state == DryDock.STATES.RELEASING then
        self.cycle_timer = math.max(0.0, self.cycle_timer - dt)
        if self.cycle_timer <= 0.0 and self:advance_belly(false,dt) then
            self.belly_doors_open = false
            self.state = DryDock.STATES.DRAINING_EMPTY
            self.cycle_timer = self.cycle_duration
        end
    elseif self.state == DryDock.STATES.CLOSING_TO_DRY then
        if self:advance_belly(false,dt) then
            self.belly_doors_open = false
            self.state = drain_state(self)
            self.cycle_timer = self.cycle_duration
        end
    elseif self.state == DryDock.STATES.DRAINING_TO_DRY or self.state == DryDock.STATES.DRAINING_EMPTY then
        ops_load = advance_pump(self, dt)
        if not ops_load then return end
        self.water_level = self.cycle_timer / self.cycle_duration
        if self.cycle_timer <= 0.0 then
            self.water_level = 0.0
            self.empty_drain_pending = false
            self.empty_drain_status = nil
            local next_state = self.state == DryDock.STATES.DRAINING_TO_DRY
                and DryDock.STATES.DOCKED_DRY or DryDock.STATES.DRY_EMPTY
            if self.native_air_check and self.flood_gate_ready then
                self.pending_dry_state = next_state
                self.state = DryDock.STATES.WAITING_FOR_NATIVE_AIR
            else
                self.state = next_state
                self.bulkhead_56_locked = false
                self.crossover_deployed = true
            end
        end
    elseif self.state == DryDock.STATES.DOCKED_DRY then
        local service_rate = self.pms.has_cogeneration_upgrade and 90.0 or 55.0
        local charge_rate = service_rate * 0.25
        local repair_rate = 12.0
        local remaining = math.max((100.0 - self.docked_vehicle_charge_pct) / charge_rate,
            (100.0 - self.docked_vehicle_health_pct) / repair_rate)
        if remaining > 0.0 then
            local service_time = math.min(dt, remaining)
            local load = service_rate * (service_time / dt)
            if self.pms:can_supply_load("drydock_ops", load, dt) then
                ops_load = load
                self:set_interlock_status(nil)
                self.docked_vehicle_charge_pct = math.min(100.0, self.docked_vehicle_charge_pct + charge_rate * service_time)
                self.docked_vehicle_health_pct = math.min(100.0, self.docked_vehicle_health_pct + repair_rate * service_time)
            else
                self:set_interlock_status("Pausing umbilical service: insufficient power")
            end
        end
    end

    self.pms:set_load("drydock_ops", ops_load)
end

function DryDock:get_telemetry()
    return {
        state = self.state,
        water_level = self.water_level,
        belly_doors_open = self.belly_doors_open,
        homing_cone_active = self.homing_cone_active,
        crossover_deployed = self.crossover_deployed,
        bulkhead_56_locked = self.bulkhead_56_locked,
        securing_bulkhead = self.pending_flood_state ~= nil,
        interlock_status = self:belly_pause_message() or self.empty_drain_status or self.interlock_status,
        belly_sweep_blocker = self.belly_sweep_blocker,
        docked_vehicle = self.docked_vehicle_id,
        docked_charge_pct = self.docked_vehicle_charge_pct,
        docked_health_pct = self.docked_vehicle_health_pct,
        docked_module = self.docked_module_type,
        spare_rack_module = self.spare_rack_module_type,
    }
end

return DryDock
