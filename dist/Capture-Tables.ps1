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
#>
[CmdletBinding()]
param(
    [string]$VpxExe,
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
    [string]$VpxVersion,     # '10.8.1' (BGFX, default) or '10.8' (GL, through OpenComposite)
    [string]$VpxArguments,   # start options before the table path, e.g. '-minimized -play'
    [string]$Mode,           # 'picture' (PNG, default) or 'video' (MP4/OGV, camera swing)
    [switch]$Tune,
    [switch]$AddBackglass,
    [switch]$UseCaptureIni   # own VPX ini through -Ini (crashes some 10.8.1 builds, therefore off by default)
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
if (-not $VpxExe) { $VpxExe = CfgValue 'VpxExe' }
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
if (-not $VpxVersion) { $VpxVersion = CfgValue 'VpxVersion' }
if ($VpxVersion -ne '10.8') { $VpxVersion = '10.8.1' }
if (-not $Mode) { $Mode = CfgValue 'CaptureMode' }
if ($Mode -ne 'video' -or $Tune) { $Mode = 'picture' }   # the live preview always makes pictures
$videoFormat = if ((CfgValue 'VideoFormat') -eq 'ogv') { 'ogv' } else { 'mp4' }   # ogv = Ogg Theora (e.g. for Godot)
$ext = if ($Mode -eq 'video') { '.' + $videoFormat } else { '.png' }
$env:VPXCAPTURE_MODE = $Mode
if ($Mode -eq 'video') { $Timeout += 60 }   # recording + encoding take longer
if (-not $PSBoundParameters.ContainsKey('VpxArguments')) { $VpxArguments = CfgValue 'VpxArguments' }
if (-not $VpxArguments) { $VpxArguments = if ($VpxVersion -eq '10.8') { '-minimized -play' } else { '-play' } }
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
if (-not $VpxExe) { throw "No VPX program set: enter VpxExe in $settingsFile (or use Setup.exe) or pass -VpxExe." }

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
    $vpxLogs = @((Join-Path (Split-Path $VpxExe) 'vpinball.log'))
    if ($env:APPDATA) { $vpxLogs += (Join-Path $env:APPDATA 'VPinballX\10.8\vpinball.log') }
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
if (-not (Test-Path -LiteralPath $VpxExe)) { throw "VPX not found: $VpxExe" }
$VpxExe = (Resolve-Path -LiteralPath $VpxExe).Path
$runtimeJson = Join-Path $RuntimeDir 'vpxcapture_runtime.json'
$runtimeDll = Join-Path $RuntimeDir 'vpx_xr_capture.dll'
$runtimeIni = Join-Path $RuntimeDir 'vpxcapture.ini'
foreach ($f in @($runtimeJson, $runtimeDll, $runtimeIni)) { if (-not (Test-Path -LiteralPath $f)) { throw "Missing: $f" } }

$tables = @()
if ($Table) {
    $tables = @(Get-Item -LiteralPath $Table)
} elseif ($TablesDir) {
    $tables = @(Get-ChildItem -LiteralPath $TablesDir -Recurse -File -Filter '*.vpx' | Where-Object { $_.Name -like $Filter } | Sort-Object FullName)
} else {
    throw 'Please set a tables folder (TablesDir) or pass -Table.'
}
if ($Tune -and $tables.Count -ne 1) { throw 'Tune mode needs exactly one table (-Table).' }
if ($tables.Count -eq 0) { throw 'No .vpx files found.' }

# ---------------------------------------------------------------------------------------------
# Capture ini for VPX: copy of the normal settings + forced VR / camera related values
# ---------------------------------------------------------------------------------------------
if ($UseCaptureIni) {
    if (-not (Test-Path -LiteralPath $CaptureIni)) {
        if (-not $BaseIni) {
            $candidates = @(Join-Path (Split-Path $VpxExe) 'VPinballX.ini')
            if ($env:APPDATA) { $candidates += (Join-Path $env:APPDATA 'VPinballX\10.8\VPinballX.ini') }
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
$iniCandidates = @(Join-Path (Split-Path $VpxExe) 'VPinballX.ini')
if ($env:APPDATA) {
    $iniCandidates += (Join-Path $env:APPDATA 'VPinballX\10.8\VPinballX.ini')  # VPX 10.8.1
    $iniCandidates += (Join-Path $env:APPDATA 'VPinballX\VPinballX.ini')       # VPX 10.8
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
# Keys and VPX defaults (used when a key is not in the VPX settings yet), from the VPX sources
$vrRefDefaults = if ($VpxVersion -eq '10.8') {
    [ordered]@{ 'PlayerVR.TableZ' = '80'; 'PlayerVR.Slope' = '6.5'; 'PlayerVR.ScaleToFixedWidth' = '0'; 'PlayerVR.ScaleAbsolute' = '55'; 'PlayerVR.ScaleRelative' = '1' }
} else {
    [ordered]@{ 'PlayerVR.TableZ' = '0'; 'Player.LockbarWidth' = '70'; 'Player.LockbarHeight' = '85' }
}
$vrRefKeys = @($vrRefDefaults.Keys)
$fixVr = (CfgValue 'FixVrTable') -ne '0'
if ($fixVr -and -not $UseCaptureIni -and $userIniBackups.Count -gt 0 -and ('VpxCfgIni' -as [type])) {
    $refSection = "VRReference_$VpxVersion"
    # The settings file VPX of this version uses (first existing)
    $primaryOrder = if ($VpxVersion -eq '10.8') { @(2, 0, 1) } else { @(1, 0, 2) }
    $primary = $null
    foreach ($i in $primaryOrder) { if ($i -lt $iniCandidates.Count -and (Test-Path -LiteralPath $iniCandidates[$i])) { $primary = $iniCandidates[$i]; break } }
    $ref = [ordered]@{}
    foreach ($k in $vrRefKeys) {
        $v = [VpxCfgIni]::Get($refSection, $k, $settingsFile)
        if ($v -ne '') { $ref[$k] = $v }
    }
    if ($ref.Count -eq 0 -and $primary) {
        foreach ($k in $vrRefKeys) {
            $sec, $key = $k.Split('.', 2)
            $v = [VpxCfgIni]::Get($sec, $key, $primary)
            if ($v -eq '') { $v = $vrRefDefaults[$k] }
            $ref[$k] = $v
            [VpxCfgIni]::Set($refSection, $k, $v, $settingsFile)
        }
        if ($ref.Count -gt 0) { Write-Info ("VR table height/size reference taken from {0}" -f $primary) }
    }
    if ($ref.Count -gt 0) {
        foreach ($b in $userIniBackups) {
            foreach ($k in $ref.Keys) {
                $sec, $key = $k.Split('.', 2)
                $cur = [VpxCfgIni]::Get($sec, $key, $b.Ini)
                if ($cur -ne '' -or ($b.Ini -eq $primary)) { [VpxCfgIni]::Set($sec, $key, $ref[$k], $b.Ini) }  # other files only if they use the key
            }
        }
        $refText = ($ref.Keys | ForEach-Object { '{0}={1}' -f $_, $ref[$_] }) -join ', '
        Write-Info "VR table height/size fixed for the capture: $refText"
        $script:vrRefText = $refText
    }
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
# VPX 10.8 reads the keyboard with DirectInput: keys must be sent as real (synthetic) key presses
$env:VPXCAPTURE_KEYMETHOD = if ($VpxVersion -eq '10.8') { 'sendinput' } else { 'post' }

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
$baseArgs = Split-Args $VpxArguments
if (-not ($baseArgs | Where-Object { $_ -ieq '-play' })) { $baseArgs += '-play' }
Write-BatchLog ("=== Start: VPX {0} | {1} | options: {2} | key method: {3} | mode: {4}" -f $VpxVersion, $VpxExe, ($baseArgs -join ' '), $env:VPXCAPTURE_KEYMETHOD, ($Mode + $(if ($Mode -eq 'video') { ' ' + $videoFormat } else { '' })))
Write-BatchLog ("    Close after each table: {0}" -f ($KillAfterEach -join ', '))
if ($script:vrRefText) { Write-BatchLog ("    VR table height/size fixed: {0}" -f $script:vrRefText) }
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
try {
foreach ($t in $tables) {
    $n++
    $picDir = if ($PicturesInTablesFolder) { $t.DirectoryName } else { $OutDir }
    $out = Join-Path $picDir ($t.BaseName + $ext)
    if ((Test-Path -LiteralPath $out) -and -not $Force -and -not $Tune) {
        $skipped++; Write-Host ("[{0}/{1}] skipped (exists): {2}" -f $n, $tables.Count, $t.Name) -ForegroundColor DarkGray
        continue
    }
    if (-not $Tune -and (Test-Path -LiteralPath $out)) { Remove-Item -LiteralPath $out -Force }
    $env:VPXCAPTURE_OUT = $out
    Write-Info ("[{0}/{1}] {2}" -f $n, $tables.Count, $t.Name)

    $vpxArgs = @()
    if ($UseCaptureIni) { $vpxArgs += @('-Ini', ('"{0}"' -f $CaptureIni)) }
    $vpxArgs += $baseArgs
    $vpxArgs += ('"{0}"' -f $t.FullName)
    Write-BatchLog ("[{0}/{1}] {2}" -f $n, $tables.Count, $t.Name)
    Write-BatchLog ("  Command: `"{0}`" {1}" -f $VpxExe, ($vpxArgs -join ' '))
    # Programs that appeared late after the previous table (or survived it) are ended before the next one
    Close-Helpers 0 'Left over from the previous table'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $p = Start-Process -FilePath $VpxExe -ArgumentList $vpxArgs -WorkingDirectory (Split-Path $VpxExe) -PassThru
    $null = $p.Handle  # needed so ExitCode is available later (PowerShell 5.1)

    if ($Tune) {
        Write-Host "Tune mode: VPX is running. Edit $runtimeIni and save it;"
        Write-Host "the picture $out is rewritten every few seconds. Close VPX to finish."
        $result = Wait-Vpx $p 0
        Write-BatchLog "  Tune mode ended: $result"
        Close-Helpers 3 'Still running after VPX'
        Show-Diagnostics $p $sw
        break
    }

    $status = 'ok'
    $result = Wait-Vpx $p $Timeout
    if ($result -eq 'timeout') { $status = 'timeout' }
    if ($result -eq 'script-error') { $status = 'script-error' }
    Close-Helpers 3 'Still running after VPX'
    if ($status -eq 'ok' -and -not (Test-Path -LiteralPath $out)) {
        $code = $null; try { $code = $p.ExitCode } catch {}
        $status = if ($result -eq 'editor-closed') { 'no-picture (VPX stayed in editor)' } else { 'no-picture (exit ' + $code + ')' }
    }
    Write-BatchLog "  Result: $status ($([int]$sw.Elapsed.TotalSeconds) s)"
    if ($status -eq 'ok') { $ok++ } else { $failed++; Write-Warning "  -> $status"; Show-Diagnostics $p $sw }
    ('{0};{1};{2};{3:N0}' -f (Get-Date -Format s), $t.Name, $status, $sw.Elapsed.TotalSeconds) | Out-File -FilePath $logCsv -Append -Encoding utf8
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
Write-Host ("Done: {0} ok, {1} failed, {2} skipped. Pictures in {3}" -f $ok, $failed, $skipped, $picWhere) -ForegroundColor Green
