-- ALFA-705 Comp 3 Tactical Scanner, NEON-CAT AI Core, Leviathan Compass,
-- 8-Slot Upgrade Console & Comp 1 3-Way Exterior Night-Vision Cameras ([V])

local Terrain = require("scanner_terrain")
local Signals = require("scanner_native_signals")
local SCAN_PERIOD_S = 1.0
local SCAN_LOAD_ES = 12.0
local CONTACT_MAX_AGE_S = 2.5
local atan2 = math.atan2 or math.atan

local function object_name(object)
    local ok, name = pcall(function()
        if object and object:IsValid() then return object:GetFullName() end
    end)
    if ok and type(name) == "string" and name ~= "" then return name end
end

local function native_address(object)
    local ok,address = pcall(function()
        if object and object:IsValid() then return object:GetAddress() end
    end)
    if ok and type(address) == "number" and address > 0 then return address end
end

local function finite(number)
    return type(number) == "number" and number == number and math.abs(number) < math.huge
end

local function location(actor)
    local ok, x, y, z = pcall(function()
        local value = actor:K2_GetActorLocation()
        return value.X, value.Y, value.Z
    end)
    if ok and finite(x) and finite(y) and finite(z) then return {X=x,Y=y,Z=z} end
end

local function scanner_time(world)
    local ok,value=pcall(function()
        return StaticFindObject("/Script/Engine.Default__KismetSystemLibrary"):GetGameTimeInSeconds(world)
    end)
    if ok and finite(value) and value>=0 then return value end
end

local TacticalOps = {}
TacticalOps.__index = TacticalOps

TacticalOps.CAMERA_NAMES = {
    [1] = "BOW_CHIN_GIMBAL",
    [2] = "SAIL_MAST_OPTICS",
    [3] = "STERN_PUMPJET_CAM",
}

TacticalOps.EXCLUSIVE_UPGRADES = {
    SUPERCAV_OVERDRIVE = "Magnetohydrodynamic Supercavitation Overdrive",
    ANECHOIC_STEALTH   = "705 Composite Anechoic Tiles & LPI Sonar",
    WASTE_HEAT_COGEN   = "Liquid-Metal Waste-Heat Cogeneration & DryDock Supercharge",
}

function TacticalOps.new(pms, weapons)
    local self = setmetatable({}, TacticalOps)
    self.pms = pms
    self.weapons = weapons

    -- Comp 3 Large Scanner Table (500m range + deployed Acoustic Relay Buoys)
    self.scanner_active = false
    self.scanner_range_m = 500.0
    self.last_scan_contacts = {}
    self.scan_status = "OFF"
    self.scan_elapsed_s = SCAN_PERIOD_S

    -- Comp 1 3-Way Exterior Cameras ([V], [N] Night-Vision, [M] Recon Beacon, 1.0x-3.0x Zoom)
    self.ext_cam_active = false
    self.ext_cam_index = 1
    self.ext_cam_zoom = 1.0
    self.night_vision = false
    self.recon_beacons = {}

    -- Comp 3 8-Slot Upgrade Module Console
    self.upgrade_slots = {
        [1] = "DEPTH_MK3_1700M",
        [2] = "EFFICIENCY_MODULE",
        [3] = TacticalOps.EXCLUSIVE_UPGRADES.SUPERCAV_OVERDRIVE,
        [4] = TacticalOps.EXCLUSIVE_UPGRADES.ANECHOIC_STEALTH,
        [5] = TacticalOps.EXCLUSIVE_UPGRADES.WASTE_HEAT_COGEN,
        [6] = nil,
        [7] = nil,
        [8] = nil,
    }
    -- Sync cogeneration upgrade to PMS
    self:_sync_upgrades()

    -- Comp 3 NEON-CAT / ALFA-AI Core subtitle log
    self.ai_name = "NEON-CAT / ALFA-AI"
    self.last_subtitle = ""

    return self
end

function TacticalOps:_sync_upgrades()
    local has_cogen = false
    for i = 1, 8 do
        if self.upgrade_slots[i] == TacticalOps.EXCLUSIVE_UPGRADES.WASTE_HEAT_COGEN then
            has_cogen = true
        end
    end
    self.pms.has_cogeneration_upgrade = has_cogen
end

function TacticalOps:set_scan_status(status)
    self.scan_status = status
    self.nearest_scan_contact, self.scan_sample_time = nil, nil
    self.last_scan_contacts = {}
    self.terrain_cells, self.terrain_sample_time, self.terrain_origin = nil,nil,nil
    self.terrain_work=nil
    self.terrain_transform=nil
    self.resource_signals,self.resource_status,self.resource_filter=nil,"NO DATA","ALL"
end

function TacticalOps:stop_scanner(status)
    self.scanner_active, self.scanner_hull, self.scanner_world = false, nil, nil
    self:set_scan_status(status or "OFF")
    self.pms:set_load("scanner_table", 0.0)
end

function TacticalOps:toggle_scanner(hull)
    if self.scanner_active then
        self:stop_scanner()
        return false
    end
    local ok, world = pcall(function() return native_address(hull:GetWorld()) end)
    if not native_address(hull) or not ok or not world then
        self:stop_scanner("NO DATA")
        return false
    end
    self.scanner_active, self.scanner_hull, self.scanner_world = true, hull, world
    self:set_scan_status("ACQUIRING")
    return true
end

function TacticalOps:prepare_scanner(dt, hull)
    self.scan_elapsed_s = math.min(SCAN_PERIOD_S, self.scan_elapsed_s + dt)
    if not self.scanner_active then return end
    if hull ~= self.scanner_hull or not object_name(hull) then
        self:stop_scanner("NO DATA")
        return
    end
    if not self.pms:can_supply_load("scanner_table", SCAN_LOAD_ES, dt) then
        self.pms:set_load("scanner_table", 0.0)
        self:set_scan_status("NO POWER")
        return
    end
    self.pms:set_load("scanner_table", SCAN_LOAD_ES)
end

function TacticalOps:refresh_camera_load()
    self.pms:set_load("ext_cameras", (self.ext_cam_active or self.rear_pip_active) and 3.0 or 0.0)
end

function TacticalOps:set_rear_pip(active)
    if self.rear_pip_active==active then return end
    self.rear_pip_active=active
    self:refresh_camera_load()
end

function TacticalOps:cycle_ext_camera()
    if not self.ext_cam_active then
        self.ext_cam_active = true
        self.ext_cam_index = 1
    else
        self.ext_cam_index = self.ext_cam_index + 1
        if self.ext_cam_index > 3 then
            self.ext_cam_active = false
            self.ext_cam_index = 1
        end
    end
    self:refresh_camera_load()
    return self.ext_cam_active, TacticalOps.CAMERA_NAMES[self.ext_cam_index]
end

function TacticalOps:toggle_night_vision()
    self.night_vision = not self.night_vision
    return self.night_vision
end

function TacticalOps:cycle_cam_zoom()
    self.ext_cam_zoom = (self.ext_cam_zoom >= 3.0) and 1.0 or (self.ext_cam_zoom + 1.0)
    return self.ext_cam_zoom
end

function TacticalOps:drop_recon_beacon(world_pos, label)
    local b = {
        id = #self.recon_beacons + 1,
        pos = world_pos or { X = 0, Y = 0, Z = 0 },
        label = label or ("RECON_" .. tostring(#self.recon_beacons + 1)),
    }
    table.insert(self.recon_beacons, b)
    return b
end

local native_contacts = {
    ["/Game/Blueprints/AI/Agents/LargeCreature004_Marrowbreach/BP_Marrowbreach.BP_Marrowbreach_C"] = true,
    ["/Game/Blueprints/AI/Agents/LargeCreature001_Hammerhead/BP_Hammerhead.BP_Hammerhead_C"] = true,
    ["/Game/Blueprints/AI/Agents/CollectorLeviathan/BP_CollectorLeviathan.BP_CollectorLeviathan_C"] = true,
    ["/Game/Blueprints/AI/Agents/CollectorLeviathan/BP_CollectorLeviathanNewRig.BP_CollectorLeviathanNewRig_C"] = true,
    ["/Game/Blueprints/AI/Agents/VoidLeviathan/BP_VoidLeviathanChild.BP_VoidLeviathanChild_C"] = true,
}

local function contact(pawn, hull_address, origin, world_address, max_dist_squared)
    local address = native_address(pawn)
    if not address or address == hull_address then return end
    local class = object_name(pawn:GetClass())
    if not class then error("class unavailable") end
    local class_path = class:match("^BlueprintGeneratedClass (.+)$")
    if not class_path then return end
    -- The native Deep Wing instance is recorded. Limit its class to the stock creature asset namespace.
    if not native_contacts[class_path] and not class_path:match(
        "^/Game/Blueprints/AI/Agents/.+/BP_DeepWingLeviathan%.BP_DeepWingLeviathan_C$") then return end
    local pawn_world = native_address(pawn:GetWorld())
    if not pawn_world then error("world unavailable") end
    if pawn_world ~= world_address then return end
    local pos = location(pawn)
    if not pos then error("location unavailable") end
    local dx,dy,dz = pos.X-origin.X,pos.Y-origin.Y,pos.Z-origin.Z
    local dist_squared = dx*dx + dy*dy + dz*dz
    if dist_squared > max_dist_squared then return end
    return {
        name = class_path:match("%.([%w_]+)$"),
        location = pos,
        address = address,
        distance_squared_cm = dist_squared,
        dist_m = math.floor(math.sqrt(dist_squared)/100.0+0.5),
        bearing_deg = math.floor(math.deg(atan2(dy,dx))+0.5),
    }, address
end

local function read_contacts(hull, position, world_address, range_m)
    local pawns = FindAllOf("Pawn")
    local hull_address = native_address(hull)
    if type(pawns) ~= "table" or not hull_address then return end
    local contacts, seen = {}, {}
    local partial,nearest = false,nil
    local max_dist_squared = (range_m * 100.0)^2
    for _, pawn in ipairs(pawns) do
        local ok, item, address = pcall(contact,pawn,hull_address,position,world_address,max_dist_squared)
        if not ok then
            partial = true
        elseif item and not seen[address] then
            seen[address] = true
            contacts[#contacts+1] = item
            if not nearest or item.distance_squared_cm < nearest.distance_squared_cm
                or (item.distance_squared_cm == nearest.distance_squared_cm and address < nearest.address) then
                nearest = item
            end
        end
    end
    return contacts, partial, nearest
end

function TacticalOps:tick_scanner(current_player_world)
    if not self.scanner_active then return end
    local powered = not self.pms.power_depleted and self.pms.loads.scanner_table > 0.0
    if not powered then
        self:set_scan_status("NO POWER")
    elseif self.scan_status == "NO POWER" then
        self:set_scan_status("ACQUIRING")
    end
    if self.scan_elapsed_s < SCAN_PERIOD_S then return end
    self.scan_elapsed_s = 0.0

    local ok, player_world, hull_world, read_world = pcall(function()
        local world=current_player_world()
        return native_address(world),native_address(self.scanner_hull:GetWorld()),world
    end)
    if ok and ((player_world and player_world ~= self.scanner_world) or
        (hull_world and hull_world ~= self.scanner_world)) then
        self:stop_scanner("NO DATA")
        return
    end
    if not powered then return end
    local origin = location(self.scanner_hull)
    if not ok or not player_world or not hull_world or not origin then
        self:set_scan_status("NO DATA")
        return
    end

    local sampled, contacts, partial, nearest = pcall(read_contacts, self.scanner_hull, origin, self.scanner_world, self.scanner_range_m)
    if not sampled or not contacts then
        self:set_scan_status("NO DATA")
        return
    end
    self.last_scan_contacts, self.scan_status = contacts, partial and "PARTIAL" or "TRACKING"
    self.nearest_scan_contact = nearest
    self.scan_sample_time = scanner_time(read_world)
    if not self.scan_sample_time then return end
    if not self.terrain_work and (not self.terrain_sample_time or
        self.scan_sample_time-self.terrain_sample_time>=3) then
        self.terrain_work={row=-2,origin=origin,transform=self.scanner_hull:GetTransform(),cells={}}
    end
    local work=self.terrain_work
    if work then
        local mapped,cells=pcall(Terrain.sample,self.scanner_hull,work.origin,work.row,work.transform)
        if mapped and cells then
            for _,cell in ipairs(cells) do work.cells[#work.cells+1]=cell end
            work.row=work.row+1
            if work.row>2 then
                self.terrain_cells,self.terrain_origin,self.terrain_transform=work.cells,work.origin,work.transform
                self.terrain_sample_time=self.scan_sample_time
                self.terrain_work=nil
                local read,signals,status=pcall(Signals.sample,self.scanner_hull,read_world,self.scanner_range_m,work.transform)
                self.resource_signals=read and signals or nil
                self.resource_status=read and status or "NO DATA"
                local hits=0
                for _,cell in ipairs(work.cells) do if cell.depth then hits=hits+1 end end
                print(string.format("[ALFA-SCANNER] MAP %d/%d world-static hits, resources=%s status=%s",
                    hits,#work.cells,tostring(type(signals)=="table" and #signals or "?"),self.resource_status))
            end
        else
            self.terrain_work=nil
            self.terrain_cells=nil
            self.terrain_sample_time=self.scan_sample_time
        end
    end
end

function TacticalOps:cycle_resource_filter()
    local filters,seen={"ALL"},{ALL=true}
    for _,signal in ipairs(self.resource_signals or {}) do
        if not seen[signal.tag] then
            seen[signal.tag]=true
            filters[#filters+1]=signal.tag
        end
    end
    table.sort(filters,function(a,b)
        if a=="ALL" then return b~="ALL" end
        if b=="ALL" then return false end
        return a<b
    end)
    local index=1
    for i,value in ipairs(filters) do
        if value==self.resource_filter then index=i; break end
    end
    self.resource_filter=filters[index%#filters+1]
    return "MAP FILTER: "..self.resource_filter.." / "..tostring(self.resource_status)
end

function TacticalOps:filtered_resources()
    local signals={}
    for _,signal in ipairs(self.resource_signals or {}) do
        if self.resource_filter=="ALL" or self.resource_filter==signal.tag then
            signals[#signals+1]=signal
        end
    end
    return signals
end

function TacticalOps:scanner_map_readout()
    local sonar=self:scanner_readout()
    if not self.scanner_active then return sonar.."\nF: SCAN / FILTER" end
    local filter=(self.resource_filter or "ALL"):match("([^.]+)$") or "ALL"
    if #filter>14 then filter=filter:sub(1,14) end
    local count=self.resource_signals and tostring(#self:filtered_resources()) or "?"
    if self.resource_status=="PARTIAL" then count=count.."+" end
    local map=self.terrain_cells and "MAP 400M" or "MAPPING"
    return sonar.."\n"..map.." / "..filter.."\nRESOURCES "..count
end

function TacticalOps:scanner_readout()
    if self.scan_status == "PARTIAL" then
        local count = #self.last_scan_contacts
        return count > 0 and string.format("SONAR %d KNOWN",count) or "SONAR PARTIAL"
    end
    if self.scan_status == "TRACKING" then
        local count = #self.last_scan_contacts
        return string.format("SONAR %d %s", count, count == 1 and "CONTACT" or "CONTACTS")
    end
    return "SONAR " .. self.scan_status
end

local labels = {
    BP_Marrowbreach_C="拆骨鲨",
    BP_Hammerhead_C="Hammerhead",
    BP_CollectorLeviathan_C="Collector",
    BP_CollectorLeviathanNewRig_C="Collector",
    BP_VoidLeviathanChild_C="Void Leviathan",
    BP_DeepWingLeviathan_C="Deep Wing",
}

function TacticalOps:scanner_nearest_contact()
    if not self.scanner_active or (self.scan_status~="TRACKING" and self.scan_status~="PARTIAL")
        or not self.scan_sample_time then return end
    local ok,world=pcall(function() return self.scanner_hull:GetWorld() end)
    if not ok or native_address(world)~=self.scanner_world then return end
    local now=scanner_time(world)
    if not now or now<self.scan_sample_time or now-self.scan_sample_time>CONTACT_MAX_AGE_S then return end
    return self.nearest_scan_contact,true
end

local function telemetry_number(value, suffix)
    return finite(value) and (string.format("%.0f", value) .. (suffix or "")) or "N/A"
end

function TacticalOps:ai_self_check()
    local p = self.pms:get_telemetry()
    local contact,fresh=self:scanner_nearest_contact()
    local state=self:scanner_readout()
    if not fresh and (self.scan_status=="TRACKING" or self.scan_status=="PARTIAL") then state="SONAR NO DATA" end
    self.last_subtitle = string.format(
        "[%s] 核堆 %s/%s E/s | 龙骨电池 %s | %s",
        self.ai_name, telemetry_number(p.reactor_output_es), telemetry_number(p.reactor_cap_es),
        telemetry_number(p.battery_soc_pct, "%"), state
    )
    local notice
    if contact and labels[contact.name] then
        local nearest=self.scan_status=="PARTIAL" and "最近已知" or "最近"
        local detail=string.format("%s %s %d m",nearest,labels[contact.name],contact.dist_m)
        self.last_subtitle=self.last_subtitle.." | "..detail
        notice=detail
    elseif state=="SONAR 0 CONTACTS" then notice="500 m 内无目标"
    elseif self.scan_status=="OFF" then notice="声呐已关闭"
    elseif self.scan_status=="ACQUIRING" then notice="正在扫描"
    elseif self.scan_status=="NO POWER" then notice="声呐无供电"
    elseif self.scan_status=="PARTIAL" and fresh then notice="部分数据，未确认目标"
    else notice="暂无有效扫描数据" end
    return self.last_subtitle,"NEON-CAT："..notice
end

return TacticalOps








