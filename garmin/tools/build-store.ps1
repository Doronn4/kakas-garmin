<#
Builds the package (.iq, every watch in manifest.xml) to upload to the Connect IQ store.

  powershell -ExecutionPolicy Bypass -File garmin\tools\build-store.ps1            the beta app
  powershell -ExecutionPolicy Bypass -File garmin\tools\build-store.ps1 -Public    the public app

Makes garmin\bin\kakas-<version>.iq or garmin\bin\kakas-public-<version>.iq.

Garmin keeps a beta and a public app apart by the app ID, and a beta can't become public. So the
public app has its own ID, below: never change it, or watches stop getting updates. Everything
else comes from manifest.xml, whose ID is the beta's (and the cable installer's).

  -Sdk <folder>   the Connect IQ SDK (default: the newest one the SDK Manager installed)
  -Key <file>     the developer key (default: %USERPROFILE%\.garmin\developer_key.der). Updates
                  must be signed with the same key as the version before them.
#>
param(
    [switch]$Public,
    [string]$Sdk,
    [string]$Key = (Join-Path $env:USERPROFILE '.garmin\developer_key.der')
)

$ErrorActionPreference = 'Stop'
$PublicId = 'e3774dc2ceff49cca171e7cb50ad5bba'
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

$text = [System.IO.File]::ReadAllText((Join-Path $garmin 'manifest.xml'))
$app = ([xml]$text).manifest.application
$jungle = 'monkey.jungle'
$out = "bin\kakas-$($app.version).iq"
if ($Public) {
    # A jungle can't change another one's manifest, so copy both (git ignores the copies).
    $jungle = 'monkey-public.jungle'
    $lines = [System.IO.File]::ReadAllText((Join-Path $garmin 'monkey.jungle'))
    [System.IO.File]::WriteAllText((Join-Path $garmin $jungle), $lines.Replace('project.manifest = manifest.xml', 'project.manifest = manifest-public.xml'))
    $out = "bin\kakas-public-$($app.version).iq"
    [System.IO.File]::WriteAllText((Join-Path $garmin 'manifest-public.xml'), $text.Replace($app.id, $PublicId))
}

Push-Location $garmin
try {
    New-Item -ItemType Directory -Path 'bin' -Force | Out-Null
    if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force }
    Write-Host "Building $out for every watch (a few minutes)..."
    # monkeyc writes warnings to stderr, which 'Stop' would turn into an error: read it as text.
    $ErrorActionPreference = 'Continue'
    $log = & $monkeyc -e -r -f $jungle -o $out -y $Key -w 2>&1 | ForEach-Object { "$_" } | Out-String
    $ErrorActionPreference = 'Stop'
    if ($LASTEXITCODE -ne 0 -or $log -notmatch 'BUILD SUCCESSFUL') { Write-Host $log; throw 'Build failed.' }
    # The Forerunner 645 Music has no glances: these two notes are expected, and only these.
    $warnings = ($log -split "`r?`n") | Where-Object {
        $_ -match 'WARNING' -and $_ -notmatch 'Glance applications are not supported for app type' -and
        $_ -notmatch "specifies the 'glance' resource scope, but app type 'widget' does not support glances" }
    if ($warnings) { Write-Host $log; throw 'The build has warnings.' }
    # The ID inside the package decides which store app an upload belongs to: check it.
    # (A 7-zip archive since SDK 9; Windows' own tar reads both kinds.)
    $packed = ([xml]((& "$env:SystemRoot\System32\tar.exe" -xOf $out manifest.xml) -join "`n")).manifest.application
    $want = if ($Public) { $PublicId } else { $app.id }
    if ($packed.id.Replace('-', '') -ne $want) { throw "The package has app ID $($packed.id), not $want." }
    Write-Host "Made garmin\$out (version $($packed.version), app ID $($packed.id))" -ForegroundColor Green
} finally {
    Pop-Location
}
