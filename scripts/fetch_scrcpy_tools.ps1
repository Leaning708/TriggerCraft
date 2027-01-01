$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$dstDir = Join-Path $repoRoot "third_party\scrcpy"
New-Item -ItemType Directory -Path $dstDir -Force | Out-Null

$version = "v3.1"
$zipUrl = "https://github.com/Genymobile/scrcpy/releases/download/$version/scrcpy-win64-$version.zip"
$tmpZip = Join-Path $env:TEMP "scrcpy-win64-$version.zip"
$tmpExt = Join-Path $env:TEMP "scrcpy-win64-$version-ext"

if (Test-Path $tmpZip) { Remove-Item $tmpZip -Force }
if (Test-Path $tmpExt) { Remove-Item $tmpExt -Recurse -Force }

Write-Host "Downloading $zipUrl ..."
Invoke-WebRequest -Uri $zipUrl -OutFile $tmpZip -UseBasicParsing -TimeoutSec 120

Write-Host "Extracting minimal runtime files ..."
Expand-Archive -Path $tmpZip -DestinationPath $tmpExt -Force

$files = @("adb.exe", "AdbWinApi.dll", "AdbWinUsbApi.dll", "scrcpy-server")
foreach ($f in $files) {
  $found = Get-ChildItem -Path $tmpExt -Filter $f -Recurse -File | Select-Object -First 1
  if (-not $found) { throw "Missing $f in scrcpy archive" }
  Copy-Item -Path $found.FullName -Destination (Join-Path $dstDir $f) -Force
}

Remove-Item $tmpZip -Force -ErrorAction SilentlyContinue
Remove-Item $tmpExt -Recurse -Force -ErrorAction SilentlyContinue

Write-Host "Done. Installed to $dstDir :"
Get-ChildItem -Path $dstDir | Select-Object Name, Length
