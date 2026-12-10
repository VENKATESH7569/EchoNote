# Installs the optional Windows CPU illustration model for the current user.
# Source and license: https://huggingface.co/samoudi/sd-turbo-gguf
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:LOCALAPPDATA 'EchoNotePy/models/illustration'
New-Item -ItemType Directory -Force -Path $root | Out-Null
function Save-VerifiedDownload([string]$url, [string]$target, [string]$digest) {
    if ((Test-Path -LiteralPath $target) -and (Get-FileHash -LiteralPath $target).Hash -eq $digest) { return }
    $temp = "$target.$([Guid]::NewGuid()).partial"
    try {
        & curl.exe --fail --silent --show-error --location --retry 3 $url -o $temp
        if ($LASTEXITCODE -ne 0 -or (Get-FileHash -LiteralPath $temp).Hash -ne $digest) {
            throw "Could not verify $url"
        }
        Move-Item -Force -LiteralPath $temp -Destination $target
    } finally {
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp }
    }
}
$archive = Join-Path $root 'sd-runtime.zip'
Save-VerifiedDownload 'https://github.com/leejet/stable-diffusion.cpp/releases/download/master-1206-baf0da0/sd-master-baf0da0-bin-win-cpu-x64.zip' $archive 'e4f58512486653827d327af38cefa8fa309ae90ee3de25f630ff8578a331dc65'
Expand-Archive -LiteralPath $archive -DestinationPath $root -Force
$base = 'https://huggingface.co/samoudi/sd-turbo-gguf/resolve/0b5ee51e9a43b33b2d32865781719a85a2248c12'
foreach ($name in 'LICENSE.md','NOTICE.txt') {
    Invoke-WebRequest "$base/$name" -OutFile (Join-Path $root $name)
}
Save-VerifiedDownload "$base/sd_turbo_q4_0.gguf" (Join-Path $root 'sd_turbo_q4_0.gguf') 'd069ef2b2d3d5c2465662d706c242a1016db56163c109bd7e3008a94cdd00359'
Write-Output "EchoNote local illustration files are ready in $root"
