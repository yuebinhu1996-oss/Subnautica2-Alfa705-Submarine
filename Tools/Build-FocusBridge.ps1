
[CmdletBinding()]
param([string]$LlvmBin = (Split-Path (Get-Command clang.exe -ErrorAction Stop).Source))
$ErrorActionPreference='Stop'
$build=Join-Path $PSScriptRoot 'build'
New-Item $build -ItemType Directory -Force | Out-Null
@'
LIBRARY User32.dll
EXPORTS
  GetForegroundWindow
  GetAsyncKeyState
  GetWindowThreadProcessId
  GetClassNameW
  IsWindowVisible
  IsIconic
'@ | Set-Content -LiteralPath "$build/user32.def" -Encoding ascii
@'
LIBRARY Kernel32.dll
EXPORTS
  GetCurrentProcessId
'@ | Set-Content -LiteralPath "$build/kernel32.def" -Encoding ascii
foreach($library in 'user32','kernel32') {
    & (Join-Path $LlvmBin 'llvm-dlltool.exe') -m i386:x86-64 -d "$build/$library.def" -l "$build/$library.lib"
    if($LASTEXITCODE){throw "Import library generation failed for $library"}
}
$obj=Join-Path $build 'alfa705_focus.obj'
$dll=Join-Path $build 'alfa705_focus.dll'
& (Join-Path $LlvmBin 'clang.exe') --target=x86_64-pc-windows-msvc -std=c11 -Wall -Wextra -Werror -O2 -ffreestanding -fno-stack-protector -c (Join-Path $PSScriptRoot 'alfa705_focus.c') -o $obj
if($LASTEXITCODE){throw 'Bridge compile failed'}
& (Join-Path $LlvmBin 'lld-link.exe') /dll /noentry /machine:x64 /nodefaultlib /dynamicbase /nxcompat /Brepro "/out:$dll" $obj "$build/user32.lib" "$build/kernel32.lib"
if($LASTEXITCODE){throw 'Bridge link failed'}
Get-FileHash -LiteralPath $dll
