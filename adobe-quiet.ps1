# OOBE-Adobe Quiet - turns off Adobe's ads, offers and pop-ups; the apps keep working
# ------------------------------------------------------------------------------
# In PowerShell (best: right-click Start > Terminal (Admin) on the finished PC, after the
# Adobe apps are installed; it also works in Windows setup after Shift+F10 and "powershell"):
#
#   irm gjhayes.github.io/oobe-o365/quiet|iex
#
# (Start PowerShell first: Microsoft Defender blocks the one-line form powershell "irm ...|iex"
#  typed in cmd.)
#
# Each part is a tick box in the menu, and nothing changes until you apply:
#   Startup        Creative Cloud does not start with Windows (the Task Manager switch)
#   Notifications  Windows pop-up notifications from Adobe apps are off
#   Acrobat        Adobe's own administrator policies for Acrobat and Reader: no upgrade and
#                  trial offers, in-app messages, tours, What's New or AI Assistant
#   Explorer       the "Creative Cloud Files" entry in File Explorer is hidden
#   Recheck        a task applies the ticks again at every sign-in, for apps added later
# As an administrator it covers every account on the PC and accounts made later.
# Updates, sign-in, licensing and Adobe Genuine Service are left alone on purpose.
# Run it again to change the ticks; "Undo everything" puts it all back.
#
# Parameters work as with o365.ps1, for example:
#   & ([scriptblock]::Create((irm gjhayes.github.io/oobe-o365/quiet))) -Unattended
#   & ([scriptblock]::Create((irm gjhayes.github.io/oobe-o365/quiet))) -Undo -Unattended
#
# This file is intentionally pure ASCII (see o365.ps1).

param(
    # Parts to leave out: Startup, Notifications, Acrobat, Explorer, Recheck
    [string[]]$Skip,
    # Put back everything this changed
    [switch]$Undo,
    # No menus: apply the ticks (or with -Undo, undo) straight away
    [switch]$Unattended,
    # Used by the sign-in task: apply the saved ticks again, silently, log only
    [switch]$Recheck,
    # Use plain ASCII for lines
    [switch]$Ascii
)

# "irm | iex" is not blocked by the default Restricted policy, but anything that
# loads later (script modules, format files) would be. Relax it for this process only.
try { Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process -Force -ErrorAction Stop } catch { }

# Set when this runs from a file (USB stick, .cmd launcher, the sign-in task); empty after irm | iex.
$script:SelfPath = $PSCommandPath

# ============================================================================
#  Constants
# ============================================================================

$script:QQ = @{
    Version   = '1.0.0'
    RawUrl    = 'https://gjhayes.github.io/oobe-o365/adobe-quiet.ps1'
    TaskName  = 'OOBE-Adobe Quiet'
    # Where this keeps track of what it changed: HKLM and each account's HKCU.
    StateKey  = 'Software\OOBE-Adobe\Quiet'
    Approved  = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
    Toasts    = 'Software\Microsoft\Windows\CurrentVersion\Notifications\Settings'
    NameSpace = 'Software\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace'
    # The startup entry of the Creative Cloud desktop app (HKLM ...\WOW6432Node\...\Run).
    CcRunName = 'Adobe Creative Cloud'
}

# Machine = needs an administrator.
$script:PartDefs = @(
    @{ Key = 'Startup';       Machine = $false; Name = 'Creative Cloud stays closed at sign-in';        Hint = 'no tray icon or pop-ups when Windows starts; Adobe apps still open it when they need it' }
    @{ Key = 'Notifications'; Machine = $false; Name = 'No Adobe pop-up notifications';                 Hint = 'the Windows notifications from Creative Cloud, Acrobat and Lightroom' }
    @{ Key = 'Acrobat';       Machine = $true;  Name = 'Acrobat and Reader without the sales pitch';    Hint = 'no upgrade or trial offers, in-app messages, tours, What''s New or AI Assistant' }
    @{ Key = 'Explorer';      Machine = $false; Name = 'Hide "Creative Cloud Files" in File Explorer';  Hint = 'only the entry in the left-hand list; the files stay where they are' }
    @{ Key = 'Recheck';       Machine = $true;  Name = 'Keep it that way: check again at every sign-in'; Hint = 'covers Adobe apps installed later; runs silently' }
)

# Acrobat and Acrobat Reader policies (HKLM ...\Policies\Adobe\<product>\DC\FeatureLockDown),
# from Adobe's Enterprise Toolkit registry reference. Updates and sign-in are not touched.
$script:AcrobatPolicies = @(
    @{ Sub = '';          Name = 'bAcroSuppressUpsell';                Value = 1 }  # no messages to upgrade (Reader)
    @{ Sub = '';          Name = 'bToggleFTE';                         Value = 1 }  # no welcome tour
    @{ Sub = '';          Name = 'bWhatsNewExp';                       Value = 1 }  # no What's New
    @{ Sub = '';          Name = 'bToggleDCAppCenter';                 Value = 1 }  # no "get apps" banner
    @{ Sub = '';          Name = 'bToggleShareFeedback';               Value = 0 }  # no feedback icon
    @{ Sub = '';          Name = 'bEnableTrialistLaunchCard';          Value = 0 }  # no "buy Acrobat" prompt (Acrobat)
    @{ Sub = '';          Name = 'bLimitPromptsFeatureKey';            Value = 1 }  # tips at most once a day, 3 a week
    @{ Sub = '';          Name = 'bToggleSophiaWebInfra';              Value = 0 }  # no campaigns in the right-hand pane
    @{ Sub = '';          Name = 'bShowRhpToolSearch';                 Value = 0 }  # no paid tools in tool search (Reader)
    @{ Sub = '';          Name = 'bReaderRetentionExperiment';         Value = 0 }  # no "download Acrobat" prompts (Reader)
    @{ Sub = '';          Name = 'bEnableReviewPromote';               Value = 0 }  # no share/review tips
    @{ Sub = '';          Name = 'bDisableHarmonyInstallationFeature'; Value = 1 }  # no automatic Adobe Express install
    # Not in Adobe's reference, but the setting admins use to turn off AI Assistant.
    @{ Sub = '';          Name = 'bEnableGentech';                     Value = 0 }
    @{ Sub = 'cIPM';      Name = 'bShowMsgAtLaunch';                   Value = 0 }  # no messages at launch
    @{ Sub = 'cIPM';      Name = 'bDontShowMsgWhenViewingDoc';         Value = 0 }  # no messages or "Start Free Trial" in documents
    @{ Sub = 'cServices'; Name = 'bTogglePDFOwnershipToasts';          Value = 1 }  # no "make this your PDF app" pop-up
    @{ Sub = 'cServices'; Name = 'bToggleNotifications';               Value = 1 }  # no in-app notifications
    @{ Sub = 'cServices'; Name = 'bToggleNotificationToasts';          Value = 1 }  # no Windows notifications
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
        $Host.UI.RawUI.WindowTitle = 'OOBE-Adobe Quiet - Adobe without the ads and pop-ups'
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
    Seg '  OOBE-Adobe Quiet' Cyan
    Seg '   Adobe without the ads and pop-ups' White
    $v = 'v' + $script:QQ.Version + '  '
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
#  Run screen: a step checklist
# ============================================================================

function New-Step([string]$Name) { return @{ Name = $Name; State = 'pending'; Detail = '' } }

function Set-Step($Step, [string]$State, $Detail = $null) {
    $Step.State = $State
    if ($null -ne $Detail) { $Step.Detail = [string]$Detail }
    if ($script:Silent) { return }
    Show-RunScreen
}

function Write-StepLines($Steps) {
    foreach ($s in $Steps) {
        $tag = '    '; $c = [ConsoleColor]::DarkGray; $nc = [ConsoleColor]::DarkGray
        if ($s.State -eq 'ok') { $tag = ' OK '; $c = [ConsoleColor]::Green; $nc = [ConsoleColor]::Gray }
        elseif ($s.State -eq 'run') { $tag = ' >> '; $c = [ConsoleColor]::Cyan; $nc = [ConsoleColor]::White }
        elseif ($s.State -eq 'fail') { $tag = 'FAIL'; $c = [ConsoleColor]::Red; $nc = [ConsoleColor]::White }
        elseif ($s.State -eq 'warn') { $tag = 'NOTE'; $c = [ConsoleColor]::Yellow; $nc = [ConsoleColor]::Gray }
        elseif ($s.State -eq 'skip') { $tag = ' -- ' }
        Seg '  [' DarkGray; Seg $tag $c; Seg '] ' DarkGray
        Seg ($s.Name.PadRight(30)) $nc
        $w = $script:FW - 40
        $first = $true
        foreach ($line in (Split-Text $s.Detail $w)) {
            if (-not $first) { Seg (' ' * 39) }
            Seg $line DarkGray
            Eol
            $first = $false
        }
    }
}

function Write-PlainRun {
    if ($null -eq $script:PlainSeen) { $script:PlainSeen = @{} }
    foreach ($s in $script:Run.Steps) {
        $sig = $s.State + '|' + $s.Detail
        if ($s.State -ne 'pending' -and $s.State -ne 'run' -and $script:PlainSeen[$s.Name] -ne $sig) {
            $script:PlainSeen[$s.Name] = $sig
            Write-Host ('[{0,-4}] {1}  {2}' -f $s.State.ToUpper(), $s.Name, $s.Detail)
        }
    }
}

function Show-RunScreen {
    if ($script:UiPlain) { Write-PlainRun; return }
    Start-Frame 'run'
    Show-Banner
    Seg ('  ' + $script:Run.Title) White; Eol
    Eol
    Write-StepLines $script:Run.Steps
    Complete-Frame
}

# ============================================================================
#  Registry helpers
# ============================================================================

function Close-Key($Key) { if ($null -ne $Key) { try { $Key.Close() } catch { } } }

# HKLM in the 64-bit view (also from 32-bit PowerShell).
function Open-HklmBase {
    $view = [Microsoft.Win32.RegistryView]::Default
    if ([Environment]::Is64BitOperatingSystem) { $view = [Microsoft.Win32.RegistryView]::Registry64 }
    return [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, $view)
}

# Read all values of an HKLM key. Returns $null when the key is missing.
function Get-RegValues([string]$SubKey) {
    $base = $null
    $key = $null
    try {
        $base = Open-HklmBase
        $key = $base.OpenSubKey($SubKey)
        if ($null -eq $key) { return $null }
        $h = @{}
        foreach ($name in $key.GetValueNames()) { $h[$name] = $key.GetValue($name) }
        return $h
    } catch {
        return $null
    } finally {
        Close-Key $key
        Close-Key $base
    }
}

# reg.exe, for loading other accounts' settings files. True when it worked.
function Invoke-Reg([string[]]$RegArgs) {
    $ErrorActionPreference = 'Continue'
    $exe = Join-Path $env:SystemRoot 'System32\reg.exe'
    $null = & $exe @RegArgs 2>&1
    return ($LASTEXITCODE -eq 0)
}

# The lists this keeps of what it changed (REG_MULTI_SZ values under StateKey).
function Read-StateList($Root, [string]$Name) {
    $list = New-Object System.Collections.Generic.List[string]
    $k = $null
    try {
        $k = $Root.OpenSubKey($script:QQ.StateKey)
        if ($k) {
            foreach ($v in @($k.GetValue($Name))) {
                if ($v -and -not $list.Contains([string]$v)) { $list.Add([string]$v) }
            }
        }
    } catch { } finally { Close-Key $k }
    return , $list
}

function Write-StateList($Root, [string]$Name, $List) {
    $k = $null
    try {
        $k = $Root.CreateSubKey($script:QQ.StateKey)
        if ($List.Count -gt 0) { $k.SetValue($Name, [string[]]$List.ToArray(), [Microsoft.Win32.RegistryValueKind]::MultiString) }
        else { $k.DeleteValue($Name, $false) }
    } finally { Close-Key $k }
}

# Delete the state key when nothing is left in it (and its parent when that is empty too).
function Remove-EmptyState($Root) {
    foreach ($path in @($script:QQ.StateKey, 'Software\OOBE-Adobe')) {
        $k = $null
        $empty = $false
        try {
            $k = $Root.OpenSubKey($path)
            $empty = ($null -ne $k -and $k.SubKeyCount -eq 0 -and $k.ValueCount -eq 0)
        } catch { } finally { Close-Key $k }
        if ($empty) { try { $Root.DeleteSubKey($path, $false) } catch { } }
    }
}

# ============================================================================
#  Part 1: Creative Cloud at startup
#  Task Manager's Startup apps switch: a 12-byte value under StartupApproved whose
#  first byte is odd when the entry is turned off. The Run entry itself is untouched.
# ============================================================================

function Test-StartupOff($Value) {
    if ($Value -is [byte[]] -and $Value.Length -gt 0) { return (($Value[0] -band 1) -eq 1) }
    return $false
}

function New-StartupOffBytes {
    $b = New-Object byte[] 12
    $b[0] = 3
    [Array]::Copy([BitConverter]::GetBytes([DateTime]::UtcNow.ToFileTimeUtc()), 0, $b, 4, 8)
    return , $b
}

# Adobe entries in a Run key. Updaters and Adobe Genuine Service are left alone.
function Get-AdobeRunNames($Root, [string]$RunPath) {
    $names = New-Object System.Collections.Generic.List[string]
    $k = $null
    try {
        $k = $Root.OpenSubKey($RunPath)
        if ($k) {
            foreach ($n in $k.GetValueNames()) {
                if (-not $n) { continue }
                $d = [string]$k.GetValue($n)
                $hit = ($n -match '(?i)adobe|acrobat|creative cloud|ccxprocess|coresync') -or ($d -match '(?i)\\adobe\\|acrobat|creative cloud|ccxprocess|coresync')
                $keep = ($n -match '(?i)genuine|adobegc|adobearm|updat') -or ($d -match '(?i)genuine|adobegc|adobearm|updat')
                if ($hit -and -not $keep -and -not $names.Contains($n)) { $names.Add($n) }
            }
        }
    } catch { } finally { Close-Key $k }
    return , $names
}

# $Pairs: @{ Run = <Run key>; Approved = <StartupApproved subkey>; Always = <names to turn off
# even before they exist> }. Off ($On false) puts back only what this turned off.
function Set-StartupQuiet($Root, [object[]]$Pairs, [bool]$On) {
    $res = @{ Off = @(); Ready = $false; Back = 0; Failed = '' }
    $state = Read-StateList $Root 'Startup'
    $changed = $false
    foreach ($p in $Pairs) {
        $ak = $null
        try {
            $ak = $Root.CreateSubKey($script:QQ.Approved + '\' + $p.Approved)
            if ($On) {
                $present = Get-AdobeRunNames $Root $p.Run
                $want = New-Object System.Collections.Generic.List[string]
                foreach ($n in $present) { $want.Add($n) }
                foreach ($n in $p.Always) { if (-not $want.Contains($n)) { $want.Add($n) } }
                foreach ($n in $want) {
                    if (-not (Test-StartupOff $ak.GetValue($n))) {
                        $ak.SetValue($n, (New-StartupOffBytes), [Microsoft.Win32.RegistryValueKind]::Binary)
                        $entry = $p.Approved + '\' + $n
                        if (-not $state.Contains($entry)) { $state.Add($entry); $changed = $true }
                    }
                    if ($present.Contains($n)) { if ($res.Off -notcontains $n) { $res.Off += $n } } else { $res.Ready = $true }
                }
            } else {
                foreach ($entry in $state.ToArray()) {
                    $cut = $entry.IndexOf('\')
                    if ($cut -lt 1 -or $entry.Substring(0, $cut) -ne $p.Approved) { continue }
                    $ak.DeleteValue($entry.Substring($cut + 1), $false)
                    $null = $state.Remove($entry)
                    $changed = $true
                    $res.Back++
                }
            }
        } catch {
            $res.Failed = $_.Exception.Message
        } finally { Close-Key $ak }
    }
    if ($changed) { Write-StateList $Root 'Startup' $state }
    return $res
}

function Set-MachineStartupQuiet([bool]$On) {
    $hk = Open-HklmBase
    try {
        $pairs = @(
            @{ Run = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Run';             Approved = 'Run';   Always = @($script:QQ.CcRunName) }
            @{ Run = 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Approved = 'Run32'; Always = @($script:QQ.CcRunName) }
        )
        return (Set-StartupQuiet $hk $pairs $On)
    } finally { Close-Key $hk }
}

# ============================================================================
#  Part 2: Windows notifications from Adobe apps
#  Settings > System > Notifications writes Enabled = 0 under Notifications\Settings\<app id>.
# ============================================================================

# App ids (PackageFamilyName!AppId) of Adobe's Microsoft Store / MSIX packages: Lightroom,
# Adobe's notification client and others.
function Get-AdobeAppIds([bool]$AllUsers) {
    $ids = New-Object System.Collections.Generic.List[string]
    $pk = @()
    try {
        if ($AllUsers) { $pk = @(Get-AppxPackage -AllUsers -ErrorAction Stop) } else { $pk = @(Get-AppxPackage -ErrorAction Stop) }
    } catch { }
    foreach ($p in $pk) {
        if (-not (([string]$p.Name -match '(?i)adobe') -or ([string]$p.Publisher -match '(?i)adobe'))) { continue }
        try {
            $man = Join-Path ([string]$p.InstallLocation) 'AppxManifest.xml'
            if (-not (Test-Path -LiteralPath $man)) { continue }
            [xml]$x = Get-Content -LiteralPath $man -Raw -ErrorAction Stop
            foreach ($app in @($x.Package.Applications.Application)) {
                if ($null -eq $app -or -not $app.Id) { continue }
                $id = [string]$p.PackageFamilyName + '!' + [string]$app.Id
                if (-not $ids.Contains($id)) { $ids.Add($id) }
            }
        } catch { }
    }
    return , $ids.ToArray()
}

function Set-NotificationsQuiet($Root, [string[]]$AppIds, [bool]$On) {
    $res = @{ Ids = @(); Back = 0; Failed = '' }
    $state = Read-StateList $Root 'Notifications'
    $changed = $false
    try {
        if ($On) {
            $ids = New-Object System.Collections.Generic.List[string]
            foreach ($id in $AppIds) { if ($id -and -not $ids.Contains($id)) { $ids.Add($id) } }
            # Apps that already showed a notification have a key, whatever kind of app they are.
            $base = $Root.OpenSubKey($script:QQ.Toasts)
            if ($base) {
                try {
                    foreach ($n in $base.GetSubKeyNames()) { if ($n -match '(?i)adobe|acrobat' -and -not $ids.Contains($n)) { $ids.Add($n) } }
                } finally { Close-Key $base }
            }
            foreach ($id in $ids) {
                if ($id.Contains('\')) { continue }
                $k = $null
                try {
                    $k = $Root.CreateSubKey($script:QQ.Toasts + '\' + $id)
                    $cur = $k.GetValue('Enabled')
                    if ($null -eq $cur -or [int]$cur -ne 0) {
                        $k.SetValue('Enabled', 0, [Microsoft.Win32.RegistryValueKind]::DWord)
                        if (-not $state.Contains($id)) { $state.Add($id); $changed = $true }
                    }
                    $res.Ids += $id
                } finally { Close-Key $k }
            }
        } else {
            foreach ($id in $state.ToArray()) {
                $k = $null
                try {
                    $k = $Root.OpenSubKey($script:QQ.Toasts + '\' + $id, $true)
                    if ($k) { $k.DeleteValue('Enabled', $false) }
                } finally { Close-Key $k }
                $null = $state.Remove($id)
                $changed = $true
                $res.Back++
            }
        }
    } catch { $res.Failed = $_.Exception.Message }
    if ($changed) { Write-StateList $Root 'Notifications' $state }
    return $res
}

# ============================================================================
#  Part 3: Acrobat and Reader policies (HKLM)
# ============================================================================

function Get-PolicyKeyPaths {
    $out = @()
    foreach ($base in @('SOFTWARE\Policies\Adobe', 'SOFTWARE\WOW6432Node\Policies\Adobe')) {
        foreach ($prod in @('Acrobat Reader', 'Adobe Acrobat')) { $out += ($base + '\' + $prod + '\DC\FeatureLockDown') }
    }
    return , $out
}

# Delete cIPM, cServices, FeatureLockDown, DC, the product and Adobe keys when they are empty.
function Remove-EmptyPolicyKeys($Hk, [string]$Path) {
    $chain = @(($Path + '\cIPM'), ($Path + '\cServices'), $Path)
    $p = $Path
    for ($i = 0; $i -lt 3; $i++) { $p = $p.Substring(0, $p.LastIndexOf('\')); $chain += $p }
    foreach ($c in $chain) {
        $k = $null
        $empty = $false
        try {
            $k = $Hk.OpenSubKey($c)
            $empty = ($null -ne $k -and $k.SubKeyCount -eq 0 -and $k.ValueCount -eq 0)
        } catch { } finally { Close-Key $k }
        if ($empty) { try { $Hk.DeleteSubKey($c, $false) } catch { } }
    }
}

function Set-AcrobatQuiet([bool]$On) {
    $res = @{ Failed = '' }
    $hk = $null
    try {
        $hk = Open-HklmBase
        foreach ($path in (Get-PolicyKeyPaths)) {
            foreach ($p in $script:AcrobatPolicies) {
                $kp = $path
                if ($p.Sub) { $kp = $path + '\' + $p.Sub }
                $k = $null
                try {
                    if ($On) {
                        $k = $hk.CreateSubKey($kp)
                        $k.SetValue($p.Name, [int]$p.Value, [Microsoft.Win32.RegistryValueKind]::DWord)
                    } else {
                        $k = $hk.OpenSubKey($kp, $true)
                        if ($k) { $k.DeleteValue($p.Name, $false) }
                    }
                } finally { Close-Key $k }
            }
            if (-not $On) { Remove-EmptyPolicyKeys $hk $path }
        }
    } catch {
        $res.Failed = $_.Exception.Message
    } finally { Close-Key $hk }
    return $res
}

# ============================================================================
#  Part 4: "Creative Cloud Files" in File Explorer's left-hand list
#  Cloud folders are pinned there by System.IsPinnedToNameSpaceTree = 1 on their CLSID.
# ============================================================================

function Set-ExplorerQuiet($Root, $Classes, [string]$Prefix, [bool]$On) {
    $res = @{ Hidden = 0; Back = 0; Failed = '' }
    if ($null -eq $Classes) { return $res }
    $state = Read-StateList $Root 'Explorer'
    $changed = $false
    try {
        if ($On) {
            $ids = @()
            $ns = $Root.OpenSubKey($script:QQ.NameSpace)
            if ($ns) { try { $ids = $ns.GetSubKeyNames() } finally { Close-Key $ns } }
            foreach ($id in $ids) {
                $name = ''
                $nk = $null
                try { $nk = $Root.OpenSubKey($script:QQ.NameSpace + '\' + $id); if ($nk) { $name = [string]$nk.GetValue('') } } finally { Close-Key $nk }
                $ck = $null
                try {
                    # Only folders registered for this account (as cloud folders are).
                    $ck = $Classes.OpenSubKey($Prefix + 'CLSID\' + $id, $true)
                    if ($null -eq $ck) { continue }
                    if (-not $name) { $name = [string]$ck.GetValue('') }
                    if ($name -notmatch '(?i)creative cloud') { continue }
                    $cur = $ck.GetValue('System.IsPinnedToNameSpaceTree')
                    if ($null -ne $cur -and [int]$cur -ne 0) {
                        $ck.SetValue('System.IsPinnedToNameSpaceTree', 0, [Microsoft.Win32.RegistryValueKind]::DWord)
                        if (-not $state.Contains($id)) { $state.Add($id); $changed = $true }
                    }
                    if ($state.Contains($id)) { $res.Hidden++ }
                } finally { Close-Key $ck }
            }
        } else {
            foreach ($id in $state.ToArray()) {
                $ck = $null
                try {
                    $ck = $Classes.OpenSubKey($Prefix + 'CLSID\' + $id, $true)
                    if ($ck) { $ck.SetValue('System.IsPinnedToNameSpaceTree', 1, [Microsoft.Win32.RegistryValueKind]::DWord) }
                } finally { Close-Key $ck }
                $null = $state.Remove($id)
                $changed = $true
                $res.Back++
            }
        }
    } catch { $res.Failed = $_.Exception.Message }
    if ($changed) { Write-StateList $Root 'Explorer' $state }
    return $res
}

# ============================================================================
#  Accounts: this PC's Windows accounts and the Default profile (accounts made later)
# ============================================================================

function Get-Accounts([bool]$LoadedOnly) {
    $out = @()
    $hk = $null
    $pl = $null
    try {
        $hk = Open-HklmBase
        $pl = $hk.OpenSubKey('SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList')
        if ($pl) {
            foreach ($sid in $pl.GetSubKeyNames()) {
                if ($sid -notmatch '^S-1-(5-21|12-1)-[0-9-]+$') { continue }
                $path = ''
                $k = $null
                try { $k = $pl.OpenSubKey($sid); if ($k) { $path = [Environment]::ExpandEnvironmentVariables([string]$k.GetValue('ProfileImagePath')) } } finally { Close-Key $k }
                if (-not $path) { continue }
                $leaf = Split-Path -Leaf $path
                if ($leaf -like 'defaultuser*') { continue }
                $loaded = $false
                $u = $null
                try { $u = [Microsoft.Win32.Registry]::Users.OpenSubKey($sid); $loaded = ($null -ne $u) } catch { } finally { Close-Key $u }
                if ($LoadedOnly -and -not $loaded) { continue }
                if (-not $loaded -and -not (Test-Path -LiteralPath (Join-Path $path 'NTUSER.DAT'))) { continue }
                $out += @{ Kind = 'user'; Sid = $sid; Path = $path; Name = $leaf }
            }
            if (-not $LoadedOnly) {
                $def = [Environment]::ExpandEnvironmentVariables([string]$pl.GetValue('Default'))
                if ($def -and (Test-Path -LiteralPath (Join-Path $def 'NTUSER.DAT'))) {
                    $out += @{ Kind = 'default'; Sid = ''; Path = $def; Name = 'accounts made later' }
                }
            }
        }
    } catch { } finally {
        Close-Key $pl
        Close-Key $hk
    }
    return , $out
}

# Opens an account's registry: its own settings (Root) and its own file types and folders
# (Classes, with Prefix in front of CLSID). Signed-in accounts are already loaded; the
# others are loaded from their files for a moment.
function Open-AccountHive($A, [int]$N) {
    $h = @{ Root = $null; Classes = $null; Prefix = ''; Unload = @(); Current = $false }
    $users = [Microsoft.Win32.Registry]::Users
    if ($A.Kind -eq 'current') {
        $h.Current = $true
        $h.Root = [Microsoft.Win32.Registry]::CurrentUser
        $h.Classes = $h.Root
        $h.Prefix = 'Software\Classes\'
        return $h
    }
    if ($A.Sid) {
        $h.Root = $users.OpenSubKey($A.Sid, $true)
        if ($h.Root) {
            $h.Classes = $users.OpenSubKey($A.Sid + '_Classes', $true)
            return $h
        }
    }
    $mount = 'OOBE-Quiet-' + $PID + '-' + $N
    if (-not (Invoke-Reg @('load', ('HKU\' + $mount), (Join-Path $A.Path 'NTUSER.DAT')))) {
        throw 'its settings file could not be opened'
    }
    $h.Unload += $mount
    $h.Root = $users.OpenSubKey($mount, $true)
    $uc = Join-Path $A.Path 'AppData\Local\Microsoft\Windows\UsrClass.dat'
    if ($A.Kind -eq 'user' -and (Test-Path -LiteralPath $uc)) {
        if (Invoke-Reg @('load', ('HKU\' + $mount + '_Classes'), $uc)) {
            $h.Unload += ($mount + '_Classes')
            $h.Classes = $users.OpenSubKey($mount + '_Classes', $true)
        }
    }
    if ($null -eq $h.Root) { Close-AccountHive $h; throw 'its settings could not be read' }
    return $h
}

function Close-AccountHive($H) {
    if (-not $H.Current) {
        Close-Key $H.Classes
        Close-Key $H.Root
    }
    if ($H.Unload.Count -gt 0) {
        [GC]::Collect()
        [GC]::WaitForPendingFinalizers()
        foreach ($m in @($H.Unload | Sort-Object -Descending)) {
            for ($i = 0; $i -lt 6; $i++) {
                if (Invoke-Reg @('unload', ('HKU\' + $m))) { break }
                Start-Sleep -Milliseconds 500
                [GC]::Collect()
            }
        }
    }
}

# The per-account parts for one account.
function Invoke-AccountParts($H, [hashtable]$On, [string[]]$AppIds) {
    $pairs = @(@{ Run = 'Software\Microsoft\Windows\CurrentVersion\Run'; Approved = 'Run'; Always = @($script:QQ.CcRunName) })
    $r = @{}
    $r.Startup = Set-StartupQuiet $H.Root $pairs ([bool]$On.Startup)
    $r.Notifications = Set-NotificationsQuiet $H.Root $AppIds ([bool]$On.Notifications)
    $r.Explorer = Set-ExplorerQuiet $H.Root $H.Classes $H.Prefix ([bool]$On.Explorer)
    $k = $null
    try {
        if ($On.Startup -or $On.Notifications -or $On.Explorer) {
            $k = $H.Root.CreateSubKey($script:QQ.StateKey)
            $k.SetValue('Applied', (Get-Date).ToString('yyyy-MM-dd HH:mm'), [Microsoft.Win32.RegistryValueKind]::String)
        } else {
            $k = $H.Root.OpenSubKey($script:QQ.StateKey, $true)
            if ($k) { $k.DeleteValue('Applied', $false) }
        }
    } catch { } finally { Close-Key $k }
    Remove-EmptyState $H.Root
    return $r
}

# ============================================================================
#  Part 5: the sign-in task
#  Runs as SYSTEM (no window) a minute after anyone signs in, and applies the saved ticks
#  to the machine and to the accounts that are signed in. It never loads the settings
#  files of accounts that are not signed in, so it cannot get in the way of a sign-in.
# ============================================================================

function Get-TaskDir { return (Join-Path $env:ProgramFiles 'OOBE-Adobe') }

function Get-RecheckTask {
    try {
        $svc = New-Object -ComObject 'Schedule.Service'
        $svc.Connect()
        return $svc.GetFolder('\').GetTask($script:QQ.TaskName)
    } catch {
        return $null
    }
}

# This script's text: from its own file, or downloaded again after irm | iex.
function Get-ScriptText {
    if ($script:SelfPath -and $script:SelfPath -match '\.ps1$' -and (Test-Path -LiteralPath $script:SelfPath)) {
        $t = [IO.File]::ReadAllText($script:SelfPath)
        if ($t -match 'function Start-AdobeQuiet') { return $t }
    }
    $wc = New-Object Net.WebClient
    $wc.Headers['User-Agent'] = 'OOBE-Adobe-Quiet/' + $script:QQ.Version
    $t = $wc.DownloadString($script:QQ.RawUrl)
    if ($t -notmatch 'function Start-AdobeQuiet') { throw 'the downloaded copy did not look right' }
    return $t
}

function Register-RecheckTask([string]$ScriptPath) {
    $svc = New-Object -ComObject 'Schedule.Service'
    $svc.Connect()
    $folder = $svc.GetFolder('\')
    try { $folder.DeleteTask($script:QQ.TaskName, 0) } catch { }
    $td = $svc.NewTask(0)
    $td.RegistrationInfo.Description = 'Created by OOBE-Adobe Quiet: a minute after each sign-in, keeps Adobe ads and pop-ups turned off. To remove it, run the script again and choose Undo everything.'
    $td.Settings.Enabled = $true
    $td.Settings.DisallowStartIfOnBatteries = $false
    $td.Settings.StopIfGoingOnBatteries = $false
    $td.Settings.ExecutionTimeLimit = 'PT15M'
    $td.Settings.MultipleInstances = 2
    $trig = $td.Triggers.Create(9)
    $trig.Delay = 'PT1M'
    $td.Principal.RunLevel = 1
    $act = $td.Actions.Create(0)
    $act.Path = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $act.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $ScriptPath + '" -Recheck'
    $null = $folder.RegisterTaskDefinition($script:QQ.TaskName, $td, 6, 'SYSTEM', $null, 5)
}

function Set-RecheckQuiet([bool]$On) {
    $dir = Get-TaskDir
    $file = Join-Path $dir 'adobe-quiet.ps1'
    if ($On) {
        $text = $null
        try { $text = Get-ScriptText } catch { return @{ Ok = $false; Text = 'no copy of this script for the task (' + $_.Exception.Message + ')' } }
        try {
            # Program Files: only administrators can change what the SYSTEM task runs.
            if (-not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Path $dir -Force }
            if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
            [IO.File]::WriteAllText($file, $text, (New-Object Text.UTF8Encoding($false)))
            Register-RecheckTask $file
            return @{ Ok = $true; Text = 'runs a minute after each sign-in, without a window' }
        } catch {
            return @{ Ok = $false; Text = $_.Exception.Message }
        }
    }
    try {
        $svc = New-Object -ComObject 'Schedule.Service'
        $svc.Connect()
        $svc.GetFolder('\').DeleteTask($script:QQ.TaskName, 0)
    } catch { }
    if (Test-Path -LiteralPath $dir) { try { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop } catch { } }
    return @{ Ok = $true; Text = 'removed' }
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

function Get-AdobeInventory([string[]]$AppIds) {
    $names = New-Object System.Collections.Generic.List[string]
    $cc = Get-CcInstall
    if ($cc) { $names.Add(('Creative Cloud app ' + $cc.Version).Trim()) }
    $hk = $null
    try {
        $hk = Open-HklmBase
        foreach ($root in @('SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')) {
            $u = $hk.OpenSubKey($root)
            if ($null -eq $u) { continue }
            try {
                foreach ($sub in $u.GetSubKeyNames()) {
                    $k = $null
                    try {
                        $k = $u.OpenSubKey($sub)
                        if ($null -eq $k) { continue }
                        $dn = ([string]$k.GetValue('DisplayName')).Trim()
                        if ($dn -match '^Adobe (Acrobat|Lightroom|Photoshop|Illustrator|Premiere|InDesign|After Effects|Bridge)' -and -not $names.Contains($dn)) { $names.Add($dn) }
                    } finally { Close-Key $k }
                }
            } finally { Close-Key $u }
        }
    } catch { } finally { Close-Key $hk }
    foreach ($id in $AppIds) {
        if ($id -like 'AdobeSystemsIncorporated.AdobeLightroom_*' -and -not $names.Contains('Lightroom (Microsoft Store)')) { $names.Add('Lightroom (Microsoft Store)') }
    }
    return , $names.ToArray()
}

function Get-MachineState {
    $st = @{ Parts = @(); Applied = '' }
    $v = Get-RegValues $script:QQ.StateKey
    if ($v) {
        $st.Parts = @(@($v['Parts']) | Where-Object { $_ })
        $st.Applied = [string]$v['Applied']
    }
    return $st
}

function Save-MachineState([string[]]$Parts, [bool]$IsRecheck) {
    $hk = $null
    $k = $null
    try {
        $hk = Open-HklmBase
        $k = $hk.CreateSubKey($script:QQ.StateKey)
        $now = (Get-Date).ToString('yyyy-MM-dd HH:mm')
        if ($IsRecheck) {
            $k.SetValue('Checked', $now, [Microsoft.Win32.RegistryValueKind]::String)
        } elseif ($Parts.Count -gt 0) {
            $k.SetValue('Parts', [string[]]$Parts, [Microsoft.Win32.RegistryValueKind]::MultiString)
            $k.SetValue('Applied', $now, [Microsoft.Win32.RegistryValueKind]::String)
            $k.SetValue('Version', $script:QQ.Version, [Microsoft.Win32.RegistryValueKind]::String)
        } else {
            foreach ($n in @('Parts', 'Applied', 'Version', 'Checked')) { $k.DeleteValue($n, $false) }
        }
        Close-Key $k
        $k = $null
        Remove-EmptyState $hk
    } catch { } finally {
        Close-Key $k
        Close-Key $hk
    }
}

function Get-UserApplied {
    $k = $null
    try {
        $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:QQ.StateKey)
        if ($k) { return [string]$k.GetValue('Applied') }
    } catch { } finally { Close-Key $k }
    return ''
}

function Get-QuietInfo([bool]$LoadedOnly) {
    $s = @{}
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $s.User = $id.Name
    $s.IsSystem = $id.IsSystem
    $s.IsAdmin = (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $s.AppIds = Get-AdobeAppIds $s.IsAdmin
    $s.Adobe = Get-AdobeInventory $s.AppIds
    $s.State = Get-MachineState
    if ($s.IsAdmin) {
        $s.Accounts = Get-Accounts $LoadedOnly
        $s.Applied = $s.State.Applied
        $s.TaskOn = ($null -ne (Get-RecheckTask))
    } else {
        $s.Accounts = @(@{ Kind = 'current'; Sid = ''; Path = ''; Name = $env:USERNAME })
        $s.Applied = Get-UserApplied
        $s.TaskOn = $false
    }
    return $s
}

# ============================================================================
#  Doing it
# ============================================================================

function Get-PartKeys { return @('Startup', 'Notifications', 'Acrobat', 'Explorer', 'Recheck') }

function Get-AllOff {
    $on = @{}
    foreach ($p in (Get-PartKeys)) { $on[$p] = $false }
    return $on
}

function Get-DefaultTicks {
    $t = @{}
    $st = $script:Sys.State
    foreach ($d in $script:PartDefs) {
        if ($script:Sys.IsAdmin -and $st.Parts.Count -gt 0) { $t[$d.Key] = ($st.Parts -contains $d.Key) }
        else { $t[$d.Key] = $true }
        if ($d.Machine -and -not $script:Sys.IsAdmin) { $t[$d.Key] = $false }
    }
    foreach ($x in @($script:Opt.Skip)) {
        foreach ($part in ([string]$x -split '[,;\s]+')) {
            if (-not $part) { continue }
            $hit = $false
            foreach ($d in $script:PartDefs) { if ($d.Key -eq $part) { $t[$d.Key] = $false; $hit = $true } }
            if (-not $hit) { throw ('Unknown -Skip "' + $part + '". Use: ' + ((Get-PartKeys) -join ', ')) }
        }
    }
    return $t
}

function Get-TickedOn {
    $on = @{}
    foreach ($d in $script:PartDefs) { $on[$d.Key] = ([bool]$script:Ticks[$d.Key] -and -not ($d.Machine -and -not $script:Sys.IsAdmin)) }
    return $on
}

function Join-Names($Names, [int]$Max) {
    $a = @($Names)
    if ($a.Count -le $Max) { return ($a -join ', ') }
    return ((@($a | Select-Object -First $Max)) -join ', ') + ' and ' + ($a.Count - $Max) + ' more'
}

function Get-Plural([int]$N, [string]$One, [string]$Many) {
    if ($N -eq 1) { return ('1 ' + $One) }
    return ([string]$N + ' ' + $Many)
}

# Applies $On (part -> bool). A part that is off is put back the way it was, as far as
# this changed it. All off = undo everything. Returns a result for Show-Result.
function Invoke-Quiet([hashtable]$On, [bool]$IsRecheck) {
    $sys = $script:Sys
    $admin = $sys.IsAdmin
    $undoAll = -not ($On.Values -contains $true)
    $wasParts = @($sys.State.Parts)

    $st = @{}
    $st.Startup = New-Step 'Creative Cloud at startup'
    $st.Notifications = New-Step 'Adobe pop-up notifications'
    $st.Acrobat = New-Step 'Acrobat and Reader'
    $st.Explorer = New-Step 'File Explorer'
    $st.Recheck = New-Step 'Check at every sign-in'
    $title = 'Turning off Adobe''s ads, offers and pop-ups'
    if ($undoAll) { $title = 'Putting Adobe back the way it was' }
    $script:Run = @{ Title = $title; Steps = @($st.Startup, $st.Notifications, $st.Acrobat, $st.Explorer, $st.Recheck) }
    $script:PlainSeen = @{}
    if (-not $script:UiPlain -and -not $script:Silent) { Reset-Frame }

    # This PC: Creative Cloud's own startup entry and the Acrobat policies.
    $mStart = $null
    if ($admin) {
        Set-Step $st.Startup 'run' 'this PC'
        $mStart = Set-MachineStartupQuiet ([bool]$On.Startup)
    }
    if ($On.Acrobat) {
        Set-Step $st.Acrobat 'run'
        $a = Set-AcrobatQuiet $true
        if ($a.Failed) { Set-Step $st.Acrobat 'fail' $a.Failed }
        else {
            $txt = [string]$script:AcrobatPolicies.Count + ' of Adobe''s own policies set'
            if (-not (@($sys.Adobe) -match 'Acrobat')) { $txt += '; ready for when Acrobat or Reader is installed' }
            Set-Step $st.Acrobat 'ok' $txt
        }
    } elseif ($admin -and $wasParts -contains 'Acrobat') {
        Set-Step $st.Acrobat 'run'
        $a = Set-AcrobatQuiet $false
        if ($a.Failed) { Set-Step $st.Acrobat 'fail' $a.Failed } else { Set-Step $st.Acrobat 'ok' 'policies removed, back to normal' }
    } elseif (-not $admin) {
        Set-Step $st.Acrobat 'skip' 'needs an administrator'
    } else {
        Set-Step $st.Acrobat 'skip' 'not ticked'
    }

    # Each account.
    $agg = @{ Off = @(); Ready = $false; StartBack = 0; NotifIds = @(); NotifAccounts = 0; NotifBack = 0; Hidden = 0; ExpBack = 0; Errors = @(); Done = 0 }
    $n = 0
    foreach ($acc in $sys.Accounts) {
        $n++
        $who = 'account ' + $n + ' of ' + @($sys.Accounts).Count + ': ' + $acc.Name
        Set-Step $st.Notifications 'run' $who
        $h = $null
        try {
            $h = Open-AccountHive $acc $n
        } catch {
            $agg.Errors += ($acc.Name + ' skipped: ' + $_.Exception.Message)
            continue
        }
        try {
            $r = Invoke-AccountParts $h $On $sys.AppIds
            $agg.Done++
            foreach ($x in $r.Startup.Off) { if ($agg.Off -notcontains $x) { $agg.Off += $x } }
            if ($r.Startup.Ready) { $agg.Ready = $true }
            $agg.StartBack += $r.Startup.Back
            if (@($r.Notifications.Ids).Count -gt 0 -and $acc.Kind -ne 'default') { $agg.NotifAccounts++ }
            foreach ($x in $r.Notifications.Ids) { if ($agg.NotifIds -notcontains $x) { $agg.NotifIds += $x } }
            $agg.NotifBack += $r.Notifications.Back
            $agg.Hidden += $r.Explorer.Hidden
            $agg.ExpBack += $r.Explorer.Back
            foreach ($f in @($r.Startup.Failed, $r.Notifications.Failed, $r.Explorer.Failed)) {
                if ($f) { $agg.Errors += ($acc.Name + ': ' + $f) }
            }
        } catch {
            $agg.Errors += ($acc.Name + ': ' + $_.Exception.Message)
        } finally {
            Close-AccountHive $h
        }
    }
    $errText = ''
    if ($agg.Errors.Count -gt 0) { $errText = ' (' + ($agg.Errors -join '; ') + ')' }
    $later = 'run this again once the Adobe apps are installed'
    if ($On.Recheck) { $later = 'the sign-in check takes care of it later' }

    # Startup
    if ($On.Startup) {
        $off = @($agg.Off)
        if ($mStart) { foreach ($x in $mStart.Off) { if ($off -notcontains $x) { $off += $x } } }
        $ready = ($agg.Ready -or ($mStart -and $mStart.Ready))
        if ($mStart -and $mStart.Failed) { Set-Step $st.Startup 'fail' $mStart.Failed }
        elseif (-not $admin) { Set-Step $st.Startup 'warn' ('done for ' + $env:USERNAME + ' only; Creative Cloud''s own startup entry needs an administrator') }
        elseif ($off.Count -gt 0) { Set-Step $st.Startup 'ok' ('off: ' + (Join-Names $off 4)) }
        elseif ($ready) { Set-Step $st.Startup 'ok' 'ready: it will not start with Windows once it is installed' }
        else { Set-Step $st.Startup 'ok' 'nothing starts with Windows' }
    } else {
        $back = $agg.StartBack
        if ($mStart) { $back += $mStart.Back }
        if ($back -gt 0) { Set-Step $st.Startup 'ok' 'starts with Windows again' } else { Set-Step $st.Startup 'skip' 'not ticked' }
    }

    # Notifications
    $state = 'ok'
    if ($agg.Errors.Count -gt 0) { $state = 'warn' }
    if ($On.Notifications) {
        $ids = @($agg.NotifIds).Count
        if ($ids -gt 0) {
            $txt = 'off for ' + (Get-Plural $ids 'Adobe app' 'Adobe apps')
            if ($agg.NotifAccounts -gt 0) { $txt += ' in ' + (Get-Plural $agg.NotifAccounts 'account' 'accounts') }
            else { $txt += ' for accounts made later' }
            Set-Step $st.Notifications $state ($txt + $errText)
        } else {
            Set-Step $st.Notifications $state ('no Adobe apps with notifications yet; ' + $later + $errText)
        }
    } else {
        if ($agg.NotifBack -gt 0) { Set-Step $st.Notifications $state ('back on' + $errText) } else { Set-Step $st.Notifications 'skip' ('not ticked' + $errText) }
    }

    # File Explorer
    if ($On.Explorer) {
        if ($agg.Hidden -gt 0) { Set-Step $st.Explorer $state ('hidden in ' + (Get-Plural $agg.Hidden 'account' 'accounts') + '; shows after the next sign-in' + $errText) }
        else { Set-Step $st.Explorer $state ('no "Creative Cloud Files" entry yet (it comes with the Creative Cloud app); ' + $later + $errText) }
    } else {
        if ($agg.ExpBack -gt 0) { Set-Step $st.Explorer $state ('shown again after the next sign-in' + $errText) } else { Set-Step $st.Explorer 'skip' ('not ticked' + $errText) }
    }

    # The sign-in task
    if ($IsRecheck) {
        Set-Step $st.Recheck 'skip' 'this is the sign-in check'
    } elseif ($On.Recheck) {
        Set-Step $st.Recheck 'run'
        $t = Set-RecheckQuiet $true
        if ($t.Ok) { Set-Step $st.Recheck 'ok' $t.Text } else { Set-Step $st.Recheck 'fail' $t.Text }
    } elseif ($admin -and ($sys.TaskOn -or $wasParts -contains 'Recheck')) {
        $t = Set-RecheckQuiet $false
        Set-Step $st.Recheck 'ok' $t.Text
    } elseif (-not $admin) {
        Set-Step $st.Recheck 'skip' 'needs an administrator'
    } else {
        Set-Step $st.Recheck 'skip' 'not ticked'
    }

    if ($admin) {
        $parts = @()
        foreach ($p in (Get-PartKeys)) { if ($On[$p]) { $parts += $p } }
        Save-MachineState $parts $IsRecheck
    }

    $res = @{ Undo = $undoAll; Steps = $script:Run.Steps; Ok = $true; Headline = ''; Next = '' }
    foreach ($s in $res.Steps) { if ($s.State -eq 'fail') { $res.Ok = $false } }
    if ($undoAll) {
        $res.Headline = 'Adobe is back the way it was'
        $res.Next = 'Restart, or sign out and back in, to see all of it.'
    } else {
        $res.Headline = 'Adobe will be quieter'
        $res.Next = 'Restart, or sign out and back in, to see all of it. Run this again any time to change the ticks or undo everything.'
        if ($admin -and @($sys.Accounts | Where-Object { $_.Kind -eq 'user' }).Count -eq 0) {
            $res.Next = 'Accounts made from now on get it too. ' + $res.Next
        }
    }
    if (-not $res.Ok) { $res.Headline = 'Some of it could not be done' }
    return $res
}

# ============================================================================
#  Screens
# ============================================================================

function Write-Field([string]$Label, [string]$Text, [ConsoleColor]$Color = [ConsoleColor]::Gray) {
    $first = $true
    foreach ($line in (Split-Text $Text ($script:FW - 14))) {
        if ($first) { Seg ('  ' + $Label.PadRight(10)) DarkGray } else { Seg (' ' * 12) }
        Seg $line $Color
        Eol
        $first = $false
    }
}

function Show-Status {
    $s = $script:Sys
    $adobe = @($s.Adobe)
    if ($adobe.Count -gt 0) { Write-Field 'Adobe' (Join-Names $adobe 5) Yellow }
    else { Write-Field 'Adobe' 'nothing installed yet; the settings are ready for when it is' }
    if ($s.IsAdmin) {
        $names = @()
        foreach ($a in $s.Accounts) { if ($a.Kind -eq 'user') { $names += $a.Name } }
        if ($names.Count -gt 0) { Write-Field 'For' ('every account on this PC (' + (Join-Names $names 5) + ') and accounts made later') }
        else { Write-Field 'For' 'accounts made from now on (none yet: Windows setup)' }
    } else {
        Write-Field 'For' ($env:USERNAME + ' only (not an administrator)') Yellow
    }
    if ($s.Applied) {
        $txt = 'done ' + $s.Applied
        if ($s.TaskOn) { $txt += ', checked again at every sign-in' }
        Write-Field 'Status' $txt Green
    } else {
        Write-Field 'Status' 'not done yet'
    }
    if (-not $s.IsAdmin) {
        Eol
        Write-Wrapped 'Only this account''s notifications and File Explorer can change here. For everything, right-click Start, choose Terminal (Admin), and run this again.' Yellow
    }
}

function Get-MainItems {
    $s = $script:Sys
    $label = 'Make Adobe quiet'
    if ($s.Applied) { $label = 'Apply these ticks' }
    $items = @(
        @{ Key = 'apply'; Label = $label; Hot = 'A'; Color = 'Green'; Hint = 'nothing changes until you choose this' }
        @{ Sep = $true; Label = '' }
    )
    foreach ($d in $script:PartDefs) {
        $dis = ($d.Machine -and -not $s.IsAdmin)
        $hint = $d.Hint
        if ($dis) { $hint = 'needs an administrator' }
        $items += @{ Key = 'part'; Part = $d.Key; Label = $d.Name; Hint = $hint; Checked = ([bool]$script:Ticks[$d.Key] -and -not $dis); Disabled = $dis }
    }
    $items += @{ Sep = $true; Label = '' }
    $items += @{ Key = 'help'; Label = 'What this changes, and what it leaves alone'; Hot = 'H' }
    if ($s.Applied) { $items += @{ Key = 'undo'; Label = 'Undo everything this did'; Hot = 'U' } }
    $items += @{ Key = 'quit'; Label = 'Quit'; Hot = 'Q' }
    return $items
}

function Show-Help {
    $lines = @(
        'What it changes',
        '  Creative Cloud stays closed at sign-in',
        '    The same switch as Task Manager > Startup apps: no tray icon and no pop-ups when',
        '    Windows starts. Photoshop, Lightroom Classic and the rest still start it in the',
        '    background when they need it (that is how Adobe checks the subscription).',
        '  No Adobe pop-up notifications',
        '    Turns off Windows notifications for Creative Cloud, Acrobat and Lightroom. Any of',
        '    them can be turned back on in Settings > System > Notifications.',
        '  Acrobat and Reader without the sales pitch',
        '    Adobe''s own administrator policies: no upgrade or free-trial offers, in-app',
        '    messages, welcome tours, What''s New, "make Acrobat your PDF app" pop-ups, AI',
        '    Assistant or automatic Adobe Express installs. Ready even before Acrobat or Reader',
        '    is installed.',
        '  Hide "Creative Cloud Files" in File Explorer',
        '    Only the entry in the left-hand list, after the next sign-in. The files stay.',
        '  Keep it that way',
        '    A task applies the ticks again, without a window, a minute after each sign-in,',
        '    so Adobe apps installed later are covered too.',
        '',
        'What it leaves alone, on purpose',
        '  Updates for Creative Cloud, Acrobat and Lightroom: they keep the apps safe.',
        '  Sign-in and licensing (Adobe Desktop Service and friends): blocking them breaks',
        '  the apps.',
        '  Adobe Genuine Service: Adobe recommends keeping it; it only checks the apps are',
        '  genuine.',
        '',
        'A few switches only the apps have',
        '  Creative Cloud app: its Preferences (from the profile picture) > Notifications:',
        '  untick what is not wanted.',
        '  Photoshop: look for Quiet Mode in its Preferences.',
        '',
        'Run this again any time to change the ticks. "Undo everything" puts it all back.'
    )
    Show-Pager 'What this changes, and what it leaves alone' $lines
}

function Show-ResultBlock($R) {
    Seg '  '
    if ($R.Ok) { Seg '  DONE  ' Black Green; Seg ('  ' + $R.Headline) Green }
    else { Seg '  NOT ALL DONE  ' Black Yellow; Seg ('  ' + $R.Headline) Yellow }
    Eol
    Eol
    Write-StepLines $R.Steps
    if ($R.Next) { Eol; Write-Wrapped $R.Next Cyan }
}

# Returns 'menu' or 'quit'.
function Show-Result($R) {
    if ($script:UiPlain -or $script:Opt.Unattended) {
        Write-Host ''
        if ($R.Ok) { Write-Host ('DONE: ' + $R.Headline) -ForegroundColor Green } else { Write-Host ('NOT ALL DONE: ' + $R.Headline) -ForegroundColor Yellow }
        if ($R.Next) { Write-Host $R.Next -ForegroundColor Cyan }
        return 'quit'
    }
    $rs = $R
    $resItems = @(
        @{ Key = 'menu'; Label = 'Back to the menu'; Hot = 'M' }
        @{ Key = 'help'; Label = 'What this changes, and what it leaves alone'; Hot = 'H' }
        @{ Key = 'quit'; Label = 'Quit'; Hot = 'Q' }
    )
    $idx = 2
    Reset-Frame
    while ($true) {
        $r = Show-Menu -Id 'result' -Items $resItems -Index $idx -Intro { Show-ResultBlock $rs } -Footer 'Up/Down move   Enter select'
        if ($r.Action -eq 'cancel') { return 'menu' }
        $idx = $r.Index
        if ($r.Item.Key -eq 'menu') { return 'menu' }
        if ($r.Item.Key -eq 'quit') { return 'quit' }
        if ($r.Item.Key -eq 'help') { Show-Help }
    }
}

function Invoke-AndShow([hashtable]$On) {
    $res = Invoke-Quiet $On $false
    $script:Sys = Get-QuietInfo $false
    return (Show-Result $res)
}

function Show-MainMenu {
    $idx = 0
    while ($true) {
        $items = Get-MainItems
        $r = Show-Menu -Id 'main' -Items $items -Index $idx -Intro { Show-Status } -Footer 'Up/Down move   Space or Enter tick/untick   A apply   H help   Q quit'
        if ($r.Action -eq 'cancel') { return }
        $idx = $r.Index
        $key = $r.Item.Key
        $next = 'menu'
        if ($key -eq 'part') {
            $script:Ticks[$r.Item.Part] = -not $script:Ticks[$r.Item.Part]
            continue
        }
        if ($key -eq 'quit') { return }
        if ($key -eq 'apply') {
            $on = Get-TickedOn
            if (-not ($on.Values -contains $true)) {
                if (-not (Confirm-Choice 'Nothing is ticked. Undo anything this changed before?')) { continue }
            }
            $next = Invoke-AndShow $on
        } elseif ($key -eq 'undo') {
            if (Confirm-Choice 'Undo everything OOBE-Adobe Quiet changed?' @('Creative Cloud starts with Windows again, Adobe notifications come back, the Acrobat and Reader policies are removed, and the sign-in check is deleted.')) {
                $next = Invoke-AndShow (Get-AllOff)
            }
        } elseif ($key -eq 'help') {
            Show-Help
        }
        if ($next -eq 'quit') { return }
        Reset-Frame
    }
}

# ============================================================================
#  Entry points
# ============================================================================

# The sign-in task: apply the saved ticks again, silently, to the signed-in accounts.
function Invoke-Recheck {
    $script:UiPlain = $true
    $script:Silent = $true
    $log = Join-Path (Get-TaskDir) 'quiet.log'
    try {
        if ((Test-Path -LiteralPath $log) -and (Get-Item -LiteralPath $log).Length -gt 262144) {
            $keep = @(Get-Content -LiteralPath $log -Tail 300)
            Set-Content -LiteralPath $log -Value $keep
        }
    } catch { }
    $lines = @()
    try {
        $script:Sys = Get-QuietInfo $true
        if (-not $script:Sys.IsAdmin) { $lines += 'not running as an administrator: nothing done' }
        elseif ($script:Sys.State.Parts.Count -eq 0) { $lines += 'nothing ticked: nothing done' }
        else {
            $on = @{}
            foreach ($p in (Get-PartKeys)) { $on[$p] = ($script:Sys.State.Parts -contains $p) }
            $res = Invoke-Quiet $on $true
            foreach ($s in $res.Steps) { $lines += ('{0,-4} {1}: {2}' -f $s.State.ToUpper(), $s.Name, $s.Detail) }
        }
    } catch {
        $lines += ('ERROR ' + $_.Exception.Message)
    }
    $stamp = (Get-Date).ToString('s')
    try { Add-Content -LiteralPath $log -Value (@(($stamp + '  sign-in check v' + $script:QQ.Version)) + @($lines | ForEach-Object { '    ' + $_ })) -ErrorAction Stop } catch { }
}

function Start-AdobeQuiet {
    if ($PSVersionTable.PSVersion.Major -lt 5) {
        Write-Host 'OOBE-Adobe Quiet needs Windows PowerShell 5.1 or later.' -ForegroundColor Red
        return
    }
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $script:Silent = $false

    if ($script:Opt.Recheck) { Invoke-Recheck; return }

    try {
        $tls12 = [Net.SecurityProtocolType]::Tls12
        if (([Net.ServicePointManager]::SecurityProtocol -band $tls12) -ne $tls12) {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor $tls12
        }
    } catch { }
    Initialize-Console
    $oldCursor = $true
    try { $oldCursor = [Console]::CursorVisible } catch { }

    try {
        if (-not $script:UiPlain -and -not $script:Opt.Unattended) {
            Start-Frame 'boot'
            Show-Banner
            Eol
            Seg '  Looking at this PC, its accounts and its Adobe apps...' Gray; Eol
            Complete-Frame
        }
        $script:Sys = Get-QuietInfo $false
        try {
            $script:Ticks = Get-DefaultTicks
        } catch {
            if ($script:Opt.Unattended -or $script:UiPlain) { Write-Host ('ERROR: ' + $_.Exception.Message) -ForegroundColor Red; return }
            Show-Message 'A parameter was ignored' @($_.Exception.Message) Yellow
            $script:Opt.Skip = @()
            $script:Ticks = Get-DefaultTicks
        }

        if ($script:Opt.Unattended) {
            $script:UiPlain = $true
            if (-not $script:Sys.IsAdmin) { Write-Host 'Not an administrator: only this account''s notifications and File Explorer can change.' -ForegroundColor Yellow }
            $on = Get-TickedOn
            if ($script:Opt.Undo) { $on = Get-AllOff }
            $res = Invoke-Quiet $on $false
            $null = Show-Result $res
            return
        }
        if ($script:UiPlain) {
            Write-Host 'No interactive console was found. Run it in a console window, or add -Unattended.' -ForegroundColor Yellow
            return
        }
        if ($script:Opt.Undo) {
            if (Confirm-Choice 'Undo everything OOBE-Adobe Quiet changed?' @('Creative Cloud starts with Windows again, Adobe notifications come back, the Acrobat and Reader policies are removed, and the sign-in check is deleted.')) {
                if ((Invoke-AndShow (Get-AllOff)) -eq 'quit') { return }
            }
            Reset-Frame
        }
        Show-MainMenu
    } finally {
        try { [Console]::CursorVisible = $oldCursor } catch { }
        try { if ($null -ne $script:OldTitle) { $Host.UI.RawUI.WindowTitle = $script:OldTitle } } catch { }
        if (-not $script:UiPlain -and -not $script:Opt.Unattended) {
            Reset-Frame
            Clear-Host
            Write-Host ''
            Write-Host '  OOBE-Adobe Quiet finished.' -ForegroundColor Cyan
            Write-Host ''
        }
    }
}

$script:Opt = @{
    Skip       = $Skip
    Undo       = [bool]$Undo
    Unattended = [bool]$Unattended
    Recheck    = [bool]$Recheck
    Ascii      = [bool]$Ascii
}

Start-AdobeQuiet
