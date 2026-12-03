param(
    [string]$VersionTag = ""
)

$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
Set-Location $RepoRoot

$VenvPython = Join-Path $RepoRoot ".venv\Scripts\python.exe"
$PythonCmd = if (Test-Path $VenvPython) { $VenvPython } else { "python" }

$IconPath = Join-Path $RepoRoot "windows\runner\resources\app_icon.ico"
$EntryScript = Join-Path $RepoRoot "launcher_py.py"

$DistDir = Join-Path $RepoRoot "dist"
$BuildWorkDir = Join-Path $RepoRoot "build\pyinstaller_work"
$SpecDir = Join-Path $RepoRoot "build\pyinstaller_spec"

New-Item -ItemType Directory -Force -Path $DistDir, $BuildWorkDir, $SpecDir | Out-Null

$CommonArgs = @(
    "--noconfirm",
    "--clean",
    "--windowed",
    "--paths", (Join-Path $RepoRoot "src"),
    "--icon", $IconPath,
    "--add-data", "$IconPath;.",
    "--collect-all", "sherpa_onnx",
    "--collect-all", "qfluentwidgets",
    "--collect-all", "pyaudiowpatch",
    "--collect-all", "yt_dlp",
    "--exclude-module", "PySide6.QtWebEngineCore",
    "--exclude-module", "PySide6.QtWebEngineWidgets",
    "--exclude-module", "PySide6.QtWebEngineQuick",
    "--exclude-module", "PySide6.QtPdf",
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
$ZipName = if ($VersionTag) { "EchoNote-$VersionTag-Windows-x64-Portable.zip" } else { "EchoNote-Windows-x64-Portable.zip" }
$ZipPath = Join-Path $DistDir $ZipName
if (Test-Path $ZipPath) { Remove-Item -Force $ZipPath }
Compress-Archive -Path (Join-Path $PortableDir "*") -DestinationPath $ZipPath -CompressionLevel Optimal

Write-Host "==> [2/2] Building Standalone single-file EXE (onefile)..."
$ExeName = if ($VersionTag) { "EchoNote-$VersionTag-Windows-x64" } else { "EchoNote-Windows-x64" }
& $PythonCmd -m PyInstaller @CommonArgs --onefile --name $ExeName --distpath $DistDir $EntryScript
if ($LASTEXITCODE -ne 0) { throw "PyInstaller onefile build failed with exit code $LASTEXITCODE" }

$ExePath = Join-Path $DistDir "$ExeName.exe"
if (-not (Test-Path $ExePath)) { throw "Missing standalone EXE: $ExePath" }
if (-not (Test-Path $ZipPath)) { throw "Missing portable ZIP: $ZipPath" }

$ExeMb = [math]::Round((Get-Item $ExePath).Length / 1MB, 1)
$ZipMb = [math]::Round((Get-Item $ZipPath).Length / 1MB, 1)
$ExeSha = (Get-FileHash -Algorithm SHA256 $ExePath).Hash.ToLowerInvariant()
$ZipSha = (Get-FileHash -Algorithm SHA256 $ZipPath).Hash.ToLowerInvariant()
Write-Host "Built standalone EXE : $ExePath ($ExeMb MB) SHA256=$ExeSha"
Write-Host "Built portable ZIP   : $ZipPath ($ZipMb MB) SHA256=$ZipSha"
