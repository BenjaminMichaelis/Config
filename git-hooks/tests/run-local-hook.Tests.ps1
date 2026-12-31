#Requires -Version 5.1
#Requires -Modules @{ModuleName="Pester";ModuleVersion="5.0"}
# End-to-end tests: real git commits against a temporary global hooks directory
# (passed with `git -c core.hooksPath=...`, so the user's git config is never
# touched). Git runs hooks with its own sh on every platform, including Windows.

Describe 'global hooks chain to repository hooks (end-to-end)' {
    BeforeAll {
        $script:srcDir = Split-Path -Parent $PSScriptRoot
        $script:root = Join-Path ([System.IO.Path]::GetTempPath()) "run-local-hook-test-$([guid]::NewGuid().ToString('N'))"
        $script:hooks = Join-Path $script:root 'global-hooks'
        New-Item -ItemType Directory -Path $script:hooks -Force | Out-Null

        function Write-Hook {
            param([string]$Path, [string]$Content)
            [System.IO.File]::WriteAllText($Path, ($Content -replace "`r`n", "`n"), (New-Object System.Text.UTF8Encoding $false))
            if (-not $IsWindows) { chmod +x $Path }
        }

        # Mirror what the installers put in the global hooks directory
        $runLocal = Get-Content -Raw (Join-Path $script:srcDir 'run-local-hook')
        $filter = Get-Content -Raw (Join-Path $script:srcDir 'commit-msg')
        Write-Hook (Join-Path $script:hooks 'commit-msg') $filter
        Write-Hook (Join-Path $script:hooks 'prepare-commit-msg') $filter
        Write-Hook (Join-Path $script:hooks 'run-local-hook') $runLocal
        Write-Hook (Join-Path $script:hooks 'pre-commit') $runLocal

        $script:gitArgs = @(
            '-c', "core.hooksPath=$($script:hooks -replace '\\', '/')",
            '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
            '-c', 'commit.gpgsign=false', '-c', 'core.autocrlf=false'
        )

        function New-TestRepo {
            $repo = Join-Path $script:root ([guid]::NewGuid().ToString('N'))
            git init -q $repo 2>&1 | Out-Null
            return $repo
        }

        function Invoke-Commit {
            param([string]$Repo, [string]$Message, [string[]]$Extra = @())
            $msgFile = Join-Path $script:root 'msg.txt'
            [System.IO.File]::WriteAllText($msgFile, $Message)
            git -C $Repo @script:gitArgs commit -q --allow-empty @Extra -F $msgFile 2>&1 | Out-Null
            return $LASTEXITCODE
        }

        function Get-LastMessage {
            param([string]$Repo)
            (git -C $Repo log -1 --format=%B) -join "`n"
        }
    }

    AfterAll {
        if (Test-Path $script:root) { Remove-Item $script:root -Recurse -Force }
    }

    It 'strips AI trailers when the repository has no hooks of its own' {
        $repo = New-TestRepo
        Invoke-Commit $repo "Fix bug`n`nCo-Authored-By: Claude Opus 4.6 <noreply@anthropic.com>`n" | Should -Be 0
        $msg = Get-LastMessage $repo
        $msg | Should -Not -Match 'Claude'
        $msg.Trim() | Should -Be 'Fix bug'
    }

    It 'runs the repository commit-msg hook after stripping AI trailers' {
        $repo = New-TestRepo
        # The local hook appends a trailer and records whether it saw the AI line
        Write-Hook (Join-Path $repo '.git/hooks/commit-msg') @'
#!/bin/sh
if grep -qi 'anthropic' "$1"; then echo 'Saw-AI: yes' >> "$1"; fi
printf '\nChecked-by: local-hook\n' >> "$1"
'@
        Invoke-Commit $repo "Fix bug`n`nCo-Authored-By: Claude Opus 4.6 <noreply@anthropic.com>`n" | Should -Be 0
        $msg = Get-LastMessage $repo
        $msg | Should -Match 'Checked-by: local-hook'
        $msg | Should -Not -Match 'Saw-AI'
        $msg | Should -Not -Match 'Claude'
    }

    It 'strips AI trailers even with --no-verify (via prepare-commit-msg)' {
        $repo = New-TestRepo
        Invoke-Commit $repo "Fix bug`n`nCo-authored-by: Copilot <223556219+Copilot@users.noreply.github.com>`n" -Extra '--no-verify' | Should -Be 0
        $msg = Get-LastMessage $repo
        $msg | Should -Not -Match 'Copilot'
        $msg.Trim() | Should -Be 'Fix bug'
    }

    It 'strips AI trailers added with --trailer' {
        $repo = New-TestRepo
        Invoke-Commit $repo "Fix bug`n" -Extra '--no-verify', '--trailer', 'Co-authored-by: Claude <noreply@anthropic.com>' | Should -Be 0
        Get-LastMessage $repo | Should -Not -Match 'Claude'
    }

    It 'runs the repository prepare-commit-msg hook with all of its arguments' {
        $repo = New-TestRepo
        # Records its argument count and the commit source ($2) into the message
        Write-Hook (Join-Path $repo '.git/hooks/prepare-commit-msg') @'
#!/bin/sh
printf '\nLocal-prepare: %s %s\n' "$#" "$2" >> "$1"
'@
        Invoke-Commit $repo "Fix bug`n`nCo-Authored-By: Claude <noreply@anthropic.com>`n" | Should -Be 0
        $msg = Get-LastMessage $repo
        $msg | Should -Match 'Local-prepare: 2 message'
        $msg | Should -Not -Match 'Claude'
    }

    It 'aborts the commit when the repository commit-msg hook fails' {
        $repo = New-TestRepo
        Write-Hook (Join-Path $repo '.git/hooks/commit-msg') "#!/bin/sh`nexit 1`n"
        Invoke-Commit $repo "Fix bug`n" | Should -Not -Be 0
        git -C $repo rev-parse -q --verify HEAD 2>$null | Should -BeNullOrEmpty
    }

    It 'runs the repository pre-commit hook through the pass-through' {
        $repo = New-TestRepo
        Write-Hook (Join-Path $repo '.git/hooks/pre-commit') "#!/bin/sh`necho blocked >&2`nexit 1`n"
        Invoke-Commit $repo "Fix bug`n" | Should -Not -Be 0
        git -C $repo rev-parse -q --verify HEAD 2>$null | Should -BeNullOrEmpty
    }

    It 'ignores a non-executable repository hook' -Skip:$IsWindows {
        $repo = New-TestRepo
        $hook = Join-Path $repo '.git/hooks/pre-commit'
        [System.IO.File]::WriteAllText($hook, "#!/bin/sh`nexit 1`n")
        chmod -x $hook
        Invoke-Commit $repo "Fix bug`n" | Should -Be 0
    }

    It 'finds repository hooks from a linked worktree' {
        $repo = New-TestRepo
        Invoke-Commit $repo "Initial`n" | Should -Be 0
        $wt = Join-Path $script:root ([guid]::NewGuid().ToString('N'))
        git -C $repo worktree add -q $wt 2>&1 | Out-Null
        Write-Hook (Join-Path $repo '.git/hooks/pre-commit') "#!/bin/sh`nexit 1`n"
        Invoke-Commit $wt "From worktree`n" | Should -Not -Be 0
    }

    It 'does not recurse when core.hooksPath points at the repository hooks directory' {
        $repo = New-TestRepo
        $localHooks = Join-Path $repo '.git/hooks'
        Write-Hook (Join-Path $localHooks 'pre-commit') (Get-Content -Raw (Join-Path $script:srcDir 'run-local-hook'))
        $msgFile = Join-Path $script:root 'msg.txt'
        [System.IO.File]::WriteAllText($msgFile, "Fix bug`n")
        git -C $repo -c "core.hooksPath=$($localHooks -replace '\\', '/')" -c user.name=T -c user.email=t@example.com -c commit.gpgsign=false commit -q --allow-empty -F $msgFile 2>&1 | Out-Null
        $LASTEXITCODE | Should -Be 0
    }
}
