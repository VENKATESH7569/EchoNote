param(
    [string]$VersionTag = "v1.0.3"
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = Split-Path -Parent $scriptDir

# 1. Build portable Windows folder + zip first
& "$scriptDir\build_windows_portable.ps1" -VersionTag $VersionTag
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$zipPath = "$rootDir\dist\EchoNote-Windows-x64-Portable.zip"
if (!(Test-Path $zipPath)) {
  throw "Expected portable zip not found at $zipPath"
}

$tag = if ($VersionTag) { $VersionTag } else { Get-Date -Format "yyyyMMdd_HHmmss" }
$stubDir = "$scriptDir\sfx_stub"
$objDir = "$rootDir\build\sfx_obj"
New-Item -ItemType Directory -Force -Path $objDir | Out-Null
Set-Content -Path "$objDir\sfx_version.h" -Value "#define APP_RUNTIME_TAG L`"$tag`"" -Encoding ASCII

$exeName = if ($VersionTag) { "EchoNote-$VersionTag-Windows-x64.exe" } else { "EchoNote-Windows-x64.exe" }
$outExe = "$rootDir\dist\$exeName"
if (Test-Path $outExe) { Remove-Item $outExe -Force }

$hasCl = $null -ne (Get-Command cl.exe -ErrorAction SilentlyContinue)
$hasRc = $null -ne (Get-Command rc.exe -ErrorAction SilentlyContinue)

if ($hasCl -and $hasRc) {
  & rc.exe /nologo /fo "$objDir\sfx_launcher.res" "$stubDir\sfx_launcher.rc"
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  & cl.exe /nologo /O2 /MT /EHsc /DUNICODE /D_UNICODE /I "$objDir" "/Fe:$outExe" "/Fo:$objDir\\" "$stubDir\sfx_launcher.cpp" "$objDir\sfx_launcher.res" user32.lib shell32.lib ole32.lib
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
} else {
  $vcvarsPath = $null
  $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
  if (Test-Path $vswhere) {
    $vsInstall = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if ($vsInstall -and (Test-Path "$vsInstall\VC\Auxiliary\Build\vcvars64.bat")) {
      $vcvarsPath = "$vsInstall\VC\Auxiliary\Build\vcvars64.bat"
    }
  }
  if (-not $vcvarsPath) {
    foreach ($base in @("${env:ProgramFiles}\Microsoft Visual Studio", "${env:ProgramFiles(x86)}\Microsoft Visual Studio")) {
      if (Test-Path $base) {
        $found = Get-ChildItem -Path $base -Filter "vcvars64.bat" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($found) { $vcvarsPath = $found.FullName; break }
      }
    }
  }
  if (-not $vcvarsPath) {
    throw "Could not find Visual Studio vcvars64.bat to compile single-file EXE launcher."
  }

  $batCmd = @"
call "$vcvarsPath" >nul
rc.exe /nologo /fo "$objDir\sfx_launcher.res" "$stubDir\sfx_launcher.rc"
if errorlevel 1 exit /b 1
cl.exe /nologo /O2 /MT /EHsc /DUNICODE /D_UNICODE /I "$objDir" /Fe:"$outExe" /Fo:"$objDir\\" "$stubDir\sfx_launcher.cpp" "$objDir\sfx_launcher.res" user32.lib shell32.lib ole32.lib
if errorlevel 1 exit /b 1
"@

  $tmpBat = "$objDir\build_sfx.bat"
  Set-Content -Path $tmpBat -Value $batCmd -Encoding ASCII
  cmd.exe /c "`"$tmpBat`""
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

$info = Get-Item $outExe
Write-Output ("Single-file standalone Windows EXE ready: " + $info.FullName + " (" + [math]::Round($info.Length / 1MB, 2) + " MB)")
