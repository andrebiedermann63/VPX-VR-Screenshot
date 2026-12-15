<#
  VPX VR Screenshot - settings window
  - Camera, capture sequence and batch options in one window, changes are saved immediately
  - Drop a table (.vpx) on the window -> VPX starts in preview mode (Tune), live preview on the right
  - Languages: lang\<code>.psd1 (de, en, ...)
#>
param([string]$Table)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
trap {
    [Windows.Forms.MessageBox]::Show($_.ToString() + "`r`n`r`n" + $_.InvocationInfo.PositionMessage, 'VPX VR Screenshot') | Out-Null
    exit 1
}
Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class VpxIni {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    public static extern bool WritePrivateProfileString(string section, string key, string value, string file);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern int GetPrivateProfileString(string section, string key, string def, StringBuilder ret, int size, string file);
    public static string Get(string section, string key, string def, string file) {
        var sb = new StringBuilder(2048);
        GetPrivateProfileString(section, key, def, sb, 2048, file);
        return sb.ToString();
    }
}
"@

$inv = [Globalization.CultureInfo]::InvariantCulture
$ScriptDir = $PSScriptRoot
if (-not $ScriptDir) { $ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition }
$AppVersion = '?'
$versionFile = Join-Path $ScriptDir 'VERSION.txt'
if (Test-Path -LiteralPath $versionFile) { $AppVersion = ([IO.File]::ReadAllText($versionFile)).Trim() }
$files = @{
    runtime  = Join-Path $ScriptDir 'runtime\vpxcapture.ini'
    settings = Join-Path $ScriptDir 'Capture-Settings.ini'
}
$captureScript = Join-Path $ScriptDir 'Capture-Tables.ps1'
$variantsScript = Join-Path $ScriptDir 'VpxVariants.ps1'
$langDir = Join-Path $ScriptDir 'lang'
foreach ($f in @($files.runtime, $captureScript, $variantsScript)) {
    if (-not (Test-Path -LiteralPath $f)) { [Windows.Forms.MessageBox]::Show("Missing / fehlt: $f", 'VPX VR Screenshot') | Out-Null; exit 1 }
}
if (-not (Test-Path -LiteralPath $files.settings)) { Set-Content -LiteralPath $files.settings -Value "[Pfade]`r`n`r`n[Optionen]" -Encoding Ascii }

function Read-Ini($file, $section, $key, $def) {
    $v = [VpxIni]::Get($section, $key, '', $files[$file]).Trim().Trim('"')
    if ($v -eq '') { return $def }
    return $v
}
function Write-Ini($file, $section, $key, $value) {
    [VpxIni]::WritePrivateProfileString($section, $key, [string]$value, $files[$file]) | Out-Null
}

# VPX variants A-D and the table list (shared with Capture-Tables.ps1)
. $variantsScript
function Get-SetupVariants { return (Get-VpxVariants { param($k) Read-Ini 'settings' 'Pfade' $k '' }) }
# Process names of all VPX programs of the variants (to stop a running preview)
function Get-VpxProcessNames {
    $names = @()
    foreach ($v in (Get-SetupVariants).Values) { if ($v.Exe) { $names += [IO.Path]::GetFileNameWithoutExtension($v.Exe) } }
    if ($names.Count -eq 0) { $names = @('VPinballX_BGFX64') }
    return ,@($names | Select-Object -Unique)
}
# Variant of one table and why it cannot be started ('' = fine)
function Get-TableVariantInfo([string]$tablePath) {
    $csvPath = Read-Ini 'settings' 'Pfade' 'TablesCsv' ''
    $csv = $null
    if ($csvPath) {
        if (-not (Test-Path -LiteralPath $csvPath -PathType Leaf)) { return @{ Why = ((T 'TableListMissing') -f $csvPath); Variant = $null } }
        try { $csv = Read-TablesCsv $csvPath } catch { return @{ Why = ((T 'TableListError') -f $_.Exception.Message); Variant = $null } }
    }
    $rv = Resolve-TableVariant $csv (Get-TableRelPath (Read-Ini 'settings' 'Pfade' 'TablesDir' '') $tablePath)
    if (-not $rv.Letter) {
        if ($rv.Raw) { return @{ Why = ((T 'VariantUnknown') -f $rv.Raw); Variant = $null } }
        return @{ Why = ((T 'TableListProblem') -f $rv.Why); Variant = $null }
    }
    $v = (Get-SetupVariants)[$rv.Letter]
    $why = ''
    if ($v.Problem -eq 'no-program') { $why = (T 'VariantNoProgram') -f $v.Letter }
    elseif ($v.Problem -eq 'exe-missing') { $why = (T 'VariantExeMissing') -f $v.Letter, $v.Exe }
    elseif ($v.Problem -eq 'ini-missing') { $why = (T 'VariantIniMissing') -f $v.Letter, $v.Ini }
    return @{ Why = $why; Variant = $v }
}

# ---------------------------------------------------------------------------------------------
# Language
# ---------------------------------------------------------------------------------------------
$languages = @{}
foreach ($lf in (Get-ChildItem -LiteralPath $langDir -Filter '*.psd1' -ErrorAction SilentlyContinue)) {
    try { $languages[$lf.BaseName] = Import-PowerShellDataFile -LiteralPath $lf.FullName } catch {}
}
$langCode = Read-Ini 'settings' 'Optionen' 'Language' ''
if (-not $langCode) { $langCode = 'en' }
if (-not $languages.ContainsKey($langCode)) { $langCode = if ($languages.ContainsKey('en')) { 'en' } else { @($languages.Keys)[0] } }
$S = $languages[$langCode]
if (-not $S) { [Windows.Forms.MessageBox]::Show("No language files in $langDir", 'VPX VR Screenshot') | Out-Null; exit 1 }
function T($key) { if ($S.ContainsKey($key)) { return $S[$key] } if ($languages['en'] -and $languages['en'].ContainsKey($key)) { return $languages['en'][$key] } return $key }


# ---------------------------------------------------------------------------------------------
# Window size (Normal 100% / Large 150% / Double 200%)
# Stored as [Optionen] SetupScale (InvariantCulture, '.' as decimal separator; ',' accepted when read).
# The window is laid out for 100% and scaled once right before ShowDialog (Apply-WindowScale).
# ---------------------------------------------------------------------------------------------
function Get-SetupScale {
    $raw = (Read-Ini 'settings' 'Optionen' 'SetupScale' '1') -replace ',', '.'
    $v = 1.0
    if (-not [double]::TryParse($raw, [Globalization.NumberStyles]::Float, $inv, [ref]$v)) { $v = 1.0 }
    return [Math]::Min(3.0, [Math]::Max(1.0, $v))
}
function Set-SetupScale([double]$v) {
    Write-Ini 'settings' 'Optionen' 'SetupScale' ($v.ToString('0.##', $inv))
}
function Get-AllControls($parent, $list) {
    foreach ($c in $parent.Controls) {
        [void]$list.Add($c)
        Get-AllControls $c $list
    }
}
# Scales the finished 100% layout once. Returns the factor actually used.
function Apply-WindowScale {
    $f = Get-SetupScale
    # Never larger than the screen: largest factor that fits the working area
    $wa = [Windows.Forms.Screen]::FromPoint([Windows.Forms.Cursor]::Position).WorkingArea
    $fit = [Math]::Min($wa.Width / [double]$form.Width, $wa.Height / [double]$form.Height)
    $f = [Math]::Min($f, $fit)
    if ($f -le 1.001) { return 1.0 }

    # FIRST remember every control's 100% font (fonts are inherited, so they must be read before any change)
    $all = New-Object System.Collections.ArrayList
    Get-AllControls $form $all
    $fonts = @()
    foreach ($c in $all) { $fonts += , @($c, $c.Font) }
    $formFont = $form.Font
    # 100% values that Form.Scale does not handle (ListView / DataGridView columns and rows)
    $extra = @()
    foreach ($c in $all) {
        if ($c -is [Windows.Forms.ListView]) {
            foreach ($col in $c.Columns) { $extra += , @($col, 'Width', $col.Width) }
        }
        elseif ($c -is [Windows.Forms.DataGridView]) {
            foreach ($col in $c.Columns) {
                if ($col.AutoSizeMode -ne 'Fill') { $extra += , @($col, 'Width', $col.Width) }
                $extra += , @($col, 'MinimumWidth', $col.MinimumWidth)
            }
            $extra += , @($c, 'ColumnHeadersHeight', $c.ColumnHeadersHeight)
            $extra += , @($c.RowTemplate, 'Height', $c.RowTemplate.Height)
            foreach ($row in $c.Rows) { $extra += , @($row, 'Height', $row.Height) }
        }
    }
    $clientW = $form.ClientSize.Width
    $clientH = $form.ClientSize.Height
    $leftW = $left.Width

    # Positions and sizes of all controls
    $form.Scale((New-Object System.Drawing.SizeF([single]$f, [single]$f)))
    $form.ClientSize = New-Object Drawing.Size([int][Math]::Round($clientW * $f), [int][Math]::Round($clientH * $f))
    $left.Width = [int][Math]::Round($leftW * $f)   # the preview (Dock Fill) gets the rest and grows too

    # THEN fonts: every control explicitly from its remembered 100% font
    $form.Font = New-Object Drawing.Font($formFont.FontFamily, [single]($formFont.Size * $f), $formFont.Style, $formFont.Unit)
    foreach ($pair in $fonts) {
        $c = $pair[0]; $o = $pair[1]
        $c.Font = New-Object Drawing.Font($o.FontFamily, [single]($o.Size * $f), $o.Style, $o.Unit)
    }
    foreach ($e in $extra) {
        $obj = $e[0]; $prop = $e[1]; $val = [int][Math]::Round($e[2] * $f)
        if ($prop -eq 'MinimumWidth' -and $val -lt 2) { continue }
        try { $obj.$prop = $val } catch {}
    }
    return $f
}

$script:currentTable = $null
$script:tuneProc = $null
$script:firstBuild = $true
$script:keepTab = 0
do {
$script:rebuildForm = $false

# ---------------------------------------------------------------------------------------------
# Window layout (100%)
# ---------------------------------------------------------------------------------------------
$form = New-Object Windows.Forms.Form
$form.AutoScaleMode = 'None'   # no automatic scaling by Windows Forms: Apply-WindowScale does it once
$script:baseTitle = (T 'WindowTitle') + "  -  v$AppVersion"
$form.Text = $script:baseTitle
$form.Size = New-Object Drawing.Size(1250, 1010)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object Drawing.Font('Segoe UI', 10)

$left = New-Object Windows.Forms.Panel
$left.Dock = 'Left'
$left.Width = 500
$form.Controls.Add($left)

$preview = New-Object Windows.Forms.PictureBox
$preview.Dock = 'Fill'
$preview.SizeMode = 'Zoom'
$preview.BackColor = [Drawing.Color]::FromArgb(30, 30, 30)
$form.Controls.Add($preview)
$preview.BringToFront()

function New-Label($parent, $text, $x, $y, $w, $bold) {
    $l = New-Object Windows.Forms.Label
    $l.Text = $text
    $l.AutoSize = $false
    $l.Location = New-Object Drawing.Point($x, $y)
    $l.Size = New-Object Drawing.Size($w, 24)
    if ($bold) { $l.Font = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold) }
    $parent.Controls.Add($l)
    return $l
}
function New-Button($parent, $text, $x, $y, $w) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $text
    $b.Location = New-Object Drawing.Point($x, $y)
    $b.Size = New-Object Drawing.Size($w, 32)
    $parent.Controls.Add($b)
    return $b
}

# Top: table
New-Label $left (T 'TableDrop') 12 10 470 $true | Out-Null
$lblTable = New-Label $left (T 'NoTable') 12 36 470 $false
$lblTable.ForeColor = [Drawing.Color]::DarkBlue
$btnOpen = New-Button $left (T 'OpenTable') 12 64 225
$btnStop = New-Button $left (T 'StopVpx') 247 64 225

# Middle: tabs
$tabs = New-Object Windows.Forms.TabControl
$tabs.Location = New-Object Drawing.Point(8, 106)
$tabs.Size = New-Object Drawing.Size(484, 710)
$left.Controls.Add($tabs)
$tabStart = New-Object Windows.Forms.TabPage; $tabStart.Text = (T 'TabStart'); $tabs.TabPages.Add($tabStart)
$tabCam = New-Object Windows.Forms.TabPage; $tabCam.Text = (T 'TabCamera'); $tabs.TabPages.Add($tabCam)
$tabCap = New-Object Windows.Forms.TabPage; $tabCap.Text = (T 'TabCapture'); $tabs.TabPages.Add($tabCap)
$tabVid = New-Object Windows.Forms.TabPage; $tabVid.Text = (T 'TabVideo'); $tabs.TabPages.Add($tabVid)
$tabVpx = New-Object Windows.Forms.TabPage; $tabVpx.Text = (T 'TabVpx'); $tabs.TabPages.Add($tabVpx)
$tabBat = New-Object Windows.Forms.TabPage; $tabBat.Text = (T 'TabBatch'); $tabs.TabPages.Add($tabBat)
foreach ($tp in @($tabStart, $tabCam, $tabCap, $tabVid, $tabVpx, $tabBat)) { $tp.AutoScroll = $true; $tp.UseVisualStyleBackColor = $true }

# Bottom: status + hint
$lblStatus = New-Label $left (T 'Ready') 12 822 470 $false
$lblStatus.Size = New-Object Drawing.Size(470, 44)
$lblStatus.ForeColor = [Drawing.Color]::DarkGreen
$lblHint = New-Label $left (T 'Hint') 12 868 470 $false
$lblHint.Size = New-Object Drawing.Size(470, 90)
$lblHint.ForeColor = [Drawing.Color]::DimGray

# ---------------------------------------------------------------------------------------------
# Generic, immediately saving fields
# ---------------------------------------------------------------------------------------------
$script:loading = $true
$controls = @{}

function Add-NumField($tab, [ref]$yRef, $label, $file, $section, $key, $min, $max, $step, $dec, $def) {
    $y = $yRef.Value
    New-Label $tab $label 10 ($y + 4) 300 $false | Out-Null
    $n = New-Object Windows.Forms.NumericUpDown
    $n.Location = New-Object Drawing.Point(320, $y)
    $n.Size = New-Object Drawing.Size(130, 28)
    $n.DecimalPlaces = $dec
    $n.Minimum = [decimal]$min
    $n.Maximum = [decimal]$max
    $n.Increment = [decimal]$step
    $n.Tag = @{ File = $file; Section = $section; Key = $key; Def = $def }
    $val = 0.0
    if (-not [double]::TryParse((Read-Ini $file $section $key ''), [Globalization.NumberStyles]::Float, $inv, [ref]$val)) { $val = $def }
    $n.Value = [decimal][Math]::Min([Math]::Max($val, $min), $max)
    $n.Add_ValueChanged({
        param($sender, $e)
        if ($script:loading) { return }
        $t = $sender.Tag
        $text = ([double]$sender.Value).ToString('0.###', $inv)
        Write-Ini $t.File $t.Section $t.Key $text
        $script:lblStatus.Text = (T 'Saved') -f $t.Key, $text
    })
    $tab.Controls.Add($n)
    $controls["$section.$key"] = $n
    $yRef.Value = $y + 34
    return $n
}

function Add-TextField($tab, [ref]$yRef, $label, $file, $section, $key, $def, $browse) {
    $y = $yRef.Value
    New-Label $tab $label 10 $y 440 $false | Out-Null
    $y += 24
    $tb = New-Object Windows.Forms.TextBox
    $tb.Location = New-Object Drawing.Point(10, $y)
    $tb.Size = New-Object Drawing.Size($(if ($browse) { 400 } else { 440 }), 28)
    $tb.Text = Read-Ini $file $section $key $def
    $tb.Tag = @{ File = $file; Section = $section; Key = $key }
    $tb.Add_TextChanged({
        param($sender, $e)
        if ($script:loading) { return }
        $t = $sender.Tag
        Write-Ini $t.File $t.Section $t.Key $sender.Text.Trim()
        $script:lblStatus.Text = (T 'Saved') -f $t.Key, $sender.Text.Trim()
    })
    $tab.Controls.Add($tb)
    if ($browse) {
        $b = New-Button $tab (T 'Browse') 414 ($y - 2) 36
        $b.Tag = @{ Box = $tb; Mode = $browse }
        $controls["$section.$key.Browse"] = $b
        $b.Add_Click({
            param($sender, $e)
            $box = $sender.Tag.Box
            if ($sender.Tag.Mode -eq 'file' -or $sender.Tag.Mode -eq 'csv') {
                $dlg = New-Object Windows.Forms.OpenFileDialog
                $dlg.Filter = if ($sender.Tag.Mode -eq 'csv') { 'CSV (*.csv)|*.csv|*.*|*.*' } else { 'VPX (*.exe)|*.exe' }
                if ($box.Text -and (Test-Path -LiteralPath $box.Text)) { $dlg.InitialDirectory = Split-Path $box.Text }
                if ($dlg.ShowDialog() -eq 'OK') { $box.Text = $dlg.FileName }
            } else {
                $dlg = New-Object Windows.Forms.FolderBrowserDialog
                if ($box.Text -and (Test-Path -LiteralPath $box.Text)) { $dlg.SelectedPath = $box.Text }
                if ($dlg.ShowDialog() -eq 'OK') { $box.Text = $dlg.SelectedPath }
            }
        })
    }
    $controls["$section.$key"] = $tb
    $yRef.Value = $y + 36
    return $tb
}

function Add-CheckField($tab, [ref]$yRef, $label, $file, $section, $key, $def) {
    $y = $yRef.Value
    $cb = New-Object Windows.Forms.CheckBox
    $cb.Text = $label
    $cb.Location = New-Object Drawing.Point(10, $y)
    $cb.Size = New-Object Drawing.Size(440, 26)
    $cb.Checked = ((Read-Ini $file $section $key $def) -ne '0')
    $cb.Tag = @{ File = $file; Section = $section; Key = $key }
    $cb.Add_CheckedChanged({
        param($sender, $e)
        if ($script:loading) { return }
        $t = $sender.Tag
        $v = if ($sender.Checked) { '1' } else { '0' }
        Write-Ini $t.File $t.Section $t.Key $v
        $script:lblStatus.Text = (T 'Saved') -f $t.Key, $v
    })
    $tab.Controls.Add($cb)
    $controls["$section.$key"] = $cb
    $yRef.Value = $y + 32
    return $cb
}

function Add-Header($tab, [ref]$yRef, $text) {
    New-Label $tab $text 10 ($yRef.Value + 6) 440 $true | Out-Null
    $yRef.Value += 36
}

# ---- Tab: Camera ----------------------------------------------------------------------------
$camFields = @(
    @{ L = 'CamX';     K = 'X';           Min = -1.0;  Max = 1.0;   Step = 0.01; Dec = 2; Def = 0.0 },
    @{ L = 'CamY';     K = 'Y';           Min = 0.0;   Max = 2.5;   Step = 0.01; Dec = 2; Def = 1.0 },
    @{ L = 'CamZ';     K = 'Z';           Min = -1.5;  Max = 1.5;   Step = 0.01; Dec = 2; Def = 0.0 },
    @{ L = 'CamPitch'; K = 'PitchDown';   Min = 0.0;   Max = 90.0;  Step = 0.5;  Dec = 1; Def = 40.0 },
    @{ L = 'CamFov';   K = 'VerticalFov'; Min = 20.0;  Max = 170.0; Step = 1.0;  Dec = 0; Def = 118.0 },
    @{ L = 'CamShift'; K = 'ShiftY';      Min = -0.9;  Max = 0.9;   Step = 0.01; Dec = 2; Def = 0.0 },
    @{ L = 'CamYaw';   K = 'Yaw';         Min = -45.0; Max = 45.0;  Step = 0.1;  Dec = 1; Def = 0.0 },
    @{ L = 'CamRoll';  K = 'Roll';        Min = -45.0; Max = 45.0;  Step = 0.1;  Dec = 1; Def = 0.0 }
)
$y = 10
$btnAlign = New-Button $tabCam (T 'AlignNow') 10 $y 220
$btnAlign.Font = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)
$alignHint = New-Label $tabCam (T 'AlignHint') 240 ($y - 4) 215 $false
$alignHint.Size = New-Object Drawing.Size(215, 60)
$alignHint.ForeColor = [Drawing.Color]::DimGray
$alignHint.Font = New-Object Drawing.Font('Segoe UI', 8.5)
$btnAlign.Add_Click({
    $stamp = [int]((Get-Date).TimeOfDay.TotalSeconds * 10)
    Write-Ini 'runtime' 'Capture' 'RecenterRequest' $stamp
    $script:lblStatus.Text = (T 'AlignSent')
})
$y += 62
New-Label $tabCam (T 'SavedImmediately') 10 $y 440 $false | Out-Null
$y += 32
foreach ($f in $camFields) { Add-NumField $tabCam ([ref]$y) (T $f.L) 'runtime' 'Camera' $f.K $f.Min $f.Max $f.Step $f.Dec $f.Def | Out-Null }
$y += 6
# Camera presets: Camera-Presets.ini next to this script, one section per preset (never shipped, so updates keep it).
# The first entry '(Standard)' holds the factory values and replaces the former 'Camera defaults' button.
$presetFile = Join-Path $ScriptDir 'Camera-Presets.ini'
New-Label $tabCam (T 'PresetLabel') 10 $y 440 $false | Out-Null
$y += 24
$cmbPreset = New-Object Windows.Forms.ComboBox
$cmbPreset.DropDownStyle = 'DropDown'   # pick a preset or type a new name
$cmbPreset.Location = New-Object Drawing.Point(10, ($y + 2))
$cmbPreset.Size = New-Object Drawing.Size(178, 28)
$tabCam.Controls.Add($cmbPreset)
$btnPresetLoad = New-Button $tabCam (T 'PresetLoad') 194 $y 84
$btnPresetSave = New-Button $tabCam (T 'PresetSave') 282 $y 84
$btnPresetDel = New-Button $tabCam (T 'PresetDelete') 370 $y 80
$tipCam = New-Object Windows.Forms.ToolTip
$tipCam.AutoPopDelay = 15000
$tipCam.SetToolTip($cmbPreset, (T 'PresetTip'))
$tipCam.SetToolTip($btnPresetSave, (T 'PresetTip'))
$y += 42
# VR table height / size fixed for captures (see Capture-Tables.ps1: VRReference_<version>)
Add-Header $tabCam ([ref]$y) (T 'HdrVrFix')
Add-CheckField $tabCam ([ref]$y) (T 'VrFixCheck') 'settings' 'Optionen' 'FixVrTable' '1' | Out-Null
$btnVrRef = New-Button $tabCam (T 'VrFixTake') 10 $y 220
$lblVrRef = New-Label $tabCam '' 240 ($y - 4) 215 $false
$lblVrRef.Size = New-Object Drawing.Size(215, 44)
$lblVrRef.ForeColor = [Drawing.Color]::DimGray
$lblVrRef.Font = New-Object Drawing.Font('Segoe UI', 8.5)
# One entry per VPX type used by the variants (reference section VRReference_<type>)
function Get-VrRefInfos {
    $list = @()
    $seen = @{}
    foreach ($v in (Get-SetupVariants).Values) {
        if (-not $v.Exe -or $seen.ContainsKey($v.Kind)) { continue }
        $seen[$v.Kind] = $true
        $primary = $null
        if ($v.Ini -and (Test-Path -LiteralPath $v.Ini -PathType Leaf)) { $primary = $v.Ini }
        $list += @{ Version = $v.Kind; Section = (Get-VrRefSection $v.Kind); Defaults = (Get-VrRefDefaults $v.Kind); Primary = $primary; Neutral = (Test-VrRefNeutral $v.Kind) }
    }
    return ,$list
}
function Update-VrRefLabel {
    $lines = @()
    foreach ($info in (Get-VrRefInfos)) {
        $parts = @()
        foreach ($k in $info.Defaults.Keys) {
            $v = [VpxIni]::Get($info.Section, $k, '', $files.settings).Trim()
            if ($v -eq '' -and $info.Neutral) { $v = $info.Defaults[$k] }   # fixed neutral values (VPX defaults)
            if ($v -ne '') { $parts += ('{0} {1}' -f $k.Split('.')[1], $v) }
        }
        if ($parts.Count -gt 4) { $parts = @($parts[0..3]) + @('...') }
        if ($parts.Count -gt 0) { $lines += ("VPX $($info.Version): " + ($parts -join ', ')) }
    }
    $lblVrRef.Text = if ($lines.Count -gt 0) { $lines -join "`r`n" } else { (T 'VrFixNone') }
}
$btnVrRef.Add_Click({
    # Types with fixed neutral values (10.9) never take values from a session with the real headset
    $infos = @(Get-VrRefInfos | Where-Object { $_.Primary -and -not $_.Neutral })
    if ($infos.Count -eq 0) { $script:lblStatus.Text = (T 'VrFixNoIni'); return }
    if (Get-Process -Name (Get-VpxProcessNames) -ErrorAction SilentlyContinue) { $script:lblStatus.Text = (T 'VrFixStopFirst'); return }
    foreach ($info in $infos) {
        foreach ($k in $info.Defaults.Keys) {
            $sec, $key = $k.Split('.', 2)
            $v = [VpxIni]::Get($sec, $key, '', $info.Primary).Trim()
            if ($v -eq '') { $v = $info.Defaults[$k] }
            [VpxIni]::WritePrivateProfileString($info.Section, $k, $v, $files.settings) | Out-Null
        }
    }
    Update-VrRefLabel
    $script:lblStatus.Text = (T 'VrFixTaken') -f (($infos | ForEach-Object { $_.Primary }) -join ', ')
})
Update-VrRefLabel
$y += 46
Add-Header $tabCam ([ref]$y) (T 'HdrWindow')
New-Label $tabCam (T 'WindowSize') 10 ($y + 4) 200 $false | Out-Null
$cmbScale = New-Object Windows.Forms.ComboBox
$cmbScale.DropDownStyle = 'DropDownList'
$cmbScale.Location = New-Object Drawing.Point(220, $y)
$cmbScale.Size = New-Object Drawing.Size(230, 28)
$scaleValues = @(1.0, 1.5, 2.0)
[void]$cmbScale.Items.Add((T 'SizeNormal'))
[void]$cmbScale.Items.Add((T 'SizeLarge'))
[void]$cmbScale.Items.Add((T 'SizeDouble'))
$curScale = Get-SetupScale
$idx = 0
for ($i = 0; $i -lt $scaleValues.Count; $i++) { if ([Math]::Abs($scaleValues[$i] - $curScale) -lt [Math]::Abs($scaleValues[$idx] - $curScale)) { $idx = $i } }
$cmbScale.SelectedIndex = $idx
$tabCam.Controls.Add($cmbScale)
$y += 36
$lblScaleNote = New-Label $tabCam '' 10 $y 440 $false
$lblScaleNote.Size = New-Object Drawing.Size(440, 44)
$lblScaleNote.ForeColor = [Drawing.Color]::DimGray
$cmbScale.Add_SelectedIndexChanged({
    if ($script:loading) { return }
    $v = $scaleValues[$cmbScale.SelectedIndex]
    if ([Math]::Abs($v - (Get-SetupScale)) -lt 0.001) { return }
    Set-SetupScale $v
    # Rebuild the window at the new size, on the same tab; VPX keeps running
    $script:keepTab = $tabs.SelectedIndex
    $script:rebuildForm = $true
    $form.Close()
})

# ---- Tab: Capture ---------------------------------------------------------------------------
$y = 4
Add-Header $tabCap ([ref]$y) (T 'HdrImage')
New-Label $tabCap (T 'ImgPreset') 10 ($y + 4) 160 $false | Out-Null
$cmbFormat = New-Object Windows.Forms.ComboBox
$cmbFormat.DropDownStyle = 'DropDownList'
$cmbFormat.Location = New-Object Drawing.Point(180, $y)
$cmbFormat.Size = New-Object Drawing.Size(270, 28)
$tabCap.Controls.Add($cmbFormat)
$y += 36
$formats = @(
    @{ Name = '2:3   1280 x 1920'; W = 1280; H = 1920 },
    @{ Name = '2:3   1920 x 2880'; W = 1920; H = 2880 },
    @{ Name = '9:16  1080 x 1920'; W = 1080; H = 1920 },
    @{ Name = '9:16  1440 x 2560'; W = 1440; H = 2560 }
)
foreach ($f in $formats) { [void]$cmbFormat.Items.Add($f.Name) }
[void]$cmbFormat.Items.Add((T 'PresetCustom'))
$numW = Add-NumField $tabCap ([ref]$y) (T 'ImgWidth') 'runtime' 'Image' 'Width' 64 4096 8 0 1280
$numH = Add-NumField $tabCap ([ref]$y) (T 'ImgHeight') 'runtime' 'Image' 'Height' 64 4096 8 0 1920
Add-NumField $tabCap ([ref]$y) (T 'ImgSupersample') 'runtime' 'Image' 'Supersample' 1 4 1 0 2 | Out-Null
Add-CheckField $tabCap ([ref]$y) (T 'ImgSrgb') 'runtime' 'Image' 'ForceSrgbConversion' '0' | Out-Null
function Update-FormatPreset {
    $sel = $formats.Count
    for ($i = 0; $i -lt $formats.Count; $i++) { if ([int]$numW.Value -eq $formats[$i].W -and [int]$numH.Value -eq $formats[$i].H) { $sel = $i } }
    $script:loading = $true; $cmbFormat.SelectedIndex = $sel; $script:loading = $false
}
$cmbFormat.Add_SelectedIndexChanged({
    if ($script:loading) { return }
    $i = $cmbFormat.SelectedIndex
    if ($i -lt $formats.Count) { $numW.Value = $formats[$i].W; $numH.Value = $formats[$i].H }
})
$numW.Add_ValueChanged({ if (-not $script:loading) { Update-FormatPreset } })
$numH.Add_ValueChanged({ if (-not $script:loading) { Update-FormatPreset } })

Add-Header $tabCap ([ref]$y) (T 'HdrTiming')
$seqHint = New-Label $tabCap (T 'HdrTimingHint') 10 ($y - 8) 440 $false
$seqHint.Size = New-Object Drawing.Size(440, 72)
$seqHint.ForeColor = [Drawing.Color]::DimGray
$y += 70
Add-NumField $tabCap ([ref]$y) (T 'CapRecenter') 'runtime' 'Capture' 'RecenterAt' 0 60 0.5 1 3 | Out-Null
Add-NumField $tabCap ([ref]$y) (T 'GameStartAt') 'runtime' 'Game' 'StartAt' 0 120 1 0 12 | Out-Null
Add-TextField $tabCap ([ref]$y) (T 'GameKeys') 'runtime' 'Game' 'KeySequence' '5*4, Enter' $null | Out-Null
$hint = New-Label $tabCap (T 'GameKeysHint') 10 ($y - 6) 440 $false
$hint.Size = New-Object Drawing.Size(440, 76)
$hint.ForeColor = [Drawing.Color]::DimGray
$hint.Font = New-Object Drawing.Font('Segoe UI', 8.5)
$y += 74
Add-NumField $tabCap ([ref]$y) (T 'GameWait') 'runtime' 'Game' 'WaitAfterStart' 0 120 0.5 1 5 | Out-Null
Add-NumField $tabCap ([ref]$y) (T 'CapDelay') 'runtime' 'Capture' 'Delay' 1 300 1 0 20 | Out-Null
Add-NumField $tabCap ([ref]$y) (T 'CapTuneInterval') 'runtime' 'Capture' 'TuneInterval' 0.5 60 0.5 1 2 | Out-Null

# ---- Tab: Video -----------------------------------------------------------------------------
$y = 4
Add-Header $tabVid ([ref]$y) (T 'HdrOutput')
New-Label $tabVid (T 'VidMode') 10 ($y + 4) 200 $false | Out-Null
$cmbMode = New-Object Windows.Forms.ComboBox
$cmbMode.DropDownStyle = 'DropDownList'
$cmbMode.Location = New-Object Drawing.Point(220, $y)
$cmbMode.Size = New-Object Drawing.Size(230, 28)
[void]$cmbMode.Items.Add((T 'VidModePicture'))
[void]$cmbMode.Items.Add((T 'VidModeVideo'))
[void]$cmbMode.Items.Add((T 'VidModeOgv'))
$cmbMode.SelectedIndex = $(if ((Read-Ini 'settings' 'Optionen' 'CaptureMode' 'picture') -ne 'video') { 0 } elseif ((Read-Ini 'settings' 'Optionen' 'VideoFormat' 'mp4') -eq 'ogv') { 2 } else { 1 })
$cmbMode.Add_SelectedIndexChanged({
    if ($script:loading) { return }
    $m = if ($cmbMode.SelectedIndex -ge 1) { 'video' } else { 'picture' }
    Write-Ini 'settings' 'Optionen' 'CaptureMode' $m
    if ($cmbMode.SelectedIndex -ge 1) { Write-Ini 'settings' 'Optionen' 'VideoFormat' $(if ($cmbMode.SelectedIndex -eq 2) { 'ogv' } else { 'mp4' }) }
    $script:lblStatus.Text = (T 'Saved') -f 'CaptureMode', $cmbMode.Text
})
$tabVid.Controls.Add($cmbMode)
$y += 36
$modeHint = New-Label $tabVid (T 'VidModeHint') 10 $y 440 $false
$modeHint.Size = New-Object Drawing.Size(440, 58)
$modeHint.ForeColor = [Drawing.Color]::DimGray
$y += 62
Add-Header $tabVid ([ref]$y) (T 'HdrVideo')
Add-NumField $tabVid ([ref]$y) (T 'VidSeconds') 'runtime' 'Video' 'Seconds' 1 30 0.5 1 5 | Out-Null
Add-NumField $tabVid ([ref]$y) (T 'VidOrbit') 'runtime' 'Video' 'OrbitDegrees' 0 60 1 0 15 | Out-Null
Add-NumField $tabVid ([ref]$y) (T 'VidPivot') 'runtime' 'Video' 'PivotDistance' 0 3 0.05 2 0.9 | Out-Null
Add-NumField $tabVid ([ref]$y) (T 'VidWidth') 'runtime' 'Video' 'Width' 64 4096 8 0 1080 | Out-Null
Add-NumField $tabVid ([ref]$y) (T 'VidHeight') 'runtime' 'Video' 'Height' 64 4096 8 0 1620 | Out-Null
Add-NumField $tabVid ([ref]$y) (T 'VidFps') 'runtime' 'Video' 'Fps' 10 60 1 0 30 | Out-Null
Add-NumField $tabVid ([ref]$y) (T 'VidBitrate') 'runtime' 'Video' 'BitrateMbps' 1 100 1 0 12 | Out-Null
Add-NumField $tabVid ([ref]$y) (T 'VidOgvBitrate') 'runtime' 'Video' 'OgvBitrateMbps' 1 100 1 0 24 | Out-Null
Add-CheckField $tabVid ([ref]$y) (T 'VidStartGame') 'runtime' 'Video' 'StartGame' '0' | Out-Null
Add-TextField $tabVid ([ref]$y) (T 'VidKeys') 'runtime' 'Video' 'KeysAtStart' 'Up(1.5)' $null | Out-Null
$vidHint = New-Label $tabVid (T 'VidHint') 10 ($y - 2) 440 $false
$vidHint.Size = New-Object Drawing.Size(440, 120)
$vidHint.ForeColor = [Drawing.Color]::DimGray

# ---- Tab: Batch -----------------------------------------------------------------------------
$y = 4
Add-Header $tabBat ([ref]$y) (T 'HdrPaths')
Add-TextField $tabBat ([ref]$y) (T 'BatTablesDir') 'settings' 'Pfade' 'TablesDir' '' 'folder' | Out-Null
$tip = New-Object Windows.Forms.ToolTip
$tip.AutoPopDelay = 20000
$chkPicsInTables = Add-CheckField $tabBat ([ref]$y) (T 'BatPicsInTables') 'settings' 'Pfade' 'PicturesInTablesFolder' '0'
Add-TextField $tabBat ([ref]$y) (T 'BatOutDir') 'settings' 'Pfade' 'OutDir' (Join-Path $ScriptDir 'screenshots') 'folder' | Out-Null
Add-Header $tabBat ([ref]$y) (T 'HdrOptions')
function Add-RowText($tab, [ref]$yRef, $label, $section, $key, $def, $tipText) {
    $y = $yRef.Value
    New-Label $tab $label 10 ($y + 4) 200 $false | Out-Null
    $tb = New-Object Windows.Forms.TextBox
    $tb.Location = New-Object Drawing.Point(220, $y)
    $tb.Size = New-Object Drawing.Size(230, 28)
    $tb.Text = Read-Ini 'settings' $section $key $def
    $tb.Tag = @{ Section = $section; Key = $key }
    $tb.Add_TextChanged({
        param($sender, $e)
        if ($script:loading) { return }
        $t = $sender.Tag
        Write-Ini 'settings' $t.Section $t.Key $sender.Text.Trim()
        $script:lblStatus.Text = (T 'Saved') -f $t.Key, $sender.Text.Trim()
    })
    if ($tipText) { $tip.SetToolTip($tb, $tipText) }
    $tab.Controls.Add($tb)
    $controls["$section.$key"] = $tb
    $yRef.Value = $y + 34
    return $tb
}
Add-RowText $tabBat ([ref]$y) (T 'BatFilter') 'Optionen' 'Filter' '*' $null | Out-Null
$filterHint = New-Label $tabBat (T 'BatFilterHint') 10 ($y - 6) 440 $false
$filterHint.Size = New-Object Drawing.Size(440, 74)
$filterHint.ForeColor = [Drawing.Color]::DimGray
$filterHint.Font = New-Object Drawing.Font('Segoe UI', 8.5)
$y += 72
Add-NumField $tabBat ([ref]$y) (T 'BatTimeout') 'settings' 'Optionen' 'Timeout' 30 900 10 0 120 | Out-Null
Add-CheckField $tabBat ([ref]$y) (T 'BatDeleteOrphans') 'settings' 'Optionen' 'DeleteOrphans' '1' | Out-Null
$script:helperDefault = 'B2SBackglassServerEXE, PinUpDisplay, PinUpPlayer'
Add-RowText $tabBat ([ref]$y) (T 'BatCloseAfter') 'Optionen' 'CloseAfterTable' $script:helperDefault (T 'BatCloseAfterTip') | Out-Null
# Start files (<table>.bat beside <table>.vpx): started instead of VPX, never ended by the tool
Add-Header $tabBat ([ref]$y) (T 'HdrStartFiles')
$sfHint = New-Label $tabBat (T 'StartFilesHint') 10 ($y - 2) 440 $false
$sfHint.Size = New-Object Drawing.Size(440, 58)
$sfHint.ForeColor = [Drawing.Color]::DimGray
$sfHint.Font = New-Object Drawing.Font('Segoe UI', 8.5)
$y += 58
Add-NumField $tabBat ([ref]$y) (T 'BatStartGameDelay') 'settings' 'Optionen' 'StartFileGameDelay' 0 300 5 0 60 | Out-Null
Add-NumField $tabBat ([ref]$y) (T 'BatStartVpxWait') 'settings' 'Optionen' 'StartFileVpxWait' 30 900 10 0 180 | Out-Null
Add-NumField $tabBat ([ref]$y) (T 'BatStartEndWait') 'settings' 'Optionen' 'StartFileEndWait' 10 900 10 0 120 | Out-Null
function Update-PicsInTables {
    $on = $chkPicsInTables.Checked
    $controls['Pfade.OutDir'].Enabled = -not $on
    $controls['Pfade.OutDir.Browse'].Enabled = -not $on
    $controls['Optionen.DeleteOrphans'].Enabled = -not $on
}
$chkPicsInTables.Add_CheckedChanged({ Update-PicsInTables; $script:lastPreviewTime = [datetime]::MinValue })
Update-PicsInTables
$chkForce = New-Object Windows.Forms.CheckBox
$chkForce.Text = (T 'BatForce')
$chkForce.Location = New-Object Drawing.Point(10, $y)
$chkForce.Size = New-Object Drawing.Size(440, 26)
$tabBat.Controls.Add($chkForce)
$y += 32
New-Label $tabBat (T 'BatLanguage') 10 ($y + 4) 200 $false | Out-Null
$cmbLang = New-Object Windows.Forms.ComboBox
$cmbLang.DropDownStyle = 'DropDownList'
$cmbLang.Location = New-Object Drawing.Point(220, $y)
$cmbLang.Size = New-Object Drawing.Size(230, 28)
$langCodes = @($languages.Keys | Sort-Object)
foreach ($c in $langCodes) { [void]$cmbLang.Items.Add("$($languages[$c].LanguageName) ($c)") }
$cmbLang.SelectedIndex = [Array]::IndexOf($langCodes, $langCode)
$tabBat.Controls.Add($cmbLang)
$y += 36
$btnBatch = New-Button $tabBat (T 'BatStart') 10 $y 440
$btnBatch.Height = 40
$btnBatch.Font = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)

# ---- Tab: VPX (variants A-D, table list, filter) -------------------------------------------
$y = 4
Add-Header $tabVpx ([ref]$y) (T 'HdrVariants')
$varHint = New-Label $tabVpx (T 'VariantsHint') 10 ($y - 8) 440 $false
$varHint.Size = New-Object Drawing.Size(440, 54)
$varHint.ForeColor = [Drawing.Color]::DimGray
$varHint.Font = New-Object Drawing.Font('Segoe UI', 8.5)
$y += 50
$kindNames = @('10.8 (GL, OpenComposite)', '10.8.1 (BGFX)', (T 'Kind109'))
$script:varUi = @{}
$onVarText = {
    param($sender, $e)
    if ($script:loading) { return }
    $t = $sender.Tag
    Write-Ini 'settings' 'Pfade' $t.Key $sender.Text.Trim()
    $script:lblStatus.Text = (T 'Saved') -f $t.Key, $sender.Text.Trim()
    Update-VariantState $t.Letter
    if ($t.Key -like 'VpxExe*' -or $t.Key -like 'VpxIni*') { Update-VrRefLabel; Update-CsvState }
}
$onVarBrowse = {
    param($sender, $e)
    $t = $sender.Tag
    $dlg = New-Object Windows.Forms.OpenFileDialog
    $dlg.Filter = if ($t.Mode -eq 'ini') { 'VPinballX.ini (*.ini)|*.ini|*.*|*.*' } else { 'VPX (*.exe)|*.exe' }
    $cur = $t.Box.Text.Trim()
    if (-not $cur -and $t.Mode -eq 'ini') { $cur = [string](Get-SetupVariants)[$t.Letter].Ini }
    if ($cur) { try { $d = Split-Path -Parent $cur; if ($d -and (Test-Path -LiteralPath $d)) { $dlg.InitialDirectory = $d } } catch {} }
    if ($dlg.ShowDialog() -eq 'OK') { $t.Box.Text = $dlg.FileName }
}
function New-VarTextBox($l, [string]$base, $x, $yy, $w) {
    $key = Get-VariantKey $base $l
    $tb = New-Object Windows.Forms.TextBox
    $tb.Location = New-Object Drawing.Point($x, $yy)
    $tb.Size = New-Object Drawing.Size($w, 28)
    $tb.Text = Read-Ini 'settings' 'Pfade' $key ''
    $tb.Tag = @{ Key = $key; Letter = $l }
    $tabVpx.Controls.Add($tb)
    return $tb
}
foreach ($l in $VpxVariantLetters) {
    $lblLetter = New-Label $tabVpx $l 10 $y 28 $true
    $lblLetter.Font = New-Object Drawing.Font('Segoe UI', 13, [Drawing.FontStyle]::Bold)
    $lblLetter.Size = New-Object Drawing.Size(28, 30)
    New-Label $tabVpx (T 'VarName') 40 ($y + 4) 84 $false | Out-Null
    $tbName = New-VarTextBox $l 'VpxLabel' 125 $y 120
    $cmbKind = New-Object Windows.Forms.ComboBox
    $cmbKind.DropDownStyle = 'DropDownList'
    $cmbKind.Location = New-Object Drawing.Point(252, $y)
    $cmbKind.Size = New-Object Drawing.Size(198, 28)
    foreach ($kn in $kindNames) { [void]$cmbKind.Items.Add($kn) }
    $kind = ConvertTo-VpxKind (Read-Ini 'settings' 'Pfade' (Get-VariantKey 'VpxVersion' $l) '')
    $cmbKind.SelectedIndex = [Array]::IndexOf($VpxKinds, $kind)
    $cmbKind.Tag = @{ Letter = $l }
    $tabVpx.Controls.Add($cmbKind)
    $tip.SetToolTip($cmbKind, (T 'VarTypeTip'))
    $y += 34
    New-Label $tabVpx (T 'VarProgram') 40 ($y + 4) 84 $false | Out-Null
    $tbExe = New-VarTextBox $l 'VpxExe' 125 $y 285
    $bExe = New-Button $tabVpx (T 'Browse') 414 ($y - 2) 36
    $bExe.Tag = @{ Box = $tbExe; Mode = 'exe'; Letter = $l }
    $bExe.Add_Click($onVarBrowse)
    $y += 34
    New-Label $tabVpx (T 'VarOptions') 40 ($y + 4) 84 $false | Out-Null
    $tbArgs = New-VarTextBox $l 'VpxArguments' 125 $y 325
    if (-not $tbArgs.Text) { $tbArgs.Text = Get-VpxKindDefaultArgs $kind }
    $tip.SetToolTip($tbArgs, (T 'BatVpxArgsTip'))
    $y += 34
    New-Label $tabVpx (T 'VarIni') 40 ($y + 4) 84 $false | Out-Null
    $tbIni = New-VarTextBox $l 'VpxIni' 125 $y 285
    $tip.SetToolTip($tbIni, (T 'VarIniTip'))
    $bIni = New-Button $tabVpx (T 'Browse') 414 ($y - 2) 36
    $bIni.Tag = @{ Box = $tbIni; Mode = 'ini'; Letter = $l }
    $bIni.Add_Click($onVarBrowse)
    $y += 32
    $lblState = New-Label $tabVpx '' 125 $y 325 $false
    $lblState.Size = New-Object Drawing.Size(325, 38)
    $lblState.Font = New-Object Drawing.Font('Segoe UI', 8.5)
    $y += 48
    foreach ($tb in @($tbName, $tbExe, $tbArgs, $tbIni)) { $tb.Add_TextChanged($onVarText) }
    $cmbKind.Add_SelectedIndexChanged({
        param($sender, $e)
        if ($script:loading) { return }
        $lt = $sender.Tag.Letter
        $key = Get-VariantKey 'VpxVersion' $lt
        $old = ConvertTo-VpxKind (Read-Ini 'settings' 'Pfade' $key '')
        $new = $VpxKinds[$sender.SelectedIndex]
        Write-Ini 'settings' 'Pfade' $key $new
        # unchanged default options follow the type
        $ui = $script:varUi[$lt]
        if (-not $ui.Args.Text.Trim() -or $ui.Args.Text.Trim() -eq (Get-VpxKindDefaultArgs $old)) { $ui.Args.Text = Get-VpxKindDefaultArgs $new }
        $script:lblStatus.Text = (T 'Saved') -f $key, $new
        Update-VariantState $lt
        Update-VrRefLabel
    })
    $script:varUi[$l] = @{ Name = $tbName; Kind = $cmbKind; Exe = $tbExe; Args = $tbArgs; Ini = $tbIni; State = $lblState }
}
function Update-VariantState([string]$l) {
    $ui = $script:varUi[$l]
    if (-not $ui) { return }
    $v = (Get-SetupVariants)[$l]
    if ($v.Problem -eq 'no-program') {
        if ($l -eq 'A') { $ui.State.Text = (T 'VarStateNoProgram'); $ui.State.ForeColor = [Drawing.Color]::Firebrick }
        else { $ui.State.Text = (T 'VarStateUnused'); $ui.State.ForeColor = [Drawing.Color]::Gray }
    }
    elseif ($v.Problem -eq 'exe-missing') { $ui.State.Text = (T 'VarStateExeMissing'); $ui.State.ForeColor = [Drawing.Color]::Firebrick }
    elseif ($v.Problem -eq 'ini-missing') { $ui.State.Text = (T 'VarStateIniMissing') -f $v.Ini; $ui.State.ForeColor = [Drawing.Color]::Firebrick }
    else {
        $ui.State.Text = ((T 'VarStateOk') -f $v.Ini) + $(if ($v.IniAuto) { (T 'VarStateAuto') } else { '' })
        $ui.State.ForeColor = [Drawing.Color]::ForestGreen
    }
}
$y += 4
Add-Header $tabVpx ([ref]$y) (T 'HdrTableList')
$tlHint = New-Label $tabVpx (T 'TableListHint') 10 ($y - 8) 440 $false
$tlHint.Size = New-Object Drawing.Size(440, 54)
$tlHint.ForeColor = [Drawing.Color]::DimGray
$tlHint.Font = New-Object Drawing.Font('Segoe UI', 8.5)
$y += 50
$tbCsv = Add-TextField $tabVpx ([ref]$y) (T 'TableList') 'settings' 'Pfade' 'TablesCsv' '' 'csv'
$lblCsv = New-Label $tabVpx '' 10 ($y - 6) 440 $false
$lblCsv.Size = New-Object Drawing.Size(440, 40)
$lblCsv.Font = New-Object Drawing.Font('Segoe UI', 8.5)
$y += 38
function Update-CsvState {
    $p = Read-Ini 'settings' 'Pfade' 'TablesCsv' ''
    $lblCsv.ForeColor = [Drawing.Color]::DimGray
    if (-not $p) { $lblCsv.Text = (T 'TableListNone'); return }
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { $lblCsv.Text = (T 'TableListMissing') -f $p; $lblCsv.ForeColor = [Drawing.Color]::Firebrick; return }
    try {
        $csv = Read-TablesCsv $p
        if (-not $csv.HasVpxColumn) { $lblCsv.Text = (T 'TableListNoVpx') -f $csv.Entries.Count; return }
        $counts = @{}
        $bad = @()
        foreach ($raw in @($csv.Entries | ForEach-Object { $_.Var })) {
            $u = ([string]$raw).Trim().ToUpperInvariant()
            if ($u -eq '') { $u = 'A' }
            if ($VpxVariantLetters -contains $u) { if ($counts.ContainsKey($u)) { $counts[$u] = $counts[$u] + 1 } else { $counts[$u] = 1 } }
            else { $bad += [string]$raw }
        }
        $vars = Get-SetupVariants
        $parts = @()
        foreach ($l in $VpxVariantLetters) {
            if (-not $counts.ContainsKey($l)) { continue }
            $txt = '{0} {1}' -f $l, $counts[$l]
            if ($vars[$l].Problem) { $txt += ' (' + $(if ($vars[$l].Problem -eq 'no-program') { (T 'VarStateNoProgram') } elseif ($vars[$l].Problem -eq 'exe-missing') { (T 'VarStateExeMissing') } else { (T 'VarStateIniMissing') -f $vars[$l].Ini }) + ')'; $lblCsv.ForeColor = [Drawing.Color]::Firebrick }
            $parts += $txt
        }
        if ($bad.Count -gt 0) { $parts += ((T 'TableListInvalid') -f (($bad | Select-Object -Unique) -join ', ')); $lblCsv.ForeColor = [Drawing.Color]::Firebrick }
        if ($csv.Invalid.Count -gt 0) { $parts += ((T 'TableListBadNames') -f $csv.Invalid.Count); $lblCsv.ForeColor = [Drawing.Color]::Firebrick }
        $lblCsv.Text = (T 'TableListInfo') -f $csv.Entries.Count, ($parts -join ', ')
    } catch {
        $lblCsv.Text = (T 'TableListError') -f $_.Exception.Message
        $lblCsv.ForeColor = [Drawing.Color]::Firebrick
    }
}
$tbCsv.Add_TextChanged({ if (-not $script:loading) { Update-CsvState } })
New-Label $tabVpx (T 'VariantFilter') 10 ($y + 4) 200 $false | Out-Null
$cmbVarFilter = New-Object Windows.Forms.ComboBox
$cmbVarFilter.DropDownStyle = 'DropDownList'
$cmbVarFilter.Location = New-Object Drawing.Point(220, $y)
$cmbVarFilter.Size = New-Object Drawing.Size(230, 28)
[void]$cmbVarFilter.Items.Add((T 'VariantFilterAll'))
foreach ($l in $VpxVariantLetters) { [void]$cmbVarFilter.Items.Add($l) }
$curFilter = (Read-Ini 'settings' 'Optionen' 'VariantFilter' '').Trim().ToUpperInvariant()
$cmbVarFilter.SelectedIndex = [Math]::Max(0, [Array]::IndexOf($VpxVariantLetters, $curFilter) + 1)
$cmbVarFilter.Add_SelectedIndexChanged({
    if ($script:loading) { return }
    $val = if ($cmbVarFilter.SelectedIndex -le 0) { '' } else { $VpxVariantLetters[$cmbVarFilter.SelectedIndex - 1] }
    Write-Ini 'settings' 'Optionen' 'VariantFilter' $val
    $script:lblStatus.Text = (T 'Saved') -f 'VariantFilter', $cmbVarFilter.Text
})
$tabVpx.Controls.Add($cmbVarFilter)
$y += 36
$vfHint = New-Label $tabVpx (T 'VariantFilterHint') 10 ($y - 4) 440 $false
$vfHint.Size = New-Object Drawing.Size(440, 40)
$vfHint.ForeColor = [Drawing.Color]::DimGray
$vfHint.Font = New-Object Drawing.Font('Segoe UI', 8.5)
foreach ($l in $VpxVariantLetters) { Update-VariantState $l }
Update-CsvState

# ---- Tab: Getting started -------------------------------------------------------------------
$intro = New-Object Windows.Forms.Label
$intro.Text = (T 'Intro')
$intro.Location = New-Object Drawing.Point(10, 10)
$intro.Size = New-Object Drawing.Size(440, 100)
$tabStart.Controls.Add($intro)
$lblVersion = New-Label $tabStart "Version $AppVersion" 330 650 120 $false
$lblVersion.ForeColor = [Drawing.Color]::Gray
$lblVersion.TextAlign = 'MiddleRight'
$y = 116
$steps = @()
$stepDefs = @(
    @{ Title = 'Step1Title'; Text = 'Step1Text'; Button = 'BtnSetPaths' },
    @{ Title = 'Step2Title'; Text = 'Step2Text'; Button = 'BtnSelfTest' },
    @{ Title = 'Step3Title'; Text = 'Step3Text'; Button = 'BtnSetPaths' },
    @{ Title = 'Step4Title'; Text = 'Step4Text'; Button = 'OpenTable' },
    @{ Title = 'Step5Title'; Text = 'Step5Text'; Button = 'BatStart' }
)
foreach ($d in $stepDefs) {
    $icon = New-Label $tabStart '' 10 $y 28 $true
    $icon.Font = New-Object Drawing.Font('Segoe UI Symbol', 13, [Drawing.FontStyle]::Bold)
    $icon.Size = New-Object Drawing.Size(28, 28)
    New-Label $tabStart (T $d.Title) 40 ($y + 2) 410 $true | Out-Null
    $txt = New-Label $tabStart (T $d.Text) 40 ($y + 26) 410 $false
    $txt.Size = New-Object Drawing.Size(410, 44)
    $txt.ForeColor = [Drawing.Color]::DimGray
    $btn = New-Button $tabStart (T $d.Button) 40 ($y + 70) 220
    $steps += @{ Icon = $icon; Button = $btn; TextLabel = $txt; Text = (T $d.Text) }
    $y += 106
}

function Set-StepState($index, [bool]$done) {
    $icon = $steps[$index].Icon
    if ($done) { $icon.Text = [string][char]0x2714; $icon.ForeColor = [Drawing.Color]::ForestGreen }
    else { $icon.Text = [string][char]0x25CB; $icon.ForeColor = [Drawing.Color]::Gray }
}
function Update-Steps {
    Set-StepState 0 ((Get-SetupVariants)['A'].Problem -eq '')
    Set-StepState 1 ((Read-Ini 'settings' 'Optionen' 'SelfTestOk' '0') -eq '1')
    $td = Read-Ini 'settings' 'Pfade' 'TablesDir' ''
    $od = Read-Ini 'settings' 'Pfade' 'OutDir' ''
    $problem = $null
    if (-not $td -or -not (Test-Path -LiteralPath $td -PathType Container)) { $problem = (T 'Step3MissingTables') -f $td }
    elseif (-not (Get-ChildItem -LiteralPath $td -Recurse -File -Filter '*.vpx' -ErrorAction SilentlyContinue | Select-Object -First 1)) { $problem = (T 'Step3NoTables') -f $td }
    elseif (-not $od -and (Read-Ini 'settings' 'Pfade' 'PicturesInTablesFolder' '0') -ne '1') { $problem = (T 'Step3MissingOut') }
    $lbl = $steps[2].TextLabel
    if ($problem) { $lbl.Text = $problem; $lbl.ForeColor = [Drawing.Color]::Firebrick }
    else { $lbl.Text = $steps[2].Text; $lbl.ForeColor = [Drawing.Color]::DimGray }
    Set-StepState 2 (-not $problem)
    Set-StepState 3 ((Read-Ini 'settings' 'Optionen' 'CameraChecked' '0') -eq '1')
    Set-StepState 4 $false
}

Update-FormatPreset
$script:loading = $false

# ---------------------------------------------------------------------------------------------
# Logic
# ---------------------------------------------------------------------------------------------
$script:lastPreviewTime = [datetime]::MinValue

function Get-OutDir { $d = Read-Ini 'settings' 'Pfade' 'OutDir' ''; if (-not $d) { $d = Join-Path $ScriptDir 'screenshots' }; return $d }
function Get-PictureDir([string]$tablePath) {
    if ((Read-Ini 'settings' 'Pfade' 'PicturesInTablesFolder' '0') -eq '1') { return [IO.Path]::GetDirectoryName($tablePath) }
    return (Get-OutDir)
}

function Stop-Vpx {
    Get-Process -Name (Get-VpxProcessNames) -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    # helper programs the table may have started (B2S server, PinUP Player/Display)
    foreach ($h in ((Read-Ini 'settings' 'Optionen' 'CloseAfterTable' $script:helperDefault) -split '[,;]')) {
        $hn = $h.Trim() -replace '\.exe$', ''
        if (-not $hn) { continue }
        if ($hn -like 'PinUp*' -and (Get-Process -Name 'PinUpMenu' -ErrorAction SilentlyContinue)) { continue }  # PinUP Popper frontend running
        if ($hn -notmatch '[\*\?]') { $hn += '*' }  # prefix: PinUpDisplay also covers PinUpDisplayX
        Get-Process -Name $hn -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    if ($script:tuneProc -and -not $script:tuneProc.HasExited) { $script:tuneProc.WaitForExit(10000) | Out-Null }
    $script:tuneProc = $null
}

function Start-Tune([string]$path) {
    if (-not $path -or -not $path.ToLower().EndsWith('.vpx')) { $lblStatus.Text = (T 'NeedVpx'); return }
    # Never started with another VPX program than the one of its variant
    $vi = Get-TableVariantInfo $path
    if ($vi.Why) { $lblStatus.Text = (T 'TableNotStarted') -f $vi.Why; return }
    $lblStatus.Text = (T 'StartingVpx')
    $form.Refresh()
    Stop-Vpx
    $script:currentTable = $path
    $lblTable.Text = [IO.Path]::GetFileName($path) + '   [VPX ' + (Get-VariantName $vi.Variant) + ']'
    $script:lastPreviewTime = [datetime]::MinValue
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$captureScript`" -Table `"$path`" -Tune"
    $script:tuneProc = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -WindowStyle Minimized -PassThru
    $lblStatus.Text = (T 'VpxRunning')
}

$btnOpen.Add_Click({
    $dlg = New-Object Windows.Forms.OpenFileDialog
    $dlg.Filter = 'VPX (*.vpx)|*.vpx'
    $tablesDir = Read-Ini 'settings' 'Pfade' 'TablesDir' ''
    if ($tablesDir -and (Test-Path -LiteralPath $tablesDir)) { $dlg.InitialDirectory = $tablesDir }
    if ($dlg.ShowDialog() -eq 'OK') { Start-Tune $dlg.FileName }
})
$btnStop.Add_Click({ Stop-Vpx; $lblStatus.Text = (T 'VpxStopped') })
$presetStandard = T 'PresetStandard'
function Get-PresetNames {
    $names = @()
    if (Test-Path -LiteralPath $presetFile) {
        foreach ($line in [IO.File]::ReadAllLines($presetFile)) {
            if ($line -match '^\s*\[(.+)\]\s*$') { $names += $Matches[1] }
        }
    }
    return ,@($names | Sort-Object)
}
function Update-PresetList([string]$select) {
    $cmbPreset.Items.Clear()
    [void]$cmbPreset.Items.Add($presetStandard)
    foreach ($n in (Get-PresetNames)) { [void]$cmbPreset.Items.Add($n) }
    $cmbPreset.Text = $select
}
function Get-PresetName {
    # Names become ini section names: no brackets, no leading/trailing blanks
    return ($cmbPreset.Text -replace '[\[\]]', '').Trim()
}
$btnPresetLoad.Add_Click({
    $name = Get-PresetName
    if (-not $name) { $lblStatus.Text = (T 'PresetNoName'); return }
    if ($name -eq $presetStandard) {
        foreach ($f in $camFields) { $controls["Camera.$($f.K)"].Value = [decimal]$f.Def }
        $lblStatus.Text = (T 'DefaultsSet')
        return
    }
    if ((Get-PresetNames) -notcontains $name) { $lblStatus.Text = (T 'PresetNotFound') -f $name; return }
    foreach ($f in $camFields) {
        $raw = [VpxIni]::Get($name, $f.K, '', $presetFile).Trim() -replace ',', '.'
        $v = 0.0
        if ([double]::TryParse($raw, [Globalization.NumberStyles]::Float, $inv, [ref]$v)) {
            $controls["Camera.$($f.K)"].Value = [decimal][Math]::Min([Math]::Max($v, $f.Min), $f.Max)   # saved immediately (ValueChanged)
        }
    }
    $lblStatus.Text = (T 'PresetLoaded') -f $name
})
$btnPresetSave.Add_Click({
    $name = Get-PresetName
    if (-not $name) { $lblStatus.Text = (T 'PresetNoName'); return }
    if ($name -eq $presetStandard) { $lblStatus.Text = (T 'PresetReadOnly'); return }
    if ((Get-PresetNames) -contains $name) {
        if ([Windows.Forms.MessageBox]::Show(((T 'PresetOverwrite') -f $name), (T 'WindowTitle'), 'YesNo') -ne 'Yes') { return }
    }
    foreach ($f in $camFields) {
        $text = ([double]$controls["Camera.$($f.K)"].Value).ToString('0.###', $inv)
        [VpxIni]::WritePrivateProfileString($name, $f.K, $text, $presetFile) | Out-Null
    }
    Update-PresetList $name
    $lblStatus.Text = (T 'PresetSaved') -f $name
})
$btnPresetDel.Add_Click({
    $name = Get-PresetName
    if (-not $name -or $name -eq $presetStandard -or (Get-PresetNames) -notcontains $name) { $lblStatus.Text = (T 'PresetNotFound') -f $name; return }
    if ([Windows.Forms.MessageBox]::Show(((T 'PresetDeleteAsk') -f $name), (T 'WindowTitle'), 'YesNo') -ne 'Yes') { return }
    [VpxIni]::WritePrivateProfileString($name, $null, $null, $presetFile) | Out-Null
    Update-PresetList ''
    $lblStatus.Text = (T 'PresetDeleted') -f $name
})
Update-PresetList ''
function Start-Batch {
    $msg = T 'BatStartConfirm'
    $vf = (Read-Ini 'settings' 'Optionen' 'VariantFilter' '').Trim()
    if ($vf) { $msg = ((T 'BatVariantNote') -f $vf) + "`r`n`r`n" + $msg }
    if ([Windows.Forms.MessageBox]::Show($msg, (T 'WindowTitle'), 'OKCancel') -ne 'OK') { return }
    Stop-Vpx
    $extra = if ($chkForce.Checked) { ' -Force' } else { '' }
    Start-Process -FilePath 'powershell.exe' -ArgumentList "-NoProfile -ExecutionPolicy Bypass -NoExit -File `"$captureScript`"$extra"
}
$btnBatch.Add_Click({ Start-Batch })

$steps[0].Button.Add_Click({ $tabs.SelectedTab = $tabVpx })
$steps[2].Button.Add_Click({ $tabs.SelectedTab = $tabBat })
$steps[3].Button.Add_Click({ $btnOpen.PerformClick() })
$steps[4].Button.Add_Click({ Start-Batch })
$steps[1].Button.Add_Click({
    $exe = Join-Path $ScriptDir 'runtime\SelfTest.exe'
    $lblStatus.Text = (T 'SelfTestRunning')
    $form.Refresh()
    $code = -1
    try {
        $p = Start-Process -FilePath $exe -ArgumentList '/nopause' -WindowStyle Hidden -PassThru
        if (-not $p.WaitForExit(30000)) { try { $p.Kill() } catch {} } else { $code = $p.ExitCode }
    } catch {}
    if ($code -eq 0) {
        Write-Ini 'settings' 'Optionen' 'SelfTestOk' '1'
        $lblStatus.Text = (T 'SelfTestOk')
        $png = Join-Path $ScriptDir 'runtime\selftest.png'
        if (Test-Path -LiteralPath $png) {
            try { $old = $preview.Image; $preview.Image = [Drawing.Image]::FromStream((New-Object IO.MemoryStream(, [IO.File]::ReadAllBytes($png)))); if ($old) { $old.Dispose() } } catch {}
        }
    } else {
        Write-Ini 'settings' 'Optionen' 'SelfTestOk' '0'
        $lblStatus.Text = (T 'SelfTestFail') -f $code
    }
    Update-Steps
})
$cmbLang.Add_SelectedIndexChanged({
    if ($script:loading) { return }
    $code = $langCodes[$cmbLang.SelectedIndex]
    if ($code -eq $langCode) { return }
    Write-Ini 'settings' 'Optionen' 'Language' $code
    if ([Windows.Forms.MessageBox]::Show((T 'LanguageRestart'), (T 'WindowTitle'), 'YesNo') -eq 'Yes') {
        $argList = "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
        if ($script:currentTable) { $argList += " -Table `"$($script:currentTable)`"" }
        $script:restarting = $true
        $form.Close()
        Start-Process -FilePath 'powershell.exe' -ArgumentList $argList
    }
})

$onDragEnter = {
    param($sender, $e)
    if ($e.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)) { $e.Effect = 'Copy' }
}
$onDragDrop = {
    param($sender, $e)
    $dropped = $e.Data.GetData([Windows.Forms.DataFormats]::FileDrop)
    if ($dropped -and $dropped.Count -gt 0) { Start-Tune $dropped[0] }
}
foreach ($c in @($form, $left, $preview, $tabs, $tabStart, $tabCam, $tabCap, $tabVid, $tabVpx, $tabBat)) {
    $c.AllowDrop = $true
    $c.Add_DragEnter($onDragEnter)
    $c.Add_DragDrop($onDragDrop)
}

# Preview refresh
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 1000
$timer.Add_Tick({
    if (-not $script:currentTable) { return }
    $png = Join-Path (Get-PictureDir $script:currentTable) ([IO.Path]::GetFileNameWithoutExtension($script:currentTable) + '.png')
    if (Test-Path -LiteralPath $png) {
        try {
            $t = (Get-Item -LiteralPath $png).LastWriteTime
            if ($t -gt $script:lastPreviewTime) {
                $bytes = [IO.File]::ReadAllBytes($png)
                $ms = New-Object IO.MemoryStream(, $bytes)
                $img = [Drawing.Image]::FromStream($ms)
                $old = $preview.Image
                $preview.Image = $img
                if ($old) { $old.Dispose() }
                $script:lastPreviewTime = $t
                if ((Read-Ini 'settings' 'Optionen' 'CameraChecked' '0') -ne '1') { Write-Ini 'settings' 'Optionen' 'CameraChecked' '1' }
                $form.Text = $script:baseTitle + '   (' + ((T 'PreviewTitle') -f $t, $img.Width, $img.Height) + ')'
            }
        } catch {}
    }
    if ($script:tuneProc -and $script:tuneProc.HasExited) { $lblStatus.Text = (T 'VpxExited'); $script:tuneProc = $null }
})
$tabs.Add_SelectedIndexChanged({ if ($tabs.SelectedTab -eq $tabStart) { Update-Steps } })
Update-Steps
$timer.Start()

$form.Add_FormClosing({
    $timer.Stop()
    if (-not $script:rebuildForm) { Stop-Vpx }   # a size change rebuilds the window, VPX keeps running
})
if ($script:firstBuild) {
    $form.Add_Shown({ if ($Table) { Start-Tune $Table } })
    # Elevated processes ignore XR_RUNTIME_JSON: VPX would not find the virtual headset
    $isAdmin = $false
    try { $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch {}
    if ($isAdmin) { $form.Add_Shown({ [Windows.Forms.MessageBox]::Show((T 'AdminWarning'), 'VPX VR Screenshot') | Out-Null }) }
}
else {
    # Rebuilt window: same table and tab as before
    if ($script:currentTable) { $lblTable.Text = [IO.Path]::GetFileName($script:currentTable) }
    if ($script:tuneProc) { $lblStatus.Text = (T 'VpxRunning') }
}
if ($script:keepTab -ge 0 -and $script:keepTab -lt $tabs.TabCount) { $tabs.SelectedIndex = $script:keepTab }

# Scale once, right before showing (layout above is for 100%)
$usedScale = Apply-WindowScale
if ($usedScale -lt (Get-SetupScale) - 0.01) { $lblScaleNote.Text = (T 'SizeLimited') -f [int][Math]::Round($usedScale * 100) }
$script:firstBuild = $false
[void]$form.ShowDialog()
$timer.Dispose()
if ($preview.Image) { $preview.Image.Dispose() }
$form.Dispose()
} while ($script:rebuildForm)
