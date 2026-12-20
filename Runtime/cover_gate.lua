local Gate = {}

-- All callbacks are polled readbacks from the active hull. Missing confirmation
-- keeps the request blocked. Timers never substitute for an end stop.
function Gate.sail(open, opening_clear, at_open_stop, crossing_clear)
    if open then
        if not opening_clear then return "hold" end
        if not at_open_stop then return "open" end
        return "cross"
    end
    if not crossing_clear then return "hold" end
    return "close"
end

function Gate.port(requested, actual, at_open_stop, tube_clear)
    if type(requested) ~= "number" or requested % 1 ~= 0 or requested < 1 or requested > 4 then
        return "hold"
    end
    if actual ~= requested then return "hold" end
    if not at_open_stop then return "open" end
    if not tube_clear then return "hold" end
    return "release"
end

function Gate.drydock(request_open, ready, both_open, both_closed, dogs_retracted, dogs_seated, sweep_clear)
    if request_open then
        if not ready or not sweep_clear then return "hold" end
        if not dogs_retracted then
            if both_closed then return "retract" end
            return "hold"
        end
        if not both_open then return "open" end
        return "transfer"
    end
    if not both_closed then
        if not dogs_retracted or not sweep_clear then return "hold" end
        return "close"
    end
    if not dogs_seated then return sweep_clear and "seat" or "hold" end
    return "drain"
end

return Gate

