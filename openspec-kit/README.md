# openspec-kit

[OpenSpec](https://github.com/Fission-AI/OpenSpec) の標準ワークフロー（`spec-driven`）に、**6ロールのサブエージェント分業（TDD 3権分立）・テスト網羅性基準（C0/C1/C2＋境界値＋結合/E2E）・適用規模レベル（L1/L2/L3）・Apply 完了時 Verify & UAT・機械的フェーズゲート（Gate 0〜3 / DoD）** を上乗せするための汎用キット。

## 構成

| ファイル / パス                     | 役割                                                                                                                                         |
| ----------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------- |
| `config.yaml`                       | `openspec/config.yaml` の雛形。`context` / `rules` / `operations` で CLI からエージェントへルールを注入                                      |
| `AGENTS.openspec.md`                | `AGENTS.md` のマーカー区間に挿入する運用ルール（6ロール分業・C0/C1/C2基準・ゲート・Git/PR）                                                  |
| `AGENTS.project.md`                 | `AGENTS.md` 新規作成時に区間外へ出力するプロジェクト固有ルールの雛形                                                                         |
| `agents/qa-tester.md`               | **Tester Agent**: 軽量 `test_plan.md` 策定および機能グループ対象ケース ID の先行 Red テスト実装（本実装編集禁止）                            |
| `agents/pg-implementer.md`          | **PG Implementer Agent**: Red テストを改ざんせずにプロダクションコード実装（Green）と Refactor を実施                                        |
| `agents/user-reviewer.md`           | **User Reviewer Agent**: Propose 時（§1/§4）の要件・UX導線・ゼロ状態/異常時体験・`mockup.html` 忠実性の批判的レビュー                        |
| `agents/se-reviewer.md`             | **SE Reviewer Agent**: Propose 時（§2/§3/§5）の故障シミュレーション・L3/設計変更時レビュー・**Apply 完了時 Verify**                          |
| `agents/pg-reviewer.md`             | **PG Reviewer Agent**: Apply 時のコード潔癖症視点（暗黙の仮定・例外握りつぶし・30% 削減リファクタ案）の批判的レビュー                        |
| `agents/qa-reviewer.md`             | **QA Reviewer Agent**: Apply 時の破壊テスト実行（Adversarial QA）・トートロジーと甘いアサーションの批判的レビュー                            |
| `templates/test_plan.md`            | 軽量テスト計画書（C0/C1/C2目標とモック境界・シナリオトレーサビリティマトリクス・C2デシジョンテーブル）                                       |
| `templates/review_record.md`        | レビュー記録（`reviews.md` に追記する単位。`[HOLD-xx]` 保留指摘・解消済み保留タグ欄を含む）                                                  |
| `templates/checklist_propose.md`    | Propose レビューチェックリスト（ロール別担当セクション明記）                                                                                 |
| `templates/checklist_apply_impl.md` | Apply 実装レビューチェックリスト（§1: QA Reviewer Adversarial QA / §2〜§3: PG Reviewer）                                                     |
| `templates/checklist_apply_test.md` | Apply テストレビューチェックリスト（QA Reviewer による C0/C1/C2・境界値・モック規律）                                                        |
| `templates/handover.md`             | Archive 時の申し送り事項テンプレート（UAT 承認記録・テスト実績・`[HOLD-01]` 保留転記）                                                       |
| `templates/pr_body.md`              | Spec 駆動の PR 本文テンプレート                                                                                                              |
| `skills/sdd-propose/`               | Gate 0 → 規模レベル判定 → 軽量 `test_plan.md` → ロール別担当限定 User/SE レビュー → Gate 1 検証スキル（`SKILL.md`/`references/`/`scripts/`） |
| `skills/sdd-apply/`                 | 機能グループ単位 Red→Green→Review→Gate 2 → DoD 一括実行 → `se-reviewer` 完了時 Verify（`references/verify-fallback.md` 同梱）→ UAT スキル    |
| `skills/sdd-archive/`               | UAT 承認後・LLM サブエージェント起動ゼロで `handover.md` 作成 → Gate 3 機械検証 → `openspec archive` & PR 自動作成スキル                     |
| `scripts/verify-gate.ps1` / `.sh`   | フェーズゲート（`pre-propose` / `propose` / `apply` / `archive`）を機械的に検査するスクリプト（PowerShell / Bash）                           |
| `install.ps1` / `install.sh`        | 対象プロジェクトへの導入・5エージェントスキル多面展開・旧 `workflows/sdd-*.md` 退避（`.bak`）および廃止ファイル削除スクリプト                |

## 設計背景（Why / トレードオフ）

1. **5 エージェント横断配布と Agent Skills (`SKILL.md`) への統一**:
   - **対象エージェント（5種）**: **Antigravity CLI**（`.agents/skills/`）、**Claude Code**（`.claude/skills/`＋`.claude/agents/`）、**GitHub Copilot CLI**（`.github/skills/`）、**OpenCode CLI**（`.opencode/skills/`）、**Hermes Agent**（`.hermes/skills/`）。
   - **ボツ案と選定理由**: 旧 `.agents/workflows/sdd-*.md` は Antigravity 2.0 以降非推奨となり他エージェント非互換であるため廃止した。また Plugin 形式は `.claude-plugin` / `.opencode/plugins` / Hermes `plugin.yaml` で仕様が 3 分裂しているため不採用とし、5 エージェント共通で動作する **Agent Skills（`SKILL.md`＋`references/`・`scripts/` の Progressive Disclosure 構成）** に統一した。
2. **`AGENTS.openspec.md` のスリム化（24,000 バイト上限対策）**:
   - Antigravity CLI にはルールファイル 1 件あたり **24,000 バイト上限（超過時は末尾が切り捨てられる）** がある。詳細な C0/C1/C2 基準表や CLI リファレンスを各スキルの `references/sdd-reference.md` へ分離し、規約の正本を一元化して `AGENTS.md` を約 15〜16 KB 以下へ圧縮した。
3. **「1 フェーズ = 1 つの問い」によるトークン最適化と Apply 完了時 Verify / UAT**:
   - Propose・Apply 各サイクルでは**担当セクション限定**および **Cycle 2+ の NG ロール×修正差分限定再レビュー** により重複入力・起動を削減する。
   - 全体整合（Completeness / Correctness / Coherence）・SSoT 整合・ロールバック安全性は、UAT 直前の **Apply 完了時 Verify（`se-reviewer` 1 体のみ）** に集約した（5 エージェント横断で公式 `openspec-verify-change` を検出し、不在/読取エラー時は同梱 `verify-fallback.md` を使用）。
   - 従来の Archive 4 ロール総括レビューは廃止し、UAT 承認後の `sdd-archive` は **LLM サブエージェント起動ゼロ** で `handover.md` 作成 → **Gate 3 強化版機械検証**（末尾 `apply-verify` `LGTM: true`・UAT 承認記録・`[HOLD-01]` 転記照合・コード `mtime` 基準の XML 鮮度/合否・未コミット変更ゼロ検査）→ `openspec archive` & PR 作成へ進む。
4. **Antigravity CLI 向け Gemini 4 モデル役割分担とメタデータ契約**:
   - **コスト・速度と推論品質の両立**: 計画検証・設計・批判的レビューの 4 ロール（`user-reviewer` / `se-reviewer` / `pg-reviewer` / `qa-reviewer`）には推論重視の **`pro`（Gemini 4 Neon 級）** を、テスト先行生成（`qa-tester`：`thinking: high`）と実装（`pg-implementer`：`thinking: medium`）には高速な **`flash`（Gemini 4 Hydrogen 級）** を割り当てる。非推奨の **Gemini 3.8 Flash** は使用しない。
   - **書き込み分離（物理分離＋単一ライター）**: 批判的レビュアーのうち `user/se/pg-reviewer` は `write_tools: false`（`EnableWriteTools=false`）で編集不可とし、`qa-reviewer` のみ破壊テスト実行のため `write_tools: true` としたうえで既存コード・`reviews.md` 編集を禁止する（親エージェントのみが書く単一ライター原則）。
   - **YAML frontmatter の解釈仕様**: `agents/*.md` の `model_tier`・`thinking`・`write_tools` は CLI が自動解釈するネイティブ構文ではなく、**親エージェントやオーケストレータが参照して `define_subagent` / `invoke_subagent` 引数・プロンプト指示へ反映する運用規約メタデータ** である。

## レビュープロトコル設計思想（成果物 × 4アプローチ選定）

本キットのレビュー機構（チェックリスト・エージェント指示）は、AI による同語反復（トートロジー）や追認を排除するため、4 つの批判的レビューアプローチを使い分けています。

- **A. Adversarial QA（破壊テスト実行型）**: 言葉の追認を排し、実装コードを例外終了・失敗させるテストコードを書いて実行ログで客観判定。
- **B. 悪魔の代弁者（死角・故障・負債告発型）**: 故障シミュレーション、本番ですり抜ける死角、技術的負債・ロールバック不能リスクを告発。
- **C. ブラインド仕様比較（先出し突合型）**: 仕様書を読む前に上位背景から異常系をゼロベースで先出し推論し、仕様書の考慮漏れをあぶり出す。
- **D. 特化ペルソナ（視点特化型）**: せっかち初心者（Zero-State/Error-State 検証）、コード潔癖症（30% 削減リファクタ案）。

| 成果物 / 検証対象               | 採用アプローチ                | レビューの狙い                                                    |
| :------------------------------ | :---------------------------- | :---------------------------------------------------------------- |
| **仕様書 (`specs/`)**           | **C. ブラインド比較（＋D）**  | 背景から異常系 5 点を先出し推論し、仕様漏れ・Why 欠落をあぶり出す |
| **設計書 (`design.md`)**        | **B. 悪魔の代弁者**           | 外部依存 5 秒ハング・切断時の故障シミュレーションと連鎖崩壊を追及 |
| **テスト計画 (`test_plan.md`)** | **B. 悪魔の代弁者**           | 全テスト Pass しても本番ですり抜ける死角トップ 2 を告発           |
| **UI モック (`mockup.html`)**   | **D. 特化ペルソナ（初心者）** | データ 0 件の初期状態（Zero-State）とエラー回復導線の不備を追及   |
| **実装コード (グループ単位)**   | **A. Adversarial QA ＋ D**    | 例外を起こす破壊テストを実行して客観判定＋30% コード削減案を提示  |
| **テストコード (グループ単位)** | **B. 悪魔の代弁者**           | 実装式コピペのトートロジーアサーションや甘い検証を告発            |
| **Apply 完了時 Verify (全体)**  | **OpenSpec Verify ＋ B**      | Completeness / Correctness / Coherence ＋ SSoT 整合・ロールバック |

## ワークフロー概要（TDD 3権分立・Verify・UAT・Gate 3 機械検証）

```mermaid
flowchart TD
    E[Explore] --> G0{"Gate 0: verify-gate.ps1<br/>(pre-propose)"}
    G0 -->|"feature/ or fix/ ブランチ確認"| P["Propose (L1 / L2 / L3)<br/>proposal / specs / design / 軽量test_plan / tasks"]
    P --> PR["Propose Review (担当限定)<br/>user-reviewer (§1/§4) + se-reviewer (§2/§3/§5)"]
    PR --> G1{"Gate 1: verify-gate.ps1<br/>(propose)"}
    G1 -->|"LGTM & ユーザー合意 & commit"| RED["Apply グループ Red<br/>(qa-tester: 対象ケースID直接実装)"]
    RED -->|"失敗確認 (Red)"| GRN["Apply グループ Green & Refactor<br/>(pg-implementer)"]
    GRN -->|"グループテスト & 整形"| AR["グループレビュー (差分限定)<br/>pg-reviewer / qa-reviewer"]
    AR --> G2{"Gate 2: verify-gate.ps1<br/>(apply)"}
    G2 -->|"次グループへ (セッション区切り)"| RED
    G2 -->|"全グループ完了"| DOD["2-5 DoD 一括実行<br/>(全テスト・C0/C1/C2 → test-results/)"]
    DOD --> VER["2-6 Apply 完了時 Verify<br/>(se-reviewer 1体: 公式または verify-fallback.md)"]
    VER --> UAT["3. UAT<br/>(受け入れ基準・DoD・Verify・動作確認手順を提示)"]
    UAT -->|"差し戻し"| RED
    UAT -->|"UAT 承認"| ARC["Archive (LLM起動ゼロ)<br/>handover.md 作成 (UAT承認・[HOLD-01]転記)"]
    ARC --> G3{"Gate 3: verify-gate.ps1<br/>(archive / 鮮度・合否・整合)"}
    G3 -->|"openspec archive → push → gh pr create → Merge commit"| M[Merged]
```

## 導入手順

1. 対象プロジェクトで `openspec init` を実行する。
2. キットを導入する（まず `-WhatIf` / `--dry-run` で確認推奨。展開先エージェントは `-AgentTargets` / `--agent-targets` で制御し、既定は `auto`）:
   ```powershell
   # PowerShell (Windows / Cross-Platform)
   # 既定 (-AgentTargets auto): .agents/skills は必須配置し、.claude / .github / .opencode / .hermes は既存ディレクトリを自動検出して展開
   pwsh ./openspec-kit/install.ps1 -TargetPath <project-root> -BaseBranch develop -EvidenceDir test/TestResults/ -WhatIf
   pwsh ./openspec-kit/install.ps1 -TargetPath <project-root> -BaseBranch develop -EvidenceDir test/TestResults/

   # 全 5 エージェント向け展開 / 個別指定 / キット変更後の本リポジトリ再同期
   pwsh ./openspec-kit/install.ps1 -TargetPath <project-root> -BaseBranch develop -EvidenceDir test/TestResults/ -AgentTargets all
   pwsh ./openspec-kit/install.ps1 -TargetPath . -BaseBranch main -EvidenceDir test-results/ -AgentTargets all -Force -SkipConfig
   ```
   ```bash
   # Bash (Linux / macOS / Git Bash / WSL)
   ./openspec-kit/install.sh --target-path <project-root> --base-branch develop --evidence-dir test/TestResults/ --agent-targets auto --dry-run
   ./openspec-kit/install.sh --target-path <project-root> --base-branch develop --evidence-dir test/TestResults/ --agent-targets all
   ```
   - **指定可能な `-AgentTargets` / `--agent-targets` 値**: `auto`（既定）、`all`、または `antigravity`, `claude`, `copilot`, `opencode`, `hermes` のカンマ区切り。
   - **再同期時の注意**: `-SkipConfig` を付けて再同期した場合、`openspec/config.yaml` は自動更新されないため `openspec-kit/config.yaml` との差分を手動で反映する。
3. プロジェクト固有の TODO を記入する:
   - `openspec/config.yaml` の `context` → 技術スタック、テストフレームワーク等
   - `AGENTS.md` の管理区間外 → プロジェクト概要、「自動フォーマット」表、実装ガイドライン

| 配置先                                                     | 既存ファイルがある場合の挙動                                                                                                                       |
| ---------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------- |
| `openspec/templates/*`                                     | スキップ（`-Force` で上書き）                                                                                                                      |
| `openspec/agents/*` (`.claude/agents`)                     | スキップ（`-Force` で上書き。`claude` ターゲット指定・検出時、または `.claude/` 既存時は `.claude/agents/*` も展開）                               |
| `openspec/scripts/verify-gate.ps1` / `.sh`                 | スキップ（`-Force` で上書き）                                                                                                                      |
| `.agents/skills/sdd-*`（および `.claude/skills/sdd-*` 等） | スキップ（`-Force` で上書き）※ `openspec update` でも消えない `sdd-*` 名前空間。旧 `.agents/workflows/sdd-*.md` が残存する場合は `.bak` へ自動退避 |
| `openspec/config.yaml`                                     | `config.kit.yaml` を横に出力（`-OverwriteConfig` でバックアップ後に上書き、`-SkipConfig` でスキップ）                                              |
| `AGENTS.md`                                                | マーカー区間（`openspec-kit:begin/end`）を置換。区間がなければ末尾に追記                                                                           |
| `.gitignore`                                               | `EvidenceDir` が未登録なら追記                                                                                                                     |
| `CLAUDE.md` / `GEMINI.md`                                  | 未作成なら `@AGENTS.md` のみのファイルを作成                                                                                                       |

## トラブルシューティング・復旧・ロールバック

- **`run_propose_review.py` が終了コード `2` または `ValueError` で停止する**:
  - 本スクリプトは Antigravity CLI の `run_workflow` ツール専用（リポジトリルート基準で `.agents/skills/sdd-propose/scripts/run_propose_review.py`、`args={"change_name": "<name>"}` または Cycle 2+ 用に `"roles": ["se-reviewer"]` 指定で起動）。通常の `python` / `python3` で直接起動した場合は終了コード `2` で安全停止するため、`sdd-propose/SKILL.md` または `references/antigravity-orchestration.md` §3（`invoke_subagent`）に従う。`parallel` が部分失敗した場合は同書 §6 の手順で未完了ロールのみ個別再実行する。
- **`AGENTS.md` が 24,000 バイト以上（`[warn]`）と警告された / マーカー破損エラーが出た**:
  - キット管理区間（`<!-- openspec-kit:begin -->`〜`<!-- openspec-kit:end -->`）の内側を削ると次回再同期時に上書きされるため、**管理区間外**のプロジェクト固有説明を別ドキュメントへ分割すること（また独自本文中にマーカープレフィックス文字列自体を書かないこと）。マーカー破損エラー時は `<!-- openspec-kit:begin ... -->` と `<!-- openspec-kit:end -->` のペアを整えて再実行する。
- **スキル更新スキップ警告や導入途中での失敗（ファイルロック・読み取り専用等）**:
  - 既存スキルのスキップ警告が出た場合や途中失敗を解消した後は、対象ファイルのロックや読み取り専用を解除したうえで `-Force`（Bash: `--force`）を付けて再実行する。
- **旧 `.agents/workflows/sdd-*.md` 退避後の `.bak` 整理・旧構成へのロールバック**:
  - 旧 `.agents/workflows/sdd-*.md` の退避物（`.bak*`、衝突時は連番付き）は内容を確認・移植した後に削除してよいが、同ディレクトリの `opsx-*.md` は `openspec init/update` 生成物のため削除しないこと。
  - **ロールバック手順**: 本リポジトリ側は PR マージコミットの `git revert -m 1` で復帰できる。外部導入先で旧版キットへ巻き戻す場合は、旧版インストーラだけでは今回展開された `skills/sdd-*`（最大 5 エージェント配下）を削除できないため、各 `.*/skills/sdd-*` を手動削除し、必要に応じて旧 `.agents/workflows/sdd-*.md` の退避ファイル（`.bak*`）を元のファイル名へリネーム復元する。
- **`.openspec.yaml` で `openspec` CLI が `level:` キー警告を出す場合**:
  - `x-level: L2` を使用し、`proposal.md` 先頭にも規模レベル（`L1` / `L2` / `L3`）を明記すると、`verify-gate` はフォールバックにより規模レベルを正しく判定できる。
