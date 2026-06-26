<#
.SYNOPSIS
  Launch the Claude Code crew as interactive, tiled PowerShell windows (2x2).

.DESCRIPTION
  Reads state\crew.json, then for each agent opens a native PowerShell window that:
    - cd's into that agent's clone
    - sets $env:AGENT_NAME and $env:AGENT_DB so the skills work
    - starts Claude Code INTERACTIVELY with permissions bypassed
  The four windows are then positioned into a 2x2 grid using Win32 MoveWindow so
  you can watch and talk to all of them at once.

  Interactive (not headless): each window is a live Claude Code session you can
  type into. The agents act on the shared queue when you (or they) invoke the
  /process-queue, /post-message, /claim, /release, /sync skills.

.PARAMETER Max
  How many windows to launch (default 4 -> a 2x2 grid). If you have 3 designers +
  2 workers = 5 agents, the default launches the first 4; pass -Max 5 etc. or use
  -Only to choose which.

.PARAMETER Only
  Explicit list of agent names to launch (overrides Max). e.g.
  -Only designer_pragmatist,designer_purist,designer_skeptic,worker_a

.PARAMETER ClaudeCmd
  The Claude Code launch command. Default "claude". Change if yours differs.

.EXAMPLE
  .\launch_agents.ps1
  .\launch_agents.ps1 -Only designer_pragmatist,designer_purist,worker_a,worker_b
#>

param(
    [int]$Max = 4,
    [string[]]$Only,
    [string]$ClaudeCmd = "claude",
    [string]$Root = $PSScriptRoot
)

$ErrorActionPreference = "Stop"

# --- load crew manifest -------------------------------------------------------
$crewPath = Join-Path $Root "state\crew.json"
if (-not (Test-Path $crewPath)) {
    throw "state\crew.json not found. Run .\setup_agents.ps1 first."
}
$crew = Get-Content $crewPath -Raw | ConvertFrom-Json

$allAgents = @()
$allAgents += $crew.designers
$allAgents += $crew.workers

if ($Only) {
    $agents = $Only
} else {
    $agents = $allAgents | Select-Object -First $Max
}

$dbPath = Join-Path $Root "shared\agent_db.py"
if (-not (Test-Path $dbPath)) { throw "shared\agent_db.py missing. Re-run setup_agents.ps1." }

Write-Host "Launching:" -ForegroundColor Cyan
$agents | ForEach-Object { Write-Host "  $_" }

# --- the permission-bypass flag ----------------------------------------------
# This is the "don't prompt me for every action" flag. It is powerful: each
# window can run shell/git unattended. Keep these windows on a project you trust.
$bypass = "--dangerously-skip-permissions"

# --- launch one window per agent ---------------------------------------------
$procs = @()
foreach ($name in $agents) {
    $agentDir = Join-Path $Root "agents\$name"
    if (-not (Test-Path $agentDir)) {
        Write-Warning "No clone for $name at $agentDir - did setup run for it? Skipping."
        continue
    }

    # The command the new PowerShell window runs:
    #   set env -> cd -> start interactive claude with bypass
    $inner = @"
`$host.UI.RawUI.WindowTitle = 'CC: $name'
`$env:AGENT_NAME = '$name'
`$env:AGENT_DB   = '$dbPath'
Set-Location '$agentDir'
Write-Host '=== $name ===' -ForegroundColor Green
Write-Host 'Interactive Claude Code. Skills: /process-queue /post-message /claim /release /sync' -ForegroundColor DarkGray
& $ClaudeCmd $bypass
"@
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($inner))

    $p = Start-Process powershell.exe `
        -ArgumentList "-NoExit", "-EncodedCommand", $encoded `
        -PassThru
    $procs += [pscustomobject]@{ Name = $name; Proc = $p }
    Start-Sleep -Milliseconds 600   # let the window spawn before the next
}

if ($procs.Count -eq 0) { throw "No windows launched." }

# --- tile the windows into a 2x2 grid -----------------------------------------
# Uses Win32 MoveWindow via Add-Type. We wait for each window handle to exist,
# then place it in its quadrant of the primary screen's working area.
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class Win32 {
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr hWnd, int X, int Y, int nWidth, int nHeight, bool bRepaint);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
}
"@

Add-Type -AssemblyName System.Windows.Forms
$wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$halfW = [int]($wa.Width  / 2)
$halfH = [int]($wa.Height / 2)

# Quadrant order: TL, TR, BL, BR
$quad = @(
    @{ X = $wa.X;          Y = $wa.Y },
    @{ X = $wa.X + $halfW; Y = $wa.Y },
    @{ X = $wa.X;          Y = $wa.Y + $halfH },
    @{ X = $wa.X + $halfW; Y = $wa.Y + $halfH }
)

Start-Sleep -Seconds 2  # give Claude Code a moment to fully render its UI

for ($i = 0; $i -lt [Math]::Min($procs.Count, 4); $i++) {
    $proc = $procs[$i].Proc
    # Wait (briefly) for a usable main window handle.
    $tries = 0
    while ($proc.MainWindowHandle -eq 0 -and $tries -lt 20) {
        Start-Sleep -Milliseconds 250
        $proc.Refresh()
        $tries++
    }
    $h = $proc.MainWindowHandle
    if ($h -ne 0) {
        $q = $quad[$i]
        [Win32]::ShowWindow($h, 1) | Out-Null   # SW_NORMAL (un-maximize first)
        [Win32]::MoveWindow($h, $q.X, $q.Y, $halfW, $halfH, $true) | Out-Null
        Write-Host "Tiled $($procs[$i].Name) -> quadrant $($i+1)" -ForegroundColor Green
    } else {
        Write-Warning "Couldn't get window handle for $($procs[$i].Name) to tile it."
    }
}

if ($procs.Count -gt 4) {
    Write-Host ""
    Write-Host "Note: launched $($procs.Count) agents but only 4 fit the 2x2 grid." -ForegroundColor Yellow
    Write-Host "The extras opened as normal windows. Use -Only to pick which 4 to tile," -ForegroundColor Yellow
    Write-Host "or run a second screen." -ForegroundColor Yellow
}

Write-Host ""
Write-Host "Crew is live. Talk to any window. In each, try:  /process-queue" -ForegroundColor Cyan
