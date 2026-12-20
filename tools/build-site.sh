#!/usr/bin/env bash
# Builds the GitHub Pages site so these short URLs serve the scripts to "irm ... | iex":
#   https://<owner>.github.io/<repo>         -> o365.ps1
#   https://<owner>.github.io/<repo>/adobe   -> adobe.ps1
#   https://<owner>.github.io/<repo>/quiet   -> quiet.ps1
#
# Each index.html is a PowerShell/HTML polyglot: every header line starts with "#", so
# PowerShell reads them as comments and runs the script that follows. A browser
# shows a short help page instead, and the script sits in a hidden <plaintext>
# element. Each line ends with "<!--" and the next starts with "# -->", so the
# browser treats the "#" characters as part of an HTML comment.
set -euo pipefail

out="${1:-_site}"
owner="${GITHUB_REPOSITORY_OWNER:-gjhayes}"
repo="${GITHUB_REPOSITORY:-$owner/oobe-o365}"
name="${repo#*/}"
short="${owner}.github.io/${name}"

style='body{font-size:0;margin:0;background:#101418;color:#d6dde4;font-family:"Segoe UI",system-ui,sans-serif}main{font-size:17px;line-height:1.5;max-width:760px;margin:56px auto;padding:0 20px}h1{font-size:30px;margin:0 0 4px}pre{font:15px Consolas,"Cascadia Mono",monospace;background:#000;color:#fff;padding:14px 16px;border-radius:6px;white-space:pre-wrap;word-break:break-all}a{color:#5cc8ff}.dim{color:#8b97a3}'

oobe_how='At any OOBE screen, connect to the internet, press <b>Shift+F10</b>, type <b>powershell</b> and press Enter. Then type:'

# page <file> <title> <tagline> <url> <how html> <what-to-pick html> <see-also html> <script>
page() {
  local file="$1" title="$2" tagline="$3" url="$4" how="$5" pick="$6" also="$7" script="$8"
  mkdir -p "$(dirname "$file")"
  {
    cat <<HTML
# <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title><!--
# --><style>${style}</style></head><body><main><!--
# --><h1>${title}</h1><p class="dim">${tagline}</p><!--
# --><p>${how}</p><pre>irm ${url}|iex</pre><!--
# --><p class="dim">Use two steps: Microsoft Defender blocks the one-line <code>powershell "irm ...|iex"</code> form typed at a cmd prompt (cmd says <i>Access is denied</i>).</p><!--
# --><p>${pick}</p><!--
# --><p class="dim">${also}Source, parameters and troubleshooting: <a href="https://github.com/${repo}">github.com/${repo}</a></p></main><!--
# --><plaintext hidden>
HTML
    cat "$script"
  } > "$file"
}

page "$out/index.html" 'OOBE-O365' \
  'Interactive Microsoft 365 Apps / Office installer for the Windows 11 out-of-box experience.' \
  "$short" "$oobe_how" \
  'Pick your options in the menu, then choose <b>Start installation</b>. Nothing is downloaded or installed until you do.' \
  "Adobe Lightroom / Creative Cloud: <a href=\"adobe/\">${short}/adobe</a>. Turn off the ads, tips and pop-ups in Windows and Adobe&#39;s apps: <a href=\"quiet/\">${short}/quiet</a>. " \
  o365.ps1

page "$out/adobe/index.html" 'OOBE-Adobe' \
  'Installs Adobe Lightroom or the Creative Cloud app, only as much as the apps you use need. Works in Windows setup (OOBE) and later.' \
  "$short/adobe" "$oobe_how" \
  'Tick the Adobe apps that get used. Lightroom on its own comes from the Microsoft Store without the Creative Cloud app; anything else installs just the Creative Cloud app, and you add the apps after signing in to it. Nothing is downloaded until you choose the start option.' \
  "Microsoft 365 Apps / Office: <a href=\"../\">${short}</a>. Turn off the ads and pop-ups in Windows and Adobe's apps afterwards: <a href=\"../quiet/\">${short}/quiet</a>. " \
  adobe.ps1

page "$out/quiet/index.html" 'OOBE-Quiet' \
  'Turns off the ads, tips and pop-ups in Windows and Adobe&#39;s apps: Windows tips and &quot;finish setting up&quot; screens, nagging notifications, Widgets, web results in Start search, Edge&#39;s news feed and shopping, website notification spam, Creative Cloud at startup and Acrobat&#39;s sales prompts. Updates and security are left alone.' \
  "$short/quiet" \
  'Best on the finished PC: right-click <b>Start</b>, choose <b>Terminal (Admin)</b>, then type:' \
  'Untick anything you want to keep, then choose <b>Make this PC quiet</b>. It covers every account on the PC and accounts made later. Run it again to change the ticks or to undo everything. It also works in Windows setup (Shift+F10, then <b>powershell</b>).' \
  "Microsoft 365 Apps / Office: <a href=\"../\">${short}</a>. Adobe Lightroom / Creative Cloud installer: <a href=\"../adobe/\">${short}/adobe</a>. " \
  quiet.ps1

cp o365.ps1 o365.cmd adobe.ps1 adobe.cmd quiet.ps1 "$out/"
echo "Built $out/index.html, $out/adobe/index.html and $out/quiet/index.html for https://${short}"
