local Diagnostics = {}

local dock_labels = {
    DRY_EMPTY = "DRY EMPTY",
    FLOODING_ENTRY = "FLOODING",
    OPEN_HOMING = "ENTRY OPEN",
    DRAINING_TO_DRY = "DRAINING",
    CLOSING_TO_DRY = "CLOSING",
    DOCKED_DRY = "DOCKED DRY",
    FLOODING_EXIT = "FLOODING",
    RELEASING = "RELEASING",
    DRAINING_EMPTY = "DRAINING",
    WAITING_FOR_NATIVE_AIR = "WAITING FOR AIR",
}

local function format_number(value, format, multiplier)
    if type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then
        return "N/A"
    end
    return string.format(format, value * (multiplier or 1))
end

function Diagnostics.readout(page, power, dock)
    if page == 2 then
        local water = format_number(dock.water_level, "%.0f%%", 100)
        return "C6 WATER " .. water .. " / " .. (dock_labels[dock.state] or "STATE N/A")
    end
    if page == 3 then
        local guard = "N/A"
        if dock.securing_bulkhead == true then
            guard = "SECURING"
        elseif type(dock.bulkhead_56_locked) == "boolean" then
            guard = dock.bulkhead_56_locked and "LOCKED" or "UNLOCKED"
        end
        return "C6 BARRIER " .. guard
    end
    local reactor = power.silent_running == true and "CORE SILENT"
        or "CORE " .. format_number(power.reactor_output_es, "%.0f E/S")
    local battery = "BAT " .. format_number(power.battery_soc_pct, "%.0f%%")
    local load = "LOAD " .. format_number(power.total_load_es, "%.0f E/S")
    return reactor .. " / " .. battery .. " / " .. load
end

function Diagnostics.advance(page)
    return page == 2 and 3 or page == 3 and 1 or 2
end

-- Each label is linked to an observed subsystem. Unknown damage/breach state is
-- deliberately not invented from a healthy electrical or mechanical subsystem.
function Diagnostics.sections(alfa,power)
    local dock=alfa.drydock or {}
    local tactical=alfa.tactical or {}
    local pilot=alfa.pilot or {}
    local scan=tactical.scanner_active==true and tactical.scan_status or "OFF"
    local water=format_number(dock.water_level,"%.0f%%",100)
    local ammo=alfa.weapons:get_telemetry()
    local cargo=alfa.logistics:get_telemetry()
    return {
        {text=pilot.active and "C1\nPILOT" or "C1\nIDLE"},
        {text="C2\n"..tostring(ammo.total_torpedoes or "?")},
        {text=scan=="TRACKING" and "C3\nSCAN" or "C3\n"..(scan=="NO POWER" and "LOW" or scan=="ACQUIRING" and "ACQ" or scan=="PARTIAL" and "PART" or scan=="NO DATA" and "N/D" or tostring(scan)),alarm=scan=="NO POWER"},
        {text="C4\n"..tostring(cargo.active_jobs or "?").."J"},
        {text=power.silent_running and "C5\nSILENT" or "C5\n"..format_number(power.reactor_output_es,"%.0fE"),
            alarm=power.silent_running or power.power_depleted},
        {text="C6\n"..water,alarm=(dock.water_level or 0)>.02},
    }
end

return Diagnostics



