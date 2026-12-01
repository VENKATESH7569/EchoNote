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

Push-Location $rootDir
try {
  flutter pub get
  flutter build apk --release --split-per-abi
  New-Item -ItemType Directory -Force -Path "$rootDir\dist\android" | Out-Null
  Copy-Item "$rootDir\build\app\outputs\flutter-apk\app-*-release.apk" "$rootDir\dist\android\" -Force
  Write-Output "Android APKs ready in $rootDir\dist\android"
} finally {
  Pop-Location
}
