<#
Installs the Kakas watch app on a Garmin watch connected to this computer by USB cable.

Run it by double-clicking install.cmd next to it. It waits for the watch, works out the model,
and copies the matching .prg into the watch's GARMIN\Apps folder. The watch installs the app
when the cable is unplugged.

The .prg files are looked for next to this script (kakas-<model>.prg, as in the installer zip
that build-installer.ps1 makes) and then in ..\bin (kakas.prg for the 965 and kakas-<model>.prg
for the others, as the build commands in CLAUDE.md name them).

  -Target <folder>   copy into this folder instead of a connected watch (needs -Model)
  -Model <id>        fr965, venu2, vivoactive5 or vivoactive6: skip detecting the model
  -WaitSeconds <n>   how long to wait for a watch to appear (default 90)

Kept ASCII-only: Windows PowerShell 5.1 misreads a script with other characters unless it has
a byte-order mark.
#>
param(
    [string]$Target,
    [ValidateSet('fr965', 'venu2', 'vivoactive5', 'vivoactive6')][string]$Model,
    [int]$WaitSeconds = 90
)

$ErrorActionPreference = 'Stop'
$AppName = 'kakas.prg'   # one name on the watch, so installing again replaces the app

# Models the app is built for. Pattern: the watch's name as Windows shows it, after Clean-Name
# (which drops the accent of "vivoactive": the i becomes nothing, or a plain i).
$Models = @(
    @{ Id = 'fr965'; Name = 'Forerunner 965'; Pattern = '^Forerunner\s*965$'; Files = @('kakas-fr965.prg', '..\bin\kakas.prg') },
    @{ Id = 'venu2'; Name = 'Venu 2'; Pattern = '^Venu\s*2$'; Files = @('kakas-venu2.prg', '..\bin\kakas-venu2.prg') },
    @{ Id = 'vivoactive5'; Name = 'vivoactive 5'; Pattern = '^vi?voactive\s*5$'; Files = @('kakas-vivoactive5.prg', '..\bin\kakas-vivoactive5.prg') },
    @{ Id = 'vivoactive6'; Name = 'vivoactive 6'; Pattern = '^vi?voactive\s*6$'; Files = @('kakas-vivoactive6.prg', '..\bin\kakas-vivoactive6.prg') }
)

function Say([string]$text, [string]$color = 'Gray') { Write-Host $text -ForegroundColor $color }
function Fail([string]$text) { Say ''; Say $text 'Red'; exit 1 }

function Find-Prg($m) {
    foreach ($f in $m.Files) {
        $p = Join-Path $PSScriptRoot $f
        if (Test-Path -LiteralPath $p) { return (Resolve-Path -LiteralPath $p).Path }
    }
    return $null
}

function Clean-Name([string]$name) {
    # "Forerunner(R) 965" -> "Forerunner 965"
    return (($name -replace '[^\x20-\x7E]', '') -replace '\s+', ' ').Trim()
}

function Model-For([string]$name) {
    $clean = Clean-Name $name
    foreach ($m in $Models) { if ($clean -match $m.Pattern) { return $m } }
    return $null
}

function Item-Size($item) {
    try { return [long]$item.ExtendedProperty('Size') } catch { return [long]$item.Size }
}

# A watch over MTP (the usual case): "This PC" > <watch> > <storage> > GARMIN > Apps.
function Find-MtpWatches {
    $found = @()
    $shell = New-Object -ComObject Shell.Application
    foreach ($dev in @($shell.NameSpace(17).Items())) {
        if (-not $dev.IsFolder -or $dev.Path -match '^[A-Za-z]:\\?$') { continue }   # drives: see Find-DriveWatches
        try { $storages = @($dev.GetFolder.Items()) } catch { continue }
        foreach ($st in $storages) {
            try {
                $garmin = @($st.GetFolder.Items()) | Where-Object { $_.Name -eq 'GARMIN' } | Select-Object -First 1
                if (-not $garmin) { continue }
                $apps = @($garmin.GetFolder.Items()) | Where-Object { $_.Name -eq 'Apps' } | Select-Object -First 1
                if (-not $apps) { continue }
                $found += [pscustomobject]@{ Name = $dev.Name; Apps = $apps.GetFolder; Kind = 'mtp' }
            } catch { }
        }
    }
    return $found
}

# Older watches show up as a USB drive with GARMIN\Apps on it.
function Find-DriveWatches {
    $found = @()
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        if ($d.DriveType -ne 'Removable' -or -not $d.IsReady) { continue }
        $apps = Join-Path $d.RootDirectory.FullName 'GARMIN\Apps'
        if (-not (Test-Path -LiteralPath $apps)) { continue }
        $name = $d.VolumeLabel
        $xml = Join-Path $d.RootDirectory.FullName 'GARMIN\GarminDevice.xml'
        try { $name = ([xml](Get-Content -LiteralPath $xml -Raw)).Device.Model.Description } catch { }
        $found += [pscustomobject]@{ Name = $name; Apps = $apps; Kind = 'drive' }
    }
    return $found
}

# What Windows sees on USB when the watch does not show up, for a useful hint.
function Usb-Hint {
    try {
        $bad = Get-PnpDevice -PresentOnly -ErrorAction Stop |
            Where-Object { $_.InstanceId -match 'VID_0000|VID_091E' -and $_.Status -ne 'OK' }
        if ($bad) {
            return "Windows sees a USB device it cannot read ($(@($bad)[0].FriendlyName)).`n" +
                "That is usually the cable or the clip. Try: unplug and plug in again with the clip`n" +
                "seated flat; another USB port on the computer itself (not a hub); another cable;`n" +
                "restart the watch (hold LIGHT about 15 s)."
        }
    } catch { }
    return "No watch found. Connect it with its charging cable, wake it up, and check that`n" +
        "File Explorer shows it under This PC. If the watch asks about USB mode, choose`n" +
        "MTP / Garmin. A charge-only cable will not work."
}

function Copy-ToMtp($appsFolder, [string]$prg, [long]$size) {
    # Stage the file as kakas.prg so it lands on the watch under that name.
    $stage = Join-Path ([System.IO.Path]::GetTempPath()) ("kakas-install-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $stage | Out-Null
    $staged = Join-Path $stage $AppName
    Copy-Item -LiteralPath $prg -Destination $staged
    try {
        # 4 = no progress dialog, 16 = yes to all (replace), 1024 = no error dialog
        $appsFolder.CopyHere($staged, 4 + 16 + 1024)
        # CopyHere returns at once; the copy runs in the background.
        for ($i = 0; $i -lt 60; $i++) {
            Start-Sleep -Milliseconds 500
            $item = @($appsFolder.Items()) | Where-Object { $_.Name -ieq $AppName } | Select-Object -First 1
            if ($item -and (Item-Size $item) -eq $size) { return $true }
        }
        return $false
    } finally {
        Start-Sleep -Seconds 1
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Say ''
Say 'Kakas watch app installer' 'Cyan'
Say ''

# A folder given by hand (a watch mounted as a drive, or a test).
if ($Target) {
    if (-not $Model) { Fail 'With -Target, also give -Model (fr965, venu2, vivoactive5 or vivoactive6).' }
    $m = $Models | Where-Object { $_.Id -eq $Model }
    $prg = Find-Prg $m
    if (-not $prg) { Fail "No app file for the $($m.Name) next to this script." }
    if (-not (Test-Path -LiteralPath $Target)) { Fail "Folder not found: $Target" }
    Copy-Item -LiteralPath $prg -Destination (Join-Path $Target $AppName) -Force
    Say "Copied $(Split-Path $prg -Leaf) to $(Join-Path $Target $AppName)." 'Green'
    exit 0
}

# Wait for a watch.
$watches = @()
$deadline = (Get-Date).AddSeconds($WaitSeconds)
$said = $false
while ($true) {
    $watches = @(Find-MtpWatches) + @(Find-DriveWatches)
    if ($watches.Count -gt 0 -or (Get-Date) -gt $deadline) { break }
    if (-not $said) { Say 'Waiting for the watch... connect it by cable now.' 'Yellow'; $said = $true }
    Start-Sleep -Seconds 2
}
if ($watches.Count -eq 0) { Fail (Usb-Hint) }
if ($watches.Count -gt 1) {
    Fail ("More than one Garmin device is connected (" + (($watches | ForEach-Object { Clean-Name $_.Name }) -join ', ') +
        "). Connect only the watch to install on, then run this again.")
}
$w = $watches[0]
$name = Clean-Name $w.Name

# Which build.
if ($Model) {
    $m = $Models | Where-Object { $_.Id -eq $Model }
} else {
    $m = Model-For $w.Name
    if (-not $m) {
        Fail ("Found ""$name"", but Kakas is built only for: " + (($Models | ForEach-Object { $_.Name }) -join ', ') + '.')
    }
}
$prg = Find-Prg $m
if (-not $prg) { Fail "The app file for the $($m.Name) is missing next to this script." }
$size = (Get-Item -LiteralPath $prg).Length
Say "Found: $name" 'Green'
Say "Installing $(Split-Path $prg -Leaf) ($([math]::Round($size / 1KB)) KB)..."

if ($w.Kind -eq 'drive') {
    Copy-Item -LiteralPath $prg -Destination (Join-Path $w.Apps $AppName) -Force
    $ok = (Get-Item -LiteralPath (Join-Path $w.Apps $AppName)).Length -eq $size
    $others = @(Get-ChildItem -LiteralPath $w.Apps -Filter 'kakas*.prg' | Where-Object { $_.Name -ine $AppName } | ForEach-Object { $_.Name })
} else {
    $ok = Copy-ToMtp $w.Apps $prg $size
    $others = @(@($w.Apps.Items()) | Where-Object { $_.Name -like 'kakas*.prg' -and $_.Name -ine $AppName } | ForEach-Object { $_.Name })
}
if (-not $ok) { Fail 'The copy did not finish. Unplug the watch, plug it in again, and run this again.' }

Say ''
Say 'Done.' 'Green'
if ($others.Count -gt 0) {
    Say ("The watch also has an older copy: " + ($others -join ', ') + ". Delete it in File Explorer (GARMIN\Apps) so the app is not listed twice.") 'Yellow'
}
Say 'Now unplug the watch: it installs the app when the cable comes out.'
Say 'Then open Kakas on the watch. To connect it to your account, it sends a link to your phone.'
exit 0
