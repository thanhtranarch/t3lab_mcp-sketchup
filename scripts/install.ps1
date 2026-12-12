<#
.SYNOPSIS
  Install T3Lab SketchUp MCP: the extension into every SketchUp found (2021-2026), the MCP bridge into
  %APPDATA%\T3LabSketchUp, and the server into the AI apps on this PC (register_mcp.py).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\install.ps1
  powershell -ExecutionPolicy Bypass -File scripts\install.ps1 -Clients claude-desktop,cursor

  No build step: the extension is Ruby. Restart SketchUp after installing (it loads extensions at start).
  Or install dist\T3LabSketchUp.rbz with Extension Manager > Install Extension, then run this with -SkipExtension.
#>
param(
    [string]$Python = "",
    [string]$Clients = "all",
    [switch]$SkipExtension,
    [switch]$NoRegister
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$env:PYTHONPATH = ""   # pyRevit's PYTHONPATH breaks other interpreters

function Step($text) { Write-Host "`n== $text" -ForegroundColor Cyan }

# ---------------------------------------------------------------- python
if (-not $Python) {
    $py = Get-Command py -ErrorAction SilentlyContinue
    if ($py) { $Python = (& py -3 -c "import sys; print(sys.executable)").Trim() }
    else {
        $p = Get-Command python -ErrorAction SilentlyContinue
        if ($p) { $Python = $p.Source }
    }
}
if (-not $Python -or -not (Test-Path $Python)) { throw "Python 3.8+ not found. Install it from python.org, then run this again." }
Step "Python: $Python"

# ---------------------------------------------------------------- extension
if (-not $SkipExtension) {
    $found = @(Get-ChildItem (Join-Path $env:APPDATA "SketchUp") -Directory -Filter "SketchUp 20*" -ErrorAction SilentlyContinue)
    if ($found.Count -eq 0) { Write-Warning "No SketchUp found under $env:APPDATA\SketchUp. Open SketchUp once, or install dist\T3LabSketchUp.rbz with Extension Manager." }
    foreach ($su in $found) {
        $plugins = Join-Path $su.FullName "SketchUp\Plugins"
        New-Item -ItemType Directory -Force $plugins | Out-Null
        Step "Extension -> $plugins"
        Copy-Item "$root\src\t3lab_sketchup_mcp.rb" $plugins -Force
        $dest = Join-Path $plugins "t3lab_sketchup_mcp"
        if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
        Copy-Item "$root\src\t3lab_sketchup_mcp" $dest -Recurse -Force
    }
}

# ---------------------------------------------------------------- bridge
$data = Join-Path $env:APPDATA "T3LabSketchUp"
Step "Bridge -> $data"
New-Item -ItemType Directory -Force $data | Out-Null
Copy-Item "$root\bridge\t3lab_sketchup_bridge.py" (Join-Path $data "bridge.py") -Force
Copy-Item "$root\bridge\t3lab_agent_bar.py" (Join-Path $data "t3lab_agent_bar.py") -Force
Copy-Item "$root\bridge\t3lab_mcp_settings.py" (Join-Path $data "t3lab_mcp_settings.py") -Force   # bridge.py settings
Set-Content -Path (Join-Path $data "python.txt") -Value $Python -Encoding UTF8   # Extensions > T3Lab MCP > MCP Settings runs it
Copy-Item "$root\bridge\tools_snapshot.json" $data -Force
Copy-Item "$root\bridge\t3lab-host.json" $data -Force   # host descriptor: T3Lab Harness reads it next to bridge.py
Copy-Item "$root\scripts\register_mcp.py" $data -Force

# ---------------------------------------------------------------- AI apps
if (-not $NoRegister) {
    Step "Register t3lab-sketchup-mcp ($Clients)"
    & $Python -I (Join-Path $data "register_mcp.py") --bridge (Join-Path $data "bridge.py") --python $Python --clients $Clients
    if ($LASTEXITCODE -eq 3) { Write-Warning "Claude Desktop is running: quit it (tray icon > Quit) and run this again to add it there." }
}

Step "Done. Restart SketchUp, then: $Python -I `"$data\bridge.py`" status"
