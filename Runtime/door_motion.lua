local DoorMotion = {}

-- Cooked leaf pivots identify instances. The trigger is the authored walk-through
-- center, never the hinge. All positions are in hull-local centimeters.
local thresholds={
    {814,66.8,119.7,800,0,115},
    {1614,66.8,119.7,1600,0,115},
    {1615.5,77,-211,1600,0,-145},
    {2415.5,77,49,2400,0,115},
    {2415.5,77,-211,2400,0,-145},
    {4014,-170.2,115.4,4000,-235,115},
    {4015.5,-191.64,-216.72,4000,-244,-145},
    {4015.5,296.36,-216.72,4000,244,-145},
    {4814,66.8,119.7,4800,0,115},
    {4815.5,-57.33,-214.08,4800,-112,-145},
    {4815.5,166.67,-214.08,4800,112,-145},
}

function DoorMotion.approach(pivot)
    for _,row in ipairs(thresholds) do
        if math.abs(pivot.X-row[1])<3 and math.abs(pivot.Y-row[2])<3 and math.abs(pivot.Z-row[3])<3 then
            return {X=row[4],Y=row[5],Z=row[6]}
        end
    end
end

-- The normal simulation tick is 50 ms. A delayed callback must not skip
-- the visible motion or its collision states to catch up with wall time.
function DoorMotion.step(current,target,rate,dt)
    local advance=rate*math.max(0,math.min(0.05,dt))
    if current<target then return math.min(current+advance,target) end
    return math.max(current-advance,target)
end

return DoorMotion

