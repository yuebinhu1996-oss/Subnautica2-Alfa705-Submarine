-- ALFA-705 6-DOF Vector Pump-Jet Propulsion & Hydrodynamics Controller
-- 6x 360-degree stern vector pump-jets:
--   - Gear 1 (Slow): 18 E/s | Gear 2 (Standard): 48 E/s | Gear 3 (Flank): 105 E/s (disabled in silent)
--   - [LeftShift] Supercavitation Dash: 2.8 s, 260 E/s (auto-exits silent running)
--   - [Z] Depth-Hold (8 E/s) + Dynamic Ocean-Current Hover Anchor (15-35 E/s)
--   - 180-degree reverse water-curtain emergency brake

local Propulsion = {}
Propulsion.__index = Propulsion

Propulsion.GEARS = {
    [1] = { name = "SLOW",     max_speed_cms = 650.0,  power_es = 18.0,  noise = 0.20 },
    [2] = { name = "STANDARD", max_speed_cms = 1450.0, power_es = 48.0,  noise = 0.55 },
    [3] = { name = "FLANK",    max_speed_cms = 2400.0, power_es = 105.0, noise = 1.00 },
}

function Propulsion.new(pms)
    local self = setmetatable({}, Propulsion)
    self.pms = pms

    self.gear = 2
    self.depth_hold = false
    self.current_anchor = false
    self.ambient_current_cms = { X = 0.0, Y = 0.0, Z = 0.0 } -- world axes
    self.current_drift_cms = { X = 0.0, Y = 0.0, Z = 0.0 } -- world axes
    self.current_damping = 1.0
    self.motion_heading_rad = 0.0

    -- Supercavitation dash state
    self.supercav_active = false
    self.supercav_timer = 0.0
    self.supercav_duration = 2.8
    self.supercav_cooldown = 0.0
    self.supercav_cooldown_max = 12.0
    self.supercav_speed_cms = 4200.0 -- ~42 m/s burst

    -- Reverse curtain state
    self.reverse_curtain_active = false

    -- Velocity & attitude state (UE5 cm/s and deg/s)
    self.vel = { X = 0.0, Y = 0.0, Z = 0.0 }
    self.yaw_rate = 0.0
    self.pitch_trim_deg = 0.0

    -- Control inputs (-1..1)
    self.input = { forward = 0.0, strafe = 0.0, vertical = 0.0, yaw = 0.0 }

    return self
end

function Propulsion:set_gear(g)
    if g < 1 then g = 1 elseif g > 3 then g = 3 end
    if self.pms.silent_running and g == 3 then
        g = 2 -- Flank disabled in silent running
    end
    self.gear = g
    return self.gear
end

function Propulsion:toggle_depth_hold()
    self.depth_hold = not self.depth_hold
    return self.depth_hold
end

function Propulsion:toggle_current_anchor()
    self.current_anchor = not self.current_anchor
    return self.current_anchor
end

function Propulsion:trigger_supercavitation(helm_held)
    if self.supercav_active or self.supercav_cooldown > 0.0 then
        return false
    end
    if self.pms.power_depleted then
        return false
    end
    -- Triggering supercavitation automatically exits silent running
    if self.pms.silent_running then
        self.pms:set_silent_running(false)
    end
    self.supercav_active = true
    self.helm_boost = helm_held == true
    self.supercav_timer = self.supercav_duration
    return true
end

function Propulsion:stop_helm_boost(force)
    if self.supercav_active and (force or self.helm_boost) then
        self.supercav_active, self.helm_boost, self.supercav_timer = false, false, 0.0
        self.supercav_cooldown = self.supercav_cooldown_max
    end
end

function Propulsion:set_ambient_current(cx, cy, cz)
    self.ambient_current_cms.X = cx or 0.0
    self.ambient_current_cms.Y = cy or 0.0
    self.ambient_current_cms.Z = cz or 0.0
end

function Propulsion:tick(dt, defer_current_drift)
    if dt <= 0.0 then return end

    -- Clamp gear if silent running was engaged
    if self.pms.silent_running and self.gear == 3 then
        self.gear = 2
    end

    -- Cooldowns & supercavitation timer
    if self.supercav_cooldown > 0.0 then
        self.supercav_cooldown = math.max(0.0, self.supercav_cooldown - dt)
    end
    if self.supercav_active then
        self.supercav_timer = self.supercav_timer - dt
        if self.supercav_timer <= 0.0 or self.pms.power_depleted then
            self.supercav_active = false
            self.supercav_timer = 0.0
            self.supercav_cooldown = self.supercav_cooldown_max
        end
    end

    -- Determine propulsion & hover power loads
    local gear_cfg = Propulsion.GEARS[self.gear]
    local throttle_mag = math.min(1.0, math.sqrt(
        self.input.forward * self.input.forward +
        self.input.strafe * self.input.strafe +
        self.input.vertical * self.input.vertical +
        self.input.yaw * self.input.yaw
    ))

    local prop_load = 0.0
    if self.supercav_active then
        prop_load = 260.0
    elseif throttle_mag > 0.02 then
        prop_load = gear_cfg.power_es * (0.25 + 0.75 * throttle_mag)
    end
    self.pms:set_load("propulsion", prop_load)

    -- Hover / Dynamic Ocean-Current Anchor load
    local cur_mag = math.sqrt(
        self.ambient_current_cms.X ^ 2 +
        self.ambient_current_cms.Y ^ 2 +
        self.ambient_current_cms.Z ^ 2
    )
    local hover_load = 0.0
    if self.current_anchor then
        -- 15 to 35 E/s scaled by ambient ocean current velocity (0..1200 cm/s)
        local t = math.min(1.0, cur_mag / 1200.0)
        hover_load = 15.0 + 20.0 * t
    elseif self.depth_hold then
        hover_load = 8.0
    end
    self.pms:set_load("hover_anchor", hover_load)

    -- Compute target local velocity
    local target_vx, target_vy, target_vz = 0.0, 0.0, 0.0
    if not self.pms.power_depleted then
        if self.supercav_active then
            target_vx = self.supercav_speed_cms
        else
            target_vx = self.input.forward * gear_cfg.max_speed_cms
            target_vy = self.input.strafe * (gear_cfg.max_speed_cms * 0.45)
            target_vz = self.input.vertical * (gear_cfg.max_speed_cms * 0.55)
        end
        self.yaw_rate = self.input.yaw * 28.0 -- deg/s differential vector steering
    else
        self.yaw_rate = 0.0
    end

    -- 180-degree reverse water-curtain trigger
    self.reverse_curtain_active = (self.vel.X > 900.0 and self.input.forward < -0.5)
    local accel = self.reverse_curtain_active and 4.5 or (self.supercav_active and 6.0 or 2.2)
    local alpha = math.min(1.0, accel * dt)

    self.vel.X = self.vel.X + (target_vx - self.vel.X) * alpha
    self.vel.Y = self.vel.Y + (target_vy - self.vel.Y) * alpha
    self.vel.Z = self.vel.Z + (target_vz - self.vel.Z) * alpha

    self.current_damping = 1.0 - alpha
    if not defer_current_drift then
        self:apply_current_drift(dt)
    end
end

function Propulsion:clear_current_drift()
    local drift = self.current_drift_cms
    drift.X, drift.Y, drift.Z = 0.0, 0.0, 0.0
end

-- Keep accumulated current velocity in world coordinates even as the hull turns.
-- Apply the same damping as the original combined velocity update.
function Propulsion:apply_current_drift(dt)
    if dt <= 0.0 then return end
    local current = self.ambient_current_cms
    if (self.current_anchor and not self.pms.power_depleted)
        or (current.X == 0.0 and current.Y == 0.0 and current.Z == 0.0) then
        self:clear_current_drift()
        return
    end
    local drift = self.current_drift_cms
    local scale = dt * 0.35
    drift.X = drift.X * self.current_damping + current.X * scale
    drift.Y = drift.Y * self.current_damping + current.Y * scale
    drift.Z = drift.Z * self.current_damping + current.Z * scale
end

function Propulsion:get_telemetry()
    local drift = self.current_drift_cms
    local c, s = math.cos(self.motion_heading_rad), math.sin(self.motion_heading_rad)
    return {
        gear = self.gear,
        gear_name = Propulsion.GEARS[self.gear].name,
        supercav_active = self.supercav_active,
        supercav_timer = self.supercav_timer,
        supercav_cooldown = self.supercav_cooldown,
        depth_hold = self.depth_hold,
        current_anchor = self.current_anchor,
        reverse_curtain = self.reverse_curtain_active,
        vel_cms = {
            X = self.vel.X - c * drift.X - s * drift.Y,
            Y = self.vel.Y - s * drift.X + c * drift.Y,
            Z = self.vel.Z + drift.Z,
        },
        yaw_rate_dps = self.yaw_rate,
    }
end

return Propulsion
