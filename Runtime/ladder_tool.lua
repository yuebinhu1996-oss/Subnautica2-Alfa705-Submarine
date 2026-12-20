local LadderTool = {}

local fixed = {INT_LAD1=true, INT_LAD3=true, INT_LAD4=true}

local function name(object)
    return object and object:IsValid() and object:GetFullName() or nil
end

local function read(pawn)
    local toolbar = pawn.ToolbarComponent
    local animation = pawn.BPC_CharacterAnimationComponent
    local slot = toolbar:GetEquippedSlot()
    return {
        slot=slot,
        tool=name(animation.CurrentTool),
        equipped=animation.bIsEquipped,
        busy=animation.bIsHolstering~=false or animation.bGAHolstering~=false,
    }
end

local function update(state, at, target)
    if not fixed[state.station] then return end
    if state.ladder_tool then
        local current = read(state.pawn)
        local previous = state.ladder_tool
        local same_tool = current.tool==previous.tool or current.tool==nil
        if current.slot==-1 and same_tool then
            if not current.busy and current.equipped==false then previous.empty = true end
        elseif current.slot~=previous.slot or not same_tool or previous.empty then
            state.ladder_tool = nil
        end
        return
    end

    if state.ladder_tool_attempted or math.abs(target.Z-at.Z)<=25
        or math.abs(target.X-at.X)>18 or math.abs(target.Y-at.Y)>18 then return end
    state.ladder_tool_attempted = true
    local current = read(state.pawn)
    if type(current.slot)~="number" or current.slot<0 or not current.tool or current.busy
        or current.equipped~=true then return end
    state.ladder_tool = current
    state.pawn:HolsterCurrentToolImmediate()
end

function LadderTool.update(state, at, target)
    local ok, detail = pcall(update,state,at,target)
    if not ok then
        state.ladder_tool_attempted = true
        print("[ALFA-LADDER] Tool handling unavailable: " .. tostring(detail))
    end
end

local function restore(state)
    local previous = state.ladder_tool
    state.ladder_tool = nil
    if not previous or name(state.pc.Pawn)~=name(state.pawn) or not name(state.pawn) then return end
    local current = read(state.pawn)
    if current.slot==-1 and current.equipped==false and not current.busy
        and current.tool==previous.tool then
        state.pawn:EquipLastToolImmediate()
    end
end

function LadderTool.restore(state)
    local ok, detail = pcall(restore,state)
    if not ok then print("[ALFA-LADDER] Tool restore unavailable: " .. tostring(detail)) end
end

return LadderTool
