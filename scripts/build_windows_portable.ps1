param(
    [string]$VersionTag = "v1.0.3"
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = Split-Path -Parent $scriptDir

if (!(Get-Command flutter -ErrorAction SilentlyContinue)) {
  throw "Install Flutter and add its bin directory to PATH before building."
}

Push-Location $rootDir
try {
  flutter pub get
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  $cleanVer = $VersionTag.TrimStart('v')
  flutter build windows --release --build-name=$cleanVer --build-number=4
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

  $releaseDir = "$rootDir\build\windows\x64\runner\Release"

  # Ensure MSVC x64 CRT DLLs are present alongside echonote.exe for other PCs
  $vsCrt = Get-ChildItem -Path "${env:ProgramFiles(x86)}\Microsoft Visual Studio" -Filter "vcruntime140.dll" -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match 'x64\\Microsoft\.VC\d+\.CRT\\' -and $_.FullName -notmatch 'onecore' } |
    Select-Object -First 1
  if ($vsCrt) {
    Copy-Item "$($vsCrt.DirectoryName)\*.dll" $releaseDir -Force
  }

  $zipName = if ($VersionTag) { "EchoNote-$VersionTag-Windows-x64-Portable.zip" } else { "EchoNote-Windows-x64-Portable.zip" }
  $distZip = "$rootDir\dist\$zipName"
  $legacyZip = "$rootDir\dist\EchoNote-Windows-x64-Portable.zip"
  New-Item -ItemType Directory -Force -Path "$rootDir\dist" | Out-Null
  if (Test-Path $distZip) { Remove-Item $distZip -Force }
  Compress-Archive -Path "$releaseDir\*" -DestinationPath $distZip
  Copy-Item $distZip $legacyZip -Force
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
