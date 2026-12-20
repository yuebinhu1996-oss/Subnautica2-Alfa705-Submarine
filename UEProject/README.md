# Rebuild the ALFA mod containers

This editable Unreal Engine 5.7 project contains 306 authoring assets. Open Subnautica2.uproject in a separate workspace with the PythonScriptPlugin and EditorScriptingUtilities plugins enabled. It is a standalone content project for editing an add-on. It does not include the game or its game logic.

From the repository root, with PowerShell 7 on Windows and an installed UE 5.7 editor, select a fresh output folder. The build script copies the project, performs a versioned Windows cook, packs the mod content into IoStore, writes a small pairing pak and lists the container. It checks the main blueprint, the two projectiles and the receiver packages.

~~~powershell
$ue = "C:/Program Files/Epic Games/UE_5.7"
$out = Join-Path $PWD "out/cook-r6"
./UEProject/BuildTools/Cook-And-Pack.ps1 -EngineRoot $ue -Output $out
./Tools/Build-FocusBridge.ps1 -LlvmBin "C:/Program Files/LLVM/bin"
python Tools/build.py --bridge Tools/build/alfa705_focus.dll --content "$out/candidate_chunk100"
~~~

Use a different output directory on the next run. The game must be closed before installing the resulting Windows ZIP. The build is local and never writes into a running game.

## Source history

The project combines editable packages recovered across several revisions. All game-derived reference textures were excluded from the public source. Twenty-eight replacement inputs, including packed and virtual-texture variants, are original procedural stand-ins. Compatibility names are retained for slots. The master Blender scene is in ../Blender. Import paths in the editable UE assets were cleaned for portability. For asset changes, manually reimport into the existing named package and confirm UV channels, material slot order, bounds and collision. Do not point automatic reimport at an unrelated tree. The scripts for historical import-data cleanup document the preparation process and are not part of the normal build.

SourceInputs/editor-reopen.json reports the clean editor reopen. The older local hybrid build differed in export metadata for the outer shell receiver and keel battery array, although the mesh payload matched. This release uses the fresh project cook. Different editor builds and execution paths can produce different container hashes.

The optional BuildTools/LegacyBootstrap scripts illustrate the historical Blender export and initial Blueprint creation in a **new empty project**. Set ALFA_EXPORT_ROOT to an empty writable folder before launching the editor. These scripts are reference material, not an updater. Do not use them on the supplied editable Blueprint. For the supported release build, use Cook-And-Pack.ps1 above.

A local clean Git clone was tested with Lua 5.4 via lupa 2.9, LLVM and UE 5.7. Both the IoStore .utoc and .ucas hashes matched the tested R6 release. The small companion .pak marker differed in hash.
