$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = Split-Path -Parent $scriptDir

# 1. Build portable Windows folder + zip first
& "$scriptDir\build_windows_portable.ps1"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$zipPath = "$rootDir\dist\EchoNote-Windows-x64-Portable.zip"
if (!(Test-Path $zipPath)) {
  throw "Expected portable zip not found at $zipPath"
}

# 2. Locate MSVC + Windows SDK tools from Visual Studio 2022
$vsBase = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\2022"
$vcvars = Get-ChildItem -Path $vsBase -Filter "vcvars64.bat" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $vcvars) {
  $vsBaseAlt = "${env:ProgramFiles}\Microsoft Visual Studio\2022"
  $vcvars = Get-ChildItem -Path $vsBaseAlt -Filter "vcvars64.bat" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
}
if (-not $vcvars) {
  throw "Could not find Visual Studio 2022 vcvars64.bat to compile single-file EXE launcher."
}

$tag = (Get-Date -Format "yyyyMMdd_HHmmss")
$stubDir = "$scriptDir\sfx_stub"
$objDir = "$rootDir\build\sfx_obj"
New-Item -ItemType Directory -Force -Path $objDir | Out-Null
$outExe = "$rootDir\dist\EchoNote-Windows-x64.exe"
if (Test-Path $outExe) { Remove-Item $outExe -Force }

$batCmd = @"
call "$($vcvars.FullName)" >nul
rc.exe /nologo /fo "$objDir\sfx_launcher.res" "$stubDir\sfx_launcher.rc"
if errorlevel 1 exit /b 1
cl.exe /nologo /O2 /MT /EHsc /DUNICODE /D_UNICODE /DAPP_RUNTIME_TAG=L\"$tag\" /Fe:"$outExe" /Fo:"$objDir\\" "$stubDir\sfx_launcher.cpp" "$objDir\sfx_launcher.res" user32.lib shell32.lib ole32.lib
if errorlevel 1 exit /b 1
"@

$tmpBat = "$objDir\build_sfx.bat"
Set-Content -Path $tmpBat -Value $batCmd -Encoding ASCII
cmd.exe /c "`"$tmpBat`""
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$info = Get-Item $outExe
Write-Output ("Single-file standalone Windows EXE ready: " + $info.FullName + " (" + [math]::Round($info.Length / 1MB, 2) + " MB)")
