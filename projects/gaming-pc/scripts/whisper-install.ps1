# Installs whisper.cpp (CUDA 12.4 build) + large-v3-turbo model + ffmpeg under C:\whisper on the gaming PC.
# Idempotent: re-running skips what is already there. Run: ssh gamepc "powershell -NoProfile -ExecutionPolicy Bypass -File C:\whisper\install.ps1"
$ErrorActionPreference = 'Stop'
$root = 'C:\whisper'; $bin = "$root\bin"; $models = "$root\models"; $dl = "$root\dl"
New-Item -ItemType Directory -Force $bin, $models, $dl | Out-Null

function Get-File($url, $out) {
  if (Test-Path $out) { Write-Output "have $out"; return }
  Write-Output "downloading $url"
  & curl.exe -L --fail --retry 5 -C - -sS -o "$out.part" $url
  if ($LASTEXITCODE -ne 0) { throw "curl failed ($LASTEXITCODE) for $url" }
  Move-Item "$out.part" $out
}

# whisper.cpp CUDA build. The release tag layout changes (b5907 at time of writing), so find the newest release that ships the asset.
if (-not (Test-Path "$bin\whisper-server.exe")) {
  $rels = Invoke-RestMethod 'https://api.github.com/repos/ggml-org/whisper.cpp/releases?per_page=10'
  $asset = $null
  foreach ($r in $rels) { $asset = $r.assets | Where-Object { $_.name -eq 'whisper-bin-win-cuda-12.4.0-x64.zip' } | Select-Object -First 1; if ($asset) { Write-Output "release $($r.tag_name)"; break } }
  if (-not $asset) { throw 'no release has whisper-bin-win-cuda-12.4.0-x64.zip' }
  Get-File $asset.browser_download_url "$dl\whisper-cuda.zip"
  & tar.exe -xf "$dl\whisper-cuda.zip" -C $bin
  # some builds nest files in a Release folder
  $srv = Get-ChildItem $bin -Recurse -Filter whisper-server.exe | Select-Object -First 1
  if ($srv -and $srv.DirectoryName -ne $bin) { Get-ChildItem $srv.DirectoryName | Move-Item -Destination $bin -Force }
}
if (-not (Test-Path "$bin\whisper-server.exe")) { throw 'whisper-server.exe missing after extract' }

# model (about 1.6 GB)
Get-File 'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo.bin' "$models\ggml-large-v3-turbo.bin"

# ffmpeg (whisper-server --convert needs it on PATH; the task sets PATH, so a private copy beats a per-user winget install)
if (-not (Test-Path "$bin\ffmpeg.exe")) {
  Get-File 'https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl.zip' "$dl\ffmpeg.zip"
  & tar.exe -xf "$dl\ffmpeg.zip" -C $dl
  $ff = Get-ChildItem $dl -Recurse -Filter ffmpeg.exe | Select-Object -First 1
  Copy-Item $ff.FullName "$bin\ffmpeg.exe" -Force
}
Write-Output 'OK'
Get-ChildItem $bin | Select-Object Name, @{n='MB';e={[math]::Round($_.Length/1MB,1)}} | Format-Table -AutoSize | Out-String
