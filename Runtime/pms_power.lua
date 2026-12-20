-- ALFA-705 Power Management System (PMS)
-- Strict 1:1 implementation of MASTER_PLAN_SN2.md Section 4:
--   - Comp 5 Liquid-Metal Fast Reactor (ZERO blue glow): 120 E/s rated (160 E/s upgraded)
--   - Thermal Vent Waste-Heat Recovery: +30 E/s (+50 E/s upgraded)
--   - 4x Fuel Rods: 20,000 E each (80,000 E total), consumed proportional to actual drawn energy
--   - Keel Giant Battery Array: 12,000 E total buffer, float charge +40 E/s (+65 E/s upgraded)
--   - [X] Silent Running: Reactor shuts down to 0 E/s, 100% pure battery drive

local PMS = {}
PMS.__index = PMS

function PMS.new()
    local self = setmetatable({}, PMS)

    -- Upgrades
    self.has_cogeneration_upgrade = false -- Liquid-Metal Waste-Heat Cogeneration & Supercharge module

    -- Reactor state
    self.fuel_rods = { 20000.0, 20000.0, 20000.0, 20000.0 } -- 4 slots x 20,000 E
    self.fuel_rod_max = 20000.0
    self.in_thermal_vent = false
    self.silent_running = false

    -- Keel giant battery bank
    self.battery_max = 12000.0
    self.battery_energy = 12000.0

    -- Continuous load channels (E/s)
    self.loads = {
        life_support = 4.0,     -- 4 E/s normal, 2 E/s silent
        propulsion = 0.0,       -- 0 / 18 / 48 / 105 / 260 E/s
        hover_anchor = 0.0,     -- 8 E/s depth-hold, 15-35 E/s current anchor
        shield = 0.0,           -- 95 E/s when active
        scanner_table = 0.0,    -- 12 E/s when active
        native_scanner = 0.0,   -- Original C3 resource scanner
        ext_cameras = 0.0,      -- 3 E/s when viewing
        logistics_prod = 0.0,   -- 8 E/s KUKA + 15 E/s per fabricator
        drydock_ops = 0.0,      -- 30 E/s flood/drain, 55/90 E/s charge, 80 E/s build
    }

    -- Live telemetry (updated every tick)
    self.last_reactor_cap = 120.0
    self.last_reactor_output = 0.0
    self.last_total_load = 4.0
    self.last_battery_net = 0.0 -- positive = charging, negative = peak-shaving discharge
    self.power_depleted = false

    return self
end

function PMS:get_total_fuel()
    local sum = 0.0
    for i = 1, 4 do
        sum = sum + math.max(0.0, self.fuel_rods[i] or 0.0)
    end
    return sum
end

function PMS:get_reactor_max_output()
    if self.silent_running then
        return 0.0
    end
    if self:get_total_fuel() <= 0.0 then
        return 0.0
    end
    local base = self.has_cogeneration_upgrade and 160.0 or 120.0
    local thermal = 0.0
    if self.in_thermal_vent then
        thermal = self.has_cogeneration_upgrade and 50.0 or 30.0
    end
    return base + thermal
end

function PMS:get_float_charge_cap()
    return self.has_cogeneration_upgrade and 65.0 or 40.0
end

function PMS:set_silent_running(enabled)
    self.silent_running = enabled and true or false
    self.loads.life_support = self.silent_running and 2.0 or 4.0
end

function PMS:toggle_silent_running()
    self:set_silent_running(not self.silent_running)
    return self.silent_running
end

function PMS:set_load(channel, watts)
    if self.loads[channel] ~= nil then
        self.loads[channel] = math.max(0.0, watts)
    end
end

function PMS:get_total_load()
    local total = 0.0
    for _, v in pairs(self.loads) do
        total = total + v
    end
    return total
end

function PMS:_consume_fuel(energy_e)
    if energy_e <= 0.0 then return 0.0 end
    local remaining = energy_e
    for i = 1, 4 do
        if self.fuel_rods[i] > 0.0 and remaining > 0.0 then
            local take = math.min(self.fuel_rods[i], remaining)
            self.fuel_rods[i] = self.fuel_rods[i] - take
            remaining = remaining - take
        end
    end
    return energy_e - remaining
end

-- One-shot consumers draw directly from the battery; timed loads use set_load.
function PMS:try_consume_instant(amount_e)
    if amount_e <= 0.0 then return true end
    if self.battery_energy >= amount_e then
        self.battery_energy = self.battery_energy - amount_e
        return true
    end
    return false
end

function PMS:replace_fuel_rod(slot_index)
    if slot_index < 1 or slot_index > 4 then return false end
    self.fuel_rods[slot_index] = self.fuel_rod_max
    return true
end

local ENERGY_ROUNDING_EPSILON = 1e-8

function PMS:_reactor_limits(dt)
    local fuel = self:get_total_fuel()
    local rated_cap = self:get_reactor_max_output()
    local thermal_free = rated_cap > 0.0 and self.in_thermal_vent
        and (self.has_cogeneration_upgrade and 50.0 or 30.0) or 0.0
    return math.min(rated_cap, thermal_free + fuel / dt), thermal_free, rated_cap
end

function PMS:can_supply_load(channel, rate, dt)
    if dt <= 0 then return false end
    local other_load = self:get_total_load() - (self.loads[channel] or 0.0)
    local reactor_cap = self:_reactor_limits(dt)
    local battery_needed = math.max(0.0, other_load + rate - reactor_cap) * dt
    return battery_needed <= self.battery_energy + ENERGY_ROUNDING_EPSILON
end

function PMS:tick(dt)
    if dt <= 0.0 then return end

    local total_load = self:get_total_load()
    local reactor_cap, thermal_free, rated_cap = self:_reactor_limits(dt)
    local float_cap = self:get_float_charge_cap()

    local reactor_out = 0.0
    local battery_net = 0.0 -- E/s

    if reactor_cap >= total_load then
        -- Reactor covers all loads; surplus float-charges keel 4680 battery array
        local surplus = reactor_cap - total_load
        local charge_rate = 0.0
        if not self.silent_running and self.battery_energy < self.battery_max then
            local max_needed_rate = (self.battery_max - self.battery_energy) / dt
            charge_rate = math.min(surplus, float_cap, max_needed_rate)
        end
        reactor_out = total_load + charge_rate

        self.battery_energy = math.min(self.battery_max, self.battery_energy + charge_rate * dt)
        battery_net = charge_rate
        self.power_depleted = false
    else
        -- Peak-shaving: Reactor at max cap, battery supplies the deficit!
        reactor_out = reactor_cap

        local deficit = total_load - reactor_out
        local needed_e = deficit * dt
        if needed_e <= self.battery_energy + ENERGY_ROUNDING_EPSILON then
            local consumed = math.min(self.battery_energy, needed_e)
            self.battery_energy = self.battery_energy - consumed
            battery_net = -consumed / dt
            self.power_depleted = false
        else
            local actual_rate = self.battery_energy / dt
            self.battery_energy = 0.0
            battery_net = -actual_rate
            self.power_depleted = true
        end
    end

    -- Settle rod energy once and use the actual decrement for diagnostics.
    local fuel_used = self:_consume_fuel(math.max(0.0, reactor_out - thermal_free) * dt)
    local served = math.min(total_load, math.max(0.0, reactor_out - battery_net))
    self.last_load_served = served
    self.last_load_unmet = total_load - served
    self.last_fuel_burn = fuel_used / dt
    self.last_reactor_cap = rated_cap
    self.last_reactor_output = reactor_out
    self.last_total_load = total_load
    self.last_battery_net = battery_net
end

function PMS:get_telemetry()
    return {
        silent_running = self.silent_running,
        reactor_cap_es = self.last_reactor_cap,
        reactor_output_es = self.last_reactor_output,
        total_load_es = self.last_total_load,
        load_served_es = self.last_load_served,
        load_unmet_es = self.last_load_unmet,
        fuel_burn_es = self.last_fuel_burn,
        battery_energy = self.battery_energy,
        battery_max = self.battery_max,
        battery_soc_pct = (self.battery_energy / self.battery_max) * 100.0,
        battery_net_es = self.last_battery_net,
        fuel_total_e = self:get_total_fuel(),
        fuel_rods = { self.fuel_rods[1], self.fuel_rods[2], self.fuel_rods[3], self.fuel_rods[4] },
        power_depleted = self.power_depleted,
    }
end

return PMS

