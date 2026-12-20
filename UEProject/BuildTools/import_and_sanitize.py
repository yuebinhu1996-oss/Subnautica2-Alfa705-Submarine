"""UE 5.7 Editor Python: import procedural compatibility textures, sanitize
editor-only import metadata, and verify the authored project without gameplay.
"""
import json,unreal
from pathlib import Path
ROOT=Path(unreal.Paths.project_dir()).resolve()
MOD='/Game/Mods/AlfaSubMod';TEX=MOD+'/Textures'
SOURCE=ROOT/'SourceInputs/TextureImports'
lineage=json.loads((ROOT/'SourceInputs/asset-lineage.json').read_text(encoding='utf-8'))
receipt={'textures':[],'metadata':[],'assets':[],'external_game_dependencies':[],'errors':[]}
def save(a):
 if not unreal.EditorAssetLibrary.save_loaded_asset(a,False):raise RuntimeError('save failed '+a.get_name())

def import_texture(p):
 task=unreal.AssetImportTask();task.filename=str(p);task.destination_path=TEX
 task.automated=True;task.replace_existing=True;task.save=False
 unreal.AssetToolsHelpers.get_asset_tools().import_asset_tasks([task])
 a=unreal.EditorAssetLibrary.load_asset(TEX+'/'+p.stem)
 if not isinstance(a,unreal.Texture2D):raise RuntimeError('import failed '+p.stem)
 name=p.stem.lower();normal=name.endswith('_normal_gl');packed='_packednrh' in name or '_packedoaes' in name
 mask=packed or name.endswith(('_ao','_metallic','_roughness'))
 srgb=not(normal or mask)
 a.set_editor_property('srgb',srgb)
 a.set_editor_property('compression_settings',unreal.TextureCompressionSettings.TC_NORMALMAP if normal else unreal.TextureCompressionSettings.TC_MASKS if mask else unreal.TextureCompressionSettings.TC_DEFAULT)
 a.set_editor_property('compression_no_alpha',False)
 a.set_editor_property('virtual_texture_streaming',name.endswith('_vt'))
 save(a)
 receipt['textures'].append({'name':p.stem,'size':[a.blueprint_get_size_x(),a.blueprint_get_size_y()],'srgb':srgb,'vt':bool(a.get_editor_property('virtual_texture_streaming'))})

def scrub(a):
 try:data=a.get_editor_property('asset_import_data')
 except Exception:return
 if not data:return
 try:paths=list(data.extract_filenames())
 except Exception:paths=[]
 before=len(paths)
 # Import metadata is editor-only. It is not mesh descriptions, UVs, material
 # slots or texture source art. Remove old workstation paths from this copy.
 try:
  a.set_editor_property('asset_import_data',None)
  if a.get_editor_property('asset_import_data') is None:
   save(a);receipt['metadata'].append({'asset':a.get_name(),'removed':True,'source_count':before});return
 except Exception:pass
 # Some asset classes protect the import data property. Use the supported API
 # to replace each source path with a portable, non-personal placeholder.
 try:
  if paths:
   for i,old in enumerate(paths):
    data.scripted_add_filename('AuthoringInputs/'+Path(str(old)).name,i,'')
   save(a)
  receipt['metadata'].append({'asset':a.get_name(),'removed':False,'source_count':before})
 except Exception as exc:
  receipt['errors'].append('metadata clean failed '+a.get_name()+' '+str(type(exc).__name__))

def main():
 unreal.log('[ALFA-PUBLIC] starting procedural import')
 for rel in lineage['procedural_replacements']:
  p=SOURCE/(Path(rel).stem+'.png');assert p.is_file(),p.name
  import_texture(p)
 registry=unreal.AssetRegistryHelpers.get_asset_registry()
 registry.scan_paths_synchronous([MOD],True)
 paths=unreal.EditorAssetLibrary.list_assets(MOD,recursive=True,include_folder=False)
 for path in paths:
  a=unreal.EditorAssetLibrary.load_asset(path)
  if a is None:receipt['errors'].append('load failed '+path);continue
  scrub(a)
  receipt['assets'].append({'name':a.get_name(),'class':a.get_class().get_name()})
  if isinstance(a,unreal.StaticMesh):
   if a.get_num_triangles(0)<=0:receipt['errors'].append('empty mesh '+a.get_name())
 # A complete source project retains the original mod BP + staging map. Audit
 # actual package dependencies for non-Mod game references without copying them.
 bp=unreal.EditorAssetLibrary.load_blueprint_class(MOD+'/Blueprints/BP_Alfa705_Submarine')
 assert bp is not None,'base blueprint class could not load'
 receipt['blueprint']=bp.get_name()
 assert unreal.EditorAssetLibrary.does_asset_exist(MOD+'/Maps/L_Alfa705_Staging')
 options=unreal.AssetRegistryDependencyOptions(include_soft_package_references=True,include_hard_package_references=True,include_searchable_names=False,include_soft_management_references=False,include_hard_management_references=False)
 for path in paths:
  package=path.split('.')[0]
  deps=registry.get_dependencies(package,options) or []
  for dep in deps:
   dep=str(dep)
   if dep.startswith('/Game/') and not dep.startswith(MOD+'/'):
    receipt['external_game_dependencies'].append({'asset':package,'dependency':dep})
 # No local filesystem path is deliberately written into the published receipt.
 (ROOT/'SourceInputs/editor-validation.json').write_text(json.dumps(receipt,ensure_ascii=False,indent=2),encoding='utf-8')
 unreal.log('[ALFA-PUBLIC] assets=%d textures=%d base_bp=%s dependencies=%d errors=%d'%(len(receipt['assets']),len(receipt['textures']),receipt['blueprint'],len(receipt['external_game_dependencies']),len(receipt['errors'])))
 if receipt['errors']:raise RuntimeError('public source validation reported errors')

if __name__=='__main__':
 try:main()
 except Exception as e:
  unreal.log_error('[ALFA-PUBLIC] FAILED '+str(e));raise
