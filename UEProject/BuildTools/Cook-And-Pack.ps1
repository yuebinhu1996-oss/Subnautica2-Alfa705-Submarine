[CmdletBinding()]
param([Parameter(Mandatory)][string]$EngineRoot,[Parameter(Mandatory)][string]$Output)
$ErrorActionPreference='Stop'
$source=(Resolve-Path -LiteralPath (Split-Path -Parent $PSScriptRoot)).Path
$engine=(Resolve-Path -LiteralPath $EngineRoot).Path
$editor=Join-Path $engine 'Engine/Binaries/Win64/UnrealEditor-Cmd.exe'
$pak=Join-Path $engine 'Engine/Binaries/Win64/UnrealPak.exe'
foreach($f in $editor,$pak){if(!(Test-Path -LiteralPath $f -PathType Leaf)){throw "Missing UE tool $f"}}
$out=[IO.Path]::GetFullPath($Output)
if(Test-Path -LiteralPath $out){throw 'Output must be a new directory'}
[IO.Directory]::CreateDirectory($out)|Out-Null
$work=Join-Path $out 'EditorWork';[IO.Directory]::CreateDirectory($work)|Out-Null
foreach($d in 'Content','Config'){Copy-Item -LiteralPath (Join-Path $source $d) -Destination $work -Recurse}
Copy-Item -LiteralPath (Join-Path $source 'Subnautica2.uproject') -Destination $work
$project=Join-Path $work 'Subnautica2.uproject'
$proof=Join-Path $source 'SourceInputs/editor-validation.json'
if(!(Test-Path -LiteralPath $proof)){throw 'Authoring project has no editor validation receipt'}
$v=Get-Content -LiteralPath $proof -Raw|ConvertFrom-Json
if($v.errors.Count -ne 0 -or $v.external_game_dependencies.Count -ne 0 -or $v.textures.Count -ne 28){throw 'Editor source receipt incomplete'}
function Invoke-Tool([string]$Exe,[string[]]$Arguments){
 $p=Start-Process -FilePath $Exe -ArgumentList $Arguments -WindowStyle Hidden -Wait -PassThru
 if($p.ExitCode -ne 0){throw "Tool failed with exit $($p.ExitCode): $Exe"}
}
$cookLog=Join-Path $out 'cook.log'
Invoke-Tool $editor @(('"{0}"' -f $project),'-run=Cook','-TargetPlatform=Windows','-CookDir=/Game/Mods/AlfaSubMod','-NullRHI','-unattended','-nop4','-nosplash','-nosound',('-abslog="{0}"' -f $cookLog))
if(!(Test-Path -LiteralPath $cookLog)){throw 'Cook log missing'}
if(-not (Select-String -LiteralPath $cookLog -Pattern 'IsUnversioned=false|IsCookFlagSet\(ECookInitializationFlags::Unversioned\) = False' -Quiet)){throw 'Versioned cook marker missing'}
if(Select-String -LiteralPath $cookLog -Pattern '\bLogCook: Error:' -Quiet){throw 'Cook has error entries'}
$cook=Join-Path $work 'Saved/Cooked/Windows';$meta=Join-Path $cook 'Subnautica2/Metadata';$assets=Join-Path $cook 'Subnautica2/Content/Mods/AlfaSubMod'
foreach($f in 'packagestore.manifest','scriptobjects.bin'){if(!(Test-Path -LiteralPath (Join-Path $meta $f) -PathType Leaf)){throw "Cook metadata missing: $f"}}
$candidate=Join-Path $out 'candidate_chunk100';[IO.Directory]::CreateDirectory($candidate)|Out-Null
$verify=Join-Path $out 'packaging_metadata';[IO.Directory]::CreateDirectory($verify)|Out-Null
$response=Join-Path $out 'response.txt';$commands=Join-Path $out 'commands.txt'
$legacy=@('SK_Alfa_Watertight_Door','SK_Alfa_Watertight_Door_D24','SK_Alfa_Bow_AirlockOuterHatch','SK_Alfa_Airlock_Bow')
$files=Get-ChildItem -LiteralPath $assets -File -Recurse|Where-Object {$_.Extension -in '.uasset','.umap','.uexp','.ubulk','.uptnl' -and $_.BaseName -notin $legacy}|Sort-Object FullName
$lines=foreach($f in $files){$relative=[IO.Path]::GetRelativePath($cook,$f.FullName).Replace('\','/');'"'+$f.FullName+'" "../../../'+$relative+'" -compress'}
[IO.File]::WriteAllLines($response,[string[]]$lines)
$utoc=Join-Path $candidate 'pakchunk100-Windows.utoc';$global=Join-Path $verify 'global.utoc'
[IO.File]::WriteAllText($commands,('-Output="{0}" -ContainerName=pakchunk100-Windows -ResponseFile="{1}"' -f $utoc,$response)+"`n")
$packLog=Join-Path $out 'pack.log'
Invoke-Tool $pak @(('"{0}"' -f $project),('-CreateGlobalContainer="{0}"' -f $global),('-PackageStoreManifest="{0}/packagestore.manifest"' -f $meta),('-CookedDirectory="{0}"' -f $cook),('-Commands="{0}"' -f $commands),('-ScriptObjects="{0}/scriptobjects.bin"' -f $meta),'-patchpaddingalign=2048','-compressionformats=Oodle','-compresslevel=4','-compressmethod=Kraken','-compressionMinBytesSaved=1024','-compressionMinPercentSaved=5','-WriteBackMetadataToAssetRegistry=Disabled','-platform=Windows','-unattended','-nopak',('-abslog="{0}"' -f $packLog))
if(-not (Select-String -LiteralPath $packLog -SimpleMatch 'LogIoStore: Display: Success' -Quiet)){throw 'IoStore completion not confirmed'}
$csv=Join-Path $out 'iostore.csv';$listLog=Join-Path $out 'list.log'
Invoke-Tool $pak @(('-ListContainer="{0}"' -f $utoc),('-CSV="{0}"' -f $csv),('-abslog="{0}"' -f $listLog),'-unattended','-nopak')
foreach($name in 'BP_Alfa705_Submarine','L_Alfa705_Staging','SM_Alfa_Helm_Console','SM_Alfa_QA_RearPIP_X257','SM_Alfa_HeavyTorpedo_Projectile','SM_Alfa_AcousticRelayBuoy_Projectile','T_Alfa_OuterAnechoic_Atlas_BCM_Teal_VT','T_Alfa_OuterAnechoic_Atlas_BCM_Bronze_VT','T_Alfa_Original_FloorHex_BCM_VT','T_Alfa_Original_MainWall_BCM_VT'){if(-not (Select-String -LiteralPath $csv -SimpleMatch $name -Quiet)){throw "Final pack missing $name"}}
# Small authored marker Pak pairs with the IoStore siblings. No stock game file,
# stock global IoStore container, or previous cooked content is copied.
$marker=Join-Path $verify 'ALFA705-SourceProject.txt';[IO.File]::WriteAllText($marker,'ALFA-705 authored procedural texture source build.'+"`n")
$pakResponse=Join-Path $verify 'pak-response.txt';[IO.File]::WriteAllText($pakResponse,('"{0}" "../../../Subnautica2/Content/Mods/AlfaSubMod/ALFA705-SourceProject.txt"' -f $marker)+"`n")
$pakFile=Join-Path $candidate 'pakchunk100-Windows.pak';Invoke-Tool $pak @(('"{0}"' -f $pakFile),('-Create="{0}"' -f $pakResponse),'-unattended',('-abslog="{0}/pak.log"' -f $out))
$hashes=foreach($suffix in 'pak','utoc','ucas'){$f=Get-Item -LiteralPath (Join-Path $candidate ('pakchunk100-Windows.'+$suffix));if($f.Length -le 0){throw 'Missing pack sibling'};[pscustomobject]@{name=$f.Name;bytes=$f.Length;sha256=(Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash}}
$hashes|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $out 'candidate-container-hashes.json') -Encoding utf8
$hashes|Format-Table
