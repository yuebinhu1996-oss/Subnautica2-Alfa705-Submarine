-- ALFA-705 Native Subnautica 2 HUD Overlay & Crosshair Interaction Prompt
-- Drives Subnautica 2's native ASN2HUD ViewModels directly:
--   1. USN2ProximityTextPopupViewModel (center-screen proximity/interact prompt!)
--   2. USN2HoverTargetViewModel        (native crosshair hovered actor name + prompt reticle!)
--   3. PlayerController:ClientMessage  (fallback telemetry log)

local LocalController = require("local_controller")
local HudOverlay = {}
HudOverlay.__index = HudOverlay

local ok_ueh, UEHelpers = pcall(require, "UEHelpers")

local function make_fname(s)
    if ok_ueh and UEHelpers and type(UEHelpers.FindOrAddFName) == "function" then
        local ok, fn = pcall(function() return UEHelpers.FindOrAddFName(s) end)
        if ok and fn then return fn end
    end
    return FName(s)
end

local function make_ftext(str)
    local ktl = StaticFindObject("/Script/Engine.Default__KismetTextLibrary")
    if ktl and ktl:IsValid() then
        local ok, ft = pcall(function() return ktl:Conv_StringToText(tostring(str)) end)
        if ok and ft then return ft end
    end
    if type(FText) == "function" then
        local ok, ft = pcall(function() return FText(tostring(str)) end)
        if ok and ft then return ft end
    end
    return tostring(str)
end

local function read(callback)
    local ok, value = pcall(callback)
    if ok then return value end
end

local function name(object)
    return read(function()
        if object and object:IsValid() then return object:GetFullName() end
    end)
end

local function get_active_pc(expected_world, expected_pawn)
    local wanted_world = type(expected_world)=="string" and expected_world or name(expected_world)
    local wanted_pawn = type(expected_pawn)=="string" and expected_pawn or name(expected_pawn)
    if (expected_world and not wanted_world) or (expected_pawn and not wanted_pawn) then return nil end
    local controller,pawn,world=LocalController.pawn()
    local world_name,pawn_name=name(world),name(pawn)
    if world_name and pawn_name
        and (not wanted_world or world_name==wanted_world)
        and (not wanted_pawn or pawn_name==wanted_pawn) then
        return controller
    end
end

local function to_string(text)
    if type(text)=="string" then return text end
    return read(function() return text:ToString() end)
end

local function notification_readback(vm, message)
    local array=read(function() return vm.PendingNotifications end)
    local count=read(function() return array:GetArrayNum() end) or read(function() return #array end)
    if type(count)~="number" then return "unreadable" end
    for i=1,count do
        local entry=read(function() return array[i] end)
        if not name(entry) then
            entry=read(function() return entry:get() end) or read(function() return entry:Get() end)
        end
        if name(entry) and to_string(read(function() return entry.Text end))==message then
            return "matched"
        end
    end
    return "not_matched"
end

function HudOverlay.new(alfa)
    local self = setmetatable({}, HudOverlay)
    self.alfa = alfa
    self.accum = 0.0
    self.last_msg = ""
    self.sent_count = 0
    self.hover_active = false
    self.last_hover_text = ""
    self.warning_clock = 0.0
    self.toast_timer = 0.0
    self.toast_text = ""
    return self
end

function HudOverlay:_get_sn2_hud_vms()
    local hull = self.alfa.sub_actor
    local world = name(hull) and read(function() return hull:GetWorld() end)
    local pc = get_active_pc(world)
    if not (pc and pc:IsValid()) then return nil, nil, nil end
    local hud = nil
    pcall(function() hud = pc.MyHUD end)
    if not (hud and hud:IsValid()) then return pc, nil, nil end
    local hover_vm, prox_vm = nil, nil
    pcall(function() hover_vm = hud.HoverTargetViewModel end)
    pcall(function() prox_vm = hud.ProximityTextPopupViewModel end)
    return pc, hover_vm, prox_vm
end

function HudOverlay:set_hover_prompt(title, action_prompt, dist_cm)
    local full_text = action_prompt and (tostring(title) .. "\n" .. tostring(action_prompt)) or tostring(title)
    if self.hover_active and self.last_hover_text == full_text then
        return true
    end
    self.hover_active = true
    self.last_hover_text = full_text

    local _, hover_vm, prox_vm = self:_get_sn2_hud_vms()
    local shown = false

    -- 1. Drive native Subnautica 2 ProximityTextPopupViewModel (clean center-screen prompt!)
    if prox_vm and prox_vm:IsValid() then
        pcall(function()
            prox_vm.bRequiresTranslation = false
            prox_vm.bTranslationFailed = false
            prox_vm.PopupText = make_ftext(full_text)
            prox_vm.Hovered = true
            prox_vm.Popped = true
            if type(prox_vm.RefreshText) == "function" then
                pcall(function() prox_vm:RefreshText() end)
            end
            shown = true
        end)
    end

    -- 2. Drive native Subnautica 2 HoverTargetViewModel (crosshair reticle + hovered object name!)
    if hover_vm and hover_vm:IsValid() then
        pcall(function()
            hover_vm.HoveredActorName = make_ftext(action_prompt or title)
            hover_vm.HoveredActorDistance = dist_cm or 150.0
            hover_vm.HoveredTargetInRangeForPrompt = true
            hover_vm.ShouldBeVisible = true
            hover_vm.ShouldReticleBeVisible = true
            shown = true
        end)
    end

    return shown
end

function HudOverlay:clear_hover_prompt()
    if not self.hover_active then return end
    self.hover_active = false
    self.last_hover_text = ""

    local _, hover_vm, prox_vm = self:_get_sn2_hud_vms()
    if prox_vm and prox_vm:IsValid() then
        pcall(function()
            prox_vm.Hovered = false
            prox_vm.Popped = false
        end)
    end
    if hover_vm and hover_vm:IsValid() then
        pcall(function()
            hover_vm.ShouldBeVisible = false
            hover_vm.HoveredTargetInRangeForPrompt = false
        end)
    end
end

function HudOverlay:notify(text, duration)
    if not text or text == "" then return false end
    self.last_msg = text
    self.toast_text = text
    self.toast_timer = duration or 2.5

    local shown = false
    local pc, _, prox_vm = self:_get_sn2_hud_vms()
    if pc and pc:IsValid() then
        local msg_type = make_fname("AlfaHUD")
        pcall(function()
            pc:ClientMessage("[ALFA-705] " .. tostring(text), msg_type, duration or 2.5)
            shown = true
        end)
    end
    -- Also flash in native ProximityTextPopupViewModel if no hover prompt is active
    if (not self.hover_active) and prox_vm and prox_vm:IsValid() then
        pcall(function()
            prox_vm.bRequiresTranslation = false
            prox_vm.bTranslationFailed = false
            prox_vm.PopupText = make_ftext("[ALFA-705] " .. tostring(text))
            prox_vm.Hovered = true
            prox_vm.Popped = true
            shown = true
        end)
    end
    if shown then
        self.sent_count = self.sent_count + 1
    end
    return shown
end

local function native_notice_view(controller)
    local hud=read(function() return controller.MyHUD end)
    local owner=read(function() return hud:GetOwningPlayerController() end)
    if not name(owner) or name(owner)~=name(controller) then return nil,nil end
    return hud,read(function() return hud.NotificationsViewModel end)
end

local function message_widget_readback(controller,message)
    local controller_name=name(controller)
    for _,class in ipairs({"WBP_GameplayMessage_C","WBP_Notification_C","WBP_SystemMessage_C"}) do
        local widgets=read(function() return FindAllOf(class) end)
        for _,widget in ipairs(widgets or {}) do
            local owner=read(function() return widget:GetOwningPlayer() end)
            if name(owner)==controller_name then
                local label=read(function() return widget.Message end)
                local value=to_string(read(function() return label:GetText() end))
                if value==message then
                    local visible=read(function() return widget:IsVisible() end)
                    return "matched:"..class.."/visible="..tostring(visible)
                end
            end
        end
    end
    return "not_matched"
end

function HudOverlay:cancel_spawn_rejection()
    self.spawn_notice=nil
end

local spawn_warning_zh = {
    ["Move off ALFA-705 before replacing it."] = "请先离开当前的 ALFA-705，再按 F6。",
    ["No water detected below ALFA-705. Move into open water and try F6 again."] =
        "艇底未检测到水。请游到开阔水域，再按 F6。",
    ["Could not verify native water for ALFA-705."] =
        "无法确认生成位置有水。请移到开阔水域，再按 F6。",
    ["Not enough clear space for ALFA-705. Move into open water and try F6 again."] =
        "空间不足。请游到开阔水域，再按 F6。",
    ["Could not verify terrain clearance for ALFA-705."] =
        "无法确认周围地形是否有足够空间。"
}

local dock_warning_zh = {
    ["Open well ahead. Stay on the marked deck."] =
        "前方是开放井口，请沿两侧甲板通行。",
    ["Doors paused: player in the door path. Move clear to resume."] =
        "底门已暂停。请离开底门的活动范围，底门将继续关闭。",
    ["Doors paused: native Tadpole in the door path. Move it clear to resume."] =
        "蝌蚪号挡住了底门。请将载具驶离底门的活动范围，底门将继续关闭。",
    ["Native Tadpole attached to this hull. Empty-dock drainage held."] =
        "蝌蚪号已连接本艇，空坞排水已暂停。",
    ["Native Tadpole in the dock. Clear the well before draining."] =
        "干坞内有蝌蚪号。请先将载具驶出，再排水。",
    ["Could not verify that the dry dock is clear."] = "无法确认干坞已经清空。",
    ["Dry dock is securing the bulkhead"] = "干坞正在关闭隔舱门。",
    ["Bulkhead verification unavailable"] = "无法确认隔舱门状态。",
    ["Waiting for native wet chamber"] = "正在等待干坞注水确认。",
    ["Insufficient power for 120E flood cycle"] = "电量不足。注水需要 120 E。",
    ["Insufficient power for 120E drain cycle"] = "电量不足。排水需要 120 E。",
    ["A vehicle is registered with the dry dock"] = "干坞已登记一艘载具。",
    ["No active dry dock"] = "当前没有可用的干坞。",
    ["No dry flood request to cancel"] = "当前没有可取消的注水请求。",
    ["Dock not in DRY_EMPTY"] = "干坞尚未处于干燥且空置状态。",
    ["Dock not open for capture"] = "干坞尚未打开以接收载具。",
    ["No vehicle docked dry"] = "干坞内没有已完成干式停靠的载具。"
}

local sonar_messages_zh = {
    ["SONAR: no echoes within 100m in six directions"] = "声呐：六向百米内无回波",
    ["Sonar: take the command seat"] = "声呐：请就座并等待平台到达驾驶位",
    ["Sonar recharging"] = "声呐：正在冷却",
    ["Sonar: insufficient battery (35 E)"] = "声呐：电量不足（需 35 E）",
    ["Insufficient battery (35 E)"] = "声呐：电量不足（需 35 E）",
    ["SONAR: range query unavailable"] = "声呐：暂无法读取回波",
    ["Sonar: command seat no longer held"] = "声呐：已离开驾驶位",
}

local sonar_sectors_zh = {
    {"Bow","艏"}, {"Aft","艉"}, {"Port","左"}, {"Stbd","右"}, {"Up","上"}, {"Down","下"},
}

local sonar_bands_zh = {
    ["<=25m"]="≤25米", ["25-100m"]="25–100米", ["<=100m"]="≤100米",
    ["clear"]="无回波", ["?"]="未读",
}

local function translated_sonar(message)
    if sonar_messages_zh[message] then return sonar_messages_zh[message] end
    local result=message:match("^SONAR: (.+)$")
    if not result then return end
    local summary, partial=result:gsub(" %(partial%)$","")
    local sectors={}
    for field in summary:gmatch("[^|]+") do
        local direction,band=field:match("^%s*(%a+)%s+(.-)%s*$")
        local expected=sonar_sectors_zh[#sectors+1]
        if not expected or expected[1]~=direction or not sonar_bands_zh[band] then return end
        sectors[#sectors+1]=expected[2]..sonar_bands_zh[band]
    end
    if #sectors~=#sonar_sectors_zh then return end
    return (partial>0 and "声呐（部分）：" or "声呐：")..table.concat(sectors," · ")
end


local function translated_warning(channel,message)
    local text
    if channel=="F6" then
        text=spawn_warning_zh[message]
    elseif channel=="C6" then
        local detail=message:match("^Comp 6 Dry Dock: (.+)$")
        text=detail and dock_warning_zh[detail]
    elseif channel=="G" then
        text=translated_sonar(message)
    elseif channel=="HELM" and message=="Bridge seat: press F to exit." then
        text="驾驶座：按 F 离座。"
    end
    if not text then return nil end
    local language=to_string(read(function()
        local api=StaticFindObject("/Script/Engine.Default__KismetInternationalizationLibrary")
        return api:GetCurrentLanguage()
    end))
    if type(language)~="string" then return nil end
    language=language:lower():gsub("_","-")
    local simplified=language=="zh" or language=="zh-cn" or language=="zh-sg"
        or language=="zh-hans" or language:match("^zh%-hans%-")~=nil
    if simplified then return channel=="C6" and "ALFA-705 六舱干坞："..text or "ALFA-705："..text end
end

local function native_warning_text(caption)
    local value=read(function() return FText(caption) end)
    if value and read(function() return value:type() end)=="FText" and to_string(value)==caption then
        return value
    end
end

local function native_warning(self,world,pawn,message,channel,notice_key)
    local label="[ALFA-HUD]["..channel.."]"
    local controller=get_active_pc(world,pawn)
    local controller_name=name(controller)
    local hud,vm=native_notice_view(controller)
    if not controller_name or not name(hud) then
        print(label.." local player UI unavailable")
        return false
    end
    if type(message)~="string" or message=="" then return false end
    local request_world,request_pawn=name(world),name(pawn)
    local original_caption="ALFA-705: "..message
    local previous=self[notice_key]
    if channel=="C6" and previous and previous.world==request_world and previous.pawn==request_pawn
        and previous.controller==controller_name and previous.source_message==message
        and self.warning_clock-previous.sent_at<1.5 then return true end
    local library=read(function()
        return StaticFindObject("/Script/UWEGameplayMessageRuntime.Default__UWEGameplayMessageBPLibrary")
    end)
    if not name(library) then
        print(label.." native gameplay-message library unavailable")
        return false
    end
    local severity=read(function() return make_fname("Notify.Severity.Warning") end)
    local caption=translated_warning(channel,message) or original_caption
    local typed_text=native_warning_text(caption)
    if not typed_text and caption~=original_caption then
        print(label.." localized text did not round-trip; using English")
        caption=original_caption
        typed_text=native_warning_text(caption)
    end
    if not severity or not typed_text then
        print(label.." could not construct native warning arguments")
        return false
    end
    local request={world=request_world,pawn=request_pawn,controller=controller_name,message=caption,source_message=message,sent_at=self.warning_clock}
    self[notice_key]=request
    local hidden=read(function() return vm.HasReasonToHide end)
    print(label.." simple notice begin; hud_hidden="..tostring(hidden))
    local ok,reason=pcall(function()
        library:NotifyLocalPlayerSimple(controller,{TagName=severity},typed_text)
    end)
    print(string.format(label.." simple notice return=%s detail=%s",tostring(ok),tostring(reason)))
    if not ok then
        self[notice_key]=nil
        return false
    end
    local function report()
        if self[notice_key]~=request then return end
        local current=get_active_pc(request.world,request.pawn)
        if name(current)~=request.controller then
            self[notice_key]=nil
            return
        end
        local _,current_vm=native_notice_view(current)
        print(string.format(label.." native simple readback queue=%s widget=%s",
            notification_readback(current_vm,request.message),
            message_widget_readback(current,request.message)))
    end
    if channel~="G" and channel~="NEON" and channel~="SILENT" and type(ExecuteInGameThreadWithDelay)=="function" then
        ExecuteInGameThreadWithDelay(250,report)
        ExecuteInGameThreadWithDelay(850,report)
    end
    return true
end


function HudOverlay:notify_spawn_rejected(world,pawn,message,_duration)
    return native_warning(self,world,pawn,message,"F6","spawn_notice")
end

function HudOverlay:notify_drydock_rejected(world,pawn,message)
    return native_warning(self,world,pawn,message,"C6","drydock_notice")
end

function HudOverlay:notify_silent_power(world,pawn,message)
    return native_warning(self,world,pawn,message,"SILENT","silent_power_notice")
end

function HudOverlay:notify_neon_scanner(world,pawn,message)
    return native_warning(self,world,pawn,message,"NEON","neon_scanner_notice")
end

function HudOverlay:notify_active_sonar(world,pawn,message)
    return native_warning(self,world,pawn,message,"G","sonar_notice")
end

function HudOverlay:notify_helm_exit_hint(world,pawn,message)
    return native_warning(self,world,pawn,message,"HELM","helm_notice")
end

function HudOverlay:format_status_bar()
    local p = self.alfa.pms:get_telemetry()
    local m = self.alfa.propulsion:get_telemetry()
    local d = self.alfa.drydock:get_telemetry()
    local w = self.alfa.weapons:get_telemetry()
    local spd_ms = math.sqrt(m.vel_cms.X^2 + m.vel_cms.Y^2 + m.vel_cms.Z^2) / 100.0
    local silent_tag = p.silent_running and "SILENT" or string.format("RX:%.0fE/s", p.reactor_output_es)
    if p.power_depleted then silent_tag = "POWER LOST" end
    local sc_tag = m.supercav_active and string.format(" | SUPERCAV:%.1fs", m.supercav_timer) or ""
    return string.format("G%d(%s) %.1fm/s | %s | BATT:%.0f%%(%+.0fE/s) | DOCK:%s(%.0f%%) | %s:%d%s",
        m.gear, m.gear_name, spd_ms, silent_tag, p.battery_soc_pct, p.battery_net_es,
        d.state, d.water_level * 100.0, w.selected_type, w.selected_count, sc_tag)
end

function HudOverlay:tick(dt)
    self.warning_clock = self.warning_clock + dt
    -- Expire temporary toast notification cleanly
    if self.toast_timer > 0.0 then
        self.toast_timer = self.toast_timer - dt
        if self.toast_timer <= 0.0 and not self.hover_active then
            local _, _, prox_vm = self:_get_sn2_hud_vms()
            if prox_vm and prox_vm:IsValid() then
                pcall(function()
                    prox_vm.Hovered = false
                    prox_vm.Popped = false
                end)
            end
        end
    end

    if not self.alfa.pilot or not self.alfa.pilot.active then return end
    self.accum = self.accum + dt
    if self.accum >= 1.5 then
        self.accum = 0.0
        self:notify(self:format_status_bar(), 1.6)
    end
end

return HudOverlay
