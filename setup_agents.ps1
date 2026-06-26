<#
.SYNOPSIS
  One-time setup for the Claude Code multi-agent crew.

.DESCRIPTION
  For each agent it:
    - creates  agents\<name>\  with its own clone of the source repo
    - checks out a per-agent branch (workers only)
    - drops a role-specific CLAUDE.md (persona + rules + how to use the queue/locks)
    - installs the shared skills into the clone's .claude\commands\
  It also creates the shared coordination DB folder and copies agent_db.py to a
  shared location every agent can reach.

  Run this ONCE. Re-running is safe: existing clones are left alone (it skips
  any agent folder that already has a .git), only refreshing CLAUDE.md + skills.

.PARAMETER RepoUrl
  The GitHub URL every agent clones. Required.

.EXAMPLE
  .\setup_agents.ps1 -RepoUrl "https://github.com/you/yourproject.git"
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$RepoUrl,

    # Discussion personas (interactive, no code edits). Add/remove freely.
    [string[]]$Designers = @("designer_pragmatist", "designer_purist", "designer_skeptic"),

    # Code workers (own a branch, claim file locks before editing).
    [string[]]$Workers   = @("worker_a", "worker_b"),

    [string]$Root = $PSScriptRoot
)

$ErrorActionPreference = "Stop"

Write-Host "=== Claude Code crew setup ===" -ForegroundColor Cyan
Write-Host "Root:  $Root"
Write-Host "Repo:  $RepoUrl"
Write-Host ""

# --- shared folders -----------------------------------------------------------
$AgentsDir = Join-Path $Root "agents"
$SharedDir = Join-Path $Root "shared"
$StateDir  = Join-Path $Root "state"
New-Item -ItemType Directory -Force -Path $AgentsDir, $SharedDir, $StateDir | Out-Null

# agent_db.py must sit somewhere every clone can call. We keep the master copy in
# shared\ and point the agents at it via an env var the launcher sets.
$DbSource = Join-Path $Root "agent_db.py"
if (-not (Test-Path $DbSource)) {
    throw "agent_db.py not found next to this script. Put it in $Root first."
}
Copy-Item $DbSource (Join-Path $SharedDir "agent_db.py") -Force
Write-Host "Copied agent_db.py -> shared\" -ForegroundColor Green

# --- skills (shared by all agents) --------------------------------------------
# Skills live in this script's folder under .\skills\ and get copied into each
# clone's .claude\commands\ so Claude Code exposes them as /slash commands.
$SkillSource = Join-Path $Root "skills"
if (-not (Test-Path $SkillSource)) {
    throw "skills\ folder not found next to this script."
}

function Install-AgentFiles {
    param([string]$AgentPath, [string]$AgentName, [string]$AgentKind)

    # Skills -> .claude\commands\
    $cmds = Join-Path $AgentPath ".claude\commands"
    New-Item -ItemType Directory -Force -Path $cmds | Out-Null
    Copy-Item (Join-Path $SkillSource "*") $cmds -Recurse -Force

    # CLAUDE.md persona file, generated from the role template.
    $template = Join-Path $SkillSource "..\personas\$AgentName.md"
    $claudeMd = Join-Path $AgentPath "CLAUDE.md"
    if (Test-Path $template) {
        Copy-Item $template $claudeMd -Force
    }
    else {
        # Fall back to a generic persona stub so nothing is left blank.
        @"
# Agent: $AgentName  (kind: $AgentKind)

You are one of several Claude Code agents collaborating through a shared SQLite
coordination database. Your name is **$AgentName**.

## Talking to the team
- Read new queue messages:   `/process-queue`
- Post a message:            `/post-message <your text>`
The slash commands above wrap a Python CLI; use them rather than guessing.

## If you are a CODE WORKER
Before editing ANY file you MUST claim it:   `/claim <path-glob>`
Release when done:                           `/release`
Never edit a path you have not successfully claimed. If a claim is refused,
the file belongs to another worker right now — coordinate via the queue.

## If you are a DESIGNER
You do not edit code. You discuss design and approach, post your position to the
queue, read others' positions, and work toward a written agreement.
"@ | Set-Content -Path $claudeMd -Encoding UTF8
    }
}

# --- per-agent clones ---------------------------------------------------------
function Install-PrecommitHook {
    param([string]$AgentPath)

    # The hook the workers' git runs before every commit. It asks the shared DB
    # whether every staged file is claimed by THIS agent; if not, git aborts the
    # commit. This makes "claim before you edit" a hard, mechanical rule rather
    # than something the agent has to remember.
    #
    # NOTE: written with LF line endings. Git for Windows runs hooks via its
    # bundled sh, which wants Unix newlines.
    $hookBody = @'
#!/bin/sh
# Auto-installed by setup_agents.ps1 — do not edit by hand.
# Refuses to commit any file not claimed by this agent in the coordination DB.

if [ -z "$AGENT_NAME" ] || [ -z "$AGENT_DB" ]; then
  echo "[pre-commit] AGENT_NAME/AGENT_DB not set - skipping claim check (manual commit)."
  exit 0
fi

files=$(git diff --cached --name-only --diff-filter=ACMR)
if [ -z "$files" ]; then
  exit 0
fi

echo "$files" | python "$AGENT_DB" check --agent "$AGENT_NAME" --stdin
exit $?
'@

    $hooksDir = Join-Path $AgentPath ".git\hooks"
    if (-not (Test-Path $hooksDir)) {
        Write-Warning "No .git\hooks in $AgentPath - skipping hook install."
        return
    }
    $hookPath = Join-Path $hooksDir "pre-commit"
    # Write with LF endings and no trailing BOM so sh can run it.
    $lf = $hookBody -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($hookPath, $lf, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "[hook] installed pre-commit claim guard -> $hookPath" -ForegroundColor Green
}

function New-AgentClone {
    param([string]$Name, [string]$Kind)

    $path = Join-Path $AgentsDir $Name
    if (Test-Path (Join-Path $path ".git")) {
        Write-Host "[$Name] clone exists - refreshing CLAUDE.md + skills only" -ForegroundColor Yellow
        Install-AgentFiles -AgentPath $path -AgentName $Name -AgentKind $Kind
        if ($Kind -eq "worker") { Install-PrecommitHook -AgentPath $path }
        return
    }

    Write-Host "[$Name] cloning..." -ForegroundColor Green
    git clone $RepoUrl $path
    Push-Location $path
    try {
        if ($Kind -eq "worker") {
            # Each worker gets its own long-lived branch off the default branch.
            git checkout -b "agent/$Name" 2>$null
            Write-Host "[$Name] on branch agent/$Name"
        }
    }
    finally { Pop-Location }

    Install-AgentFiles -AgentPath $path -AgentName $Name -AgentKind $Kind
    if ($Kind -eq "worker") { Install-PrecommitHook -AgentPath $path }
}

foreach ($d in $Designers) { New-AgentClone -Name $d -Kind "designer" }
foreach ($w in $Workers)   { New-AgentClone -Name $w -Kind "worker" }

# --- write a manifest the launcher reads --------------------------------------
$manifest = [ordered]@{
    root      = $Root
    repo      = $RepoUrl
    designers = $Designers
    workers   = $Workers
    created   = (Get-Date).ToString("o")
}
$manifest | ConvertTo-Json | Set-Content -Path (Join-Path $StateDir "crew.json") -Encoding UTF8

Write-Host ""
Write-Host "=== Setup complete ===" -ForegroundColor Cyan
Write-Host "Agents:" -ForegroundColor Cyan
foreach ($d in $Designers) { Write-Host "  designer  $d  ->  agents\$d" }
foreach ($w in $Workers)   { Write-Host "  worker    $w  ->  agents\$w  (branch agent/$w)" }
Write-Host ""
Write-Host "Next:  .\launch_agents.ps1   (opens the tiled windows)" -ForegroundColor Cyan
