# 申し送り事項 (Handover): optimize-sdd-token-efficiency

- **変更名**: `optimize-sdd-token-efficiency`
- **日付**: 2026-12-03
- **UAT承認**: 承認済み (2026-12-03)
- **ブランチ**: `feature/optimize-sdd-token-efficiency`
- **関連 Issue / PR**: Issue #4

---

## 1. 変更サマリ

- **What & Why**: `openspec-kit` の SDD ワークフローにおいて、品質・TDD ガードレール（C0/C1/C2 基準、破壊テスト、3 権分立）を維持したまま、トークン消費過多（レビュー過多・三重規約重複・成果物肥大化）を約 50% 削減する設計へ再編しました。
- 主な変更点:
  1. **フェーズ責務再定義**: `sdd-apply` 完了時に **2-5 DoD 一括実行**・**2-6 Apply 完了時 Verify（`se-reviewer` 1 体、公式 `openspec-verify-change` 優先＋フォールバック `verify-fallback.md`）**・**3. UAT** を新設し、UAT 後の `sdd-archive` では LLM サブエージェント起動 0 回（4 ロール総括レビュー・`run_archive_review.py`・`checklist_archive.md` 廃止）へ移行しました。
  2. **機械的ゲート強化**: `verify-gate.ps1` / `verify-gate.sh` の Gate 1/2/3 にロール別最新 `LGTM: true`・保留タグ `[HOLD-01]` 検査を追加し、Gate 3 に Apply Verify / UAT 承認 / テスト XML 構文・合否・コード `mtime` 鮮度・未コミット変更ゼロ・`handover.md` 保留タグ転記の機械検証を実装しました。
  3. **プロンプト・再レビュー・テンプレートスリム化**: `run_propose_review.py` のロール限定・`roles` フィルタ対応、Cycle 2+ 再レビューの NG ロール×差分限定化、`test_plan.md` / `review_record.md` / `handover.md` / `AGENTS.openspec.md` / `config.yaml` / `sdd-reference.md` の重複削減を実施し、あわせて `PSScriptAnalyzer` 指摘解消（BOM 付与・`install.sh` 二重 BOM バグ修正含む）および自リポジトリ専用のカバレッジ例外規定（[AGENTS.md](AGENTS.md)・[openspec/config.yaml](openspec/config.yaml)）を整備しました。

---

## 2. 品質・テストエビデンス

- **単体/結合/E2E テスト**: `Invoke-Pester`（`./tests` 全 4 ファイル） → **219 件 Pass（失敗 0 / スキップ 0、326.3s）**
- **静的解析・構文・フォーマット**:
  - `Invoke-ScriptAnalyzer -Path .\openspec-kit -Recurse` / `.\openspec\scripts\verify-gate.ps1` → **0 件**
  - `bash -n`（`openspec-kit/install.sh`, `openspec-kit/scripts/verify-gate.sh`, `openspec/scripts/verify-gate.sh`）→ **exit 0**（LF 改行・BOM なし確認済み）
  - `npx prettier --check` → **Pass**
- **参考 PowerShell カバレッジ / 代替検証**:
  - PowerShell 側（Pester JaCoCo 参考値）: Instruction **92.34%**（1,037/1,123 Commands in 2 Files / `install.ps1`・`verify-gate.ps1`）
  - `openspec-kit` 自体の改修に対する例外規定（[AGENTS.md](AGENTS.md)・[openspec/config.yaml](openspec/config.yaml)）に基づき、C1 分岐数値および Bash/Python 数値計測は非適用とし、Pester 全 219 件（C2 デシジョンテーブル `DT-01`〜`DT-11`・境界値・PS1/SH パリティ・破壊テスト）で網羅性を担保
- **エビデンス出力先**: `test-results/pester-results.xml`, `test-results/coverage.xml`（Git 管理外）

---

## 3. 保留指摘・技術的負債

なし（全タスク・全観点 LGTM。Apply Verify Cycle 2 で一時保留となっていた `[HOLD-01]`・`[HOLD-02]` は Cycle 3 にて解消済み）

---

## 4. 将来の改善・リファクタ候補

- テストスイート全体の実行時間短縮（`tests/openspec-kit.sh.Tests.ps1` の Git Bash サブプロセス並列化等）
- `tests/*.Tests.ps1` 内のテストヘルパー関数に対する `PSScriptAnalyzer` スタイル警告（`PSUseSingularNouns` 等）の整理

---

## 5. 運用上の注意事項

- 配布先プロジェクトへ再同期する場合は `install.ps1 -Force -SkipConfig`（または `install.sh --force --skip-config`）を実行すると、旧 `run_archive_review.py` / `checklist_archive.md` がクリーンアップされます（`--force` なし時は警告のみ）。
- ロールバック時は本変更のコミットを `git revert` した上で `pwsh ./openspec-kit/install.ps1 -TargetPath . -BaseBranch main -EvidenceDir test-results/ -AgentTargets all -Force -SkipConfig` を実行してください。
