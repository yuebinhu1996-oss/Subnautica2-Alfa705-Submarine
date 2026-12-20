local Layout = {}
-- Hull-relative centimetres, UE handedness. Every offset is used by meshes,
-- interaction anchors and surface text together; call apply_meshes once per hull.
Layout.offsets = {
    largescanner_table={X=194,Y=0,Z=0},
    upgrade_console8={X=40,Y=0,Z=0},
    custom_fabricator={X=-100,Y=0,Z=0},
    ammo_terminal={X=-35,Y=85,Z=0},
}
function Layout.offset(name)
    return Layout.offsets[string.lower(name or "")]
end
function Layout.station(station)
    local d=Layout.offset(station.mesh)
    if not d then return station end
    station.lx=station.lx+d.X; station.ly=station.ly+d.Y; station.lz=station.lz+d.Z
    return station
end
function Layout.panel(def)
    local d=Layout.offset(def[1])
    if not d then return def end
    def[3]=def[3]+d.X; def[4]=def[4]+d.Y; def[5]=def[5]+d.Z
    return def
end
function Layout.apply_component(comp, mesh_name)
    local d=Layout.offset(mesh_name)
    if not d then return false end
    local p=comp.RelativeLocation
    local expected={X=p.X+d.X,Y=p.Y+d.Y,Z=p.Z+d.Z}
    comp:K2_SetRelativeLocation(expected,false,{},true)
    local actual=comp.RelativeLocation
    assert(math.abs(actual.X-expected.X)<0.1 and math.abs(actual.Y-expected.Y)<0.1 and math.abs(actual.Z-expected.Z)<0.1,"R4 layout readback mismatch: "..mesh_name)
    return true
end
return Layout
