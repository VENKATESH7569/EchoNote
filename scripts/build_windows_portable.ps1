$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = Split-Path -Parent $scriptDir

if (Test-Path "D:\dev\flutter\bin") {
  $env:PATH = "D:\dev\flutter\bin;D:\dev\git\cmd;" + $env:PATH
}

Push-Location $rootDir
try {
  flutter pub get
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  flutter build windows --release
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

  $releaseDir = "$rootDir\build\windows\x64\runner\Release"

  # Ensure MSVC x64 CRT DLLs are present alongside echonote.exe for other PCs
  $vsCrt = Get-ChildItem -Path "${env:ProgramFiles(x86)}\Microsoft Visual Studio" -Filter "vcruntime140.dll" -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match 'x64\\Microsoft\.VC\d+\.CRT\\' -and $_.FullName -notmatch 'onecore' } |
    Select-Object -First 1
  if ($vsCrt) {
    Copy-Item "$($vsCrt.DirectoryName)\*.dll" $releaseDir -Force
  }

  $distZip = "$rootDir\dist\EchoNote-Windows-x64-Portable.zip"
  New-Item -ItemType Directory -Force -Path "$rootDir\dist" | Out-Null
  if (Test-Path $distZip) { Remove-Item $distZip -Force }
  Compress-Archive -Path "$releaseDir\*" -DestinationPath $distZip
  Write-Output "Portable Windows build ready: $distZip"

  $stageDir = "$rootDir\dist\windows\EchoNote"
  try {
    New-Item -ItemType Directory -Force -Path $stageDir | Out-Null
    Copy-Item "$releaseDir\*" $stageDir -Recurse -Force
    Write-Output "Updated folder: $stageDir"
  } catch {
    Write-Warning "Could not overwrite $stageDir (app may be running in tray): $($_.Exception.Message)"
  }
} finally {
  Pop-Location
}
