#Requires -Version 5.1
# Installs the global git hooks on Windows.
# Configures git to use %LOCALAPPDATA%\git\hooks as the global hooks directory.
#
# The AI-trailer filter is installed as both prepare-commit-msg and commit-msg:
#   - prepare-commit-msg runs even with `git commit --no-verify`
#   - commit-msg runs after the editor closes, so it sees the final message
#
# Two installation modes are supported for the filter:
#   1. Bash hook   – copies commit-msg (works via Git for Windows' bundled sh)
#   2. PowerShell hook – copies commit-msg.ps1 plus a thin sh shim that calls
#      pwsh so native PowerShell handles the filtering.
#
# By default, mode 1 (bash) is used.  Pass -UsePowerShell to use mode 2.
#
# Because a global core.hooksPath stops git from running each repository's
# own .git/hooks, run-local-hook is also installed under every other
# client-side hook name so those repository hooks keep running. Existing hooks
# that were not installed by this script (e.g. Git LFS hooks) are left alone.

param(
    [switch]$UsePowerShell,
    [string]$HooksDir = (Join-Path $env:LOCALAPPDATA 'git\hooks')
)

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

# Client-side hooks that are passed through to the repository's own hook.
# reference-transaction and post-index-change are deliberately excluded: they
# fire on nearly every git command, so a pass-through would only add overhead.
$PassthroughHooks = @(
    'applypatch-msg', 'pre-applypatch', 'post-applypatch',
    'pre-commit', 'pre-merge-commit', 'post-commit',
    'pre-rebase', 'post-checkout', 'post-merge', 'pre-push', 'post-rewrite',
    'pre-auto-gc', 'sendemail-validate'
)
$Marker = 'Installed by BenjaminMichaelis/Config git-hooks'
# Hooks that run the AI-trailer filter (then chain to the repository's hook).
$FilterHooks = @('prepare-commit-msg', 'commit-msg')

function Write-HookFile {
    # Writes hook content with LF line endings and no BOM, as sh expects.
    param([string]$Path, [string]$Content)
    $lf = $Content -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($Path, $lf, (New-Object System.Text.UTF8Encoding $false))
}

if (-not (Test-Path $HooksDir)) {
    New-Item -ItemType Directory -Path $HooksDir -Force | Out-Null
}

$runLocalHook = Get-Content -Raw (Join-Path $ScriptDir 'run-local-hook')
Write-HookFile (Join-Path $HooksDir 'run-local-hook') $runLocalHook

if ($UsePowerShell) {
    # Copy the PowerShell hook script
    Copy-Item (Join-Path $ScriptDir 'commit-msg.ps1') (Join-Path $HooksDir 'commit-msg.ps1') -Force

    # A minimal sh shim that delegates to pwsh, then chains to the
    # repository's own hook of the same name.
    $filter = @'
#!/bin/sh
hooks_dir=$(dirname "$0")
pwsh -NoProfile -NonInteractive -ExecutionPolicy Bypass \
     -File "$hooks_dir/commit-msg.ps1" "$1" || exit $?
. "$hooks_dir/run-local-hook"
'@
    $kind = 'PowerShell'
} else {
    $filter = Get-Content -Raw (Join-Path $ScriptDir 'commit-msg')
    $kind = 'bash'
}
foreach ($name in $FilterHooks) {
    Write-HookFile (Join-Path $HooksDir $name) $filter
}
Write-Host "Installed $kind AI-trailer filter ($($FilterHooks -join ', ')) → $HooksDir"

$skipped = @()
foreach ($name in $PassthroughHooks) {
    $target = Join-Path $HooksDir $name
    if ((Test-Path $target) -and -not ((Get-Content -Raw $target) -match [regex]::Escape($Marker))) {
        $skipped += $name
        continue
    }
    Write-HookFile $target $runLocalHook
}
Write-Host "Installed repo-local pass-through hooks → $HooksDir"
if ($skipped) {
    Write-Warning ("Left existing hooks in place (repository hooks of these names will not run): " + ($skipped -join ', '))
}

# Use forward-slash separators; git on all platforms understands C:/... paths.
# Do NOT use POSIX /c/... drive-letter notation — git reads core.hooksPath as a
# native filesystem path and cannot resolve the /c/ prefix on Windows.
$normalizedHooksDir = $HooksDir -replace '\\', '/'
git config --global core.hooksPath $normalizedHooksDir
Write-Host "Global git hooks path set to: $normalizedHooksDir"
