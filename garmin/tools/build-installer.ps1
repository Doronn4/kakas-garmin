<#
Builds the Kakas installer zip to send to people: the app for each watch plus install.cmd.

  powershell -ExecutionPolicy Bypass -File garmin\tools\build-installer.ps1

Makes garmin\dist\kakas-installer-<version>.zip, with:
  install.cmd, install.ps1   double-click install.cmd: signs in, then installs over the cable
  signin.cmd                 signs in again a watch that already has the app
  server.txt                 the Kakas server (ServerUrl in resources\settings\properties.xml)
  kakas-fr965.prg            Forerunner 965
  kakas-venu2.prg            Venu 2
  kakas-vivoactive5.prg      vivoactive 5
  kakas-vivoactive6.prg      vivoactive 6
  kakas-<id>.prg             and the others in the build loop below (the ids in manifest.xml)
  README.txt                 the steps, in Hebrew

  -Sdk <folder>   the Connect IQ SDK (default: the newest one the SDK Manager installed)
  -Key <file>     the developer key (default: %USERPROFILE%\.garmin\developer_key.der)

Builds must have no warnings (see CLAUDE.md), so a warning stops it. The one exception: on a
watch with no glances (the Forerunner 645 Music), the compiler notes that it ignores the glance
annotations and the glance font's scope. Kept ASCII-only, like
install.ps1; README.txt is written from README-installer.txt.
#>
param(
    [string]$Sdk,
    [string]$Key = (Join-Path $env:USERPROFILE '.garmin\developer_key.der')
)

$ErrorActionPreference = 'Stop'
$garmin = Split-Path $PSScriptRoot -Parent

if (-not $Sdk) {
    $root = Join-Path $env:APPDATA 'Garmin\ConnectIQ\Sdks'
    $Sdk = Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
    if (-not $Sdk) { throw "No Connect IQ SDK under $root. Install one with the SDK Manager, or pass -Sdk." }
}
$monkeyc = Join-Path $Sdk 'bin\monkeyc.bat'
if (-not (Test-Path -LiteralPath $monkeyc)) { throw "monkeyc not found: $monkeyc" }
if (-not (Test-Path -LiteralPath $Key)) { throw "Developer key not found: $Key (pass -Key)." }

$version = ([xml](Get-Content -LiteralPath (Join-Path $garmin 'manifest.xml') -Raw)).manifest.application.version
$out = Join-Path $garmin 'dist'
$stage = Join-Path $out "kakas-installer-$version"
if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
New-Item -ItemType Directory -Path $stage -Force | Out-Null

# monkeyc leaves its intermediate files next to the output, so build elsewhere and copy the .prg.
$build = Join-Path $out 'build'
Push-Location $garmin
try {
    foreach ($device in 'fr965', 'venu2', 'vivoactive5', 'vivoactive6', 'fr70', 'fr165', 'fr165m', 'fr170', 'fr170m', 'fr265', 'fr265s', 'venu2s', 'venusq2', 'venusq2m', 'fr245m', 'fr645m', 'fr745', 'fr945', 'fr945lte') {
        Write-Host "Building $device ($version)..."
        $prg = Join-Path $build "kakas-$device.prg"
        # -r, as in the store: with debug information in, a busy day does not fit the glance of the
        # 240 px watches.
        # monkeyc writes warnings to stderr, which 'Stop' would turn into an error: read it as text.
        $ErrorActionPreference = 'Continue'
        $log = & $monkeyc -f monkey.jungle -d $device -o $prg -y $Key -r -w 2>&1 | ForEach-Object { "$_" } | Out-String
        $ErrorActionPreference = 'Stop'
        if ($LASTEXITCODE -ne 0 -or $log -notmatch 'BUILD SUCCESSFUL') { Write-Host $log; throw "Build failed for $device." }
        # A watch with no glances: these two notes are expected, and only these.
        $warnings = ($log -split "`r?`n") | Where-Object {
            $_ -match 'WARNING' -and $_ -notmatch 'Glance applications are not supported for app type' -and
            $_ -notmatch "specifies the 'glance' resource scope, but app type 'widget' does not support glances" }
        if ($warnings) { Write-Host $log; throw "Build for $device has warnings." }
        Copy-Item -LiteralPath $prg -Destination $stage
    }
} finally {
    Pop-Location
    Remove-Item -LiteralPath $build -Recurse -Force -ErrorAction SilentlyContinue
}

Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'install.ps1'), (Join-Path $PSScriptRoot 'install.cmd'), (Join-Path $PSScriptRoot 'signin.cmd') -Destination $stage
# The server the installer signs in with: the same one the app is built with.
$server = (([xml](Get-Content -LiteralPath (Join-Path $garmin 'resources\settings\properties.xml') -Raw)).properties.property |
    Where-Object { $_.id -eq 'ServerUrl' }).'#text'
if (-not $server -or $server -notmatch '^https://') { throw "ServerUrl in properties.xml is not an https address: $server" }
[System.IO.File]::WriteAllText((Join-Path $stage 'server.txt'), $server.Trim(), (New-Object System.Text.ASCIIEncoding))
# UTF-8 with a byte-order mark, so Notepad shows the Hebrew.
$readme = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'README-installer.txt') -Raw -Encoding UTF8
[System.IO.File]::WriteAllText((Join-Path $stage 'README.txt'), $readme.Replace('{version}', $version), (New-Object System.Text.UTF8Encoding $true))

$zip = "$stage.zip"
if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip
Remove-Item -LiteralPath $stage -Recurse -Force
Write-Host "Made $zip" -ForegroundColor Green
