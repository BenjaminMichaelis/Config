#Requires -Version 5.1
#Requires -Modules @{ModuleName="Pester";ModuleVersion="5.0"}

Describe 'install.ps1 -UsePowerShell shim' {
    BeforeAll {
        # Preserve the real global git hooks path so the test does not corrupt it
        $script:originalHooksPath = git config --global core.hooksPath 2>$null

        $tempDir = Join-Path ([System.IO.Path]::GetTempPath()) "git-hooks-test-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $tempDir -Force | Out-Null

        # Copy commit-msg.ps1 so install.ps1 can find it
        Copy-Item ([System.IO.Path]::Combine($PSScriptRoot, '..', 'commit-msg.ps1')) $tempDir -Force

        # A pre-existing hook that this installer did not write (e.g. Git LFS)
        $script:foreignHook = "#!/bin/sh`ngit lfs pre-push `"`$@`"`n"
        [System.IO.File]::WriteAllText((Join-Path $tempDir 'pre-push'), $script:foreignHook)

        # Run install.ps1 with the temp hooks dir
        & ([System.IO.Path]::Combine($PSScriptRoot, '..', 'install.ps1')) -UsePowerShell -HooksDir $tempDir 3>$null
    }

    AfterAll {
        # Restore the original git hooks path before deleting the temp dir
        if ($script:originalHooksPath) {
            git config --global core.hooksPath $script:originalHooksPath
        } else {
            git config --global --unset core.hooksPath 2>$null
        }

        if (Test-Path $tempDir) {
            Remove-Item $tempDir -Recurse -Force
        }
    }

    It 'should set core.hooksPath with forward slashes (C:/...), not POSIX /c/ notation' {
        $configuredPath = git config --global core.hooksPath
        $configuredPath | Should -Not -Match '\\'
        if ($IsWindows) {
            $configuredPath | Should -Match '^[A-Za-z]:/'
            $configuredPath | Should -Not -Match '^/[a-z]/'
        }
    }

    It 'should write the commit-msg shim without a UTF-8 BOM' {
        $shimPath = Join-Path $tempDir 'commit-msg'
        $shimPath | Should -Exist

        $bytes = [System.IO.File]::ReadAllBytes($shimPath)
        $bytes.Length | Should -BeGreaterOrEqual 3

        $hasBOM = ($bytes[0] -eq 0xEF) -and ($bytes[1] -eq 0xBB) -and ($bytes[2] -eq 0xBF)
        $hasBOM | Should -BeFalse
    }

    It 'should install the filter shim as both prepare-commit-msg and commit-msg' {
        foreach ($name in 'prepare-commit-msg', 'commit-msg') {
            $content = Get-Content -Raw (Join-Path $tempDir $name)
            $content | Should -Match 'commit-msg\.ps1'
            $content | Should -Match 'run-local-hook'
        }
    }

    It 'should install run-local-hook with LF line endings' {
        $path = Join-Path $tempDir 'run-local-hook'
        $path | Should -Exist
        [System.IO.File]::ReadAllText($path) | Should -Not -Match "`r"
    }

    It 'should install pass-through hooks for client-side hook names' {
        foreach ($name in 'pre-commit', 'pre-merge-commit', 'post-checkout', 'post-rewrite') {
            $path = Join-Path $tempDir $name
            $path | Should -Exist
            Get-Content -Raw $path | Should -Match 'Installed by BenjaminMichaelis/Config git-hooks'
        }
    }

    It 'should not install pass-throughs for hooks that fire on every git command' {
        Join-Path $tempDir 'reference-transaction' | Should -Not -Exist
        Join-Path $tempDir 'post-index-change' | Should -Not -Exist
    }

    It 'should leave a pre-existing foreign hook untouched' {
        [System.IO.File]::ReadAllText((Join-Path $tempDir 'pre-push')) | Should -BeExactly $script:foreignHook
    }
}
