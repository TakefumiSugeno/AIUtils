# Spec Delta: multi-agent-skills-distribution

## MODIFIED Requirements

### Requirement: 5エージェント共通の Agent Skills パッケージ構造

システムは、SDD 各フェーズ（`sdd-propose`, `sdd-apply`, `sdd-archive`）の手順を、5 エージェントすべてが解釈可能な Agent Skills 標準形式（YAML frontmatter に `name` と `description` を持つ `SKILL.md`、および自己完結した `references/`・必要な `scripts/` サブディレクトリ）として `openspec-kit/skills/` 配下に保持し、`sdd-apply/references/verify-fallback.md` を同梱しなければならない（SHALL）。

#### Scenario: スキル定義の必須構造と自己完結性

- **WHEN** `openspec-kit/skills/<skill-name>/SKILL.md` および配下のディレクトリを検証する
- **THEN** 各スキルのディレクトリ名と YAML frontmatter の `name` が一致し、発動条件を含む `description` が定義され、必要な `references/`（フェーズ別 `sdd-reference.md`, `antigravity-orchestration.md`, および `sdd-apply/references/verify-fallback.md`）ならびに `sdd-propose/scripts/run_propose_review.py` が親ディレクトリ外参照なしで自己完結して配置され、廃止された `sdd-archive/scripts/run_archive_review.py` は存在してはならない。

#### Scenario: openspec 生成スキルとの非衝突

- **WHEN** `openspec-kit/skills/` を導入先プロジェクトへ配置する
- **THEN** スキル名は `sdd-propose`, `sdd-apply`, `sdd-archive` の `sdd-*` 名前空間を使用し、`openspec init` / `openspec update` が生成・上書きする `openspec-*` スキルや `.gemini/commands/opsx/*` と名前衝突してはならない。

### Requirement: インストーラによるマルチエージェント向けスキル多面展開

`install.ps1` および `install.sh` は、既定値 `auto`（`.agents/skills/` を必須配置した上で導入先に存在する `.claude/`, `.github/`, `.opencode/`, `.hermes/` を自動検出）または明示パラメータ（`-AgentTargets` / `--agent-targets`: `all` または `antigravity,claude,copilot,opencode,hermes` のカンマ区切り）に従って対象エージェントの `skills/` 配下へスキル一式を展開し、公式 `openspec-verify-change` 不在時の案内表示と廃止済みファイル（`sdd-archive/scripts/run_archive_review.py`・空 `scripts/` ディレクトリ・`openspec/templates/checklist_archive.md`）のクリーンアップまたは残存警告を行わなければならない（SHALL）。

#### Scenario: 自動検出による多面展開（Happy Path）

- **WHEN** `.claude/` と `.github/` のみが存在するプロジェクトに対して `-AgentTargets auto`（既定）で `install.ps1` または `install.sh` を実行する
- **THEN** `.agents/skills/sdd-*`, `.claude/skills/sdd-*`, `.github/skills/sdd-*`（および `.claude/agents/*.md`）に展開され、存在しない `.opencode/skills/` や `.hermes/skills/` は作成されてはならない。

#### Scenario: 他エージェント未検出時の Zero-State 案内

- **WHEN** `.claude/`, `.github/`, `.opencode/`, `.hermes/` のいずれも存在しない新規プロジェクトへ `-AgentTargets auto` で導入する
- **THEN** `.agents/skills/sdd-*` のみへ正常配置し、後から他エージェントを追加する際の再実行オプション（`-AgentTargets` / `--agent-targets`）を案内しなければならない。

#### Scenario: 明示指定（all / カンマ区切り）と異常入力の拒否

- **WHEN** `-AgentTargets all` または `-AgentTargets " Claude , copilot "`（`antigravity` を含まない指定）を指定して実行する
- **THEN** `all` では 5 エージェントすべての `skills/` を作成して展開し、`claude,copilot` 指定時は `.claude/skills/` と `.github/skills/` のみを作成して展開する（`.agents/skills/` は作成しない）。空文字・空白のみ・未知ターゲット名・重複カンマ等の不正入力、または展開先パスがディレクトリではなく通常ファイルとして存在する場合は、ファイル書き込み前に非ゼロ終了コードで停止しなければならない。

#### Scenario: 既存スキルの保護・半端更新警告・-WhatIf 抑止

- **WHEN** 既に配置済みのスキルに対して `-Force`（`--force`）なしで再実行する、または `-WhatIf`（`--dry-run`）付きで実行する
- **THEN** `-Force` なしでは既存ファイルを上書きスキップし、廃止ファイル（`run_archive_review.py` / `checklist_archive.md`）が残存している場合はその旨も含めて「`-Force`（`--force`）での再実行を推奨する」警告を出力し、`-WhatIf` / `--dry-run` 時にはファイル作成・削除・退避を一切行わずに予定内容のみ出力しなければならない。

#### Scenario: 公式 Verify スキル不在時の非破壊案内と廃止ファイルのクリーンアップ

- **WHEN** 導入先に公式 `openspec-verify-change` スキルが存在しない、または以前のバージョンで配置された `sdd-archive/scripts/run_archive_review.py` や `openspec/templates/checklist_archive.md`（もしくは `-SkipConfig` 時の旧 `config.yaml` 内の `checklist_archive.md` 参照）が残存しているプロジェクトに対して `-Force`（`--force`）でインストーラを実行する
- **THEN** インストーラはユーザーのグローバル OpenSpec プロファイルを書き換えることなく `openspec-verify-change` 有効化コマンドと同梱 `verify-fallback.md` で代替動作する旨を案内出力し、対象ターゲットに残存していた `sdd-archive/scripts/run_archive_review.py`（および空になった `sdd-archive/scripts/` ディレクトリ）と `openspec/templates/checklist_archive.md` を削除（ロックや権限不足で削除に失敗した場合は対象パスと復旧手順を出力して非ゼロ終了、旧 `config.yaml` に `checklist_archive.md` 参照が残る場合は注意喚起を出力）しなければならない。
