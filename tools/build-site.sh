#!/usr/bin/env bash
# Builds the GitHub Pages site so the short URL https://<owner>.github.io/<repo>
# serves o365.ps1 to "irm ... | iex".
#
# index.html is a PowerShell/HTML polyglot: every header line starts with "#", so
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

mkdir -p "$out"
{
  cat <<HTML
# <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>OOBE-O365</title><!--
# --><style>body{font-size:0;margin:0;background:#101418;color:#d6dde4;font-family:"Segoe UI",system-ui,sans-serif}main{font-size:17px;line-height:1.5;max-width:760px;margin:56px auto;padding:0 20px}h1{font-size:30px;margin:0 0 4px}pre{font:15px Consolas,"Cascadia Mono",monospace;background:#000;color:#fff;padding:14px 16px;border-radius:6px;white-space:pre-wrap;word-break:break-all}a{color:#5cc8ff}.dim{color:#8b97a3}</style></head><body><main><!--
# --><h1>OOBE-O365</h1><p class="dim">Interactive Microsoft 365 Apps / Office installer for the Windows 11 out-of-box experience.</p><!--
# --><p>At any OOBE screen, connect to the internet, press <b>Shift+F10</b>, type <b>powershell</b> and press Enter. Then type:</p><pre>irm ${short}|iex</pre><!--
# --><p class="dim">Use two steps: Microsoft Defender blocks the one-line <code>powershell "irm ...|iex"</code> form typed at a cmd prompt (cmd says <i>Access is denied</i>).</p><!--
# --><p>Pick your options in the menu, then choose <b>Start installation</b>. Nothing is downloaded or installed until you do.</p><!--
# --><p class="dim">Source, parameters and troubleshooting: <a href="https://github.com/${repo}">github.com/${repo}</a></p></main><!--
# --><plaintext hidden>
HTML
  cat o365.ps1
} > "$out/index.html"

cp o365.ps1 o365.cmd "$out/"
echo "Built $out/index.html for https://${short}"
