-- Native HUD terminal menus for the ALFA-owned simulation. Every command is
-- resolved against the current gaze target and the current local player.
local Terminal = {}
local Names = require('hull_nameplates')
local Livery = require('hull_livery')
local Input = require('gameplay_input')
local stations = {INT_TORP=true,INT_PAINT=true,INT_KUKA=true,INT_INTAKE=true,INT_FAB=true}
local colours={'FACTORY','DEEP TEAL','BRONZE'}
local recipes={
    {name='Alfa_Torpedo_Vortex',ingredients={Titanium=2,Magnetite=1}},
}
local function read(fn)
    local ok, result=pcall(fn)
    if ok then return result end
end
local function id(object)
    return read(function() if object and object:IsValid() then return object:GetAddress() end end)
end
local function text(value)
    local k=StaticFindObject('/Script/Engine.Default__KismetTextLibrary')
    return k:Conv_StringToText(value)
end
local function owned_popup(pc,prox)
    if not id(pc) or not id(prox) then return end
    local statics=StaticFindObject('/Script/Subnautica2.Default__SN2Statics')
    local screen=read(function() return statics:GetWindowManager(pc):GetActiveWidget(1) end)
    if not id(screen) or read(function() return id(screen:GetOwningPlayer()) end)~=id(pc) then return end
    local widget=read(function() return screen.WBP_ProximityTextPopup end)
    if not id(widget) or read(function() return id(widget:GetOwningPlayer()) end)~=id(pc)
        or read(function() return id(widget.SN2ProximityTextPopupViewModel) end)~=id(prox) then return end
    return widget
end
local function visual_parts(widget)
    return {widget,widget.Root,widget.TextOverlay,widget.Panel,widget.PopupText}
end
local function snapshot_visuals(widget)
    local result={}
    for _,part in ipairs(visual_parts(widget)) do
        if id(part) then
            result[#result+1]={object=part,visible=read(function() return part:GetVisibility() end),opacity=read(function() return part:GetRenderOpacity() end)}
        end
    end
    return result
end
local function reveal(parts)
    for _,saved in ipairs(parts) do
        if id(saved.object) then
            pcall(function()
                saved.object:SetVisibility(4)
                saved.object:SetRenderOpacity(1.0)
            end)
        end
    end
end
local function restore_visuals(parts)
    for _,saved in ipairs(parts or {}) do
        if id(saved.object) then
            pcall(function()
                if saved.visible~=nil then saved.object:SetVisibility(saved.visible) end
                if type(saved.opacity)=='number' then saved.object:SetRenderOpacity(saved.opacity) end
            end)
        end
    end
end
local function anchor(widget,pc)
    -- The stock reticle expects a world anchor. ALFA stations do not carry
    -- the vanilla prompt component, so provide a camera-relative position.
    local cam=pc.PlayerCameraManager
    local km=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    local pos=cam:GetCameraLocation()
    local rot=cam:GetCameraRotation()
    local forward=km:GetForwardVector(rot)
    local right=km:GetRightVector(rot)
    local up=km:GetUpVector(rot)
    local w={X=pos.X+forward.X*100-right.X*43-up.X*12,
        Y=pos.Y+forward.Y*100-right.Y*43-up.Y*12,
        Z=pos.Z+forward.Z*100-right.Z*43-up.Z*12}
    widget.LastGoodWorldPosition=w
    local size=StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary"):GetViewportSize(pc)
    widget.LastGoodScreenPosition={X=size.X*.25,Y=size.Y*.65}
    widget:UpdateScreenPosition(.2)
end
local function popup(fx,title,body)
    local alfa=fx.alfa
    local pc,_,prox=alfa.hud:_get_sn2_hud_vms()
    if not id(prox) then return false end
    local combined=title..'\n'..body
    local widget=owned_popup(pc,prox)
    if not id(widget) then return false end
    local menu=fx.terminal_menu
    local previous=menu.native_popup
    if previous then pcall(anchor,widget,pc) end
    if previous and previous.widget==id(widget) and previous.message==combined
        and read(function() return widget.PopupText:GetText():ToString() end)==combined
        and read(function() return widget:IsVisible() end)==true then
        reveal(previous.parts)
        return true
    end
    local first=not previous or previous.widget~=id(widget)
    local parts=first and snapshot_visuals(widget) or previous.parts
    local ok,why=pcall(function()
        prox.bRequiresTranslation=false
        prox.bTranslationFailed=false
        prox.PopupText=text(combined)
        prox.Hovered=true
        prox.Popped=true
        -- These are the stock widget's own MVVM callbacks; setting reflected
        -- fields alone does not guarantee UE's change notifications fire.
        if first then
            widget:ResetPositionToCenter()

            widget:OnHoveredChanged(true)
            widget:OnPoppedChanged(true)
            local applied,reason=pcall(anchor,widget,pc)
            if not applied then print("[ALFA-TERMINAL] anchor "..tostring(reason)) end
        end
        widget:OnTextChanged(text(combined))
        widget.PopupText:SetText(text(combined))
        reveal(parts)
        assert(widget.PopupText:GetText():ToString()==combined,'native text readback mismatch')
    end)
    if not ok then restore_visuals(parts);print('[ALFA-TERMINAL] native widget failure '..tostring(why));return false end
    menu.native_popup={widget=id(widget),widget_ref=widget,parts=parts,controller=id(pc),message=combined,prox=id(prox)}
    alfa.hud.hover_active=true
    alfa.hud.last_hover_text=combined
    if first then
        local pos=read(function() return widget.LastGoodScreenPosition end)
        print('[ALFA-TERMINAL] native widget '..tostring(id(widget))..' visible='..tostring(read(function() return widget:IsVisible() end))
            ..' pos='..tostring(pos and pos.X)..','..tostring(pos and pos.Y)..' root_opacity='..tostring(read(function() return widget.Root:GetRenderOpacity() end)))
    end
    return true
end
local function active_pair(fx)
    local pawn,world,pc=Input.local_player(FindAllOf,false)
    local hull=fx.alfa.sub_actor
    if not (id(pawn) and id(pc) and id(world) and id(hull) and Input.hull_in_world(hull,world)) then return end
    if fx.alfa.pilot.active or fx.traversal or not Input.helm_ui_clear(pc,world) then return end
    return pawn,world,pc,hull
end
function Terminal.close(fx)
    if not fx.terminal_menu then return end
    local menu=fx.terminal_menu
    local popup_state=menu.native_popup
    local pc,_,prox=fx.alfa.hud:_get_sn2_hud_vms()
    if popup_state and id(pc)==popup_state.controller and id(prox)==popup_state.prox then
        local widget=owned_popup(pc,prox) or popup_state.widget_ref
        if id(widget)==popup_state.widget and read(function() return id(widget:GetOwningPlayer()) end)==id(pc) then
            pcall(function()
                prox.Hovered=false
                prox.Popped=false
                prox.PopupText=text('')
                widget:OnTextChanged(text(''))
                widget.PopupText:SetText(text(''))
                widget:OnPoppedChanged(false)
                widget:OnHoveredChanged(false)
                widget:ResetPositionToCenter()
            end)
            restore_visuals(popup_state.parts)
            print('[ALFA-TERMINAL] CLOSED widget '..tostring(popup_state.widget))
        end
    end
    fx.terminal_menu=nil
    fx.alfa.hud:clear_hover_prompt()
end
function Terminal.matches(fx, station, pawn, world, hull)
    local menu=fx.terminal_menu
    return menu and station and menu.station==station.id and menu.hull==id(hull)
        and menu.world==id(world) and menu.pawn==id(pawn)
end
local function current_stock(logistics)
    local items={}
    for name in pairs(logistics.storage) do items[#items+1]=name end
    table.sort(items)
    return items
end
-- Only the native PDA can commit native inventory transactions safely with the
-- game's save. Never mirror or synthesize player items in the Lua stock table.
local function open_pda(fx,pawn,storage)
    local _,world,pc=active_pair(fx)
    if not world then return false,'Local player unavailable' end
    Terminal.close(fx)
    if storage then return require('ship_locker').open(fx,pawn) end
    local pda=read(function() return pc.MyHUD.PdaViewModel end)
    if not id(pda) then return false,'PDA unavailable' end
    local ok=pcall(function() pda:ShowPDA() end)
    return ok,ok and '' or 'PDA unavailable'
end
local function rows(fx,menu,pawn)
    local a=fx.alfa
    local result={}
    local function entry(label,action,key) result[#result+1]={label=label,action=action,key=key or label} end
    if menu.station=='INT_TORP' then
        for index,kind in ipairs(a.weapons.TORPEDO_TYPES) do
            entry(string.format('%s %s  %d',kind==a.weapons:get_selected_type() and '*' or ' ',kind:gsub('_',' '),a.weapons.ammo_counts[kind] or 0),function()
                a.weapons.selected_type_idx=index
                return true,'Selected '..kind:gsub('_',' ')
            end,kind)
        end
        local reserve=a.logistics.storage.Alfa_Torpedo_Vortex or 0
        entry('Load produced vortex: '..reserve,function()
            local stock=a.logistics.storage
            local total=a.weapons:get_telemetry().total_torpedoes
            if (stock.Alfa_Torpedo_Vortex or 0)<1 then return false,'No produced torpedo reserve' end
            if total>=36 then return false,'Torpedo rack full' end
            stock.Alfa_Torpedo_Vortex=stock.Alfa_Torpedo_Vortex-1
            a.weapons.ammo_counts.VORTEX=(a.weapons.ammo_counts.VORTEX or 0)+1
            a.logistics.kuka_busy_timer=math.max(a.logistics.kuka_busy_timer,2.5)
            return true,'Vortex torpedo loaded'
        end,'load_vortex')
    elseif menu.station=='INT_PAINT' then
        entry('SHIP NAME: '..Names.current(fx),function() return Names.cycle(fx,a.sub_actor,text) end,'ship_name')
        entry('HULL COLOUR: '..(fx.hull_livery and colours[fx.hull_livery.selected] or 'Unavailable'),function() return Livery.cycle(fx) end,'hull_colour')
    elseif menu.page=='production' or menu.station=='INT_FAB' then
        if menu.station~='INT_FAB' then entry('Stock / inventory',function() menu.page='stock';menu.index=1;menu.selected_key=nil;return true end) end
        for _,job in ipairs(a.logistics.production_queue) do
            local target=job.id
            entry(string.format('Cancel %s (%.1fs)',job.recipe,job.time_left),function() return a.logistics:cancel_job(target) end,'job:'..target)
        end
        for _,recipe in ipairs(recipes) do
            entry('Queue '..recipe.name,function() return a.logistics:extract_pinned_recipe(recipe.name,recipe.ingredients) end)
        end
    else
        if menu.station=='INT_KUKA' then entry('Production queue',function() menu.page='production';menu.index=1;menu.selected_key=nil;return true end) end
        entry('Open warehouse inventory',function() return open_pda(fx,pawn,true) end)
        entry('Open player PDA',function() return open_pda(fx,pawn,false) end)
        for _,name in ipairs(current_stock(a.logistics)) do
            entry(string.format('%s  %d [ALFA stock]',name,a.logistics.storage[name]),function() return true,'Ship production reserve' end,'stock:'..name)
        end
    end
    entry('Close',function() Terminal.close(fx);return true,'' end)
    return result
end
local function selection(menu,actions)
    if menu.selected_key then
        for i,action in ipairs(actions) do
            if action.key==menu.selected_key then menu.index=i;return end
        end
        -- A completed/cancelled job must not silently select another operation.
        menu.index=#actions
    end
    menu.index=math.min(math.max(menu.index,1),#actions)
    menu.selected_key=actions[menu.index].key
end
local function chinese()
    local api=StaticFindObject('/Script/Engine.Default__KismetInternationalizationLibrary')
    local raw=read(function() return api:GetCurrentLanguage() end)
    local value=type(raw)=='string' and raw or read(function() return raw:ToString() end)
    if type(value)~='string' then return false end
    return value:lower():sub(1,2)=='zh'
end
local translated={
    ['Production queue']='生产队列', ['Stock / inventory']='库存管理',
    ['Open warehouse inventory']='打开船载仓库', ['Open player PDA']='打开个人背包',
    ['Close']='关闭', ['Ship production reserve']='艇内生产储备（独立于个人背包）',
    ['Terminal command failed']='终端操作失败', ['PDA unavailable']='无法打开个人背包',
    ['Local player unavailable']='玩家信息不可用', ['No produced torpedo reserve']='没有生产完成的鱼雷', ['Torpedo rack full']='鱼雷弹架已满', ['Vortex torpedo loaded']='已装填涡旋鱼雷', ['Hull name unavailable']='无法修改艇名',
    ['Hull colour unavailable']='无法修改涂装', ['Unavailable']='不可用',
    ['VORTEX']='涡旋鱼雷', ['GAS']='气体鱼雷', ['CONCUSSION']='震荡鱼雷',
    ['ARMOR PIERCING']='穿甲鱼雷', ['ACOUSTIC RELAY BUOY']='声学中继浮标',
    ['FACTORY']='出厂涂装', ['DEEP TEAL']='深青色', ['BRONZE']='青铜色',
    Titanium='钛', Quartz='石英', Copper='铜', Lithium='锂', Lead='铅', Gold='金', Silver='银',
    Diamond='钻石', Magnetite='磁铁矿', Uraninite='沥青铀矿', Aerogel='气凝胶',
    WiringKit='布线工具', ComputerChip='计算机芯片', PlasteelIngot='塑钢锭', Alfa_Torpedo_Vortex='ALFA 涡旋鱼雷',
}
local titles={INT_TORP='鱼雷载荷控制',INT_PAINT='艇名与涂装',INT_KUKA='机械臂物流仓库',INT_FAB='生产队列',INT_INTAKE='上层投入口'}
local function translate_label(value)
    if translated[value] then return translated[value] end
    local mark,kind,count=value:match('^([* ]) (.-)  (%d+)$')
    if kind and translated[kind] then return mark..' '..translated[kind]..' '..count..' 枚' end
    local load=value:match('^Load produced vortex: (%d+)$')
    if load then return '装填已生产涡旋鱼雷：'..load end
    local ship=value:match('^SHIP NAME: (.+)$')
    if ship then return '艇名：'..ship end
    local colour=value:match('^HULL COLOUR: (.+)$')
    if colour then return '涂装：'..(translated[colour] or colour) end
    local payload=value:match('^Selected (.+)$')
    if payload then return '已选择：'..(translated[payload] or payload) end
    local job=value:match('^Queue (.+)$')
    if job then return '加入生产：'..(translated[job] or job) end
    local cancelled,remaining=value:match('^Cancel (.+) %(([%d.]+)s%)$')
    if cancelled then return '取消：'..(translated[cancelled] or cancelled)..'（'..remaining..'秒）' end
    local name,qty=value:match('^(.+)  (%d+) %[ALFA stock%]$')
    if name then return (translated[name] or name)..' '..qty..'（生产储备）' end
    return value
end
local function render(fx,station,pawn)
    local menu=fx.terminal_menu
    local actions=rows(fx,menu,pawn)
    selection(menu,actions)
    local start=math.max(1,math.min(menu.index-2,#actions-4))
    local localized=chinese()
    local lines={}
    for index=start,math.min(start+4,#actions) do
        lines[#lines+1]=(index==menu.index and '> ' or '  ')..(localized and translate_label(actions[index].label) or actions[index].label)
    end
    lines[#lines+1]=string.format(localized and '[上下方向键] 选择　[F] 确认　%d/%d' or '[Up/Down] Select  [F] Use  %d/%d',menu.index,#actions)
    lines[#lines+1]=localized and '移开准星关闭' or 'Look away to close'
    if menu.notice and menu.notice~='' then lines[#lines+1]=localized and translate_label(menu.notice) or menu.notice end
    return popup(fx,localized and titles[station.id] or station.title,table.concat(lines,'\n'))
end
function Terminal.open_or_use(fx,station,pawn,world,hull)
    if not station or not stations[station.id] then return nil end
    local actual=active_pair(fx)
    if not id(actual) or id(actual)~=id(pawn) then return false,"Terminal player not verified" end
    if station.id=='INT_INTAKE' then
        Terminal.close(fx)
        return require('ship_locker').open(fx,pawn)
    end
    if not Terminal.matches(fx,station,pawn,world,hull) then
        fx.terminal_menu={station=station.id,hull=id(hull),world=id(world),pawn=id(pawn),index=1}
        if not render(fx,station,pawn) then Terminal.close(fx);return false,'Terminal HUD unavailable' end
        print('[ALFA-TERMINAL] OPEN '..station.id..' hull='..tostring(id(hull)))
        return true,''
    end
    local menu=fx.terminal_menu
    local list=rows(fx,menu,pawn)
    selection(menu,list)
    local selected=list[menu.index]
    if not selected then return false,'Selection unavailable' end
    local ok,success,notice=pcall(selected.action)
    if not ok then print('[ALFA-TERMINAL] ERROR '..tostring(success));success=false;notice='Terminal command failed' end
    print('[ALFA-TERMINAL] ACTION '..station.id..' '..selected.key..' success='..tostring(success)..' '..tostring(notice))
    if fx.terminal_menu==menu then
        menu.notice=notice or ''
        render(fx,station,pawn)
        return success==true,''
    end
    return success==true,notice or ''
end
function Terminal.hover(fx,station,pawn)
    local menu=fx.terminal_menu
    if not menu then return false end
    local local_pawn,world,_,hull=active_pair(fx)
    if not local_pawn or id(local_pawn)~=id(pawn) or not Terminal.matches(fx,station,pawn,world,hull) then
        Terminal.close(fx);return false
    end
    return render(fx,station,pawn)
end
function Terminal.move(fx,delta)
    if not fx.terminal_menu then return end
    local pawn,world,pc,hull=active_pair(fx)
    if not pawn then Terminal.close(fx);return end
    local station=fx:update_hover_interactable(pc,pawn)
    if not Terminal.matches(fx,station,pawn,world,hull) then Terminal.close(fx);return end
    local menu=fx.terminal_menu
    local actions=rows(fx,menu,pawn)
    menu.index=((menu.index-1+delta)%#actions)+1
    menu.selected_key=actions[menu.index].key
    menu.notice=nil
    render(fx,station,pawn)
end
return Terminal







