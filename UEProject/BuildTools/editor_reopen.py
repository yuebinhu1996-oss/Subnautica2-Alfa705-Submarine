"""Read-only cold editor-process reopen of all authored packages after sanitization."""
import json,re,unreal
from pathlib import Path
p=Path(unreal.Paths.project_dir());root='/Game/Mods/AlfaSubMod';registry=unreal.AssetRegistryHelpers.get_asset_registry();registry.scan_paths_synchronous([root],True)
assets=unreal.EditorAssetLibrary.list_assets(root,recursive=True,include_folder=False);errors=[];loaded=0;texture_uids=0;preview=[]
for path in assets:
 a=unreal.EditorAssetLibrary.load_asset(path)
 if a is None:errors.append('load failed '+path);continue
 loaded+=1
 if isinstance(a,unreal.StaticMesh) and a.get_num_triangles(0)<=0:errors.append('empty mesh '+path)
 if isinstance(a,unreal.Texture2D):
  if a.blueprint_get_size_x()<=0 or a.blueprint_get_size_y()<=0:errors.append('empty source artwork '+path)
  data=a.get_editor_property('asset_import_data')
  if data and data.get_class().get_name()=='InterchangeAssetImportData':
   uid=str(data.get_editor_property('node_unique_id'))
   if re.match(r'^Factory_[A-Za-z]:[\\/]',uid):errors.append('absolute UID remains '+path)
   if uid.startswith('Factory_ALFA_PUBLIC_'):texture_uids+=1
bp=unreal.EditorAssetLibrary.load_blueprint_class(root+'/Blueprints/BP_Alfa705_Submarine')
if bp is None:errors.append('base Blueprint did not reload')
replaced=json.loads((p/'SourceInputs/asset-lineage.json').read_text(encoding='utf8'))['procedural_replacements']
for rel in replaced:
 a=unreal.EditorAssetLibrary.load_asset(root+'/Textures/'+Path(rel).stem)
 if not isinstance(a,unreal.Texture2D) or a.blueprint_get_size_x()!=512 or a.blueprint_get_size_y()!=512:errors.append('replacement not 512 px '+rel)
result={'assets':len(assets),'loaded':loaded,'blueprint':bp.get_name() if bp else None,'sanitized_texture_uids':texture_uids,
        'procedural_texture_count':len(replaced),'errors':errors}
(p/'SourceInputs/editor-reopen.json').write_text(json.dumps(result,indent=2),encoding='utf8')
unreal.log('[ALFA-PUBLIC-REOPEN] '+json.dumps(result))
if errors:raise RuntimeError('public source reopen reported errors')
