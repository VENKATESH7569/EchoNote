param(
    [string]$VersionTag = "v1.0.3"
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = Split-Path -Parent $scriptDir

if (!(Get-Command flutter -ErrorAction SilentlyContinue)) {
  throw "Install Flutter and add its bin directory to PATH before building."
}

$cleanVer = $VersionTag.TrimStart('v')
Push-Location $rootDir
try {
  flutter pub get
  if ($LASTEXITCODE -ne 0) { throw "Flutter command failed with code $LASTEXITCODE" }
  flutter build apk --release --split-per-abi --build-name=$cleanVer --build-number=4
  if ($LASTEXITCODE -ne 0) { throw "Flutter command failed with code $LASTEXITCODE" }
  flutter build apk --release --build-name=$cleanVer --build-number=4
  if ($LASTEXITCODE -ne 0) { throw "Flutter command failed with code $LASTEXITCODE" }
  New-Item -ItemType Directory -Force -Path "$rootDir\dist\android" | Out-Null
  Copy-Item "$rootDir\build\app\outputs\flutter-apk\app-*-release.apk" "$rootDir\dist\android\" -Force
  Copy-Item "$rootDir\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk" "$rootDir\dist\android\EchoNote-$VersionTag-Android-arm64.apk" -Force
  Copy-Item "$rootDir\build\app\outputs\flutter-apk\app-release.apk" "$rootDir\dist\android\EchoNote-$VersionTag-Android-universal.apk" -Force
  Write-Output "Android APKs ready in $rootDir\dist\android"
} finally {
  Pop-Location
}
