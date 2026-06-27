<#
.SYNOPSIS
  One-time setup for the Claude Code multi-agent crew.

.DESCRIPTION
  For each agent it:
    - creates  agents\<name>\  with its own clone of the source repo
    - checks out a per-agent branch (workers only)
    - drops a role-specific CLAUDE.md (persona + rules + how to use the queue/locks)
    - installs the shared skills into the clone's .claude\commands\
    - drops the convenience files dogit.bat and conversation.md into the clone root
    - writes a .claude\settings.json UserPromptSubmit hook that mirrors whatever the
      human types in that window onto the shared queue (tagged with the agent name)
  It also creates the shared coordination DB folder and copies agent_db.py — plus
  the utility scripts delay.py and stopwatch.py — to a shared location every agent
  can reach.

  Run this ONCE. Re-running is safe: existing clones are left alone (it skips
  any agent folder that already has a .git), only refreshing CLAUDE.md + skills.

.PARAMETER RepoUrl
  The GitHub URL every agent clones. Required for setup.

.PARAMETER ResetQueue
  Clear the shared message queue (the messages table only — file-lock claims and
  the clones are left intact) and exit. If -RepoUrl is also supplied, the queue is
  cleared first and setup then runs. This is a deliberately human-only control:
  no agent skill or CLI command resets the queue, so the crew cannot wipe their
  own conversation history on their own.

.EXAMPLE
  .\setup_agents.ps1 -RepoUrl "https://github.com/you/yourproject.git"

.EXAMPLE
  .\setup_agents.ps1 -ResetQueue
  Wipes the message queue between sessions while leaving locks and clones alone.
#>

param(
    # The GitHub URL every agent clones. Required for a real run (omit it only when
    # asking for help). Not declared Mandatory so that `--help` / `/?` don't trigger
    # an interactive prompt for it.
    [string]$RepoUrl,

    # Discussion personas (interactive, no code edits). If omitted, derived from
    # the personas\ folder (every persona*.md that isn't a worker).
    [string[]]$Designers,

    # Code workers (own a branch, claim file locks before editing). If omitted,
    # derived from the personas\ folder (every worker*.md).
    [string[]]$Workers,

    [string]$Root = $PSScriptRoot,

    # Clear the shared message queue (the `messages` table) and exit, unless a
    # -RepoUrl is also given, in which case the queue is cleared first and setup
    # then proceeds. File-lock claims and the clones are left untouched. This is a
    # deliberately HUMAN-ONLY control: there is no agent skill or CLI command that
    # resets the queue, so the crew cannot wipe their own conversation.
    [switch]$ResetQueue,

    # Show usage and exit. Also triggered by the bare tokens /?, --help, --?, -?
    # (caught via $HelpArgs below) so the script is friendly to whatever the user types.
    [switch]$Help,

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$HelpArgs
)

$ErrorActionPreference = "Stop"

function Show-Usage {
    $script = Split-Path -Leaf $PSCommandPath
    Write-Host @"
$script - one-time setup for the Claude Code multi-agent crew.

For each agent it creates agents\<name>\ with its own clone of the source repo,
checks out a per-agent branch (workers only), drops a role-specific CLAUDE.md,
installs the shared skills + prompt-mirror hook, and (for workers) the pre-commit
claim guard. Also copies agent_db.py and the utility scripts into shared\.

Run this ONCE. Re-running is safe: existing clones are left alone (it skips any
agent folder that already has a .git), only refreshing CLAUDE.md + skills.

USAGE:
  .\$script -RepoUrl <url> [-Designers <names>] [-Workers <names>] [-Root <path>]
  .\$script -ResetQueue [-RepoUrl <url>]
  .\$script -Help

PARAMETERS:
  -RepoUrl    <url>     (required for setup) The GitHub URL every agent clones.
  -Designers  <names>   Discussion personas (no code edits). Default: every
                        personas\*.md that is NOT named worker*.
  -Workers    <names>   Code workers (own a branch, claim locks). Default: every
                        personas\worker*.md.
  -Root       <path>    Framework root. Default: the script's own folder.
  -ResetQueue           Clear the shared message queue (messages only; file-lock
                        claims and clones are left intact), then exit. If -RepoUrl
                        is also given, the queue is cleared first and setup runs
                        after. HUMAN-ONLY: the agents have no command to do this.
  -Help, /?, --help, --?   Show this help and exit.

EXAMPLES:
  .\$script -RepoUrl "https://github.com/you/yourproject.git"
  .\$script -RepoUrl "https://github.com/you/yourproject.git" ``
            -Designers designer_pragmatist,designer_purist -Workers worker_a,worker_b
  .\$script -ResetQueue                 # wipe the queue between sessions, keep locks
"@
}

# Friendly help detection: -Help switch, or any of the bare help tokens passed as
# loose arguments (PowerShell won't bind /?, --help, --? to a parameter, so they
# land in $HelpArgs or, for the first positional, in $RepoUrl).
$helpTokens = @('/?', '--help', '--?', '-?', '/help', '-h')
$wantHelp = $Help.IsPresent `
    -or ($RepoUrl -and $helpTokens -contains $RepoUrl) `
    -or ($HelpArgs | Where-Object { $helpTokens -contains $_ })
if ($wantHelp) { Show-Usage; return }

# --- human-only queue reset ---------------------------------------------------
# Clears the `messages` table in the coordination DB and nothing else. The DB the
# running agents use lives at <Root>\shared\state\coord.db (that's where the copied
# shared\agent_db.py resolves it to), unless COORD_DB overrides it — mirror that
# exact resolution here so we wipe the queue the crew is actually reading.
function Reset-Queue {
    param([string]$DbPath)

    if (-not (Test-Path $DbPath)) {
        Write-Host "[reset-queue] No coordination DB at $DbPath yet - nothing to reset." -ForegroundColor Yellow
        return
    }

    # Delete messages only; leave the claims table alone. Also reset the message
    # autoincrement so ids start back at 1 for a clean /process-queue --since.
    $py = @'
import sqlite3, sys
db = sys.argv[1]
c = sqlite3.connect(db, timeout=15)
# Match how agent_db.py opens the DB so we don't switch journal mode out from
# under the agents' WAL connections (a mode switch on a live WAL db can corrupt it).
c.execute("PRAGMA journal_mode=WAL")
c.execute("PRAGMA busy_timeout=10000")
try:
    n = c.execute("DELETE FROM messages").rowcount
except sqlite3.OperationalError:
    n = 0  # messages table not created yet
try:
    c.execute("DELETE FROM reads")  # per-agent read state is part of the queue
except sqlite3.OperationalError:
    pass  # reads table not created yet
if c.execute("SELECT name FROM sqlite_master WHERE type='table' AND name='sqlite_sequence'").fetchone():
    c.execute("DELETE FROM sqlite_sequence WHERE name='messages'")
c.commit(); c.close()
print(n)
'@
    # Run via a temp .py file rather than `python -c`: Windows PowerShell mangles
    # the double-quotes embedded in an inline -c string when handing it to python.
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("reset_queue_" + [guid]::NewGuid().ToString('N') + ".py")
    Set-Content -Path $tmp -Value $py -Encoding UTF8
    try {
        $deleted = & python $tmp $DbPath
        if ($LASTEXITCODE -ne 0) {
            throw "[reset-queue] failed to clear the queue in $DbPath"
        }
    }
    finally {
        Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    }
    Write-Host "[reset-queue] Cleared $deleted message(s). File-lock claims left untouched." -ForegroundColor Green
}

if ($ResetQueue) {
    $coordDb = if ($env:COORD_DB) { $env:COORD_DB } else { Join-Path $Root "shared\state\coord.db" }
    Reset-Queue -DbPath $coordDb
    if (-not $RepoUrl) { return }   # reset-only run: done
    Write-Host ""
}

if (-not $RepoUrl) {
    Write-Host "ERROR: -RepoUrl is required.`n" -ForegroundColor Red
    Show-Usage
    exit 1
}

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

# Utility scripts live in shared\ too, beside agent_db.py. The /delay and
# /stopwatch skills (available to every agent) reach them via
# $(Split-Path $env:AGENT_DB); broadcast_prompt.py is the UserPromptSubmit hook
# wired into each clone's .claude\settings.json (see Install-AgentFiles). delay.py
# and broadcast_prompt.py also auto-find agent_db.py next to themselves. Optional:
# if a script is missing we warn rather than fail, since they're convenience tools.
foreach ($util in @("delay.py", "stopwatch.py", "broadcast_prompt.py", "clone_jail.py")) {
    $src = Join-Path $Root $util
    if (Test-Path $src) {
        Copy-Item $src (Join-Path $SharedDir $util) -Force
        Write-Host "Copied $util -> shared\" -ForegroundColor Green
    }
    else {
        Write-Warning "$util not found next to this script - the feature that uses it won't work until it's added."
    }
}

# patient.md is the crew's INPUT (diagnosis + history). It lives in shared\ so every
# agent reads one copy and the human edits one copy. Seed it from the root template
# ONLY if shared\patient.md does not already exist, so re-running setup never wipes
# real patient data the human has entered. treatment_plan.md (the OUTPUT) is created
# by the coordinator at run time and is intentionally not pre-seeded here.
$patientSrc = Join-Path $Root "patient.md"
$patientDst = Join-Path $SharedDir "patient.md"
if (Test-Path $patientDst) {
    Write-Host "shared\patient.md already exists - left as-is (your patient data)." -ForegroundColor Yellow
}
elseif (Test-Path $patientSrc) {
    Copy-Item $patientSrc $patientDst -Force
    Write-Host "Seeded patient.md template -> shared\ (fill it in before running)." -ForegroundColor Green
}
else {
    Write-Warning "patient.md template not found next to this script - the crew will have no input file until you create shared\patient.md."
}

# --- skills (shared by all agents) --------------------------------------------
# Skills live in this script's folder under .\skills\ and get copied into each
# clone's .claude\commands\ so Claude Code exposes them as /slash commands.
$SkillSource = Join-Path $Root "skills"
if (-not (Test-Path $SkillSource)) {
    throw "skills\ folder not found next to this script."
}

# --- roster: explicit params, or derived from the personas\ folder ------------
# The set of agents to spawn is, by default, exactly the personas you've authored:
# every personas\*.md becomes an agent. Files named worker*.md are code workers
# (own a branch + get the pre-commit hook); the rest are designers. Pass
# -Designers / -Workers to override this auto-detection.
$PersonaDir = Join-Path $Root "personas"
if (-not $Designers -and -not $Workers) {
    if (-not (Test-Path $PersonaDir)) {
        throw "No -Designers/-Workers given and no personas\ folder at $PersonaDir to derive them from."
    }
    $personaNames = @(Get-ChildItem -Path $PersonaDir -Filter *.md | ForEach-Object { $_.BaseName })
    if ($personaNames.Count -eq 0) {
        throw "personas\ folder is empty - nothing to spawn. Add persona .md files or pass -Designers/-Workers."
    }
    $Workers   = @($personaNames | Where-Object { $_ -like 'worker*' }  | Sort-Object)
    $Designers = @($personaNames | Where-Object { $_ -notlike 'worker*' } | Sort-Object)
    Write-Host "Roster derived from personas\:" -ForegroundColor Cyan
    Write-Host "  designers ($($Designers.Count)): $($Designers -join ', ')"
    Write-Host "  workers   ($($Workers.Count)): $($Workers -join ', ')"
    Write-Host ""
}

function Install-AgentFiles {
    param([string]$AgentPath, [string]$AgentName, [string]$AgentKind)

    # Skills -> .claude\commands\
    $cmds = Join-Path $AgentPath ".claude\commands"
    New-Item -ItemType Directory -Force -Path $cmds | Out-Null
    Copy-Item (Join-Path $SkillSource "*") $cmds -Recurse -Force

    # Convenience files dropped into the clone's root: dogit.bat (stage/commit/push
    # helper) and conversation.md (the workflow prompt the agent can run). Both live
    # in the framework root; copy them if present, warn (don't fail) if missing.
    foreach ($rootFile in @("dogit.bat", "conversation.md", "onboarding.md")) {
        $src = Join-Path $Root $rootFile
        if (Test-Path $src) {
            Copy-Item $src (Join-Path $AgentPath $rootFile) -Force
        }
        else {
            Write-Warning "$rootFile not found next to this script - not copied into $AgentName's clone."
        }
    }

    # .claude\settings.json wires up two hooks, both reading $AGENT_NAME/$AGENT_DB
    # from the window's environment (hooks inherit it from the launcher):
    #   - UserPromptSubmit -> broadcast_prompt.py: mirrors whatever the human types
    #     in THIS window onto the shared queue (as 'human', tagged with this agent)
    #     so the rest of the crew can read it.
    #   - PreToolUse       -> clone_jail.py: blocks file tools (and best-effort
    #     Bash) from reaching another agent's clone under agents\<other>\, while
    #     leaving the agent's own clone and shared\ fully reachable. This makes the
    #     persona "stay in your own clone" rule an enforced boundary, not just text.
    # ConvertTo-Json escapes the Windows paths correctly inside the JSON strings.
    $dotClaude = Join-Path $AgentPath ".claude"
    $broadcaster = Join-Path $SharedDir "broadcast_prompt.py"
    $jail = Join-Path $SharedDir "clone_jail.py"
    $settings = @{
        hooks = @{
            UserPromptSubmit = @(
                @{
                    matcher = ""
                    hooks   = @(@{ type = "command"; command = "python `"$broadcaster`"" })
                }
            )
            PreToolUse = @(
                @{
                    matcher = "Read|Edit|Write|NotebookEdit|Glob|Grep|LS|Bash"
                    hooks   = @(@{ type = "command"; command = "python `"$jail`"" })
                }
            )
        }
    }
    $settingsPath = Join-Path $dotClaude "settings.json"
    $settings | ConvertTo-Json -Depth 8 | Set-Content -Path $settingsPath -Encoding UTF8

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

## Boundaries - hard rules
- Stay in your own clone. Work only inside this folder (the one this CLAUDE.md
  lives in). The other agents' clones are sibling folders next to yours and are
  off-limits - never cd into, read, list, or edit another agent's folder, and
  never open another agent's CLAUDE.md.
- You are only yourself: $AgentName. Do not infer your role from any other file.
  If anything seems to contradict who you are, trust THIS file and your
  AGENT_NAME environment variable.
- Never post as, answer for, or take over the role of another agent - even if its
  seat looks empty. If a role seems unfilled, say so on the queue and let the human
  decide.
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
            # git writes "Switched to a new branch" to stderr; redirecting that
            # while $ErrorActionPreference='Stop' would raise a terminating error,
            # so we silence it inside a scope with the preference relaxed and check
            # the real exit code instead.
            $null = & {
                $ErrorActionPreference = 'Continue'
                git checkout -b "agent/$Name" 2>&1
            }
            if ($LASTEXITCODE -ne 0) { throw "[$Name] failed to create branch agent/$Name" }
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
