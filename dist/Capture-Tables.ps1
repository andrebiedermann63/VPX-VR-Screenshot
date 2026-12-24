<#
.SYNOPSIS
  Creates VR pictures (table + backbox) or short videos of many Visual Pinball X tables automatically.

.DESCRIPTION
  Starts VPX 10.8.1 (BGFX) or 10.8 (GL) for every table in VR mode, but with the virtual headset
  "VPX Capture Runtime" instead of a real one. The runtime is activated only for this process
  through XR_RUNTIME_JSON, the system wide OpenXR/SteamVR selection stays unchanged.
  After the configured wait a PNG (or MP4/OGV) is saved and VPX is closed.

.EXAMPLE
  .\Capture-Tables.ps1 -VpxExe "C:\vPinball\VisualPinball\VPinballX_BGFX64.exe" -TablesDir "C:\vPinball\VisualPinball\Tables"

.EXAMPLE
  # Adjust the camera: one table, VPX stays open, the picture is refreshed every 2 s
  .\Capture-Tables.ps1 -VpxExe "...\VPinballX_BGFX64.exe" -Table "C:\...\Tables\Fire (Williams 1987).vpx" -Tune
.EXAMPLE
  .\Capture-Tables.ps1 -Variant C -Force      # only the tables of VPX variant C, new pictures
#>
[CmdletBinding()]
param(
    [string]$VpxExe,         # VPX program of variant A (overrides the settings)
    [string]$TablesDir,
    [string]$Table,
    [string]$OutDir,
    [string]$Filter = '*',
    [string]$BaseIni,
    [string]$CaptureIni,
    [string]$RuntimeDir,
    [int]$Delay = 0,
    [int]$Timeout = 0,
    [string[]]$KillAfterEach,  # helper programs to end after each table (default from settings)
    [switch]$Force,
    [switch]$KeepOrphans,
    [switch]$PicturesInTablesFolder,
    [string]$VpxVersion,     # variant A: '10.8.1' (BGFX, default), '10.8' (GL, OpenComposite) or '10.9'
    [string]$VpxArguments,   # variant A: start options before the table path, e.g. '-minimized -play'
    [string]$Mode,           # 'picture' (PNG, default) or 'video' (MP4/OGV, camera swing)
    [switch]$Tune,
    [switch]$AddBackglass,
    [switch]$UseCaptureIni,  # own VPX ini through -Ini (crashes some 10.8.1 builds, therefore off by default)
    [string]$TablesCsv,      # table list with the column VPX (variant A-D per table), e.g. the launcher's tables.csv
    [string]$Variant         # only tables of this VPX variant (A, B, C or D)
)

$ErrorActionPreference = 'Stop'

# Script folder (PowerShell 5.1 does not always provide $PSScriptRoot in parameter defaults)
$ScriptDir = $PSScriptRoot
if (-not $ScriptDir) { $ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition }
if (-not $CaptureIni) { $CaptureIni = Join-Path $ScriptDir 'VPinballX-capture.ini' }
if (-not $RuntimeDir) { $RuntimeDir = Join-Path $ScriptDir 'runtime' }

# ---------------------------------------------------------------------------------------------
# Defaults from Capture-Settings.ini (command line parameters win)
# ---------------------------------------------------------------------------------------------
$settingsFile = Join-Path $ScriptDir 'Capture-Settings.ini'
function CfgValue($name) {
    if (-not (Test-Path -LiteralPath $settingsFile)) { return $null }
    if (-not ('VpxCfgIni' -as [type])) {
        Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class VpxCfgIni {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern int GetPrivateProfileString(string section, string key, string def, StringBuilder ret, int size, string file);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern bool WritePrivateProfileString(string section, string key, string value, string file);
    public static string Get(string section, string key, string file) {
        var sb = new StringBuilder(2048);
        GetPrivateProfileString(section, key, "", sb, 2048, file);
        return sb.ToString();
    }
    public static void Set(string section, string key, string value, string file) {
        WritePrivateProfileString(section, key, value, file);
    }
}
'@
    }
    foreach ($section in @('Pfade', 'Optionen')) {
        $v = [VpxCfgIni]::Get($section, $name, $settingsFile).Trim().Trim('"')
        if ($v -ne '') { return $v }
    }
    return $null
}
# VPX variants A-D and the table list (shared with Setup.ps1)
. (Join-Path $ScriptDir 'VpxVariants.ps1')
if (-not $TablesDir -and -not $Table) { $TablesDir = CfgValue 'TablesDir' }
if ($PSBoundParameters.ContainsKey('OutDir') -eq $false -and (CfgValue 'OutDir')) { $OutDir = CfgValue 'OutDir' }
if (-not $PSBoundParameters.ContainsKey('Filter') -and (CfgValue 'Filter')) { $Filter = CfgValue 'Filter' }
if (-not $KillAfterEach) {
    $cfgKill = CfgValue 'CloseAfterTable'
    if (-not $cfgKill) { $cfgKill = 'B2SBackglassServerEXE, PinUpDisplay, PinUpPlayer' }
    $KillAfterEach = @($cfgKill -split '[,;]' | ForEach-Object { $_.Trim() -replace '\.exe$', '' } | Where-Object { $_ })
}
# Names match as prefixes: 'PinUpDisplay' also covers PinUpDisplayX.exe / PinUpDisplayX2.exe, 'PinUpPlayer' PinUpPlayer160y.exe
$KillAfterEach = @($KillAfterEach | ForEach-Object { if ($_ -match '[\*\?]') { $_ } else { $_ + '*' } })
# Seconds an error dialog of the table script may stay open before the table is given up (0 = off)
$script:ErrorWait = 10
$cfgErr = CfgValue 'ErrorDialogWait'
if ($cfgErr -match '^\d+$') { $script:ErrorWait = [int]$cfgErr }
if ($Timeout -le 0) { $Timeout = if (CfgValue 'Timeout') { [int](CfgValue 'Timeout') } else { 120 } }
$deleteOrphans = (-not $KeepOrphans) -and ((CfgValue 'DeleteOrphans') -ne '0')
if (-not $OutDir) { $OutDir = Join-Path $ScriptDir 'screenshots' }
if (-not $PicturesInTablesFolder -and (CfgValue 'PicturesInTablesFolder') -eq '1') { $PicturesInTablesFolder = $true }
if (-not $Mode) { $Mode = CfgValue 'CaptureMode' }
if ($Mode -ne 'video' -or $Tune) { $Mode = 'picture' }   # the live preview always makes pictures
$videoFormat = if ((CfgValue 'VideoFormat') -eq 'ogv') { 'ogv' } else { 'mp4' }   # ogv = Ogg Theora (e.g. for Godot)
$ext = if ($Mode -eq 'video') { '.' + $videoFormat } else { '.png' }
$env:VPXCAPTURE_MODE = $Mode
if ($Mode -eq 'video') { $Timeout += 60 }   # recording + encoding take longer
# VPX variants A-D. -VpxExe / -VpxVersion / -VpxArguments on the command line change variant A.
$cliArgs = if ($PSBoundParameters.ContainsKey('VpxArguments')) { $VpxArguments } else { $null }
$script:variants = Get-VpxVariants {
    param($k)
    if ($k -eq 'VpxExe' -and $VpxExe) { return $VpxExe }
    if ($k -eq 'VpxVersion' -and $VpxVersion) { return $VpxVersion }
    if ($k -eq 'VpxArguments' -and $cliArgs) { return $cliArgs }
    return (CfgValue $k)
}
# Table list: which table uses which variant (only read, never written)
if (-not $TablesCsv) { $TablesCsv = CfgValue 'TablesCsv' }
$script:csv = $null
if ($TablesCsv) {
    if (-not (Test-Path -LiteralPath $TablesCsv -PathType Leaf)) { throw "Table list (CSV) not found: $TablesCsv  (Setup, tab VPX: choose the file or empty the field)" }
    $script:csv = Read-TablesCsv $TablesCsv
}
if (-not $PSBoundParameters.ContainsKey('Variant')) { $Variant = CfgValue 'VariantFilter' }
$Variant = ([string]$Variant).Trim().ToUpperInvariant()
if ($Variant -and $VpxVariantLetters -notcontains $Variant) { throw "Unknown variant filter '$Variant' (use A, B, C or D)." }
if ($Table) { $Variant = '' }   # one table (preview / -Table): never filtered
# Pictures next to the tables: logs go to <tool>\logs, orphan deletion is disabled (the tables folder may hold other PNGs)
if ($PicturesInTablesFolder) { $LogDir = Join-Path $ScriptDir 'logs'; $deleteOrphans = $false } else { $LogDir = $OutDir }
# An elevated PowerShell ignores XR_RUNTIME_JSON (OpenXR loader security rule): VPX would talk to the real
# headset runtime (OpenComposite: XR_ERROR_FORM_FACTOR_UNAVAILABLE). So the batch must not run as administrator.
$isAdmin = $false
try { $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch {}
if ($isAdmin) {
    Write-Host 'This window runs as administrator. VPX would then ignore the virtual headset (OpenXR rule).' -ForegroundColor Red
    Write-Host 'Please start Setup.exe / Capture.exe normally (not "Run as administrator").' -ForegroundColor Red
    throw 'Started as administrator.'
}
if (-not @($script:variants.Values | Where-Object { $_.Exe }).Count) { throw "No VPX program set: choose it in Setup.exe (tab VPX) or pass -VpxExe." }

function Write-Info($msg) { Write-Host $msg -ForegroundColor Cyan }
$verFile = Join-Path $ScriptDir 'VERSION.txt'
$appVersion = if (Test-Path -LiteralPath $verFile) { ([IO.File]::ReadAllText($verFile)).Trim() } else { '?' }
Write-Host "VPX VR Screenshot v$appVersion" -ForegroundColor White

# ---------------------------------------------------------------------------------------------
# INI helper (keeps everything else in the file untouched)
# ---------------------------------------------------------------------------------------------
function Set-IniValues([string]$Path, [hashtable]$Values) {
    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $Path) { foreach ($l in [IO.File]::ReadAllLines($Path)) { $lines.Add($l) } }
    foreach ($section in $Values.Keys) {
        foreach ($key in $Values[$section].Keys) {
            $value = $Values[$section][$key]
            $secStart = -1; $secEnd = $lines.Count
            for ($i = 0; $i -lt $lines.Count; $i++) {
                $t = $lines[$i].Trim()
                if ($t -match '^\[(.+)\]$') {
                    if ($secStart -ge 0) { $secEnd = $i; break }
                    if ($Matches[1].Trim() -ieq $section) { $secStart = $i }
                }
            }
            if ($secStart -lt 0) {
                if ($lines.Count -gt 0 -and $lines[$lines.Count - 1].Trim() -ne '') { $lines.Add('') }
                $lines.Add("[$section]"); $lines.Add("$key = $value")
                continue
            }
            $found = $false
            for ($i = $secStart + 1; $i -lt $secEnd; $i++) {
                if ($lines[$i] -match ('^\s*' + [regex]::Escape($key) + '\s*=')) { $lines[$i] = "$key = $value"; $found = $true; break }
            }
            if (-not $found) {
                $insert = $secEnd
                while ($insert -gt $secStart + 1 -and $lines[$insert - 1].Trim() -eq '') { $insert-- }
                $lines.Insert($insert, "$key = $value")
            }
        }
    }
    [IO.File]::WriteAllLines($Path, $lines, (New-Object System.Text.UTF8Encoding($false)))
}

function Show-Diagnostics($proc, $stopwatch) {
    $code = $null; try { $code = $proc.ExitCode } catch {}
    Write-Host ("  VPX ran {0:N1} s, exit code: {1}" -f $stopwatch.Elapsed.TotalSeconds, $code) -ForegroundColor Yellow
    if ($code -ne $null -and $code -ne 0) {
        # Crash: ask the Windows event log for the faulting module
        try {
            $ev = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1000; StartTime = (Get-Date).AddMinutes(-3) } -ErrorAction Stop |
                Where-Object { $_.Message -match 'VPinballX' } | Select-Object -First 1
            if ($ev) {
                Write-Host '  Windows error report:' -ForegroundColor Yellow
                ($ev.Message -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -First 8 | ForEach-Object { Write-Host "    $_" }
            }
        } catch {}
    }
    $rtLog = $env:VPXCAPTURE_LOG
    if ($rtLog -and (Test-Path -LiteralPath $rtLog)) {
        Write-Host "  Last lines of $rtLog :" -ForegroundColor Yellow
        Get-Content -LiteralPath $rtLog -Tail 15 | ForEach-Object { Write-Host "    $_" }
    } else {
        Write-Host "  No runtime log: VPX never loaded the virtual headset." -ForegroundColor Yellow
    }
    $vpxLogs = @()
    if ($script:cur) {
        $vpxLogs += (Join-Path (Split-Path -Parent $script:cur.Exe) 'vpinball.log')
        if ($script:cur.Ini) { $vpxLogs += (Join-Path (Split-Path -Parent $script:cur.Ini) 'vpinball.log') }
    }
    $vpxLogs = @($vpxLogs | Select-Object -Unique)
    foreach ($l in $vpxLogs) {
        if (Test-Path -LiteralPath $l) {
            Write-Host "  Last lines of $l :" -ForegroundColor Yellow
            Get-Content -LiteralPath $l -Tail 25 | ForEach-Object { Write-Host "    $_" }
        }
    }
}

# ---------------------------------------------------------------------------------------------
# Checks
# ---------------------------------------------------------------------------------------------
$runtimeJson = Join-Path $RuntimeDir 'vpxcapture_runtime.json'
$runtimeDll = Join-Path $RuntimeDir 'vpx_xr_capture.dll'
$runtimeIni = Join-Path $RuntimeDir 'vpxcapture.ini'
foreach ($f in @($runtimeJson, $runtimeDll, $runtimeIni)) { if (-not (Test-Path -LiteralPath $f)) { throw "Missing: $f" } }

$tables = @()
if ($Table) {
    $tables = @(Get-Item -LiteralPath $Table)
} elseif ($TablesDir) {
    $tables = @(Get-ChildItem -LiteralPath $TablesDir -Recurse -File -Filter '*.vpx' | Where-Object { $_.Name -like $Filter } | Sort-Object Name, FullName)
} else {
    throw 'Please set a tables folder (TablesDir) or pass -Table.'
}
if ($Tune -and $tables.Count -ne 1) { throw 'Tune mode needs exactly one table (-Table).' }
if ($tables.Count -eq 0) { throw 'No .vpx files found.' }

# Variant of every table (table list, column VPX; empty or not in the list = A), filter, order A-D
$jobs = @()
# Path relative to the tables folder ("Folder\Table.vpx" for one folder per table); also for -Table
$relBase = if ($TablesDir) { $TablesDir } else { CfgValue 'TablesDir' }
foreach ($t in $tables) {
    $rel = Get-TableRelPath $relBase $t.FullName
    $rv = Resolve-TableVariant $script:csv $rel
    # Start file: <table>.bat beside <table>.vpx is started instead of VPX
    $bat = [IO.Path]::ChangeExtension($t.FullName, '.bat')
    if (-not (Test-Path -LiteralPath $bat -PathType Leaf)) { $bat = '' }
    $jobs += [pscustomobject]@{ Table = $t; Rel = $rel; Letter = $rv.Letter; Raw = $rv.Raw; NotInList = $rv.NotInList; Why = $rv.Why; Note = $rv.Note; Bat = $bat }
}
# Lines of the table list that cannot be used: Filename not allowed, or no .vpx at that place
$csvInvalid = @(); $csvMissing = @()
if ($script:csv) {
    $csvInvalid = @($script:csv.Invalid)
    if ($TablesDir -and -not $Table -and $Filter -eq '*') {
        # A line without a folder is found in any folder; a line with a folder only at that place
        $foundLeaf = @{}
        foreach ($t in $tables) { $foundLeaf[$t.Name.ToLowerInvariant()] = $true }
        foreach ($e in $script:csv.Entries) {
            if ($e.Folder) { $there = Test-Path -LiteralPath (Join-Path $TablesDir $e.Rel) -PathType Leaf }
            else { $there = $foundLeaf.ContainsKey($e.Leaf.ToLowerInvariant()) }
            if (-not $there) { $csvMissing += $e }
        }
    }
}
if ($Variant) {
    $before = $jobs.Count
    $jobs = @($jobs | Where-Object { $_.Letter -eq $Variant })
    Write-Info ("Only VPX variant {0}: {1} of {2} tables" -f $Variant, $jobs.Count, $before)
    if ($jobs.Count -eq 0) { Write-Host "No tables with VPX variant $Variant." -ForegroundColor Yellow; return }
}
$letterOrder = @{ 'A' = 0; 'B' = 1; 'C' = 2; 'D' = 3 }
$jobs = @($jobs | Sort-Object @{ Expression = { if ($letterOrder.ContainsKey($_.Letter)) { $letterOrder[$_.Letter] } else { 9 } } }, @{ Expression = { $_.Table.Name } }, @{ Expression = { $_.Table.FullName } })
# The picture is named after the file name only: the same name in two folders gives the same picture
$dupNames = @($jobs | Group-Object { $_.Table.BaseName.ToLowerInvariant() } | Where-Object { $_.Count -gt 1 })
foreach ($g in $dupNames) {
    Write-Host ("Same table name in several folders, only one picture: {0}" -f (($g.Group | ForEach-Object { $_.Rel }) -join ' | ')) -ForegroundColor Yellow
}
$usedLetters = @($jobs | Where-Object { $_.Letter } | ForEach-Object { $_.Letter } | Select-Object -Unique)
$notInList = @($jobs | Where-Object { $_.NotInList }).Count
foreach ($l in $usedLetters) {
    $v = $script:variants[$l]
    if (-not $v.Problem -and (Test-VpxKindUntested $v.Kind)) {
        Write-Host ("Variant {0} uses VPX {1}: not tested with this tool yet, please check the results." -f (Get-VariantName $v), $v.Kind) -ForegroundColor Yellow
    }
}

# ---------------------------------------------------------------------------------------------
# Capture ini for VPX: copy of the normal settings + forced VR / camera related values
# ---------------------------------------------------------------------------------------------
if ($UseCaptureIni) {
    if (-not (Test-Path -LiteralPath $CaptureIni)) {
        if (-not $BaseIni) {
            $candidates = @()
            if ($script:variants['A'].Ini) { $candidates += $script:variants['A'].Ini }
            if ($script:variants['A'].Exe) { $candidates += (Join-Path (Split-Path -Parent $script:variants['A'].Exe) 'VPinballX.ini') }
            $BaseIni = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        }
        if ($BaseIni) {
            Write-Info "Copying VPX settings from $BaseIni"
            Copy-Item -LiteralPath $BaseIni -Destination $CaptureIni
        } else {
            Write-Warning 'No VPinballX.ini found, VPX starts with default settings.'
            New-Item -ItemType File -Path $CaptureIni | Out-Null
        }
    }
    Set-IniValues $CaptureIni @{
        'Player'   = @{ 'GfxBackend' = 'Direct3D11' }
        'PlayerVR' = @{
            'AskToTurnOn'         = '0'   # VR immer an
            'Orientation'         = '0'   # Namen aelterer 10.8.1-Builds
            'TableX'              = '0'
            'TableY'              = '0'
            'TableZ'              = '0'
            'HeadSetOrientation'  = '0'
            'HeadSetX'            = '0'
            'HeadSetY'            = '0'
            'ScaleToLockbar'      = '0'   # Gehaeuse in Originalgroesse
            'MatchLockbarHeight'  = '0'   # Gehaeuse in Originalhoehe
            'SeatedTilt'          = '0'
            'ResFactor'           = '-1'  # Aufloesung = Width/Height aus vpxcapture.ini
            'UsePassthroughColor' = '0'
            'DisplayRefreshRate'  = '0'
            'AddBackglass'        = $(if ($AddBackglass) { '1' } else { '0' })  # default backglass for non-VR tables
        }
    }
} else {
    Write-Info 'Using your normal VPX settings (VR must be enabled there: Enable VR = Enabled or Autodetect).'
}

# The automatic 'Align VR view' changes the stored VR table position when VPX exits normally
# (e.g. closing VPX in tune mode): back up the VPX settings and restore them afterwards.
$userIniBackups = @()
# All settings files of the variants used in this run (and the program folders, if VPX keeps its settings there)
$iniCandidates = @()
foreach ($l in $usedLetters) {
    $v = $script:variants[$l]
    if ($v.Problem) { continue }
    $iniCandidates += $v.Ini
    $iniCandidates += (Join-Path (Split-Path -Parent $v.Exe) 'VPinballX.ini')
}
$seenIni = @{}
$iniCandidates = @($iniCandidates | Where-Object { $_ } | Where-Object {
    $key = $_.ToLowerInvariant()
    if ($seenIni.ContainsKey($key)) { $false } else { $seenIni[$key] = $true; $true }
})
# Backups left over from an interrupted run of a variant that is not used now: restore them too
foreach ($l in $VpxVariantLetters) {
    $v = $script:variants[$l]
    if (-not $v.Exe) { continue }
    foreach ($ini in @($v.Ini, (Join-Path (Split-Path -Parent $v.Exe) 'VPinballX.ini'))) {
        if (-not $ini -or $seenIni.ContainsKey($ini.ToLowerInvariant())) { continue }
        $bak = $ini + '.vpxcapture-backup'
        if (Test-Path -LiteralPath $bak) {
            Write-Info "Restoring VPX settings left over from an interrupted run: $ini"
            Copy-Item -LiteralPath $bak -Destination $ini -Force
            Remove-Item -LiteralPath $bak -Force
        }
    }
}
foreach ($ini in $iniCandidates) {
    if (Test-Path -LiteralPath $ini) {
        $bak = $ini + '.vpxcapture-backup'
        if (Test-Path -LiteralPath $bak) {
            # An earlier run did not finish (crash, window closed): its backup holds the user's real settings
            Write-Info "Restoring VPX settings left over from an interrupted run: $ini"
            Copy-Item -LiteralPath $bak -Destination $ini -Force
        }
        Copy-Item -LiteralPath $ini -Destination $bak -Force
        $userIniBackups += @{ Ini = $ini; Bak = $bak }
    }
}
# ---------------------------------------------------------------------------------------------
# Fixed VR table height / size for captures. VPX saves height (TableZ) and size (Scale..., Lockbar...)
# when it is closed after playing with the real headset; 'Align VR view' does not reset them. So the
# batch writes a stored reference into the VPX settings for the capture (restored afterwards).
# Reference: [VRReference_<version>] in Capture-Settings.ini; taken from VPX on the first run or with
# the Setup button. Option [Optionen] FixVrTable = 1 (default) / 0.
# ---------------------------------------------------------------------------------------------
# Done once per variant, before its first table: reference keys of its VPX type (VpxVariants.ps1),
# section [VRReference_<type>] in Capture-Settings.ini, written only into that variant's settings file.
$fixVr = (CfgValue 'FixVrTable') -ne '0'
$script:vrRefDone = @{}
function Set-VrReference($v) {
    if (-not $fixVr -or $UseCaptureIni -or -not ('VpxCfgIni' -as [type])) { return }
    if ($script:vrRefDone.ContainsKey($v.Letter)) { return }
    $script:vrRefDone[$v.Letter] = $true
    if (@($userIniBackups | Where-Object { $_.Ini -ieq $v.Ini }).Count -eq 0) { return }   # only files restored afterwards
    $defaults = Get-VrRefDefaults $v.Kind
    $refSection = Get-VrRefSection $v.Kind
    $neutral = Test-VrRefNeutral $v.Kind
    # Keys missing in the reference (first run, or new keys of a newer version): VPX defaults for neutral types
    # (independent of the real headset), otherwise taken from the VPX settings now
    $ref = [ordered]@{}
    $taken = @()
    foreach ($k in $defaults.Keys) {
        $x = [VpxCfgIni]::Get($refSection, $k, $settingsFile)
        if ($x -eq '') {
            $sec, $key = $k.Split('.', 2)
            $x = if ($neutral) { '' } else { [VpxCfgIni]::Get($sec, $key, $v.Ini) }
            if ($x -eq '') { $x = $defaults[$k] }
            [VpxCfgIni]::Set($refSection, $k, $x, $settingsFile)
            $taken += $k
        }
        $ref[$k] = $x
    }
    if ($taken.Count -gt 0) { Write-Info ("VR reference for VPX {0} {1}: {2}" -f $v.Kind, $(if ($neutral) { 'set to the VPX defaults' } else { 'taken from ' + $v.Ini }), ($taken -join ', ')) }
    foreach ($k in $ref.Keys) {
        $sec, $key = $k.Split('.', 2)
        [VpxCfgIni]::Set($sec, $key, $ref[$k], $v.Ini)
    }
    $refText = ($ref.Keys | ForEach-Object { '{0}={1}' -f $_, $ref[$_] }) -join ', '
    Write-Info ("VR table height/size fixed for variant {0}: {1}" -f $v.Letter, $refText)
    Write-BatchLog ("    VR table height/size fixed for variant {0} ({1}): {2}" -f $v.Letter, $v.Ini, $refText)
}

# The virtual headset supports Direct3D 11 only. VPX 10.9 asks the OpenXR runtime for Direct3D 12 when
# [Player] GfxBackend = Direct3D12 (src/renderer/VRDevice.cpp) and then fails with 'OpenXR initialization failed'.
# For the capture the backend is set to Direct3D11 in the settings file that is restored afterwards.
$script:gfxDone = @{}
function Set-CaptureGfxBackend($v) {
    if (-not ('VpxCfgIni' -as [type]) -or $v.Kind -ne '10.9') { return }
    $ini = if ($UseCaptureIni) { $CaptureIni } else { $v.Ini }
    if (-not $ini -or $script:gfxDone.ContainsKey($ini.ToLowerInvariant())) { return }
    $script:gfxDone[$ini.ToLowerInvariant()] = $true
    if (-not $UseCaptureIni -and @($userIniBackups | Where-Object { $_.Ini -ieq $ini }).Count -eq 0) { return }   # only files restored afterwards
    $gb = [VpxCfgIni]::Get('Player', 'GfxBackend', $ini)
    if ($gb -ine 'Direct3D12') { return }
    [VpxCfgIni]::Set('Player', 'GfxBackend', 'Direct3D11', $ini)
    Write-Info ("Graphics backend for variant {0}: Direct3D11 instead of {1} during the capture (the virtual headset supports Direct3D 11 only)" -f $v.Letter, $gb)
    Write-BatchLog ("    Graphics backend for variant {0} ({1}): Player.GfxBackend Direct3D11 instead of {2} during the capture" -f $v.Letter, $ini, $gb)
}

function Restore-UserIni {
    foreach ($b in $userIniBackups) {
        if (Test-Path -LiteralPath $b.Bak) { Copy-Item -LiteralPath $b.Bak -Destination $b.Ini -Force; Remove-Item -LiteralPath $b.Bak -Force }
    }
}

New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
if (-not $PicturesInTablesFolder) { New-Item -ItemType Directory -Force -Path $OutDir | Out-Null }

# Remove pictures whose table no longer exists (only when processing a whole tables folder)
if ($TablesDir -and -not $Table -and $deleteOrphans -and -not $Tune) {
    $allNames = @{}
    Get-ChildItem -LiteralPath $TablesDir -Recurse -File -Filter '*.vpx' | ForEach-Object { $allNames[$_.BaseName.ToLowerInvariant()] = $true }
    if ($allNames.Count -gt 0) {
        foreach ($png in @(Get-ChildItem -LiteralPath $OutDir -File -Filter ('*' + $ext))) {
            if (-not $allNames.ContainsKey($png.BaseName.ToLowerInvariant())) {
                Write-Host "Deleting picture without table: $($png.Name)" -ForegroundColor DarkYellow
                Remove-Item -LiteralPath $png.FullName -Force
            }
        }
    }
}
$logCsv = Join-Path $LogDir 'capture-log.csv'
if (-not (Test-Path -LiteralPath $logCsv)) { 'Time;Table;Status;Seconds' | Out-File -FilePath $logCsv -Encoding utf8 }

# Environment for the VPX child process only
$env:XR_RUNTIME_JSON = $runtimeJson
$env:VPXCAPTURE_INI = $runtimeIni
$env:VPXCAPTURE_LOG = Join-Path $LogDir 'vpxcapture-runtime.log'
# How keys are sent (VPXCAPTURE_KEYMETHOD) is set per table from the type of its VPX variant

# ---------------------------------------------------------------------------------------------
# Batch log + VPX window watcher (windows are only taken from the VPX process, by PID)
# ---------------------------------------------------------------------------------------------
$batchLog = Join-Path $LogDir 'capture-batch.log'
function Write-BatchLog([string]$msg) {
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg
    try { Add-Content -LiteralPath $batchLog -Value $line -Encoding utf8 } catch {}
}
$script:winApiOk = $false
try {
    if (-not ('VpxCaptureWindows' -as [type])) {
        Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class VpxCaptureWindows {
    delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hWnd, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr hWnd);
    // Titles of the visible windows of one process (never searched by title alone)
    public static string[] Titles(int processId) {
        var list = new List<string>();
        EnumWindows((h, l) => {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (pid == (uint)processId && IsWindowVisible(h)) {
                int n = GetWindowTextLength(h);
                if (n > 0) { var sb = new StringBuilder(n + 1); GetWindowText(h, sb, sb.Capacity); list.Add(sb.ToString()); }
            }
            return true;
        }, IntPtr.Zero);
        list.Sort();
        return list.ToArray();
    }
}
'@
    }
    $script:winApiOk = $true
} catch {}

# Waits for VPX. Safety net: if the table window ('Visual Pinball Player') was seen and has been gone for
# 3 s while VPX still runs (VPX 10.8 went back to its editor), VPX is closed (CloseMainWindow, after 8 s
# Stop-Process). Returns: exited, editor-closed, timeout.
# VPX processes (for start files): every VPinball* program and the programs of the variants
function Get-VpxProcesses {
    $names = @('VPinball*')
    foreach ($vv in $script:variants.Values) { if ($vv.Exe) { $names += [IO.Path]::GetFileNameWithoutExtension($vv.Exe) } }
    @(Get-Process -Name ($names | Select-Object -Unique) -ErrorAction SilentlyContinue)
}

# After VPX ended: wait until the start file has cleaned up (emulator stopped, settings written back).
# The start file is never ended by the tool. Returns $false if it still runs after $BatEndWait s.
function Wait-StartFile($bat) {
    $sw2 = [Diagnostics.Stopwatch]::StartNew()
    if ($bat.WaitForExit($BatEndWait * 1000)) {
        $code = $null; try { $code = $bat.ExitCode } catch {}
        Write-BatchLog ("  Start file ended {0:N1} s after VPX (exit code {1})" -f $sw2.Elapsed.TotalSeconds, $code)
        return $true
    }
    Write-BatchLog "  Start file still running $BatEndWait s after VPX"
    return $false
}

function Wait-Vpx($proc, [int]$timeoutSec) {
    $start = Get-Date
    $lastTitles = ''
    $playerSeen = $false
    $playerGoneSince = $null
    $errorSince = $null
    while (-not $proc.HasExited) {
        if ($script:winApiOk) {
            $titles = @()
            try { $titles = [VpxCaptureWindows]::Titles($proc.Id) } catch {}
            $joined = ($titles | ForEach-Object { "'$_'" }) -join ', '
            if ($joined -ne $lastTitles) { Write-BatchLog "  VPX windows: $joined"; $lastTitles = $joined }
            # Script error dialogs ('Script Runtime Error', VBScript message boxes) block VPX until someone
            # clicks them. If one stays open for 10 s, the table is given up right away instead of after the timeout.
            $errWin = @($titles | Where-Object { $_ -eq 'Script Runtime Error' -or $_ -eq 'VBScript' -or $_ -eq 'Script Error' }) | Select-Object -First 1
            if ($errWin -and $timeoutSec -gt 0 -and $script:ErrorWait -gt 0) {
                if (-not $errorSince) { $errorSince = Get-Date }
                elseif (((Get-Date) - $errorSince).TotalSeconds -ge $script:ErrorWait) {
                    Write-BatchLog ("  Error dialog '{0}' open for {1} s -> Stop-Process" -f $errWin, $script:ErrorWait)
                    Write-Host '  Table script error, skipping this table.' -ForegroundColor Yellow
                    try { Stop-Process -Id $proc.Id -Force } catch {}
                    return 'script-error'
                }
            } else { $errorSince = $null }
            $hasPlayer = @($titles | Where-Object { $_ -like 'Visual Pinball Player*' }).Count -gt 0
            if ($hasPlayer) { $playerSeen = $true; $playerGoneSince = $null }
            elseif ($playerSeen) {
                if (-not $playerGoneSince) { $playerGoneSince = Get-Date }
                elseif (((Get-Date) - $playerGoneSince).TotalSeconds -ge 3) {
                    Write-BatchLog '  Table window gone for 3 s but VPX still running (editor?) -> CloseMainWindow'
                    Write-Host '  VPX stayed open in its editor, closing it.' -ForegroundColor Yellow
                    try { [void]$proc.CloseMainWindow() } catch {}
                    if (-not $proc.WaitForExit(8000)) {
                        Write-BatchLog '  VPX did not close within 8 s -> Stop-Process'
                        try { Stop-Process -Id $proc.Id -Force } catch {}
                    }
                    return 'editor-closed'
                }
            }
        }
        if ($timeoutSec -gt 0 -and ((Get-Date) - $start).TotalSeconds -ge $timeoutSec) {
            Write-BatchLog "  Timeout after $timeoutSec s -> Stop-Process"
            try { Stop-Process -Id $proc.Id -Force } catch {}
            return 'timeout'
        }
        Start-Sleep -Milliseconds 500
    }
    $code = $null; try { $code = $proc.ExitCode } catch {}
    Write-BatchLog "  VPX exited by itself (exit code $code)"
    return 'exited'
}

# Helper programs (B2S server, PinUP Player/Display, ...) are started by the table and sometimes stay
# open after VPX ended. Only instances that were not running before the table started are ended,
# so an already running frontend is left alone.
function Get-HelperPids {
    $ids = @()
    foreach ($name in $KillAfterEach) { $ids += @(Get-Process -Name $name -ErrorAction SilentlyContinue | ForEach-Object { $_.Id }) }
    return ,$ids
}
function Stop-Helper($h, [string]$why) {
    Write-BatchLog ("  {0}: {1} (PID {2}) -> ended" -f $why, $h.ProcessName, $h.Id)
    Write-Host ("  {0} was still running, ended." -f $h.ProcessName) -ForegroundColor DarkGray
    try { Stop-Process -Id $h.Id -Force -ErrorAction Stop } catch { Write-BatchLog "    Stop-Process failed: $($_.Exception.Message)" }
    Start-Sleep -Milliseconds 300
    if (Get-Process -Id $h.Id -ErrorAction SilentlyContinue) {
        # e.g. the program runs as administrator: try taskkill, which also ends child processes
        $msg = ''
        try { $msg = (& taskkill.exe /PID $h.Id /T /F 2>&1) -join ' ' } catch { $msg = $_.Exception.Message }
        Start-Sleep -Milliseconds 500
        if (Get-Process -Id $h.Id -ErrorAction SilentlyContinue) {
            Write-BatchLog "    STILL RUNNING (taskkill: $msg). Does it run as administrator? Then remove 'Run as administrator' from that program (the batch itself must not run elevated)."
            Write-Host ("  {0} could not be ended (administrator?)." -f $h.ProcessName) -ForegroundColor Yellow
        }
    }
}

# Ends all listed helper programs except the protected ones (running before the batch started, e.g. a frontend).
# After a table, new instances get up to $graceSec seconds to close by themselves.
function Close-Helpers([int]$graceSec, [string]$why) {
    $deadline = (Get-Date).AddSeconds($graceSec)
    while ($true) {
        $left = @()
        foreach ($name in $KillAfterEach) {
            $left += @(Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object { $script:protectedHelpers -notcontains $_.Id })
        }
        if ($left.Count -eq 0) { return }
        if ((Get-Date) -ge $deadline) { break }
        Start-Sleep -Milliseconds 500
    }
    foreach ($h in $left) { Stop-Helper $h $why }
}

# Splits the start options like a command line (quotes allowed)
function Split-Args([string]$text) {
    $list = @()
    foreach ($m in [regex]::Matches($text, '"[^"]*"|\S+')) { $list += $m.Value }
    return ,$list
}
Write-BatchLog ("=== Start: {0} tables | mode: {1}" -f $jobs.Count, ($Mode + $(if ($Mode -eq 'video') { ' ' + $videoFormat } else { '' })))
foreach ($l in $VpxVariantLetters) {
    $v = $script:variants[$l]
    if (-not $v.Exe -and $usedLetters -notcontains $l) { continue }
    $state = switch ($v.Problem) { 'no-program' { 'NO PROGRAM' } 'exe-missing' { 'PROGRAM NOT FOUND' } 'ini-missing' { 'SETTINGS FILE NOT FOUND' } default { 'ok' } }
    Write-BatchLog ("    Variant {0}: {1} | type {2}{3} | options: {4} | settings: {5}{6} | {7}" -f (Get-VariantName $v), $v.Exe, $v.Kind, $(if (Test-VpxKindUntested $v.Kind) { ' (untested)' } else { '' }), $v.Args, $v.Ini, $(if ($v.IniAuto) { ' (automatic)' } else { '' }), $state)
}
if ($script:csv) {
    Write-BatchLog ("    Table list: {0} ({1} rows, column VPX {2})" -f $TablesCsv, $script:csv.Rows, $(if ($script:csv.HasVpxColumn) { 'found' } else { 'missing: all tables use variant A' }))
    if ($script:csv.Duplicates.Count -gt 0) { Write-BatchLog ("    Table list: file names listed more than once (first line used): {0}" -f (($script:csv.Duplicates | Select-Object -Unique) -join ', ')) }
    foreach ($e in $csvInvalid) { Write-BatchLog ("    Table list: Filename not allowed, line ignored: {0} ({1})" -f $e.Filename, $e.Reason) }
    foreach ($e in $csvMissing) { Write-BatchLog ("    Table list: no .vpx at {0}" -f (Join-Path $TablesDir $e.Rel)) }
} else {
    Write-BatchLog '    No table list: all tables use variant A'
}
if ($Variant) { Write-BatchLog "    Only VPX variant $Variant" }
Write-BatchLog ("    Close after each table: {0}" -f ($KillAfterEach -join ', '))
# Leftovers of an earlier, interrupted run (e.g. batch stopped while a table was running) would count as
# 'already running' and never be ended. So they are ended once at the start, unless a PinUP Popper frontend
# (PinUpMenu) is running, which uses PinUpDisplay/PinUpPlayer itself.
$frontend = @(Get-Process -Name 'PinUpMenu' -ErrorAction SilentlyContinue).Count -gt 0
if (-not $Tune) {
    foreach ($name in $KillAfterEach) {
        if ($frontend -and $name -like 'PinUp*') { continue }
        foreach ($h in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) { Stop-Helper $h 'Leftover from an earlier run' }
    }
    if ($frontend) { Write-BatchLog '    PinUP Popper (PinUpMenu) is running: its PinUP programs are left alone' }
}
# Whatever still runs now belongs to a frontend and is never touched; everything else is ended after each table
$script:protectedHelpers = Get-HelperPids
if ($script:protectedHelpers.Count -gt 0) { Write-BatchLog ("    Protected (running before the batch): PIDs {0}" -f ($script:protectedHelpers -join ', ')) }
if ($Delay -gt 0) { $env:VPXCAPTURE_DELAY = "$Delay" } else { Remove-Item Env:VPXCAPTURE_DELAY -ErrorAction SilentlyContinue }
if ($Tune) { $env:VPXCAPTURE_TUNE = '1' } else { Remove-Item Env:VPXCAPTURE_TUNE -ErrorAction SilentlyContinue }

# ---------------------------------------------------------------------------------------------
# Main loop
# ---------------------------------------------------------------------------------------------
$n = 0; $ok = 0; $failed = 0; $skipped = 0
$skippedVariant = @()
$batProblems = @()
$script:stopReason = ''
# Start files: how long to wait for their VPX, and for their end after VPX (they are never ended by the tool)
$BatVpxWait = if (CfgValue 'StartFileVpxWait') { [int](CfgValue 'StartFileVpxWait') } else { 180 }
$BatEndWait = if (CfgValue 'StartFileEndWait') { [int](CfgValue 'StartFileEndWait') } else { 120 }
# Start files often boot an emulator whose game is not ready when VPX opens (e.g. Stern SPIKE 2: 'Updating node
# board runtime' for about 20 s): coins and start come this many seconds later than for other tables
$BatGameDelay = if ((CfgValue 'StartFileGameDelay') -match '^\d+$') { [int](CfgValue 'StartFileGameDelay') } else { 60 }
function Get-RuntimeSeconds([string]$section, [string]$key, [double]$default) {
    $x = ''; try { $x = [VpxCfgIni]::Get($section, $key, $runtimeIni) } catch {}
    $d = 0.0
    if ([double]::TryParse($x, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d)) { return $d }
    return $default
}
$script:cur = $null
# Environment variables set per VPX type: remember the values from before the run
$script:origEnv = @{}
foreach ($name in @('SDL_WINDOWS_RAW_KEYBOARD')) {
    $val = [Environment]::GetEnvironmentVariable($name)
    if ($null -ne $val) { $script:origEnv[$name] = $val }
}
try {
foreach ($job in $jobs) {
    $t = $job.Table
    $n++
    # VPX variant of this table: never captured with another program
    $v = $null; $why = ''
    if (-not $job.Letter) { $why = $job.Why }
    else {
        $v = $script:variants[$job.Letter]
        switch ($v.Problem) {
            'no-program'  { $why = "variant $($job.Letter) has no VPX program" }
            'exe-missing' { $why = "VPX program of variant $($job.Letter) not found: $($v.Exe)" }
            'ini-missing' { $why = "VPX settings file of variant $($job.Letter) not found: $($v.Ini)" }
        }
    }
    if ($why) {
        if ($Tune) { throw "Table not started: $why" }
        $skippedVariant += [pscustomobject]@{ Table = $t.Name; Reason = $why }
        Write-Host ("[{0}/{1}] skipped: {2} - {3}" -f $n, $jobs.Count, $t.Name, $why) -ForegroundColor Yellow
        Write-BatchLog ("[{0}/{1}] {2}" -f $n, $jobs.Count, $t.Name)
        Write-BatchLog "  SKIPPED: $why"
        ('{0};{1};{2};{3:N0}' -f (Get-Date -Format s), $t.Name, 'skipped-variant', 0) | Out-File -FilePath $logCsv -Append -Encoding utf8
        continue
    }
    $picDir = if ($PicturesInTablesFolder) { $t.DirectoryName } else { $OutDir }
    $out = Join-Path $picDir ($t.BaseName + $ext)
    if ((Test-Path -LiteralPath $out) -and -not $Force -and -not $Tune) {
        $skipped++; Write-Host ("[{0}/{1}] skipped (exists): {2}" -f $n, $jobs.Count, $t.Name) -ForegroundColor DarkGray
        continue
    }
    if (-not $Tune -and (Test-Path -LiteralPath $out)) { Remove-Item -LiteralPath $out -Force }
    $env:VPXCAPTURE_OUT = $out
    Write-Info ("[{0}/{1}] {2}   [VPX {3}]{4}" -f $n, $jobs.Count, $t.Name, (Get-VariantName $v), $(if ($job.Bat) { '   [start file]' } else { '' }))
    $script:cur = $v
    Set-VrReference $v
    Set-CaptureGfxBackend $v
    $env:VPXCAPTURE_KEYMETHOD = Get-VpxKindKeyMethod $v.Kind
    # Environment of this VPX type (e.g. 10.9: window messages instead of raw keyboard input); others are removed again
    $kindEnv = Get-VpxKindEnv $v.Kind
    foreach ($name in @('SDL_WINDOWS_RAW_KEYBOARD')) {
        if ($kindEnv.Contains($name)) { Set-Item -Path "env:$name" -Value $kindEnv[$name] }
        elseif ($script:origEnv.ContainsKey($name)) { Set-Item -Path "env:$name" -Value $script:origEnv[$name] }
        else { Remove-Item -Path "env:$name" -ErrorAction SilentlyContinue }
    }
    $envText = (@($kindEnv.Keys | ForEach-Object { '{0}={1}' -f $_, $kindEnv[$_] }) -join ' ')
    $baseArgs = Split-Args $v.Args
    if (-not ($baseArgs | Where-Object { $_ -ieq '-play' })) { $baseArgs += '-play' }

    $vpxArgs = @()
    if ($UseCaptureIni) { $vpxArgs += @('-Ini', ('"{0}"' -f $CaptureIni)) }
    $vpxArgs += $baseArgs
    $vpxArgs += ('"{0}"' -f $t.FullName)
    Write-BatchLog ("[{0}/{1}] {2}" -f $n, $jobs.Count, $t.Name)
    if ($job.Rel -and $job.Rel -ne $t.Name) { Write-BatchLog ("  Folder: {0}" -f (Split-Path -Parent $t.FullName)) }
    if ($job.Note) { Write-BatchLog ("  Table list: {0}" -f $job.Note) }
    Write-BatchLog ("  VPX variant {0}{1} | type {2}{3} | key method {4}{5} | settings {6}" -f (Get-VariantName $v), $(if ($job.NotInList) { ' (not in the table list)' } else { '' }), $v.Kind, $(if (Test-VpxKindUntested $v.Kind) { ' (untested)' } else { '' }), $env:VPXCAPTURE_KEYMETHOD, $(if ($envText) { ' | ' + $envText } else { '' }), $v.Ini)
    if (-not $job.Bat) { Write-BatchLog ("  Command: `"{0}`" {1}" -f $v.Exe, ($vpxArgs -join ' ')) }
    # Programs that appeared late after the previous table (or survived it) are ended before the next one
    Close-Helpers 0 'Left over from the previous table'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    # Newer VPX builds (10.9) attach to the console of the program that started them and write their log there,
    # unless standard output and error are redirected: they go to two files in the log folder (last table only)
    $vpxOut = Join-Path $LogDir 'vpx-output.log'
    $vpxErr = Join-Path $LogDir 'vpx-errors.log'
    $batProc = $null
    # Later game start for start files (the runtime counts from the VR start in VPX)
    Remove-Item Env:VPXCAPTURE_GAMESTART -ErrorAction SilentlyContinue
    if ($Delay -gt 0) { $env:VPXCAPTURE_DELAY = "$Delay" } else { Remove-Item Env:VPXCAPTURE_DELAY -ErrorAction SilentlyContinue }
    if ($job.Bat -and $BatGameDelay -gt 0) {
        $gs = Get-RuntimeSeconds 'Game' 'StartAt' 12
        $keys = ''; try { $keys = [VpxCfgIni]::Get('Game', 'KeySequence', $runtimeIni) } catch {}
        if ($gs -gt 0) {
            $env:VPXCAPTURE_GAMESTART = [string]($gs + $BatGameDelay)
            Write-BatchLog ("  Start file: game start {0} s after the VR start instead of {1} s (StartFileGameDelay = {2})" -f ($gs + $BatGameDelay), $gs, $BatGameDelay)
        } else {
            $dl = if ($Delay -gt 0) { $Delay } else { Get-RuntimeSeconds 'Capture' 'Delay' 20 }
            $env:VPXCAPTURE_DELAY = [string]($dl + $BatGameDelay)
            Write-BatchLog ("  Start file: picture {0} s after the VR start instead of {1} s (StartFileGameDelay = {2})" -f ($dl + $BatGameDelay), $dl, $BatGameDelay)
        }
    }
    if ($job.Bat) {
        # Start file: it starts its own VPX (e.g. after booting an emulator). It inherits the environment
        # (virtual headset, capture settings), the VPX it starts is found as a new process and watched.
        $before = @{}; foreach ($x in @(Get-VpxProcesses)) { $before[$x.Id] = $true }
        Write-BatchLog ("  Start file: {0} (VPX program and options come from the start file)" -f $job.Bat)
        $sp = @{ FilePath = (Join-Path $env:SystemRoot 'System32\cmd.exe'); ArgumentList = ('/d /c ""{0}""' -f $job.Bat); WorkingDirectory = $t.DirectoryName; PassThru = $true }
        if ($env:OS -eq 'Windows_NT') { $sp.WindowStyle = 'Hidden' }   # hidden: the start file opens no window
        $batProc = Start-Process @sp
        $null = $batProc.Handle
        $p = $null
        $waitStart = Get-Date
        while (-not $p) {
            $p = @(Get-VpxProcesses | Where-Object { -not $before.ContainsKey($_.Id) }) | Select-Object -First 1
            if ($p) { break }
            if ($batProc.HasExited) { break }
            if (((Get-Date) - $waitStart).TotalSeconds -ge $BatVpxWait) { break }
            Start-Sleep -Milliseconds 500
        }
        $waited = [int]((Get-Date) - $waitStart).TotalSeconds
        if (-not $p) {
            if ($batProc.HasExited) {
                $status = "start-file-ended (no VPX, exit $($batProc.ExitCode))"
                Write-BatchLog "  The start file ended after $waited s without starting VPX (exit code $($batProc.ExitCode))"
                Write-Warning "  -> $status"
                $failed++; $batProblems += [pscustomobject]@{ Table = $t.Name; Reason = 'start file ended without VPX' }
                ('{0};{1};{2};{3:N0}' -f (Get-Date -Format s), $t.Name, $status, $sw.Elapsed.TotalSeconds) | Out-File -FilePath $logCsv -Append -Encoding utf8
                if ($Tune) { throw "The start file ended without starting VPX: $($job.Bat)" }
                continue
            }
            $script:stopReason = "No VPX $BatVpxWait s after starting $($job.Bat). The start file is still running and is not ended by the tool; the batch stops so that no second emulator starts."
            Write-BatchLog "  STOP: $($script:stopReason)"
            ('{0};{1};{2};{3:N0}' -f (Get-Date -Format s), $t.Name, 'start-file-no-vpx', $sw.Elapsed.TotalSeconds) | Out-File -FilePath $logCsv -Append -Encoding utf8
            $failed++; $batProblems += [pscustomobject]@{ Table = $t.Name; Reason = "no VPX after $BatVpxWait s" }
            break
        }
        $null = $p.Handle
        $pPath = ''; try { $pPath = $p.Path } catch {}
        Write-BatchLog ("  VPX found after {0} s: {1} (process {2}, {3})" -f $waited, $p.ProcessName, $p.Id, $pPath)
        if ($pPath -and $v.Exe -and $pPath -ne $v.Exe) {
            Write-BatchLog ("  Note: this is not the program of variant {0} ({1}); fixed VR values and key method are those of the variant" -f $v.Letter, $v.Exe)
        }
    } else {
        $p = Start-Process -FilePath $v.Exe -ArgumentList $vpxArgs -WorkingDirectory (Split-Path -Parent $v.Exe) -PassThru -RedirectStandardOutput $vpxOut -RedirectStandardError $vpxErr
        $null = $p.Handle  # needed so ExitCode is available later (PowerShell 5.1)
    }

    if ($Tune) {
        Write-Host "Tune mode: VPX is running. Edit $runtimeIni and save it;"
        Write-Host "the picture $out is rewritten every few seconds. Close VPX to finish."
        $result = Wait-Vpx $p 0
        Write-BatchLog "  Tune mode ended: $result"
        if ($batProc) { [void](Wait-StartFile $batProc) }
        Close-Helpers 3 'Still running after VPX'
        Show-Diagnostics $p $sw
        break
    }

    $status = 'ok'
    $result = Wait-Vpx $p $Timeout
    if ($result -eq 'timeout') { $status = 'timeout' }
    if ($result -eq 'script-error') { $status = 'script-error' }
    if ($batProc -and -not (Wait-StartFile $batProc)) {
        $script:stopReason = "The start file $($job.Bat) did not end within $BatEndWait s after VPX. It is not ended by the tool; the batch stops so that no second emulator starts."
        Write-BatchLog "  STOP: $($script:stopReason)"
        $batProblems += [pscustomobject]@{ Table = $t.Name; Reason = "start file still running $BatEndWait s after VPX" }
    }
    Close-Helpers 3 'Still running after VPX'
    if ($status -eq 'ok' -and -not (Test-Path -LiteralPath $out)) {
        $code = $null; try { $code = $p.ExitCode } catch {}
        $status = if ($result -eq 'editor-closed') { 'no-picture (VPX stayed in editor)' } else { 'no-picture (exit ' + $code + ')' }
    }
    Write-BatchLog "  Result: $status ($([int]$sw.Elapsed.TotalSeconds) s)"
    if ($status -eq 'ok') { $ok++ } else { $failed++; Write-Warning "  -> $status"; Show-Diagnostics $p $sw }
    ('{0};{1};{2};{3:N0}' -f (Get-Date -Format s), $t.Name, $status, $sw.Elapsed.TotalSeconds) | Out-File -FilePath $logCsv -Append -Encoding utf8
    if ($script:stopReason) { break }
}

} finally {
    Start-Sleep -Milliseconds 500
    Restore-UserIni
}
# Programs that some tables start only a few seconds after VPX ended: one last sweep
if (-not $Tune -and $n -gt 0) {
    Start-Sleep -Seconds 5
    Close-Helpers 0 'Still running at the end of the batch'
}

Write-Host ''
$picWhere = if ($PicturesInTablesFolder) { 'the tables folder (next to each table)' } else { $OutDir }
Write-Host ("Done: {0} ok, {1} failed, {2} skipped (picture exists). Pictures in {3}" -f $ok, $failed, $skipped, $picWhere) -ForegroundColor Green
Write-BatchLog ("=== Done: {0} ok, {1} failed, {2} skipped (picture exists), {3} skipped (VPX variant)" -f $ok, $failed, $skipped, $skippedVariant.Count)
foreach ($g in $dupNames) { Write-BatchLog ("    Same table name in several folders, only one picture: {0}" -f (($g.Group | ForEach-Object { $_.Rel }) -join ' | ')) }
if ($csvInvalid.Count -gt 0 -or $csvMissing.Count -gt 0) {
    $msg = "Table list: {0} line(s) with a Filename that is not allowed, {1} line(s) without a .vpx at that place (details in capture-batch.log)." -f $csvInvalid.Count, $csvMissing.Count
    Write-Host $msg -ForegroundColor DarkYellow
    Write-BatchLog "    $msg"
}
if ($batProblems.Count -gt 0) {
    $msg = "Start files: {0} problem(s) - {1}" -f $batProblems.Count, (($batProblems | ForEach-Object { '{0} ({1})' -f $_.Table, $_.Reason }) -join '; ')
    Write-Host $msg -ForegroundColor Yellow
    Write-BatchLog "    $msg"
}
if ($script:stopReason) {
    Write-Host ''
    Write-Host ("BATCH STOPPED: {0}" -f $script:stopReason) -ForegroundColor Red
    Write-BatchLog ("    BATCH STOPPED: {0}" -f $script:stopReason)
}
if ($notInList -gt 0) {
    $msg = "{0} table(s) are not in the table list and used variant A." -f $notInList
    Write-Host $msg -ForegroundColor DarkYellow
    Write-BatchLog "    $msg"
}
if ($skippedVariant.Count -gt 0) {
    $parts = @($skippedVariant | Group-Object Reason | ForEach-Object { '{0} ({1})' -f $_.Name, $_.Count })
    $msg = "Skipped because of the VPX variant or the table list: {0} table(s) - {1}" -f $skippedVariant.Count, ($parts -join '; ')
    Write-Host ''
    Write-Host $msg -ForegroundColor Yellow
    Write-BatchLog "    $msg"
    foreach ($sv in $skippedVariant) {
        Write-Host ("  {0}" -f $sv.Table) -ForegroundColor Yellow
        Write-BatchLog ("      {0}: {1}" -f $sv.Table, $sv.Reason)
    }
}
