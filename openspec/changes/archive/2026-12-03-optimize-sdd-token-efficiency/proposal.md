# Proposal: optimize-sdd-token-efficiency

- **適用規模レベル**: `L2`（通常変更: ワークフロー責務再定義・ゲートスクリプト機能追加・テンプレート/スキル最適化）
- **変更種別**: `feat`（機能改善・トークン効率化 — Issue #4）

## Why

現行の `openspec-kit` の SDD ワークフローは、1 回の変更（前回実績 `optimize-agy-models-and-skills`）で `pro` レビュアーを計 24 回起動（Propose 4 回 / Apply 12 回 / Archive 8 回）し、さらに全ロールへの全チェックリスト項目強制、LGTM 済みロールを含む全体再レビュー、DoD（全テスト・カバレッジ）の 3 重実行、同一規約の三重記述（`AGENTS.openspec.md` / `config.yaml` / `sdd-reference.md`）、および `test_plan.md`・`reviews.md`・`handover.md` の肥大化によりトークンを過剰に消費している。完了基準（DoD: 全テスト Pass・C0/C1/C2 カバレッジ・skip 0・静的解析/フォーマット 0）および TDD 3 権分立・破壊テスト（Adversarial QA）の品質ガードレールを一切削らずに、「1 フェーズ = 1 つの問い」への責務整理と機械的ゲート検証（Gate 3）へのオフロードによってワークフロー全体のトークン消費を約 50% 削減する。

## What Changes

- **フェーズ責務の再定義（Apply 完了時 Verify & UAT 明文化・Archive 総括レビュー廃止）**:
  - `sdd-apply` のレビュー単位を「機能グループ単位」に統一し、グループごとの親セッション区切りとサブエージェントへのスコープ限定入力（対象ケース ID・該当セクションのみ）・要約返却を規定する。
  - 全機能グループ完了後に **2-5. DoD 一括実行**（全テスト・カバレッジ出力）と **2-6. Apply 完了時 Verify**（`se-reviewer` 1 体が公式 `openspec-verify-change` または同梱フォールバック `verify-fallback.md` を用いて Completeness / Correctness / Coherence・メイン仕様 SSoT 整合・ロールバック安全性を検証し `reviews.md` に記録）を新設する。
  - Verify 通過後にユーザーが動作確認・受け入れ判断を行う **3. UAT**（提示項目・承認証跡・仕様変更時を含む差し戻しルート）を明文化して `sdd-archive` の開始条件とし、UAT 通過後の Archive フェーズではコード・仕様が変化しないため **4 ロール Archive 総括レビューおよび `sdd-archive/scripts/run_archive_review.py`・`checklist_archive.md` を廃止（LLM レビュー 0 回）** する。
- **Gate 1/2/3（`verify-gate.ps1` / `verify-gate.sh`）の機械的検証強化**:
  - Gate 1/2/3 共通の `Assert-ReviewsValid` に、ロール別最新 `LGTM: true` 検証（未解消 `LGTM: false` ロールの残存阻止）と、「対応方針: 保留」記載時の保留タグ `[HOLD-01]`（2 桁以上の数字連番）付与必須チェックを追加する。
  - Archive の LLM レビュー廃止を補完するため、Gate 3（`-Gate archive` / `--gate archive`）に ① Apply 完了時 Verify 記録および UAT 承認記録の存在確認、② エビデンスディレクトリ（`test-results` / `test/TestResults` 自動解決または `-EvidenceDir` 指定）内のテスト結果 XML の存在・構文整合（0 バイト/破損/テスト 0 件の拒否）・開始タグ属性での失敗 0（`failures`/`errors`/`failed` == 0）・監視対象コード/テストファイルの最大更新時刻（`mtime`）以降に更新されている鮮度検査および未コミットコード変更 0 件確認、③ `reviews.md` 内の有効な保留指摘タグ `[HOLD-01]` 等（解消済み宣言分を除く）が `handover.md` に漏れなく転記されているかの機械照合と失敗時の回復コマンド案内を追加する。
- **プロンプト・再レビュー・成果物テンプレート・三重規約のスリム化**:
  - Propose / Apply のレビュアー指示（`run_propose_review.py` 等）をチェックリストのロール別担当セクションのみに限定し、Cycle 2 以降の再レビューは **NG（`LGTM: false`）を出したロールのみ（他ロール担当成果物へ仕様変更が波及した場合を除く）× 修正差分・前回指摘箇所のみ** に限定する（`run_propose_review.py` は `roles` 引数による単一ロール起動に対応）。
  - `test_plan.md` を方針・カバレッジ目標・モック境界・Scenario↔テスト ID（および機能グループ）対応表・C2 対象特定のみに軽量化し（個別ケースの入力/期待値の二重記述を廃止）、`reviews.md`（指摘・破壊テスト要約・判定のみ）および `handover.md`（`design.md` に無い残課題・保留指摘 `[HOLD-01]` 等・UAT 承認・運用注意のみ）を圧縮する。
  - `AGENTS.openspec.md`・`config.yaml`（`context` / `operations`）・各スキル `sdd-reference.md` の三重重複を解消し、必須ガードレールを維持したまま単一ソース＋参照へスリム化する。

## Non-goals

- C0 / C1 / C2 カバレッジ目標値、Scenario 網羅率 100%、skip 放置ゼロ、フォーマット・静的解析エラーゼロ等の完了基準（DoD）自体の緩和は行わない。
- Apply グループレビューにおける Adversarial QA（破壊テスト作成・実行）の省略条件拡大（AP6）およびレビュアーモデルの `flash` への引き下げ（AP7）は行わない。
- ユーザーのグローバル OpenSpec 設定（`openspec config profile`）をインストーラが自動で書き換えることはしない（公式 `openspec-verify-change` 不在時は案内表示と `verify-fallback.md` で対応する）。

## Acceptance Criteria

1. **Given** `sdd-propose` の `run_propose_review.py`（`roles` オプション対応）または手動サブエージェント指示を実行する **When** `user-reviewer` と `se-reviewer` のプロンプトを生成する **Then** 各ロールには `checklist_propose.md` の当該ロール担当セクションのみが割り当てられ、Cycle 2 以降は `LGTM: false` ロール（および仕様波及があったロール）のみ・修正差分のみを対象とする規約が明記されていること。
2. **Given** `sdd-apply` で全機能グループの Gate 2 が完了した状態 **When** Apply 完了ステップを実行する **Then** DoD（全テスト・カバレッジ）一括実行後に `se-reviewer`（`pro`）1 体による Verify（5 エージェント横断での公式 `openspec-verify-change` 検出優先、不在・エラー時は `references/verify-fallback.md` 使用、重要度読み替え表による阻止判定と最大 3 サイクル再 Verify ループ付き）が実行・記録され、その通過後に UAT（提示4項目・承認証跡・差し戻しルート付き）を経て `sdd-archive` へ進むフローが全ドキュメントで一貫していること。
3. **Given** `sdd-archive` フェーズを実行する **When** スキル定義とディレクトリ構成を検査する **Then** 4 ロール総括レビュー手順および `sdd-archive/scripts/run_archive_review.py`・`checklist_archive.md` が廃止・クリーンアップ（`-Force` なし時警告・削除失敗時復旧案内付き）され、Archive 中の LLM サブエージェント起動が 0 回になっていること。
4. **Given** `openspec/changes/<name>/` に `tasks.md`（全 `[x]`）・`reviews.md`・`handover.md` およびエビデンスディレクトリが存在する状態 **When** `verify-gate.ps1 -Gate archive`（および `verify-gate.sh --gate archive`）を実行する **Then** ① Verify 記録または UAT 承認記録が欠落している場合、② テスト結果 XML が 0 件/0 バイト/構文破損/テスト 0 件/失敗・エラー 1 件以上、またはコード・テストファイルの最大 `mtime` より古い、あるいは未コミットのコード変更がある場合、③ `reviews.md` 内の有効な `[HOLD-01]` 等の保留タグが `handover.md` に 1 件でも欠落している（または保留指摘にタグが付与されていない）場合は原因と回復コマンドを出力して FAIL し、すべて満たす場合は PASS すること。
5. **Given** `openspec-kit/` のテンプレート・設定・スキル群 **When** `test_plan.md`・`review_record.md`・`handover.md`・`config.yaml`・`AGENTS.openspec.md`・`sdd-reference.md` を検査する **Then** `test_plan.md` から個別ケース入力/期待値表の二重記述が除去され、必須規約キーワードを維持したまま重複がスリム化され、本リポジトリ再同期後の Pester 全テストが 100% Pass すること。

## Capabilities

### New Capabilities

<!-- なし（既存の3 Capability の拡張・変更でカバー） -->

### Modified Capabilities

- `review-framework`: ロール担当セクション限定レビュー、NG ロール×差分限定の Cycle 2+ 再レビュー（波及時例外付き）、Apply 完了時 `se-reviewer` Verify（ハイブリッド）＋ UAT 明文化、Archive 4 ロール総括レビュー廃止、Gate 1〜3 におけるロール別最新 LGTM・エビデンス鮮度（コード `mtime` 基準）/XML 構文・属性合否・`[HOLD-01]` 転記機械照合・回復案内、およびテンプレート/規約のトークン効率化要件を追加・変更する。
- `antigravity-model-orchestration`: `run_propose_review.py` のロール別担当セクション指定および `roles` フィルタ対応、Archive 並列レビュースクリプト（`run_archive_review.py`）の廃止、Apply での機能グループ単位セッション区切り・スコープ限定入力・要約返却・完了時 `se-reviewer` Verify 起動へオーケストレーション要件を変更する。
- `multi-agent-skills-distribution`: `sdd-apply/references/verify-fallback.md` の同梱、`sdd-archive/scripts/run_archive_review.py` および `checklist_archive.md` 廃止に伴うインストーラクリーンアップ（`-Force` なし時警告・削除失敗時復旧案内・空ディレクトリ整理・旧 `config.yaml` 注意喚起）、および公式 `openspec-verify-change` 不在時の案内表示要件を追加・変更する。

## Impact

- `openspec-kit/config.yaml`, `openspec-kit/AGENTS.openspec.md`, `openspec-kit/README.md`
- `openspec-kit/agents/{user-reviewer,se-reviewer,pg-reviewer,qa-reviewer,qa-tester,pg-implementer}.md`
- `openspec-kit/skills/sdd-{propose,apply,archive}/SKILL.md` および `references/*.md`, `scripts/run_propose_review.py`（`sdd-archive/scripts/run_archive_review.py` は廃止）
- `openspec-kit/templates/{test_plan,review_record,handover,checklist_propose,checklist_apply_impl,checklist_apply_test}.md`（`checklist_archive.md` は廃止）
- `openspec-kit/scripts/verify-gate.ps1`, `openspec-kit/scripts/verify-gate.sh`
- `openspec-kit/install.ps1`, `openspec-kit/install.sh`
- `tests/openspec-kit.*.Tests.ps1` および本リポジトリ自身の再同期成果物（`AGENTS.md`, `openspec/`, `.agents/`, `.claude/`, `.github/`, `.opencode/`, `.hermes/`）
