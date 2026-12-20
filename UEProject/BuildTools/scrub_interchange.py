"""Remove cached editor-only Interchange node/translator source identifiers.
This touches only asset import metadata, never texture pixels or runtime assets.
"""
import json,unreal
from pathlib import Path
root=Path(unreal.Paths.project_dir());rows=[]
for path in unreal.EditorAssetLibrary.list_assets('/Game/Mods/AlfaSubMod/Textures',recursive=True,include_folder=False):
 a=unreal.EditorAssetLibrary.load_asset(path)
 if not isinstance(a,unreal.Texture2D):continue
 data=a.get_editor_property('asset_import_data')
 if data is None:continue
 row={'asset':a.get_name(),'class':data.get_class().get_name(),'cleared':False}
 if data.get_class().get_name()=='InterchangeAssetImportData':
  # Try a normal UAssetImportData replacement first; the source art remains
  # attached to the texture. If the editor protects that property, remove
  # Interchange's custom cached graph and its source UID through the UObject APIs.
  try:
   clean=unreal.new_object(unreal.AssetImportData,outer=a)
   a.set_editor_property('asset_import_data',clean)
   fresh=a.get_editor_property('asset_import_data')
   if fresh is not None and fresh.get_class().get_name()=='AssetImportData':
    row['cleared']=True;row['method']='base_import_data'
  except Exception:pass
  if not row['cleared']:
   try:
    data.set_node_container(None);data.set_pipelines([])
    data.set_editor_property('node_unique_id','')
    row['cleared']=str(data.get_editor_property('node_unique_id'))==''
    row['method']='cached_graph_and_uid'
   except Exception as ex:
    row['error']=type(ex).__name__
   # Save the cleared cache even if the last UID property was read-only.
  if not unreal.EditorAssetLibrary.save_loaded_asset(a,False):row['save_failed']=True
 rows.append(row)
(root/'SourceInputs/texture-metadata-sanitize.json').write_text(json.dumps(rows,indent=2),encoding='utf8')
unreal.log('[ALFA-PUBLIC-SCRUB] texture records=%d fully cleared=%d'%(len(rows),sum(i['cleared'] for i in rows)))
