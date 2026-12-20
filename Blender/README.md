# ALFA-705 editable Blender source

Two self-contained authoring copies for Blender 5.3.1 and newer compatible versions.

| File | Bytes | Active-scene objects | Packed author images | External original-game slots |
| --- | ---: | ---: | ---: | ---: |
| ALFA_705_ship_source.blend | 71,449,199 | 13,002 | 82 | 10 |
| ALFA_705_projectiles_source.blend | 536,136 | 2 | 2 | 0 |

The ship retains geometry, collections, mesh data, materials, UVs, armatures and original editing features of the selected ALFA source. The projectile file retains the two actual projectiles and their dependencies, and purges the orphaned ship data inherited from the source.

Author-generated image families were identified from the local authoring project and generation scripts: procedural Alloy/Ceramic/Weave micro maps and ServiceAtlas; interior architecture procedural texture sets; original Blender subassembly labels, console art, decals, and stencil generation. The original-game Alterra floor/wall texture bytes have been removed. The corresponding Image Texture nodes remain linked to unpacked relative FILE images. Original procedural stand-in files are supplied at all ten relative paths, so the material loads immediately. Mod authors may substitute licensed original images locally if desired. No original-game textures are included in this package.

## External original-game texture slots

- external_game_textures/floors/F1_Alterra_FloorHex_01/F1_Alterra_FloorHex_01_AO.png (Non-Color)
- external_game_textures/floors/F1_Alterra_FloorHex_01/F1_Alterra_FloorHex_01_BaseColor.png (sRGB)
- external_game_textures/floors/F1_Alterra_FloorHex_01/F1_Alterra_FloorHex_01_Metallic.png (Non-Color)
- external_game_textures/floors/F1_Alterra_FloorHex_01/F1_Alterra_FloorHex_01_Normal_GL.png (Non-Color)
- external_game_textures/floors/F1_Alterra_FloorHex_01/F1_Alterra_FloorHex_01_Roughness.png (Non-Color)
- external_game_textures/walls/W1_Alterra_BasePlastic_01/W1_Alterra_BasePlastic_01_AO.png (Non-Color)
- external_game_textures/walls/W1_Alterra_BasePlastic_01/W1_Alterra_BasePlastic_01_BaseColor.png (sRGB)
- external_game_textures/walls/W1_Alterra_BasePlastic_01/W1_Alterra_BasePlastic_01_Metallic.png (Non-Color)
- external_game_textures/walls/W3_Alterra_Trimsheet_01_Base/W3_Alterra_Trimsheet_01_Base_Normal_GL.png (Non-Color)
- external_game_textures/walls/W3_Alterra_Trimsheet_01/W3_Alterra_Trimsheet_01_Roughness.png (Non-Color)

## Integrity and scope

Ten supplied 512 x 512 original stand-in maps are stored in the relative external_game_textures folder. They are deterministic procedural rectangular-plate and satin-ceramic patterns created by the included generate_standin_textures.py (standard Python library only, no original input images). Original-game filenames are preserved solely for slot compatibility. The complete publish folder opens without original game assets or network access.

Both copies were saved separately from the working models and reopened in Blender to check that all packed images are author-generated families, all listed external image slots are unpacked, and there are no linked libraries, embedded Text scripts, movie clips, sound assets, caches or absolute project dependency paths. They are editable art source, not a game-ready installation package and do not include game code, stock blueprint assets, native executable components or the original game files.

File SHA-256:
- ALFA_705_ship_source.blend 575c8bd52c8838a00f2f306d1f7d03b48a3adcd628bd0453aa640e33085675ce
- ALFA_705_projectiles_source.blend 7c6a188c55149bbd849f2293455017d29c998364390f24d0ffc988b483ed3e85

