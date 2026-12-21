<#
Installs the Kakas watch app on a Garmin watch connected to this computer by USB cable.

Run it by double-clicking install.cmd next to it. It signs the watch in first: it opens the
Kakas sign-in page in the browser and waits for it, the way the watch itself does when it pairs
(POST /watch/pair/start, then /watch/pair/poll). Then it waits for the watch, works out the
model, and copies the matching .prg into the watch's GARMIN\Apps folder, and the watch token
into the app's settings file (GARMIN\Apps\SETTINGS\KAKAS.SET), which the app reads on its
first start. The watch installs the app when the cable is unplugged.

signin.cmd runs the sign-in part alone (-SignInOnly), for a watch that already has the app.

The .prg files are looked for next to this script (kakas-<model>.prg, as in the installer zip
that build-installer.ps1 makes) and then in ..\bin (kakas.prg for the 965 and kakas-<model>.prg
for the others, as the build commands in CLAUDE.md name them).

  -Target <folder>   copy into this folder instead of a connected watch (needs -Model)
  -Server <url>      the Kakas server (default: server.txt next to this script, which
                     build-installer.ps1 writes, else ServerUrl in ..\resources\settings)
  -NoSignIn          install only; the watch then pairs through the phone as before
  -SignInOnly        sign in and copy the settings file only, not the app
  -NoBrowser         print the sign-in link instead of opening the browser
  -Model <id>        the model's id in $Models below (fr965, venu2s, ...): skip detecting it
  -WaitSeconds <n>   how long to wait for a watch to appear (default 90)

Kept ASCII-only: Windows PowerShell 5.1 misreads a script with other characters unless it has
a byte-order mark.
#>
param(
    [string]$Target,
    [string]$Server,
    [switch]$NoSignIn,
    [switch]$SignInOnly,
    [switch]$NoBrowser,
    [ValidateSet('fr965', 'venu2', 'vivoactive5', 'vivoactive6', 'fr70', 'fr165', 'fr165m', 'fr170', 'fr170m', 'fr265', 'fr265s', 'venu2s', 'venusq2', 'venusq2m', 'fr245m', 'fr645m', 'fr745', 'fr945', 'fr945lte')][string]$Model,
    [int]$WaitSeconds = 90
)

$ErrorActionPreference = 'Stop'
$AppName = 'kakas.prg'   # one name on the watch, so installing again replaces the app
$SetName = 'KAKAS.SET'   # its settings: the same name as the .prg
# Windows PowerShell 5.1 may not offer TLS 1.2 by itself.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# Models the app is built for. Pattern: the watch's name as Windows shows it, after Clean-Name
# (which drops the accent of "vivoactive": the i becomes nothing, or a plain i).
$Models = @(
    @{ Id = 'fr965'; Name = 'Forerunner 965'; Pattern = '^Forerunner\s*965$'; Files = @('kakas-fr965.prg', '..\bin\kakas.prg') },
    @{ Id = 'venu2'; Name = 'Venu 2'; Pattern = '^Venu\s*2$'; Files = @('kakas-venu2.prg', '..\bin\kakas-venu2.prg') },
    @{ Id = 'vivoactive5'; Name = 'vivoactive 5'; Pattern = '^vi?voactive\s*5$'; Files = @('kakas-vivoactive5.prg', '..\bin\kakas-vivoactive5.prg') },
    @{ Id = 'vivoactive6'; Name = 'vivoactive 6'; Pattern = '^vi?voactive\s*6$'; Files = @('kakas-vivoactive6.prg', '..\bin\kakas-vivoactive6.prg') },
    @{ Id = 'fr70'; Name = 'Forerunner 70'; Pattern = '^Forerunner\s*70$'; Files = @('kakas-fr70.prg', '..\bin\kakas-fr70.prg') },
    @{ Id = 'fr165'; Name = 'Forerunner 165'; Pattern = '^Forerunner\s*165$'; Files = @('kakas-fr165.prg', '..\bin\kakas-fr165.prg') },
    @{ Id = 'fr165m'; Name = 'Forerunner 165 Music'; Pattern = '^Forerunner\s*165\s*Music$'; Files = @('kakas-fr165m.prg', '..\bin\kakas-fr165m.prg') },
    @{ Id = 'fr170'; Name = 'Forerunner 170'; Pattern = '^Forerunner\s*170$'; Files = @('kakas-fr170.prg', '..\bin\kakas-fr170.prg') },
    @{ Id = 'fr170m'; Name = 'Forerunner 170 Music'; Pattern = '^Forerunner\s*170\s*Music$'; Files = @('kakas-fr170m.prg', '..\bin\kakas-fr170m.prg') },
    @{ Id = 'fr265'; Name = 'Forerunner 265'; Pattern = '^Forerunner\s*265$'; Files = @('kakas-fr265.prg', '..\bin\kakas-fr265.prg') },
    @{ Id = 'fr265s'; Name = 'Forerunner 265S'; Pattern = '^Forerunner\s*265\s*S$'; Files = @('kakas-fr265s.prg', '..\bin\kakas-fr265s.prg') },
    @{ Id = 'venu2s'; Name = 'Venu 2S'; Pattern = '^Venu\s*2\s*S$'; Files = @('kakas-venu2s.prg', '..\bin\kakas-venu2s.prg') },
    @{ Id = 'venusq2'; Name = 'Venu Sq 2'; Pattern = '^Venu\s*Sq\.?\s*2$'; Files = @('kakas-venusq2.prg', '..\bin\kakas-venusq2.prg') },
    @{ Id = 'venusq2m'; Name = 'Venu Sq 2 Music'; Pattern = '^Venu\s*Sq\.?\s*2\s*Music(\s*Edition)?$'; Files = @('kakas-venusq2m.prg', '..\bin\kakas-venusq2m.prg') },
    @{ Id = 'fr245m'; Name = 'Forerunner 245 Music'; Pattern = '^Forerunner\s*245\s*(Music|M)$'; Files = @('kakas-fr245m.prg', '..\bin\kakas-fr245m.prg') },
    @{ Id = 'fr645m'; Name = 'Forerunner 645 Music'; Pattern = '^Forerunner\s*645\s*(Music|M)$'; Files = @('kakas-fr645m.prg', '..\bin\kakas-fr645m.prg') },
    @{ Id = 'fr745'; Name = 'Forerunner 745'; Pattern = '^Forerunner\s*745$'; Files = @('kakas-fr745.prg', '..\bin\kakas-fr745.prg') },
    @{ Id = 'fr945'; Name = 'Forerunner 945'; Pattern = '^Forerunner\s*945$'; Files = @('kakas-fr945.prg', '..\bin\kakas-fr945.prg') },
    @{ Id = 'fr945lte'; Name = 'Forerunner 945 LTE'; Pattern = '^Forerunner\s*945\s*LTE$'; Files = @('kakas-fr945lte.prg', '..\bin\kakas-fr945lte.prg') }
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

# Copy a file into a folder on the watch (MTP) as $destName, and wait until it is all there.
function Copy-ToMtp($folder, [string]$src, [string]$destName) {
    $size = (Get-Item -LiteralPath $src).Length
    # Stage the file under its name on the watch: CopyHere keeps the name.
    $stage = Join-Path ([System.IO.Path]::GetTempPath()) ("kakas-install-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $stage | Out-Null
    $staged = Join-Path $stage $destName
    Copy-Item -LiteralPath $src -Destination $staged
    try {
        # 4 = no progress dialog, 16 = yes to all (replace), 1024 = no error dialog
        $folder.CopyHere($staged, 4 + 16 + 1024)
        # CopyHere returns at once; the copy runs in the background.
        for ($i = 0; $i -lt 60; $i++) {
            Start-Sleep -Milliseconds 500
            $item = @($folder.Items()) | Where-Object { $_.Name -ieq $destName } | Select-Object -First 1
            if ($item -and (Item-Size $item) -eq $size) { return $true }
        }
        return $false
    } finally {
        Start-Sleep -Seconds 1
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# The SETTINGS folder under Apps (MTP), made if the watch has none yet.
function Mtp-Subfolder($folder, [string]$name) {
    $f = @($folder.Items()) | Where-Object { $_.Name -ieq $name } | Select-Object -First 1
    if (-not $f) {
        $folder.NewFolder($name)
        for ($i = 0; $i -lt 20 -and -not $f; $i++) {
            Start-Sleep -Milliseconds 500
            $f = @($folder.Items()) | Where-Object { $_.Name -ieq $name } | Select-Object -First 1
        }
    }
    if ($f) { return $f.GetFolder }
    return $null
}

# The Kakas server: -Server, else server.txt (from build-installer.ps1), else the app's own setting.
function Server-Url {
    if ($Server) { return $Server.TrimEnd('/') }
    $txt = Join-Path $PSScriptRoot 'server.txt'
    if (Test-Path -LiteralPath $txt) { return (Get-Content -LiteralPath $txt -Raw).Trim().TrimEnd('/') }
    $xml = Join-Path $PSScriptRoot '..\resources\settings\properties.xml'
    try {
        $p = ([xml](Get-Content -LiteralPath $xml -Raw)).properties.property | Where-Object { $_.id -eq 'ServerUrl' }
        return ([string]$p.'#text').Trim().TrimEnd('/')
    } catch { return $null }
}

function BE32([int]$n) { return [byte[]]@((($n -shr 24) -band 255), (($n -shr 16) -band 255), (($n -shr 8) -band 255), ($n -band 255)) }

# An app settings file (.SET) holding string properties, the way the Connect IQ simulator
# writes it: a string table (each string as a 2-byte length, its UTF-8 bytes and a 0), then
# the properties as a dictionary whose keys and values point into that table.
function Settings-Bytes($props) {
    $strs = New-Object 'System.Collections.Generic.List[byte]'
    $body = New-Object 'System.Collections.Generic.List[byte]'
    $at = New-Object 'System.Collections.Generic.Dictionary[string,int]'
    $body.Add(0x0B); $body.AddRange([byte[]](BE32 $props.Count))
    foreach ($k in $props.Keys) {
        foreach ($str in @([string]$k, [string]$props[$k])) {
            if (-not $at.ContainsKey($str)) {
                $at[$str] = $strs.Count
                $b = [Text.Encoding]::UTF8.GetBytes($str + [char]0)
                $strs.Add([byte](($b.Length -shr 8) -band 255)); $strs.Add([byte]($b.Length -band 255)); $strs.AddRange($b)
            }
            $body.Add(0x03); $body.AddRange([byte[]](BE32 $at[$str]))
        }
    }
    $out = New-Object 'System.Collections.Generic.List[byte]'
    $out.AddRange([byte[]](0xAB, 0xCD, 0xAB, 0xCD)); $out.AddRange([byte[]](BE32 $strs.Count)); $out.AddRange($strs)
    $out.AddRange([byte[]](0xDA, 0x7A, 0xDA, 0x7A)); $out.AddRange([byte[]](BE32 $body.Count)); $out.AddRange($body)
    return ,$out.ToArray()
}

function Key-Pressed([string]$key) {
    try {
        while ([Console]::KeyAvailable) {
            if ([Console]::ReadKey($true).Key -eq $key) { return $true }
        }
    } catch { }
    return $false
}

# Sign in in the browser and get a watch token, as the watch does when it pairs. Returns the
# token, or $null to install without one (no server, skipped, or timed out).
function Sign-In([string]$url) {
    try {
        $start = Invoke-RestMethod -Method Post -Uri "$url/watch/pair/start" -ContentType 'application/json' -Body '{}' -TimeoutSec 20
    } catch {
        Say "Could not reach the Kakas server: $($_.Exception.Message)" 'Yellow'
        return $null
    }
    Say 'Step 1 of 2: sign in.' 'Cyan'
    Say 'A browser window opens on the Kakas page. Sign in there, then press the blue button that'
    Say 'connects the watch. This window carries on by itself.'
    Say "If no window opens, go to: $($start.link)"
    Say 'Press S here to skip; the watch can then connect through your phone instead.' 'DarkGray'
    if (-not $NoBrowser) { try { Start-Process $start.link } catch { } }
    $interval = [math]::Max([int]$start.interval, 2)
    $deadline = (Get-Date).AddSeconds([int]$start.expires_in)
    $body = @{ device_code = $start.device_code } | ConvertTo-Json -Compress
    $next = Get-Date
    while ((Get-Date) -lt $deadline) {
        if (Key-Pressed 'S') { Say 'Skipped signing in.' 'Yellow'; return $null }
        if ((Get-Date) -ge $next) {
            $next = (Get-Date).AddSeconds($interval)
            try {
                $r = Invoke-RestMethod -Method Post -Uri "$url/watch/pair/poll" -ContentType 'application/json' -Body $body -TimeoutSec 20
                if ($r.token) { Say 'Signed in.' 'Green'; return [string]$r.token }
            } catch {
                $code = 0
                try { $code = [int]$_.Exception.Response.StatusCode } catch { }
                if ($code -eq 404) { break }   # expired, or used
            }
        }
        Start-Sleep -Milliseconds 200
    }
    Say 'The sign-in page was not completed in time. Installing without it.' 'Yellow'
    return $null
}

Say ''
Say 'Kakas watch app installer' 'Cyan'
Say ''

if ($SignInOnly -and $NoSignIn) { Fail 'Give -SignInOnly or -NoSignIn, not both.' }

# Sign in first, while the cable may still be in a drawer.
$token = $null
if (-not $NoSignIn) {
    $url = Server-Url
    if (-not $url) { Fail 'No Kakas server address: give -Server <url>.' }
    $token = Sign-In $url
    if ($SignInOnly -and -not $token) { Fail 'Not signed in, so nothing was copied.' }
    Say ''
}

# The settings file with the token, written to a temporary folder and deleted after copying.
$setFile = $null
if ($token) {
    $setDir = Join-Path ([System.IO.Path]::GetTempPath()) ("kakas-set-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $setDir | Out-Null
    $setFile = Join-Path $setDir $SetName
    $props = [ordered]@{ ServerUrl = $url; PairToken = $token }
    [System.IO.File]::WriteAllBytes($setFile, (Settings-Bytes $props))
}

try {
    # A folder given by hand (a watch mounted as a drive, or a test): it stands for GARMIN\Apps.
    if ($Target) {
        if (-not (Test-Path -LiteralPath $Target)) { Fail "Folder not found: $Target" }
        if (-not $SignInOnly) {
            if (-not $Model) { Fail ('With -Target, also give -Model: ' + (($Models | ForEach-Object { $_.Id }) -join ', ') + '.') }
            $m = $Models | Where-Object { $_.Id -eq $Model }
            $prg = Find-Prg $m
            if (-not $prg) { Fail "No app file for the $($m.Name) next to this script." }
            Copy-Item -LiteralPath $prg -Destination (Join-Path $Target $AppName) -Force
            Say "Copied $(Split-Path $prg -Leaf) to $(Join-Path $Target $AppName)." 'Green'
        }
        if ($setFile) {
            $dir = Join-Path $Target 'SETTINGS'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Copy-Item -LiteralPath $setFile -Destination (Join-Path $dir $SetName) -Force
            Say "Wrote the sign-in to $(Join-Path $dir $SetName)." 'Green'
        }
        exit 0
    }

    # Wait for a watch.
    if ($token -and -not $SignInOnly) { Say 'Step 2 of 2: install.' 'Cyan' }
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
    Say "Found: $name" 'Green'

    $others = @()
    if (-not $SignInOnly) {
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
        Say "Installing $(Split-Path $prg -Leaf) ($([math]::Round($size / 1KB)) KB)..."

        if ($w.Kind -eq 'drive') {
            Copy-Item -LiteralPath $prg -Destination (Join-Path $w.Apps $AppName) -Force
            $ok = (Get-Item -LiteralPath (Join-Path $w.Apps $AppName)).Length -eq $size
            $others = @(Get-ChildItem -LiteralPath $w.Apps -Filter 'kakas*.prg' | Where-Object { $_.Name -ine $AppName } | ForEach-Object { $_.Name })
        } else {
            $ok = Copy-ToMtp $w.Apps $prg $AppName
            $others = @(@($w.Apps.Items()) | Where-Object { $_.Name -like 'kakas*.prg' -and $_.Name -ine $AppName } | ForEach-Object { $_.Name })
        }
        if (-not $ok) { Fail 'The copy did not finish. Unplug the watch, plug it in again, and run this again.' }
    }

    $signed = $false
    if ($setFile) {
        if ($w.Kind -eq 'drive') {
            $dir = Join-Path $w.Apps 'SETTINGS'
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            Copy-Item -LiteralPath $setFile -Destination (Join-Path $dir $SetName) -Force
            $signed = Test-Path -LiteralPath (Join-Path $dir $SetName)
        } else {
            $dir = Mtp-Subfolder $w.Apps 'SETTINGS'
            if ($dir) { $signed = Copy-ToMtp $dir $setFile $SetName }
        }
        if (-not $signed) {
            if ($SignInOnly) { Fail 'Could not copy the sign-in to the watch. Unplug it, plug it in again, and run this again.' }
            Say 'Could not copy the sign-in to the watch; it will connect through your phone instead.' 'Yellow'
        }
    }

    Say ''
    Say 'Done.' 'Green'
    if ($others.Count -gt 0) {
        Say ("The watch also has an older copy: " + ($others -join ', ') + ". Delete it in File Explorer (GARMIN\Apps) so the app is not listed twice.") 'Yellow'
    }
    if ($signed) {
        Say 'Now unplug the watch and open Kakas on it: it is already connected to your account.'
    } else {
        Say 'Now unplug the watch: it installs the app when the cable comes out.'
        Say 'Then open Kakas on the watch. To connect it to your account, it sends a link to your phone.'
    }
    exit 0
} finally {
    if ($setFile) { Remove-Item -LiteralPath (Split-Path $setFile) -Recurse -Force -ErrorAction SilentlyContinue }
}
