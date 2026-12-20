-- Narrow CommonUI bridge for the shipped scanner modal. The game still
-- owns all widgets, ViewModel data and select-filter logic.
local Modal={}
local UI="/Game/Blueprints/UI/ScannerStation/WBP_BaseScannerStationScreenModal.WBP_BaseScannerStationScreenModal_C"
local VM="/Script/Subnautica2.SN2BaseScannerStationViewModel"
local function read(f)local ok,x=pcall(f);if ok then return x end end
local function id(o)return read(function()if o and o:IsValid() then return o:GetAddress()end end)end
local function same(a,b)return id(a)~=nil and id(a)==id(b)end
local function unwrap(raw)
    if id(raw) then return raw end
    local object=read(function()return raw:get()end) or read(function()return raw:Get()end)
    if id(object) then return object end
end
local function name(o)return read(function()return o:GetFullName()end) or "-" end
local function count(raw)
    if type(raw)=="table" then return #raw end
    return read(function()return raw:GetArrayNum()end)
end
local function load_widget()
    local cls=StaticFindObject(UI)
    if id(cls) then return cls end
    local ok,helper=pcall(require,"UEHelpers")
    local registry=StaticFindObject("/Script/AssetRegistry.Default__AssetRegistryHelpers")
    if not ok or not id(registry) then return end
    local pkg,asset=UI:match("^(.+)%.([%w_]+)$")
    for _,n in ipairs({asset,asset:sub(1,-3)}) do
        local loaded=read(function()return registry:GetAsset({PackageName=helper.FindOrAddFName(pkg),AssetName=helper.FindOrAddFName(n)})end)
        cls=StaticFindObject(UI)
        if id(cls) then return cls end
        local generated=unwrap(read(function()return loaded.GeneratedClass end))
        if id(generated) then return generated end
        if id(loaded) and name(loaded):match("^WidgetBlueprintGeneratedClass ") then return loaded end
    end
end
local function manager(pc)
    local statics=StaticFindObject("/Script/Subnautica2.Default__SN2Statics")
    return unwrap(read(function()return statics:GetWindowManager(pc)end))
end
local function active(manager)
    local w=unwrap(read(function()return manager:GetActiveWidget(3)end))
    local hud=unwrap(read(function()return manager:GetActiveWidget(1)end))
    if not id(w) or same(w,hud) or read(function()return w:IsActivated()end)==false then return end
    return w
end
local function matches(lease,w)
    return id(w) and same(unwrap(read(function()return w.Context end)),lease.context)
        and same(unwrap(read(function()return w:GetOwningPlayer()end)),lease.pc)
        and same(read(function()return w:GetClass()end),lease.cls)
end
function Modal.is_open(lease)
    if not lease or not id(lease.manager) then return false end
    local widget=active(lease.manager)
    if matches(lease,widget) then lease.widget=widget;return true end
    return false
end
function Modal.close(lease)
    if not lease then return end
    local widget=lease.widget or active(lease.manager)
    if matches(lease,widget) then pcall(function()lease.manager:RemoveWidgetFromLayer(3,widget)end) end
    if id(lease.vm) then pcall(function()lease.vm:Teardown()end) end
    lease.widget,lease.vm,lease.context=nil,nil,nil
end
function Modal.open(station,pc,mode)
    if not id(station) or not id(pc) or read(function()return pc:IsLocalPlayerController()end)~=true
        or not same(read(function()return station:GetWorld()end),read(function()return pc:GetWorld()end)) then
        return nil,"NATIVE_MODAL_OWNER_INVALID"
    end
    local mgr=manager(pc)
    if not id(mgr) or active(mgr) then return nil,"MODAL_UNAVAILABLE_OR_BUSY" end
    local cls=load_widget()
    if not id(cls) then return nil,"STOCK_SCANNER_WIDGET_UNAVAILABLE" end
    local lease={manager=mgr,pc=pc,cls=cls,context=station}
    if mode=="VIEWMODEL" then
        local interaction=unwrap(read(function()return pc.BaseScannerInteractionComponent end))
        local vm_class=StaticFindObject(VM)
        if not id(interaction) or not same(interaction:GetOwner(),pc) or not id(vm_class) then
            return nil,"ORIGINAL_SCANNER_VIEWMODEL_UNAVAILABLE"
        end
        local constructed,vm=pcall(StaticConstructObject,vm_class,pc,FName("None"),0x40,0)
        if not constructed or not id(vm) then return nil,"ORIGINAL_VIEWMODEL_CONSTRUCTION_FAILED" end
        lease.vm=vm
        lease.context=vm
        local ok,why=pcall(function()
            vm:Setup(station,interaction)
            assert(same(unwrap(vm.ScannerStation),station) and same(unwrap(vm.InteractionComponent),interaction),
                "native viewmodel ownership")
            assert(type(count(vm.AllowedFilters))=="number","native filters unreadable")
        end)
        if not ok then Modal.close(lease);return nil,tostring(why) end
    elseif mode~="STATION" then return nil,"MODAL_CONTEXT_MODE_UNVERIFIED" end
    local ok,reason=pcall(function()mgr:PushToLayerWithContext(3,cls,lease.context)end)
    if not ok then Modal.close(lease);return nil,tostring(reason) end
    lease.widget=active(mgr)
    if id(lease.widget) and not matches(lease,lease.widget) then
        Modal.close(lease)
        return nil,"NATIVE_MODAL_READBACK_MISMATCH"
    end
    return lease
end
return Modal
