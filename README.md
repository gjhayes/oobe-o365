# OOBE-O365

An interactive Microsoft 365 Apps / Office installer that you start from the
Windows 11 OOBE command prompt (**Shift+F10**). It runs on what ships with Windows
(Windows PowerShell 5.1, .NET and Task Scheduler), so there is nothing to install first.

There is also an [Adobe Lightroom / Creative Cloud installer](#adobe-lightroom--creative-cloud-adobeps1)
that installs only what the Adobe apps you use need, and a
[quiet script](#quiet-no-ads-tips-or-pop-ups-in-windows-and-adobe-quietps1) that turns off
the ads, tips and pop-ups in Windows, Edge and Adobe's apps.

```
  OOBE-O365   Microsoft 365 Apps / Office installer                         v1.0.0
  ────────────────────────────────────────────────────────────────────────────────
  Device    Dell Inc. Latitude 7450  ·  DESKTOP-4KQ2M1  ·  16 GB RAM
  Windows   Windows 11 Pro 25H2  (build 26200.7171, AMD64)
  Disk      C: 412.80 GB free    Power  AC power (battery 81%)
  Context   DESKTOP-4KQ2M1\defaultuser0  ->  setup runs as SYSTEM (via a temporary scheduled task)
  Office    O365HomePremRetail  16.0.19328.20190 x64, Current Channel  (will be removed first)
  Internet  Office CDN reachable

  > Start installation [I]  about 2.70 GB download
    ────────────────────────
     Product          Microsoft 365 Apps for enterprise [P]  O365ProPlusRetail
     Add-ons          None
     Architecture     64-bit
     Update channel   Current Channel
     Languages        Match Windows (fallback en-us)
     Apps             9 of 11  (without Publisher, Skype for Business)
     Options          remove old Office, force-close apps, auto-updates
     Run setup as     SYSTEM (via a temporary scheduled task)
    ────────────────────────
     Use a configuration XML instead (URL, USB or file)...
     Preview the configuration XML [X]
     Save the configuration XML to a file...
     Uninstall all Office (Click-to-Run)...
     Quit [Q]

  Up/Down move   Enter select   I install   X preview XML   T retest network   Q quit
```

## Quick start

1. At any OOBE screen, connect to the internet (Wi-Fi or cable), then press **Shift+F10**
   (on some laptops **Shift+Fn+F10**).
2. Type `powershell` and press **Enter**.
3. In PowerShell, type:

   ```
   irm gjhayes.github.io/oobe-o365|iex
   ```

4. Press **Enter** on *Start installation* to accept the defaults, or change any line first.
5. When it says **SUCCESS**, close the window and carry on with OOBE.

Nothing is downloaded or installed until you choose *Start installation*.

> **Why two steps?** Microsoft Defender blocks the one-line form
> `powershell "irm ...|iex"` typed at a cmd prompt, and cmd only says
> **Access is denied.** Typed inside PowerShell, the same command isn't blocked.

### Other ways to start it

* **On a network you don't trust:** add `https://` so the first request is encrypted too:
  `irm https://gjhayes.github.io/oobe-o365|iex`. Without it, PowerShell asks over plain
  HTTP first and GitHub redirects it to HTTPS.
* **Straight from the repository** (doesn't depend on GitHub Pages):
  `irm https://raw.githubusercontent.com/gjhayes/oobe-o365/main/o365.ps1|iex`
* **USB stick:** copy `o365.cmd` and `o365.ps1` to the root of a USB stick and type `D:\o365`
  (use the stick's drive letter). `o365.cmd` runs the copy on the stick, or downloads the
  latest one if `o365.ps1` is missing.

## What it does

| Step | Detail |
| --- | --- |
| Pre-flight | Shows device, Windows build and arch (x64 / Arm64), free disk, battery or AC power, current user, any existing Click-to-Run Office (e.g. OEM pre-installed Microsoft 365 in several languages), whether another Office setup is running, and whether the Office CDN is reachable. |
| Configure | Arrow-key menus for product, add-ons (Visio / Project / Access Runtime), 32/64-bit, update channel, languages, which apps, and options. Each choice is checked against the product: LTSC is locked to its PerpetualVL channel, shared computer activation is only offered for subscriptions, a product key only for volume / retail, and Visio / Project get supported languages (en-gb maps to en-us, fr-ca to fr-fr, es-mx to es-es). |
| Download ODT | Gets `setup.exe` from `https://officecdn.microsoft.com/pr/wsus/setup.exe` with a live progress bar. If that fails, it reads the Microsoft Download Center page and extracts the current `officedeploymenttool_*.exe` instead. |
| Verify | Checks that `setup.exe` has a valid Authenticode signature from Microsoft Corporation before running it. |
| Remove old Office | If Click-to-Run Office is already installed and *Remove existing Office first* is on, it runs a separate `<Remove All="TRUE"/>` pass first. The install XML also has `<RemoveMSI/>` for old MSI Office. |
| Install as SYSTEM | Registers a temporary scheduled task (`OOBE-O365-Setup`, runs as SYSTEM, highest privileges, normal priority, allowed on battery, 6 h limit) that runs `setup.exe /configure install.xml`, then deletes the task. If Task Scheduler is unavailable it falls back to the current (admin) context. If the console already runs as SYSTEM, it runs setup directly. |
| Live progress | Step checklist, progress bar, status, data downloaded and speed, disk space used, elapsed time and ETA, which account setup runs as, and the latest Click-to-Run log line. Press **L** for a live log panel and **C** to cancel. The PC is kept awake while it runs. |
| Verify install | Reads `HKLM\SOFTWARE\Microsoft\Office\ClickToRun\Configuration` to confirm the products, version, platform and channel. |
| Finish | Success or failure summary. On failure it shows the exit code, what it usually means, and recent log lines that mention errors. Then: back to the menu, restart now, view the log, or quit. It can also restart automatically. |

### About the progress percentage

Click-to-Run has no supported progress API (setup only returns an exit code), so the
percentage is an **estimate**. It compares the data downloaded so far with the expected
download size for your choices (about 2.7 GB for the full suite in one language, plus
about 350 MB per extra language and about 400 MB per add-on), and shows a "finishing"
phase once downloading stops. The figures shown with it are real measurements: data
downloaded, speed, disk used, elapsed time, the Click-to-Run processes and the log.

## Keys

| Where | Keys |
| --- | --- |
| Any list | Up/Down, PgUp/PgDn, Home/End, Enter select, Esc back, letter shown in `[ ]` jumps straight to that item |
| Tick lists (apps, languages, add-ons) | Space tick/untick, A all, N none, Enter done |
| Main menu | I install, X preview XML, T retest network, Q quit |
| While installing | L show/hide live log, C (or Ctrl+C) cancel |
| Text boxes | Enter OK, Esc cancel, Ctrl+V or right-click paste |

## Products

The product ID must match your license, or Office will not activate. The mapping
follows Microsoft's
[product ID list](https://learn.microsoft.com/troubleshoot/microsoft-365-apps/office-suite-issues/product-ids-supported-office-deployment-click-to-run).

| `-Product` | Installs | Typical license |
| --- | --- | --- |
| `M365Enterprise` (default) | `O365ProPlusRetail` | Microsoft 365 / Office 365 E3, E5 |
| `M365EnterpriseNoTeams` | `O365ProPlusEEANoTeamsRetail` | Microsoft 365 Apps for enterprise plan, E3/E5 (no Teams) |
| `M365Business` | `O365BusinessRetail` | Business Standard, Business Premium |
| `M365BusinessNoTeams` | `O365BusinessEEANoTeamsRetail` | Microsoft 365 Apps for business plan, Business (no Teams) |
| `M365Home` | `O365HomePremRetail` | Microsoft 365 Family / Personal |
| `LTSC2024` | `ProPlus2024Volume` | Office LTSC Professional Plus 2024 (KMS / MAK) |
| `LTSCStd2024` | `Standard2024Volume` | Office LTSC Standard 2024 |
| `LTSC2021` | `ProPlus2021Volume` | Office LTSC Professional Plus 2021 |
| `Pro2024` | `Professional2024Retail` | Office Professional 2024 (retail) |
| `HomeBusiness2024` | `HomeBusiness2024Retail` | Office Home & Business 2024 |
| `Home2024` | `Home2024Retail` | Office Home 2024 |

Add-ons (`-AddOn Visio,Project,AccessRuntime`) use the matching product for each family:
`VisioProRetail` / `ProjectProRetail` for subscriptions, `VisioPro2024Volume` /
`ProjectPro2024Volume` for LTSC 2024, and so on.

## Using your own configuration XML

Choose *Use a configuration XML instead* to load a file from the
[Office Customization Tool](https://config.office.com), either by URL or from a file.
XML files in the root of any USB stick are listed for you. The file is used as it is,
except that:

* `<Logging>` is pointed at `C:\ProgramData\OOBE-O365\Logs`, so progress and errors can be shown;
* `<Display Level="None" AcceptEULA="TRUE"/>` is added if the file has no `<Display>` element.

Note that a `SourcePath` on a network share will not work from OOBE: the SYSTEM account
has no network credentials there. A local or USB path works.

## Parameters and unattended use

Parameters pre-fill the menu. Add `-Unattended` to skip the menu and install straight away.

```powershell
# From the web, with parameters
& ([scriptblock]::Create((irm gjhayes.github.io/oobe-o365))) -Unattended -Product M365Business -Exclude Access,Publisher -Reboot

# From a USB stick (cmd)
D:\o365 -Unattended -Product LTSC2024 -Language de-de,en-us -ProductKey XXXXX-XXXXX-XXXXX-XXXXX-XXXXX
```

| Parameter | Meaning |
| --- | --- |
| `-Product` | Product key from the table above |
| `-Channel` | `Current`, `MonthlyEnterprise`, `SemiAnnual`, `CurrentPreview`, `SemiAnnualPreview`, `BetaChannel` (LTSC and retail products have a fixed channel) |
| `-Arch` | `64` (default) or `32`; Arm64 PCs always get 64-bit |
| `-Language` | First is the primary language. `MatchOS` (default) matches Windows, e.g. `MatchOS,en-us` or `de-de,fr-fr` |
| `-Exclude` | `Word, Excel, PowerPoint, Outlook, OutlookForWindows, OneNote, Access, Teams, OneDrive, Publisher, Lync` |
| `-AddOn` | `Visio`, `Project`, `AccessRuntime` |
| `-ConfigXml` | URL or path of your own configuration XML |
| `-Company` | Company name written into Office |
| `-ProductKey` | MAK or retail key (non-subscription products), sets `AUTOACTIVATE=1` |
| `-SharedComputer` | Shared computer activation (subscriptions) |
| `-KeepExisting` | Don't remove an existing Office first |
| `-Reboot` | Restart after a successful install (15-second countdown) |
| `-NoSystem` | Run setup in the current context instead of as SYSTEM |
| `-Ascii` | Plain ASCII bars and lines, for consoles without the box-drawing font |
| `-WorkDir` | Working folder (default `C:\ProgramData\OOBE-O365`) |

## Files and logs

Everything is in `C:\ProgramData\OOBE-O365`:

* `setup.exe`: the Office Deployment Tool
* `install.xml` / `remove.xml`: the exact configurations that were run
* `Logs\`: the ODT and Click-to-Run logs for the run, including copies of the
  `%COMPUTERNAME%-*.log` files from `C:\Windows\Temp`

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| `Access is denied.` straight after typing the command | You typed the one-line `powershell "irm ...\|iex"` at the cmd prompt, and Microsoft Defender blocked it. Type `powershell`, press Enter, then `irm gjhayes.github.io/oobe-o365\|iex`. |
| `Office CDN not reachable` | No internet yet. Connect on the OOBE network screen, then press **T** on the main menu to retest. Proxies that need sign-in won't work in OOBE. |
| Exit code `17002` | Usually another Office install or update was running, an existing Office conflicts (turn on *Remove existing Office first*), or the product or language isn't on that channel. |
| Exit code `17004` | The content couldn't be downloaded for that product, language or channel, or the CDN was blocked. |
| Exit code `17006` | Office apps were open. Turn on *Force-close running Office apps*. |
| Office installed but won't activate | The product ID doesn't match the license. Check the products table. |
| Garbled bars or lines | The console font doesn't have the box-drawing characters. Run with `-Ascii`. |
| Half-finished install after a cancel | Use *Uninstall all Office* from the main menu, then install again. |

Whatever the error, the full logs are in `C:\ProgramData\OOBE-O365\Logs`, and **View the
latest setup log** on the result screen shows them in place.

## Adobe Lightroom / Creative Cloud (adobe.ps1)

Same idea for Adobe. Shift+F10, type `powershell`, press Enter, then:

```
irm gjhayes.github.io/oobe-o365/adobe|iex
```

Adobe apps come from the Adobe account, so nothing can install Lightroom or Photoshop
before someone signs in with that Adobe ID. The tool asks which Adobe apps get used
and takes the lightest route:

| Apps ticked | What it installs |
| --- | --- |
| Lightroom only | Lightroom from the **Microsoft Store**, with no Creative Cloud app. It works with any plan that includes Lightroom. Store apps install per Windows user, so in Windows setup (OOBE) it is **queued**: about a minute after the first sign-in, a window opens and installs it. |
| Lightroom Classic, Photoshop or anything else | Only the **Creative Cloud app**, straight away. After signing in to Windows, open Creative Cloud, sign in with the Adobe ID and install just the apps you use. |

Every current Adobe plan with Lightroom (the Lightroom plan since January 2025, the
Photography plan, Creative Cloud Pro) includes both Lightroom and Lightroom Classic, so
the question is which one gets used. Don't know? On a phone, sign in at `account.adobe.com/plans`. **H** on the
main menu explains what each plan includes and the difference between Lightroom and
Lightroom Classic. If you still don't know, choose *Install with: Creative Cloud app*:
once signed in, it lists exactly the apps the plan includes.

Parameters: `-App Lightroom,LightroomClassic,Photoshop,Other`, `-Method Auto|CreativeCloud`,
`-Unattended`, `-Ascii`, `-WorkDir`. For example:

```powershell
& ([scriptblock]::Create((irm gjhayes.github.io/oobe-o365/adobe))) -App Lightroom -Unattended
```

From a USB stick, copy `adobe.cmd` and `adobe.ps1` and type `D:\adobe`.

Details:

* The Creative Cloud installer comes from Adobe's own download link and is checked for
  Adobe's code signature before it runs. It runs with `--mode=stub` (the switch the
  winget package uses). If that doesn't install it, the result screen offers
  *Run Adobe's installer with its own window*.
* The Lightroom queue is a scheduled task, *OOBE-Adobe Lightroom*. It runs
  `C:\ProgramData\OOBE-Adobe\lightroom-at-signin.ps1` for the first real user (not the
  setup account), uses `winget` with the Store's Lightroom (ID `9PNLG4ZG0XGJ`), and
  deletes itself after 30 days. If the install fails, it opens the Store page instead.
  To cancel it, run the tool again and choose *Cancel the queued Lightroom install*.

## Quiet: no ads, tips or pop-ups in Windows and Adobe (quiet.ps1)

Turns off the things Windows, Edge and Adobe use to sell more or to nudge, and leaves
everything working. Best on the finished PC: right-click Start, choose
*Terminal (Admin)*, then:

```
irm gjhayes.github.io/oobe-o365/quiet|iex
```

It also works in Windows setup (Shift+F10, `powershell`). Each part is a tick box, and
nothing changes until you choose *Make this PC quiet*:

| Part | What it does |
| --- | --- |
| **Windows** | |
| No Windows tips, ads or "finish setting up" screens (`Tips`) | The switches in Settings for tips and suggestions, the welcome screen after updates, "Let's finish setting up your device", suggestions in Start and Settings, fun facts on the lock screen, OneDrive and Microsoft 365 offers in File Explorer and Start, apps Windows installs to promote them, and personalised ads. |
| Fewer Windows notifications (`Alerts`) | Notifications off for Tips, Feedback Hub, Xbox, Game Bar, Microsoft News and Windows' "Suggested" notifications; no suggested actions after copying a date or phone number. Windows Security only notifies when something needs action (the `DisableEnhancedNotifications` policy); it still protects and warns. |
| Simpler taskbar (`Taskbar`) | Hides the Widgets button (the `AllowNewsAndInterests` policy, and news and interests on Windows 10) and the Task View button. |
| Start menu search finds only what is on this PC (`Search`) | No Bing web results (the `DisableSearchBoxSuggestions` policy) and no search highlights. |
| Edge without the news feed, shopping and offers (`Edge`) | Edge policies: no news on new tabs, welcome tour, feature tips, full-page offers, "make Edge and Bing your default" or "open PDFs in Edge" prompts, shopping coupons, Rewards, sidebar or Acrobat offer on PDFs. |
| Websites cannot send notifications (`Sites`) | Scam sites ask to "Allow notifications" and then show fake virus warnings. Edge and Chrome block all site notifications (`DefaultNotificationsSetting` = 2), even from sites allowed before; Firefox blocks new requests. |
| **Adobe** | |
| Creative Cloud stays closed at sign-in (`AdobeStartup`) | The same switch as Task Manager > Startup apps, for the Creative Cloud app and other Adobe startup entries. No tray icon or pop-ups when Windows starts. Adobe apps still start it in the background when they need it (that is how the subscription is checked). |
| No Adobe pop-up notifications (`AdobeAlerts`) | Turns off Windows notifications for Adobe's apps (Creative Cloud, Acrobat, Lightroom, Adobe's notification client), as Settings > System > Notifications would. |
| Acrobat and Reader without the sales pitch (`Acrobat`) | Sets Adobe's own administrator policies (`HKLM\SOFTWARE\Policies\Adobe\...\FeatureLockDown`): no upgrade or free-trial offers, in-app messages, welcome tour, What's New, "make Acrobat your PDF app" pop-up, AI Assistant or automatic Adobe Express installs. They apply even if Acrobat or Reader is installed later. |
| Hide "Creative Cloud Files" in File Explorer (`AdobeFiles`) | Removes only the entry in the left-hand list. The files stay. |
| **Keep it that way** (`Recheck`) | A scheduled task, *OOBE-Quiet*, runs a minute after each sign-in as SYSTEM, with no window, and applies the ticks again. It covers apps installed later and Windows updates that switch things back on. |

As an administrator, it covers every account on the PC and the default profile, so
accounts made later get it too. Without admin rights, it only changes that account's own
settings (not Edge, websites, Acrobat or the sign-in task).

Things to know:

* Edge and Chrome show *Managed by your organization* once their policies are set. That
  is these settings, nothing else.
* Microsoft documents the Widgets policy for Pro, Enterprise and Education. On Windows 11
  Home, if the Widgets button is still there after a restart, turn it off in
  *Taskbar settings* (Windows may not let a script change that switch).
* Explorer, Start and the taskbar pick up the changes after a restart or sign-out; Edge
  after it is closed and opened again.

Left alone on purpose: Windows Update, Windows Security's protection and warnings,
OneDrive, the Microsoft Store, Adobe's updates, Adobe's sign-in and licensing services
(blocking them breaks the apps), and Adobe Genuine Service (Adobe recommends keeping it).
A few switches only exist inside the apps; **H** in the menu lists them.

Run it again to change the ticks; unticking a part puts it back. *Undo everything* (or
`-Undo`) puts every value it changed back to what it was before, removes the task, and
leaves settings it didn't change alone. It records what it changed (and the old values)
under `HKLM\Software\OOBE-Quiet` and each account's `HKCU\Software\OOBE-Quiet`. The
task's copy of the script and its log are in `C:\Program Files\OOBE-Quiet`. Version 1
(*OOBE-Adobe Quiet*, Adobe only) is taken over: its notes, its task and its folder are
moved or removed the first time this runs.

Parameters: `-Skip` with part names from the table or a whole group (`Windows`, `Adobe`),
`-Undo`, `-Unattended`, `-Ascii`. For example:

```powershell
& ([scriptblock]::Create((irm gjhayes.github.io/oobe-o365/quiet))) -Unattended
& ([scriptblock]::Create((irm gjhayes.github.io/oobe-o365/quiet))) -Skip Adobe,Sites -Unattended
& ([scriptblock]::Create((irm gjhayes.github.io/oobe-o365/quiet))) -Undo -Unattended
```

## How the short link works

`gjhayes.github.io/oobe-o365` (and `/adobe` and `/quiet`) is a GitHub Pages site that
`.github/workflows/pages.yml` rebuilds from `o365.ps1`, `adobe.ps1` and `quiet.ps1`
on every push to `main` (`tools/build-site.sh`). Each `index.html` is the script with a few lines of HTML
on top. Every HTML line starts with `#`, so PowerShell skips them as comments. A browser
shows the start command and hides the script. Pages can take a few minutes to serve a
new version after a push.

## Requirements

* Windows 10 or 11 (built for Windows 11 OOBE), x64 or Arm64
* Internet access to `officecdn.microsoft.com` and `gjhayes.github.io` (or `raw.githubusercontent.com`)
* Administrator rights. The Shift+F10 prompt in OOBE already has them.
* About 5-10 GB free disk space
