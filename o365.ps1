# OOBE-O365 - interactive Microsoft 365 Apps / Office installer for Windows OOBE
# ------------------------------------------------------------------------------
# Start it from the OOBE command prompt (Shift+F10): type "powershell", press Enter, then
#
#   irm gjhayes.github.io/oobe-o365|iex
#
# (Microsoft Defender blocks the one-line form powershell "irm ...|iex" typed in cmd.)
#
# or from a USB stick that holds o365.cmd + o365.ps1:   D:\o365
#
# Pass parameters when running it straight from the web:
#   & ([scriptblock]::Create((irm gjhayes.github.io/oobe-o365))) -Unattended
#
# Only uses what ships with Windows 11: Windows PowerShell 5.1, .NET Framework and
# Task Scheduler. It downloads the Office Deployment Tool (ODT) from Microsoft, builds a
# configuration.xml from your choices, runs "setup.exe /configure" as SYSTEM through a
# temporary scheduled task, and shows live progress until Office is installed.
#
# This file is intentionally pure ASCII so it works both via "irm | iex" and when run
# from disk with "powershell -File" (which reads BOM-less files as ANSI).

param(
    # Product key from the catalog, e.g. M365Enterprise, M365Business, LTSC2024 (see README)
    [string]$Product,
    # Update channel, e.g. Current, MonthlyEnterprise, SemiAnnual
    [string]$Channel,
    # 64 or 32
    [string]$Arch,
    # Languages; the first is the primary language. MatchOS = match Windows.
    [string[]]$Language,
    # Apps to leave out, e.g. Access,Publisher,Teams,OneDrive,Lync,OutlookForWindows
    [string[]]$Exclude,
    # Extra products: Visio, Project, AccessRuntime
    [string[]]$AddOn,
    # Use an existing configuration.xml (URL or file path) instead of the wizard
    [string]$ConfigXml,
    # Company name written into Office (AppSettings)
    [string]$Company,
    # Product key (volume MAK / retail) for non-subscription products
    [string]$ProductKey,
    # Enable shared computer activation
    [switch]$SharedComputer,
    # Do not remove existing Office before installing
    [switch]$KeepExisting,
    # No menus: install straight away with defaults + parameters
    [switch]$Unattended,
    # Restart the PC when the install finishes successfully
    [switch]$Reboot,
    # Run setup.exe in the current context instead of as SYSTEM
    [switch]$NoSystem,
    # Use plain ASCII for bars and lines
    [switch]$Ascii,
    # Working folder for setup.exe, XML files and logs
    [string]$WorkDir = (Join-Path $env:ProgramData 'OOBE-O365')
)

# "irm | iex" is not blocked by the default Restricted policy, but anything that
# loads later (script modules, format files) would be. Relax it for this process only.
try { Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process -Force -ErrorAction Stop } catch { }

# ============================================================================
#  Constants and catalogs
# ============================================================================

$script:OO = @{
    Version  = '1.0.0'
    OdtUrl   = 'https://officecdn.microsoft.com/pr/wsus/setup.exe'
    OdtPage  = 'https://www.microsoft.com/en-us/download/details.aspx?id=49117'
    TaskName = 'OOBE-O365-Setup'
}

# Suites. Family decides channels, add-ons and licensing options.
$script:ProductDefs = @(
    @{ Key = 'M365Enterprise';        Id = 'O365ProPlusRetail';            Family = 'Sub';        Name = 'Microsoft 365 Apps for enterprise';            Hint = 'M365/O365 E3, E5' }
    @{ Key = 'M365EnterpriseNoTeams'; Id = 'O365ProPlusEEANoTeamsRetail';  Family = 'Sub';        Name = 'Microsoft 365 Apps for enterprise (no Teams)'; Hint = 'Apps for enterprise plan, E3/E5 (no Teams)' }
    @{ Key = 'M365Business';          Id = 'O365BusinessRetail';           Family = 'Sub';        Name = 'Microsoft 365 Apps for business';              Hint = 'Business Standard, Business Premium' }
    @{ Key = 'M365BusinessNoTeams';   Id = 'O365BusinessEEANoTeamsRetail'; Family = 'Sub';        Name = 'Microsoft 365 Apps for business (no Teams)';   Hint = 'Apps for business plan, Business (no Teams)' }
    @{ Key = 'M365Home';              Id = 'O365HomePremRetail';           Family = 'Home';       Name = 'Microsoft 365 Family / Personal';              Hint = 'Consumer subscription' }
    @{ Key = 'LTSC2024';              Id = 'ProPlus2024Volume';            Family = 'VL2024';     Name = 'Office LTSC Professional Plus 2024';           Hint = 'Volume license (KMS / MAK)' }
    @{ Key = 'LTSCStd2024';           Id = 'Standard2024Volume';           Family = 'VL2024';     Name = 'Office LTSC Standard 2024';                    Hint = 'Volume license (KMS / MAK)'; Small = $true }
    @{ Key = 'LTSC2021';              Id = 'ProPlus2021Volume';            Family = 'VL2021';     Name = 'Office LTSC Professional Plus 2021';           Hint = 'Volume license (KMS / MAK)' }
    @{ Key = 'Pro2024';               Id = 'Professional2024Retail';       Family = 'Retail2024'; Name = 'Office Professional 2024';                     Hint = 'Retail one-time purchase' }
    @{ Key = 'HomeBusiness2024';      Id = 'HomeBusiness2024Retail';       Family = 'Retail2024'; Name = 'Office Home & Business 2024';                  Hint = 'Retail one-time purchase'; Small = $true }
    @{ Key = 'Home2024';              Id = 'Home2024Retail';               Family = 'Retail2024'; Name = 'Office Home 2024';                             Hint = 'Retail one-time purchase'; Small = $true }
)

$script:FamilyDefs = @{
    Sub        = @{ Subscription = $true;  Channels = @('Current', 'MonthlyEnterprise', 'SemiAnnual', 'CurrentPreview', 'SemiAnnualPreview', 'BetaChannel'); AddOns = @{ Visio = 'VisioProRetail'; Project = 'ProjectProRetail'; AccessRuntime = 'AccessRuntimeRetail' } }
    Home       = @{ Subscription = $true;  Channels = @('Current', 'CurrentPreview', 'BetaChannel'); AddOns = @{ Visio = 'VisioPro2024Retail'; Project = 'ProjectPro2024Retail' } }
    VL2024     = @{ Subscription = $false; Channels = @('PerpetualVL2024'); AddOns = @{ Visio = 'VisioPro2024Volume'; Project = 'ProjectPro2024Volume' } }
    VL2021     = @{ Subscription = $false; Channels = @('PerpetualVL2021'); AddOns = @{ Visio = 'VisioPro2021Volume'; Project = 'ProjectPro2021Volume' } }
    Retail2024 = @{ Subscription = $false; Channels = @('Current'); AddOns = @{ Visio = 'VisioPro2024Retail'; Project = 'ProjectPro2024Retail' } }
}

$script:AddOnDefs = @(
    @{ Key = 'Visio';         Name = 'Visio Professional';   Hint = 'Visio Plan 2 / Visio 2024 / 2021' }
    @{ Key = 'Project';       Name = 'Project Professional'; Hint = 'Project Plan 3 or 5 / Project 2024 / 2021' }
    @{ Key = 'AccessRuntime'; Name = 'Access Runtime';       Hint = 'Run Access apps without full Access' }
)

$script:ChannelDefs = @{
    Current           = @{ Name = 'Current Channel';                      Hint = 'New features as soon as they are ready (Microsoft default)' }
    MonthlyEnterprise = @{ Name = 'Monthly Enterprise Channel';           Hint = 'Features once a month, on Patch Tuesday' }
    SemiAnnual        = @{ Name = 'Semi-Annual Enterprise Channel';       Hint = 'Features twice a year (January and July)' }
    CurrentPreview    = @{ Name = 'Current Channel (Preview)';            Hint = 'Early look at the next Current Channel release' }
    SemiAnnualPreview = @{ Name = 'Semi-Annual Enterprise (Preview)';     Hint = 'Pilot ring for Semi-Annual Enterprise' }
    BetaChannel       = @{ Name = 'Beta Channel';                         Hint = 'Insider builds - not supported for production' }
    PerpetualVL2024   = @{ Name = 'PerpetualVL2024 (LTSC 2024)';          Hint = 'Security and quality updates only' }
    PerpetualVL2021   = @{ Name = 'PerpetualVL2021 (LTSC 2021)';          Hint = 'Security and quality updates only' }
}

# CDNBaseUrl GUIDs, used only to show the channel of an existing install.
$script:ChannelGuids = @{
    '492350f6-3a01-4f97-b9c0-c7c6ddf67d60' = 'Current'
    '64256afe-f5d9-4f86-8936-8840a6a4f5be' = 'CurrentPreview'
    '5440fd1f-7ecb-4221-8110-145efaa6372f' = 'BetaChannel'
    '55336b82-a18d-4dd6-b5f6-9e5095c314a6' = 'MonthlyEnterprise'
    '7ffbc6bf-bc32-4f92-8982-f9dd17fd3114' = 'SemiAnnual'
    'b8f9b850-328d-4355-9145-c59439a0c4cf' = 'SemiAnnualPreview'
}

# Apps the user can include or leave out. Ids are the ODT ExcludeApp IDs.
$script:AppDefs = @(
    @{ Key = 'Word';              Name = 'Word';                Ids = @('Word');               Default = $true }
    @{ Key = 'Excel';             Name = 'Excel';               Ids = @('Excel');              Default = $true }
    @{ Key = 'PowerPoint';        Name = 'PowerPoint';          Ids = @('PowerPoint');         Default = $true }
    @{ Key = 'Outlook';           Name = 'Outlook (classic)';   Ids = @('Outlook');            Default = $true }
    @{ Key = 'OutlookForWindows'; Name = 'Outlook (new)';       Ids = @('OutlookForWindows');  Default = $true }
    @{ Key = 'OneNote';           Name = 'OneNote';             Ids = @('OneNote');            Default = $true }
    @{ Key = 'Access';            Name = 'Access';              Ids = @('Access');             Default = $true;  Hint = 'Not in every plan' }
    @{ Key = 'Teams';             Name = 'Teams';               Ids = @('Teams');              Default = $true }
    @{ Key = 'OneDrive';          Name = 'OneDrive';            Ids = @('OneDrive', 'Groove'); Default = $true }
    @{ Key = 'Publisher';         Name = 'Publisher';           Ids = @('Publisher');          Default = $false; Hint = 'Retired by Microsoft' }
    @{ Key = 'Lync';              Name = 'Skype for Business';  Ids = @('Lync');               Default = $false; Hint = 'Retired by Microsoft' }
)

$script:LangDefs = @(
    @{ Code = 'en-us'; Name = 'English (United States)' }
    @{ Code = 'en-gb'; Name = 'English (United Kingdom)' }
    @{ Code = 'ar-sa'; Name = 'Arabic' }
    @{ Code = 'bg-bg'; Name = 'Bulgarian' }
    @{ Code = 'zh-cn'; Name = 'Chinese (Simplified)' }
    @{ Code = 'zh-tw'; Name = 'Chinese (Traditional)' }
    @{ Code = 'hr-hr'; Name = 'Croatian' }
    @{ Code = 'cs-cz'; Name = 'Czech' }
    @{ Code = 'da-dk'; Name = 'Danish' }
    @{ Code = 'nl-nl'; Name = 'Dutch' }
    @{ Code = 'et-ee'; Name = 'Estonian' }
    @{ Code = 'fi-fi'; Name = 'Finnish' }
    @{ Code = 'fr-fr'; Name = 'French (France)' }
    @{ Code = 'fr-ca'; Name = 'French (Canada)' }
    @{ Code = 'de-de'; Name = 'German' }
    @{ Code = 'el-gr'; Name = 'Greek' }
    @{ Code = 'he-il'; Name = 'Hebrew' }
    @{ Code = 'hi-in'; Name = 'Hindi' }
    @{ Code = 'hu-hu'; Name = 'Hungarian' }
    @{ Code = 'id-id'; Name = 'Indonesian' }
    @{ Code = 'it-it'; Name = 'Italian' }
    @{ Code = 'ja-jp'; Name = 'Japanese' }
    @{ Code = 'kk-kz'; Name = 'Kazakh' }
    @{ Code = 'ko-kr'; Name = 'Korean' }
    @{ Code = 'lv-lv'; Name = 'Latvian' }
    @{ Code = 'lt-lt'; Name = 'Lithuanian' }
    @{ Code = 'ms-my'; Name = 'Malay' }
    @{ Code = 'nb-no'; Name = 'Norwegian (Bokmal)' }
    @{ Code = 'pl-pl'; Name = 'Polish' }
    @{ Code = 'pt-br'; Name = 'Portuguese (Brazil)' }
    @{ Code = 'pt-pt'; Name = 'Portuguese (Portugal)' }
    @{ Code = 'ro-ro'; Name = 'Romanian' }
    @{ Code = 'ru-ru'; Name = 'Russian' }
    @{ Code = 'sr-latn-rs'; Name = 'Serbian (Latin)' }
    @{ Code = 'sk-sk'; Name = 'Slovak' }
    @{ Code = 'sl-si'; Name = 'Slovenian' }
    @{ Code = 'es-es'; Name = 'Spanish (Spain)' }
    @{ Code = 'es-mx'; Name = 'Spanish (Mexico)' }
    @{ Code = 'sv-se'; Name = 'Swedish' }
    @{ Code = 'th-th'; Name = 'Thai' }
    @{ Code = 'tr-tr'; Name = 'Turkish' }
    @{ Code = 'uk-ua'; Name = 'Ukrainian' }
    @{ Code = 'vi-vn'; Name = 'Vietnamese' }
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
        $Host.UI.RawUI.WindowTitle = 'OOBE-O365 - Microsoft 365 Apps installer'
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
    Seg '  OOBE-O365' Cyan
    Seg '   Microsoft 365 Apps / Office installer' White
    $v = 'v' + $script:OO.Version + '  '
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
    if ($script:UiPlain) {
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
#  System information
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

function Get-ChannelLabel([string]$Key) {
    if ($script:ChannelDefs.ContainsKey($Key)) { return $script:ChannelDefs[$Key].Name }
    return $Key
}

function Get-ChannelFromUrl([string]$Url) {
    if (-not $Url) { return '' }
    foreach ($g in $script:ChannelGuids.Keys) {
        if ($Url -match $g) { return (Get-ChannelLabel $script:ChannelGuids[$g]) }
    }
    return ($Url -replace '^https?://officecdn\.microsoft\.com/pr/', 'CDN ')
}

# Click-to-Run Office that is already installed (or $null).
function Get-ExistingOffice {
    $c = Get-RegValues 'SOFTWARE\Microsoft\Office\ClickToRun\Configuration'
    if ($null -eq $c -or -not $c['ProductReleaseIds']) { return $null }
    $url = [string]$c['UpdateChannel']
    if (-not $url) { $url = [string]$c['CDNBaseUrl'] }
    return @{
        Products = @(([string]$c['ProductReleaseIds']) -split ',' | Where-Object { $_ })
        Platform = [string]$c['Platform']
        Version  = [string]$c['VersionToReport']
        Channel  = Get-ChannelFromUrl $url
        Culture  = [string]$c['ClientCulture']
    }
}

function Get-FreeBytes {
    try { return [int64](New-Object System.IO.DriveInfo($env:SystemDrive)).AvailableFreeSpace } catch { return [int64]0 }
}

function Get-SystemInfo {
    $s = @{}
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $s.User = $id.Name
    $s.IsSystem = $id.IsSystem
    $s.IsAdmin = (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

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
    $s.Arch = $arch
    $s.IsArm = ($arch -eq 'ARM64')
    $s.Is32BitHost = ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess)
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

    $s.Office = Get-ExistingOffice
    $s.Busy = [bool](Get-Process -Name 'OfficeC2RClient', 'Integrator' -ErrorAction SilentlyContinue)
    return $s
}

# ============================================================================
#  Network
# ============================================================================

function Initialize-Network {
    try {
        $tls12 = [Net.SecurityProtocolType]::Tls12
        if (([Net.ServicePointManager]::SecurityProtocol -band $tls12) -ne $tls12) {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor $tls12
        }
    } catch { }
}

function Test-OfficeCdn {
    $resp = $null
    try {
        $req = [Net.HttpWebRequest]::Create($script:OO.OdtUrl)
        $req.Method = 'HEAD'
        $req.Timeout = 15000
        $req.UserAgent = 'OOBE-O365/' + $script:OO.Version
        $resp = $req.GetResponse()
        return @{ Ok = $true; Text = 'Office CDN reachable' }
    } catch {
        $msg = $_.Exception.Message
        if ($_.Exception.InnerException) { $msg = $_.Exception.InnerException.Message }
        return @{ Ok = $false; Text = 'Office CDN not reachable (' + $msg + ')' }
    } finally {
        if ($resp) { $resp.Close() }
    }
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

function Get-WebText([string]$Url) {
    $wc = New-Object Net.WebClient
    try {
        $wc.Headers['User-Agent'] = 'OOBE-O365/' + $script:OO.Version
        $wc.Encoding = [Text.Encoding]::UTF8
        return $wc.DownloadString($Url)
    } finally { $wc.Dispose() }
}

# Streamed download that reports progress through a scriptblock (done, total, bytesPerSec).
function Invoke-Download {
    param([string]$Url, [string]$OutFile, [scriptblock]$OnProgress)
    $resp = $null
    $in = $null
    $out = $null
    try {
        $req = [Net.HttpWebRequest]::Create($Url)
        $req.UserAgent = 'OOBE-O365/' + $script:OO.Version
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

function Test-MicrosoftSignature([string]$Path) {
    try {
        $sig = Get-AuthenticodeSignature -FilePath $Path
    } catch {
        return @{ Ok = $false; Text = 'signature check failed: ' + $_.Exception.Message }
    }
    $subject = ''
    if ($sig.SignerCertificate) { $subject = $sig.SignerCertificate.Subject }
    $ok = ([string]$sig.Status -eq 'Valid') -and ($subject -match 'O=Microsoft Corporation')
    $cn = ($subject -split ',')[0] -replace '^CN=', ''
    return @{ Ok = $ok; Text = ('{0} - {1}' -f $sig.Status, $cn) }
}

# Keep the PC (and screen) awake while installing.
function Set-KeepAwake([bool]$On) {
    try {
        if (-not ('OobeO365.Power' -as [type])) {
            Add-Type -Namespace 'OobeO365' -Name 'Power' -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);' -ErrorAction Stop
        }
        $flags = [uint32]2147483648
        if ($On) { $flags = [uint32]2147483651 }
        $null = ('OobeO365.Power' -as [type])::SetThreadExecutionState($flags)
    } catch { }
}

# ============================================================================
#  Configuration model and XML
# ============================================================================

function New-DefaultConfig {
    $apps = @{}
    foreach ($a in $script:AppDefs) { $apps[$a.Key] = [bool]$a.Default }
    return @{
        Product         = 'M365Enterprise'
        AddOns          = @()
        Arch            = '64'
        Channel         = 'Current'
        LangPrimary     = 'MatchOS'
        LangExtra       = @()
        Fallback        = 'en-us'
        Apps            = $apps
        RemoveExisting  = $true
        ForceClose      = $true
        Updates         = $true
        SharedComputer  = $false
        DeviceLicensing = $false
        ShowOfficeUi    = $false
        AutoReboot      = $false
        Company         = ''
        PidKey          = ''
        RunAsSystem     = $true
        CustomXml       = $null
    }
}

function Get-ProductDef([string]$Key) {
    foreach ($p in $script:ProductDefs) { if ($p.Key -eq $Key -or $p.Id -eq $Key) { return $p } }
    return $null
}

function Get-CurrentProduct { return (Get-ProductDef $script:Cfg.Product) }
function Get-CurrentFamily { return $script:FamilyDefs[(Get-CurrentProduct).Family] }

function Set-Product([string]$Key) {
    $C = $script:Cfg
    $p = Get-ProductDef $Key
    if (-not $p) { return }
    $C.Product = $p.Key
    $fam = $script:FamilyDefs[$p.Family]
    if ($fam.Channels -notcontains $C.Channel) { $C.Channel = $fam.Channels[0] }
    $C.AddOns = @($C.AddOns | Where-Object { $fam.AddOns.ContainsKey($_) })
    if ($fam.Subscription) { $C.PidKey = '' } else { $C.SharedComputer = $false; $C.DeviceLicensing = $false }
}

function Get-EffectiveArch {
    if ($script:Sys.IsArm) { return '64' }
    return $script:Cfg.Arch
}

# Languages for a product. Visio/Project don't ship en-gb, fr-ca or es-mx, so map those.
function Get-LanguageIds([switch]$ForAddOn) {
    $C = $script:Cfg
    $ids = New-Object System.Collections.Generic.List[string]
    foreach ($l in (@($C.LangPrimary) + @($C.LangExtra))) {
        if (-not $l) { continue }
        $x = [string]$l
        if ($ForAddOn) {
            if ($x -eq 'en-gb') { $x = 'en-us' }
            elseif ($x -eq 'fr-ca') { $x = 'fr-fr' }
            elseif ($x -eq 'es-mx') { $x = 'es-es' }
        }
        if (-not $ids.Contains($x)) { $ids.Add($x) }
    }
    return , $ids.ToArray()
}

function Get-ExcludedIds {
    $ids = New-Object System.Collections.Generic.List[string]
    foreach ($a in $script:AppDefs) {
        if (-not $script:Cfg.Apps[$a.Key]) {
            foreach ($i in $a.Ids) { if (-not $ids.Contains($i)) { $ids.Add($i) } }
        }
    }
    return , $ids.ToArray()
}

# Product IDs the current configuration will install (for verification).
function Get-TargetProductIds {
    $C = $script:Cfg
    if ($C.CustomXml) { return , @($C.CustomXml.Products) }
    $fam = Get-CurrentFamily
    $ids = @((Get-CurrentProduct).Id)
    foreach ($a in $C.AddOns) { if ($fam.AddOns.ContainsKey($a)) { $ids += $fam.AddOns[$a] } }
    return , $ids
}

function ConvertTo-XmlAttr([string]$Text) { return [Security.SecurityElement]::Escape($Text) }

function Get-TrueFalse([bool]$Value) {
    if ($Value) { return 'TRUE' }
    return 'FALSE'
}

function New-InstallXml {
    $C = $script:Cfg
    if ($C.CustomXml) { return (Get-CustomXmlForRun) }
    $p = Get-CurrentProduct
    $fam = Get-CurrentFamily
    $chan = $C.Channel
    if ($fam.Channels -notcontains $chan) { $chan = $fam.Channels[0] }
    $excl = Get-ExcludedIds

    $L = New-Object System.Collections.Generic.List[string]
    $L.Add('<Configuration>')
    $L.Add(('  <Add OfficeClientEdition="{0}" Channel="{1}" MigrateArch="TRUE">' -f (Get-EffectiveArch), $chan))

    $prods = @(@{ Id = $p.Id; Main = $true })
    foreach ($a in $C.AddOns) {
        if ($fam.AddOns.ContainsKey($a)) { $prods += @{ Id = $fam.AddOns[$a]; Main = $false } }
    }
    foreach ($pr in $prods) {
        $keyAttr = ''
        if ($pr.Main -and $C.PidKey -and -not $fam.Subscription) { $keyAttr = ' PIDKEY="' + (ConvertTo-XmlAttr $C.PidKey) + '"' }
        $L.Add(('    <Product ID="{0}"{1}>' -f $pr.Id, $keyAttr))
        foreach ($lang in (Get-LanguageIds -ForAddOn:(-not $pr.Main))) {
            if ($lang -eq 'MatchOS') { $L.Add(('      <Language ID="MatchOS" Fallback="{0}" />' -f $C.Fallback)) }
            else { $L.Add(('      <Language ID="{0}" />' -f $lang)) }
        }
        foreach ($e in $excl) { $L.Add(('      <ExcludeApp ID="{0}" />' -f $e)) }
        $L.Add('    </Product>')
    }
    $L.Add('  </Add>')

    $L.Add(('  <Property Name="FORCEAPPSHUTDOWN" Value="{0}" />' -f (Get-TrueFalse $C.ForceClose)))
    if ($fam.Subscription) {
        $scl = '0'
        if ($C.SharedComputer) { $scl = '1' }
        $L.Add(('  <Property Name="SharedComputerLicensing" Value="{0}" />' -f $scl))
        if ($C.DeviceLicensing) { $L.Add('  <Property Name="DeviceBasedLicensing" Value="1" />') }
    }
    if ($C.PidKey -and -not $fam.Subscription) { $L.Add('  <Property Name="AUTOACTIVATE" Value="1" />') }
    $L.Add(('  <Updates Enabled="{0}" />' -f (Get-TrueFalse $C.Updates)))
    if ($C.RemoveExisting) { $L.Add('  <RemoveMSI />') }
    if ($C.Company) {
        $L.Add('  <AppSettings>')
        $L.Add(('    <Setup Name="Company" Value="{0}" />' -f (ConvertTo-XmlAttr $C.Company)))
        $L.Add('  </AppSettings>')
    }
    $level = 'None'
    if ($C.ShowOfficeUi) { $level = 'Full' }
    $L.Add(('  <Display Level="{0}" AcceptEULA="TRUE" />' -f $level))
    $L.Add(('  <Logging Level="Standard" Path="{0}" />' -f (ConvertTo-XmlAttr $script:LogDir)))
    $L.Add('</Configuration>')
    return ($L.ToArray() -join "`r`n")
}

function New-RemoveXml {
    $L = @(
        '<Configuration>'
        '  <Remove All="TRUE" />'
        '  <Property Name="FORCEAPPSHUTDOWN" Value="TRUE" />'
        '  <Display Level="None" AcceptEULA="TRUE" />'
        ('  <Logging Level="Standard" Path="{0}" />' -f (ConvertTo-XmlAttr $script:LogDir))
        '</Configuration>'
    )
    return ($L -join "`r`n")
}

# Load a configuration XML from a URL or file and sanity-check it.
function Import-CustomXml([string]$Source) {
    $src = $Source.Trim().Trim('"').Trim("'")
    if ($src -match '^(https?://|www\.)') {
        if ($src -notmatch '^https?://') { $src = 'https://' + $src }
        $text = Get-WebText $src
    } else {
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { throw ('File not found: ' + $src) }
        $text = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $src).ProviderPath)
    }
    $text = $text.TrimStart([char]0xFEFF).Trim()
    try { $x = [xml]$text } catch { throw ('That is not valid XML: ' + $_.Exception.Message) }
    if ($null -eq $x.DocumentElement -or $x.DocumentElement.LocalName -ne 'Configuration') {
        throw 'The root element must be <Configuration> (an Office Deployment Tool / config.office.com file).'
    }
    $ids = @()
    foreach ($node in @($x.SelectNodes('/Configuration/Add/Product'))) { $ids += $node.GetAttribute('ID') }
    return @{
        Text     = $text
        Source   = $Source
        Products = $ids
        IsRemove = ($null -ne $x.SelectSingleNode('/Configuration/Remove'))
    }
}

# The custom XML as it will run: logging redirected so progress can be read,
# and a silent Display element added if the file has none.
function Get-CustomXmlForRun {
    $x = [xml]$script:Cfg.CustomXml.Text
    $root = $x.DocumentElement
    foreach ($node in @($root.SelectNodes('Logging'))) { $null = $root.RemoveChild($node) }
    $lg = $x.CreateElement('Logging')
    $lg.SetAttribute('Level', 'Standard')
    $lg.SetAttribute('Path', $script:LogDir)
    $null = $root.AppendChild($lg)
    if ($null -eq $root.SelectSingleNode('Display')) {
        $d = $x.CreateElement('Display')
        $d.SetAttribute('Level', 'None')
        $d.SetAttribute('AcceptEULA', 'TRUE')
        $null = $root.AppendChild($d)
    }
    $settings = New-Object Xml.XmlWriterSettings
    $settings.Indent = $true
    $settings.IndentChars = '  '
    $settings.OmitXmlDeclaration = $true
    $sb = New-Object Text.StringBuilder
    $w = [Xml.XmlWriter]::Create($sb, $settings)
    $root.WriteTo($w)
    $w.Flush()
    $w.Close()
    return $sb.ToString()
}

# Rough download size, only used for the progress estimate.
function Get-ExpectedBytes {
    $C = $script:Cfg
    if ($C.CustomXml) {
        $n = @($C.CustomXml.Products).Count
        if ($n -lt 1) { $n = 1 }
        return [double](2.7GB + ($n - 1) * 0.4GB)
    }
    $base = 2.7GB
    if ((Get-CurrentProduct).Small) { $base = 2.2GB }
    $langList = Get-LanguageIds
    $extraLangs = $langList.Count - 1
    if ($extraLangs -lt 0) { $extraLangs = 0 }
    $bytes = [double]$base + $extraLangs * 0.35GB + @($C.AddOns).Count * 0.4GB
    if ((Get-EffectiveArch) -eq '32') { $bytes = $bytes * 0.9 }
    return $bytes
}

function Write-Utf8File([string]$Path, [string]$Text) {
    $enc = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($Path, $Text, $enc)
}

# ============================================================================
#  Running setup.exe (as SYSTEM through a temporary scheduled task)
# ============================================================================

function Start-OdtJob([string]$Exe, [string]$XmlPath) {
    $arg = '/configure "' + $XmlPath + '"'
    $job = @{ Started = Get-Date; Exe = $Exe; SeenRunning = $false; Kind = ''; Context = '' }
    $script:JobWarning = ''

    if ($script:Cfg.RunAsSystem -and -not $script:Sys.IsSystem) {
        try {
            $svc = New-Object -ComObject 'Schedule.Service'
            $svc.Connect()
            $folder = $svc.GetFolder('\')
            try { $folder.DeleteTask($script:OO.TaskName, 0) } catch { }
            $td = $svc.NewTask(0)
            $td.RegistrationInfo.Description = 'Temporary task created by OOBE-O365 to run the Office Deployment Tool as SYSTEM.'
            $td.Settings.Enabled = $true
            $td.Settings.AllowDemandStart = $true
            $td.Settings.DisallowStartIfOnBatteries = $false
            $td.Settings.StopIfGoingOnBatteries = $false
            $td.Settings.ExecutionTimeLimit = 'PT6H'
            $td.Settings.Priority = 4
            $td.Settings.MultipleInstances = 2
            $td.Principal.LogonType = 5
            $td.Principal.RunLevel = 1
            $act = $td.Actions.Create(0)
            $act.Path = $Exe
            $act.Arguments = $arg
            $act.WorkingDirectory = (Split-Path -Parent $Exe)
            $task = $folder.RegisterTaskDefinition($script:OO.TaskName, $td, 6, 'SYSTEM', $null, 5)
            $job.Started = Get-Date
            $null = $task.Run($null)
            $job.Kind = 'task'
            $job.Folder = $folder
            $job.Context = 'SYSTEM (scheduled task ' + $script:OO.TaskName + ')'
            return $job
        } catch {
            $script:JobWarning = 'Could not start a SYSTEM task (' + $_.Exception.Message + '); running setup in the current context instead.'
        }
    }

    $p = Start-Process -FilePath $Exe -ArgumentList $arg -WorkingDirectory (Split-Path -Parent $Exe) -WindowStyle Hidden -PassThru
    $null = $p.Handle
    $job.Started = Get-Date
    $job.Kind = 'process'
    $job.Process = $p
    if ($script:Sys.IsSystem) { $job.Context = 'SYSTEM (this console)' } else { $job.Context = $script:Sys.User + ' (current context)' }
    return $job
}

function Test-OdtProcessRunning([string]$Exe) {
    foreach ($pr in @(Get-Process -Name 'setup' -ErrorAction SilentlyContinue)) {
        try { if ($pr.Path -eq $Exe) { return $true } } catch { }
    }
    return $false
}

function Get-JobState($Job) {
    if ($Job.Kind -eq 'process') {
        if ($Job.Process.HasExited) { return @{ Running = $false; ExitCode = $Job.Process.ExitCode } }
        return @{ Running = $true }
    }
    try { $t = $Job.Folder.GetTask($script:OO.TaskName) } catch { return @{ Running = $false; ExitCode = $null; Error = 'The scheduled task disappeared.' } }
    $st = [int]$t.State
    if ($st -eq 4 -or $st -eq 2) { $Job.SeenRunning = $true; return @{ Running = $true } }
    $lr = [int]$t.LastTaskResult
    if (-not $Job.SeenRunning) {
        $ran = $false
        try { $ran = ($t.LastRunTime -ge $Job.Started.AddSeconds(-5)) } catch { }
        if ($ran -and $lr -ne 267011 -and $lr -ne 267009) { return @{ Running = $false; ExitCode = $lr } }
        if (((Get-Date) - $Job.Started).TotalSeconds -gt 90) { return @{ Running = $false; ExitCode = $null; Error = 'The scheduled task did not start (state ' + $st + ', result ' + $lr + ').' } }
        return @{ Running = $true }
    }
    if (Test-OdtProcessRunning $Job.Exe) { return @{ Running = $true } }
    return @{ Running = $false; ExitCode = $lr }
}

function Stop-OdtJob($Job) {
    if ($Job.Kind -eq 'task') {
        try { $t = $Job.Folder.GetTask($script:OO.TaskName); $t.Stop(0) } catch { }
    } else {
        try { $Job.Process.Kill() } catch { }
    }
    foreach ($pr in @(Get-Process -Name 'setup' -ErrorAction SilentlyContinue)) {
        try { if ($pr.Path -eq $Job.Exe) { $pr.Kill() } } catch { }
    }
}

function Remove-OdtTask {
    try {
        $svc = New-Object -ComObject 'Schedule.Service'
        $svc.Connect()
        $svc.GetFolder('\').DeleteTask($script:OO.TaskName, 0)
    } catch { }
}

function Get-ExitCodeText($Code) {
    if ($null -eq $Code) { return 'no exit code' }
    $c = [int]$Code
    $hex = '0x{0:X8}' -f $c
    $known = @{
        '0'           = 'success'
        '17002'       = 'setup could not complete. Common causes: another Office install or update was running, an existing Office product conflicts (try "Remove existing Office first"), or the product/language is not available on this channel'
        '17004'       = 'Office content could not be found or downloaded for this product/language/channel, or the network blocked the Office CDN'
        '17006'       = 'running Office apps blocked setup (turn on "Force-close running Office apps")'
        '-2147023294' = 'the installation was cancelled'
        '267014'      = 'the scheduled task was stopped'
    }
    $k = [string]$c
    if ($known.ContainsKey($k)) { return ('{0} ({1}): {2}' -f $c, $hex, $known[$k]) }
    return ('{0} ({1})' -f $c, $hex)
}

# ============================================================================
#  Click-to-Run logs (used for the activity line and error details)
# ============================================================================

function Get-OdtLogFiles([datetime]$Since) {
    $list = @()
    $dirs = @($script:LogDir, (Join-Path $env:SystemRoot 'Temp'))
    if ($env:TEMP) { $dirs += $env:TEMP }
    foreach ($d in ($dirs | Select-Object -Unique)) {
        if (-not $d -or -not (Test-Path -LiteralPath $d)) { continue }
        $own = ($d -eq $script:LogDir)
        foreach ($f in @(Get-ChildItem -LiteralPath $d -Filter '*.log' -File -ErrorAction SilentlyContinue)) {
            if ($f.LastWriteTime -lt $Since.AddSeconds(-30)) { continue }
            if ($own -or $f.Name -like ($env:COMPUTERNAME + '-*')) { $list += $f }
        }
    }
    return , @($list | Sort-Object LastWriteTime -Descending)
}

function Read-LogTail([string]$Path, [int]$MaxBytes = 65536) {
    $fs = $null
    try {
        $fs = New-Object IO.FileStream($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete')
        $len = $fs.Length
        $isUni = $false
        if ($len -ge 2) {
            $head = New-Object byte[] 2
            $null = $fs.Read($head, 0, 2)
            $isUni = ($head[0] -eq 0xFF -and $head[1] -eq 0xFE)
        }
        $start = $len - $MaxBytes
        if ($start -lt 0) { $start = 0 }
        if ($isUni -and ($start % 2) -ne 0) { $start++ }
        $null = $fs.Seek($start, [IO.SeekOrigin]::Begin)
        $buf = New-Object byte[] ([int]($len - $start))
        $read = $fs.Read($buf, 0, $buf.Length)
        $enc = [Text.Encoding]::UTF8
        if ($isUni) { $enc = [Text.Encoding]::Unicode }
        $lines = @($enc.GetString($buf, 0, $read) -split "`r?`n")
        if ($start -gt 0 -and $lines.Count -gt 1) { $lines = $lines[1..($lines.Count - 1)] }
        return , $lines
    } catch {
        return , @()
    } finally {
        if ($fs) { $fs.Dispose() }
    }
}

# Click-to-Run log lines are tab separated; the 8th column is the message.
function Get-LogMessage([string]$Line) {
    $f = $Line -split "`t"
    $msg = ''
    if ($f.Count -ge 8) { $msg = $f[7] }
    if ($msg.Trim().Length -lt 4) {
        $msg = ''
        foreach ($part in $f) { if ($part.Length -gt $msg.Length) { $msg = $part } }
    }
    return ($msg -replace '\s+', ' ').Trim()
}

function Get-LogSnapshot([datetime]$Since, [int]$Count = 12) {
    $files = Get-OdtLogFiles $Since
    if ($files.Count -eq 0) { return @{ File = $null; Lines = @(); Last = '' } }
    $raw = Read-LogTail $files[0].FullName 32768
    $msgs = @()
    foreach ($l in @($raw | Where-Object { $_.Trim() } | Select-Object -Last $Count)) { $msgs += (Get-LogMessage $l) }
    $last = ''
    if ($msgs.Count -gt 0) { $last = $msgs[$msgs.Count - 1] }
    return @{ File = $files[0].FullName; Lines = $msgs; Last = $last }
}

function Get-LogErrors([datetime]$Since, [int]$Max = 8) {
    $out = New-Object System.Collections.Generic.List[string]
    $files = Get-OdtLogFiles $Since
    foreach ($f in @($files | Select-Object -First 4)) {
        foreach ($l in (Read-LogTail $f.FullName 524288)) {
            if ($l -match '(?i)(error|fail|exception|unexpected)') {
                $m = Get-LogMessage $l
                if ($m -and -not $out.Contains($m)) { $out.Add($m) }
            }
        }
    }
    return , @($out.ToArray() | Select-Object -Last $Max)
}

# Copy the Click-to-Run logs of this run next to our own, so everything is in one folder.
function Copy-OdtLogs([datetime]$Since) {
    $files = Get-OdtLogFiles $Since
    foreach ($f in $files) {
        if ($f.DirectoryName -ne $script:LogDir) {
            try { Copy-Item -LiteralPath $f.FullName -Destination $script:LogDir -Force -ErrorAction Stop } catch { }
        }
    }
}

# ============================================================================
#  Install screen: a step checklist plus a live progress panel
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

# Monitor a running setup.exe until it exits. Returns exit code and statistics.
function Wait-OdtJob {
    param($Job, [string]$Mode, [double]$ExpectedBytes, $Step)
    $r = $script:Run
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $rx0 = Get-NetRxBytes
    $free0 = Get-FreeBytes
    $lastRx = $rx0
    $lastT = 0.0
    $speed = 0.0
    $peak = 0.0
    $idleSince = -1.0
    $tick = 0
    $dl = [int64]0
    $cancelled = $false
    $snap = @{ Lines = @(); Last = '' }
    $lastScan = [int64]-100000
    $spin = @('|', '/', '-', '\')
    $p = @{ Pct = 0; Indeterminate = ($Mode -eq 'remove'); Rows = @(); LogLines = @(); ShowLog = $false; PctNote = ''; Tick = 0 }
    $r.Panel = $p
    $r.Footer = 'L = show/hide log    C = cancel    The install keeps running even if this window is closed.'
    if ($Job.Kind -eq 'process') { $r.Footer = 'L = show/hide log    C = cancel    Keep this window open until setup finishes.' }
    $oldCtrlC = $false
    try { $oldCtrlC = [Console]::TreatControlCAsInput; [Console]::TreatControlCAsInput = $true } catch { }
    $state = @{ Running = $true }
    try {
        while ($true) {
            $state = Get-JobState $Job
            if (-not $state.Running) { break }

            $t = $sw.Elapsed.TotalSeconds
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
            if (($sw.ElapsedMilliseconds - $lastScan) -ge 2000) {
                $snap = Get-LogSnapshot $Job.Started 14
                $lastScan = $sw.ElapsedMilliseconds
            }
            $integrating = [bool](Get-Process -Name 'Integrator' -ErrorAction SilentlyContinue)
            $downloading = ($speed -gt 256KB)
            if ($downloading) { $idleSince = -1.0 } elseif ($idleSince -lt 0) { $idleSince = $t }

            $eta = ''
            if ($Mode -eq 'remove') {
                $status = 'Removing existing Office'
                if ($integrating) { $status = 'Unregistering apps' }
                $diskText = (Format-Bytes (-$disk)) + ' freed'
                if ($disk -gt 0) { $diskText = (Format-Bytes $disk) + ' used' }
            } else {
                $frac = 0.0
                if ($ExpectedBytes -gt 0) { $frac = [Math]::Min(1.0, $dl / $ExpectedBytes) }
                $pct = 2 + 86 * $frac
                if ($integrating) {
                    $status = 'Registering apps, shortcuts and file types'
                    $pct = [Math]::Max($pct, 92)
                } elseif ($downloading) {
                    $status = 'Downloading and installing Office'
                    if ($frac -lt 1 -and $speed -gt 0) {
                        $left = [TimeSpan]::FromSeconds(($ExpectedBytes - $dl) / $speed)
                        $eta = '    about ' + (Format-Span $left) + ' left (estimate)'
                    }
                } elseif ($dl -lt 20MB) {
                    $status = 'Starting the Click-to-Run service'
                } else {
                    $status = 'Installing'
                    if ($idleSince -ge 0 -and ($t - $idleSince) -gt 20 -and $frac -gt 0.4) {
                        $status = 'Finishing installation'
                        $pct = [Math]::Max($pct, 88 + [Math]::Min(10, ($t - $idleSince - 20) / 15))
                    }
                }
                $peak = [Math]::Min(99, [Math]::Max($peak, $pct))
                $p.Pct = $peak
                $p.PctNote = '(estimated)'
                $diskText = (Format-Bytes $disk) + ' written'
            }
            $diskText += '   (' + $env:SystemDrive + ' ' + (Format-Bytes (Get-FreeBytes)) + ' free)'

            $p.Tick = $tick
            $p.LogLines = $snap.Lines
            $p.Rows = @(
                @{ L = 'Status';     V = ($status + '  ' + $spin[$tick % 4]); C = 'White' }
                @{ L = 'Downloaded'; V = ((Format-Bytes $dl) + '   at ' + (Format-Rate $speed)) }
                @{ L = 'Disk';       V = $diskText }
                @{ L = 'Elapsed';    V = ((Format-Span $sw.Elapsed) + $eta) }
                @{ L = 'Running as'; V = $Job.Context }
                @{ L = 'Activity';   V = $snap.Last; C = 'DarkGray' }
            )
            $Step.Detail = 'running ' + (Format-Span $sw.Elapsed)
            Show-RunScreen
            $tick++

            $until = $sw.ElapsedMilliseconds + 500
            while ($sw.ElapsedMilliseconds -lt $until) {
                $k = Read-KeyNoWait
                if ($k) {
                    $isCtrlC = ($k.Key -eq 'C' -and ($k.Modifiers -band [ConsoleModifiers]::Control))
                    if ($k.Key -eq 'L') {
                        $p.ShowLog = -not $p.ShowLog
                        Reset-Frame
                        break
                    } elseif ($k.Key -eq 'C' -or $isCtrlC) {
                        $q = 'Cancel the installation?'
                        $d = @('Stopping setup part-way can leave Office half installed. You can clean up afterwards with "Uninstall all Office" from the main menu.')
                        if ($isCtrlC) { $d += 'Choose No to keep watching. If you just want to close this window, the install continues in the background.' }
                        if (Confirm-Choice $q $d) {
                            Stop-OdtJob $Job
                            $cancelled = $true
                        }
                        Reset-Frame
                        break
                    }
                }
                Start-Sleep -Milliseconds 50
            }
            if ($cancelled) {
                for ($w = 0; $w -lt 60; $w++) {
                    $state = Get-JobState $Job
                    if (-not $state.Running) { break }
                    Start-Sleep -Milliseconds 500
                }
                break
            }
        }
    } finally {
        try { [Console]::TreatControlCAsInput = $oldCtrlC } catch { }
    }
    if (-not $cancelled -and $Mode -ne 'remove' -and $state.ExitCode -eq 0) {
        $p.Pct = 100
        $p.PctNote = ''
        Show-RunScreen
    }
    return @{ ExitCode = $state.ExitCode; Error = $state.Error; Cancelled = $cancelled; Elapsed = $sw.Elapsed; Downloaded = $dl }
}

# Download setup.exe (ODT) from the Office CDN, falling back to the Download Center package.
function Get-Odt($Step) {
    $exe = Join-Path $script:WorkDir 'setup.exe'
    $tmp = Join-Path $script:WorkDir 'setup.exe.download'
    Set-Step $Step 'run' 'connecting to officecdn.microsoft.com'
    $script:CurStep = $Step
    $cb = {
        param($done, $total, $bps)
        if ($total -gt 0) {
            $pc = 100.0 * $done / $total
            $script:CurStep.Detail = ('{0} {1,3}%  {2} of {3}' -f (Get-MiniBar $pc 20), [int]$pc, (Format-Bytes $done), (Format-Bytes $total))
        } else {
            $script:CurStep.Detail = Format-Bytes $done
        }
        Show-RunScreen
    }
    try {
        Invoke-Download -Url $script:OO.OdtUrl -OutFile $tmp -OnProgress $cb
        Move-Item -LiteralPath $tmp -Destination $exe -Force
    } catch {
        $first = $_.Exception.Message
        Set-Step $Step 'run' 'CDN link failed - trying the Microsoft Download Center'
        try {
            $page = Get-WebText $script:OO.OdtPage
            $m = [regex]::Match($page, 'https://download\.microsoft\.com/download/[^"''\s<>]+?officedeploymenttool[^"''\s<>]*?\.exe')
            if (-not $m.Success) { throw 'no download link found on the Download Center page' }
            $pkg = Join-Path $script:WorkDir 'officedeploymenttool.exe'
            Invoke-Download -Url $m.Value -OutFile $pkg -OnProgress $cb
            $xdir = Join-Path $script:WorkDir 'odt'
            $null = New-Item -ItemType Directory -Force -Path $xdir
            Set-Step $Step 'run' 'extracting'
            $pr = Start-Process -FilePath $pkg -ArgumentList ('/quiet /extract:"' + $xdir + '"') -Wait -PassThru -WindowStyle Hidden
            $src = Join-Path $xdir 'setup.exe'
            if (-not (Test-Path -LiteralPath $src)) { throw ('extraction failed (exit ' + $pr.ExitCode + ')') }
            Copy-Item -LiteralPath $src -Destination $exe -Force
        } catch {
            throw ('Could not download the Office Deployment Tool. CDN: ' + $first + ' / Download Center: ' + $_.Exception.Message)
        }
    }
    $fi = Get-Item -LiteralPath $exe
    Set-Step $Step 'ok' ('version ' + $fi.VersionInfo.FileVersion + '  (' + (Format-Bytes $fi.Length) + ')')
    return $exe
}

function Invoke-OdtPass($Step, [string]$Exe, [string]$XmlPath, [string]$Mode, [double]$Expected) {
    Set-Step $Step 'run' 'starting setup.exe'
    $job = Start-OdtJob $Exe $XmlPath
    if ($script:JobWarning) { $script:Run.Sub = $script:JobWarning }
    $res = Wait-OdtJob -Job $job -Mode $Mode -ExpectedBytes $Expected -Step $Step
    $script:Run.Panel = $null
    $script:Run.Footer = ''
    if ($job.Kind -eq 'task') { Remove-OdtTask }
    return $res
}

function Assert-PassResult($Step, $Res, [string]$What) {
    if ($Res.Cancelled) { Set-Step $Step 'fail' 'cancelled'; throw ($What + ' was cancelled.') }
    if ($Res.Error) { Set-Step $Step 'fail' $Res.Error; throw ($What + ' failed: ' + $Res.Error) }
    if ($Res.ExitCode -ne 0) {
        $txt = Get-ExitCodeText $Res.ExitCode
        Set-Step $Step 'fail' ('exit ' + $txt)
        throw ($What + ' failed with exit code ' + $txt)
    }
}

function Get-RunSubtitle {
    $C = $script:Cfg
    if ($C.CustomXml) { return ('Configuration from ' + $C.CustomXml.Source) }
    $arch = (Get-EffectiveArch) + '-bit'
    $langs = (Get-LanguageIds) -join ', '
    $parts = @($arch, (Get-ChannelLabel $C.Channel), $langs)
    if (@($C.AddOns).Count -gt 0) { $parts += ('+ ' + ($C.AddOns -join ', ')) }
    return ($parts -join ('  ' + $script:G.Dot + '  '))
}

# The whole install (or removal) from download to verification.
function Start-InstallFlow([string]$Mode = 'install') {
    $C = $script:Cfg
    $existing = Get-ExistingOffice
    $since = Get-Date
    $doRemove = ($Mode -eq 'remove')
    if ($Mode -ne 'remove' -and $C.RemoveExisting -and $existing -and -not $C.CustomXml) { $doRemove = $true }

    if ($Mode -eq 'remove') { $title = 'Removing all Click-to-Run Office products'; $sub = '' }
    elseif ($C.CustomXml) { $title = 'Installing ' + (@($C.CustomXml.Products) -join ', '); $sub = Get-RunSubtitle }
    else { $title = 'Installing ' + (Get-CurrentProduct).Name; $sub = Get-RunSubtitle }

    $stPrep = New-Step 'Prepare working folder'
    $stOdt = New-Step 'Download Office Deployment Tool'
    $stSig = New-Step 'Verify Microsoft signature'
    $stCfg = New-Step 'Write configuration'
    $steps = @($stPrep, $stOdt, $stSig, $stCfg)
    $stRem = $null
    $stIns = $null
    if ($doRemove) { $stRem = New-Step 'Remove existing Office'; $steps += $stRem }
    if ($Mode -ne 'remove') { $stIns = New-Step 'Install Office'; $steps += $stIns }
    $stVer = New-Step 'Verify'
    $steps += $stVer

    $script:Run = @{ Title = $title; Sub = $sub; Steps = $steps; Panel = $null; Footer = '' }
    $script:PlainSeen = $null
    $script:PlainLast = $null
    Reset-Frame
    $result = @{ Ok = $false; Mode = $Mode; Headline = ''; Info = @(); Errors = @(); Since = $since; Next = '' }
    $totalTime = [Diagnostics.Stopwatch]::StartNew()
    Set-KeepAwake $true
    try {
        Set-Step $stPrep 'run'
        $null = New-Item -ItemType Directory -Force -Path $script:WorkDir
        $null = New-Item -ItemType Directory -Force -Path $script:LogDir
        Set-Step $stPrep 'ok' $script:WorkDir

        $exe = Get-Odt $stOdt

        Set-Step $stSig 'run' 'checking'
        $sig = Test-MicrosoftSignature $exe
        if ($sig.Ok) {
            Set-Step $stSig 'ok' $sig.Text
        } else {
            $override = $false
            if (-not $script:Opt.Unattended -and -not $script:UiPlain) {
                $d = @('Result: ' + $sig.Text, 'setup.exe should be signed by Microsoft Corporation. A wrong date/time on this PC can also make the check fail.', 'Only continue if you trust the network you are on.')
                $override = Confirm-Choice 'The signature check of setup.exe failed. Run it anyway?' $d
                Reset-Frame
            }
            if (-not $override) {
                Set-Step $stSig 'fail' $sig.Text
                throw ('setup.exe is not validly signed by Microsoft (' + $sig.Text + '), so it was not run.')
            }
            Set-Step $stSig 'warn' ($sig.Text + ' - continued at your request')
        }

        Set-Step $stCfg 'run'
        $removeXml = Join-Path $script:WorkDir 'remove.xml'
        $installXml = Join-Path $script:WorkDir 'install.xml'
        $written = @()
        if ($doRemove) { Write-Utf8File $removeXml (New-RemoveXml); $written += 'remove.xml' }
        if ($Mode -ne 'remove') { Write-Utf8File $installXml (New-InstallXml); $written += 'install.xml' }
        Set-Step $stCfg 'ok' ($written -join ', ')

        if ($doRemove) {
            $what = 'all Click-to-Run products'
            if ($existing) { $what = $existing.Products -join ', ' }
            Set-Step $stRem 'run' $what
            $res = Invoke-OdtPass $stRem $exe $removeXml 'remove' 0
            Assert-PassResult $stRem $res 'Removing existing Office'
            Set-Step $stRem 'ok' ('done in ' + (Format-Span $res.Elapsed))
        }

        if ($Mode -ne 'remove') {
            $res = Invoke-OdtPass $stIns $exe $installXml 'install' (Get-ExpectedBytes)
            Assert-PassResult $stIns $res 'Office setup'
            Set-Step $stIns 'ok' ('done in ' + (Format-Span $res.Elapsed) + ', ' + (Format-Bytes $res.Downloaded) + ' downloaded')
        }

        Set-Step $stVer 'run'
        $now = Get-ExistingOffice
        if ($Mode -eq 'remove') {
            if ($now) { Set-Step $stVer 'warn' ('still installed: ' + ($now.Products -join ', ')) }
            else { Set-Step $stVer 'ok' 'no Click-to-Run Office products left' }
            $result.Ok = $true
            $result.Headline = 'Office was removed'
            $result.Next = 'You can now install a different Office product from the main menu.'
        } else {
            $want = Get-TargetProductIds
            $missing = @()
            foreach ($w in $want) { if (-not $now -or $now.Products -notcontains $w) { $missing += $w } }
            if ($now -and $missing.Count -eq 0) { Set-Step $stVer 'ok' ($now.Products -join ', ') }
            else { Set-Step $stVer 'warn' ('setup succeeded but not registered yet: ' + ($missing -join ', ')) }
            $result.Ok = $true
            $result.Headline = 'Office is installed'
            if ($now) {
                $result.Info += @{ L = 'Products'; V = ($now.Products -join ', ') }
                $result.Info += @{ L = 'Version'; V = ($now.Version + '  (' + $now.Platform + ')') }
                $result.Info += @{ L = 'Channel'; V = $now.Channel }
            }
            if ((Get-CurrentFamily).Subscription -or $C.CustomXml) {
                $result.Next = 'Close this window to carry on with Windows setup. Office activates when a licensed user signs in to an Office app.'
            } else {
                $result.Next = 'Close this window to carry on with Windows setup. Volume / retail Office activates with KMS, the MAK or the product key.'
            }
        }
    } catch {
        $msg = $_.Exception.Message
        foreach ($s in $steps) {
            if ($s.State -eq 'run') {
                $s.State = 'fail'
                if (-not $s.Detail -or $s.Detail -like 'running*' -or $s.Detail -like 'starting*') { $s.Detail = $msg }
            }
        }
        $script:Run.Panel = $null
        $script:Run.Footer = ''
        Show-RunScreen
        $result.Ok = $false
        $result.Headline = $msg
        try { $result.Errors = Get-LogErrors $since 8 } catch { }
    } finally {
        Set-KeepAwake $false
        Remove-OdtTask
        try { Copy-OdtLogs $since } catch { }
    }
    $result.Info += @{ L = 'Total time'; V = (Format-Span $totalTime.Elapsed) }
    $result.Info += @{ L = 'Logs'; V = $script:LogDir }
    $script:Sys = Get-SystemInfo
    return (Show-Result $result)
}

function Show-ResultBlock($R) {
    if ($R.Ok) {
        Seg '  '; Seg '  SUCCESS  ' Black Green; Seg ('  ' + $R.Headline) Green
    } else {
        Seg '  '; Seg '  FAILED  ' White Red; Seg '  Setup did not complete' Red
    }
    Eol
    Eol
    if (-not $R.Ok) { Write-Wrapped $R.Headline Yellow; Eol }
    foreach ($i in $R.Info) { Seg ('  ' + $i.L.PadRight(12)) DarkGray; Seg ([string]$i.V) Gray; Eol }
    if ($R.Ok -and $R.Next) { Eol; Write-Wrapped $R.Next Cyan }
    if (-not $R.Ok -and @($R.Errors).Count -gt 0) {
        Eol
        Seg '  Recent log lines that mention errors:' DarkGray; Eol
        $room = $script:FH - $script:Rows - 9
        if ($room -lt 1) { $room = 1 }
        foreach ($e in @($R.Errors | Select-Object -Last $room)) { Seg ('    ' + $e) DarkGray; Eol }
    }
}

function Invoke-RebootCountdown([int]$Seconds = 15) {
    Reset-Frame
    for ($s = $Seconds; $s -gt 0; $s--) {
        Start-Frame 'reboot'
        Show-Banner
        Eol
        Seg ('  Office is installed. Restarting in ' + $s + ' seconds...') Green; Eol
        Eol
        Seg '  Press any key to cancel the restart.' DarkGray; Eol
        Complete-Frame
        $end = (Get-Date).AddSeconds(1)
        while ((Get-Date) -lt $end) {
            if (Read-KeyNoWait) { Reset-Frame; return $false }
            Start-Sleep -Milliseconds 100
        }
    }
    Restart-Computer -Force
    return $true
}

# Final screen. Returns 'menu' or 'quit'.
function Show-Result($Result) {
    $ok = $Result.Ok
    $wantReboot = ($ok -and $script:Cfg.AutoReboot -and $Result.Mode -ne 'remove')
    if ($script:UiPlain -or $script:Opt.Unattended) {
        Write-Host ''
        if ($ok) { Write-Host ('SUCCESS: ' + $Result.Headline) -ForegroundColor Green }
        else { Write-Host ('FAILED: ' + $Result.Headline) -ForegroundColor Red }
        foreach ($i in $Result.Info) { Write-Host ('  {0,-12} {1}' -f $i.L, $i.V) }
        if (-not $ok -and @($Result.Errors).Count -gt 0) {
            Write-Host '  Recent log lines that mention errors:' -ForegroundColor DarkGray
            foreach ($e in $Result.Errors) { Write-Host ('    ' + $e) -ForegroundColor DarkGray }
        }
        if ($wantReboot) {
            Write-Host 'Restarting in 15 seconds (Ctrl+C to abort)...' -ForegroundColor Yellow
            Start-Sleep -Seconds 15
            Restart-Computer -Force
        }
        return 'quit'
    }
    if ($wantReboot) { if (Invoke-RebootCountdown 15) { return 'quit' } }

    $rs = $Result
    $resItems = @(
        @{ Key = 'menu';   Label = 'Back to the main menu';      Hot = 'M' }
        @{ Key = 'reboot'; Label = 'Restart this PC now';        Hot = 'R' }
        @{ Key = 'log';    Label = 'View the latest setup log';  Hot = 'L' }
        @{ Key = 'quit';   Label = 'Quit to the command prompt'; Hot = 'Q' }
    )
    $idx = 0
    if (-not $ok) { $idx = 2 }
    while ($true) {
        $r = Show-Menu -Id 'result' -Items $resItems -Index $idx -Intro { Show-ResultBlock $rs } -Footer 'Up/Down move   Enter select'
        if ($r.Action -eq 'cancel') { return 'menu' }
        $idx = $r.Index
        $key = $r.Item.Key
        if ($key -eq 'menu') { return 'menu' }
        if ($key -eq 'quit') { return 'quit' }
        if ($key -eq 'reboot') {
            if (Confirm-Choice 'Restart the PC now?' @('Windows setup carries on after the restart.') -DefaultYes) {
                Restart-Computer -Force
                return 'quit'
            }
        }
        if ($key -eq 'log') {
            $snap = Get-LogSnapshot $rs.Since 500
            if ($snap.Lines.Count -gt 0) { Show-Pager ('Log: ' + $snap.File) $snap.Lines }
            else { Show-Message 'No log found' @('No Click-to-Run log was written for this run. Look in ' + $script:LogDir + ' and ' + $env:SystemRoot + '\Temp.') Yellow }
        }
    }
}

# ============================================================================
#  Menus
# ============================================================================

function Get-LangName([string]$Code) {
    if ($Code -eq 'MatchOS') { return 'Match Windows' }
    foreach ($l in $script:LangDefs) { if ($l.Code -eq $Code) { return $l.Name } }
    return $Code
}

function Get-AppsSummary {
    $inc = @(); $exc = @()
    foreach ($a in $script:AppDefs) { if ($script:Cfg.Apps[$a.Key]) { $inc += $a.Name } else { $exc += $a.Name } }
    if ($exc.Count -eq 0) { return 'All apps' }
    if ($inc.Count -eq 0) { return 'No apps selected!' }
    return ('{0} of {1}  (without {2})' -f $inc.Count, $script:AppDefs.Count, ($exc -join ', '))
}

function Get-OptionsSummary {
    $C = $script:Cfg
    $o = @()
    if ($C.RemoveExisting) { $o += 'remove old Office' }
    if ($C.ForceClose) { $o += 'force-close apps' }
    if ($C.Updates) { $o += 'auto-updates' } else { $o += 'updates OFF' }
    if ($C.SharedComputer) { $o += 'shared computer' }
    if ($C.DeviceLicensing) { $o += 'device licensing' }
    if ($C.ShowOfficeUi) { $o += 'Office UI' }
    if ($C.AutoReboot) { $o += 'auto-restart' }
    if ($C.Company) { $o += ('company "' + $C.Company + '"') }
    if ($C.PidKey) { $o += 'product key' }
    return ($o -join ', ')
}

function Get-RunAsText {
    if ($script:Sys.IsSystem) { return 'SYSTEM (this console already runs as SYSTEM)' }
    if ($script:Cfg.RunAsSystem) { return 'SYSTEM (via a temporary scheduled task)' }
    return ($script:Sys.User + ' (current context)')
}

function Show-SysInfo {
    $s = $script:Sys
    Seg '  Device    ' DarkGray; Seg $s.DeviceText Gray; Eol
    Seg '  Windows   ' DarkGray; Seg $s.OsText Gray; Eol
    Seg '  Disk      ' DarkGray
    if ($s.DiskLow) { Seg ($s.DiskText + ' - low, Office needs about 5-10 GB') Yellow } else { Seg $s.DiskText Gray }
    Seg '    Power  ' DarkGray
    if ($s.PowerWarn) { Seg $s.PowerText Yellow } else { Seg $s.PowerText Gray }
    Eol
    Seg '  Context   ' DarkGray; Seg ($s.User + '  ->  setup runs as ' + (Get-RunAsText)) Gray; Eol
    Seg '  Office    ' DarkGray
    if ($s.Office) {
        $txt = ($s.Office.Products -join ', ') + '  ' + $s.Office.Version + ' ' + $s.Office.Platform
        if ($s.Office.Channel) { $txt += ', ' + $s.Office.Channel }
        if ($script:Cfg.RemoveExisting -and -not $script:Cfg.CustomXml) { Seg ($txt + '  (will be removed first)') Yellow } else { Seg $txt Yellow }
    } else { Seg 'No Click-to-Run Office installed' Gray }
    Eol
    Seg '  Internet  ' DarkGray
    if ($script:Net.Ok) { Seg $script:Net.Text Green } else { Seg ($script:Net.Text + ' - connect to a network first, then press T to retest') Red }
    Eol
    if ($s.Busy) { Seg '  Note      ' DarkGray; Seg 'Another Office setup or update is running right now - wait for it to finish.' Yellow; Eol }
    if ($s.Is32BitHost) { Seg '  Note      ' DarkGray; Seg 'This is 32-bit PowerShell; 64-bit PowerShell is recommended.' Yellow; Eol }
}

function Get-MainItems {
    $C = $script:Cfg
    $custom = [bool]$C.CustomXml
    $p = Get-CurrentProduct
    $fam = Get-CurrentFamily
    $items = @()
    $hint = 'about ' + (Format-Bytes (Get-ExpectedBytes)) + ' download'
    $items += @{ Key = 'install'; Label = 'Start installation'; Hot = 'I'; Color = 'Green'; Hint = $hint }
    $items += @{ Sep = $true; Label = '' }
    if ($custom) {
        $items += @{ Key = 'loadxml'; Label = 'Configuration'; Value = ('custom XML: ' + $C.CustomXml.Source); Hint = ('products: ' + (@($C.CustomXml.Products) -join ', ')) }
        $items += @{ Key = 'clearxml'; Label = 'Stop using the custom XML'; Value = '' }
    } else {
        $addons = 'None'
        if (@($C.AddOns).Count -gt 0) {
            $names = @()
            foreach ($d in $script:AddOnDefs) { if ($C.AddOns -contains $d.Key) { $names += $d.Name } }
            $addons = $names -join ', '
        }
        $arch = (Get-EffectiveArch) + '-bit'
        if ($script:Sys.IsArm) { $arch += ' (Arm64 optimised)' }
        $langs = Get-LangName $C.LangPrimary
        if ($C.LangPrimary -eq 'MatchOS') { $langs += ' (fallback ' + $C.Fallback + ')' }
        if (@($C.LangExtra).Count -gt 0) { $langs += ' + ' + ($C.LangExtra -join ', ') }
        $items += @{ Key = 'product'; Label = 'Product';        Value = $p.Name; Hint = $p.Id; Hot = 'P' }
        $items += @{ Key = 'addons';  Label = 'Add-ons';        Value = $addons }
        $items += @{ Key = 'arch';    Label = 'Architecture';   Value = $arch }
        $items += @{ Key = 'channel'; Label = 'Update channel'; Value = (Get-ChannelLabel $C.Channel); Disabled = ($fam.Channels.Count -lt 2) }
        $items += @{ Key = 'lang';    Label = 'Languages';      Value = $langs }
        $items += @{ Key = 'apps';    Label = 'Apps';           Value = (Get-AppsSummary) }
        $items += @{ Key = 'options'; Label = 'Options';        Value = (Get-OptionsSummary) }
    }
    $items += @{ Key = 'runas'; Label = 'Run setup as'; Value = (Get-RunAsText); Disabled = $script:Sys.IsSystem }
    $items += @{ Sep = $true; Label = '' }
    if (-not $custom) { $items += @{ Key = 'loadxml'; Label = 'Use a configuration XML instead (URL, USB or file)...' } }
    $items += @{ Key = 'viewxml'; Label = 'Preview the configuration XML'; Hot = 'X' }
    $items += @{ Key = 'savexml'; Label = 'Save the configuration XML to a file...' }
    $items += @{ Key = 'remove';  Label = 'Uninstall all Office (Click-to-Run)...' }
    $items += @{ Key = 'quit';    Label = 'Quit'; Hot = 'Q' }
    return , $items
}

function Edit-Product {
    $items = @()
    $idx = 0
    foreach ($p in $script:ProductDefs) {
        if ($p.Key -eq $script:Cfg.Product) { $idx = $items.Count }
        $items += @{ Label = $p.Name; Hint = ($p.Id + '  -  ' + $p.Hint); Key = $p.Key }
    }
    $r = Show-Menu -Id 'product' -Title 'Which Office product? It must match your license, or Office will not activate.' -Items $items -Index $idx
    if ($r.Action -eq 'select') { Set-Product $r.Item.Key }
}

function Edit-AddOns {
    $fam = Get-CurrentFamily
    $items = @()
    foreach ($d in $script:AddOnDefs) {
        if ($fam.AddOns.ContainsKey($d.Key)) {
            $items += @{ Label = $d.Name; Hint = ($fam.AddOns[$d.Key] + '  -  ' + $d.Hint); Key = $d.Key; Checked = ($script:Cfg.AddOns -contains $d.Key) }
        }
    }
    if ($items.Count -eq 0) { Show-Message 'No add-ons' @('There are no add-on products for this Office product.') Yellow; return }
    $r = Show-Menu -Id 'addons' -Title 'Add-on products (you need a license for each)' -Items $items -Multi
    if ($r.Action -eq 'ok') {
        $sel = @()
        foreach ($it in $r.Items) { if ($it.Checked) { $sel += $it.Key } }
        $script:Cfg.AddOns = $sel
    }
}

function Edit-Arch {
    if ($script:Sys.IsArm) {
        Show-Message 'Architecture' @('This is an Arm64 PC. Office is installed as 64-bit, which automatically includes the Arm-optimised components. 32-bit Office is not supported on Arm.') Cyan
        return
    }
    $items = @(
        @{ Label = '64-bit'; Hint = 'Recommended'; Key = '64' }
        @{ Label = '32-bit'; Hint = 'Only for old 32-bit add-ins or macros'; Key = '32' }
    )
    $idx = 0
    if ($script:Cfg.Arch -eq '32') { $idx = 1 }
    $r = Show-Menu -Id 'arch' -Title 'Architecture' -Items $items -Index $idx
    if ($r.Action -eq 'select') { $script:Cfg.Arch = $r.Item.Key }
}

function Edit-Channel {
    $fam = Get-CurrentFamily
    $items = @()
    $idx = 0
    foreach ($ch in $fam.Channels) {
        if ($ch -eq $script:Cfg.Channel) { $idx = $items.Count }
        $items += @{ Label = $script:ChannelDefs[$ch].Name; Hint = $script:ChannelDefs[$ch].Hint; Key = $ch }
    }
    $r = Show-Menu -Id 'channel' -Title 'Update channel' -Items $items -Index $idx
    if ($r.Action -eq 'select') { $script:Cfg.Channel = $r.Item.Key }
}

function Read-LangCode([string]$Title) {
    $t = Read-Line -Id 'langcode' -Title $Title -Help @('Type a culture code, for example en-us, de-de, fr-fr, ja-jp, pt-br or sr-latn-rs.')
    if ($null -eq $t) { return $null }
    $t = $t.Trim().ToLowerInvariant()
    if ($t -notmatch '^[a-z]{2,3}(-[a-z0-9]{2,4}){1,2}$') {
        Show-Message 'Not a language code' @('"' + $t + '" does not look like a culture code such as en-us.') Yellow
        return $null
    }
    return $t
}

function Edit-Languages {
    $C = $script:Cfg
    $items = @(@{ Label = 'Match the Windows display language'; Hint = 'MatchOS - recommended in OOBE'; Code = 'MatchOS' })
    $idx = 0
    foreach ($l in $script:LangDefs) {
        if ($l.Code -eq $C.LangPrimary) { $idx = $items.Count }
        $items += @{ Label = $l.Name; Hint = $l.Code; Code = $l.Code }
    }
    $items += @{ Label = 'Other - type a culture code...'; Code = '?' }
    $r = Show-Menu -Id 'langp' -Title 'Primary language (Office menus, shortcuts and help)' -Items $items -Index $idx
    if ($r.Action -ne 'select') { return }
    $code = $r.Item.Code
    if ($code -eq '?') { $code = Read-LangCode 'Primary language'; if (-not $code) { return } }
    $C.LangPrimary = $code
    $C.LangExtra = @($C.LangExtra | Where-Object { $_ -ne $code })

    $extra = @()
    foreach ($l in $script:LangDefs) {
        if ($l.Code -ne $code) { $extra += @{ Label = $l.Name; Hint = $l.Code; Code = $l.Code; Checked = ($C.LangExtra -contains $l.Code) } }
    }
    $r2 = Show-Menu -Id 'langx' -Title 'Additional languages (optional - each adds about 350 MB)' -Items $extra -Multi -Footer 'Up/Down move   Space tick/untick   N none   Enter done   Esc keep as is'
    if ($r2.Action -eq 'ok') {
        $sel = @()
        foreach ($it in $r2.Items) { if ($it.Checked) { $sel += $it.Code } }
        $C.LangExtra = $sel
    }
}

function Edit-Apps {
    $items = @()
    foreach ($a in $script:AppDefs) {
        $items += @{ Label = $a.Name; Hint = $a.Hint; Key = $a.Key; Checked = [bool]$script:Cfg.Apps[$a.Key] }
    }
    $r = Show-Menu -Id 'apps' -Title 'Apps to install (ticked = installed)' -Items $items -Multi
    if ($r.Action -eq 'ok') {
        foreach ($it in $r.Items) { $script:Cfg.Apps[$it.Key] = [bool]$it.Checked }
    }
}

function Edit-Options {
    $idx = 0
    while ($true) {
        $C = $script:Cfg
        $fam = Get-CurrentFamily
        $company = '(none)'
        if ($C.Company) { $company = $C.Company }
        $key = '(none)'
        if ($C.PidKey) { $key = $C.PidKey.Substring(0, 5) + '-*****-*****-*****-' + $C.PidKey.Substring($C.PidKey.Length - 5) }
        $items = @(
            @{ Key = 'RemoveExisting';  Label = 'Remove existing Office first';        Checked = $C.RemoveExisting;  Hint = 'Click-to-Run (e.g. OEM pre-installed) and old MSI Office' }
            @{ Key = 'ForceClose';      Label = 'Force-close running Office apps';     Checked = $C.ForceClose }
            @{ Key = 'Updates';         Label = 'Automatic Office updates';            Checked = $C.Updates }
            @{ Key = 'SharedComputer';  Label = 'Shared computer activation';          Checked = $C.SharedComputer;  Disabled = (-not $fam.Subscription); Hint = 'RDS / multi-user devices' }
            @{ Key = 'DeviceLicensing'; Label = 'Device-based licensing';              Checked = $C.DeviceLicensing; Disabled = (-not $fam.Subscription); Hint = 'Only with device licenses' }
            @{ Key = 'ShowOfficeUi';    Label = 'Show the Office installer window';    Checked = $C.ShowOfficeUi;    Hint = 'Usually not visible when running as SYSTEM' }
            @{ Key = 'AutoReboot';      Label = 'Restart automatically when finished'; Checked = $C.AutoReboot }
            @{ Sep = $true; Label = '' }
            @{ Key = 'Company';  Label = 'Company name';      Value = $company }
            @{ Key = 'PidKey';   Label = 'Product key';       Value = $key; Disabled = $fam.Subscription; Hint = 'MAK or retail key (optional)' }
            @{ Key = 'Fallback'; Label = 'Fallback language'; Value = $C.Fallback; Hint = 'Used when Windows language is not available' }
            @{ Sep = $true; Label = '' }
            @{ Key = 'done'; Label = 'Done'; Color = 'Green' }
        )
        $r = Show-Menu -Id 'options' -Title 'Options' -Items $items -Index $idx -Footer 'Up/Down move   Enter/Space change   Esc back'
        if ($r.Action -ne 'select') { return }
        $idx = $r.Index
        $k = $r.Item.Key
        if ($k -eq 'done') { return }
        if ($r.Item.ContainsKey('Checked')) { $C[$k] = -not $C[$k] }
        elseif ($k -eq 'Company') {
            $t = Read-Line -Id 'company' -Title 'Company name' -Help @('Shown in Office (File > Info > Properties). Leave empty for none.') -Default $C.Company
            if ($null -ne $t) { $C.Company = $t.Trim() }
        } elseif ($k -eq 'PidKey') {
            $t = Read-Line -Id 'pidkey' -Title 'Product key' -Help @('Format XXXXX-XXXXX-XXXXX-XXXXX-XXXXX. Leave empty to use KMS (volume) or activate later.') -Default $C.PidKey
            if ($null -ne $t) {
                $t = $t.Trim().ToUpperInvariant()
                if ($t -eq '' -or $t -match '^([A-Z0-9]{5}-){4}[A-Z0-9]{5}$') { $C.PidKey = $t }
                else { Show-Message 'Invalid key' @('A product key looks like XXXXX-XXXXX-XXXXX-XXXXX-XXXXX.') Yellow }
            }
        } elseif ($k -eq 'Fallback') {
            $t = Read-LangCode 'Fallback language'
            if ($t) { $C.Fallback = $t }
        }
    }
}

function Edit-RunAs {
    $items = @(
        @{ Label = 'SYSTEM (temporary scheduled task)'; Hint = 'Recommended - same as Intune / ConfigMgr'; Key = 'system' }
        @{ Label = ('Current context (' + $script:Sys.User + ')'); Hint = 'Fallback if Task Scheduler is unavailable'; Key = 'user' }
    )
    $idx = 0
    if (-not $script:Cfg.RunAsSystem) { $idx = 1 }
    $r = Show-Menu -Id 'runas' -Title 'Run setup.exe as' -Items $items -Index $idx
    if ($r.Action -eq 'select') { $script:Cfg.RunAsSystem = ($r.Item.Key -eq 'system') }
}

function Edit-CustomXml {
    $items = @()
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
        try {
            if (-not $d.IsReady) { continue }
            if (@('Removable', 'Fixed', 'Network') -notcontains [string]$d.DriveType) { continue }
            if ($d.Name -eq ($env:SystemDrive + '\')) { continue }
            foreach ($f in @(Get-ChildItem -LiteralPath $d.RootDirectory.FullName -Filter '*.xml' -File -ErrorAction SilentlyContinue | Select-Object -First 8)) {
                $items += @{ Label = $f.FullName; Hint = (Format-Bytes $f.Length); Path = $f.FullName }
            }
        } catch { }
    }
    foreach ($f in @(Get-ChildItem -LiteralPath $script:WorkDir -Filter '*.xml' -File -ErrorAction SilentlyContinue)) {
        if ($f.Name -ne 'install.xml' -and $f.Name -ne 'remove.xml') { $items += @{ Label = $f.FullName; Hint = (Format-Bytes $f.Length); Path = $f.FullName } }
    }
    $items += @{ Label = 'Type a URL or a path...'; Path = '?'; Color = 'Cyan' }
    $r = Show-Menu -Id 'loadxml' -Title 'Use an existing configuration XML (for example from config.office.com)' -Items $items -Index ($items.Count - 1) -Intro {
        Write-Wrapped 'XML files found in the root of other drives (USB sticks) are listed below. Logging is redirected so progress can still be shown, and a silent Display element is added if the file has none.' DarkGray
    }
    if ($r.Action -ne 'select') { return }
    $src = $r.Item.Path
    if ($src -eq '?') {
        $src = Read-Line -Id 'xmlsrc' -Title 'URL or path of the configuration XML' -Help @('Examples:  https://example.com/office.xml    D:\configuration.xml')
        if (-not $src) { return }
    }
    try {
        $x = Import-CustomXml $src
        $script:Cfg.CustomXml = $x
        $lines = @('Source: ' + $src)
        if (@($x.Products).Count -gt 0) { $lines += ('Products: ' + ($x.Products -join ', ')) }
        if ($x.IsRemove) { $lines += 'Note: this file also contains a <Remove> element.' }
        if (@($x.Products).Count -eq 0) { $lines += 'Warning: the file has no <Add><Product> entries, so nothing will be installed.' }
        Show-Message 'Configuration XML loaded' $lines Green
    } catch {
        Show-Message 'Could not use that XML' @($_.Exception.Message) Red
    }
}

function Save-ConfigXml {
    $default = Join-Path $script:WorkDir 'configuration.xml'
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
        try { if ($d.IsReady -and [string]$d.DriveType -eq 'Removable') { $default = Join-Path $d.RootDirectory.FullName 'o365-configuration.xml'; break } } catch { }
    }
    $t = Read-Line -Id 'savexml' -Title 'Save the configuration XML as' -Help @('The file can be used later with:  setup.exe /configure <file>   or loaded again here.') -Default $default
    if (-not $t) { return }
    try {
        $dir = Split-Path -Parent $t
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Force -Path $dir }
        Write-Utf8File $t (New-InstallXml)
        Show-Message 'Saved' @($t) Green
    } catch {
        Show-Message 'Could not save the file' @($_.Exception.Message) Red
    }
}

function Show-XmlPreview {
    $lines = @()
    if ($script:Cfg.RemoveExisting -and $script:Sys.Office -and -not $script:Cfg.CustomXml) {
        $lines += '<!-- Pass 1: remove the existing Office (remove.xml) -->'
        $lines += @((New-RemoveXml) -split "`r?`n")
        $lines += ''
        $lines += '<!-- Pass 2: install (install.xml) -->'
    }
    $lines += @((New-InstallXml) -split "`r?`n")
    Show-Pager 'Configuration XML' $lines
}

function Invoke-RemoveAll {
    $o = Get-ExistingOffice
    $details = @()
    if ($o) { $details += ('Installed now: ' + ($o.Products -join ', ') + '  ' + $o.Version) }
    else { $details += 'No Click-to-Run Office was detected. You can still run the removal to clean up a partial install.' }
    $details += 'This uses the Office Deployment Tool with <Remove All="TRUE"/>.'
    if (Confirm-Choice 'Remove ALL Click-to-Run Office products from this PC?' $details) {
        return (Start-InstallFlow 'remove')
    }
    return 'menu'
}

function Test-ReadyToInstall {
    $C = $script:Cfg
    if (-not $C.CustomXml) {
        $any = $false
        foreach ($a in $script:AppDefs) { if ($C.Apps[$a.Key]) { $any = $true } }
        if (-not $any) { Show-Message 'Nothing to install' @('Every app is unticked. Choose at least one app under "Apps".') Yellow; return $false }
    }
    if (-not $script:Net.Ok) {
        if (-not (Confirm-Choice 'The Office CDN could not be reached. Try anyway?' @($script:Net.Text, 'Office downloads from the internet, so the install will fail without a connection.'))) { return $false }
    }
    if ($script:Sys.Office -and $C.RemoveExisting -and -not $C.CustomXml) {
        $d = @('Installed now: ' + ($script:Sys.Office.Products -join ', '), 'It will be removed first, then the new Office is installed.')
        if (-not (Confirm-Choice 'Office is already installed. Remove it and continue?' $d -DefaultYes)) { return $false }
    }
    return $true
}

function Show-MainMenu {
    $idx = 0
    while ($true) {
        $items = Get-MainItems
        $r = Show-Menu -Id 'main' -Items $items -Index $idx -Intro { Show-SysInfo } -HotKeys @('T') -Footer 'Up/Down move   Enter select   I install   X preview XML   T retest network   Q quit'
        if ($r.Action -eq 'cancel') {
            if (Confirm-Choice 'Quit without installing?') { return }
            continue
        }
        $idx = $r.Index
        if ($r.Action -eq 'key') {
            if ($r.Key -eq 'T') {
                Reset-Frame
                $script:Net = Test-OfficeCdn
                $script:Sys = Get-SystemInfo
            }
            continue
        }
        $key = $r.Item.Key
        $next = 'menu'
        if ($key -eq 'quit') { return }
        elseif ($key -eq 'install') { if (Test-ReadyToInstall) { $next = Start-InstallFlow 'install' } }
        elseif ($key -eq 'product') { Edit-Product }
        elseif ($key -eq 'addons') { Edit-AddOns }
        elseif ($key -eq 'arch') { Edit-Arch }
        elseif ($key -eq 'channel') { Edit-Channel }
        elseif ($key -eq 'lang') { Edit-Languages }
        elseif ($key -eq 'apps') { Edit-Apps }
        elseif ($key -eq 'options') { Edit-Options }
        elseif ($key -eq 'runas') { Edit-RunAs }
        elseif ($key -eq 'loadxml') { Edit-CustomXml }
        elseif ($key -eq 'clearxml') { $script:Cfg.CustomXml = $null }
        elseif ($key -eq 'viewxml') { Show-XmlPreview }
        elseif ($key -eq 'savexml') { Save-ConfigXml }
        elseif ($key -eq 'remove') { $next = Invoke-RemoveAll }
        if ($next -eq 'quit') { return }
        Reset-Frame
    }
}

# ============================================================================
#  Parameters -> configuration
# ============================================================================

function Split-List($Values) {
    $out = @()
    foreach ($v in @($Values)) { foreach ($part in ([string]$v -split '[,;\s]+')) { if ($part) { $out += $part } } }
    return , $out
}

function Set-ConfigFromParams {
    $C = $script:Cfg
    $o = $script:Opt
    if ($o.Product) {
        $p = Get-ProductDef $o.Product
        if (-not $p) {
            $valid = ($script:ProductDefs | ForEach-Object { $_.Key }) -join ', '
            throw ('Unknown -Product "' + $o.Product + '". Use one of: ' + $valid)
        }
        Set-Product $p.Key
    }
    if ($o.Channel) {
        $fam = Get-CurrentFamily
        $match = $fam.Channels | Where-Object { $_ -eq $o.Channel } | Select-Object -First 1
        if (-not $match) { throw ('Channel "' + $o.Channel + '" is not valid for this product. Use one of: ' + ($fam.Channels -join ', ')) }
        $C.Channel = $match
    }
    if ($o.Arch) {
        $a = ([string]$o.Arch) -replace '[^0-9]', ''
        if ($a -ne '64' -and $a -ne '32') { throw '-Arch must be 64 or 32.' }
        $C.Arch = $a
    }
    if ($o.Language) {
        $langs = Split-List $o.Language
        $norm = @()
        foreach ($l in $langs) { if ($l -eq 'MatchOS') { $norm += 'MatchOS' } else { $norm += $l.ToLowerInvariant() } }
        if ($norm.Count -gt 0) {
            $C.LangPrimary = $norm[0]
            $C.LangExtra = @($norm | Select-Object -Skip 1)
        }
    }
    if ($o.Exclude) {
        foreach ($e in (Split-List $o.Exclude)) {
            $hit = $false
            foreach ($a in $script:AppDefs) {
                if ($a.Key -eq $e -or $a.Ids -contains $e -or $a.Name -eq $e) { $C.Apps[$a.Key] = $false; $hit = $true }
            }
            if (-not $hit) { throw ('Unknown app in -Exclude: ' + $e + '. Use: ' + (($script:AppDefs | ForEach-Object { $_.Key }) -join ', ')) }
        }
    }
    if ($o.AddOn) {
        $fam = Get-CurrentFamily
        $sel = @()
        foreach ($x in (Split-List $o.AddOn)) {
            $d = $script:AddOnDefs | Where-Object { $_.Key -eq $x } | Select-Object -First 1
            if (-not $d -or -not $fam.AddOns.ContainsKey($d.Key)) { throw ('Add-on "' + $x + '" is not available for this product. Use: ' + ($fam.AddOns.Keys -join ', ')) }
            $sel += $d.Key
        }
        $C.AddOns = $sel
    }
    if ($o.Company) { $C.Company = $o.Company }
    if ($o.ProductKey) { $C.PidKey = $o.ProductKey.Trim().ToUpperInvariant() }
    if ($o.SharedComputer) { $C.SharedComputer = $true }
    if ($o.KeepExisting) { $C.RemoveExisting = $false }
    if ($o.Reboot) { $C.AutoReboot = $true }
    if ($o.NoSystem) { $C.RunAsSystem = $false }
    if ($o.ConfigXml) { $C.CustomXml = Import-CustomXml $o.ConfigXml }
}

# ============================================================================
#  Entry point
# ============================================================================

function Start-OobeO365 {
    if ($PSVersionTable.PSVersion.Major -lt 5) {
        Write-Host 'OOBE-O365 needs Windows PowerShell 5.1 or later.' -ForegroundColor Red
        return
    }
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    Initialize-Network
    Initialize-Console
    $script:WorkDir = $script:Opt.WorkDir
    $script:LogDir = Join-Path $script:WorkDir 'Logs'
    $oldCursor = $true
    try { $oldCursor = [Console]::CursorVisible } catch { }

    try {
        if (-not $script:UiPlain) {
            Start-Frame 'boot'
            Show-Banner
            Eol
            Seg '  Checking this PC and the connection to the Office CDN...' Gray; Eol
            Complete-Frame
        }
        $script:Sys = Get-SystemInfo
        if (-not $script:Sys.IsAdmin) {
            Reset-Frame
            Show-Message 'Administrator rights are required' @('Run this from the OOBE command prompt (Shift+F10), or from an elevated PowerShell window.') Red
            return
        }
        $script:Net = Test-OfficeCdn
        $script:Cfg = New-DefaultConfig
        try {
            Set-ConfigFromParams
        } catch {
            if ($script:Opt.Unattended -or $script:UiPlain) { Write-Host ('ERROR: ' + $_.Exception.Message) -ForegroundColor Red; return }
            Show-Message 'A parameter was ignored' @($_.Exception.Message) Yellow
        }

        if ($script:Opt.Unattended) {
            if (-not $script:Net.Ok) { Write-Host ('WARNING: ' + $script:Net.Text) -ForegroundColor Yellow }
            $null = Start-InstallFlow 'install'
            return
        }
        if ($script:UiPlain) {
            Write-Host 'No interactive console was found. Run it in a console window, or add -Unattended to install with the defaults and parameters.' -ForegroundColor Yellow
            return
        }
        Show-MainMenu
    } finally {
        try { [Console]::TreatControlCAsInput = $false } catch { }
        try { [Console]::CursorVisible = $oldCursor } catch { }
        try { if ($null -ne $script:OldTitle) { $Host.UI.RawUI.WindowTitle = $script:OldTitle } } catch { }
        Set-KeepAwake $false
        if (-not $script:UiPlain) {
            Reset-Frame
            Clear-Host
            Write-Host ''
            Write-Host '  OOBE-O365 finished.' -ForegroundColor Cyan
            Write-Host ('  Files and logs: ' + $script:WorkDir) -ForegroundColor DarkGray
            Write-Host '  Close this window to continue Windows setup, or type o365 again to re-run (USB).' -ForegroundColor DarkGray
            Write-Host ''
        }
    }
}

$script:Opt = @{
    Product        = $Product
    Channel        = $Channel
    Arch           = $Arch
    Language       = $Language
    Exclude        = $Exclude
    AddOn          = $AddOn
    ConfigXml      = $ConfigXml
    Company        = $Company
    ProductKey     = $ProductKey
    SharedComputer = [bool]$SharedComputer
    KeepExisting   = [bool]$KeepExisting
    Unattended     = [bool]$Unattended
    Reboot         = [bool]$Reboot
    NoSystem       = [bool]$NoSystem
    Ascii          = [bool]$Ascii
    WorkDir        = $WorkDir
}
if (-not $script:Opt.WorkDir) { $script:Opt.WorkDir = Join-Path $env:ProgramData 'OOBE-O365' }

Start-OobeO365
