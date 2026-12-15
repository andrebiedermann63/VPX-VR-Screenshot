<#
  VPX VR Screenshot - VPX variants A-D (shared by Setup.ps1 and Capture-Tables.ps1)

  Each variant is one VPX program with its own type, start options and VPX settings file.
  Settings in Capture-Settings.ini, section [Pfade] (variant A keeps the old key names):

      A: VpxLabel,   VpxExe,   VpxVersion,   VpxArguments,   VpxIni
      B: VpxLabel_B, VpxExe_B, VpxVersion_B, VpxArguments_B, VpxIni_B     (C, D the same)

  VpxVersion = type of the program: 10.8 (GL, OpenComposite), 10.8.1 (BGFX), 10.9 (BGFX, untested).
  VpxIni empty = found automatically (see Get-AutoVpxIni).

  Which table uses which variant: a table list (CSV, e.g. the tables.csv of the VPX VR Launcher),
  column "VPX" (A-D, empty = A), table found by the column "Filename". The file is only read.
#>

$script:VpxVariantLetters = @('A', 'B', 'C', 'D')
$script:VpxKinds = @('10.8', '10.8.1', '10.9')

# Key name of a setting for one variant: A keeps the old name (VpxExe), B-D get a suffix (VpxExe_B)
function Get-VariantKey([string]$base, [string]$letter) {
    if ($letter -eq 'A') { return $base }
    return ($base + '_' + $letter)
}

# Type of a VPX program: '10.8' (GL), '10.8.1' (BGFX, also the old default) or '10.9'
function ConvertTo-VpxKind([string]$value) {
    $v = ([string]$value).Trim()
    if ($v -eq '10.8') { return '10.8' }
    if ($v -eq '10.9') { return '10.9' }
    return '10.8.1'
}

# Types that were never tested with this tool
function Test-VpxKindUntested([string]$kind) { return ($kind -eq '10.9') }

# Default start options of a type (the table path is added at the end)
function Get-VpxKindDefaultArgs([string]$kind) {
    if ($kind -eq '10.8') { return '-minimized -play' }
    return '-play'
}

# How keys are sent: VPX 10.8 reads the keyboard with DirectInput (real key presses needed)
function Get-VpxKindKeyMethod([string]$kind) {
    if ($kind -eq '10.8') { return 'sendinput' }
    return 'post'
}

# Environment variables for the VPX process of a type (only for the VPX started by this tool).
# VPX 10.9 reads the keyboard through raw input by default (setting Input.RawKeyboard); raw input ignores the
# window messages the runtime sends, so Align VR view / credits / start never arrive. VPX documents the
# environment variable SDL_WINDOWS_RAW_KEYBOARD as override (src/core/player.cpp): 0 = window messages.
function Get-VpxKindEnv([string]$kind) {
    if ($kind -eq '10.9') { return [ordered]@{ 'SDL_WINDOWS_RAW_KEYBOARD' = '0' } }
    return [ordered]@{}
}

# Settings folder of a type below %APPDATA%\VPinballX
function Get-VpxKindAppDataIni([string]$kind) {
    if (-not $env:APPDATA) { return $null }
    $root = Join-Path $env:APPDATA 'VPinballX'
    switch ($kind) {
        '10.8'  { return (Join-Path $root 'VPinballX.ini') }
        '10.9'  { return (Join-Path $root '10.9\VPinballX.ini') }
        default { return (Join-Path $root '10.8\VPinballX.ini') }
    }
}

# Settings file VPX uses, found automatically: %APPDATA%\VPinballX\<version>\ first, then the program folder
# (option "store settings next to the program"). Returns the first existing file, else the expected one.
function Get-AutoVpxIni([string]$exe, [string]$kind) {
    $cands = @()
    $app = Get-VpxKindAppDataIni $kind
    if ($app) { $cands += $app }
    if ($exe) {
        try { $cands += (Join-Path (Split-Path -Parent $exe) 'VPinballX.ini') } catch {}
    }
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return $c } }
    if ($cands.Count -gt 0) { return $cands[0] }
    return $null
}

# Section in Capture-Settings.ini with the fixed VR values of a type.
# 10.9 uses fixed neutral values (VPX defaults), never values of a session with the real headset, so the
# pictures do not depend on it: the camera values of the tool alone decide the view.
function Get-VrRefSection([string]$kind) {
    if ($kind -eq '10.9') { return 'VRFixed_10.9' }
    return "VRReference_$kind"
}
function Test-VrRefNeutral([string]$kind) { return ($kind -eq '10.9') }

# Keys of the fixed VR table height / size and their VPX defaults (from the VPX sources)
function Get-VrRefDefaults([string]$kind) {
    if ($kind -eq '10.8') {
        return [ordered]@{ 'PlayerVR.TableZ' = '80'; 'PlayerVR.Slope' = '6.5'; 'PlayerVR.ScaleToFixedWidth' = '0'; 'PlayerVR.ScaleAbsolute' = '55'; 'PlayerVR.ScaleRelative' = '1' }
    }
    if ($kind -eq '10.9') {
        # 10.9: Align VR view only sets RoomOffsetX/Y and RoomYaw; the height (RoomOffsetZ, keys 8/2), the table
        # offsets, seated tilt, lockbar size and player position (added by the alignment) are kept from earlier sessions
        return [ordered]@{
            'PlayerVR.RoomOffsetZ' = '0'; 'PlayerVR.TableOffsetY' = '0'; 'PlayerVR.TableOffsetZ' = '0'; 'PlayerVR.SeatedTilt' = '0'
            'PlayerVR.OverrideLockbarWidth' = '1'; 'PlayerVR.OverrideLockbarHeight' = '1'
            'Player.LockbarWidth' = '70'; 'Player.LockbarHeight' = '85'; 'Player.ScreenPlayerX' = '0'; 'Player.ScreenPlayerY' = '-10'
        }
    }
    # 10.8.1
    return [ordered]@{ 'PlayerVR.TableZ' = '0'; 'Player.LockbarWidth' = '70'; 'Player.LockbarHeight' = '85' }
}

# Reads all four variants. $getValue = scriptblock { param($key) ... } returning the value or '' / $null.
# Problem: '' (usable), 'no-program', 'exe-missing', 'ini-missing'
function Get-VpxVariants([scriptblock]$getValue) {
    $result = [ordered]@{}
    foreach ($l in $script:VpxVariantLetters) {
        $exe = [string](& $getValue (Get-VariantKey 'VpxExe' $l))
        $exe = $exe.Trim().Trim('"')
        $kind = ConvertTo-VpxKind ([string](& $getValue (Get-VariantKey 'VpxVersion' $l)))
        $vargs = ([string](& $getValue (Get-VariantKey 'VpxArguments' $l))).Trim()
        if (-not $vargs) { $vargs = Get-VpxKindDefaultArgs $kind }
        $label = ([string](& $getValue (Get-VariantKey 'VpxLabel' $l))).Trim()
        $iniSet = ([string](& $getValue (Get-VariantKey 'VpxIni' $l))).Trim().Trim('"')
        $ini = if ($iniSet) { $iniSet } else { Get-AutoVpxIni $exe $kind }
        $problem = ''
        if (-not $exe) { $problem = 'no-program' }
        elseif (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { $problem = 'exe-missing' }
        elseif (-not $ini -or -not (Test-Path -LiteralPath $ini -PathType Leaf)) { $problem = 'ini-missing' }
        $result[$l] = [pscustomobject]@{
            Letter = $l; Label = $label; Exe = $exe; Kind = $kind; Args = $vargs
            Ini = $ini; IniAuto = (-not $iniSet); Problem = $problem
        }
    }
    return $result
}

# Short text for a variant: 'C (10.9 BGFX)' or 'C'
function Get-VariantName($v) {
    if ($v.Label) { return ('{0} ({1})' -f $v.Letter, $v.Label) }
    return $v.Letter
}

# ---------------------------------------------------------------------------------------------
# Table list (CSV). Encoding: UTF-8 with or without BOM, or ANSI (Windows-1252). Separator ';'.
# Fields with ';', '"' or line breaks are in quotes, '"' inside is doubled.
# Returns: Map (file name in lower case -> variant text as written, '' = none), HasVpxColumn, Rows, Duplicates
# ---------------------------------------------------------------------------------------------
function Read-TextAuto([string]$path) {
    $bytes = [IO.File]::ReadAllBytes($path)
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        return [Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3)
    }
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        return [Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2)
    }
    try {
        $strict = New-Object Text.UTF8Encoding($false, $true)   # throws on invalid UTF-8 -> ANSI
        return $strict.GetString($bytes)
    } catch {
        return [Text.Encoding]::GetEncoding(1252).GetString($bytes)
    }
}

function ConvertFrom-SemicolonCsv([string]$text) {
    $records = New-Object System.Collections.Generic.List[object]
    $fields = New-Object System.Collections.Generic.List[string]
    $sb = New-Object System.Text.StringBuilder
    $inQuotes = $false
    $i = 0
    $n = $text.Length
    while ($i -lt $n) {
        $c = $text[$i]
        if ($inQuotes) {
            if ($c -eq '"') {
                if ($i + 1 -lt $n -and $text[$i + 1] -eq '"') { [void]$sb.Append('"'); $i += 2; continue }
                $inQuotes = $false; $i++; continue
            }
            [void]$sb.Append($c); $i++; continue
        }
        if ($c -eq '"') { $inQuotes = $true; $i++; continue }
        if ($c -eq ';') { $fields.Add($sb.ToString()); [void]$sb.Clear(); $i++; continue }
        if ($c -eq "`r" -or $c -eq "`n") {
            $fields.Add($sb.ToString()); [void]$sb.Clear()
            $records.Add($fields.ToArray()); $fields.Clear()
            if ($c -eq "`r" -and $i + 1 -lt $n -and $text[$i + 1] -eq "`n") { $i++ }
            $i++; continue
        }
        [void]$sb.Append($c); $i++
    }
    if ($sb.Length -gt 0 -or $fields.Count -gt 0) { $fields.Add($sb.ToString()); $records.Add($fields.ToArray()) }
    return ,$records
}

# Filename of the table list: "Table.vpx" or "Folder\Table.vpx" (one folder per table, VPX 10.9 style),
# always relative to the tables folder; "\" or "/". Returns Rel (with "\"), Leaf, Folder and Error ('' = fine).
function ConvertTo-TableRelPath([string]$fileName) {
    $fn = $fileName.Trim().Replace('/', '\')
    $res = [pscustomobject]@{ Rel = $fn; Leaf = ''; Folder = ''; Error = '' }
    if ($fn -match '^[A-Za-z]:' -or $fn.StartsWith('\') -or $fn.Contains(':')) { $res.Error = 'absolute path'; return $res }
    $parts = $fn.Split('\')
    foreach ($p in $parts) {
        if ($p.Trim() -eq '..' -or $p.Trim() -eq '.') { $res.Error = "'..' or '.' in the path"; return $res }
        if ($p.Trim() -eq '') { $res.Error = 'empty folder or file name'; return $res }
    }
    if ($parts.Count -gt 2) { $res.Error = 'more than one folder level'; return $res }
    $res.Leaf = $parts[$parts.Count - 1].Trim()
    if (-not $res.Leaf.EndsWith('.vpx', [StringComparison]::OrdinalIgnoreCase)) { $res.Leaf += '.vpx' }   # the field itself stays as written
    if ($parts.Count -eq 2) { $res.Folder = $parts[0].Trim() }
    $res.Rel = if ($res.Folder) { $res.Folder + '\' + $res.Leaf } else { $res.Leaf }
    return $res
}

# Path of a table relative to the tables folder, with "\" (file name only if outside the folder or no folder)
function Get-TableRelPath([string]$tablesDir, [string]$fullPath) {
    $full = $fullPath.Replace('/', '\')
    if ($tablesDir) {
        $base = $tablesDir.Replace('/', '\').TrimEnd('\') + '\'
        if ($full.StartsWith($base, [StringComparison]::OrdinalIgnoreCase)) { return $full.Substring($base.Length) }
    }
    return $full.Substring($full.LastIndexOf('\') + 1)
}

function Read-TablesCsv([string]$path) {
    $text = Read-TextAuto $path
    $records = ConvertFrom-SemicolonCsv $text
    $map = @{}          # "folder\file.vpx" or "file.vpx" (lower case) -> entry
    $leafOld = @{}      # file name -> entry, lines without a folder (old form: match in any folder)
    $leafFolder = @{}   # file name -> entries with a folder (used when the folder was renamed)
    $invalidLeaf = @{}  # file name -> reason, lines with a Filename that is not allowed
    $entries = @()
    $invalid = @()
    $dups = @()
    $header = $null
    $fileCol = -1; $vpxCol = -1; $rows = 0
    foreach ($r in $records) {
        $nonEmpty = @($r | Where-Object { $_.Trim() -ne '' }).Count
        if ($nonEmpty -eq 0) { continue }
        if (-not $header) {
            $header = $r
            for ($k = 0; $k -lt $r.Count; $k++) {
                $h = $r[$k].Trim().TrimStart([char]0xFEFF).Trim()
                if ($h -ieq 'Filename' -and $fileCol -lt 0) { $fileCol = $k }
                if ($h -ieq 'VPX' -and $vpxCol -lt 0) { $vpxCol = $k }
            }
            if ($fileCol -lt 0) { throw "Table list without the column 'Filename': $path" }
            continue
        }
        if ($fileCol -ge $r.Count) { continue }
        $fn = $r[$fileCol].Trim()
        if (-not $fn) { continue }
        $var = ''
        if ($vpxCol -ge 0 -and $vpxCol -lt $r.Count) { $var = $r[$vpxCol].Trim() }
        $rows++
        $rp = ConvertTo-TableRelPath $fn
        if ($rp.Error) {
            $invalid += [pscustomobject]@{ Filename = $fn; Reason = $rp.Error }
            $leaf = $fn.Replace('/', '\'); $leaf = $leaf.Substring($leaf.LastIndexOf('\') + 1).Trim().ToLowerInvariant()
            if ($leaf -and -not $invalidLeaf.ContainsKey($leaf)) { $invalidLeaf[$leaf] = "invalid Filename '$fn' in the table list ($($rp.Error))" }
            continue
        }
        $key = $rp.Rel.ToLowerInvariant()
        if ($map.ContainsKey($key)) { $dups += $rp.Rel; continue }   # first line wins
        $entry = [pscustomobject]@{ Filename = $fn; Rel = $rp.Rel; Leaf = $rp.Leaf; Folder = $rp.Folder; Var = $var }
        $map[$key] = $entry
        $entries += $entry
        $lk = $rp.Leaf.ToLowerInvariant()
        if ($rp.Folder) {
            if (-not $leafFolder.ContainsKey($lk)) { $leafFolder[$lk] = @() }
            $leafFolder[$lk] += $entry
        } elseif (-not $leafOld.ContainsKey($lk)) { $leafOld[$lk] = $entry }
    }
    if (-not $header) { throw "Table list is empty: $path" }
    return [pscustomobject]@{ Map = $map; Entries = $entries; LeafOld = $leafOld; LeafFolder = $leafFolder; InvalidLeaf = $invalidLeaf; Invalid = $invalid; HasVpxColumn = ($vpxCol -ge 0); Rows = $rows; Duplicates = $dups }
}

# Variant of one table. $relPath = path relative to the tables folder ("Folder\Table.vpx" or "Table.vpx").
# Order: exact path, line without folder with the same file name, the only line with this file name in another folder.
# Returns Letter ('' = do not start), Raw (as written), NotInList, Why (reason when Letter is ''), Note (for the log)
function Resolve-TableVariant($csv, [string]$relPath) {
    $res = [pscustomobject]@{ Letter = 'A'; Raw = ''; NotInList = $false; Why = ''; Note = '' }
    if (-not $csv) { return $res }
    $rel = $relPath.Replace('/', '\')
    $leaf = $rel.Substring($rel.LastIndexOf('\') + 1).ToLowerInvariant()
    $entry = $null
    if ($csv.Map.ContainsKey($rel.ToLowerInvariant())) { $entry = $csv.Map[$rel.ToLowerInvariant()] }
    elseif ($csv.LeafOld.ContainsKey($leaf)) { $entry = $csv.LeafOld[$leaf] }
    elseif ($csv.LeafFolder.ContainsKey($leaf) -and @($csv.LeafFolder[$leaf]).Count -eq 1) {
        $entry = @($csv.LeafFolder[$leaf])[0]
        if ($rel.Contains('\')) { $res.Note = "listed as '$($entry.Filename)' (other folder)" }
    }
    elseif ($csv.LeafFolder.ContainsKey($leaf)) {
        $res.Letter = ''; $res.Why = "file name is in the table list several times with other folders, none is '$rel'"
        return $res
    }
    elseif ($csv.InvalidLeaf.ContainsKey($leaf)) { $res.Letter = ''; $res.Why = $csv.InvalidLeaf[$leaf]; return $res }
    else { $res.NotInList = $true; return $res }
    $res.Raw = [string]$entry.Var
    $u = $res.Raw.Trim().ToUpperInvariant()
    if ($u -eq '') { $u = 'A' }
    if ($script:VpxVariantLetters -notcontains $u) { $res.Letter = ''; $res.Why = "unknown VPX variant '$($res.Raw)' (use A, B, C or D)"; return $res }
    $res.Letter = $u
    return $res
}
