# OOBE-Adobe - installs Adobe Lightroom or the Creative Cloud app, only as much as you need
# ------------------------------------------------------------------------------
# From the OOBE command prompt (Shift+F10) or any Windows: type "powershell", press Enter, then
#
#   irm gjhayes.github.io/oobe-o365/adobe|iex
#
# (Microsoft Defender blocks the one-line form powershell "irm ...|iex" typed in cmd.)
#
# Adobe apps come from the Adobe account, so nothing can install them before someone signs
# in with that Adobe ID. This picks the lightest way to get the apps you actually use:
#
#   * Lightroom only: Lightroom from the Microsoft Store, without the Creative Cloud app
#     (works with any Adobe plan that includes Lightroom). Store apps install per Windows
#     user, so from Windows setup (OOBE) it is queued and installs at the first sign-in.
#   * Anything else (Lightroom Classic, Photoshop, ...): installs only the Creative Cloud
#     app. Sign in to it with the Adobe ID and install just the apps you use.
#
# Parameters work as with o365.ps1:
#   & ([scriptblock]::Create((irm gjhayes.github.io/oobe-o365/adobe))) -App Lightroom -Unattended
#
# This file is intentionally pure ASCII (see o365.ps1).

param(
    # Adobe apps you use: Lightroom, LightroomClassic, Photoshop, Other
    [string[]]$App,
    # Auto (lightest way for those apps) or CreativeCloud (always use the Creative Cloud app)
    [string]$Method,
    # No menus: install straight away with the parameters
    [switch]$Unattended,
    # Use plain ASCII for bars and lines
    [switch]$Ascii,
    # Working folder for the installer, the first-sign-in script and logs
    [string]$WorkDir = (Join-Path $env:ProgramData 'OOBE-Adobe')
)

# "irm | iex" is not blocked by the default Restricted policy, but anything that
# loads later (script modules, format files) would be. Relax it for this process only.
try { Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process -Force -ErrorAction Stop } catch { }

# ============================================================================
#  Constants and catalogs
# ============================================================================

$script:AA = @{
    Version    = '1.0.2'
    # Adobe's own download link for the Creative Cloud desktop app installer (ACCC_Set-Up.exe).
    CcUrl      = 'https://prod-rel-ffc-ccm.oobesaas.adobe.com/adobe-ffc-external/core/v1/wam/download?sapCode=KCCC&wamFeature=nuj-live'
    CcArgs     = '--mode=stub'
    # Adobe Lightroom in the Microsoft Store.
    LrStoreId  = '9PNLG4ZG0XGJ'
    LrPackage  = 'AdobeSystemsIncorporated.AdobeLightroom'
    StoreProbe = 'https://storeedgefd.dsx.mp.microsoft.com/v9.0/packageManifests/9PNLG4ZG0XGJ'
    TaskName   = 'OOBE-Adobe Lightroom'
    PlansUrl   = 'account.adobe.com/plans'
    # Turns off the ads and pop-ups in Windows and Adobe's apps once they are installed (quiet.ps1).
    QuietCmd   = 'irm gjhayes.github.io/oobe-o365/quiet|iex'
}

$script:AppDefs = @(
    @{ Key = 'Lightroom';        Name = 'Lightroom';                 Hint = 'blue "Lr" icon, photos sync to the Adobe cloud, same app as on phones' }
    @{ Key = 'LightroomClassic'; Name = 'Lightroom Classic';         Hint = '"Lrc" icon, catalog and photos kept on this PC' }
    @{ Key = 'Photoshop';        Name = 'Photoshop';                 Hint = '"Ps" icon' }
    @{ Key = 'Other';            Name = 'Other Creative Cloud apps'; Hint = 'Illustrator, Premiere Pro, Acrobat Pro, InDesign...' }
)

# ============================================================================
#  Console UI primitives
#  A "frame" is redrawn in place from a fixed top row, so screens update
#  without flicker. Every line is padded to the window width.
# ============================================================================

function Initialize-Console {
    $script:UiPlain = $false
    try {
        $null = [Console]::WindowWidth
        if ([Console]::IsOutputRedirected -or [Console]::IsInputRedirected) { $script:UiPlain = $true }
    } catch { $script:UiPlain = $true }

    $bg = [ConsoleColor]::Black
    try {
        $raw = $Host.UI.RawUI.BackgroundColor
        if ([int]$raw -ge 0 -and [int]$raw -le 15) { $bg = $raw }
    } catch { }
    $script:Bg = [ConsoleColor]$bg

    if ($script:Opt.Ascii) {
        $script:G = @{ H = '-'; Full = '#'; Empty = '.'; Dot = '|' }
    } else {
        $script:G = @{ H = [string][char]0x2500; Full = [string][char]0x2588; Empty = [string][char]0x2591; Dot = [string][char]0x00B7 }
    }

    $script:FrameId = $null
    $script:FrameTop = 0
    $script:LastRows = 0
    $script:Col = 0
    $script:Rows = 0
    $script:FW = 99
    $script:FH = 30
    try {
        $script:OldTitle = $Host.UI.RawUI.WindowTitle
        $Host.UI.RawUI.WindowTitle = 'OOBE-Adobe - Lightroom / Creative Cloud installer'
    } catch { }
}

function Get-ConsoleWidth {
    try { $w = $Host.UI.RawUI.WindowSize.Width; if ($w -lt 40) { $w = 40 }; return $w } catch { return 100 }
}

function Get-ConsoleHeight {
    try { $h = $Host.UI.RawUI.WindowSize.Height; if ($h -lt 15) { $h = 15 }; return $h } catch { return 30 }
}

function Start-Frame([string]$Id) {
    $script:FW = (Get-ConsoleWidth) - 1
    $script:FH = Get-ConsoleHeight
    if ($script:FrameId -ne $Id) {
        Clear-Host
        $script:FrameId = $Id
        $script:LastRows = 0
        try { $script:FrameTop = [Console]::CursorTop } catch { $script:FrameTop = 0 }
    }
    try {
        [Console]::CursorVisible = $false
        [Console]::SetCursorPosition(0, $script:FrameTop)
    } catch { }
    $script:Col = 0
    $script:Rows = 0
}

# Write a coloured segment on the current line (clipped to the window width).
function Seg([string]$Text, [ConsoleColor]$Fg = [ConsoleColor]::Gray, $Bg = $null) {
    if ([string]::IsNullOrEmpty($Text)) { return }
    $room = $script:FW - $script:Col
    if ($room -le 0) { return }
    if ($Text.Length -gt $room) { $Text = $Text.Substring(0, $room) }
    if ($null -eq $Bg) { $Bg = $script:Bg }
    Write-Host $Text -NoNewline -ForegroundColor $Fg -BackgroundColor $Bg
    $script:Col += $Text.Length
}

# End the current line (pads it so leftovers from the previous frame disappear).
function Eol {
    $pad = $script:FW - $script:Col
    if ($pad -gt 0) { Write-Host (' ' * $pad) -NoNewline -BackgroundColor $script:Bg }
    Write-Host ''
    $script:Col = 0
    $script:Rows++
}

# Blank any rows the previous frame used that this frame did not.
function Complete-Frame {
    $drawn = $script:Rows
    $extra = $script:LastRows - $drawn
    for ($j = 0; $j -lt $extra; $j++) { Write-Host (' ' * $script:FW) -BackgroundColor $script:Bg }
    $script:LastRows = $drawn
    try { [Console]::SetCursorPosition(0, $script:FrameTop + $drawn) } catch { }
}

function Reset-Frame { $script:FrameId = $null }

function Show-Banner {
    Seg '  OOBE-Adobe' Cyan
    Seg '   Adobe Lightroom / Creative Cloud installer' White
    $v = 'v' + $script:AA.Version + '  '
    $gap = $script:FW - $script:Col - $v.Length
    if ($gap -gt 0) { Seg (' ' * $gap) }
    Seg $v DarkGray
    Eol
    $len = $script:FW - 4
    if ($len -lt 10) { $len = 10 }
    Seg ('  ' + ($script:G.H * $len)) DarkCyan
    Eol
}

function Split-Text([string]$Text, [int]$Width) {
    $out = New-Object System.Collections.Generic.List[string]
    if ($Width -lt 10) { $Width = 10 }
    foreach ($para in ($Text -split "`n")) {
        $line = ''
        foreach ($word in ($para -split ' ')) {
            if ($line.Length -eq 0) { $line = $word }
            elseif (($line.Length + 1 + $word.Length) -le $Width) { $line = $line + ' ' + $word }
            else { $out.Add($line); $line = $word }
        }
        $out.Add($line)
    }
    return , $out.ToArray()
}

# Write wrapped text, indented by two spaces.
function Write-Wrapped([string]$Text, [ConsoleColor]$Fg = [ConsoleColor]::Gray) {
    foreach ($l in (Split-Text $Text ($script:FW - 4))) { Seg ('  ' + $l) $Fg; Eol }
}

function Read-KeyNoWait {
    try { if ([Console]::KeyAvailable) { return [Console]::ReadKey($true) } } catch { }
    return $null
}

function Get-NextIndex($Items, [int]$From, [int]$Dir) {
    $n = $Items.Count
    $i = $From
    for ($s = 0; $s -lt $n; $s++) {
        $i = ($i + $Dir + $n) % $n
        $it = $Items[$i]
        if (-not $it.Sep -and -not $it.Disabled) { return $i }
    }
    return $From
}

# Generic arrow-key list.
#   Items: hashtables with Label, and optionally Value, Hint, Color, Hot (hotkey letter),
#          Checked (shows a checkbox), Disabled, Sep (separator row).
#   -Multi: Space toggles Checked, Enter confirms.
#   Returns @{ Action = 'select'|'ok'|'cancel'|'key'; Index; Item; Items; Key }
function Show-Menu {
    param(
        [string]$Id,
        [string]$Title,
        [scriptblock]$Intro,
        [object[]]$Items,
        [int]$Index = 0,
        [switch]$Multi,
        [string]$Footer,
        [string[]]$HotKeys = @()
    )
    $n = $Items.Count
    if ($Index -lt 0 -or $Index -ge $n) { $Index = 0 }
    $cur = $Items[$Index]
    if ($cur.Sep -or $cur.Disabled) { $Index = Get-NextIndex $Items $Index 1 }
    if (-not $Footer) {
        if ($Multi) { $Footer = 'Up/Down move   Space tick/untick   A all   N none   Enter done   Esc back' }
        else { $Footer = 'Up/Down move   Enter select   Esc back' }
    }
    $labelW = 0
    foreach ($it in $Items) { if ($null -ne $it.Value -and $it.Label.Length -gt $labelW) { $labelW = $it.Label.Length } }
    $labelW += 2
    $top = 0

    while ($true) {
        Start-Frame $Id
        Show-Banner
        if ($Title) { Seg ('  ' + $Title) White; Eol }
        if ($Intro) { $null = & $Intro }
        Eol

        $avail = $script:FH - $script:Rows - 3
        if ($avail -lt 3) { $avail = 3 }
        if ($Index -lt $top) { $top = $Index }
        if ($Index -ge ($top + $avail)) { $top = $Index - $avail + 1 }
        if ($top -lt 0) { $top = 0 }
        $last = [Math]::Min($n, $top + $avail)

        for ($i = $top; $i -lt $last; $i++) {
            $it = $Items[$i]
            if ($it.Sep) {
                if ($it.Label) { Seg ('    ' + $it.Label) DarkGray } else { Seg ('    ' + ($script:G.H * 24)) DarkGray }
                Eol
                continue
            }
            $sel = ($i -eq $Index)
            $rowBg = $script:Bg
            if ($sel) { $rowBg = [ConsoleColor]::DarkCyan }
            if ($sel) { Seg '  > ' Cyan } else { Seg '    ' }

            $fg = [ConsoleColor]::Gray
            if ($it.Color) { $fg = [ConsoleColor]$it.Color }
            if ($it.Disabled) { $fg = [ConsoleColor]::DarkGray }
            elseif ($sel) { $fg = [ConsoleColor]::White }

            if ($it.ContainsKey('Checked')) {
                if ($it.Checked) { Seg '[x]' Green $rowBg } else { Seg '[ ]' DarkGray $rowBg }
            }
            $label = ' ' + $it.Label
            if ($null -ne $it.Value) { $label = ' ' + $it.Label.PadRight($labelW) }
            Seg $label $fg $rowBg
            if ($null -ne $it.Value) {
                $vfg = [ConsoleColor]::Cyan
                if ($it.Disabled) { $vfg = [ConsoleColor]::DarkGray } elseif ($sel) { $vfg = [ConsoleColor]::White }
                Seg ([string]$it.Value) $vfg $rowBg
            }
            Seg ' ' Gray $rowBg
            if ($it.Hot) { Seg ('[' + $it.Hot + ']') DarkGray }
            if ($it.Hint) { Seg ('  ' + $it.Hint) DarkGray }
            Eol
        }
        $more = ''
        if ($top -gt 0 -or $last -lt $n) { $more = '   (' + ($top + 1) + '-' + $last + ' of ' + $n + ')' }
        Eol
        Seg ('  ' + $Footer) DarkGray
        Seg $more DarkGray
        Eol
        Complete-Frame

        $k = [Console]::ReadKey($true)
        $ch = ([string]$k.KeyChar).ToUpperInvariant()
        $page = [Math]::Max(1, $avail - 1)

        if ($k.Key -eq 'UpArrow') { $Index = Get-NextIndex $Items $Index -1 }
        elseif ($k.Key -eq 'DownArrow' -or $k.Key -eq 'Tab') { $Index = Get-NextIndex $Items $Index 1 }
        elseif ($k.Key -eq 'PageUp') { for ($p = 0; $p -lt $page; $p++) { $nx = Get-NextIndex $Items $Index -1; if ($nx -gt $Index) { break }; $Index = $nx } }
        elseif ($k.Key -eq 'PageDown') { for ($p = 0; $p -lt $page; $p++) { $nx = Get-NextIndex $Items $Index 1; if ($nx -lt $Index) { break }; $Index = $nx } }
        elseif ($k.Key -eq 'Home') { $Index = Get-NextIndex $Items ($n - 1) 1 }
        elseif ($k.Key -eq 'End') { $Index = Get-NextIndex $Items 0 -1 }
        elseif ($k.Key -eq 'Escape') { return @{ Action = 'cancel'; Index = $Index; Items = $Items } }
        elseif ($k.Key -eq 'Enter') {
            if ($Multi) { return @{ Action = 'ok'; Index = $Index; Items = $Items } }
            return @{ Action = 'select'; Index = $Index; Item = $Items[$Index]; Items = $Items }
        }
        elseif ($k.Key -eq 'Spacebar') {
            if ($Multi) { $Items[$Index].Checked = -not $Items[$Index].Checked }
            else { return @{ Action = 'select'; Index = $Index; Item = $Items[$Index]; Items = $Items } }
        }
        elseif ($Multi -and $ch -eq 'A') { foreach ($it in $Items) { if ($it.ContainsKey('Checked') -and -not $it.Disabled) { $it.Checked = $true } } }
        elseif ($Multi -and $ch -eq 'N') { foreach ($it in $Items) { if ($it.ContainsKey('Checked') -and -not $it.Disabled) { $it.Checked = $false } } }
        elseif ($ch -and $ch.Trim()) {
            for ($i = 0; $i -lt $n; $i++) {
                $it = $Items[$i]
                if ($it.Hot -and $it.Hot -eq $ch -and -not $it.Disabled) {
                    return @{ Action = 'select'; Index = $i; Item = $it; Items = $Items }
                }
            }
            if ($HotKeys -contains $ch) { return @{ Action = 'key'; Key = $ch; Index = $Index; Items = $Items } }
        }
    }
}

# Single-line text input with Esc to cancel. Returns $null when cancelled.
function Read-Line {
    param([string]$Id, [string]$Title, [string[]]$Help = @(), [string]$Default = '')
    $text = $Default
    Reset-Frame
    Start-Frame $Id
    Show-Banner
    Seg ('  ' + $Title) White; Eol
    Eol
    foreach ($h in $Help) { Write-Wrapped $h DarkGray }
    Eol
    $row = $script:FrameTop + $script:Rows
    Eol
    Eol
    Seg '  Enter = OK   Esc = cancel   Backspace = delete   Ctrl+V / right-click = paste' DarkGray; Eol
    Complete-Frame
    while ($true) {
        $w = $script:FW - 6
        $shown = $text
        if ($shown.Length -gt $w) { $shown = '...' + $shown.Substring($shown.Length - $w + 3) }
        try { [Console]::SetCursorPosition(0, $row) } catch { }
        $script:Col = 0
        Seg '  > ' Cyan
        Seg $shown White
        Seg '_' Cyan
        $pad = $script:FW - $script:Col
        if ($pad -gt 0) { Write-Host (' ' * $pad) -NoNewline }
        $script:Col = 0
        $k = [Console]::ReadKey($true)
        if ($k.Key -eq 'Enter') { return $text }
        if ($k.Key -eq 'Escape') { return $null }
        if ($k.Key -eq 'Backspace') { if ($text.Length -gt 0) { $text = $text.Substring(0, $text.Length - 1) } }
        elseif (($k.Modifiers -band [ConsoleModifiers]::Control) -and $k.Key -eq 'U') { $text = '' }
        elseif (-not [char]::IsControl($k.KeyChar)) { $text += [string]$k.KeyChar }
    }
}

function Show-Message {
    param([string]$Title, [string[]]$Lines = @(), [ConsoleColor]$Color = [ConsoleColor]::White)
    if ($script:UiPlain -or $script:Opt.Unattended) {
        Write-Host $Title -ForegroundColor $Color
        foreach ($l in $Lines) { Write-Host ('  ' + $l) }
        return
    }
    Reset-Frame
    Start-Frame 'message'
    Show-Banner
    Eol
    Seg ('  ' + $Title) $Color; Eol
    Eol
    foreach ($l in $Lines) { Write-Wrapped $l Gray }
    Eol
    Seg '  Press any key to continue' DarkGray; Eol
    Complete-Frame
    [void][Console]::ReadKey($true)
    Reset-Frame
}

function Confirm-Choice {
    param([string]$Question, [string[]]$Details = @(), [switch]$DefaultYes)
    $cfItems = @(
        @{ Label = 'Yes'; Key = 'y'; Hot = 'Y' }
        @{ Label = 'No';  Key = 'n'; Hot = 'N' }
    )
    $start = 1
    if ($DefaultYes) { $start = 0 }
    $cfDetails = $Details
    $r = Show-Menu -Id ('confirm:' + $Question) -Title $Question -Items $cfItems -Index $start -Intro {
        foreach ($d in $cfDetails) { Write-Wrapped $d Gray }
    }
    Reset-Frame
    if ($r.Action -eq 'select') { return ($r.Item.Key -eq 'y') }
    return $false
}

function Show-Pager {
    param([string]$Title, [string[]]$Lines)
    $top = 0
    Reset-Frame
    while ($true) {
        Start-Frame 'pager'
        Show-Banner
        Seg ('  ' + $Title) White; Eol
        Eol
        $avail = $script:FH - $script:Rows - 3
        if ($avail -lt 3) { $avail = 3 }
        $maxTop = [Math]::Max(0, $Lines.Count - $avail)
        if ($top -gt $maxTop) { $top = $maxTop }
        if ($top -lt 0) { $top = 0 }
        $end = [Math]::Min($Lines.Count, $top + $avail)
        for ($i = $top; $i -lt $end; $i++) { Seg ('  ' + $Lines[$i]) Gray; Eol }
        Eol
        Seg ('  Up/Down/PgUp/PgDn scroll   Esc or Enter back    (' + [Math]::Min($Lines.Count, $top + 1) + '-' + $end + ' of ' + $Lines.Count + ')') DarkGray; Eol
        Complete-Frame
        $k = [Console]::ReadKey($true)
        if ($k.Key -eq 'Escape' -or $k.Key -eq 'Enter' -or $k.Key -eq 'Q') { break }
        elseif ($k.Key -eq 'UpArrow') { $top-- }
        elseif ($k.Key -eq 'DownArrow') { $top++ }
        elseif ($k.Key -eq 'PageUp') { $top -= $avail }
        elseif ($k.Key -eq 'PageDown' -or $k.Key -eq 'Spacebar') { $top += $avail }
        elseif ($k.Key -eq 'Home') { $top = 0 }
        elseif ($k.Key -eq 'End') { $top = $maxTop }
    }
    Reset-Frame
}

# ============================================================================
#  Formatting helpers
# ============================================================================

function Format-Bytes([double]$Bytes) {
    if ($Bytes -lt 0) { $Bytes = 0 }
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KB' -f ($Bytes / 1KB)) }
    return ('{0:N0} B' -f $Bytes)
}

function Format-Rate([double]$BytesPerSec) {
    if ($BytesPerSec -lt 0) { $BytesPerSec = 0 }
    return ('{0:N1} Mbit/s' -f ($BytesPerSec * 8 / 1000000))
}

function Format-Span([TimeSpan]$Span) {
    if ($Span.TotalHours -ge 1) { return ('{0}:{1:00}:{2:00}' -f [int][Math]::Floor($Span.TotalHours), $Span.Minutes, $Span.Seconds) }
    return ('{0:00}:{1:00}' -f $Span.Minutes, $Span.Seconds)
}

function Get-MiniBar([double]$Pct, [int]$Width) {
    if ($Pct -lt 0) { $Pct = 0 }
    if ($Pct -gt 100) { $Pct = 100 }
    $f = [int][Math]::Round($Width * $Pct / 100)
    return ($script:G.Full * $f) + ($script:G.Empty * ($Width - $f))
}

# ============================================================================
#  Shared helpers (same as o365.ps1)
# ============================================================================

# Read all values of an HKLM key from the 64-bit registry view (works from 32-bit PowerShell too).
function Get-RegValues([string]$SubKey) {
    $view = [Microsoft.Win32.RegistryView]::Default
    if ([Environment]::Is64BitOperatingSystem) { $view = [Microsoft.Win32.RegistryView]::Registry64 }
    $base = $null
    $key = $null
    try {
        $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, $view)
        $key = $base.OpenSubKey($SubKey)
        if ($null -eq $key) { return $null }
        $h = @{}
        foreach ($name in $key.GetValueNames()) { $h[$name] = $key.GetValue($name) }
        return $h
    } catch {
        return $null
    } finally {
        if ($key) { $key.Close() }
        if ($base) { $base.Close() }
    }
}

function Get-FreeBytes {
    try { return [int64](New-Object System.IO.DriveInfo($env:SystemDrive)).AvailableFreeSpace } catch { return [int64]0 }
}

function Initialize-Network {
    try {
        $tls12 = [Net.SecurityProtocolType]::Tls12
        if (([Net.ServicePointManager]::SecurityProtocol -band $tls12) -ne $tls12) {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor $tls12
        }
    } catch { }
}

# Total bytes received on all active network adapters (used for download progress).
function Get-NetRxBytes {
    $sum = [int64]0
    try {
        foreach ($nic in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            if ($nic.OperationalStatus -ne 'Up') { continue }
            $t = [string]$nic.NetworkInterfaceType
            if ($t -eq 'Loopback' -or $t -eq 'Tunnel') { continue }
            try { $sum += $nic.GetIPStatistics().BytesReceived }
            catch { try { $sum += $nic.GetIPv4Statistics().BytesReceived } catch { } }
        }
    } catch { }
    return $sum
}

# Streamed download that reports progress through a scriptblock (done, total, bytesPerSec).
function Invoke-Download {
    param([string]$Url, [string]$OutFile, [scriptblock]$OnProgress)
    $resp = $null
    $in = $null
    $out = $null
    try {
        $req = [Net.HttpWebRequest]::Create($Url)
        $req.UserAgent = 'OOBE-Adobe/' + $script:AA.Version
        $req.Timeout = 30000
        $req.ReadWriteTimeout = 60000
        $resp = $req.GetResponse()
        $total = [int64]$resp.ContentLength
        $in = $resp.GetResponseStream()
        $out = New-Object IO.FileStream($OutFile, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $buf = New-Object byte[] 131072
        $done = [int64]0
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $lastDraw = [int64]-1000
        while ($true) {
            $n = $in.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $out.Write($buf, 0, $n)
            $done += $n
            if ($OnProgress -and ($sw.ElapsedMilliseconds - $lastDraw) -ge 150) {
                $lastDraw = $sw.ElapsedMilliseconds
                $bps = 0.0
                if ($sw.Elapsed.TotalSeconds -gt 0) { $bps = $done / $sw.Elapsed.TotalSeconds }
                $null = & $OnProgress $done $total $bps
            }
        }
        if ($OnProgress) { $null = & $OnProgress $done $total 0 }
        if ($total -gt 0 -and $done -ne $total) { throw ('Download incomplete ({0} of {1} bytes)' -f $done, $total) }
    } finally {
        if ($out) { $out.Dispose() }
        if ($in) { $in.Dispose() }
        if ($resp) { $resp.Close() }
    }
}

# Keep the PC (and screen) awake while installing.
function Set-KeepAwake([bool]$On) {
    try {
        if (-not ('OobeAdobe.Power' -as [type])) {
            Add-Type -Namespace 'OobeAdobe' -Name 'Power' -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);' -ErrorAction Stop
        }
        $flags = [uint32]2147483648
        if ($On) { $flags = [uint32]2147483651 }
        $null = ('OobeAdobe.Power' -as [type])::SetThreadExecutionState($flags)
    } catch { }
}

# ============================================================================
#  Install screen: a step checklist plus a live progress panel (as in o365.ps1)
# ============================================================================

function New-Step([string]$Name) { return @{ Name = $Name; State = 'pending'; Detail = '' } }

function Set-Step($Step, [string]$State, $Detail = $null) {
    $Step.State = $State
    if ($null -ne $Detail) { $Step.Detail = [string]$Detail }
    Show-RunScreen
}

function Write-PlainRun {
    $r = $script:Run
    if ($null -eq $script:PlainSeen) { $script:PlainSeen = @{} }
    foreach ($s in $r.Steps) {
        if ($s.State -ne 'pending' -and $script:PlainSeen[$s.Name] -ne $s.State) {
            $script:PlainSeen[$s.Name] = $s.State
            Write-Host ('[{0,-4}] {1}  {2}' -f $s.State.ToUpper(), $s.Name, $s.Detail)
        }
    }
    if ($r.Panel) {
        $now = Get-Date
        if ($null -eq $script:PlainLast -or ($now - $script:PlainLast).TotalSeconds -ge 15) {
            $script:PlainLast = $now
            $parts = @()
            foreach ($row in @($r.Panel.Rows | Select-Object -First 3)) { $parts += ($row.L + ': ' + $row.V) }
            Write-Host ('       {0,3}%  {1}' -f [int]$r.Panel.Pct, ($parts -join ' | '))
        }
    }
}

function Show-RunScreen {
    if ($script:UiPlain) { Write-PlainRun; return }
    $r = $script:Run
    Start-Frame 'run'
    Show-Banner
    Seg ('  ' + $r.Title) White; Eol
    if ($r.Sub) { Seg ('  ' + $r.Sub) DarkGray; Eol }
    Eol
    foreach ($s in $r.Steps) {
        $tag = '    '; $c = [ConsoleColor]::DarkGray; $nc = [ConsoleColor]::DarkGray
        if ($s.State -eq 'ok') { $tag = ' OK '; $c = [ConsoleColor]::Green; $nc = [ConsoleColor]::Gray }
        elseif ($s.State -eq 'run') { $tag = ' >> '; $c = [ConsoleColor]::Cyan; $nc = [ConsoleColor]::White }
        elseif ($s.State -eq 'fail') { $tag = 'FAIL'; $c = [ConsoleColor]::Red; $nc = [ConsoleColor]::White }
        elseif ($s.State -eq 'warn') { $tag = 'WARN'; $c = [ConsoleColor]::Yellow; $nc = [ConsoleColor]::Gray }
        elseif ($s.State -eq 'skip') { $tag = 'SKIP' }
        Seg '  [' DarkGray; Seg $tag $c; Seg '] ' DarkGray
        Seg ($s.Name.PadRight(34)) $nc
        if ($s.Detail) { Seg $s.Detail DarkGray }
        Eol
    }
    $p = $r.Panel
    if ($p) {
        Eol
        $barW = $script:FW - 26
        if ($barW -gt 60) { $barW = 60 }
        if ($barW -lt 10) { $barW = 10 }
        Seg '  '
        if ($p.Indeterminate) {
            $blk = [int][Math]::Max(4, [Math]::Floor($barW / 6))
            $span = $barW - $blk
            $pos = $p.Tick % (2 * $span)
            if ($pos -gt $span) { $pos = 2 * $span - $pos }
            Seg ($script:G.Empty * $pos) DarkGray
            Seg ($script:G.Full * $blk) Cyan
            Seg ($script:G.Empty * ($barW - $pos - $blk)) DarkGray
            Seg '   working' Gray
        } else {
            $fill = [int][Math]::Round($barW * $p.Pct / 100)
            if ($fill -gt $barW) { $fill = $barW }
            $barColor = [ConsoleColor]::Cyan
            if ($p.Pct -ge 100) { $barColor = [ConsoleColor]::Green }
            Seg ($script:G.Full * $fill) $barColor
            Seg ($script:G.Empty * ($barW - $fill)) DarkGray
            Seg ('  {0,3}%' -f [int]$p.Pct) White
            if ($p.PctNote) { Seg ('  ' + $p.PctNote) DarkGray }
        }
        Eol
        Eol
        foreach ($row in $p.Rows) {
            Seg ('  ' + $row.L.PadRight(12)) DarkGray
            $rc = [ConsoleColor]::Gray
            if ($row.C) { $rc = [ConsoleColor]$row.C }
            Seg ([string]$row.V) $rc
            Eol
        }
        if ($p.ShowLog) {
            Eol
            Seg ('  ' + $script:G.H * 3 + ' live log ' + ($script:G.H * 30)) DarkCyan; Eol
            $room = $script:FH - $script:Rows - 3
            if ($room -lt 1) { $room = 1 }
            foreach ($l in @($p.LogLines | Select-Object -Last $room)) { Seg ('  ' + $l) DarkGray; Eol }
        }
    }
    if ($r.Footer) {
        Eol
        Seg ('  ' + $r.Footer) DarkGray; Eol
    }
    Complete-Frame
}

# ============================================================================
#  What is on this PC
# ============================================================================

function Get-CcInstall {
    $roots = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432) | Where-Object { $_ } | Select-Object -Unique
    foreach ($root in $roots) {
        $p = Join-Path $root 'Adobe\Adobe Creative Cloud\ACC\Creative Cloud.exe'
        if (Test-Path -LiteralPath $p) {
            $v = ''
            try { $v = [string](Get-Item -LiteralPath $p).VersionInfo.ProductVersion } catch { }
            return @{ Path = $p; Version = $v }
        }
    }
    return $null
}

# Lightroom from the Microsoft Store, for the current Windows user.
function Get-StoreLightroom {
    try {
        $pk = @(Get-AppxPackage -Name $script:AA.LrPackage -ErrorAction Stop)
        if ($pk.Count -gt 0) { return @{ Version = [string]$pk[0].Version } }
    } catch { }
    return $null
}

function Get-QueuedTask {
    try {
        $svc = New-Object -ComObject 'Schedule.Service'
        $svc.Connect()
        return $svc.GetFolder('\').GetTask($script:AA.TaskName)
    } catch {
        return $null
    }
}

# True in Windows setup (OOBE) or as SYSTEM: there is no real user yet to install Store apps for.
function Test-NoUserSession([bool]$IsSystem) {
    if ($IsSystem) { return $true }
    if ($env:USERNAME -eq 'defaultuser0') { return $true }
    $st = Get-RegValues 'SYSTEM\Setup'
    if ($st -and $st['OOBEInProgress'] -and [int]$st['OOBEInProgress'] -eq 1) { return $true }
    return $false
}

function Get-SystemInfo {
    $s = @{}
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $s.User = $id.Name
    $s.IsSystem = $id.IsSystem
    $s.IsAdmin = (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $s.NoUser = Test-NoUserSession $id.IsSystem

    $cv = Get-RegValues 'SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $osName = 'Windows'
    $build = ''
    if ($cv) {
        $osName = [string]$cv['ProductName']
        $build = [string]$cv['CurrentBuildNumber']
        $b = 0
        if ([int]::TryParse($build, [ref]$b) -and $b -ge 22000) { $osName = $osName -replace 'Windows 10', 'Windows 11' }
        if ($cv['DisplayVersion']) { $osName += ' ' + [string]$cv['DisplayVersion'] }
        if ($null -ne $cv['UBR']) { $build = $build + '.' + [string]$cv['UBR'] }
    }
    $envKey = Get-RegValues 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
    $arch = $env:PROCESSOR_ARCHITECTURE
    if ($envKey -and $envKey['PROCESSOR_ARCHITECTURE']) { $arch = [string]$envKey['PROCESSOR_ARCHITECTURE'] }
    $s.OsText = '{0}  (build {1}, {2})' -f $osName, $build, $arch

    $s.DeviceText = $env:COMPUTERNAME
    try {
        $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
        $ram = [Math]::Round($cs.TotalPhysicalMemory / 1GB)
        $s.DeviceText = '{0} {1}  {2}  {3}  {4} GB RAM' -f $cs.Manufacturer, $cs.Model, $script:G.Dot, $env:COMPUTERNAME, $ram
    } catch { }

    $s.FreeBytes = Get-FreeBytes
    $s.DiskLow = ($s.FreeBytes -lt 10GB)
    $s.DiskText = '{0} {1} free' -f $env:SystemDrive, (Format-Bytes $s.FreeBytes)

    $s.PowerText = 'AC power'
    $s.PowerWarn = $false
    try {
        $bat = @(Get-CimInstance -ClassName Win32_Battery -ErrorAction Stop)
        if ($bat.Count -gt 0) {
            $pct = $bat[0].EstimatedChargeRemaining
            $st = [int]$bat[0].BatteryStatus
            if (@(1, 4, 5, 11) -contains $st) {
                $s.PowerText = 'ON BATTERY ({0}%) - plug in the charger' -f $pct
                $s.PowerWarn = $true
            } else {
                $s.PowerText = 'AC power (battery {0}%)' -f $pct
            }
        }
    } catch { }

    $s.Cc = Get-CcInstall
    $s.Lr = $null
    if (-not $s.NoUser) { $s.Lr = Get-StoreLightroom }
    $s.Queued = ($null -ne (Get-QueuedTask))
    return $s
}

# ============================================================================
#  Network
# ============================================================================

# Returns '' when the URL answers, otherwise the error message.
function Test-Url([string]$Url, [string]$Verb) {
    $resp = $null
    try {
        $req = [Net.HttpWebRequest]::Create($Url)
        $req.Method = $Verb
        $req.Timeout = 15000
        $req.UserAgent = 'OOBE-Adobe/' + $script:AA.Version
        $resp = $req.GetResponse()
        return ''
    } catch {
        $msg = $_.Exception.Message
        if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
        return $msg
    } finally {
        if ($resp) { $resp.Close() }
    }
}

function Test-Network {
    $a = Test-Url $script:AA.CcUrl 'HEAD'
    $s = Test-Url $script:AA.StoreProbe 'GET'
    $n = @{ Adobe = ($a -eq ''); Store = ($s -eq '') }
    $n.Ok = ($n.Adobe -and $n.Store)
    if ($n.Ok) { $n.Text = 'Adobe and the Microsoft Store are reachable' }
    elseif (-not $n.Adobe -and -not $n.Store) { $n.Text = 'No internet (' + $a + ')' }
    elseif (-not $n.Adobe) { $n.Text = 'Adobe download not reachable (' + $a + ')' }
    else { $n.Text = 'Microsoft Store not reachable (' + $s + ')' }
    return $n
}

function Test-AdobeSignature([string]$Path) {
    try {
        $sig = Get-AuthenticodeSignature -FilePath $Path
    } catch {
        return @{ Ok = $false; Text = 'signature check failed: ' + $_.Exception.Message }
    }
    $subject = ''
    if ($sig.SignerCertificate) { $subject = $sig.SignerCertificate.Subject }
    $ok = ([string]$sig.Status -eq 'Valid') -and ($subject -match 'O=Adobe Inc\.')
    $cn = ($subject -split ',')[0] -replace '^CN=', ''
    return @{ Ok = $ok; Text = ('{0} - {1}' -f $sig.Status, $cn) }
}

# ============================================================================
#  Choices and what they lead to
# ============================================================================

function New-DefaultConfig {
    return @{ Apps = @('Lightroom'); Method = 'Auto' }
}

function Get-AppNames {
    $names = @()
    foreach ($d in $script:AppDefs) { if (@($script:Cfg.Apps) -contains $d.Key) { $names += $d.Name } }
    if ($names.Count -eq 0) { return '(none chosen)' }
    return ($names -join ', ')
}

function Get-MethodText {
    if ($script:Cfg.Method -eq 'CreativeCloud') { return 'Creative Cloud app' }
    return 'Lightest way'
}

# store       = Lightroom from the Microsoft Store now, for this user
# store-later = the same, queued for the first sign-in (Windows setup / SYSTEM)
# cc          = the Creative Cloud app now; apps after signing in to it
function Get-Route {
    $apps = @($script:Cfg.Apps)
    if ($apps.Count -eq 0) { return 'none' }
    $lrOnly = ($apps.Count -eq 1 -and $apps[0] -eq 'Lightroom')
    if ($lrOnly -and $script:Cfg.Method -ne 'CreativeCloud') {
        if ($script:Sys.NoUser) { return 'store-later' }
        return 'store'
    }
    return 'cc'
}

function Get-RouteLines {
    $k = Get-Route
    if ($k -eq 'none') { return @('Choose the apps that will be used first.') }
    if ($k -eq 'store') {
        return @(
            ('Installs Lightroom from the Microsoft Store for ' + $env:USERNAME + ' (download up to about 3 GB). No Creative Cloud app.'),
            'Then open Lightroom and sign in with the Adobe ID.'
        )
    }
    if ($k -eq 'store-later') {
        return @(
            'Queues Lightroom from the Microsoft Store for the first person who signs in to Windows. No Creative Cloud app.',
            'About a minute after that sign-in, a window opens and installs it (download up to about 3 GB).'
        )
    }
    return @(
        'Installs only the Creative Cloud app now. No Adobe apps yet.',
        ('After signing in to Windows: open Creative Cloud, sign in with the Adobe ID, and install only: ' + (Get-AppNames) + '.')
    )
}

# ============================================================================
#  Lightroom at the first sign-in (queued from Windows setup)
# ============================================================================

function Get-SignInScript {
    $t = @'
# Installs Adobe Lightroom from the Microsoft Store for the user who just signed in.
# Queued during Windows setup by OOBE-Adobe (scheduled task "{TASK}", which
# deletes itself after 30 days). Safe to delete together with this folder.
$id   = '{ID}'
$pkg  = '{PKG}'
$dir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$done = Join-Path $dir 'lightroom-done.txt'
$log  = Join-Path $dir ('lightroom-' + $env:USERNAME + '.log')
function Write-Log([string]$Text) { try { Add-Content -LiteralPath $log -Value ((Get-Date).ToString('s') + '  ' + $Text) -ErrorAction Stop } catch { } }

# Still in Windows setup (it can sign in and out several times): wait for a real user.
if ($env:USERNAME -eq 'defaultuser0') { exit 0 }
$oobe = (Get-ItemProperty -Path 'HKLM:\SYSTEM\Setup' -Name 'OOBEInProgress' -ErrorAction SilentlyContinue).OOBEInProgress
if ($oobe -eq 1) { exit 0 }
if (Test-Path -LiteralPath $done) { exit 0 }
if (Get-AppxPackage -Name $pkg -ErrorAction SilentlyContinue) {
    try { Set-Content -LiteralPath $done -Value ('Already installed for ' + $env:USERNAME) -ErrorAction Stop } catch { }
    exit 0
}

try { $Host.UI.RawUI.WindowTitle = 'Installing Adobe Lightroom' } catch { }
Write-Host ''
Write-Host '  Adobe Lightroom' -ForegroundColor Cyan
Write-Host '  Finishing what was set up during Windows setup: installing Lightroom from the'
Write-Host '  Microsoft Store (up to about 3 GB). Keep this window open; it closes by itself.'
Write-Host ''
Write-Log ('start for ' + $env:USERNAME)

$winget = $null
for ($i = 0; $i -lt 60; $i++) {
    $cmd = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
    if ($cmd) { $winget = $cmd.Source; break }
    if ($i -eq 0) {
        Write-Host '  Waiting for the Windows Package Manager (winget) to be ready...' -ForegroundColor DarkGray
        try { Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction Stop } catch { }
    }
    Start-Sleep -Seconds 10
}

$ok = $false
if ($winget) {
    for ($try = 1; $try -le 3; $try++) {
        & $winget install --id $id --source msstore --exact --accept-package-agreements --accept-source-agreements --disable-interactivity
        Write-Log ('winget exit code ' + $LASTEXITCODE)
        if (Get-AppxPackage -Name $pkg -ErrorAction SilentlyContinue) { $ok = $true; break }
        if ($try -lt 3) { Write-Host '  Trying again in 30 seconds...' -ForegroundColor Yellow; Start-Sleep -Seconds 30 }
    }
} else {
    Write-Log 'winget not available'
}

Write-Host ''
if ($ok) {
    try { Set-Content -LiteralPath $done -Value ('Installed for ' + $env:USERNAME + ' ' + (Get-Date).ToString('s')) -ErrorAction Stop } catch { }
    Write-Log 'installed'
    Write-Host '  SUCCESS  Lightroom is installed.' -ForegroundColor Green
    Write-Host '  Open Lightroom from the Start menu and sign in with the Adobe ID.'
    Write-Host ''
    Write-Host '  This window closes in 60 seconds (or press any key).' -ForegroundColor DarkGray
    $end = (Get-Date).AddSeconds(60)
    while ((Get-Date) -lt $end) {
        try { if ([Console]::KeyAvailable) { break } } catch { }
        Start-Sleep -Milliseconds 200
    }
} else {
    Write-Log 'not installed'
    Write-Host '  Lightroom could not be installed automatically.' -ForegroundColor Yellow
    Write-Host '  Its Microsoft Store page is opening: click Get or Install there.'
    Write-Host '  (This will also try again at the next sign-in.)'
    try { Start-Process ('ms-windows-store://pdp/?ProductId=' + $id) } catch { }
    Write-Host ''
    Write-Host '  Press any key to close.' -ForegroundColor DarkGray
    try { [void][Console]::ReadKey($true) } catch { Start-Sleep -Seconds 120 }
}
'@
    return $t.Replace('{ID}', $script:AA.LrStoreId).Replace('{PKG}', $script:AA.LrPackage).Replace('{TASK}', $script:AA.TaskName)
}

# A logon task for every member of Users: runs the script above, visibly, about a minute
# after each sign-in, and deletes itself after 30 days.
function Register-SignInTask([string]$ScriptPath) {
    $svc = New-Object -ComObject 'Schedule.Service'
    $svc.Connect()
    $folder = $svc.GetFolder('\')
    try { $folder.DeleteTask($script:AA.TaskName, 0) } catch { }
    $users = 'BUILTIN\Users'
    try { $users = (New-Object Security.Principal.SecurityIdentifier('S-1-5-32-545')).Translate([Security.Principal.NTAccount]).Value } catch { }
    $td = $svc.NewTask(0)
    $td.RegistrationInfo.Description = 'Created by OOBE-Adobe: installs Adobe Lightroom from the Microsoft Store after sign-in. Deletes itself after 30 days.'
    $td.Settings.Enabled = $true
    $td.Settings.DisallowStartIfOnBatteries = $false
    $td.Settings.StopIfGoingOnBatteries = $false
    $td.Settings.ExecutionTimeLimit = 'PT2H'
    $td.Settings.MultipleInstances = 2
    $td.Settings.DeleteExpiredTaskAfter = 'PT0S'
    $trig = $td.Triggers.Create(9)
    $trig.Delay = 'PT1M'
    $trig.StartBoundary = (Get-Date).AddMinutes(-1).ToString('s')
    $trig.EndBoundary = (Get-Date).AddDays(30).ToString('s')
    $td.Principal.GroupId = $users
    $td.Principal.RunLevel = 0
    $act = $td.Actions.Create(0)
    $act.Path = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $act.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $ScriptPath + '"'
    try {
        $null = $folder.RegisterTaskDefinition($script:AA.TaskName, $td, 6, $null, $null, 4)
    } catch {
        $null = $folder.RegisterTaskDefinition($script:AA.TaskName, $td, 6, $users, $null, 4)
    }
}

function Remove-SignInTask {
    try {
        $svc = New-Object -ComObject 'Schedule.Service'
        $svc.Connect()
        $svc.GetFolder('\').DeleteTask($script:AA.TaskName, 0)
    } catch { }
}

# ============================================================================
#  Installing
# ============================================================================

function New-Result([string]$Kind) {
    return @{ Kind = $Kind; Ok = $false; Headline = ''; Info = @(); Next = ''; Exe = '' }
}

function Set-FailedStep($Steps, [string]$Text) {
    foreach ($s in $Steps) {
        if ($s.State -eq 'run') { $s.State = 'fail'; if ($Text) { $s.Detail = $Text } }
    }
}

function Assert-Admin {
    if ($script:Sys.IsAdmin) { return $true }
    Show-Message 'Administrator rights are needed' @('This step installs for the whole PC. In Windows setup, the Shift+F10 window already has the rights. Otherwise right-click Start, choose Terminal (Admin), and run this again.') Red
    return $false
}

# Adobe processes that belong to the installer (the stub starts others and can exit first).
function Get-AdobeSetupProcesses([int]$SkipId) {
    $list = @()
    foreach ($pr in @(Get-Process -ErrorAction SilentlyContinue)) {
        if ($pr.Id -eq $SkipId) { continue }
        if ($pr.ProcessName -notmatch '(?i)set-?up|install|accc|stub') { continue }
        $path = ''
        $company = ''
        try { $path = [string]$pr.Path } catch { }
        try { $company = [string]$pr.Company } catch { }
        if ($company -match 'Adobe' -or $path -match '(?i)\\Adobe') { $list += $pr }
    }
    return , $list
}

function Wait-CcInstall([string]$Exe, $Step) {
    $proc = Start-Process -FilePath $Exe -ArgumentList $script:AA.CcArgs -WorkingDirectory (Split-Path -Parent $Exe) -PassThru
    $null = $proc.Handle
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $rx0 = Get-NetRxBytes
    $free0 = Get-FreeBytes
    $lastRx = $rx0
    $lastT = 0.0
    $speed = 0.0
    $dl = [int64]0
    $tick = 0
    $cancelled = $false
    $timedOut = $false
    $exitCode = $null
    $quietSince = -1.0
    $readySince = -1.0
    $others = @()
    $lastScan = [int64]-100000
    $spin = @('|', '/', '-', '\')
    $p = @{ Pct = 0; Indeterminate = $true; Rows = @(); Tick = 0 }
    $script:Run.Panel = $p
    $script:Run.Footer = 'C = cancel    Keep this window open until it finishes.'
    $oldCtrlC = $false
    try { $oldCtrlC = [Console]::TreatControlCAsInput; [Console]::TreatControlCAsInput = $true } catch { }
    try {
        while ($true) {
            $t = $sw.Elapsed.TotalSeconds
            $stubRunning = -not $proc.HasExited
            if (-not $stubRunning -and $null -eq $exitCode) { $exitCode = $proc.ExitCode }
            if (($sw.ElapsedMilliseconds - $lastScan) -ge 2000) {
                $others = Get-AdobeSetupProcesses $proc.Id
                $lastScan = $sw.ElapsedMilliseconds
            }
            $busy = ($stubRunning -or $others.Count -gt 0)
            if ($busy) { $quietSince = -1.0 } elseif ($quietSince -lt 0) { $quietSince = $t }
            if (-not $busy -and ($t - $quietSince) -ge 6) { break }
            # The app is in place and the installer has exited: don't wait forever on helpers.
            $have = Get-CcInstall
            if ($have -and -not $stubRunning) { if ($readySince -lt 0) { $readySince = $t } } else { $readySince = -1.0 }
            if ($readySince -ge 0 -and ($t - $readySince) -ge 180) { break }
            if ($t -gt 3600) { $timedOut = $true; break }

            $rx = Get-NetRxBytes
            $dl = $rx - $rx0
            if ($dl -lt 0) { $dl = 0 }
            if (($t - $lastT) -ge 1) {
                $inst = ($rx - $lastRx) / ($t - $lastT)
                if ($inst -lt 0) { $inst = 0 }
                if ($speed -le 0) { $speed = $inst } else { $speed = 0.6 * $speed + 0.4 * $inst }
                $lastRx = $rx
                $lastT = $t
            }
            $disk = $free0 - (Get-FreeBytes)
            if ($stubRunning) { $status = 'Downloading and installing the Creative Cloud app' }
            elseif ($busy) { $status = 'Finishing (' + $others.Count + ' Adobe setup process(es) still running)' }
            else { $status = 'Checking' }
            $haveText = 'not yet'
            if ($have) { $haveText = 'Creative Cloud.exe is in place' }

            $p.Tick = $tick
            $p.Rows = @(
                @{ L = 'Status';     V = ($status + '  ' + $spin[$tick % 4]); C = 'White' }
                @{ L = 'Downloaded'; V = ((Format-Bytes $dl) + '   at ' + (Format-Rate $speed)) }
                @{ L = 'Disk';       V = ((Format-Bytes $disk) + ' written   (' + $env:SystemDrive + ' ' + (Format-Bytes (Get-FreeBytes)) + ' free)') }
                @{ L = 'Elapsed';    V = (Format-Span $sw.Elapsed) }
                @{ L = 'Installed';  V = $haveText }
            )
            $Step.Detail = 'running ' + (Format-Span $sw.Elapsed)
            Show-RunScreen
            $tick++

            $until = $sw.ElapsedMilliseconds + 500
            while ($sw.ElapsedMilliseconds -lt $until) {
                $k = Read-KeyNoWait
                if ($k -and ($k.Key -eq 'C')) {
                    if (Confirm-Choice 'Cancel the Creative Cloud install?' @('It can be started again from the main menu.')) {
                        try { $proc.Kill() } catch { }
                        foreach ($o in (Get-AdobeSetupProcesses $proc.Id)) { try { $o.Kill() } catch { } }
                        $cancelled = $true
                    }
                    Reset-Frame
                    break
                }
                Start-Sleep -Milliseconds 50
            }
            if ($cancelled) { break }
        }
    } finally {
        try { [Console]::TreatControlCAsInput = $oldCtrlC } catch { }
    }
    if ($null -eq $exitCode -and $proc.HasExited) { $exitCode = $proc.ExitCode }
    return @{ ExitCode = $exitCode; Cancelled = $cancelled; TimedOut = $timedOut; Elapsed = $sw.Elapsed; Downloaded = $dl }
}

function Start-CcFlow {
    if (-not (Assert-Admin)) { return 'menu' }
    $steps = @(
        (New-Step 'Prepare'),
        (New-Step 'Download the Creative Cloud installer'),
        (New-Step 'Check Adobe''s signature'),
        (New-Step 'Install the Creative Cloud app'),
        (New-Step 'Check the installation')
    )
    $script:Run = @{ Title = 'Installing the Adobe Creative Cloud app'; Sub = ('Apps to add after signing in: ' + (Get-AppNames)); Steps = $steps; Panel = $null; Footer = '' }
    $res = New-Result 'cc'
    Reset-Frame
    Set-KeepAwake $true
    try {
        Set-Step $steps[0] 'run'
        $null = New-Item -ItemType Directory -Force -Path $script:WorkDir
        $exe = Join-Path $script:WorkDir 'ACCC_Set-Up.exe'
        $res.Exe = $exe
        Set-Step $steps[0] 'ok' $script:WorkDir

        Set-Step $steps[1] 'run'
        $script:Run.Panel = @{ Pct = 0; Rows = @(); Tick = 0 }
        Invoke-Download -Url $script:AA.CcUrl -OutFile $exe -OnProgress {
            param($got, $all, $bps)
            if ($all -gt 0) { $script:Run.Panel.Pct = 100.0 * $got / $all }
            $script:Run.Panel.Rows = @(@{ L = 'Downloaded'; V = ((Format-Bytes $got) + ' of ' + (Format-Bytes $all) + '   at ' + (Format-Rate $bps)) })
            Show-RunScreen
        }
        $script:Run.Panel = $null
        Set-Step $steps[1] 'ok' (Format-Bytes (Get-Item -LiteralPath $exe).Length)

        Set-Step $steps[2] 'run'
        $sig = Test-AdobeSignature $exe
        if (-not $sig.Ok) { throw ('The downloaded installer is not signed by Adobe (' + $sig.Text + '). Nothing was installed.') }
        Set-Step $steps[2] 'ok' $sig.Text

        Set-Step $steps[3] 'run'
        $w = Wait-CcInstall $exe $steps[3]
        $script:Run.Panel = $null
        $script:Run.Footer = ''
        if ($w.Cancelled) { throw 'Cancelled.' }
        $cc = Get-CcInstall
        if (-not $cc) {
            $why = 'exit code ' + $w.ExitCode
            if ($w.TimedOut) { $why = 'still running after an hour' }
            throw ('The Creative Cloud app was not installed (' + $why + '). Try "Run Adobe''s installer with its own window" below.')
        }
        Set-Step $steps[3] 'ok' ((Format-Span $w.Elapsed) + ', ' + (Format-Bytes $w.Downloaded) + ' downloaded')

        Set-Step $steps[4] 'run'
        Set-Step $steps[4] 'ok' ('version ' + $cc.Version)
        $res.Ok = $true
        $res.Headline = 'The Creative Cloud app is installed'
        $res.Info = @(
            @{ L = 'Version';  V = $cc.Version }
            @{ L = 'Location'; V = (Split-Path -Parent $cc.Path) }
        )
        $res.Next = 'Next: after signing in to Windows, open Creative Cloud from the Start menu, sign in with the Adobe ID, and click Install only next to: ' + (Get-AppNames) + '. If an Adobe sign-in window opened during Windows setup, just close it.'
    } catch {
        Set-FailedStep $steps ''
        $res.Headline = $_.Exception.Message
    } finally {
        Set-KeepAwake $false
    }
    $script:Sys = Get-SystemInfo
    return (Show-Result $res)
}

function Find-Winget {
    $cmd = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    try { Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction Stop } catch { }
    for ($i = 0; $i -lt 10; $i++) {
        $cmd = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
        Start-Sleep -Seconds 2
    }
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    if (Test-Path -LiteralPath $alias) { return $alias }
    return $null
}

function Start-StoreFlow {
    $steps = @(
        (New-Step 'Find the Windows Package Manager'),
        (New-Step 'Install Lightroom from the Store'),
        (New-Step 'Check the installation')
    )
    $script:Run = @{ Title = 'Installing Adobe Lightroom from the Microsoft Store'; Sub = ('For Windows user ' + $env:USERNAME + '. No Creative Cloud app.'); Steps = $steps; Panel = $null; Footer = '' }
    $res = New-Result 'store'
    Reset-Frame
    Set-KeepAwake $true
    try {
        Set-Step $steps[0] 'run'
        $wg = Find-Winget
        if (-not $wg) { throw 'The Windows Package Manager (winget) is not available. Choose "Open Lightroom in the Microsoft Store" below and click Get there.' }
        Set-Step $steps[0] 'ok' 'winget'

        $steps[1].State = 'run'
        $steps[1].Detail = 'progress from winget below'
        $script:Run.Footer = 'Up to about 3 GB to download. winget shows its own progress below.'
        Show-RunScreen
        Write-Host ''
        $sw = [Diagnostics.Stopwatch]::StartNew()
        & $wg install --id $script:AA.LrStoreId --source msstore --exact --accept-package-agreements --accept-source-agreements --disable-interactivity
        $code = $LASTEXITCODE
        $script:Run.Footer = ''
        Reset-Frame
        $lr = Get-StoreLightroom
        if (-not $lr) { throw ('Lightroom was not installed (winget exit code ' + $code + '). Choose "Open Lightroom in the Microsoft Store" below and click Get there.') }
        Set-Step $steps[1] 'ok' (Format-Span $sw.Elapsed)

        Set-Step $steps[2] 'run'
        Set-Step $steps[2] 'ok' ('version ' + $lr.Version)
        $res.Ok = $true
        $res.Headline = 'Lightroom is installed'
        $res.Info = @(
            @{ L = 'Version'; V = $lr.Version }
            @{ L = 'For user'; V = $env:USERNAME }
        )
        $res.Next = 'Next: open Lightroom from the Start menu and sign in with the Adobe ID.'
    } catch {
        Set-FailedStep $steps ''
        $res.Headline = $_.Exception.Message
    } finally {
        Set-KeepAwake $false
    }
    $script:Sys = Get-SystemInfo
    return (Show-Result $res)
}

function Start-QueueFlow {
    if (-not (Assert-Admin)) { return 'menu' }
    $steps = @(
        (New-Step 'Save the first sign-in script'),
        (New-Step 'Queue it for the first sign-in')
    )
    $script:Run = @{ Title = 'Queueing Adobe Lightroom for the first sign-in'; Sub = 'From the Microsoft Store. No Creative Cloud app.'; Steps = $steps; Panel = $null; Footer = '' }
    $res = New-Result 'store-later'
    Reset-Frame
    try {
        Set-Step $steps[0] 'run'
        $null = New-Item -ItemType Directory -Force -Path $script:WorkDir
        $path = Join-Path $script:WorkDir 'lightroom-at-signin.ps1'
        Set-Content -LiteralPath $path -Value (Get-SignInScript) -Encoding ASCII
        Remove-Item -LiteralPath (Join-Path $script:WorkDir 'lightroom-done.txt') -Force -ErrorAction SilentlyContinue
        Set-Step $steps[0] 'ok' $path

        Set-Step $steps[1] 'run'
        Register-SignInTask $path
        if (-not (Get-QueuedTask)) { throw 'The scheduled task could not be created.' }
        Set-Step $steps[1] 'ok' ('task "' + $script:AA.TaskName + '"')
        $res.Ok = $true
        $res.Headline = 'Lightroom will install at the first sign-in'
        $res.Info = @(
            @{ L = 'Task';    V = ($script:AA.TaskName + ' (runs at sign-in, deletes itself after 30 days)') }
            @{ L = 'Script';  V = $path }
        )
        $res.Next = 'Next: finish Windows setup. About a minute after the first sign-in, a window opens and installs Lightroom from the Microsoft Store (needs the internet, up to about 3 GB). Then open Lightroom and sign in with the Adobe ID. Nothing else gets installed.'
    } catch {
        Set-FailedStep $steps $_.Exception.Message
        $res.Headline = $_.Exception.Message
    }
    $script:Sys = Get-SystemInfo
    return (Show-Result $res)
}

function Start-Install {
    $k = Get-Route
    if ($k -eq 'none') {
        Show-Message 'Choose the apps first' @('Pick the Adobe apps that will be used on this PC.') Yellow
        return 'menu'
    }
    if (-not $script:Net.Ok -and -not $script:Opt.Unattended) {
        if (-not (Confirm-Choice 'The connection test failed. Continue anyway?' @($script:Net.Text))) { return 'menu' }
    }
    if ($k -eq 'cc' -and $script:Sys.Cc) {
        Show-Message 'The Creative Cloud app is already installed' @(('Version ' + $script:Sys.Cc.Version + '.'), ('Open Creative Cloud, sign in with the Adobe ID, and install only: ' + (Get-AppNames) + '.')) Green
        return 'menu'
    }
    if ($k -eq 'store' -and $script:Sys.Lr) {
        Show-Message 'Lightroom is already installed' @(('Version ' + $script:Sys.Lr.Version + ' for ' + $env:USERNAME + '.'), 'Open it from the Start menu and sign in with the Adobe ID.') Green
        return 'menu'
    }
    if ($k -eq 'store') { return (Start-StoreFlow) }
    if ($k -eq 'store-later') { return (Start-QueueFlow) }
    return (Start-CcFlow)
}

# ============================================================================
#  Result screen
# ============================================================================

function Show-ResultBlock($R) {
    if ($R.Ok) {
        Seg '  '; Seg '  SUCCESS  ' Black Green; Seg ('  ' + $R.Headline) Green
    } else {
        Seg '  '; Seg '  NOT DONE  ' White Red
    }
    Eol
    Eol
    if (-not $R.Ok) { Write-Wrapped $R.Headline Yellow; Eol }
    foreach ($i in $R.Info) { Seg ('  ' + $i.L.PadRight(12)) DarkGray; Seg ([string]$i.V) Gray; Eol }
    if ($R.Next) { Eol; Write-Wrapped $R.Next Cyan }
    if ($R.Ok) { Eol; Write-Wrapped ('Later, to turn off the ads and pop-ups in Windows and Adobe''s apps: ' + $script:AA.QuietCmd) DarkGray }
}

# Returns 'menu' or 'quit'.
function Show-Result($R) {
    if ($script:UiPlain -or $script:Opt.Unattended) {
        Write-Host ''
        if ($R.Ok) { Write-Host ('SUCCESS: ' + $R.Headline) -ForegroundColor Green } else { Write-Host ('NOT DONE: ' + $R.Headline) -ForegroundColor Red }
        foreach ($i in $R.Info) { Write-Host ('  {0,-12} {1}' -f $i.L, $i.V) }
        if ($R.Next) { Write-Host $R.Next -ForegroundColor Cyan }
        if ($R.Ok) { Write-Host ('Later, to turn off the ads and pop-ups in Windows and Adobe''s apps: ' + $script:AA.QuietCmd) }
        return 'quit'
    }
    $rs = $R
    $resItems = @(@{ Key = 'menu'; Label = 'Back to the main menu'; Hot = 'M' })
    if (-not $R.Ok -and $R.Kind -eq 'cc' -and $R.Exe -and (Test-Path -LiteralPath $R.Exe)) {
        $resItems += @{ Key = 'ccui'; Label = 'Run Adobe''s installer with its own window'; Hot = 'W' }
    }
    if (-not $R.Ok -and $R.Kind -eq 'store') {
        $resItems += @{ Key = 'store'; Label = 'Open Lightroom in the Microsoft Store'; Hot = 'S' }
    }
    $resItems += @{ Key = 'quit'; Label = 'Quit'; Hot = 'Q' }
    $idx = 0
    if (-not $R.Ok -and $resItems.Count -gt 2) { $idx = 1 }
    while ($true) {
        $r = Show-Menu -Id 'result' -Items $resItems -Index $idx -Intro { Show-ResultBlock $rs } -Footer 'Up/Down move   Enter select'
        if ($r.Action -eq 'cancel') { return 'menu' }
        $idx = $r.Index
        $key = $r.Item.Key
        if ($key -eq 'menu') { return 'menu' }
        if ($key -eq 'quit') { return 'quit' }
        if ($key -eq 'ccui') {
            try { Start-Process -FilePath $rs.Exe } catch { }
            Show-Message 'Adobe''s installer is starting' @('Follow its window. When it has finished, go back to the main menu and press T to refresh.') White
        }
        if ($key -eq 'store') {
            try { Start-Process ('ms-windows-store://pdp/?ProductId=' + $script:AA.LrStoreId) } catch { }
        }
    }
}

# ============================================================================
#  Menus
# ============================================================================

# A labelled line whose text wraps under itself.
function Write-Field([string]$Label, [string]$Text, [ConsoleColor]$Color = [ConsoleColor]::Gray) {
    $first = $true
    foreach ($l in (Split-Text $Text ($script:FW - 14))) {
        if ($first) { Seg ('  ' + $Label.PadRight(10)) DarkGray } else { Seg (' ' * 12) }
        Seg $l $Color
        Eol
        $first = $false
    }
}

function Show-SysInfo {
    $s = $script:Sys
    Write-Field 'Device' $s.DeviceText
    Write-Field 'Windows' $s.OsText
    Seg '  Disk      ' DarkGray
    if ($s.DiskLow) { Seg ($s.DiskText + ' - low') Yellow } else { Seg $s.DiskText Gray }
    Seg '    Power  ' DarkGray
    if ($s.PowerWarn) { Seg $s.PowerText Yellow } else { Seg $s.PowerText Gray }
    Eol
    $who = $s.User
    if ($s.NoUser) { $who += '  (Windows setup: no user account yet)' }
    elseif (-not $s.IsAdmin) { $who += '  (not an administrator)' }
    Write-Field 'User' $who
    $parts = @()
    if ($s.Cc) { $parts += ('Creative Cloud app ' + $s.Cc.Version) }
    if ($s.Lr) { $parts += ('Lightroom from the Store ' + $s.Lr.Version) }
    if ($s.Queued) { $parts += 'Lightroom queued for the first sign-in' }
    if ($parts.Count -eq 0) { Write-Field 'Adobe' 'Nothing installed yet' } else { Write-Field 'Adobe' ($parts -join ', ') Yellow }
    if ($script:Net.Ok) { Write-Field 'Internet' $script:Net.Text Green } else { Write-Field 'Internet' ($script:Net.Text + ' - connect, then press T to retest') Red }
    Eol
    $first = $true
    foreach ($l in (Get-RouteLines)) {
        $lab = ''
        if ($first) { $lab = 'Plan' }
        Write-Field $lab $l Cyan
        $first = $false
    }
}

function Get-MainItems {
    $k = Get-Route
    $label = 'Choose the apps first'
    $hint = ''
    if ($k -eq 'store') { $label = 'Install Lightroom now'; $hint = 'Microsoft Store, no Creative Cloud app' }
    elseif ($k -eq 'store-later') { $label = 'Queue Lightroom for the first sign-in'; $hint = 'Microsoft Store, no Creative Cloud app' }
    elseif ($k -eq 'cc') { $label = 'Install the Creative Cloud app'; $hint = 'apps are added after signing in to it' }
    $items = @(
        @{ Key = 'start'; Label = $label; Hot = 'I'; Color = 'Green'; Hint = $hint; Disabled = ($k -eq 'none') }
        @{ Sep = $true; Label = '' }
        @{ Key = 'apps';   Label = 'Apps used on this PC'; Value = (Get-AppNames) }
        @{ Key = 'method'; Label = 'Install with';         Value = (Get-MethodText) }
        @{ Sep = $true; Label = '' }
        @{ Key = 'help'; Label = 'Not sure which plan or apps? How to check'; Hot = 'H' }
    )
    if ($script:Sys.Queued) { $items += @{ Key = 'unqueue'; Label = 'Cancel the queued Lightroom install' } }
    $items += @{ Key = 'quit'; Label = 'Quit'; Hot = 'Q' }
    return $items
}

function Edit-Apps {
    $items = @()
    foreach ($a in $script:AppDefs) {
        $items += @{ Label = $a.Name; Hint = $a.Hint; Key = $a.Key; Checked = (@($script:Cfg.Apps) -contains $a.Key) }
    }
    $r = Show-Menu -Id 'apps' -Title 'Which Adobe apps will be used on this PC?' -Items $items -Multi -Intro {
        Write-Wrapped 'Tick only the apps that actually get opened. Others can be added later from the Creative Cloud app. Not sure? Press Esc and choose "How to check".' DarkGray
    }
    if ($r.Action -eq 'ok') {
        $sel = @()
        foreach ($it in $r.Items) { if ($it.Checked) { $sel += $it.Key } }
        $script:Cfg.Apps = $sel
    }
}

function Edit-Method {
    $items = @(
        @{ Key = 'Auto';          Label = 'Lightest way';       Hint = 'if Lightroom is the only app, it comes from the Microsoft Store without the Creative Cloud app' }
        @{ Key = 'CreativeCloud'; Label = 'Creative Cloud app'; Hint = 'always; every Adobe app installs and updates from there' }
    )
    $idx = 0
    if ($script:Cfg.Method -eq 'CreativeCloud') { $idx = 1 }
    $r = Show-Menu -Id 'method' -Title 'How should the apps be installed?' -Items $items -Index $idx
    if ($r.Action -eq 'select') { $script:Cfg.Method = $r.Item.Key }
}

function Show-PlanHelp {
    $lines = @(
        'Find out what the Adobe account pays for',
        ('  On a phone or another computer, go to ' + $script:AA.PlansUrl + ', sign in with the'),
        '  Adobe ID (an email address) and look at the plan name. Adobe receipt emails show it too.',
        '',
        'What the common plans include',
        '  Lightroom plan (1 TB)           Lightroom and Lightroom Classic (Classic added in 2025),',
        '                                  plus Lightroom on phones and the web',
        '  Photography plan                Lightroom, Lightroom Classic and Photoshop',
        '  Single-app plan                 just that app, e.g. Photoshop or Illustrator',
        '  Creative Cloud Pro / All Apps   all the Creative Cloud apps',
        '',
        'Lightroom or Lightroom Classic? (Every current plan with Lightroom includes both.)',
        '  Lightroom: blue "Lr" icon. Photos live in the Adobe cloud and also show up on phones',
        '  and the web. It is in the Microsoft Store, so it needs no Creative Cloud app.',
        '  Lightroom Classic: "Lrc" icon. A catalog of photos kept on this PC''s drives.',
        '  It installs through the Creative Cloud app.',
        '',
        'Still not sure?',
        '  Tick the apps that were used on the old PC. Or choose "Install with: Creative Cloud',
        '  app": after signing in, it lists exactly the apps the plan includes, and you install',
        '  only the ones you need.'
    )
    Show-Pager 'Which plan, which apps?' $lines
}

function Show-MainMenu {
    $idx = 0
    while ($true) {
        $items = Get-MainItems
        $r = Show-Menu -Id 'main' -Items $items -Index $idx -Intro { Show-SysInfo } -HotKeys @('T') -Footer 'Up/Down move   Enter select   I start   H help   T retest   Q quit'
        if ($r.Action -eq 'cancel') {
            if (Confirm-Choice 'Quit without installing anything?') { return }
            continue
        }
        $idx = $r.Index
        if ($r.Action -eq 'key') {
            if ($r.Key -eq 'T') {
                Reset-Frame
                $script:Net = Test-Network
                $script:Sys = Get-SystemInfo
            }
            continue
        }
        $key = $r.Item.Key
        $next = 'menu'
        if ($key -eq 'quit') { return }
        elseif ($key -eq 'start') { $next = Start-Install }
        elseif ($key -eq 'apps') { Edit-Apps }
        elseif ($key -eq 'method') { Edit-Method }
        elseif ($key -eq 'help') { Show-PlanHelp }
        elseif ($key -eq 'unqueue') {
            if (Confirm-Choice 'Cancel the queued Lightroom install?' @('Lightroom will not be installed at the next sign-in.')) {
                Remove-SignInTask
                $script:Sys = Get-SystemInfo
            }
        }
        if ($next -eq 'quit') { return }
        Reset-Frame
    }
}

# ============================================================================
#  Parameters -> configuration, and the entry point
# ============================================================================

function Split-List($Values) {
    $out = @()
    foreach ($v in @($Values)) { foreach ($part in ([string]$v -split '[,;\s]+')) { if ($part) { $out += $part } } }
    return , $out
}

function Set-ConfigFromParams {
    $o = $script:Opt
    if ($o.App) {
        $sel = @()
        foreach ($a in (Split-List $o.App)) {
            $d = $script:AppDefs | Where-Object { $_.Key -eq $a } | Select-Object -First 1
            if (-not $d) { throw ('Unknown -App "' + $a + '". Use: ' + (($script:AppDefs | ForEach-Object { $_.Key }) -join ', ')) }
            if ($sel -notcontains $d.Key) { $sel += $d.Key }
        }
        $script:Cfg.Apps = $sel
    }
    if ($o.Method) {
        if ($o.Method -eq 'Auto' -or $o.Method -eq 'Store') { $script:Cfg.Method = 'Auto' }
        elseif ($o.Method -eq 'CreativeCloud' -or $o.Method -eq 'CC') { $script:Cfg.Method = 'CreativeCloud' }
        else { throw '-Method must be Auto or CreativeCloud.' }
    }
}

function Start-OobeAdobe {
    if ($PSVersionTable.PSVersion.Major -lt 5) {
        Write-Host 'OOBE-Adobe needs Windows PowerShell 5.1 or later.' -ForegroundColor Red
        return
    }
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    Initialize-Network
    Initialize-Console
    $script:WorkDir = $script:Opt.WorkDir
    $oldCursor = $true
    try { $oldCursor = [Console]::CursorVisible } catch { }

    try {
        if (-not $script:UiPlain) {
            Start-Frame 'boot'
            Show-Banner
            Eol
            Seg '  Checking this PC and the connection to Adobe and the Microsoft Store...' Gray; Eol
            Complete-Frame
        }
        $script:Sys = Get-SystemInfo
        $script:Net = Test-Network
        $script:Cfg = New-DefaultConfig
        try {
            Set-ConfigFromParams
        } catch {
            if ($script:Opt.Unattended -or $script:UiPlain) { Write-Host ('ERROR: ' + $_.Exception.Message) -ForegroundColor Red; return }
            Show-Message 'A parameter was ignored' @($_.Exception.Message) Yellow
        }

        if ($script:Opt.Unattended) {
            if (-not $script:Net.Ok) { Write-Host ('WARNING: ' + $script:Net.Text) -ForegroundColor Yellow }
            foreach ($l in (Get-RouteLines)) { Write-Host $l }
            $null = Start-Install
            return
        }
        if ($script:UiPlain) {
            Write-Host 'No interactive console was found. Run it in a console window, or add -Unattended with -App.' -ForegroundColor Yellow
            return
        }
        Show-MainMenu
    } finally {
        try { [Console]::TreatControlCAsInput = $false } catch { }
        try { [Console]::CursorVisible = $oldCursor } catch { }
        try { if ($null -ne $script:OldTitle) { $Host.UI.RawUI.WindowTitle = $script:OldTitle } } catch { }
        Set-KeepAwake $false
        if (-not $script:UiPlain -and -not $script:Opt.Unattended) {
            Reset-Frame
            Clear-Host
            Write-Host ''
            Write-Host '  OOBE-Adobe finished.' -ForegroundColor Cyan
            Write-Host ('  Files: ' + $script:WorkDir) -ForegroundColor DarkGray
            Write-Host ''
        }
    }
}

$script:Opt = @{
    App        = $App
    Method     = $Method
    Unattended = [bool]$Unattended
    Ascii      = [bool]$Ascii
    WorkDir    = $WorkDir
}
if (-not $script:Opt.WorkDir) { $script:Opt.WorkDir = Join-Path $env:ProgramData 'OOBE-Adobe' }

Start-OobeAdobe
