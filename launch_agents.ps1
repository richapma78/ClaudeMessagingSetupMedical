<#
.SYNOPSIS
  Launch the Claude Code crew as interactive PowerShell windows, one per agent.

.DESCRIPTION
  Detects the agent folders setup created, then for each agent opens a native
  window (a separate Windows Terminal window when available) that:
    - cd's into that agent's clone
    - sets $env:AGENT_NAME and $env:AGENT_DB so the skills work
    - starts Claude Code INTERACTIVELY with permissions bypassed
  Windows open wherever the OS places them - arrange/tile them yourself however
  you like (each is titled "CC: <agent>" so they're easy to tell apart).

  Interactive (not headless): each window is a live Claude Code session you can
  type into. The agents act on the shared queue when you (or they) invoke the
  /process-queue, /post-message, /claim, /release, /sync skills.

.PARAMETER Max
  Optional cap on how many windows to launch. Default 0 = launch EVERY agent that
  setup created a folder for. Pass e.g. -Max 4 to only open the first four.

.PARAMETER Only
  Explicit list of agent names to launch (overrides Max). e.g.
  -Only designer_pragmatist,designer_purist,designer_skeptic,worker_a

.PARAMETER DryRun
  Don't open any windows or start Claude. Just print which agents would launch.

.PARAMETER ClaudeCmd
  The Claude Code launch command. Default "claude". Change if yours differs.

.PARAMETER NoControl
  Skip the extra human "control" terminal. By default the launcher opens one more
  PowerShell window (titled "CC: human (control)") running the live queue monitor
  (monitor_queue.py) so you can watch the crew and post steering messages inline.
  -NoControl opens only the agent windows.

.EXAMPLE
  .\launch_agents.ps1                 # launch every agent + your control terminal
  .\launch_agents.ps1 -DryRun         # show what would launch, open nothing
  .\launch_agents.ps1 -NoControl      # agent windows only, no human control terminal
  .\launch_agents.ps1 -Only designer_pragmatist,designer_purist,worker_a,worker_b
#>

param(
    [int]$Max = 0,            # 0 = launch every detected agent
    [string[]]$Only,
    [switch]$DryRun,
    [string]$ClaudeCmd = "claude",
    [string]$Root = $PSScriptRoot,

    # By default the launcher also opens ONE extra PowerShell window for you, the
    # human: a "control" terminal that runs the live queue monitor (monitor_queue.py)
    # so you can watch the crew talk and type steering messages straight in. Pass
    # -NoControl to skip it and only open the agent windows.
    [switch]$NoControl,

    # Show usage and exit. Also triggered by the bare tokens /?, --help, --?, -?
    # (caught via $HelpArgs below).
    [switch]$Help,

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$HelpArgs
)

$ErrorActionPreference = "Stop"

function Show-Usage {
    $script = Split-Path -Leaf $PSCommandPath
    Write-Host @"
$script - launch the Claude Code crew as interactive windows, one per agent.

Detects the agent folders setup created, then for each agent opens a native
window (a separate Windows Terminal window when available) that cd's into that
agent's clone, sets `$env:AGENT_NAME / `$env:AGENT_DB, and starts Claude Code
INTERACTIVELY with permissions bypassed. Each window is titled "CC: <agent>".

By default it ALSO opens one extra "control" window for you (the human): a
PowerShell terminal running the live queue monitor so you can watch the crew and
type steering messages straight in. Use -NoControl to skip it.

USAGE:
  .\$script [-Max <n>] [-Only <names>] [-DryRun] [-ClaudeCmd <cmd>] [-NoControl] [-Root <path>]
  .\$script -Help

PARAMETERS:
  -Max       <n>        Cap how many windows to launch. Default 0 = launch every
                        detected agent. -Max 4 opens only the first four.
  -Only      <names>    Explicit list of agent names to launch (overrides -Max).
  -DryRun               Print which agents would launch; open nothing.
  -ClaudeCmd <cmd>      The Claude Code launch command. Default "claude".
  -NoControl            Don't open the human control terminal (live queue monitor).
                        By default it opens as the "CC: human (control)" window.
  -Root      <path>     Framework root. Default: the script's own folder.
  -Help, /?, --help, --?   Show this help and exit.

EXAMPLES:
  .\$script                 # launch every agent + your control terminal
  .\$script -DryRun         # show what would launch, open nothing
  .\$script -NoControl      # agent windows only, no human control terminal
  .\$script -Only designer_pragmatist,designer_purist,worker_a,worker_b
"@
}

# Friendly help detection: -Help switch, or any of the bare help tokens passed as
# loose arguments (PowerShell won't bind /?, --help, --? to a parameter, so they
# land in $HelpArgs or in $Only as the first string-typed positional).
$helpTokens = @('/?', '--help', '--?', '-?', '/help', '-h')
$wantHelp = $Help.IsPresent `
    -or ($Only | Where-Object { $helpTokens -contains $_ }) `
    -or ($HelpArgs | Where-Object { $helpTokens -contains $_ })
if ($wantHelp) { Show-Usage; return }

# --- discover agents from the folders setup created ---------------------------
# The roster is simply whatever personal folders exist under agents\. We detect
# every one that has a CLAUDE.md (i.e. that setup actually provisioned) and launch
# them all. crew.json (written by setup) is used only to order them nicely
# (designers first, then workers); any folder not in it is still launched.
$AgentsDir = Join-Path $Root "agents"
if (-not (Test-Path $AgentsDir)) {
    throw "$AgentsDir not found. Run .\setup_agents.ps1 first."
}

$onDisk = @(Get-ChildItem -Path $AgentsDir -Directory |
    Where-Object { Test-Path (Join-Path $_.FullName "CLAUDE.md") } |
    Select-Object -ExpandProperty Name)
if ($onDisk.Count -eq 0) {
    throw "No provisioned agent folders found under $AgentsDir. Run setup first."
}

# Preferred order from crew.json, then any extra folders not listed there.
$ordered = @()
$crewPath = Join-Path $Root "state\crew.json"
if (Test-Path $crewPath) {
    $crew = Get-Content $crewPath -Raw | ConvertFrom-Json
    foreach ($n in (@($crew.designers) + @($crew.workers))) {
        if (($onDisk -contains $n) -and ($ordered -notcontains $n)) { $ordered += $n }
    }
}
foreach ($n in ($onDisk | Sort-Object)) {
    if ($ordered -notcontains $n) { $ordered += $n }
}

if ($Only) {
    foreach ($m in @($Only | Where-Object { $ordered -notcontains $_ })) {
        Write-Warning "No clone for '$m' under agents\ - skipping."
    }
    $agents = @($Only | Where-Object { $ordered -contains $_ })
} elseif ($Max -gt 0) {
    $agents = @($ordered | Select-Object -First $Max)
} else {
    $agents = $ordered
}
if ($agents.Count -eq 0) { throw "No agents selected to launch." }

$dbPath = Join-Path $Root "shared\agent_db.py"
if (-not (Test-Path $dbPath)) { throw "shared\agent_db.py missing. Re-run setup_agents.ps1." }

Write-Host "Detected $($onDisk.Count) agent folder(s); launching $($agents.Count):" -ForegroundColor Cyan
$agents | ForEach-Object { Write-Host "  $_" }

# --- dry run: show what would launch, then stop -------------------------------
if ($DryRun) {
    Write-Host ""
    Write-Host "[DryRun] Would launch $($agents.Count) agent(s):" -ForegroundColor Yellow
    $agents | ForEach-Object { Write-Host ("  {0,-24} ->  agents\{0}" -f $_) }
    if (-not $NoControl) {
        Write-Host "  (plus 1 human control terminal running monitor_queue.py)" -ForegroundColor Yellow
    }
    Write-Host "[DryRun] No windows opened, no Claude started." -ForegroundColor Yellow
    return
}

# --- the permission-bypass flag ----------------------------------------------
# This is the "don't prompt me for every action" flag. It is powerful: each
# window can run shell/git unattended. Keep these windows on a project you trust.
$bypass = "--dangerously-skip-permissions"

# Prefer Windows Terminal, launching each agent in its own NEW window (-w new) so
# agents open as separate windows rather than collapsing into tabs of an existing
# WT window. Fall back to a plain console window if wt.exe isn't installed.
# Window placement is left to the OS - arrange them however you like.
$wt = Get-Command wt.exe -ErrorAction SilentlyContinue
if ($wt) {
    Write-Host "Launching via Windows Terminal (one new window per agent)." -ForegroundColor DarkGray
} else {
    Write-Host "wt.exe not found - launching plain console windows." -ForegroundColor DarkGray
}

# --- launch one window per agent ---------------------------------------------
$launched = 0
foreach ($name in $agents) {
    $agentDir = Join-Path $Root "agents\$name"
    if (-not (Test-Path $agentDir)) {
        Write-Warning "No clone for $name at $agentDir - did setup run for it? Skipping."
        continue
    }

    # The command the new window runs: title -> env -> cd -> interactive claude.
    # The title "CC: <name>" just labels the window so you can tell them apart.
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

    if ($wt) {
        # "-w new" forces a separate window. Keep this minimal: passing wt's
        # --title is a trap - Start-Process arg-quoting mangles a value with a
        # space ("CC: name") down to "CC:". The inner shell sets the title instead.
        Start-Process wt.exe -ArgumentList @(
            "-w", "new", "powershell.exe", "-NoExit", "-EncodedCommand", $encoded) | Out-Null
    } else {
        Start-Process powershell.exe -ArgumentList "-NoExit", "-EncodedCommand", $encoded | Out-Null
    }
    $launched++
    Start-Sleep -Milliseconds 500   # stagger so each opens as its own window
}

if ($launched -eq 0) { throw "No windows launched." }

# --- human control terminal ---------------------------------------------------
# One extra PowerShell window for you, the human. It sets AGENT_NAME=human and
# points at the shared DB, cd's to the framework root, and launches the live queue
# monitor (monitor_queue.py) so you can watch the conversation and type steering
# messages straight in. If the monitor script isn't present it falls back to a
# plain shell with the human commands printed. Skipped with -NoControl.
if (-not $NoControl) {
    $coordDb = Join-Path $Root "shared\state\coord.db"
    $monitor = Join-Path $Root "monitor_queue.py"
    $ctrlInner = @"
`$host.UI.RawUI.WindowTitle = 'CC: human (control)'
`$env:AGENT_NAME = 'human'
`$env:AGENT_DB   = '$dbPath'
`$env:COORD_DB   = '$coordDb'
Set-Location '$Root'
Write-Host '=== human control terminal ===' -ForegroundColor Green
Write-Host 'Steer the crew from here. Messages you post go on the queue as author human.' -ForegroundColor DarkGray
Write-Host 'Handy commands (this is a normal shell after you /quit the monitor):' -ForegroundColor DarkGray
Write-Host '  python monitor_queue.py            live feed + type to post (starting now)' -ForegroundColor DarkGray
Write-Host '  python inject_message.py "..."     post a single steering message' -ForegroundColor DarkGray
Write-Host '  python shared\agent_db.py read     dump the whole queue' -ForegroundColor DarkGray
Write-Host ''
if (Test-Path '$monitor') { python '$monitor' }
else { Write-Host 'monitor_queue.py not found at the root - plain control shell.' -ForegroundColor Yellow }
"@
    $ctrlEncoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($ctrlInner))
    if ($wt) {
        Start-Process wt.exe -ArgumentList @(
            "-w", "new", "powershell.exe", "-NoExit", "-EncodedCommand", $ctrlEncoded) | Out-Null
    } else {
        Start-Process powershell.exe -ArgumentList "-NoExit", "-EncodedCommand", $ctrlEncoded | Out-Null
    }
    Write-Host "Opened your human control terminal (live queue monitor)." -ForegroundColor Cyan
}

Write-Host ""
Write-Host "Launched $launched agent window(s). Arrange/tile them however you like." -ForegroundColor Cyan
Write-Host "Talk to any window. In each, try:  /process-queue" -ForegroundColor Cyan
if (-not $NoControl) {
    Write-Host "Your control terminal is the 'CC: human (control)' window." -ForegroundColor Cyan
}
