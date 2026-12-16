param(
    [string]$VersionTag = "v1.0.3",
    [int]$PreviewBase = 0
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
Set-Location $RepoRoot

$VenvPython = Join-Path $RepoRoot ".venv\Scripts\python.exe"
$PythonCmd = if (Test-Path $VenvPython) { $VenvPython } else { "python" }

$IconPath = Join-Path $RepoRoot "windows\runner\resources\app_icon.ico"
$EntryScript = Join-Path $RepoRoot "launcher_py.py"

$DistDir = Join-Path $RepoRoot "dist"
if ($PreviewBase -gt 0) { $DistDir = Join-Path $RepoRoot "build\learning-preview" }
$BuildWorkDir = Join-Path $RepoRoot "build\pyinstaller_work"
$SpecDir = Join-Path $RepoRoot "build\pyinstaller_spec"

New-Item -ItemType Directory -Force -Path $DistDir, $BuildWorkDir, $SpecDir | Out-Null

$CleanVer = $VersionTag.TrimStart("v")
$VerParts = @($CleanVer.Split(".") | ForEach-Object { $n = 0; if ([int]::TryParse($_, [ref]$n)) { $n } else { 0 } })
while ($VerParts.Count -lt 4) { $VerParts += 0 }
$VerTuple = "$($VerParts[0]), $($VerParts[1]), $($VerParts[2]), $($VerParts[3])"
$VersionFile = Join-Path $SpecDir "echonote_version_info.txt"
$VersionText = @"
VSVersionInfo(
  ffi=FixedFileInfo(
    filevers=($VerTuple),
    prodvers=($VerTuple),
    mask=0x3f,
    flags=0x0,
    OS=0x40004,
    fileType=0x1,
    subtype=0x0,
    date=(0, 0)
  ),
  kids=[
    StringFileInfo(
      [
        StringTable(
          u'040904B0',
          [
            StringStruct(u'CompanyName', u'EchoNote'),
            StringStruct(u'FileDescription', u'EchoNote $VersionTag - AI Meeting & Video Note Assistant'),
            StringStruct(u'FileVersion', u'$CleanVer'),
            StringStruct(u'InternalName', u'EchoNote'),
            StringStruct(u'LegalCopyright', u'Copyright (C) 2026 EchoNote. MIT License.'),
            StringStruct(u'OriginalFilename', u'EchoNote-$VersionTag-Windows-x64.exe'),
            StringStruct(u'ProductName', u'EchoNote'),
            StringStruct(u'ProductVersion', u'$CleanVer'),
          ]
        )
      ]
    ),
    VarFileInfo([VarStruct(u'Translation', [1033, 1200])])
  ]
)
"@
[System.IO.File]::WriteAllText($VersionFile, $VersionText, [System.Text.UTF8Encoding]::new($false))

$CommonArgs = @(
    "--noconfirm",
    "--clean",
    "--windowed",
    "--paths", (Join-Path $RepoRoot "src"),
    "--icon", $IconPath,
    "--version-file", $VersionFile,
    "--add-data", "$IconPath;.",
    "--add-data", "$(Join-Path $RepoRoot 'src/echonote/update-build.txt');.",
    "--add-data", "$(Join-Path $RepoRoot 'src/echonote/query_lessons.json');echonote",
    "--add-data", "$(Join-Path $RepoRoot 'src/echonote/modeling_lessons.json');echonote",
    "--add-data", "$(Join-Path $RepoRoot 'src/echonote/public_image_topics.json');echonote",
    "--collect-all", "sherpa_onnx",
    "--collect-all", "qfluentwidgets",
    "--collect-all", "pyaudiowpatch",
    "--collect-all", "yt_dlp",
    "--exclude-module", "PySide6.QtWebEngineCore",
    "--exclude-module", "PySide6.QtWebEngineWidgets",
    "--exclude-module", "PySide6.QtWebEngineQuick",
    "--exclude-module", "PySide6.QtPdfWidgets",
    "--exclude-module", "PySide6.Qt3DCore",
    "--exclude-module", "PySide6.Qt3DRender",
    "--workpath", $BuildWorkDir,
    "--specpath", $SpecDir
)

Write-Host "==> [1/2] Building Portable folder bundle (onedir)..."
& $PythonCmd -m PyInstaller @CommonArgs --onedir --name "EchoNote" --distpath $DistDir $EntryScript
if ($LASTEXITCODE -ne 0) { throw "PyInstaller onedir build failed with exit code $LASTEXITCODE" }

$PortableDir = Join-Path $DistDir "EchoNote"
if ($PreviewBase -gt 0) {
    # Preview builds do not replace the installed app. Ignore the current stable release.
    Set-Content -LiteralPath (Join-Path $PortableDir "_internal\update-build.txt") -Value $PreviewBase -Encoding Ascii
    Write-Host "Preview ready in $PortableDir"
    return
}
$ZipName = if ($VersionTag) { "EchoNote-$VersionTag-Windows-x64-Portable.zip" } else { "EchoNote-Windows-x64-Portable.zip" }
$ZipPath = Join-Path $DistDir $ZipName
if (Test-Path $ZipPath) { Remove-Item -Force $ZipPath }
Compress-Archive -Path (Join-Path $PortableDir "*") -DestinationPath $ZipPath -CompressionLevel Optimal

Write-Host "==> [2/2] Packaging per-user Windows installer..."
& $PythonCmd (Join-Path $RepoRoot "src/echonote/runtime_files.py") (Join-Path $PortableDir "_internal")
if ($LASTEXITCODE -ne 0) { throw "Windows runtime manifest generation failed" }
$ExeName = "EchoNote-$VersionTag-Windows-x64"
$Compiler = Join-Path ${env:ProgramFiles(x86)} "Inno Setup 6\ISCC.exe"
if (!(Test-Path $Compiler)) { $Compiler = (Get-Command ISCC.exe -ErrorAction Stop).Source }
& $Compiler "/DAppVersion=$CleanVer" "/DSourceDir=$PortableDir" "/DAppIcon=$IconPath" "/O$DistDir" "/F$ExeName" (Join-Path $PSScriptRoot "echonote.iss")
if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed with exit code $LASTEXITCODE" }

$ExePath = Join-Path $DistDir "$ExeName.exe"
if (-not (Test-Path $ExePath)) { throw "Missing installer: $ExePath" }
if (-not (Test-Path $ZipPath)) { throw "Missing portable ZIP: $ZipPath" }

$ExeMb = [math]::Round((Get-Item $ExePath).Length / 1MB, 1)
$ZipMb = [math]::Round((Get-Item $ZipPath).Length / 1MB, 1)
$ExeSha = (Get-FileHash -Algorithm SHA256 $ExePath).Hash.ToLowerInvariant()
$ZipSha = (Get-FileHash -Algorithm SHA256 $ZipPath).Hash.ToLowerInvariant()
Write-Host "Built installer EXE : $ExePath ($ExeMb MB) SHA256=$ExeSha"
Write-Host "Built portable ZIP   : $ZipPath ($ZipMb MB) SHA256=$ZipSha"
