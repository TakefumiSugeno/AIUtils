# Spec Delta: antigravity-model-orchestration

## MODIFIED Requirements

### Requirement: フェーズ別の Antigravity オーケストレーション手順とスクリプトの提供

`sdd-propose`, `sdd-apply`, `sdd-archive` の各スキルは、Antigravity CLI 実行時に参照する専用ガイド（`references/antigravity-orchestration.md`）および `sdd-propose` 用の `run_workflow` スクリプト（`scripts/run_propose_review.py`）を備え、権限分離・モデル指定・ロール別担当セクション割り当て・Cycle 2以降のロールフィルタ・機能グループ単位セッション区切り・Apply完了時 `se-reviewer` Verify起動・単一ライター原則を規定し、`sdd-archive` ではLLMサブエージェント起動および `run_archive_review.py` を廃止しなければならない（SHALL）。

#### Scenario: define_subagent による物理的書き込み分離と単一ライター転記

- **WHEN** Antigravity CLI で SDD スキルを開始する
- **THEN** 手順書は `openspec/agents/<role>.md` の `write_tools` に従って `define_subagent` の `EnableWriteTools` を設定し、呼び出し時に `model_tier` に対応する `Model`（`pro` / `flash`）を明示指定し、`reviews.md` および `tasks.md` への書き込みは親エージェント（司令塔）のみが行う単一ライター原則を指示しなければならない。

#### Scenario: Propose・Archive 並列実行スクリプトと誤実行ガード

- **WHEN** `sdd-propose` の `scripts/run_propose_review.py` を `run_workflow` 経由（初回全ロール、または `roles` 引数によるCycle 2+のNGロール指定）または直接 `python3` CLI で実行する
- **THEN** `run_workflow` 実行時は指定された対象ロール（既定は `user-reviewer` と `se-reviewer`、`roles` 指定時はそのサブセット）に対して `checklist_propose.md` の実見出しと一致する各ロール担当セクションのみを検証するよう指示したプロンプトで `agent(..., model="pro")` を起動し、直接 `python3` で実行された場合は `NameError` でクラッシュせず代替手順を標準エラーへ出力して終了コード 2 で安全停止しなければならない。

#### Scenario: Apply の機能グループ単位オーケストレーション・完了時 Verify・Archive サブエージェント廃止

- **WHEN** `sdd-apply` および `sdd-archive` のオーケストレーション手順とスクリプト構成を検査する
- **THEN** `sdd-apply` は機能グループ単位（グループ見出しがない場合は単一グループ）でのレビューと親セッション区切り、サブエージェントへの対象ケースID・該当セクション限定入力と要約返却、Cycle 2以降の `LGTM: false` ロール×差分限定再レビュー、および全グループ完了時の `se-reviewer`（`Model: "pro"`）1体による Verify 起動を規定し、`sdd-archive` には `scripts/run_archive_review.py` が存在せず LLM サブエージェントを起動しない手順となっていなければならない。

#### Scenario: 並列失敗時のフォールバックおよび L3 swarm 連携

- **WHEN** `run_workflow` 並列実行中に一部サブエージェントが失敗・タイムアウトする、または L3 規模で複数ファイルの並列実装を行う
- **THEN** 手順書は失敗した未完了ロールのみ `invoke_subagent`（`Model: "pro"`）で単体再実行する回復導線と、L3 並列実装時に Neon 司令塔が複数の Hydrogen ワーカーを `workspace: "share"`（1 ワーカー 1 担当ファイル群で競合回避）で起動する `swarm` 運用パターンを提示しなければならない。
