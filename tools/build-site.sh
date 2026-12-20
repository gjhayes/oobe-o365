#!/usr/bin/env bash
# Builds the GitHub Pages site so these short URLs serve the scripts to "irm ... | iex":
#   https://<owner>.github.io/<repo>         -> o365.ps1
#   https://<owner>.github.io/<repo>/adobe   -> adobe.ps1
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

# page <file> <title> <tagline> <url> <what-to-pick html> <see-also html> <script>
page() {
  local file="$1" title="$2" tagline="$3" url="$4" pick="$5" also="$6" script="$7"
  mkdir -p "$(dirname "$file")"
  {
    cat <<HTML
# <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title><!--
# --><style>${style}</style></head><body><main><!--
# --><h1>${title}</h1><p class="dim">${tagline}</p><!--
# --><p>At any OOBE screen, connect to the internet, press <b>Shift+F10</b>, type <b>powershell</b> and press Enter. Then type:</p><pre>irm ${url}|iex</pre><!--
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
  "$short" \
  'Pick your options in the menu, then choose <b>Start installation</b>. Nothing is downloaded or installed until you do.' \
  "Adobe Lightroom / Creative Cloud: <a href=\"adobe/\">${short}/adobe</a>. " \
  o365.ps1

page "$out/adobe/index.html" 'OOBE-Adobe' \
  'Installs Adobe Lightroom or the Creative Cloud app, only as much as the apps you use need. Works in Windows setup (OOBE) and later.' \
  "$short/adobe" \
  'Tick the Adobe apps that get used. Lightroom on its own comes from the Microsoft Store without the Creative Cloud app; anything else installs just the Creative Cloud app, and you add the apps after signing in to it. Nothing is downloaded until you choose the start option.' \
  "Microsoft 365 Apps / Office: <a href=\"../\">${short}</a>. " \
  adobe.ps1

cp o365.ps1 o365.cmd adobe.ps1 adobe.cmd "$out/"
echo "Built $out/index.html and $out/adobe/index.html for https://${short}"
