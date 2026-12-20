local Monitor = {}
local LOW_BATTERY_PCT = 10.0

local function measurable(value)
    return type(value) == "number" and value >= 0 and value < math.huge
end

local function energy(value)
    if not measurable(value) then return "N/A" end
    if value == 0 then return "0" end
    if value < .01 then return "<0.01" end
    if value < 10 then return string.format("%.2f",value) end
    return string.format("%.0f",value)
end

local function battery_pct(power)
    return measurable(power.battery_soc_pct) and energy(power.battery_soc_pct) .. "%" or "N/A"
end

local function rod_percent(value,capacity)
    if not measurable(value) or not measurable(capacity) or capacity <= 0 then return "-" end
    if value > 0 and 100*value/capacity < 1 then return "<1" end
    return string.format("%.0f",100*value/capacity)
end

local function reserve_status(power)
    if power.power_depleted == true then return "POWER SHORTFALL" end
    if measurable(power.battery_soc_pct) and power.battery_soc_pct <= LOW_BATTERY_PCT then
        return "LOW BAT"
    end
end

local function recovery_advice(power)
    if not reserve_status(power) then return "" end
    if power.silent_running == true and measurable(power.fuel_total_e) and power.fuel_total_e > 0 then
        return " | Exit silent mode at aft console to restart reactor"
    end
    if power.fuel_total_e == 0 then return " | Reactor fuel empty. Reduce electrical demand" end
    return " | Reduce electrical demand"
end

function Monitor.aft_readout(power)
    local warning = reserve_status(power)
    if warning then return warning .. " / BAT " .. battery_pct(power) end
    if power.silent_running == true then return "CORE SILENT / BAT " .. battery_pct(power) end
    if power.fuel_total_e == 0 and power.reactor_output_es == 0 then return "CORE NO FUEL" end
    return "CORE " .. energy(power.reactor_output_es) .. " E/S"
end

function Monitor.silent_acknowledgement(power)
    local prefix = power.silent_running == true and "Silent mode selected"
        or "Silent mode released. Reactor output updates with PMS"
    return prefix .. " / BAT " .. battery_pct(power) .. recovery_advice(power)
end

function Monitor.silent_notice(power)
    local soc=power.battery_soc_pct
    local battery=battery_pct(power)
    if measurable(soc) and soc>0 and soc<1 then battery="<1%" end
    if not power.silent_running then return "Reactor restart requested | BAT "..battery end
    if soc==0 then return "Silent mode | Keel battery 0%" end
    return "Silent mode | Battery only | BAT "..battery
end

function Monitor.next_page(page)
    if page==1 then return 2 end
    if page==2 then return 3 end
    if page==3 then return 4 end
    return 1
end

function Monitor.readout(page,power,rod_max)
    if page==4 then
        local served = energy(power.load_served_es)
        local unmet = energy(power.load_unmet_es)
        local burn = energy(power.fuel_burn_es)
        return "UNMET " .. unmet .. " E/S",
            string.format("Served %s E/s | Unmet %s E/s | Fuel burn %s E/s%s",
                served, unmet, burn, recovery_advice(power))
    elseif page==2 then
        local remaining = energy(power.fuel_total_e)
        return "FUEL " .. remaining .. " E","Reactor fuel remaining " .. remaining .. " E" .. recovery_advice(power)
    elseif page==3 then
        local rods,percentages,units=power.fuel_rods or {},{},{}
        for i=1,4 do
            percentages[i]=rod_percent(rods[i],rod_max)
            units[i]=energy(rods[i])
        end
        return "RODS " .. table.concat(percentages,"/") .. "%","Fuel rods 1-4 | " .. table.concat(units," / ") .. " E" .. recovery_advice(power)
    end
    local net = power.battery_net_es
    local balance = (type(net)=="number" and measurable(math.abs(net)))
        and string.format("%+.1f E/s",net) or "N/A"
    local compact = reserve_status(power)
    if compact == "LOW BAT" then compact = compact .. " " .. battery_pct(power) end
    if not compact then
        compact = power.silent_running == true and "CORE SILENT" or Monitor.aft_readout(power)
    end
    return compact,
        string.format("Core %s/%s E/s | Load %s E/s | Battery %s (%s)%s",
            energy(power.reactor_output_es),energy(power.reactor_cap_es),energy(power.total_load_es),
            battery_pct(power),balance,recovery_advice(power))
end

return Monitor


