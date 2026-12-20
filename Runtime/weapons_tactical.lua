-- ALFA-705 Weapons, Defenses & Tactical Systems
-- Comp 2: 4x external tubes + 4x8 revolver racks = 36 heavy torpedoes + Acoustic Relay Buoys
-- Comp 3 Sail: 5x VLS decoy/micro-buoy cells ([J] launch, exterior manual reload)
-- Hull: [K] Conformal Energy Shield (95 E/s, +180 E impact), [G] Active Phased-Array Sonar (35 E)

local Weapons = {}
Weapons.__index = Weapons

Weapons.TORPEDO_TYPES = { "VORTEX", "GAS", "CONCUSSION", "ARMOR_PIERCING", "ACOUSTIC_RELAY_BUOY" }

function Weapons.new(pms)
    local self = setmetatable({}, Weapons)
    self.pms = pms

    -- 36 torpedoes total (4 tubes preloaded + 32 in 4x8 revolvers)
    self.ammo_counts = {
        VORTEX = 10,
        GAS = 8,
        CONCUSSION = 8,
        ARMOR_PIERCING = 6,
        ACOUSTIC_RELAY_BUOY = 4,
    }
    self.selected_type_idx = 1
    self.lock_progress = 0.0
    self.lock_time_required = 0.9 -- 0.9s semi-active sonar lock

    -- 5x Sail VLS cells
    self.vls_loaded = 5
    self.vls_capacity = 5

    -- Conformal Energy Shield ([K])
    self.shield_active = false

    -- Active Sonar ([G])
    self.sonar_cooldown = 0.0
    self.sonar_cooldown_max = 4.0

    -- Deployed Acoustic Relay Buoys (500m remote scanner uplink)
    self.deployed_buoys = {}

    return self
end

function Weapons:cycle_torpedo_type()
    self.selected_type_idx = (self.selected_type_idx % #Weapons.TORPEDO_TYPES) + 1
    return Weapons.TORPEDO_TYPES[self.selected_type_idx]
end

function Weapons:get_selected_type()
    return Weapons.TORPEDO_TYPES[self.selected_type_idx]
end

function Weapons:fire_torpedo(salvo_count, deploy_pos)
    salvo_count = salvo_count or 1
    local ttype = self:get_selected_type()
    local fired = 0
    for _ = 1, salvo_count do
        if (self.ammo_counts[ttype] or 0) <= 0 then break end
        if not self.pms:try_consume_instant(25.0) then break end
        self.ammo_counts[ttype] = self.ammo_counts[ttype] - 1
        fired = fired + 1
        if ttype == "ACOUSTIC_RELAY_BUOY" then
            table.insert(self.deployed_buoys, {
                id = #self.deployed_buoys + 1,
                pos = deploy_pos or { X = 0, Y = 0, Z = 0 },
                range_m = 500.0,
            })
        end
    end
    return fired, ttype
end

function Weapons:launch_vls_decoy()
    if self.vls_loaded <= 0 then return false, "VLS empty (swim to Sail dorsal to reload)" end
    if not self.pms:try_consume_instant(15.0) then return false, "Insufficient battery (15 E)" end
    self.vls_loaded = self.vls_loaded - 1
    return true, self.vls_loaded
end

function Weapons:reload_vls_cell_exterior()
    if self.vls_loaded >= self.vls_capacity then return false end
    self.vls_loaded = self.vls_loaded + 1
    return true, self.vls_loaded
end

function Weapons:toggle_shield()
    if not self.shield_active and self.pms.power_depleted then
        return false
    end
    self.shield_active = not self.shield_active
    self.pms:set_load("shield", self.shield_active and 95.0 or 0.0)
    return self.shield_active
end

function Weapons:on_leviathan_impact()
    if not self.shield_active then return false end
    if self.pms:try_consume_instant(180.0) then
        return true -- Absorbed by conformal shield
    end
    self.shield_active = false
    self.pms:set_load("shield", 0.0)
    return false
end

function Weapons:pulse_active_sonar()
    if self.sonar_cooldown > 0.0 then return false, "Sonar recharging" end
    if not self.pms:try_consume_instant(35.0) then return false, "Insufficient battery (35 E)" end
    self.sonar_cooldown = self.sonar_cooldown_max
    return true
end

function Weapons:tick(dt)
    if dt <= 0.0 then return end
    if self.sonar_cooldown > 0.0 then
        self.sonar_cooldown = math.max(0.0, self.sonar_cooldown - dt)
    end
    if self.shield_active and self.pms.power_depleted then
        self.shield_active = false
        self.pms:set_load("shield", 0.0)
    end
end

function Weapons:get_telemetry()
    local total_ammo = 0
    for _, v in pairs(self.ammo_counts) do total_ammo = total_ammo + v end
    return {
        selected_type = self:get_selected_type(),
        selected_count = self.ammo_counts[self:get_selected_type()] or 0,
        total_torpedoes = total_ammo,
        vls_loaded = self.vls_loaded,
        vls_capacity = self.vls_capacity,
        shield_active = self.shield_active,
        sonar_cooldown = self.sonar_cooldown,
        deployed_buoy_count = #self.deployed_buoys,
    }
end

return Weapons
