#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
# openspec-kit/install.sh および scripts/verify-gate.sh のテスト（Pester 5+）
#   実行: Import-Module Pester -MinimumVersion 5.0; Invoke-Pester ./tests/openspec-kit.sh.Tests.ps1 -Output Detailed

BeforeAll {
    $script:PreviousEncoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $script:GitBash = if (Test-Path 'C:\Program Files\Git\bin\bash.exe') {
        'C:\Program Files\Git\bin\bash.exe'
    }
    else {
        (Get-Command bash -ErrorAction Stop).Source
    }

    $script:InstallPs1 = Join-Path $PSScriptRoot '..\openspec-kit\install.ps1' | Resolve-Path
    $script:InstallSh = (Resolve-Path (Join-Path $PSScriptRoot '..\openspec-kit\install.sh')).Path.Replace('\', '/')
    $script:GateSh = (Resolve-Path (Join-Path $PSScriptRoot '..\openspec-kit\scripts\verify-gate.sh')).Path.Replace('\', '/')
    $script:KitTemplates = Join-Path $PSScriptRoot '..\openspec-kit\templates' | Resolve-Path
    $script:KitAgents = Join-Path $PSScriptRoot '..\openspec-kit\agents' | Resolve-Path
    $script:KitSkills = Join-Path $PSScriptRoot '..\openspec-kit\skills' | Resolve-Path

    function New-TargetProject {
        $dir = Join-Path ([IO.Path]::GetTempPath()) ("osk-sh-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $dir 'openspec') -Force | Out-Null
        return $dir
    }

    function Invoke-Bash([string]$ScriptPath, [string[]]$Arguments = @()) {
        $psi = [System.Diagnostics.ProcessStartInfo]::new($script:GitBash)
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
        # MSYS2 の argv パースによる {} ブレース展開・グロブ展開・未クォート ' 解釈を抑止する
        $psi.Environment['MSYS'] = 'noglob'

        $allArgs = @($ScriptPath)
        if ($Arguments) {
            $allArgs += $Arguments
        }
        $quotedArgs = foreach ($arg in $allArgs) {
            $s = if ($null -eq $arg) { '' } else { [string]$arg }
            '"' + $s.Replace('"', '"' + "'" + '"' + "'" + '"') + '"'
        }
        $psi.Arguments = ($quotedArgs -join ' ')

        $proc = [System.Diagnostics.Process]::Start($psi)
        try {
            $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
            $stderrTask = $proc.StandardError.ReadToEndAsync()
            $proc.WaitForExit()
            $outText = $stdoutTask.GetAwaiter().GetResult()
            $errText = $stderrTask.GetAwaiter().GetResult()
            $parts = @($outText, $errText) | Where-Object { -not [string]::IsNullOrEmpty($_) }
            return @{ ExitCode = $proc.ExitCode; Output = ($parts -join "`n") }
        }
        finally {
            $proc.Dispose()
        }
    }

    function Read-Utf8([string]$Path) {
        return [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    }

    function Write-Utf8NoBom([string]$Path, [string]$Content) {
        $parent = Split-Path -Parent $Path
        if ($parent -and -not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        [IO.File]::WriteAllText($Path, $Content, (New-Object System.Text.UTF8Encoding($false)))
    }

    function Get-RelativeFilePaths([string]$BaseDir) {
        if (-not (Test-Path -LiteralPath $BaseDir -PathType Container)) {
            return @()
        }
        $root = (Resolve-Path -LiteralPath $BaseDir).Path.TrimEnd('\', '/')
        return @(
            Get-ChildItem -LiteralPath $root -Recurse -File | ForEach-Object {
                $_.FullName.Substring($root.Length).TrimStart('\', '/').Replace('\', '/')
            } | Sort-Object
        )
    }

    function Test-HasUtf8Bom([string]$Path) {
        $bytes = [IO.File]::ReadAllBytes($Path)
        return ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    }

    function Assert-DirectoryBytesParity([string]$PsDir, [string]$ShDir, [string]$ScenarioName) {
        $psFiles = Get-RelativeFilePaths $PsDir
        $shFiles = Get-RelativeFilePaths $ShDir
        $shFiles | Should -Be $psFiles -Because "$ScenarioName で install.ps1 と install.sh の生成ファイル一覧が一致する必要があります"

        foreach ($rel in $psFiles) {
            $p1 = Join-Path $PsDir $rel
            $p2 = Join-Path $ShDir $rel
            $b1 = [IO.File]::ReadAllBytes($p1)
            $b2 = [IO.File]::ReadAllBytes($p2)
            ($b1 -contains [byte]13) | Should -BeFalse -Because "$ScenarioName / $rel (PS) は LF 統一（CR なし）である必要があります"
            ($b2 -contains [byte]13) | Should -BeFalse -Because "$ScenarioName / $rel (SH) は LF 統一（CR なし）である必要があります"
            [System.Linq.Enumerable]::SequenceEqual($b1, $b2) | Should -BeTrue -Because "$ScenarioName / $rel の生バイト列が install.ps1 と install.sh で完全一致する必要があります (PS=$($b1.Length)B, SH=$($b2.Length)B)"
        }
    }

    function Set-ValidProposeFiles([string]$ChangeDir) {
        Set-Content -LiteralPath (Join-Path $ChangeDir 'proposal.md') -Value "# Proposal`nLevel: L2" -Encoding utf8
        Set-Content -LiteralPath (Join-Path $ChangeDir 'design.md') -Value "# Design" -Encoding utf8
        Set-Content -LiteralPath (Join-Path $ChangeDir 'test_plan.md') -Value "# Test Plan: sample-change`n| UT-01 | ok |" -Encoding utf8
        $specDir = Join-Path $ChangeDir 'specs/auth'
        New-Item -ItemType Directory -Path $specDir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $specDir 'spec.md') -Value "## ADDED Requirements`n#### Scenario: Login" -Encoding utf8
        Set-Content -LiteralPath (Join-Path $ChangeDir 'tasks.md') -Value "# Tasks`n- [ ] 1.1 Red test`n- [ ] 1.2 Green impl" -Encoding utf8
        Set-Content -LiteralPath (Join-Path $ChangeDir 'reviews.md') -Value "# Review`n| 1 | 観点 | ✅ | 確認済み |`n- **LGTM**: true" -Encoding utf8
    }
}

Describe 'Bash スクリプト品質・構文検証' {
    It 'install.sh と verify-gate.sh が bash -n 構文チェックを通過する' {
        (& $script:GitBash -n $script:InstallSh 2>&1) | Out-Null
        $LASTEXITCODE | Should -Be 0
        (& $script:GitBash -n $script:GateSh 2>&1) | Out-Null
        $LASTEXITCODE | Should -Be 0
    }

    It 'install.sh と verify-gate.sh が LF 改行（CR なし・UTF-8 BOM なし）である' {
        foreach ($p in @($script:InstallSh, $script:GateSh)) {
            $bytes = [IO.File]::ReadAllBytes($p)
            ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB) | Should -BeFalse
            ($bytes -contains [byte]13) | Should -BeFalse
        }
    }
}

Describe 'install.sh' {
    BeforeEach { $script:Target = New-TargetProject }
    AfterEach { Remove-Item -LiteralPath $script:Target -Recurse -Force -ErrorAction SilentlyContinue }

    It '[ST-04] openspec/ がない場合は非ゼロ終了コードで失敗し、ファイルを作成しない' {
        $empty = Join-Path ([IO.Path]::GetTempPath()) ("osk-sh-empty-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $empty | Out-Null
        try {
            $res = Invoke-Bash $script:InstallSh @('--target-path', $empty.Replace('\', '/'))
            $res.ExitCode | Should -Not -Be 0
            $res.Output | Should -Match 'openspec init'
            @(Get-ChildItem -LiteralPath $empty -Recurse -Force) | Should -HaveCount 0
        }
        finally { Remove-Item -LiteralPath $empty -Recurse -Force -ErrorAction SilentlyContinue }
    }

    It '[UT-03][DT-01] 新規導入（.claude + .github 存在、auto）で全テンプレート・6ロール定義・スクリプト・マルチエージェントスキル・AGENTS.md を配置し、Zero-State 案内は出力しない' {
        New-Item -ItemType Directory -Path (Join-Path $script:Target '.claude') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:Target '.github') -Force | Out-Null
        $res = Invoke-Bash $script:InstallSh @('--target-path', $script:Target.Replace('\', '/'), '--base-branch', 'trunk', '--evidence-dir', 'out/evidence/')
        $res.ExitCode | Should -Be 0 -Because $res.Output
        $res.Output | Should -Not -Match '未検出のため' -Because '他エージェント検出時は Zero-State 案内を出力してはなりません'

        $expectedTpl = Get-ChildItem $script:KitTemplates -File | ForEach-Object Name | Sort-Object
        $actualTpl = Get-ChildItem (Join-Path $script:Target 'openspec/templates') -File | ForEach-Object Name | Sort-Object
        $actualTpl | Should -Be $expectedTpl
        $requiredTemplates = @(
            'test_plan.md',
            'review_record.md',
            'checklist_propose.md',
            'checklist_apply_impl.md',
            'checklist_apply_test.md',
            'handover.md',
            'pr_body.md'
        )
        foreach ($tplName in $requiredTemplates) {
            $actualTpl | Should -Contain $tplName -Because "必須テンプレート $tplName が配置される必要があります"
        }
        $actualTpl | Should -Not -Contain 'checklist_archive.md' -Because '廃止された checklist_archive.md は配置されてはなりません'

        $actualAgents = Get-ChildItem (Join-Path $script:Target '.claude/agents') -File | ForEach-Object Name | Sort-Object
        $actualAgents.Count | Should -Be 6

        $expectedSkills = Get-RelativeFilePaths $script:KitSkills
        $expectedSkills | Should -Contain 'sdd-apply/references/verify-fallback.md'
        $expectedSkills | Should -Not -Contain 'sdd-archive/scripts/run_archive_review.py'
        foreach ($skillDir in @('.agents/skills', '.claude/skills', '.github/skills')) {
            (Get-RelativeFilePaths (Join-Path $script:Target $skillDir)) | Should -Be $expectedSkills -Because "$skillDir に全スキルが再帰展開される必要があります"
        }
        Test-Path -LiteralPath (Join-Path $script:Target '.opencode') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:Target '.hermes') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:Target '.agents/workflows') | Should -BeFalse

        (Join-Path $script:Target 'openspec/scripts/verify-gate.sh') | Should -Exist
        (Join-Path $script:Target 'openspec/scripts/verify-gate.ps1') | Should -Exist
        Test-HasUtf8Bom (Join-Path $script:Target 'openspec/scripts/verify-gate.ps1') | Should -BeTrue
        Test-HasUtf8Bom (Join-Path $script:Target 'AGENTS.md') | Should -BeFalse
        Read-Utf8 (Join-Path $script:Target 'openspec/config.yaml') | Should -Match 'ベースブランチ: trunk'
        Read-Utf8 (Join-Path $script:Target 'AGENTS.md') | Should -Match 'git checkout trunk'
        Read-Utf8 (Join-Path $script:Target '.agents/skills/sdd-propose/references/sdd-reference.md') | Should -Match 'git checkout trunk'
        (Get-Content (Join-Path $script:Target '.gitignore')) | Should -Contain 'out/evidence/'
    }

    It '[DT-02][ST-01][E2E-02] 他エージェントディレクトリが一切ない空プロジェクトで --agent-targets auto 実行時、.agents/skills のみ配置し Zero-State 案内を出力する' {
        $res = Invoke-Bash $script:InstallSh @('--target-path', $script:Target.Replace('\', '/'), '--agent-targets', 'auto')
        $res.ExitCode | Should -Be 0 -Because $res.Output

        $expectedSkills = Get-RelativeFilePaths $script:KitSkills
        (Get-RelativeFilePaths (Join-Path $script:Target '.agents/skills')) | Should -Be $expectedSkills
        foreach ($dir in @('.claude', '.github', '.opencode', '.hermes')) {
            Test-Path -LiteralPath (Join-Path $script:Target $dir) | Should -BeFalse
        }
        $res.Output | Should -Match '(--agent-targets|-AgentTargets)' -Because 'Zero-State での追加展開オプション案内が必要です'
    }

    It '[UT-04][DT-03] --agent-targets all で 5 エージェントすべて（.agents, .claude, .github, .opencode, .hermes の各 skills/）に展開し、旧 sdd-*.md を退避する' {
        $wfDir = Join-Path $script:Target '.agents/workflows'
        New-Item -ItemType Directory -Path $wfDir -Force | Out-Null
        Write-Utf8NoBom (Join-Path $wfDir 'sdd-propose.md') 'legacy-propose'

        $res = Invoke-Bash $script:InstallSh @('--target-path', $script:Target.Replace('\', '/'), '--agent-targets', 'all')
        $res.ExitCode | Should -Be 0 -Because $res.Output

        $expectedSkills = Get-RelativeFilePaths $script:KitSkills
        foreach ($dir in @('.agents/skills', '.claude/skills', '.github/skills', '.opencode/skills', '.hermes/skills')) {
            (Get-RelativeFilePaths (Join-Path $script:Target $dir)) | Should -Be $expectedSkills -Because "$dir にスキル一式が必要です"
        }
        Test-Path -LiteralPath (Join-Path $wfDir 'sdd-propose.md') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $wfDir 'sdd-propose.md.bak') | Should -BeTrue
    }

    It '[UT-05][DT-04][DT-05][UT-11] --agent-targets " Claude , copilot " では .claude/skills と .github/skills のみ作成し、.agents/skills は作成せず旧 sdd-*.md も退避しない。antigravity,claude 指定時は両方作成＋退避する' {
        $wfDir = Join-Path $script:Target '.agents/workflows'
        New-Item -ItemType Directory -Path $wfDir -Force | Out-Null
        Write-Utf8NoBom (Join-Path $wfDir 'sdd-propose.md') 'legacy-propose'

        $t = $script:Target.Replace('\', '/')
        $res = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', ' Claude , copilot ')
        $res.ExitCode | Should -Be 0 -Because $res.Output

        $expectedSkills = Get-RelativeFilePaths $script:KitSkills
        (Get-RelativeFilePaths (Join-Path $script:Target '.claude/skills')) | Should -Be $expectedSkills
        (Get-RelativeFilePaths (Join-Path $script:Target '.github/skills')) | Should -Be $expectedSkills
        Test-Path -LiteralPath (Join-Path $script:Target '.agents/skills') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $wfDir 'sdd-propose.md') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $wfDir 'sdd-propose.md.bak') | Should -BeFalse

        # DT-05: antigravity,claude
        $res2 = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'antigravity,claude', '--force')
        $res2.ExitCode | Should -Be 0 -Because $res2.Output
        Test-Path -LiteralPath (Join-Path $script:Target '.agents/skills/sdd-propose/SKILL.md') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $wfDir 'sdd-propose.md') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $wfDir 'sdd-propose.md.bak') | Should -BeTrue
    }

    It '[UT-06][UT-07][DT-06][E2E-03] 不正な --agent-targets（空文字・空白・空トークン・未知ターゲット・auto混在）は非ゼロ終了しファイル変更を行わず、その後 --agent-targets claude,claude でリカバリ完了できる' {
        $t = $script:Target.Replace('\', '/')
        foreach ($bad in @('', '   ', 'claude,', ',claude', 'claude,,copilot', 'claude,unknown_cli', 'auto,claude', 'all,claude')) {
            $res = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', $bad)
            $res.ExitCode | Should -Not -Be 0 -Because "不正な --agent-targets '$bad' は非ゼロ終了する必要があります"
            $res.Output | Should -Not -Match '未知のオプション:\s*--agent-targets' -Because '--agent-targets オプション自体は認識した上でターゲット値バリデーションで拒否する必要があります'
            @(Get-ChildItem -LiteralPath $script:Target -Recurse -File) | Should -HaveCount 0 -Because "不正値 '$bad' でファイル書き込みが行われてはなりません"
        }

        $rec = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'claude,claude')
        $rec.ExitCode | Should -Be 0 -Because $rec.Output
        (Get-RelativeFilePaths (Join-Path $script:Target '.claude/skills')) | Should -Be (Get-RelativeFilePaths $script:KitSkills)
    }

    It '[IT-02] 再実行（--force --skip-config）しても AGENTS.md の管理区間は 1 つのまま（冪等）' {
        $t = $script:Target.Replace('\', '/')
        (Invoke-Bash $script:InstallSh @('--target-path', $t)).ExitCode | Should -Be 0
        $agentsPath = Join-Path $script:Target 'AGENTS.md'
        Set-Content -LiteralPath $agentsPath -Value ((Read-Utf8 $agentsPath) + "`n## カスタム追記`n") -Encoding utf8
        (Invoke-Bash $script:InstallSh @('--target-path', $t, '--force', '--skip-config')).ExitCode | Should -Be 0
        $first = Read-Utf8 $agentsPath
        (Invoke-Bash $script:InstallSh @('--target-path', $t, '--force', '--skip-config')).ExitCode | Should -Be 0
        $second = Read-Utf8 $agentsPath
        $second | Should -Be $first
        ([regex]::Matches($second, 'openspec-kit:begin')).Count | Should -Be 1
        $second | Should -Match '## カスタム追記'
    }

    It '[UT-08][UT-22][DT-07][DT-08] 既存スキルは --force なしで保護しつつ AGENTS.md 不整合防止の --force 再実行推奨警告を出力し、--force ありで上書き更新する' {
        $t = $script:Target.Replace('\', '/')
        (Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'claude')).ExitCode | Should -Be 0
        $skillMd = Join-Path $script:Target '.claude/skills/sdd-propose/SKILL.md'
        Write-Utf8NoBom $skillMd 'custom-skill-sh'

        $noForce = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'claude')
        $noForce.ExitCode | Should -Be 0
        (Read-Utf8 $skillMd).Trim() | Should -Be 'custom-skill-sh'
        $noForce.Output | Should -Match '(?m)^(?=[^\r\n]*\[warn\])(?=[^\r\n]*AGENTS\.md)(?=[^\r\n]*(-Force|--force))[^\r\n]+$' -Because '既存スキルスキップ時は [skip] 行とは別に同一行内に [warn]・AGENTS.md・-Force/--force を含む再実行推奨警告行が必要です'

        $withForce = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'claude', '--force')
        $withForce.ExitCode | Should -Be 0
        (Read-Utf8 $skillMd) | Should -Not -Be 'custom-skill-sh'
        (Read-Utf8 $skillMd) | Should -Match 'name:\s*sdd-propose'
    }

    It '[UT-08][DT-10] --dry-run (-WhatIf) では新規作成・既存スキル上書き・旧 sdd-*.md の .bak 退避を一切行わず、What If 予定出力にスキルと退避対象が含まれる' {
        $t = $script:Target.Replace('\', '/')
        $res = Invoke-Bash $script:InstallSh @('--target-path', $t, '--dry-run')
        $res.ExitCode | Should -Be 0
        @(Get-ChildItem -LiteralPath $script:Target -Recurse -File) | Should -HaveCount 0

        $existingSkill = Join-Path $script:Target '.claude/skills/sdd-propose/SKILL.md'
        Write-Utf8NoBom $existingSkill 'keep-existing-sh'
        $legacyWf = Join-Path $script:Target '.agents/workflows/sdd-propose.md'
        Write-Utf8NoBom $legacyWf 'keep-legacy-sh'

        $res2 = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'all', '--force', '--dry-run')
        $res2.ExitCode | Should -Be 0
        (Read-Utf8 $existingSkill).Trim() | Should -Be 'keep-existing-sh'
        Test-Path -LiteralPath $legacyWf | Should -BeTrue
        Test-Path -LiteralPath "$legacyWf.bak" | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:Target '.agents/skills') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:Target 'AGENTS.md') | Should -BeFalse
        $res2.Output | Should -Match 'What If:' -Because '--dry-run 実行時は What If: 出力が必要です'
        $res2.Output | Should -Match 'What If:[^\r\n]*(skills|sdd-propose)' -Because 'What If 出力にスキル展開対象が含まれる必要があります'
        $res2.Output | Should -Match 'What If:[^\r\n]*sdd-propose\.md' -Because 'What If 出力にレガシー退避対象が含まれる必要があります'
    }

    It '[UT-09][UT-10][DT-09][IT-03][ST-02][ST-03] 旧 sdd-*.md のみを .bak / .bak-timestamp-counter へ後段退避し、opsx-propose.md を保護し、再実行で .bak が増殖しない' {
        $t = $script:Target.Replace('\', '/')
        $wfDir = Join-Path $script:Target '.agents/workflows'
        New-Item -ItemType Directory -Path $wfDir -Force | Out-Null
        Write-Utf8NoBom (Join-Path $wfDir 'sdd-propose.md') 'v1-propose'
        Write-Utf8NoBom (Join-Path $wfDir 'sdd-apply.md') 'v1-apply'
        Write-Utf8NoBom (Join-Path $wfDir 'sdd-archive.md') 'v1-archive'
        Write-Utf8NoBom (Join-Path $wfDir 'opsx-propose.md') 'opsx-keep'

        $r1 = Invoke-Bash $script:InstallSh @('--target-path', $t, '--force', '--skip-config')
        $r1.ExitCode | Should -Be 0 -Because $r1.Output
        foreach ($name in @('sdd-propose.md', 'sdd-apply.md', 'sdd-archive.md')) {
            Test-Path -LiteralPath (Join-Path $wfDir $name) | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $wfDir "$name.bak") | Should -BeTrue
        }
        (Read-Utf8 (Join-Path $wfDir 'sdd-propose.md.bak')).Trim() | Should -Be 'v1-propose'
        (Read-Utf8 (Join-Path $wfDir 'opsx-propose.md')).Trim() | Should -Be 'opsx-keep'
        $r1.Output | Should -Match '\.bak'

        # ST-03: 再実行で増殖しない
        (Invoke-Bash $script:InstallSh @('--target-path', $t, '--force', '--skip-config')).ExitCode | Should -Be 0
        @(Get-ChildItem -LiteralPath $wfDir -Filter 'sdd-propose.md.bak*') | Should -HaveCount 1

        # UT-10: 既存 .bak がある状態で同秒連続2回退避
        Write-Utf8NoBom (Join-Path $wfDir 'sdd-propose.md') 'v2-propose'
        (Invoke-Bash $script:InstallSh @('--target-path', $t, '--force', '--skip-config')).ExitCode | Should -Be 0
        Write-Utf8NoBom (Join-Path $wfDir 'sdd-propose.md') 'v3-propose'
        (Invoke-Bash $script:InstallSh @('--target-path', $t, '--force', '--skip-config')).ExitCode | Should -Be 0

        (Read-Utf8 (Join-Path $wfDir 'sdd-propose.md.bak')).Trim() | Should -Be 'v1-propose'
        $stampedBaks = @(Get-ChildItem -LiteralPath $wfDir -File | Where-Object { $_.Name -match '^sdd-propose\.md\.bak-\d{14}-\d+$' } | Sort-Object Name)
        $stampedBaks.Count | Should -Be 2
        (@($stampedBaks | ForEach-Object { (Read-Utf8 $_.FullName).Trim() } | Sort-Object)) | Should -Be @('v2-propose', 'v3-propose')
        (Read-Utf8 (Join-Path $wfDir 'opsx-propose.md')).Trim() | Should -Be 'opsx-keep'
    }

    It '[UT-23] 既存記述肥大化で AGENTS.md が 23,999B で警告なし、24,000B 以上となった場合は実バイト数・超過数・分割案内を警告出力する' {
        $t = $script:Target.Replace('\', '/')
        $agentsPath = Join-Path $script:Target 'AGENTS.md'

        # 23,999B / 24,000B 境界テスト
        $boundaryTarget = New-TargetProject
        try {
            $bt = $boundaryTarget.Replace('\', '/')
            $bAgentsPath = Join-Path $boundaryTarget 'AGENTS.md'
            Write-Utf8NoBom $bAgentsPath "# Boundary Test`n"
            (Invoke-Bash $script:InstallSh @('--target-path', $bt, '--force', '--skip-config')).ExitCode | Should -Be 0
            (Invoke-Bash $script:InstallSh @('--target-path', $bt, '--force', '--skip-config')).ExitCode | Should -Be 0
            $syncedContent = Read-Utf8 $bAgentsPath
            $baseBytes = [IO.File]::ReadAllBytes($bAgentsPath).Length

            $pad23999 = 23999 - $baseBytes
            $pad23999 | Should -BeGreaterThan 0
            Write-Utf8NoBom $bAgentsPath (('A' * $pad23999) + $syncedContent)
            $res23999 = Invoke-Bash $script:InstallSh @('--target-path', $bt, '--force', '--skip-config')
            $res23999.ExitCode | Should -Be 0 -Because $res23999.Output
            [IO.File]::ReadAllBytes($bAgentsPath).Length | Should -Be 23999
            $res23999.Output | Should -Not -Match '\[warn\].*24,?000' -Because '23,999 バイトでは 24,000B 上限超過警告を出してはなりません'

            Write-Utf8NoBom $bAgentsPath (('A' * ($pad23999 + 1)) + $syncedContent)
            $res24000 = Invoke-Bash $script:InstallSh @('--target-path', $bt, '--force', '--skip-config')
            $res24000.ExitCode | Should -Be 0 -Because $res24000.Output
            [IO.File]::ReadAllBytes($bAgentsPath).Length | Should -Be 24000
            $res24000.Output | Should -Match '\[warn\].*24,?000' -Because '24,000 バイト以上では上限超過警告が必要です'
            $res24000.Output | Should -Match '実バイト数:\s*24000'
            $res24000.Output | Should -Match '超過:\s*0'
        }
        finally {
            Remove-Item -LiteralPath $boundaryTarget -Recurse -Force -ErrorAction SilentlyContinue
        }

        Write-Utf8NoBom $agentsPath ("# Large Project Rules`n`n" + ('A' * 20000) + "`n")
        $res = Invoke-Bash $script:InstallSh @('--target-path', $t, '--force', '--skip-config')
        $res.ExitCode | Should -Be 0 -Because $res.Output
        $totalBytes = [IO.File]::ReadAllBytes($agentsPath).Length
        $totalBytes | Should -BeGreaterOrEqual 24000
        $res.Output | Should -Match "$totalBytes"
        $res.Output | Should -Match "$(($totalBytes - 24000))"
        $res.Output | Should -Match '(24,?000|分割|別ファイル|references)'
    }

    It '[UT-24][IT-06] 破損マーカー AGENTS.md（<CaseName>）に対しては二重追記せず非ゼロ終了し、元のファイル内容を保持する' -ForEach @(
        @{ CaseName = 'beginのみ'; Content = "# Project Rules`n`n<!-- openspec-kit:begin (install.ps1 により管理。手動編集は再同期で上書きされます) -->`n途中のルール（endマーカー欠損）`n" },
        @{ CaseName = 'endのみ'; Content = "# Project Rules`n`n<!-- openspec-kit:end -->`n" },
        @{ CaseName = '順序逆転(end先行後にbegin)'; Content = "# Project Rules`n`n<!-- openspec-kit:end -->`n途中`n<!-- openspec-kit:begin -->`n" },
        @{ CaseName = '同一行順序逆転(end ... begin)'; Content = "# Project Rules`n<!-- openspec-kit:end --> <!-- openspec-kit:begin -->`n" },
        @{ CaseName = '重複マーカー(begin ... end ... begin)'; Content = "# Project Rules`n<!-- openspec-kit:begin -->`nA`n<!-- openspec-kit:end -->`n<!-- openspec-kit:begin -->`n" },
        @{ CaseName = '重複マーカー(begin ... begin ... end)'; Content = "# Project Rules`n<!-- openspec-kit:begin -->`n<!-- openspec-kit:begin -->`nA`n<!-- openspec-kit:end -->`n" }
    ) {
        $t = $script:Target.Replace('\', '/')
        $agentsPath = Join-Path $script:Target 'AGENTS.md'
        Write-Utf8NoBom $agentsPath $Content

        $res = Invoke-Bash $script:InstallSh @('--target-path', $t)
        $res.ExitCode | Should -Not -Be 0 -Because "破損マーカー ($CaseName) は非ゼロ終了する必要があります"
        (Read-Utf8 $agentsPath) | Should -Be $Content
    }

    It '[UT-25][IT-06] --base-branch と --evidence-dir に特殊文字 (&, |, \) が含まれていても sed 破壊を起こさずリテラル展開される' {
        $t = $script:Target.Replace('\', '/')
        $specialBranch = 'feat/a&b|c\d'
        $specialEvidence = 'out&1/ev/'
        $res = Invoke-Bash $script:InstallSh @('--target-path', $t, '--base-branch', $specialBranch, '--evidence-dir', $specialEvidence)
        $res.ExitCode | Should -Be 0 -Because $res.Output

        (Read-Utf8 (Join-Path $script:Target 'openspec/config.yaml')).Contains($specialBranch) | Should -BeTrue
        $agents = Read-Utf8 (Join-Path $script:Target 'AGENTS.md')
        $agents.Contains($specialBranch) | Should -BeTrue
        $agents.Contains($specialEvidence) | Should -BeTrue
        (Read-Utf8 (Join-Path $script:Target '.agents/skills/sdd-propose/references/sdd-reference.md')).Contains($specialBranch) | Should -BeTrue
    }

    It '[UT-25] 二重置換が起きず（--base-branch {{EVIDENCE_DIR}}）、シングルクォート含有時も verify-gate.ps1 / verify-gate.sh に構文エラーが生じない' {
        $tDouble = New-TargetProject
        try {
            $resD = Invoke-Bash $script:InstallSh @('--target-path', $tDouble.Replace('\', '/'), '--base-branch', '{{EVIDENCE_DIR}}', '--evidence-dir', 'out/ev/')
            $resD.ExitCode | Should -Be 0 -Because $resD.Output
            (Read-Utf8 (Join-Path $tDouble 'openspec/config.yaml')).Contains('ベースブランチ: {{EVIDENCE_DIR}}') | Should -BeTrue -Because '--base-branch に指定した {{EVIDENCE_DIR}} が --evidence-dir で二重置換されてはなりません'
            (Read-Utf8 (Join-Path $tDouble 'AGENTS.md')).Contains('git checkout {{EVIDENCE_DIR}}') | Should -BeTrue
            (Read-Utf8 (Join-Path $tDouble 'AGENTS.md')).Contains('out/ev/') | Should -BeTrue
            (Read-Utf8 (Join-Path $tDouble '.agents/skills/sdd-propose/references/sdd-reference.md')).Contains('git checkout {{EVIDENCE_DIR}}') | Should -BeTrue
        }
        finally {
            Remove-Item -LiteralPath $tDouble -Recurse -Force -ErrorAction SilentlyContinue
        }

        $tQuote = New-TargetProject
        try {
            $quoteBranch = "feat/it's-branch"
            $quoteEvidence = "out/it's-ev/"
            $resQ = Invoke-Bash $script:InstallSh @('--target-path', $tQuote.Replace('\', '/'), '--base-branch', $quoteBranch, '--evidence-dir', $quoteEvidence)
            $resQ.ExitCode | Should -Be 0 -Because $resQ.Output

            $gatePs1 = Join-Path $tQuote 'openspec/scripts/verify-gate.ps1'
            $tokens = $null
            $parseErrors = $null
            [System.Management.Automation.Language.Parser]::ParseFile($gatePs1, [ref]$tokens, [ref]$parseErrors) | Out-Null
            $parseErrors | Should -HaveCount 0 -Because 'シングルクォートを含む --base-branch/--evidence-dir 展開後も verify-gate.ps1 の PowerShell 構文は有効である必要があります'

            $gateSh = (Join-Path $tQuote 'openspec/scripts/verify-gate.sh').Replace('\', '/')
            (& $script:GitBash -n $gateSh 2>&1) | Out-Null
            $LASTEXITCODE | Should -Be 0
            (Read-Utf8 (Join-Path $tQuote 'openspec/config.yaml')).Contains($quoteBranch) | Should -BeTrue
            (Read-Utf8 (Join-Path $tQuote 'AGENTS.md')).Contains($quoteBranch) | Should -BeTrue
        }
        finally {
            Remove-Item -LiteralPath $tQuote -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It '[UT-25][IT-06] --base-branch / --evidence-dir / --agent-targets に改行 (\n) が含まれる場合は書き込み前に非ゼロ終了する' -ForEach @(
        @{ Flag = '--base-branch'; Val = "main`nfoo" },
        @{ Flag = '--evidence-dir'; Val = "out/`nevid/" },
        @{ Flag = '--agent-targets'; Val = "claude`ncopilot" }
    ) {
        $t = $script:Target.Replace('\', '/')
        $res = Invoke-Bash $script:InstallSh @('--target-path', $t, $Flag, $Val)
        $res.ExitCode | Should -Not -Be 0 -Because "$Flag に改行が含まれる場合は事前エラー停止する必要があります"
        @(Get-ChildItem -LiteralPath $script:Target -Recurse -File) | Should -HaveCount 0
    }

    It '[IT-06] 配置予定ファイル位置（<ConflictPath>）に既存ディレクトリが存在する場合は前半ファイル書き込み前に非ゼロ終了する' -ForEach @(
        @{ ConflictPath = '.claude/skills/sdd-propose/SKILL.md'; ExtraArgs = @('--agent-targets', 'claude') },
        @{ ConflictPath = 'CLAUDE.md'; ExtraArgs = @() },
        @{ ConflictPath = 'openspec/config.yaml'; ExtraArgs = @() }
    ) {
        New-Item -ItemType Directory -Path (Join-Path $script:Target $ConflictPath) -Force | Out-Null
        $t = $script:Target.Replace('\', '/')
        $argList = @('--target-path', $t) + $ExtraArgs
        $res = Invoke-Bash $script:InstallSh $argList
        $res.ExitCode | Should -Not -Be 0 -Because "$ConflictPath が既存ディレクトリの場合は書き込み前に非ゼロ終了する必要があります"
        Test-Path -LiteralPath (Join-Path $script:Target 'openspec/templates') | Should -BeFalse -Because 'ファイル配置前に衝突を検知して中断する必要があります'
        Test-Path -LiteralPath (Join-Path $script:Target 'AGENTS.md') | Should -BeFalse
    }

    It '[IT-06][IT-07] 展開先（.claude または .claude/skills）がディレクトリではなく通常ファイルとして存在する場合は書き込み前に非ゼロ終了し、旧 sdd-*.md を退避して消してしまわない' {
        $t = $script:Target.Replace('\', '/')
        $wfDir = Join-Path $script:Target '.agents/workflows'
        New-Item -ItemType Directory -Path $wfDir -Force | Out-Null
        $legacyPropose = Join-Path $wfDir 'sdd-propose.md'
        Write-Utf8NoBom $legacyPropose 'must-survive-on-failure-sh'

        $claudeFile = Join-Path $script:Target '.claude'
        Write-Utf8NoBom $claudeFile 'not-a-directory'

        $res = Invoke-Bash $script:InstallSh @('--target-path', $t)
        $res.ExitCode | Should -Not -Be 0 -Because '.claude が通常ファイルの場合は書き込み前に非ゼロ終了する必要があります'
        Test-Path -LiteralPath (Join-Path $script:Target 'openspec/templates') | Should -BeFalse -Because '展開先パス種別検証はファイル書き込み前に行う必要があります'
        Test-Path -LiteralPath $legacyPropose | Should -BeTrue
        Test-Path -LiteralPath "$legacyPropose.bak" | Should -BeFalse
        (Read-Utf8 $claudeFile).Trim() | Should -Be 'not-a-directory'
    }

    It '[IT-07] 事前検証通過後にスキルファイル配置が ReadOnly 属性等で失敗した場合は停止し、旧 .agents/workflows/sdd-*.md が退避されて消滅しない' {
        $t = $script:Target.Replace('\', '/')
        $wfDir = Join-Path $script:Target '.agents/workflows'
        New-Item -ItemType Directory -Path $wfDir -Force | Out-Null
        $legacyPropose = Join-Path $wfDir 'sdd-propose.md'
        Write-Utf8NoBom $legacyPropose 'must-survive-on-copy-failure-sh'

        $skillMd = Join-Path $script:Target '.agents/skills/sdd-propose/SKILL.md'
        Write-Utf8NoBom $skillMd 'readonly-skill-sh'
        Set-ItemProperty -LiteralPath $skillMd -Name IsReadOnly -Value $true
        try {
            $res = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'antigravity', '--force', '--skip-config')
            $res.ExitCode | Should -Not -Be 0 -Because 'ReadOnly スキルの上書き失敗時は非ゼロ終了する必要があります'
            Test-Path -LiteralPath $legacyPropose | Should -BeTrue -Because 'スキルコピー失敗時は旧ワークフローを退避してはなりません'
            Test-Path -LiteralPath "$legacyPropose.bak" | Should -BeFalse
        }
        finally {
            if (Test-Path -LiteralPath $skillMd) {
                Set-ItemProperty -LiteralPath $skillMd -Name IsReadOnly -Value $false
            }
        }
    }

    It '[IT-08] 旧 .agents/workflows/sdd-*.md の退避（リネーム）がファイルロックで失敗した場合は対象パスと復旧案内を出して非ゼロ終了する' {
        $t = $script:Target.Replace('\', '/')
        $wfDir = Join-Path $script:Target '.agents/workflows'
        New-Item -ItemType Directory -Path $wfDir -Force | Out-Null
        $lockedFile = Join-Path $wfDir 'sdd-propose.md'
        Write-Utf8NoBom $lockedFile 'locked-legacy-workflow-sh'

        $fs = [System.IO.File]::Open($lockedFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        try {
            $res = Invoke-Bash $script:InstallSh @('--target-path', $t, '--force', '--skip-config')
            Test-Path -LiteralPath (Join-Path $script:Target '.agents/skills/sdd-propose/SKILL.md') | Should -BeTrue -Because 'スキル配置成功後の後段退避ステップで検査される必要があります'
            $res.ExitCode | Should -Not -Be 0 -Because '退避リネーム失敗時は非ゼロ終了する必要があります'
            $res.Output | Should -Match 'sdd-propose\.md'
            $res.Output | Should -Match '(退避|バックアップ|\.bak|手動|リネーム|削除)' -Because '退避失敗時の復旧案内が必要です'
        }
        finally {
            $fs.Dispose()
        }
    }

    It '.claude/ 未存在の新規プロジェクトに --agent-targets claude を実行すると初回から .claude/agents と .claude/skills の両方が作成される' {
        $t = $script:Target.Replace('\', '/')
        $res = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'claude')
        $res.ExitCode | Should -Be 0 -Because $res.Output
        (Get-ChildItem (Join-Path $script:Target '.claude/agents') -File).Count | Should -Be 6
        Test-Path -LiteralPath (Join-Path $script:Target '.claude/skills/sdd-propose/SKILL.md') | Should -BeTrue
    }

    It '必須 --target-path 未指定時、および既存 config.yaml / --overwrite-config / マーカーなし AGENTS.md 追記 / 非 @AGENTS.md 警告を正しく処理する' {
        $noArg = Invoke-Bash $script:InstallSh @('--base-branch', 'main')
        $noArg.ExitCode | Should -Not -Be 0

        $cfgPath = Join-Path $script:Target 'openspec/config.yaml'
        Write-Utf8NoBom $cfgPath "custom-config: true`n"
        $agentsPath = Join-Path $script:Target 'AGENTS.md'
        Write-Utf8NoBom $agentsPath "# Project Custom Rules`nkeep me`n"
        $claudeMd = Join-Path $script:Target 'CLAUDE.md'
        Write-Utf8NoBom $claudeMd "# Custom Claude`nkeep me`n"
        $geminiMd = Join-Path $script:Target 'GEMINI.md'
        Write-Utf8NoBom $geminiMd "# Custom Gemini`nkeep me`n"

        $t = $script:Target.Replace('\', '/')
        $res1 = Invoke-Bash $script:InstallSh @('--target-path', $t, '--base-branch', 'main', '--evidence-dir', 'test-results/')
        $res1.ExitCode | Should -Be 0 -Because $res1.Output
        (Read-Utf8 $cfgPath) | Should -Match 'custom-config: true'
        Test-Path -LiteralPath (Join-Path $script:Target 'openspec/config.kit.yaml') | Should -BeTrue
        $agentsAfter = Read-Utf8 $agentsPath
        $agentsAfter | Should -Match '# Project Custom Rules'
        $agentsAfter | Should -Match '<!-- openspec-kit:begin'
        $res1.Output | Should -Match 'CLAUDE\.md'
        $res1.Output | Should -Match 'GEMINI\.md'
        (Read-Utf8 $claudeMd) | Should -Match '# Custom Claude'
        (Read-Utf8 $geminiMd) | Should -Match '# Custom Gemini'

        $res2 = Invoke-Bash $script:InstallSh @('--target-path', $t, '--base-branch', 'main', '--evidence-dir', 'test-results/', '--overwrite-config')
        $res2.ExitCode | Should -Be 0 -Because $res2.Output
        @(Get-ChildItem (Join-Path $script:Target 'openspec') -Filter 'config.yaml.bak-*' -File).Count | Should -BeGreaterOrEqual 1
        (Read-Utf8 $cfgPath) | Should -Not -Match 'custom-config: true'
    }

    It '[IT-01] 同一条件（<Mode>）で install.ps1 と install.sh の配置ファイル一覧・生バイト列・LF 統一・BOM 有無が完全一致する' -ForEach @(
        @{ Mode = 'auto'; PreCreateDirs = @('.claude', '.github') },
        @{ Mode = 'all'; PreCreateDirs = @() },
        @{ Mode = 'claude,copilot'; PreCreateDirs = @() }
    ) {
        $psTarget = New-TargetProject
        $shTarget = New-TargetProject
        try {
            foreach ($d in $PreCreateDirs) {
                New-Item -ItemType Directory -Path (Join-Path $psTarget $d) -Force | Out-Null
                New-Item -ItemType Directory -Path (Join-Path $shTarget $d) -Force | Out-Null
            }

            & $script:InstallPs1 -TargetPath $psTarget -BaseBranch 'main' -EvidenceDir 'test-results/' -AgentTargets $Mode *>$null
            $shRes = Invoke-Bash $script:InstallSh @('--target-path', $shTarget.Replace('\', '/'), '--base-branch', 'main', '--evidence-dir', 'test-results/', '--agent-targets', $Mode)
            $shRes.ExitCode | Should -Be 0 -Because $shRes.Output

            Assert-DirectoryBytesParity -PsDir $psTarget -ShDir $shTarget -ScenarioName "Mode=$Mode"
        }
        finally {
            Remove-Item -LiteralPath $psTarget -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $shTarget -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It '[IT-01] 既存 AGENTS.md に end マーカー直後の空行＋## カスタム追記がある再同期状態で install.ps1 と install.sh の生バイト列が完全一致し、空行が増減しない' {
        $psTarget = New-TargetProject
        $shTarget = New-TargetProject
        try {
            foreach ($d in @('.claude', '.github')) {
                New-Item -ItemType Directory -Path (Join-Path $psTarget $d) -Force | Out-Null
                New-Item -ItemType Directory -Path (Join-Path $shTarget $d) -Force | Out-Null
            }

            & $script:InstallPs1 -TargetPath $psTarget -BaseBranch 'main' -EvidenceDir 'test-results/' -AgentTargets 'auto' *>$null
            $shInit = Invoke-Bash $script:InstallSh @('--target-path', $shTarget.Replace('\', '/'), '--base-branch', 'main', '--evidence-dir', 'test-results/', '--agent-targets', 'auto')
            $shInit.ExitCode | Should -Be 0 -Because $shInit.Output

            foreach ($dir in @($psTarget, $shTarget)) {
                $ap = Join-Path $dir 'AGENTS.md'
                $raw = (Read-Utf8 $ap).Replace("`r`n", "`n")
                $withCustom = [regex]::Replace($raw, '(<!-- openspec-kit:end[^\n]*-->)\n*$', "`$1`n`n## カスタム追記`n独自ルール`n")
                Write-Utf8NoBom $ap $withCustom
            }

            & $script:InstallPs1 -TargetPath $psTarget -BaseBranch 'main' -EvidenceDir 'test-results/' -AgentTargets 'auto' -Force -SkipConfig *>$null
            $shSync = Invoke-Bash $script:InstallSh @('--target-path', $shTarget.Replace('\', '/'), '--base-branch', 'main', '--evidence-dir', 'test-results/', '--agent-targets', 'auto', '--force', '--skip-config')
            $shSync.ExitCode | Should -Be 0 -Because $shSync.Output

            Assert-DirectoryBytesParity -PsDir $psTarget -ShDir $shTarget -ScenarioName 'ResyncWithTrailingBlankLine'

            $psAgents = Read-Utf8 (Join-Path $psTarget 'AGENTS.md')
            $psAgents | Should -Match '<!-- openspec-kit:end[^\n]*-->\n\n## カスタム追記\n独自ルール\n' -Because 'end マーカー直後の空行が消えたり増えたりしてはなりません'
        }
        finally {
            Remove-Item -LiteralPath $psTarget -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $shTarget -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It '[UT-16][IT-05] 旧 run_archive_review.py と checklist_archive.md 残存時、--force なしでは削除せず警告し、--dry-run では予定表示のみ、--force で削除（PS1/SH パリティ一致）する' {
        $t = $script:Target.Replace('\', '/')
        New-Item -ItemType Directory -Path (Join-Path $script:Target '.claude') -Force | Out-Null
        $legacyAgentsScript = Join-Path $script:Target '.agents/skills/sdd-archive/scripts/run_archive_review.py'
        $legacyClaudeScript = Join-Path $script:Target '.claude/skills/sdd-archive/scripts/run_archive_review.py'
        $legacyChecklist = Join-Path $script:Target 'openspec/templates/checklist_archive.md'

        Write-Utf8NoBom $legacyAgentsScript 'legacy-archive-script'
        Write-Utf8NoBom $legacyClaudeScript 'legacy-archive-script'
        Write-Utf8NoBom $legacyChecklist 'legacy-archive-checklist'

        # 1. --force なし
        $noForce = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'auto')
        $noForce.ExitCode | Should -Be 0 -Because $noForce.Output
        Test-Path -LiteralPath $legacyAgentsScript | Should -BeTrue
        Test-Path -LiteralPath $legacyClaudeScript | Should -BeTrue
        Test-Path -LiteralPath $legacyChecklist | Should -BeTrue
        $noForce.Output | Should -Match '(?m)^(?=[^\r\n]*\[warn\])(?=[^\r\n]*(?:廃止|残存|run_archive_review\.py|checklist_archive\.md))(?=[^\r\n]*(--force|-Force))[^\r\n]+$' -Because '廃止ファイル残存時に --force 再実行推奨警告が必要です'

        # 2. --dry-run + --force
        $dryRun = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'auto', '--force', '--dry-run')
        $dryRun.ExitCode | Should -Be 0 -Because $dryRun.Output
        Test-Path -LiteralPath $legacyAgentsScript | Should -BeTrue
        Test-Path -LiteralPath $legacyClaudeScript | Should -BeTrue
        Test-Path -LiteralPath $legacyChecklist | Should -BeTrue
        $dryRun.Output | Should -Match 'What If:[^\r\n]*run_archive_review\.py'
        $dryRun.Output | Should -Match 'What If:[^\r\n]*checklist_archive\.md'

        # 3. --force で削除 + 空 scripts/ 削除
        $withForce = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'auto', '--force')
        $withForce.ExitCode | Should -Be 0 -Because $withForce.Output
        Test-Path -LiteralPath $legacyAgentsScript | Should -BeFalse
        Test-Path -LiteralPath $legacyClaudeScript | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:Target '.agents/skills/sdd-archive/scripts') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:Target '.claude/skills/sdd-archive/scripts') | Should -BeFalse
        Test-Path -LiteralPath $legacyChecklist | Should -BeFalse

        # 4. IT-05: PS1 と SH で --force クリーンアップ後の全ファイルパリティ一致
        $psTarget = New-TargetProject
        $shTarget = New-TargetProject
        try {
            foreach ($dir in @($psTarget, $shTarget)) {
                New-Item -ItemType Directory -Path (Join-Path $dir '.claude') -Force | Out-Null
                Write-Utf8NoBom (Join-Path $dir '.agents/skills/sdd-archive/scripts/run_archive_review.py') 'legacy'
                Write-Utf8NoBom (Join-Path $dir '.claude/skills/sdd-archive/scripts/run_archive_review.py') 'legacy'
                Write-Utf8NoBom (Join-Path $dir 'openspec/templates/checklist_archive.md') 'legacy'
            }
            & $script:InstallPs1 -TargetPath $psTarget -BaseBranch 'main' -EvidenceDir 'test-results/' -AgentTargets 'auto' -Force *>$null
            $shClean = Invoke-Bash $script:InstallSh @('--target-path', $shTarget.Replace('\', '/'), '--base-branch', 'main', '--evidence-dir', 'test-results/', '--agent-targets', 'auto', '--force')
            $shClean.ExitCode | Should -Be 0 -Because $shClean.Output
            Assert-DirectoryBytesParity -PsDir $psTarget -ShDir $shTarget -ScenarioName 'CleanupParity'
        }
        finally {
            Remove-Item -LiteralPath $psTarget -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $shTarget -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It '[UT-17][E2E-02] 公式 openspec-verify-change 不在の新規プロジェクトで openspec config profile 案内と verify-fallback.md 代替動作を出力し、--skip-config 旧 config.yaml に注意喚起する' {
        $t = $script:Target.Replace('\', '/')
        $resZero = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'auto')
        $resZero.ExitCode | Should -Be 0 -Because $resZero.Output
        Test-Path -LiteralPath (Join-Path $script:Target '.agents/skills/sdd-apply/references/verify-fallback.md') -PathType Leaf | Should -BeTrue
        $resZero.Output | Should -Match 'openspec config profile'
        $resZero.Output | Should -Match 'verify-fallback\.md'

        $oldConfig = "rules:`n  archive: templates/checklist_archive.md`n"
        Write-Utf8NoBom (Join-Path $script:Target 'openspec/config.yaml') $oldConfig
        $resSkip = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'auto', '--force', '--skip-config')
        $resSkip.ExitCode | Should -Be 0 -Because $resSkip.Output
        (Read-Utf8 (Join-Path $script:Target 'openspec/config.yaml')) | Should -Be $oldConfig
        $resSkip.Output | Should -Match '(?m)^(?=[^\r\n]*\[warn\])(?=[^\r\n]*config\.yaml)(?=[^\r\n]*checklist_archive\.md)[^\r\n]+$'
    }

    It '[UT-18] 公式 openspec-verify-change が導入先に存在する場合は不在案内を出さず、既存スキルを変更しない' {
        $t = $script:Target.Replace('\', '/')
        $officialVerify = Join-Path $script:Target '.claude/skills/openspec-verify-change/SKILL.md'
        $officialContent = "---`nname: openspec-verify-change`n---`n# Official Verify`n"
        Write-Utf8NoBom $officialVerify $officialContent

        $res = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'claude', '--force')
        $res.ExitCode | Should -Be 0 -Because $res.Output
        $res.Output | Should -Not -Match 'openspec config profile'
        (Read-Utf8 $officialVerify) | Should -Be $officialContent
        Test-Path -LiteralPath (Join-Path $script:Target '.claude/skills/sdd-apply/references/verify-fallback.md') -PathType Leaf | Should -BeTrue
    }

    It '[IT-04] --agent-targets all --force で 5エージェントすべてに sdd-apply/references/verify-fallback.md が展開され、run_archive_review.py と空 scripts/ が 0 件になる' {
        $t = $script:Target.Replace('\', '/')
        foreach ($agentRoot in @('.agents', '.claude', '.github', '.opencode', '.hermes')) {
            Write-Utf8NoBom (Join-Path $script:Target "$agentRoot/skills/sdd-archive/scripts/run_archive_review.py") 'legacy'
        }
        Write-Utf8NoBom (Join-Path $script:Target 'openspec/templates/checklist_archive.md') 'legacy'

        $res = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'all', '--force')
        $res.ExitCode | Should -Be 0 -Because $res.Output

        foreach ($agentRoot in @('.agents', '.claude', '.github', '.opencode', '.hermes')) {
            Test-Path -LiteralPath (Join-Path $script:Target "$agentRoot/skills/sdd-apply/references/verify-fallback.md") -PathType Leaf |
                Should -BeTrue -Because "$agentRoot に verify-fallback.md が展開される必要があります"
            Test-Path -LiteralPath (Join-Path $script:Target "$agentRoot/skills/sdd-archive/scripts") |
                Should -BeFalse -Because "$agentRoot の空 sdd-archive/scripts/ が削除される必要があります"
        }
        @(Get-ChildItem -LiteralPath $script:Target -Recurse -File -Filter 'run_archive_review.py' -ErrorAction SilentlyContinue).Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $script:Target 'openspec/templates/checklist_archive.md') | Should -BeFalse
    }

    It '[UT-16] 非空の sdd-archive/scripts/ に .gitkeep や custom_helper.py が共存する場合、--force 実行で run_archive_review.py のみ削除し他ファイルとディレクトリを保持する' {
        $t = $script:Target.Replace('\', '/')
        New-Item -ItemType Directory -Path (Join-Path $script:Target '.claude') -Force | Out-Null
        $scriptsDir = Join-Path $script:Target '.claude/skills/sdd-archive/scripts'
        $legacyScript = Join-Path $scriptsDir 'run_archive_review.py'
        $gitkeep = Join-Path $scriptsDir '.gitkeep'
        $customHelper = Join-Path $scriptsDir 'custom_helper.py'

        Write-Utf8NoBom $legacyScript 'legacy-archive-script'
        Write-Utf8NoBom $gitkeep ''
        Write-Utf8NoBom $customHelper '# custom helper'

        $res = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'claude', '--force')
        $res.ExitCode | Should -Be 0 -Because $res.Output

        Test-Path -LiteralPath $legacyScript | Should -BeFalse -Because '廃止された run_archive_review.py は削除される必要があります'
        Test-Path -LiteralPath $scriptsDir -PathType Container | Should -BeTrue -Because '他ファイルが残る場合は sdd-archive/scripts/ ディレクトリを削除してはなりません'
        Test-Path -LiteralPath $gitkeep -PathType Leaf | Should -BeTrue -Because '共存する .gitkeep を誤削除してはなりません'
        Test-Path -LiteralPath $customHelper -PathType Leaf | Should -BeTrue -Because '共存する custom_helper.py を誤削除してはなりません'
        (Read-Utf8 $customHelper) | Should -Be '# custom helper'
    }

    It '[UT-16] 廃止ファイルの削除がファイルロックで失敗した場合は対象パスと手動削除手順を出力して非ゼロ終了する' {
        $t = $script:Target.Replace('\', '/')
        $lockedChecklist = Join-Path $script:Target 'openspec/templates/checklist_archive.md'
        Write-Utf8NoBom $lockedChecklist 'locked-checklist-sh'

        $fs = [System.IO.File]::Open($lockedChecklist, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        try {
            $res = Invoke-Bash $script:InstallSh @('--target-path', $t, '--force', '--skip-config')
            $res.ExitCode | Should -Not -Be 0 -Because '廃止ファイル削除失敗時は非ゼロ終了する必要があります'
            $res.Output | Should -Match 'checklist_archive\.md' -Because '削除失敗した対象パスの明示が必要です'
            $res.Output | Should -Match '(削除|手動|rm )' -Because '手動削除の復旧手順が必要です'
        }
        finally {
            $fs.Dispose()
        }
    }

    It '[UT-17] 旧 checklist_archive.md 参照付き config.yaml 存在時に --skip-config なしで --force 実行した場合も、config.kit.yaml を並置しつつ config.yaml の注意喚起 [warn] を出力する' {
        $t = $script:Target.Replace('\', '/')
        $oldConfig = "rules:`n  archive: templates/checklist_archive.md`n"
        Write-Utf8NoBom (Join-Path $script:Target 'openspec/config.yaml') $oldConfig

        $res = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'auto', '--force')
        $res.ExitCode | Should -Be 0 -Because $res.Output

        (Read-Utf8 (Join-Path $script:Target 'openspec/config.yaml')) | Should -Be $oldConfig -Because '--overwrite-config なしでは既存 config.yaml を上書きしてはなりません'
        Test-Path -LiteralPath (Join-Path $script:Target 'openspec/config.kit.yaml') -PathType Leaf | Should -BeTrue -Because 'config.kit.yaml が並置される必要があります'
        $res.Output | Should -Match '(?m)^(?=[^\r\n]*\[warn\])(?=[^\r\n]*config\.yaml)(?=[^\r\n]*checklist_archive\.md)[^\r\n]+$' -Because '並置時も旧 config.yaml に checklist_archive.md 参照が残る場合は注意喚起 [warn] が必要です'
    }

    It '[UT-18] ターゲット外エージェント（.claude/skills/openspec-verify-change/SKILL.md）が存在する状態で --agent-targets antigravity --force を実行しても不在案内を出さない' {
        $t = $script:Target.Replace('\', '/')
        $officialVerify = Join-Path $script:Target '.claude/skills/openspec-verify-change/SKILL.md'
        $officialContent = "---`nname: openspec-verify-change`n---`n# Official Verify`n"
        Write-Utf8NoBom $officialVerify $officialContent

        $res = Invoke-Bash $script:InstallSh @('--target-path', $t, '--agent-targets', 'antigravity', '--force')
        $res.ExitCode | Should -Be 0 -Because $res.Output
        $res.Output | Should -Not -Match 'openspec config profile' -Because '導入先プロジェクトのいずれかのエージェントに公式 Verify が存在すれば不在案内を出してはなりません'
        (Read-Utf8 $officialVerify) | Should -Be $officialContent
        Test-Path -LiteralPath (Join-Path $script:Target '.agents/skills/sdd-apply/references/verify-fallback.md') -PathType Leaf | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:Target '.claude/skills/sdd-apply') | Should -BeFalse -Because '--agent-targets antigravity 指定時は .claude/skills を作成してはなりません'
    }
}

Describe 'verify-gate.sh' {
    BeforeAll {
        $script:GatePs1 = Join-Path $PSScriptRoot '..\openspec-kit\scripts\verify-gate.ps1' | Resolve-Path

        function Invoke-GateSh(
            [string]$Root,
            [string]$Gate,
            [string]$ChangeName = 'sample-change',
            [string]$EvidenceDir = '',
            [switch]$WithGitCheck
        ) {
            $argsList = @('--gate', $Gate, '--change-name', $ChangeName, '--target-path', $Root.Replace('\', '/'))
            if (-not $WithGitCheck) { $argsList += '--skip-git-check' }
            if ($EvidenceDir) { $argsList += @('--evidence-dir', $EvidenceDir) }
            return Invoke-Bash $script:GateSh $argsList
        }

        function Invoke-GatePs(
            [string]$Root,
            [string]$Gate,
            [string]$ChangeName = 'sample-change',
            [string]$EvidenceDir = '',
            [switch]$WithGitCheck
        ) {
            $argsList = @('-NoProfile', '-File', $script:GatePs1, '-Gate', $Gate, '-ChangeName', $ChangeName, '-TargetPath', $Root)
            if (-not $WithGitCheck) { $argsList += '-SkipGitCheck' }
            if ($EvidenceDir) { $argsList += @('-EvidenceDir', $EvidenceDir) }
            $output = & pwsh @argsList 2>&1
            return @{ ExitCode = $LASTEXITCODE; Output = ($output -join "`n") }
        }

        function Set-ValidArchiveFilesSh([string]$Root, [string]$ChangeDir, [datetime]$XmlTime = ([datetime]::UtcNow.AddMinutes(-5))) {
            Set-ValidProposeFiles $ChangeDir
            Write-Utf8NoBom (Join-Path $ChangeDir 'tasks.md') "- [x] 1.1 Done`n- [x] 1.2 Done`n"
            $verifyReview = @'
# レビュー記録: sample-change / apply-verify / final

- **フェーズ**: apply-verify
- **レビュアー**: se (se-reviewer)
- **使用プロトコル**: references/verify-fallback.md
- **LGTM**: true
'@
            Write-Utf8NoBom (Join-Path $ChangeDir 'reviews.md') ($verifyReview + "`n")
            $validHandover = @'
# Handover: sample-change

- **変更名**: `sample-change`
- **日付**: 2026-12-01
- **UAT承認**: 承認済み (2026-12-01)
'@
            Write-Utf8NoBom (Join-Path $ChangeDir 'handover.md') ($validHandover + "`n")
            $xmlPath = Join-Path $Root 'test-results/results.xml'
            Write-Utf8NoBom $xmlPath '<testsuites tests="2" failures="0" errors="0"><testsuite name="s1" tests="2" failures="0" errors="0"/></testsuites>'
            [System.IO.File]::SetLastWriteTimeUtc($xmlPath, $XmlTime)
        }

        function New-GateGitRepoSh([string]$Root, [string]$Branch = 'feature/gate-sh-test') {
            & git -C $Root init -q
            if ($LASTEXITCODE -ne 0) { throw "git init failed" }
            & git -C $Root config user.name "test"
            & git -C $Root config user.email "test@example.com"
            & git -C $Root checkout -q -b $Branch
            if ($LASTEXITCODE -ne 0) { throw "git checkout -b failed" }
        }
    }

    BeforeEach {
        $script:Root = New-TargetProject
        $script:ChangeDir = Join-Path $script:Root 'openspec/changes/sample-change'
        $script:BaseXmlTime = [datetime]::UtcNow.AddMinutes(-5)
        New-Item -ItemType Directory -Path $script:ChangeDir -Force | Out-Null
    }
    AfterEach { Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction SilentlyContinue }

    It 'Gate 1 (propose): L2 の必須ファイルと LGTM: true が揃っていれば PASS' {
        Set-ValidProposeFiles $script:ChangeDir
        $res = Invoke-GateSh $script:Root 'propose'
        $res.ExitCode | Should -Be 0
        $res.Output | Should -Match 'PASSED'
    }

    It 'Gate 1 (propose): L2 で test_plan.md が欠落していれば FAIL' {
        Set-ValidProposeFiles $script:ChangeDir
        Remove-Item -LiteralPath (Join-Path $script:ChangeDir 'test_plan.md')
        $res = Invoke-GateSh $script:Root 'propose'
        $res.ExitCode | Should -Be 1
        $res.Output | Should -Match 'test_plan\.md が存在しません'
    }

    It 'Gate 2 (apply): .skip( テストが放置されている場合は FAIL' {
        Set-ValidProposeFiles $script:ChangeDir
        $testDir = Join-Path $script:Root 'test'
        New-Item -ItemType Directory -Path $testDir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $testDir 'app.test.js') -Value ('it' + ".skip('pending', () => {});") -Encoding utf8
        $res = Invoke-Bash $script:GateSh @('-Gate', 'apply', '-ChangeName', 'sample-change', '-TargetPath', $script:Root.Replace('\', '/'), '-SkipGitCheck')
        $res.ExitCode | Should -Be 1
        $res.Output | Should -Match 'Skip / Ignore 状態のテストが放置'
    }

    It '[UT-07] ロール別最新 LGTM: se が LGTM: false の後に末尾へ user が LGTM: true を追記すると Gate 1/2 で FAIL し、Cycle 2 で se が LGTM: true 追記で PASS' {
        Set-ValidProposeFiles $script:ChangeDir
        $cycle1 = @'
# レビュー記録: sample-change / propose / Cycle 1
- **フェーズ**: propose
- **レビュアー**: se (se-reviewer)
- **LGTM**: false

---

# レビュー記録: sample-change / propose / Cycle 1
- **フェーズ**: propose
- **レビュアー**: user (user-reviewer)
- **LGTM**: true
'@
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'reviews.md') ($cycle1 + "`n")
        $fail1 = Invoke-GateSh $script:Root 'propose'
        $fail1.ExitCode | Should -Be 1
        $fail1.Output | Should -Match '(?i)(?:se.*LGTM:\s*false|未解消[^\r\n]*\bse\b)'
        $fail1.Output | Should -Not -Match '未解消[^\r\n]*\buser\b'

        $fail2 = Invoke-GateSh $script:Root 'apply'
        $fail2.ExitCode | Should -Be 1
        $fail2.Output | Should -Match '(?i)(?:se.*LGTM:\s*false|未解消[^\r\n]*\bse\b)'
        $fail2.Output | Should -Not -Match '未解消[^\r\n]*\buser\b'

        $cycle2 = $cycle1 + @'

---

# レビュー記録: sample-change / propose / Cycle 2
- **フェーズ**: propose
- **レビュアー**: se (se-reviewer)
- **LGTM**: true
'@
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'reviews.md') ($cycle2 + "`n")
        (Invoke-GateSh $script:Root 'propose').ExitCode | Should -Be 0
        (Invoke-GateSh $script:Root 'apply').ExitCode | Should -Be 0

        # 複数ロール併記（pg / qa）で qa が false のまま pg のみ true に更新された場合は qa 未解消で FAIL
        $multiRoleNg = @'
# レビュー記録: sample-change / apply / Group 1
- **フェーズ**: apply
- **レビュアー**: pg (pg-reviewer) / qa (qa-reviewer)
- **LGTM**: false

---

# レビュー記録: sample-change / apply / Group 1 Cycle 2
- **フェーズ**: apply
- **レビュアー**: pg (pg-reviewer)
- **LGTM**: true
'@
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'reviews.md') ($multiRoleNg + "`n")
        $multiNgRes = Invoke-GateSh $script:Root 'apply'
        $multiNgRes.ExitCode | Should -Be 1
        $multiNgRes.Output | Should -Match '(?i)(?:qa.*LGTM:\s*false|未解消[^\r\n]*\bqa\b)'
    }

    It '[UT-15][DT-08] 同一レビューブロック内に [HOLD-01] 付き保留とタグ無し保留が混在する場合は Gate 2 / Gate 3 で FAIL' {
        Set-ValidArchiveFilesSh $script:Root $script:ChangeDir $script:BaseXmlTime
        $rev = @'
# レビュー記録: sample-change / apply-verify / final
- **フェーズ**: apply-verify
- **レビュアー**: se (se-reviewer)

### 指摘1: [HOLD-01] タグあり保留
- **対応方針**: 保留

### 指摘2: タグなし保留
- **対応方針**: 保留

- **LGTM**: true
'@
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'reviews.md') ($rev + "`n")
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'handover.md') ((Read-Utf8 (Join-Path $script:ChangeDir 'handover.md')) + "`n- `[HOLD-01]` 転記済み`n")

        $res2 = Invoke-GateSh $script:Root 'apply'
        $res2.ExitCode | Should -Be 1
        $res2.Output | Should -Match '保留とした指摘に.*\[HOLD-01\].*タグが付与されていません'

        $res3 = Invoke-GateSh $script:Root 'archive'
        $res3.ExitCode | Should -Be 1
        $res3.Output | Should -Match '保留とした指摘に.*\[HOLD-01\].*タグが付与されていません'

        # #### 指摘（#4つ）が ### 4. 判定 のタグを跨がないこと、語尾「保留とする」、見出し無し複数保留も FAIL
        $revH4 = @'
# レビュー記録: sample-change / apply / Group 1
- **フェーズ**: apply
- **レビュアー**: pg (pg-reviewer)

#### 指摘1: タグなし保留
- **対応方針**: 保留

### 4. 判定
- **保留指摘（申し送り）**: [HOLD-01]
- **LGTM**: true
'@
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'reviews.md') ($revH4 + "`n")
        $resH4 = Invoke-GateSh $script:Root 'apply'
        $resH4.ExitCode | Should -Be 1
        $resH4.Output | Should -Match '保留とした指摘に.*\[HOLD-01\].*タグが付与されていません'

        $revSuffix = @'
# レビュー記録: sample-change / apply / Group 1
- **フェーズ**: apply
- **レビュアー**: pg (pg-reviewer)
### 指摘1: 語尾付き保留
- **対応方針**: 保留とする
- **LGTM**: true
'@
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'reviews.md') ($revSuffix + "`n")
        $resSuffix = Invoke-GateSh $script:Root 'apply'
        $resSuffix.ExitCode | Should -Be 1
        $resSuffix.Output | Should -Match '保留とした指摘に.*\[HOLD-01\].*タグが付与されていません'

        $revNoHeadingTwo = @'
# レビュー記録: sample-change / apply / Group 1
- **フェーズ**: apply
- **レビュアー**: pg (pg-reviewer)
- **内容**: 指摘A [HOLD-01]
- **対応方針**: 保留
- **内容**: 指摘B（タグなし）
- **対応方針**: 保留
- **LGTM**: true
'@
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'reviews.md') ($revNoHeadingTwo + "`n")
        $resTwo = Invoke-GateSh $script:Root 'apply'
        $resTwo.ExitCode | Should -Be 1
        $resTwo.Output | Should -Match '保留とした指摘に.*\[HOLD-01\].*タグが付与されていません'
    }

    It '[ST-02] Gate 3 (archive): 全タスク [x]・handover.md UAT承認済み・apply-verify LGTM: true・新鮮 XML で PASS、未完了タスクがあれば FAIL' {
        Set-ValidArchiveFilesSh $script:Root $script:ChangeDir $script:BaseXmlTime

        $passRes = Invoke-GateSh $script:Root 'archive'
        $passRes.ExitCode | Should -Be 0 -Because $passRes.Output
        $passRes.Output | Should -Match 'PASSED'

        Write-Utf8NoBom (Join-Path $script:ChangeDir 'tasks.md') "- [x] 1.1 Done`n- [ ] 1.2 NotDone`n"
        $failRes = Invoke-GateSh $script:Root 'archive'
        $failRes.ExitCode | Should -Be 1
        $failRes.Output | Should -Match '未完了タスク'
    }

    It '[UT-15][ST-03][ST-04] Gate 3 (archive): 末尾ブロックが apply-verify でない場合および UAT承認: 承認済み 欠落時は FAIL' {
        Set-ValidArchiveFilesSh $script:Root $script:ChangeDir $script:BaseXmlTime
        $staleVerify = @'
# レビュー記録: sample-change / apply-verify / final
- **フェーズ**: apply-verify
- **レビュアー**: se (se-reviewer)
- **LGTM**: true

---

# レビュー記録: sample-change / apply / UAT-fix
- **フェーズ**: apply
- **レビュアー**: pg (pg-reviewer)
- **LGTM**: true
'@
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'reviews.md') ($staleVerify + "`n")
        $resVerify = Invoke-GateSh $script:Root 'archive'
        $resVerify.ExitCode | Should -Be 1
        $resVerify.Output | Should -Match 'apply-verify'

        Set-ValidArchiveFilesSh $script:Root $script:ChangeDir $script:BaseXmlTime
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'handover.md') "# Handover: sample-change`n- **UAT承認**: 承認済み (<YYYY-MM-DD>)`n"
        $resUat = Invoke-GateSh $script:Root 'archive'
        $resUat.ExitCode | Should -Be 1
        $resUat.Output | Should -Match '(プレースホルダ|YYYY-MM-DD|UAT承認)'
    }

    It '[UT-08][UT-12][DT-01][IT-06] Gate 3 (archive): エビデンス解決・XML 破損・0件・自己閉じ空タグ＋マルチスイート混在および .. 中間パス拒否を正しく判定する' {
        Set-ValidArchiveFilesSh $script:Root $script:ChangeDir $script:BaseXmlTime
        $xmlPath = Join-Path $script:Root 'test-results/results.xml'

        # 0 バイト XML
        [IO.File]::WriteAllBytes($xmlPath, [byte[]]@())
        $emptyRes = Invoke-GateSh $script:Root 'archive'
        $emptyRes.ExitCode | Should -Be 1
        $emptyRes.Output | Should -Match '(0\s*バイト|空)'

        # 途中切断 XML
        Write-Utf8NoBom $xmlPath '<testsuites tests="1"><testsuite name="s1" tests="1"><testcase name="t1"/>'
        $brokenRes = Invoke-GateSh $script:Root 'archive'
        $brokenRes.ExitCode | Should -Be 1
        $brokenRes.Output | Should -Match '(破損|構文|解析)'

        # 総テスト数 0 件 XML
        Write-Utf8NoBom $xmlPath '<testsuite name="empty" tests="0" failures="0" errors="0" />'
        $zeroRes = Invoke-GateSh $script:Root 'archive'
        $zeroRes.ExitCode | Should -Be 1
        $zeroRes.Output | Should -Match '(テスト総数.*0|0\s*件)'

        # 自己閉じ空タグ + 複数行開始タグ + 親 tests 属性なしの正常マルチスイート XML -> PASS
        $multiXml = @'
<testsuites>
  <testsuite name="empty" tests="0" />
  <testsuite
    name="main"
    tests="5"
    failures="0"
    errors="0">
    <testcase name="ok" />
  </testsuite>
</testsuites>
'@
        Write-Utf8NoBom $xmlPath $multiXml
        [System.IO.File]::SetLastWriteTimeUtc($xmlPath, $script:BaseXmlTime)
        $multiRes = Invoke-GateSh $script:Root 'archive'
        $multiRes.ExitCode | Should -Be 0 -Because $multiRes.Output

        # test-results 不在で test/TestResults のみ存在時に自動解決で PASS
        Remove-Item -LiteralPath (Join-Path $script:Root 'test-results') -Recurse -Force
        (Invoke-GateSh $script:Root 'archive').ExitCode | Should -Be 1

        $altXml = Join-Path $script:Root 'test/TestResults/results.xml'
        Write-Utf8NoBom $altXml '<testsuites tests="2" failures="0" errors="0"><testsuite name="s1" tests="2" failures="0" errors="0"/></testsuites>'
        [System.IO.File]::SetLastWriteTimeUtc($altXml, $script:BaseXmlTime)
        (Invoke-GateSh $script:Root 'archive').ExitCode | Should -Be 0

        # --evidence-dir 明示指定で PASS
        $customXml = Join-Path $script:Root 'custom-evidence/pester.xml'
        Write-Utf8NoBom $customXml '<test-results total="1" failures="0" errors="0"><test-suite name="s" success="True"/></test-results>'
        [System.IO.File]::SetLastWriteTimeUtc($customXml, $script:BaseXmlTime)
        $explicitRes = Invoke-GateSh $script:Root 'archive' -EvidenceDir 'custom-evidence'
        $explicitRes.ExitCode | Should -Be 0 -Because $explicitRes.Output
        $explicitRes.Output | Should -Match 'PASSED'

        # .. 中間パス（sub/../../outside）によるルート外参照の拒否
        $outsideName = "osk-sh-outside-" + [guid]::NewGuid().ToString('N')
        $outsideDir = Join-Path (Split-Path -Parent $script:Root) $outsideName
        New-Item -ItemType Directory -Path $outsideDir, (Join-Path $script:Root 'sub') -Force | Out-Null
        try {
            $outXml = Join-Path $outsideDir 'results.xml'
            Write-Utf8NoBom $outXml '<testsuites tests="2" failures="0" errors="0"><testsuite name="s" tests="2" failures="0" errors="0"/></testsuites>'
            [System.IO.File]::SetLastWriteTimeUtc($outXml, $script:BaseXmlTime)

            $travRes = Invoke-GateSh $script:Root 'archive' -EvidenceDir "sub/../../$outsideName"
            $travRes.ExitCode | Should -Not -Be 0
            $travRes.Output | Should -Match '(\.\.|evidence-dir|EvidenceDir|エビデンス|範囲外|プロジェクト|不正|許可)'
        }
        finally {
            Remove-Item -LiteralPath $outsideDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It '[UT-13][DT-03][DT-04][DT-05][IT-06] Gate 3 (archive): message 要素・コメント・CDATA・属性内不等号・疑似属性では誤爆せず、開始タグの failures/errors/failed > 0 で具体件数付き FAIL' {
        Set-ValidArchiveFilesSh $script:Root $script:ChangeDir $script:BaseXmlTime
        $xmlPath = Join-Path $script:Root 'test-results/results.xml'

        $nunitPass = @'
<test-results name="Pester" total="2" errors="0" failures="0">
  <test-suite name="S" success="True">
    <results>
      <test-case name="safe" success="True">
        <reason><message>failures="1" errors="2" failed="1"</message></reason>
      </test-case>
    </results>
  </test-suite>
</test-results>
'@
        Write-Utf8NoBom $xmlPath $nunitPass
        [System.IO.File]::SetLastWriteTimeUtc($xmlPath, $script:BaseXmlTime)
        $passRes = Invoke-GateSh $script:Root 'archive'
        $passRes.ExitCode | Should -Be 0 -Because $passRes.Output

        # XML 宣言・UTF-8 BOM・コメント・CDATA・属性値内不等号・疑似属性 data-failures="1" で誤爆せず PASS
        $trickyXml = @'
<?xml version="1.0" encoding="utf-8"?>
<!-- <testsuite name="commented" tests="1" failures="1" errors="1" /> -->
<testsuites tests="2" failures="0" errors="0" data-failures="1">
  <testsuite name="a -> b failures='1'" tests="2" failures="0" errors="0">
    <testcase name="cdata-check">
      <system-out><![CDATA[<testsuite failures="1" failed="1" />]]></system-out>
    </testcase>
  </testsuite>
</testsuites>
'@
        [IO.File]::WriteAllText($xmlPath, $trickyXml, (New-Object System.Text.UTF8Encoding($true)))
        [System.IO.File]::SetLastWriteTimeUtc($xmlPath, $script:BaseXmlTime)
        $trickyRes = Invoke-GateSh $script:Root 'archive'
        $trickyRes.ExitCode | Should -Be 0 -Because $trickyRes.Output

        $badCases = @(
            @{ Xml = '<testsuites tests="2" failures="1" errors="0"><testsuite name="s1" tests="2" failures="1" errors="0"/></testsuites>'; Pattern = 'failures\s*=\s*1' },
            @{ Xml = '<testsuites tests="2" failures="0" errors="2"><testsuite name="s1" tests="2" failures="0" errors="2"/></testsuites>'; Pattern = 'errors\s*=\s*2' },
            @{ Xml = "<test-run id='1' total='3' passed='2' failed='1' />"; Pattern = 'failed\s*=\s*1' }
        )
        foreach ($c in $badCases) {
            Write-Utf8NoBom $xmlPath $c.Xml
            [System.IO.File]::SetLastWriteTimeUtc($xmlPath, $script:BaseXmlTime)
            $badRes = Invoke-GateSh $script:Root 'archive'
            $badRes.ExitCode | Should -Be 1
            $badRes.Output | Should -Match 'results\.xml'
            $badRes.Output | Should -Match $c.Pattern
        }
    }

    It '[UT-09][UT-10][UT-11][DT-02][DT-06][DT-07] Gate 3 (archive): mtime 鮮度・1秒丸め境界・複数XML最古・非Git/Git除外・ドット始まりパス・未コミット・Worktreeを正しく検証する' {
        Set-ValidArchiveFilesSh $script:Root $script:ChangeDir $script:BaseXmlTime

        # 非 Git 環境での node_modules / __pycache__ 除外 PASS
        $nmFile = Join-Path $script:Root 'node_modules/pkg/a.js'
        $pycNoGit = Join-Path $script:Root '__pycache__/a.pyc'
        Write-Utf8NoBom $nmFile 'module.exports = {};'
        Write-Utf8NoBom $pycNoGit 'pyc'
        [System.IO.File]::SetLastWriteTimeUtc($nmFile, $script:BaseXmlTime.AddSeconds(120))
        [System.IO.File]::SetLastWriteTimeUtc($pycNoGit, $script:BaseXmlTime.AddSeconds(120))
        (Invoke-GateSh $script:Root 'archive').ExitCode | Should -Be 0

        New-GateGitRepoSh $script:Root 'feature/sh-freshness'
        Write-Utf8NoBom (Join-Path $script:Root '.gitignore') "test-results/`n__pycache__/`nnode_modules/`n"

        # コミット 0 件でもクラッシュせず完走する（コード 0 件・ドキュメントのみ）
        $zeroCommitRes = Invoke-GateSh $script:Root 'archive' -WithGitCheck
        $zeroCommitRes.ExitCode | Should -Be 0 -Because $zeroCommitRes.Output

        $codeFile = Join-Path $script:Root 'src/app.sh'
        Write-Utf8NoBom $codeFile "#!/usr/bin/env bash`necho ok`n"
        [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(-20))
        & git -C $script:Root add -A
        & git -C $script:Root commit -q -m "feat: initial"
        $LASTEXITCODE | Should -Be 0

        # .gitignore 対象の __pycache__/a.pyc が XML より新しくても PASS
        Write-Utf8NoBom $pycNoGit 'pyc'
        [System.IO.File]::SetLastWriteTimeUtc($pycNoGit, $script:BaseXmlTime.AddSeconds(60))
        $cleanRes = Invoke-GateSh $script:Root 'archive' -WithGitCheck
        $cleanRes.ExitCode | Should -Be 0 -Because $cleanRes.Output

        # 1秒丸め境界: codeMtime == xmlMtime + 1s PASS / + 2s FAIL（--skip-git-check で純粋な鮮度検査）
        [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(1))
        (Invoke-GateSh $script:Root 'archive').ExitCode | Should -Be 0
        [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(2))
        $plus2Res = Invoke-GateSh $script:Root 'archive'
        $plus2Res.ExitCode | Should -Be 1
        $plus2Res.Output | Should -Match 'app\.sh'
        $plus2Res.Output | Should -Match 'results\.xml'

        # 複数 XML 混在時は最古の XML を基準に鮮度 FAIL
        [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(10))
        $newerXml = Join-Path $script:Root 'test-results/newer.xml'
        Write-Utf8NoBom $newerXml '<testsuites tests="1" failures="0" errors="0"><testsuite name="n" tests="1" failures="0" errors="0"/></testsuites>'
        [System.IO.File]::SetLastWriteTimeUtc($newerXml, $script:BaseXmlTime.AddSeconds(20))
        $multiXmlFail = Invoke-GateSh $script:Root 'archive'
        $multiXmlFail.ExitCode | Should -Be 1
        $multiXmlFail.Output | Should -Match 'results\.xml'
        Remove-Item -LiteralPath $newerXml -Force

        # コード mtime を XML と同一秒に戻しても未コミット状態なら --skip-git-check なしで FAIL
        Write-Utf8NoBom $codeFile "#!/usr/bin/env bash`necho dirty`n"
        [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime)
        $dirtyRes = Invoke-GateSh $script:Root 'archive' -WithGitCheck
        $dirtyRes.ExitCode | Should -Be 1
        $dirtyRes.Output | Should -Match 'app\.sh'
        $dirtyRes.Output | Should -Match 'git commit'

        # ドット始まりパス（.github/workflows/ci.yml）の鮮度 FAIL
        [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(-20))
        $ciFile = Join-Path $script:Root '.github/workflows/ci.yml'
        Write-Utf8NoBom $ciFile "name: ci`n"
        [System.IO.File]::SetLastWriteTimeUtc($ciFile, $script:BaseXmlTime.AddSeconds(5))
        & git -C $script:Root add -A
        & git -C $script:Root commit -q -m "ci: dot path"
        $LASTEXITCODE | Should -Be 0
        $dotRes = Invoke-GateSh $script:Root 'archive' -WithGitCheck
        $dotRes.ExitCode | Should -Be 1
        $dotRes.Output | Should -Match 'ci\.yml'
    }

    It '[UT-11] Git Worktree（.git がファイル）でもブランチ・鮮度・未コミット変更を正しく検証する' {
        $baseRepo = Join-Path ([IO.Path]::GetTempPath()) ("osk-sh-wt-base-" + [guid]::NewGuid().ToString('N'))
        $wtRoot = Join-Path ([IO.Path]::GetTempPath()) ("osk-sh-wt-leaf-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $baseRepo -Force | Out-Null
        try {
            New-GateGitRepoSh $baseRepo 'main'
            Write-Utf8NoBom (Join-Path $baseRepo 'README.md') "# Base`n"
            & git -C $baseRepo add -A
            & git -C $baseRepo commit -q -m "init"
            $LASTEXITCODE | Should -Be 0

            & git -C $baseRepo worktree add -q -b feature/sh-wt-test $wtRoot
            $LASTEXITCODE | Should -Be 0
            Test-Path -LiteralPath (Join-Path $wtRoot '.git') -PathType Leaf | Should -BeTrue

            $wtChangeDir = Join-Path $wtRoot 'openspec/changes/sample-change'
            New-Item -ItemType Directory -Path $wtChangeDir -Force | Out-Null
            Set-ValidArchiveFilesSh $wtRoot $wtChangeDir $script:BaseXmlTime
            Write-Utf8NoBom (Join-Path $wtRoot '.gitignore') "test-results/`n"
            $wtCode = Join-Path $wtRoot 'src/wt.sh'
            Write-Utf8NoBom $wtCode "echo wt`n"
            [System.IO.File]::SetLastWriteTimeUtc($wtCode, $script:BaseXmlTime.AddSeconds(-10))
            & git -C $wtRoot add -A
            & git -C $wtRoot commit -q -m "feat: worktree"
            $LASTEXITCODE | Should -Be 0

            $cleanRes = Invoke-GateSh $wtRoot 'archive' -WithGitCheck
            $cleanRes.ExitCode | Should -Be 0 -Because $cleanRes.Output

            Write-Utf8NoBom $wtCode "echo wt-dirty`n"
            [System.IO.File]::SetLastWriteTimeUtc($wtCode, $script:BaseXmlTime.AddSeconds(-5))
            $dirtyRes = Invoke-GateSh $wtRoot 'archive' -WithGitCheck
            $dirtyRes.ExitCode | Should -Be 1
            $dirtyRes.Output | Should -Match 'wt\.sh'
        }
        finally {
            & git -C $baseRepo worktree remove --force $wtRoot 2>$null | Out-Null
            Remove-Item -LiteralPath $wtRoot -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $baseRepo -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It '[UT-14][UT-15][DT-09]〜[DT-11] Gate 3 (archive): 解消済み・コメント・例示・散文言及を除外し、未転記 [HOLD-03] と handover コメント内のみの転記を検出して FAIL' {
        Set-ValidArchiveFilesSh $script:Root $script:ChangeDir $script:BaseXmlTime
        $rev = @'
# レビュー記録: sample-change / apply-verify / final
- **フェーズ**: apply-verify
- **レビュアー**: se (se-reviewer)
<!-- [HOLD-99] コメント -->
### 指摘1: [HOLD-01] 解消済み
- **対応方針**: 保留
### 指摘2: [HOLD-02] 転記済み
- **対応方針**: 保留
### 指摘3: [HOLD-03] 未転記
- **対応方針**: 保留
- **保留指摘（申し送り）**: [HOLD-xx] 形式で記載
- **解消済み保留タグ**: [HOLD-01]
- **LGTM**: true
'@
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'reviews.md') ($rev + "`n")
        $baseHo = Read-Utf8 (Join-Path $script:ChangeDir 'handover.md')
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'handover.md') ($baseHo + "`n- `[HOLD-02]` 転記済み`n")

        $failRes = Invoke-GateSh $script:Root 'archive'
        $failRes.ExitCode | Should -Be 1
        $failRes.Output | Should -Match '\[HOLD-03\]'
        $failRes.Output | Should -Not -Match '\[HOLD-02\]'
        $failRes.Output | Should -Not -Match '\[HOLD-01\]'
        $failRes.Output | Should -Not -Match '\[HOLD-99\]'

        Write-Utf8NoBom (Join-Path $script:ChangeDir 'handover.md') ($baseHo + "`n- `[HOLD-02]` 転記済み`n- `[HOLD-03]` 転記済み`n")
        $passRes = Invoke-GateSh $script:Root 'archive'
        $passRes.ExitCode | Should -Be 0 -Because $passRes.Output

        # 複数ロール併記・コードブロック例示・バッククォート付き apply-verify・末尾補足見出し・散文言及 [HOLD-77] で正常 PASS
        $revComplex = @'
# レビュー記録: sample-change / apply / Cycle 1
- **フェーズ**: apply
- **レビュアー**: qa (qa-reviewer)
- **LGTM**: false

---

# レビュー記録: sample-change / apply / Cycle 2
- **フェーズ**: apply
- **レビュアー**: pg (pg-reviewer) / qa (qa-reviewer)

### 設問1: 境界値
- **確認内容・回答**: 前回の [HOLD-77] とは別ルートで境界検証済み

### 指摘1: 採用済み指摘
- **内容**: [HOLD-77] を参考にリファクタ
- **対応方針**: 採用

```text
- **LGTM**: false
[HOLD-88]
```

- **LGTM**: true

---

# レビュー記録: sample-change / apply-verify / final
- **フェーズ**: `apply-verify`
- **レビュアー**: se (se-reviewer)
- **LGTM**: true

## 補足メモ
- 特に追加指摘なし
'@
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'reviews.md') ($revComplex + "`n")
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'handover.md') ($baseHo + "`n")
        $complexRes = Invoke-GateSh $script:Root 'archive'
        $complexRes.ExitCode | Should -Be 0 -Because $complexRes.Output

        # handover.md の HTML コメント・コードブロック内のみに [HOLD-02] がある場合は未転記として FAIL
        $revHold2 = @'
# レビュー記録: sample-change / apply-verify / final
- **フェーズ**: apply-verify
- **レビュアー**: se (se-reviewer)
### 指摘1: [HOLD-02] 申し送り対象
- **対応方針**: 保留
- **LGTM**: true
'@
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'reviews.md') ($revHold2 + "`n")
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'handover.md') ($baseHo + "`n<!-- [HOLD-02] コメント -->`n`n``````text`n[HOLD-02] コード内`n```````n")
        $hoCommentFail = Invoke-GateSh $script:Root 'archive'
        $hoCommentFail.ExitCode | Should -Be 1
        $hoCommentFail.Output | Should -Match '\[HOLD-02\]'
    }

    It '[IT-02][IT-03] 同一 Git リポジトリ上で verify-gate.ps1 と verify-gate.sh の全異常系・正常系パリティが完全一致する' {
        Set-ValidArchiveFilesSh $script:Root $script:ChangeDir $script:BaseXmlTime
        New-GateGitRepoSh $script:Root 'feature/parity-check'
        Write-Utf8NoBom (Join-Path $script:Root '.gitignore') "test-results/`n"

        $codeFile = Join-Path $script:Root 'src/parity.ps1'
        Write-Utf8NoBom $codeFile "Write-Output 'v1'`n"
        [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(-20))
        & git -C $script:Root add -A
        & git -C $script:Root commit -q -m "feat: parity baseline"
        $LASTEXITCODE | Should -Be 0

        # 1. 正常系 (PASS)
        $psPass = Invoke-GatePs $script:Root 'archive' -WithGitCheck
        $shPass = Invoke-GateSh $script:Root 'archive' -WithGitCheck
        $psPass.ExitCode | Should -Be 0 -Because $psPass.Output
        $shPass.ExitCode | Should -Be $psPass.ExitCode -Because $shPass.Output

        # 2. [HOLD-03] 未転記 (FAIL)
        $revHold = @'
# レビュー記録: sample-change / apply-verify / final
- **フェーズ**: apply-verify
- **レビュアー**: se (se-reviewer)
### 指摘1: [HOLD-01] 解消済み
- **対応方針**: 保留
### 指摘2: [HOLD-03] 残存保留
- **対応方針**: 保留
- **解消済み保留タグ**: [HOLD-01]
- **LGTM**: true
'@
        Write-Utf8NoBom (Join-Path $script:ChangeDir 'reviews.md') ($revHold + "`n")
        $psHoldFail = Invoke-GatePs $script:Root 'archive' -WithGitCheck
        $shHoldFail = Invoke-GateSh $script:Root 'archive' -WithGitCheck
        $psHoldFail.ExitCode | Should -Be 1
        $shHoldFail.ExitCode | Should -Be $psHoldFail.ExitCode
        $psHoldFail.Output | Should -Match '\[HOLD-03\]'
        $psHoldFail.Output | Should -Match '転記されていません'
        $shHoldFail.Output | Should -Match '\[HOLD-03\]'
        $shHoldFail.Output | Should -Match '転記されていません'

        # reviews.md を元に戻す
        Set-ValidArchiveFilesSh $script:Root $script:ChangeDir $script:BaseXmlTime

        # 3. XML 失敗 (FAIL)
        $xmlPath = Join-Path $script:Root 'test-results/results.xml'
        Write-Utf8NoBom $xmlPath '<testsuites tests="2" failures="1" errors="0"><testsuite name="s1" tests="2" failures="1" errors="0"/></testsuites>'
        [System.IO.File]::SetLastWriteTimeUtc($xmlPath, $script:BaseXmlTime)
        $psXmlFail = Invoke-GatePs $script:Root 'archive' -WithGitCheck
        $shXmlFail = Invoke-GateSh $script:Root 'archive' -WithGitCheck
        $psXmlFail.ExitCode | Should -Be 1
        $shXmlFail.ExitCode | Should -Be $psXmlFail.ExitCode
        $psXmlFail.Output | Should -Match 'results\.xml'
        $psXmlFail.Output | Should -Match 'failures\s*=\s*1'
        $shXmlFail.Output | Should -Match 'results\.xml'
        $shXmlFail.Output | Should -Match 'failures\s*=\s*1'

        # XML を正常に戻す
        Write-Utf8NoBom $xmlPath '<testsuites tests="2" failures="0" errors="0"><testsuite name="s1" tests="2" failures="0" errors="0"/></testsuites>'
        [System.IO.File]::SetLastWriteTimeUtc($xmlPath, $script:BaseXmlTime)

        # 4. 未コミット変更 + 鮮度切れ (FAIL)
        Write-Utf8NoBom $codeFile "Write-Output 'v2'`n"
        [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(15))
        $psDirtyFail = Invoke-GatePs $script:Root 'archive' -WithGitCheck
        $shDirtyFail = Invoke-GateSh $script:Root 'archive' -WithGitCheck
        $psDirtyFail.ExitCode | Should -Be 1
        $shDirtyFail.ExitCode | Should -Be $psDirtyFail.ExitCode
        $psDirtyFail.Output | Should -Match 'parity\.ps1'
        $psDirtyFail.Output | Should -Match '(古くなって|鮮度|未コミット)'
        $shDirtyFail.Output | Should -Match 'parity\.ps1'
        $shDirtyFail.Output | Should -Match '(古くなって|鮮度|未コミット)'

        # 5. エビデンス欠落 (FAIL)
        Remove-Item -LiteralPath (Join-Path $script:Root 'test-results') -Recurse -Force
        $psNoEv = Invoke-GatePs $script:Root 'archive'
        $shNoEv = Invoke-GateSh $script:Root 'archive'
        $psNoEv.ExitCode | Should -Be 1
        $shNoEv.ExitCode | Should -Be $psNoEv.ExitCode
        $psNoEv.Output | Should -Match '(test-results|エビデンスディレクトリが存在しません)'
        $psNoEv.Output | Should -Match '(テスト|Invoke-Pester)'
        $shNoEv.Output | Should -Match '(test-results|エビデンスディレクトリが存在しません)'
        $shNoEv.Output | Should -Match '(テスト|Invoke-Pester)'
    }

    AfterAll {
        if ($null -ne $script:PreviousEncoding) {
            [Console]::OutputEncoding = $script:PreviousEncoding
        }
    }
}
