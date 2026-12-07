param(
    [string]$VersionTag = "v1.0.3"
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = Split-Path -Parent $scriptDir

if (Test-Path "D:\dev\flutter\bin") {
  $env:PATH = "D:\dev\flutter\bin;D:\dev\git\cmd;D:\dev\jdk-17\bin;D:\dev\android-sdk\platform-tools;" + $env:PATH
  $env:JAVA_HOME = "D:\dev\jdk-17"
  $env:ANDROID_HOME = "D:\dev\android-sdk"
  $env:ANDROID_SDK_ROOT = "D:\dev\android-sdk"
}
if (-not $env:GRADLE_OPTS) {
  $env:GRADLE_OPTS = "-Djavax.net.ssl.trustStoreType=WINDOWS-ROOT -Djavax.net.ssl.trustStore=NONE"
}

$cleanVer = $VersionTag.TrimStart('v')
Push-Location $rootDir
try {
  flutter pub get
  flutter build apk --release --split-per-abi --build-name=$cleanVer --build-number=4
  flutter build apk --release --build-name=$cleanVer --build-number=4
  New-Item -ItemType Directory -Force -Path "$rootDir\dist\android" | Out-Null
  Copy-Item "$rootDir\build\app\outputs\flutter-apk\app-*-release.apk" "$rootDir\dist\android\" -Force
  Copy-Item "$rootDir\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk" "$rootDir\dist\android\EchoNote-$VersionTag-Android-arm64.apk" -Force
  Copy-Item "$rootDir\build\app\outputs\flutter-apk\app-release.apk" "$rootDir\dist\android\EchoNote-$VersionTag-Android-universal.apk" -Force
  Write-Output "Android APKs ready in $rootDir\dist\android"
} finally {
  Pop-Location
}
