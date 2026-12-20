-- ALFA-705 Comp 4 KUKA 6-Axis Logistics Warehouse (44 Lockers) & Comp 3 DNA CryoBay
-- Implements MASTER_PLAN_SN2.md Sections 3.3 & 3.4:
--   - 44 high-density cargo lockers (4-3-4 bay cadence: BAY-A / BAY-B / BAY-C), 6 category filters
--   - Ship-wide shared logistics: Comp 3 Fabricator, Comp 6 Vehicle Build Console, Comp 3/4 Free-Build Deck
--   - Golden [Extract Pinned Recipe] one-click material pull
--   - Comp 6 Dry Dock Tadpole cargo & DNA auto-extraction into Comp 4 warehouse / Comp 3 DNA CryoBay
--   - KUKA 6-axis gantry arm power draw (8 E/s active) + parallel ship-wide fabricator production (15 E/s each)

local GANTRY_LOAD_ES = 8.0
local JOB_LOAD_ES = 15.0
local BUILD_TIME_S = 4.0
local TIME_EPSILON_S = 1e-9

local function item_count(value)
    return type(value) == "number" and value > 0 and value < math.huge and value % 1 == 0
end

local Logistics = {}
Logistics.__index = Logistics

Logistics.CATEGORIES = { "MINERALS", "METALS", "ELECTRONICS", "ORGANIC", "AMMO_MODULES", "TOOLS_MISC" }

function Logistics.new(pms)
    local self = setmetatable({}, Logistics)
    self.pms = pms

    self.locker_count = 44
    self.storage = {
        Titanium = 64,
        Quartz = 32,
        Copper = 28,
        Lithium = 24,
        Lead = 20,
        Gold = 18,
        Silver = 16,
        Diamond = 12,
        Magnetite = 14,
        Uraninite = 12,
        Aerogel = 8,
        WiringKit = 10,
        ComputerChip = 8,
        PlasteelIngot = 12,
    }

    -- Comp 3 Lower DNA CryoBay (relocated from Comp 4 per MASTER_PLAN_SN2 v1.1)
    self.dna_cryo_samples = {
        { id = "DNA_DeepWing_01",   species = "DeepWing Leviathan", temp_c = -196.0, intact_pct = 100.0 },
        { id = "DNA_Hammerhead_02", species = "Hammerhead",         temp_c = -196.0, intact_pct = 100.0 },
        { id = "DNA_AnemoneCrab_03",species = "Anemone Crab",       temp_c = -196.0, intact_pct = 100.0 },
    }

    -- KUKA arm & parallel ship-wide production queue
    self.kuka_busy_timer = 0.0
    self.kuka_gantry_x_m = 31.40 -- Authored origin until a live trolley pose is read
    self.kuka_motion_supplied = false
    self.production_queue = {}
    self.next_job_id = 1
    self.completed_jobs = 0
    self.fabrication_paused = false

    return self
end

function Logistics:deposit_item(item_name, count)
    if count == nil then count = 1 end
    if type(item_name) ~= "string" or item_name == "" or not item_count(count) then return nil end
    self.storage[item_name] = (self.storage[item_name] or 0) + count
    self.kuka_busy_timer = math.max(self.kuka_busy_timer, 2.5)
    return self.storage[item_name]
end

function Logistics:extract_pinned_recipe(recipe_name, ingredients)
    if type(recipe_name) ~= "string" or recipe_name == "" or type(ingredients) ~= "table" then
        return false, "Invalid warehouse recipe"
    end
    local reserved = {}
    for mat, qty in pairs(ingredients) do
        if type(mat) ~= "string" or mat == "" or not item_count(qty) then
            return false, "Invalid warehouse ingredient"
        end
        if (self.storage[mat] or 0) < qty then
            return false, string.format("Missing %s (need %d, have %d)", mat, qty, self.storage[mat] or 0)
        end
        reserved[mat] = qty
    end
    for mat, qty in pairs(reserved) do self.storage[mat] = self.storage[mat] - qty end
    local id = self.next_job_id
    self.next_job_id = id + 1
    self.kuka_busy_timer = 3.0
    table.insert(self.production_queue, {id=id, recipe=recipe_name, time_left=BUILD_TIME_S, reserved=reserved})
    return true, recipe_name, id
end

-- Only current, identified jobs with a known reservation can be refunded.
function Logistics:cancel_job(id)
    if not item_count(id) then return false, "Warehouse job not found" end
    for index, job in ipairs(self.production_queue) do
        if job.id == id then
            if type(job.reserved) ~= "table" then return false, "Reservation unavailable" end
            for mat, qty in pairs(job.reserved) do
                self.storage[mat] = (self.storage[mat] or 0) + qty
            end
            table.remove(self.production_queue, index)
            return true, job.recipe
        end
    end
    return false, "Warehouse job not found"
end

function Logistics:auto_unload_tadpole(cargo_table, dna_list)
    local items_moved = 0
    if cargo_table then
        for mat, qty in pairs(cargo_table) do
            if self:deposit_item(mat, qty) then items_moved = items_moved + qty end
        end
    end
    local dna_moved = 0
    if dna_list then
        for _, sample in ipairs(dna_list) do
            table.insert(self.dna_cryo_samples, sample)
            dna_moved = dna_moved + 1
        end
    end
    return items_moved, dna_moved
end

function Logistics:prepare_tick(dt)
    if dt <= 0.0 then return false end
    local load = GANTRY_LOAD_ES * math.min(dt,self.kuka_busy_timer) / dt
    for _, job in ipairs(self.production_queue) do
        load = load + JOB_LOAD_ES * math.min(dt,job.time_left) / dt
    end
    local available = self.pms:can_supply_load("logistics_prod", load, dt)
    self.pms:set_load("logistics_prod", available and load or 0.0)
    return available
end

function Logistics:settle_tick(dt, supplied)
    self.kuka_motion_supplied = dt > 0 and supplied == true
    self.fabrication_paused = #self.production_queue > 0 and not supplied
    if dt <= 0.0 or not supplied then return end

    if self.kuka_busy_timer > 0.0 then
        self.kuka_busy_timer = math.max(0.0, self.kuka_busy_timer - dt)
    end
    for i = #self.production_queue, 1, -1 do
        local job = self.production_queue[i]
        job.time_left = math.max(0.0, job.time_left - dt)
        if job.time_left <= TIME_EPSILON_S and self:deposit_item(job.recipe,1) then
            table.remove(self.production_queue,i)
            self.completed_jobs = self.completed_jobs + 1
        end
    end
end

-- Standalone fixtures advance their model explicitly. Production uses PMS settlement.
function Logistics:tick(dt)
    self:settle_tick(dt,self:prepare_tick(dt))
end

function Logistics:stock_line()
    local stock = self.storage
    return string.format("ALFA stock | Titanium %d | Quartz %d | Copper %d | Magnetite %d",
        stock.Titanium or 0, stock.Quartz or 0, stock.Copper or 0, stock.Magnetite or 0)
end

function Logistics:queue_line(detail)
    local count = #self.production_queue
    if count == 0 then
        return detail and string.format("ALFA queue idle | Completed %d", self.completed_jobs) or "QUEUE IDLE"
    end
    local status = self.fabrication_paused and "PAUSED: POWER" or "RUNNING"
    if not detail then return string.format("JOBS %d / %s", count, status) end
    local next_job = self.production_queue[1]
    for index = 2,count do
        if self.production_queue[index].time_left < next_job.time_left then
            next_job = self.production_queue[index]
        end
    end
    return string.format("ALFA queue | %d jobs / %s | Next %s in %.1fs",
        count,status,next_job.recipe,next_job.time_left)
end

function Logistics:get_telemetry()
    local total_items = 0
    for _, v in pairs(self.storage) do total_items = total_items + v end
    return {
        lockers = self.locker_count,
        total_stored_items = total_items,
        dna_samples = #self.dna_cryo_samples,
        kuka_active = self.kuka_busy_timer > 0.0,
        kuka_x_m = self.kuka_gantry_x_m,
        active_jobs = #self.production_queue,
        fabrication_paused = self.fabrication_paused,
        completed_jobs = self.completed_jobs,
    }
end

return Logistics
