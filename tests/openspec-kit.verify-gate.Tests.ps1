#Requires -Modules Pester
# openspec-kit/scripts/verify-gate.ps1 のテスト（Pester 5+）
#   実行: Invoke-Pester ./tests/openspec-kit.verify-gate.Tests.ps1 -Output Detailed

BeforeAll {
    $script:GateScript = Join-Path $PSScriptRoot '..\openspec-kit\scripts\verify-gate.ps1' | Resolve-Path

    function New-GateTestProject([string]$ChangeName = 'sample-change') {
        $dir = Join-Path ([IO.Path]::GetTempPath()) ("osk-gate-" + [guid]::NewGuid().ToString('N'))
        $changeDir = Join-Path $dir "openspec/changes/$ChangeName"
        New-Item -ItemType Directory -Path $changeDir -Force | Out-Null
        return @{ Root = $dir; ChangeDir = $changeDir; ChangeName = $ChangeName }
    }

    function Invoke-Gate(
        [string]$Root,
        [string]$Gate,
        [string]$ChangeName = 'sample-change',
        [string]$Level = '',
        [string]$EvidenceDir = '',
        [switch]$WithGitCheck
    ) {
        $gateParams = @{ Gate = $Gate; TargetPath = $Root }
        if (-not $WithGitCheck) { $gateParams['SkipGitCheck'] = $true }
        if ($ChangeName) { $gateParams['ChangeName'] = $ChangeName }
        if ($Level) { $gateParams['Level'] = $Level }
        if ($EvidenceDir) { $gateParams['EvidenceDir'] = $EvidenceDir }
        $exitCode = 0
        $output = @()
        try {
            $output = & $script:GateScript @gateParams *>&1
            $exitCode = if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 0 }
        }
        catch {
            $output = @("$_")
            $exitCode = 1
        }
        return @{ ExitCode = $exitCode; Output = (($output | ForEach-Object { "$_" }) -join "`n") }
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

    function Set-ValidArchiveFiles([string]$Root, [string]$ChangeDir, [datetime]$XmlTime = ([datetime]::UtcNow.AddMinutes(-2))) {
        Set-ValidProposeFiles $ChangeDir
        Set-Content -LiteralPath (Join-Path $ChangeDir 'tasks.md') -Value "- [x] 1.1 Red test`n- [x] 1.2 Green impl" -Encoding utf8
        $verifyReview = @"
# レビュー記録: sample-change / apply-verify / final

- **フェーズ**: apply-verify
- **レビュアー**: se (se-reviewer)
- **使用プロトコル**: references/verify-fallback.md
- **LGTM**: true
"@
        Set-Content -LiteralPath (Join-Path $ChangeDir 'reviews.md') -Value $verifyReview -Encoding utf8
        $validHandover = @"
# Handover: sample-change

- **変更名**: ``sample-change``
- **日付**: 2026-12-01
- **UAT承認**: 承認済み (2026-12-01)
"@
        Set-Content -LiteralPath (Join-Path $ChangeDir 'handover.md') -Value $validHandover -Encoding utf8
        $resultsDir = Join-Path $Root 'test-results'
        New-Item -ItemType Directory -Path $resultsDir -Force | Out-Null
        $xmlPath = Join-Path $resultsDir 'results.xml'
        Set-Content -LiteralPath $xmlPath -Value '<testsuites tests="2" failures="0" errors="0"><testsuite name="s1" tests="2" failures="0" errors="0"/></testsuites>' -Encoding utf8
        [System.IO.File]::SetLastWriteTimeUtc($xmlPath, $XmlTime)
    }

    function New-GateGitRepo([string]$Root, [string]$Branch = 'feature/gate-test') {
        & git -C $Root init -q
        if ($LASTEXITCODE -ne 0) { throw "git init failed" }
        & git -C $Root config user.name "test"
        & git -C $Root config user.email "test@example.com"
        & git -C $Root checkout -q -b $Branch
        if ($LASTEXITCODE -ne 0) { throw "git checkout -b failed" }
    }
}

Describe 'verify-gate.ps1' {
    BeforeEach {
        $ctx = New-GateTestProject
        $script:Root = $ctx.Root
        $script:ChangeDir = $ctx.ChangeDir
    }
    AfterEach {
        Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction SilentlyContinue
    }

    Context 'Gate 1: propose' {
        It 'L2 の全必須ファイルと LGTM: true が揃っていれば PASS (ExitCode 0)' {
            Set-ValidProposeFiles $script:ChangeDir
            $res = Invoke-Gate $script:Root 'propose'
            $res.ExitCode | Should -Be 0
            $res.Output | Should -Match 'PASSED'
        }

        It 'L2 で test_plan.md が欠落している場合は FAIL (ExitCode 1)' {
            Set-ValidProposeFiles $script:ChangeDir
            Remove-Item -LiteralPath (Join-Path $script:ChangeDir 'test_plan.md')
            $res = Invoke-Gate $script:Root 'propose'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match 'test_plan\.md が存在しません'
        }

        It 'L1 かつ skip_specs: true なら test_plan.md と specs/ がなくても PASS' {
            Set-Content -LiteralPath (Join-Path $script:ChangeDir '.openspec.yaml') -Value "level: L1`nskip_specs: true" -Encoding utf8
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'proposal.md') -Value "# Proposal" -Encoding utf8
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'tasks.md') -Value "- [ ] 1.1 Fix typo" -Encoding utf8
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value "- **LGTM**: true" -Encoding utf8
            $res = Invoke-Gate $script:Root 'propose'
            $res.ExitCode | Should -Be 0
        }

        It 'reviews.md に未記入の ✅/❌/⚠️ が残っている場合は FAIL' {
            Set-ValidProposeFiles $script:ChangeDir
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value "| 1 | 観点 | ✅/❌/⚠️ | |`n- **LGTM**: true" -Encoding utf8
            $res = Invoke-Gate $script:Root 'propose'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match '未判定のチェックリスト項目'
        }

        It 'reviews.md の最新判定が LGTM: false の場合は FAIL' {
            Set-ValidProposeFiles $script:ChangeDir
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value "- **LGTM**: true`n- **LGTM**: false" -Encoding utf8
            $res = Invoke-Gate $script:Root 'propose'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match 'LGTM: true ではありません'
        }

        It '[UT-07][ST-01] ロール別最新 LGTM: se が LGTM: false の後に末尾へ user が LGTM: true を追記しても FAIL し、Cycle 2 で se が LGTM: true を追記すると PASS' {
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
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $cycle1 -Encoding utf8
            $failRes = Invoke-Gate $script:Root 'propose'
            $failRes.ExitCode | Should -Be 1
            $failRes.Output | Should -Match 'FAILED'
            $failRes.Output | Should -Match '(?i)(?:se.*LGTM:\s*false|未解消[^\r\n]*\bse\b)'
            $failRes.Output | Should -Not -Match '未解消[^\r\n]*\buser\b'

            $cycle2 = $cycle1 + @'

---

# レビュー記録: sample-change / propose / Cycle 2
- **フェーズ**: propose
- **レビュアー**: se (se-reviewer)
- **LGTM**: true
'@
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $cycle2 -Encoding utf8
            $passRes = Invoke-Gate $script:Root 'propose'
            $passRes.ExitCode | Should -Be 0
            $passRes.Output | Should -Match 'PASSED'
        }
    }

    Context 'Gate 2: apply' {
        It 'reviews.md が LGTM: true かつ skip テストがなければ PASS' {
            Set-ValidProposeFiles $script:ChangeDir
            $res = Invoke-Gate $script:Root 'apply'
            $res.ExitCode | Should -Be 0
        }

        It 'テストディレクトリ内に .skip( テストが放置されている場合は FAIL' {
            Set-ValidProposeFiles $script:ChangeDir
            $testDir = Join-Path $script:Root 'test'
            New-Item -ItemType Directory -Path $testDir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $testDir 'app.test.js') -Value ('it' + ".skip('should work', () => {});") -Encoding utf8
            $res = Invoke-Gate $script:Root 'apply'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match 'Skip / Ignore 状態のテストが放置'
        }

        It '新形式の Q&A 回答＋破壊テストログ＋LGTM: true の reviews.md は PASS' {
            Set-ValidProposeFiles $script:ChangeDir
            $newRev = @"
# Review Record: sample-change / apply / 1.1
## 1. 挑戦的設問への回答
### 設問1: 暗黙の仮定
- **確認内容・回答**: nullチェックが実施されていることを確認
- **確認根拠**: src/index.ts:12
## 2. Adversarial QA（破壊テスト実行結果）
- **対象関数/モジュール**: `processData`
- **破壊テストコード名**: `test/adversarial.test.ts`
- **実行判定**: 堅牢性確認（Green / 落とせず）
## 4. 判定
- **LGTM**: true
"@
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $newRev -Encoding utf8
            $res = Invoke-Gate $script:Root 'apply'
            $res.ExitCode | Should -Be 0
        }

        It 'reviews.md に未記入のテンプレートプレースホルダ（<具体的な確認内容等）が残っている場合は FAIL' {
            Set-ValidProposeFiles $script:ChangeDir
            $unfilledRev = @"
# Review Record: sample-change / apply / 1.1
## 1. 挑戦的設問への回答
### 設問1: 暗黙の仮定
- **確認内容・回答**: <具体的な確認内容・回答>
- **確認根拠**: <ファイル名・行番号・関数名等>
## 4. 判定
- **LGTM**: true
"@
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $unfilledRev -Encoding utf8
            $res = Invoke-Gate $script:Root 'apply'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match '未記入のプレースホルダ'
        }

        It '[UT-07] ロール別最新 LGTM: se が LGTM: false の後に末尾へ user が LGTM: true を追記すると FAIL、Cycle 2 で se が LGTM: true を追記すると PASS' {
            Set-ValidProposeFiles $script:ChangeDir
            $cycle1 = @'
# レビュー記録: sample-change / apply / Group 1
- **フェーズ**: apply
- **レビュアー**: se (se-reviewer)
- **LGTM**: false

---

# レビュー記録: sample-change / apply / Group 1
- **フェーズ**: apply
- **レビュアー**: user (user-reviewer)
- **LGTM**: true
'@
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $cycle1 -Encoding utf8
            $failRes = Invoke-Gate $script:Root 'apply'
            $failRes.ExitCode | Should -Be 1
            $failRes.Output | Should -Match '(?i)(?:se.*LGTM:\s*false|未解消[^\r\n]*\bse\b)'
            $failRes.Output | Should -Not -Match '未解消[^\r\n]*\buser\b'

            $cycle2 = $cycle1 + @'

---

# レビュー記録: sample-change / apply / Group 1
- **フェーズ**: apply
- **レビュアー**: se (se-reviewer)
- **LGTM**: true
'@
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $cycle2 -Encoding utf8
            $passRes = Invoke-Gate $script:Root 'apply'
            $passRes.ExitCode | Should -Be 0
        }

        It '[UT-15][DT-08] 1つのレビュー記録内に [HOLD-01] 付き保留とタグ無し保留が混在する場合は FAIL' {
            Set-ValidProposeFiles $script:ChangeDir
            $revWithUntaggedHold = @'
# レビュー記録: sample-change / apply / Group 1
- **フェーズ**: apply
- **レビュアー**: pg (pg-reviewer)

## 3. 指摘事項

### 指摘1: [HOLD-01] 既存の保留指摘
- **内容**: 軽微なリファクタ候補
- **重要度**: Minor
- **対応方針**: 保留
- **理由**: 別タスクで対応

### 指摘2: タグを付け忘れた保留指摘
- **内容**: ログ出力の整理
- **重要度**: Suggestion
- **対応方針**: 保留
- **理由**: 後続リリースで対応

## 4. 判定
- **LGTM**: true
'@
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $revWithUntaggedHold -Encoding utf8
            $res = Invoke-Gate $script:Root 'apply'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match '保留とした指摘に.*\[HOLD-01\].*タグが付与されていません'
        }

        It '[UT-07] 複数ロール併記（pg / qa）で片方 qa が false のまま pg のみ true に更新された場合は未解消 qa として FAIL' {
            Set-ValidProposeFiles $script:ChangeDir
            $rev = @'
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
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $rev -Encoding utf8
            $res = Invoke-Gate $script:Root 'apply'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match '(?i)(?:qa.*LGTM:\s*false|未解消[^\r\n]*\bqa\b)'
        }

        It '[UT-15][DT-08] #### 指摘見出し（#4つ）の保留タグ付け忘れは ### 4. 判定 のタグを跨いで誤認定せず FAIL し、語尾「保留とする」や見出し無し複数保留も FAIL' {
            Set-ValidProposeFiles $script:ChangeDir
            $revHeading4 = @'
# レビュー記録: sample-change / apply / Group 1
- **フェーズ**: apply
- **レビュアー**: pg (pg-reviewer)

## 3. 指摘事項

#### 指摘1: タグなし保留
- **対応方針**: 保留

### 4. 判定
- **保留指摘（申し送り）**: [HOLD-01]
- **LGTM**: true
'@
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $revHeading4 -Encoding utf8
            $resH4 = Invoke-Gate $script:Root 'apply'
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
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $revSuffix -Encoding utf8
            $resSuffix = Invoke-Gate $script:Root 'apply'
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
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $revNoHeadingTwo -Encoding utf8
            $resTwo = Invoke-Gate $script:Root 'apply'
            $resTwo.ExitCode | Should -Be 1
            $resTwo.Output | Should -Match '保留とした指摘に.*\[HOLD-01\].*タグが付与されていません'
        }
    }

    Context 'Gate 3: archive' {
        BeforeEach {
            $script:BaseXmlTime = [datetime]::UtcNow.AddMinutes(-5)
            Set-ValidArchiveFiles $script:Root $script:ChangeDir $script:BaseXmlTime
        }

        It '[ST-02] 全タスク [x]、handover.md UAT承認済み、apply-verify (se) LGTM: true、有効な新鮮 XML で PASS' {
            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 0
            $res.Output | Should -Match 'PASSED'
        }

        It 'tasks.md に未完了タスク（- [ ]）が残っている場合は FAIL' {
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'tasks.md') -Value "- [x] 1.1 Done`n- [ ] 1.2 Remaining" -Encoding utf8
            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match '未完了タスク'
        }

        It 'handover.md が未作成または未記入プレースホルダがある場合は FAIL' {
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'handover.md') -Value "# Handover: <change-name>" -Encoding utf8
            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match 'handover\.md に未記入のプレースホルダ'
        }

        It 'reviews.md の最新レビュー（apply-verify）が LGTM: false の場合は FAIL' {
            $ngVerify = @'
# レビュー記録: sample-change / apply-verify / final
- **フェーズ**: apply-verify
- **レビュアー**: se (se-reviewer)
- **LGTM**: true

---

# レビュー記録: sample-change / apply-verify / final
- **フェーズ**: apply-verify
- **レビュアー**: se (se-reviewer)
- **LGTM**: false
'@
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $ngVerify -Encoding utf8
            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match 'LGTM: true ではありません'
        }

        It '[UT-15][ST-03] 過去の apply-verify の後に pg レビューが追記されて末尾ブロックが apply-verify でなくなった場合は FAIL' {
            $rev = @'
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
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $rev -Encoding utf8
            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match 'apply-verify'
        }

        It '[UT-15][ST-03] 末尾ブロックのフェーズが apply-verify でもレビュアーが se でない場合は FAIL' {
            $rev = @'
# レビュー記録: sample-change / apply-verify / final
- **フェーズ**: apply-verify
- **レビュアー**: pg (pg-reviewer)
- **LGTM**: true
'@
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $rev -Encoding utf8
            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match '(apply-verify|se)'
        }

        It '[UT-15][ST-04] handover.md に UAT承認: 承認済み がない、または未置換の YYYY-MM-DD プレースホルダのままの場合は FAIL' {
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'handover.md') -Value "# Handover: sample-change`n- **日付**: 2026-12-01`n- **UAT承認**: 未承認" -Encoding utf8
            $resNoApproval = Invoke-Gate $script:Root 'archive'
            $resNoApproval.ExitCode | Should -Be 1
            $resNoApproval.Output | Should -Match 'UAT承認'

            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'handover.md') -Value "# Handover: sample-change`n- **UAT承認**: 承認済み (<YYYY-MM-DD>)" -Encoding utf8
            $resPlaceholder = Invoke-Gate $script:Root 'archive'
            $resPlaceholder.ExitCode | Should -Be 1
            $resPlaceholder.Output | Should -Match '(プレースホルダ|YYYY-MM-DD|UAT承認)'
        }

        It '[UT-15][DT-08] Gate 3 でも同一ブロック内の「対応方針: 保留」に [HOLD-01] タグがない場合は FAIL' {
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
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $rev -Encoding utf8
            $ho = (Get-Content -LiteralPath (Join-Path $script:ChangeDir 'handover.md') -Raw) + "`n- `[HOLD-01]` 転記済み`n"
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'handover.md') -Value $ho -Encoding utf8
            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match '保留とした指摘に.*\[HOLD-01\].*タグが付与されていません'
        }

        It '[UT-08][DT-01] test-results 未存在時および有効 XML 0 件（.txt / .gitkeep / coverage.xml のみ）時は原因と回復手順を出力して FAIL' {
            Remove-Item -LiteralPath (Join-Path $script:Root 'test-results') -Recurse -Force
            $missingRes = Invoke-Gate $script:Root 'archive'
            $missingRes.ExitCode | Should -Be 1
            $missingRes.Output | Should -Match '(test-results|エビデンス)'
            $missingRes.Output | Should -Match '(テスト|実行|pwsh|Invoke-Pester)'

            $resultsDir = Join-Path $script:Root 'test-results'
            New-Item -ItemType Directory -Path $resultsDir -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $resultsDir 'note.txt') -Value 'ok' -Encoding utf8
            Set-Content -LiteralPath (Join-Path $resultsDir '.gitkeep') -Value '' -Encoding utf8
            Set-Content -LiteralPath (Join-Path $resultsDir 'coverage.xml') -Value '<coverage line-rate="0.95"><packages/></coverage>' -Encoding utf8
            $zeroXmlRes = Invoke-Gate $script:Root 'archive'
            $zeroXmlRes.ExitCode | Should -Be 1
            $zeroXmlRes.Output | Should -Match '(XML|テスト結果)'
            $zeroXmlRes.Output | Should -Match '(テスト|実行|pwsh|Invoke-Pester)'
        }

        It '[UT-08] test-results 不在で test/TestResults のみ存在時に -EvidenceDir 省略で自動解決し PASS、明示 -EvidenceDir でも PASS' {
            Remove-Item -LiteralPath (Join-Path $script:Root 'test-results') -Recurse -Force
            $altDir = Join-Path $script:Root 'test/TestResults'
            New-Item -ItemType Directory -Path $altDir -Force | Out-Null
            $altXml = Join-Path $altDir 'results.xml'
            Set-Content -LiteralPath $altXml -Value '<testsuites tests="3" failures="0" errors="0"><testsuite name="s1" tests="3" failures="0" errors="0"/></testsuites>' -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($altXml, $script:BaseXmlTime)

            $autoRes = Invoke-Gate $script:Root 'archive'
            $autoRes.ExitCode | Should -Be 0 -Because $autoRes.Output
            $autoRes.Output | Should -Match 'PASSED'

            $customDir = Join-Path $script:Root 'custom-evidence'
            New-Item -ItemType Directory -Path $customDir -Force | Out-Null
            $customXml = Join-Path $customDir 'pester.xml'
            Set-Content -LiteralPath $customXml -Value '<test-results total="1" failures="0" errors="0"><test-suite name="s" success="True"/></test-results>' -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($customXml, $script:BaseXmlTime)

            $explicitRes = Invoke-Gate $script:Root 'archive' -EvidenceDir 'custom-evidence'
            $explicitRes.ExitCode | Should -Be 0 -Because $explicitRes.Output
        }

        It '[UT-12][DT-01][IT-06] 0バイト XML・途中切断 XML・総テスト数 0 件 XML は具体的な原因付きで FAIL する' {
            $xmlPath = Join-Path $script:Root 'test-results/results.xml'

            [IO.File]::WriteAllBytes($xmlPath, [byte[]]@())
            $emptyRes = Invoke-Gate $script:Root 'archive'
            $emptyRes.ExitCode | Should -Be 1
            $emptyRes.Output | Should -Match '(0\s*バイト|空)'

            Set-Content -LiteralPath $xmlPath -Value '<testsuites tests="1"><testsuite name="s1" tests="1"><testcase name="t1"/>' -Encoding utf8
            $brokenRes = Invoke-Gate $script:Root 'archive'
            $brokenRes.ExitCode | Should -Be 1
            $brokenRes.Output | Should -Match '(破損|構文|解析)'

            Set-Content -LiteralPath $xmlPath -Value '<testsuite name="empty" tests="0" failures="0" errors="0" />' -Encoding utf8
            $zeroSuiteRes = Invoke-Gate $script:Root 'archive'
            $zeroSuiteRes.ExitCode | Should -Be 1
            $zeroSuiteRes.Output | Should -Match '(テスト総数.*0|0\s*件)'

            Set-Content -LiteralPath $xmlPath -Value '<test-run id="1" total="0" passed="0" failed="0" />' -Encoding utf8
            $zeroRunRes = Invoke-Gate $script:Root 'archive'
            $zeroRunRes.ExitCode | Should -Be 1
            $zeroRunRes.Output | Should -Match '(テスト総数.*0|0\s*件)'
        }

        It '[UT-12] testsuites (tests="5" および親 tests 属性なし) 配下に自己閉じ空タグ testsuite (tests="0") と複数行開始タグを含む正常マルチスイート XML は PASS' {
            $xmlPath = Join-Path $script:Root 'test-results/results.xml'
            $multiXml = @'
<testsuites tests="5" failures="0" errors="0">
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
            Set-Content -LiteralPath $xmlPath -Value $multiXml -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($xmlPath, $script:BaseXmlTime)
            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 0 -Because $res.Output
            $res.Output | Should -Match 'PASSED'

            # 親 <testsuites> に tests 属性がないマルチスイートも子スイートの合計で PASS
            $noParentAttrXml = @'
<testsuites>
  <testsuite name="empty" tests="0" />
  <testsuite name="main" tests="2" failures="0" errors="0">
    <testcase name="ok" />
  </testsuite>
</testsuites>
'@
            Set-Content -LiteralPath $xmlPath -Value $noParentAttrXml -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($xmlPath, $script:BaseXmlTime)
            $resNoAttr = Invoke-Gate $script:Root 'archive'
            $resNoAttr.ExitCode | Should -Be 0 -Because $resNoAttr.Output
        }

        It '[UT-13][IT-06] message 要素内に failures="1" errors="2" を含む実際の NUnitXml 構造および実 Pester NUnitXml（Pass 結果）では誤爆せず PASS' {
            $xmlPath = Join-Path $script:Root 'test-results/results.xml'
            $nunitWithMsg = @'
<test-results name="Pester" total="2" errors="0" failures="0" not-run="0" inconclusive="0" ignored="0" skipped="0" invalid="0" date="2026-12-01" time="12:00:00">
  <test-suite type="TestFixture" name="Suite" executed="True" result="Success" success="True" time="0.1" asserts="0">
    <results>
      <test-case name="handles failures=&quot;1&quot; errors=&quot;2&quot;" executed="True" result="Success" success="True" time="0.05" asserts="0">
        <reason><message>Verified log text: failures="1" errors="2" failed="1"</message></reason>
      </test-case>
      <test-case name="second pass" executed="True" result="Success" success="True" time="0.05" asserts="0" />
    </results>
  </test-suite>
</test-results>
'@
            Set-Content -LiteralPath $xmlPath -Value $nunitWithMsg -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($xmlPath, $script:BaseXmlTime)
            $res1 = Invoke-Gate $script:Root 'archive'
            $res1.ExitCode | Should -Be 0 -Because $res1.Output

            # 実 Pester が生成した NUnitXml を投入する [IT-06]
            $tmpTest = Join-Path $script:Root 'tmp-pester-sample.Tests.ps1'
            Set-Content -LiteralPath $tmpTest -Value 'Describe "S" { It "handles failures=1 errors=2" { 1 | Should -Be 1 } }' -Encoding utf8
            $pesterXml = Join-Path $script:Root 'test-results/pester-real.xml'
            $cfg = New-PesterConfiguration
            $cfg.Run.Path = $tmpTest
            $cfg.Run.Exit = $false
            $cfg.Output.Verbosity = 'None'
            $cfg.TestResult.Enabled = $true
            $cfg.TestResult.OutputFormat = 'NUnitXml'
            $cfg.TestResult.OutputPath = $pesterXml
            Invoke-Pester -Configuration $cfg | Out-Null
            Remove-Item -LiteralPath $tmpTest -Force
            [System.IO.File]::SetLastWriteTimeUtc($pesterXml, $script:BaseXmlTime)

            $res2 = Invoke-Gate $script:Root 'archive'
            $res2.ExitCode | Should -Be 0 -Because $res2.Output
        }

        It '[UT-13][DT-03][DT-04][DT-05] 開始タグ属性に failures="1" / errors="2" / failed="1" がある場合は該当 XML ファイル名と具体件数を出力して FAIL' {
            $xmlPath = Join-Path $script:Root 'test-results/results.xml'

            Set-Content -LiteralPath $xmlPath -Value '<testsuites tests="2" failures="1" errors="0"><testsuite name="s1" tests="2" failures="1" errors="0"/></testsuites>' -Encoding utf8
            $resFail = Invoke-Gate $script:Root 'archive'
            $resFail.ExitCode | Should -Be 1
            $resFail.Output | Should -Match 'results\.xml'
            $resFail.Output | Should -Match 'failures\s*=\s*1'

            Set-Content -LiteralPath $xmlPath -Value '<testsuites tests="2" failures="0" errors="2"><testsuite name="s1" tests="2" failures="0" errors="2"/></testsuites>' -Encoding utf8
            $resErr = Invoke-Gate $script:Root 'archive'
            $resErr.ExitCode | Should -Be 1
            $resErr.Output | Should -Match 'results\.xml'
            $resErr.Output | Should -Match 'errors\s*=\s*2'

            Set-Content -LiteralPath $xmlPath -Value "<test-run id='1' total='3' passed='2' failed='1' />" -Encoding utf8
            $resNUnit3 = Invoke-Gate $script:Root 'archive'
            $resNUnit3.ExitCode | Should -Be 1
            $resNUnit3.Output | Should -Match 'results\.xml'
            $resNUnit3.Output | Should -Match 'failed\s*=\s*1'
        }

        It '[UT-13] XML コメント・CDATA・属性値内の不等号・疑似属性 data-failures および UTF-8/UTF-16LE BOM 付き正常 XML で誤 FAIL しない' {
            $xmlPath = Join-Path $script:Root 'test-results/results.xml'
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
            $resUtf8Bom = Invoke-Gate $script:Root 'archive'
            $resUtf8Bom.ExitCode | Should -Be 0 -Because $resUtf8Bom.Output

            $utf16Xml = "<?xml version=`"1.0`" encoding=`"utf-16`"?>`n<testsuites tests=`"2`" failures=`"0`" errors=`"0`"><testsuite name=`"u16`" tests=`"2`" failures=`"0`" errors=`"0`"/></testsuites>"
            [IO.File]::WriteAllText($xmlPath, $utf16Xml, [System.Text.Encoding]::Unicode)
            [System.IO.File]::SetLastWriteTimeUtc($xmlPath, $script:BaseXmlTime)
            $resUtf16 = Invoke-Gate $script:Root 'archive'
            $resUtf16.ExitCode | Should -Be 0 -Because $resUtf16.Output
        }

        It '[UT-09][DT-02] テスト結果 XML より 10 秒後にコードファイル（src/app.ps1）が更新されている場合はコードパス・XML パス・回復コマンドを出力して FAIL' {
            $codeDir = Join-Path $script:Root 'src'
            New-Item -ItemType Directory -Path $codeDir -Force | Out-Null
            $codeFile = Join-Path $codeDir 'app.ps1'
            Set-Content -LiteralPath $codeFile -Value 'Write-Output "updated"' -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(10))

            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match 'app\.ps1'
            $res.Output | Should -Match 'results\.xml'
            $res.Output | Should -Match '(再テスト|再実行|テスト.*実行|Invoke-Pester)'
        }

        It '[UT-10] テスト結果 XML とコードファイルが同一秒（xmlMtime == codeMtime）および 1 秒丸め境界（codeMtime == xmlMtime + 1s PASS / + 2s FAIL）' {
            $codeDir = Join-Path $script:Root 'src'
            New-Item -ItemType Directory -Path $codeDir -Force | Out-Null
            $codeFile = Join-Path $codeDir 'app.ps1'
            Set-Content -LiteralPath $codeFile -Value 'Write-Output "same-sec"' -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime)

            $resSame = Invoke-Gate $script:Root 'archive'
            $resSame.ExitCode | Should -Be 0 -Because $resSame.Output

            [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(1))
            $resPlus1 = Invoke-Gate $script:Root 'archive'
            $resPlus1.ExitCode | Should -Be 0 -Because $resPlus1.Output

            [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(2))
            $resPlus2 = Invoke-Gate $script:Root 'archive'
            $resPlus2.ExitCode | Should -Be 1
            $resPlus2.Output | Should -Match 'app\.ps1'
        }

        It '[UT-09] 複数 XML 混在時（新しい XML と古い XML）は最古の XML を基準に鮮度 FAIL する' {
            $codeDir = Join-Path $script:Root 'src'
            New-Item -ItemType Directory -Path $codeDir -Force | Out-Null
            $codeFile = Join-Path $codeDir 'app.ps1'
            Set-Content -LiteralPath $codeFile -Value 'Write-Output "multi-xml"' -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(10))

            $olderXml = Join-Path $script:Root 'test-results/results.xml'
            $newerXml = Join-Path $script:Root 'test-results/newer.xml'
            Set-Content -LiteralPath $newerXml -Value '<testsuites tests="1" failures="0" errors="0"><testsuite name="n" tests="1" failures="0" errors="0"/></testsuites>' -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($olderXml, $script:BaseXmlTime)
            [System.IO.File]::SetLastWriteTimeUtc($newerXml, $script:BaseXmlTime.AddSeconds(20))

            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match 'results\.xml'
            $res.Output | Should -Match 'app\.ps1'
        }

        It '[UT-10] 実 Git リポジトリでテスト結果 XML 出力後に git commit を行ってもコード mtime が変わらないため鮮度・Git 検査とも PASS' {
            New-GateGitRepo $script:Root 'feature/commit-flow'
            Set-Content -LiteralPath (Join-Path $script:Root '.gitignore') -Value "test-results/`n" -Encoding utf8
            $codeDir = Join-Path $script:Root 'src'
            New-Item -ItemType Directory -Path $codeDir -Force | Out-Null
            $codeFile = Join-Path $codeDir 'app.ps1'
            Set-Content -LiteralPath $codeFile -Value 'Write-Output "committed"' -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(-30))

            $xmlPath = Join-Path $script:Root 'test-results/results.xml'
            [System.IO.File]::SetLastWriteTimeUtc($xmlPath, $script:BaseXmlTime)

            & git -C $script:Root add -A
            & git -C $script:Root commit -q -m "feat: add app"
            $LASTEXITCODE | Should -Be 0

            $res = Invoke-Gate $script:Root 'archive' -WithGitCheck
            $res.ExitCode | Should -Be 0 -Because $res.Output
        }

        It '[UT-11] XML 生成後にドキュメント更新・コード 0 件・非 Git 環境の node_modules / __pycache__ 更新では鮮度検査 PASS' {
            $docsDir = Join-Path $script:Root 'docs'
            New-Item -ItemType Directory -Path $docsDir -Force | Out-Null
            $readme = Join-Path $docsDir 'README.md'
            Set-Content -LiteralPath $readme -Value '# Docs' -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($readme, $script:BaseXmlTime.AddSeconds(120))
            [System.IO.File]::SetLastWriteTimeUtc((Join-Path $script:ChangeDir 'handover.md'), $script:BaseXmlTime.AddSeconds(120))

            $nmDir = Join-Path $script:Root 'node_modules/pkg'
            $pyCache = Join-Path $script:Root '__pycache__'
            New-Item -ItemType Directory -Path $nmDir, $pyCache -Force | Out-Null
            $nmFile = Join-Path $nmDir 'a.js'
            $pycFile = Join-Path $pyCache 'a.pyc'
            Set-Content -LiteralPath $nmFile -Value 'module.exports = {};' -Encoding utf8
            Set-Content -LiteralPath $pycFile -Value 'pyc' -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($nmFile, $script:BaseXmlTime.AddSeconds(120))
            [System.IO.File]::SetLastWriteTimeUtc($pycFile, $script:BaseXmlTime.AddSeconds(120))

            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 0 -Because $res.Output
        }

        It '[UT-09] Git リポジトリでドット始まりパス（.github/workflows/ci.yml）が XML より 5 秒新しい場合も素通りせず鮮度 FAIL' {
            New-GateGitRepo $script:Root 'feature/dot-path'
            Set-Content -LiteralPath (Join-Path $script:Root '.gitignore') -Value "test-results/`n" -Encoding utf8
            $wfDir = Join-Path $script:Root '.github/workflows'
            New-Item -ItemType Directory -Path $wfDir -Force | Out-Null
            $ciFile = Join-Path $wfDir 'ci.yml'
            Set-Content -LiteralPath $ciFile -Value "name: ci`n" -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($ciFile, $script:BaseXmlTime.AddSeconds(5))
            & git -C $script:Root add -A
            & git -C $script:Root commit -q -m "ci: add workflow"
            $LASTEXITCODE | Should -Be 0

            $res = Invoke-Gate $script:Root 'archive' -WithGitCheck
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match 'ci\.yml'
        }

        It '[UT-11][DT-06][DT-07] 実 Git リポジトリで .gitignore 対象の __pycache__/a.pyc が新しくても PASS し、未コミットの src/app.ps1 変更があれば -SkipGitCheck なしで FAIL' {
            New-GateGitRepo $script:Root 'feature/gitignore-and-dirty'
            Set-Content -LiteralPath (Join-Path $script:Root '.gitignore') -Value "test-results/`n__pycache__/`n" -Encoding utf8
            $codeDir = Join-Path $script:Root 'src'
            New-Item -ItemType Directory -Path $codeDir -Force | Out-Null
            $codeFile = Join-Path $codeDir 'app.ps1'
            Set-Content -LiteralPath $codeFile -Value 'Write-Output "v1"' -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(-10))

            & git -C $script:Root add -A
            & git -C $script:Root commit -q -m "chore: initial"
            $LASTEXITCODE | Should -Be 0

            $cacheDir = Join-Path $script:Root '__pycache__'
            New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
            $pycFile = Join-Path $cacheDir 'a.pyc'
            Set-Content -LiteralPath $pycFile -Value 'bytecode' -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($pycFile, $script:BaseXmlTime.AddSeconds(120))

            $cleanRes = Invoke-Gate $script:Root 'archive' -WithGitCheck
            $cleanRes.ExitCode | Should -Be 0 -Because $cleanRes.Output

            # 未コミットのコード変更を注入 (mtime は XML より古くても未コミット変更で FAIL)
            Set-Content -LiteralPath $codeFile -Value 'Write-Output "dirty"' -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(-5))
            $dirtyRes = Invoke-Gate $script:Root 'archive' -WithGitCheck
            $dirtyRes.ExitCode | Should -Be 1
            $dirtyRes.Output | Should -Match 'app\.ps1'
            $dirtyRes.Output | Should -Match 'git commit'
        }

        It '[UT-11] コミット 0 件の git init 直後リポジトリでも exit 128 クラッシュせず検査完走する' {
            New-GateGitRepo $script:Root 'feature/zero-commits'
            Set-Content -LiteralPath (Join-Path $script:Root '.gitignore') -Value "test-results/`n" -Encoding utf8

            # コード0件・ドキュメントのみの未コミット0件状態で検査完走（クラッシュしない）
            $res = Invoke-Gate $script:Root 'archive' -WithGitCheck
            $res.ExitCode | Should -Be 0 -Because $res.Output
        }

        It '[UT-14][DT-09][DT-10] テンプレート例示 [HOLD-xx]・HTMLコメント内 [HOLD-99]・解消済み [HOLD-01] を除外し、有効タグ全転記で PASS' {
            $rev = @'
# レビュー記録: sample-change / apply-verify / final
- **フェーズ**: apply-verify
- **レビュアー**: se (se-reviewer)
<!-- [HOLD-99] コメント内の例示 -->
<!-- 対応方針を「保留」にする場合は [HOLD-01] 等を付与 -->

### 指摘1: [HOLD-01] 既に解消された保留
- **対応方針**: 保留
- **保留指摘（申し送り）**: [HOLD-xx] 形式で記載
- **解消済み保留タグ**: [HOLD-01]

### 指摘2: [HOLD-02] 有効な保留指摘
- **対応方針**: 保留

- **LGTM**: true
'@
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $rev -Encoding utf8

            # [HOLD-02] のみ転記されていれば PASS（[HOLD-01], [HOLD-99], [HOLD-xx] は不要）
            $ho = (Get-Content -LiteralPath (Join-Path $script:ChangeDir 'handover.md') -Raw) + "`n| `[HOLD-02]` | apply-verify / se | 後続対応 | 軽微 | 次期 |`n"
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'handover.md') -Value $ho -Encoding utf8

            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 0 -Because $res.Output

            # 有効タグ 0 件（[HOLD-01] 解消済み、コメント・例示のみ）の場合も PASS
            $revAllResolved = $rev -replace '### 指摘2: \[HOLD-02\] 有効な保留指摘\r?\n- \*\*対応方針\*\*: 保留\r?\n', ''
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $revAllResolved -Encoding utf8
            $resZero = Invoke-Gate $script:Root 'archive'
            $resZero.ExitCode | Should -Be 0 -Because $resZero.Output
        }

        It '[UT-15][DT-11][IT-03] 複数サイクルの reviews.md で有効な [HOLD-03] が handover.md に欠落している場合は欠落タグ名を出力して FAIL' {
            $rev = @'
# レビュー記録: sample-change / apply / Group 1
- **フェーズ**: apply
- **レビュアー**: pg (pg-reviewer)
<!-- [HOLD-99] コメント内 -->
### 指摘1: [HOLD-01] 初回保留
- **対応方針**: 保留
### 指摘2: [HOLD-02] 継続保留
- **対応方針**: 保留
- **LGTM**: true

---

# レビュー記録: sample-change / apply-verify / final
- **フェーズ**: apply-verify
- **レビュアー**: se (se-reviewer)
### 指摘1: [HOLD-03] Verify 時保留
- **対応方針**: 保留
- **解消済み保留タグ**: [HOLD-01]
- **LGTM**: true
'@
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $rev -Encoding utf8
            $ho = (Get-Content -LiteralPath (Join-Path $script:ChangeDir 'handover.md') -Raw) + "`n- `[HOLD-02]` 転記済み`n"
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'handover.md') -Value $ho -Encoding utf8

            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match '\[HOLD-03\]'
            $res.Output | Should -Not -Match '\[HOLD-02\]'
            $res.Output | Should -Not -Match '\[HOLD-01\]'
            $res.Output | Should -Not -Match '\[HOLD-99\]'
        }

        It '[UT-14][UT-15] 複数ロール併記・コードブロック例示・バッククォート付き apply-verify・末尾補足見出しで正常 PASS し、散文言及 [HOLD-77] は転記不要' {
            $rev = @'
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
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $rev -Encoding utf8
            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 0 -Because $res.Output
            $res.Output | Should -Match 'PASSED'
        }

        It '[UT-15][DT-11] handover.md の HTML コメント・コードブロック内のみに [HOLD-02] がある場合は転記済みとみなさず FAIL' {
            $rev = @'
# レビュー記録: sample-change / apply-verify / final
- **フェーズ**: apply-verify
- **レビュアー**: se (se-reviewer)
### 指摘1: [HOLD-02] 申し送り対象
- **対応方針**: 保留
- **LGTM**: true
'@
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $rev -Encoding utf8
            $ho = (Get-Content -LiteralPath (Join-Path $script:ChangeDir 'handover.md') -Raw) + @'

<!-- [HOLD-02] コメント内の残骸 -->

```text
[HOLD-02] コードブロック内の例示
```
'@
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'handover.md') -Value $ho -Encoding utf8
            $res = Invoke-Gate $script:Root 'archive'
            $res.ExitCode | Should -Be 1
            $res.Output | Should -Match '\[HOLD-02\]'
        }

        It '[UT-11] Git Worktree（.git がファイル）でもブランチ・鮮度・未コミット変更を正しく検証する' {
            $baseRepo = Join-Path ([IO.Path]::GetTempPath()) ("osk-wt-base-" + [guid]::NewGuid().ToString('N'))
            $wtRoot = Join-Path ([IO.Path]::GetTempPath()) ("osk-wt-leaf-" + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $baseRepo -Force | Out-Null
            try {
                New-GateGitRepo $baseRepo 'main'
                Set-Content -LiteralPath (Join-Path $baseRepo 'README.md') -Value '# Base' -Encoding utf8
                & git -C $baseRepo add -A
                & git -C $baseRepo commit -q -m "init"
                $LASTEXITCODE | Should -Be 0

                & git -C $baseRepo worktree add -q -b feature/wt-test $wtRoot
                $LASTEXITCODE | Should -Be 0
                Test-Path -LiteralPath (Join-Path $wtRoot '.git') -PathType Leaf | Should -BeTrue

                $wtChangeDir = Join-Path $wtRoot 'openspec/changes/sample-change'
                New-Item -ItemType Directory -Path $wtChangeDir -Force | Out-Null
                Set-ValidArchiveFiles $wtRoot $wtChangeDir $script:BaseXmlTime
                Set-Content -LiteralPath (Join-Path $wtRoot '.gitignore') -Value "test-results/`n" -Encoding utf8
                $wtCodeDir = Join-Path $wtRoot 'src'
                New-Item -ItemType Directory -Path $wtCodeDir -Force | Out-Null
                $wtCode = Join-Path $wtCodeDir 'wt.ps1'
                Set-Content -LiteralPath $wtCode -Value 'Write-Output "wt"' -Encoding utf8
                [System.IO.File]::SetLastWriteTimeUtc($wtCode, $script:BaseXmlTime.AddSeconds(-10))
                & git -C $wtRoot add -A
                & git -C $wtRoot commit -q -m "feat: worktree"
                $LASTEXITCODE | Should -Be 0

                $cleanRes = Invoke-Gate $wtRoot 'archive' -WithGitCheck
                $cleanRes.ExitCode | Should -Be 0 -Because $cleanRes.Output

                Set-Content -LiteralPath $wtCode -Value 'Write-Output "wt-dirty"' -Encoding utf8
                [System.IO.File]::SetLastWriteTimeUtc($wtCode, $script:BaseXmlTime.AddSeconds(-5))
                $dirtyRes = Invoke-Gate $wtRoot 'archive' -WithGitCheck
                $dirtyRes.ExitCode | Should -Be 1
                $dirtyRes.Output | Should -Match 'wt\.ps1'
            }
            finally {
                & git -C $baseRepo worktree remove --force $wtRoot 2>$null | Out-Null
                Remove-Item -LiteralPath $wtRoot -Recurse -Force -ErrorAction SilentlyContinue
                Remove-Item -LiteralPath $baseRepo -Recurse -Force -ErrorAction SilentlyContinue
            }
        }

        It '[UT-08] -EvidenceDir に .. 中間パス（sub/../../outside）が指定された場合はプロジェクトルート外参照として拒否する' {
            $outsideName = "osk-outside-" + [guid]::NewGuid().ToString('N')
            $outsideDir = Join-Path (Split-Path -Parent $script:Root) $outsideName
            New-Item -ItemType Directory -Path $outsideDir, (Join-Path $script:Root 'sub') -Force | Out-Null
            try {
                $outXml = Join-Path $outsideDir 'results.xml'
                Set-Content -LiteralPath $outXml -Value '<testsuites tests="2" failures="0" errors="0"><testsuite name="s" tests="2" failures="0" errors="0"/></testsuites>' -Encoding utf8
                [System.IO.File]::SetLastWriteTimeUtc($outXml, $script:BaseXmlTime)

                $res = Invoke-Gate $script:Root 'archive' -EvidenceDir "sub/../../$outsideName"
                $res.ExitCode | Should -Not -Be 0
                $res.Output | Should -Match '(\.\.|EvidenceDir|エビデンス|範囲外|プロジェクト|不正|許可)'
            }
            finally {
                Remove-Item -LiteralPath $outsideDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }

        It '[E2E-03] 古い XML と [HOLD-02] 未転記で Gate 3 FAIL 後、XML 再出力と handover.md 転記で再実行すると PASS に回復する' {
            $codeDir = Join-Path $script:Root 'src'
            New-Item -ItemType Directory -Path $codeDir -Force | Out-Null
            $codeFile = Join-Path $codeDir 'app.ps1'
            Set-Content -LiteralPath $codeFile -Value 'Write-Output "app"' -Encoding utf8
            [System.IO.File]::SetLastWriteTimeUtc($codeFile, $script:BaseXmlTime.AddSeconds(10))

            $rev = @'
# レビュー記録: sample-change / apply-verify / final
- **フェーズ**: apply-verify
- **レビュアー**: se (se-reviewer)
### 指摘1: [HOLD-02] 申し送り対象
- **対応方針**: 保留
- **LGTM**: true
'@
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'reviews.md') -Value $rev -Encoding utf8

            $failRes = Invoke-Gate $script:Root 'archive'
            $failRes.ExitCode | Should -Be 1
            $failRes.Output | Should -Match 'app\.ps1'
            $failRes.Output | Should -Match '\[HOLD-02\]'

            # 回復: テスト再実行（新 XML 出力）＋ handover.md へ [HOLD-02] 転記
            $xmlPath = Join-Path $script:Root 'test-results/results.xml'
            [System.IO.File]::SetLastWriteTimeUtc($xmlPath, $script:BaseXmlTime.AddSeconds(20))
            $ho = (Get-Content -LiteralPath (Join-Path $script:ChangeDir 'handover.md') -Raw) + "`n- `[HOLD-02]` 転記完了`n"
            Set-Content -LiteralPath (Join-Path $script:ChangeDir 'handover.md') -Value $ho -Encoding utf8

            $recoverRes = Invoke-Gate $script:Root 'archive'
            $recoverRes.ExitCode | Should -Be 0 -Because $recoverRes.Output
            $recoverRes.Output | Should -Match 'PASSED'
        }
    }
}
