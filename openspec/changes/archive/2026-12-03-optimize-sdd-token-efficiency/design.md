# Design: optimize-sdd-token-efficiency

## Context

`openspec-kit` は 5 エージェント（Antigravity CLI / Claude Code / GitHub Copilot CLI / OpenCode CLI / Hermes Agent）向けに仕様駆動開発（SDD）× テスト駆動開発（TDD）のスキル・ロール定義・テンプレート・ゲート検証スクリプトを配布する拡張キットである。動機と背景の詳細は `proposal.md`（Why / What Changes）を参照。

現行キットのトークン消費ボトルネックは以下の 3 式に集約される。

```text
Total Tokens ~= (1) 親が毎ターン保持・再送するコンテキスト長 x ターン数
              + (2) サブエージェント 1 回あたりの入力長 x サブエージェント起動回数
              + (3) レビュー記録・計画成果物の出力トークン長（単価高）
```

本設計では、完了基準（DoD）と TDD 3 権分立・Adversarial QA のガードレールを一切緩和せず、(1)・(2)・(3) のすべてを構造的に削減するアーキテクチャを定義する。

## Goals / Non-Goals

**Goals:**

- フェーズごとの責務を「1 フェーズ = 1 つの問い」に分離し、Apply 完了時 Verify（`se-reviewer` 1 体）と UAT を経て、Archive での LLM サブエージェント起動を **0 回** にする。
- Gate 1/2/3（`verify-gate.ps1` / `verify-gate.sh`）にロール別最新 LGTM 判定・Verify/UAT 実施確認・テストエビデンス鮮度（ワーキングツリーのコード `mtime` 基準＋未コミット変更ゼロ）/XML 構文・開始タグ属性合否検査・保留指摘タグ `[HOLD-01]` 転記照合・失敗時の回復コマンド案内を実装し、LLM レビューから機械検証へオフロードする。
- ロール別担当セクション限定、NG ロール×差分限定の Cycle 2+ 再レビュー（波及時例外付き）、機能グループ単位セッション区切り、`test_plan.md` / `review_record.md` / `handover.md` の軽量化、および三重規約の単一ソース化を実装する。

**Non-Goals:**

- DoD 基準値（C0 80%+/差分 90%+、C1 80%+/差分 85%+、C2 100%、Scenario 100%、skip 0）の変更。
- Adversarial QA（破壊テスト）の省略条件拡大（AP6）およびレビュアーモデルの `flash` への引き下げ（AP7）。

## Decisions

### Decision 1: フェーズ責務の再定義（Apply 完了時 Verify & UAT 新設・Archive 総括レビュー廃止）

```mermaid
flowchart TD
    P1["1-1. Propose: 計画作成 (proposal / specs / design / 軽量test_plan / tasks)"]
    P2["1-2. Proposeレビュー: user-reviewer (pro) + se-reviewer (pro) ※担当範囲のみ"]
    P_FIX["指摘箇所のみ修正 & NGロールだけ再レビュー"]
    G1["1-3. Gate 1: verify-gate.ps1 -Gate propose"]
    P_OK["ユーザー合意 (Propose完了)"]

    P1 --> P2
    P2 -->|NG| P_FIX
    P_FIX --> P2
    P2 -->|LGTM| G1
    G1 --> P_OK

    A1["2-1. Apply Red: 先行テスト作成 - qa-tester (flash)"]
    A2["2-2. Apply Green: 実装 & Refactor - pg-implementer (flash)"]
    A3["2-3. グループレビュー: pg-reviewer (pro) + qa-reviewer (pro)"]
    A_FIX["修正 & NGロールだけ差分再レビュー"]
    G2["2-4. Gate 2: verify-gate.ps1 -Gate apply & コミット"]
    A_NEXT{"全グループ完了?"}

    P_OK --> A1
    A1 --> A2
    A2 --> A3
    A3 -->|NG| A_FIX
    A_FIX --> A3
    A3 -->|LGTM| G2
    G2 --> A_NEXT
    A_NEXT -->|次グループへ| A1

    V1["2-5. DoD実行: 全テスト・カバレッジ一括実行 (test-results出力)"]
    V2["2-6. Apply完了時 Verify: se-reviewer (pro) 1体が全体確認 (仕様/設計と実装のずれ・SSoT整合・ロールバック)"]
    V_FIX["ずれ修正 (コードまたはdesign/specs更新)"]

    A_NEXT -->|完了| V1
    V1 --> V2
    V2 -->|ずれあり| V_FIX
    V_FIX --> V1

    UAT["3. UAT: ユーザーが動作確認・受け入れ判断"]
    V2 -->|Verify OK| UAT
    UAT -->|差し戻し: 追加修正が必要| A1

    AR1["4-1. Archive: handover.md 作成 (残課題・保留指摘・UAT承認記録)"]
    G3["4-2. Gate 3: verify-gate.ps1 -Gate archive (tasks完了・Verify/UAT記録・エビデンス鮮度と合否・保留転記を機械検査)"]
    AR3["4-3. openspec archive (仕様同期) & git push & PR自動作成"]

    UAT -->|受け入れOK| AR1
    AR1 --> G3
    G3 --> AR3
```

- **選択理由**: OpenSpec 本来の設計思想では、実装と計画の整合検証（Verify）および人間の受け入れ確認は Archive の前に行われ、Archive は差分仕様のメイン仕様（SSoT）への同期と移動を行う締めフェーズである。UAT 通過後にコード・仕様は変化しないため、全体整合・SSoT 整合・ロールバック安全性の確認を UAT 直前の **2-6. Apply 完了時 Verify（`se-reviewer` 1 体）** に集約すれば、Archive での 4 ロール総括レビュー（8 回分の `pro` 起動）と `sdd-archive/scripts/run_archive_review.py`・`openspec/templates/checklist_archive.md` を安全に廃止できる。
- **検討した代替案（ボツ案）**:
  - _代替案 A: Apply 完了時 Verify を `qa-tester`（`flash`）で行い、Archive に `se-reviewer`（`pro`）を残す案_ — `qa-tester` は自らテストを作成した当事者であるため 3 権分立（第三者検証）にならず、また UAT 後に `se-reviewer` が問題を検出すると UAT やり直しになるため却下。
  - _代替案 B: Apply 完了時に条件付きトリガーで PG/QA 横断レビューを別途走らせる案_ — 各機能グループのコード・テスト品質は Gate 2 で PG/QA が検証済みであり、グループ横断の設計整合は `se-reviewer` の Verify でカバーできるため、複雑なトリガー分岐を持たない `se-reviewer` 1 体集約を採用。

### Decision 2: Apply 完了時 Verify のハイブリッド方式と UAT 接続・記録契約

1. **公式 `openspec-verify-change` の 5 エージェント横断検出とフォールバック**:
   - `sdd-apply` のステップ 2-6 にて、導入先プロジェクトのスキルディレクトリを `.agents/skills/openspec-verify-change/SKILL.md` → `.claude/skills/...` → `.github/skills/...` → `.opencode/skills/...` → `.hermes/skills/...` の順に横断検索する。
   - 見つかった場合は公式スキルの検証観点（Completeness / Correctness / Coherence、および REMOVED/RENAMED 要件のメイン仕様照合）に「メイン仕様 SSoT 全体の無矛盾性とロールバック安全性」を加えて `se-reviewer`（`pro`）サブエージェントを実行する。
   - いずれにも存在しない場合（OpenSpec 既定の `core` プロファイル環境）、または公式スキルファイルの読み取りエラー等が発生した場合は、同梱の `openspec-kit/skills/sdd-apply/references/verify-fallback.md`（OpenSpec 1.15.0 `openspec-verify-change` 準拠の 3 観点 ＋ SSoT 整合・ロールバック安全性確認）を使用する。
2. **`reviews.md` への Verify 記録契約と再 Verify ループ**:
   - `se-reviewer` は `openspec/templates/review_record.md` 形式で結果を返却し、親エージェントが `reviews.md` に追記する。この際、ヘッダに `- **フェーズ**: apply-verify`、`- **レビュアー**: se (se-reviewer)`、および実際に使用したプロトコル（`- **使用プロトコル**: <検出した openspec-verify-change/SKILL.md のパス または references/verify-fallback.md>`）を必ず明記する（可観測性と Gate 3 機械検査のため）。
   - 重要度読み替え表（阻止条件）は以下の通りとし、`LGTM: false` となった場合は「実装（または `design.md`/`specs/`）修正 → 2-5 DoD 再実行 → 2-6 再 Verify」を**最大 3 サイクル**まで繰り返し、3 サイクルで解消しない場合はユーザーへエスカレーションする:

| Verify の検出結果                                                             | キットでの扱い（UAT へ進めるか）                                                                                            |
| :---------------------------------------------------------------------------- | :-------------------------------------------------------------------------------------------------------------------------- |
| `CRITICAL`（未完了タスク・未実装要件・削除要件の残存・リネーム要件の欠落）    | **阻止 (`LGTM: false`)** — 実装を修正し 2-5 DoD 実行から再実施                                                              |
| `WARNING: Scenario not covered`（`specs/` の Scenario に対応するテスト不在）  | **阻止 (`LGTM: false`)** — DoD（Scenario 網羅 100%）違反のためテスト追加必須                                                |
| `WARNING: 仕様・設計からの乖離 / SSoT 矛盾 / ロールバック不能`                | **阻止 (`LGTM: false`)** — 実装修正または `design.md`/`specs/` を更新して解消                                               |
| `SUGGESTION`（軽微なパターン改善・将来リファクタ候補）                        | **進行可 (`LGTM: true`)** — 保留する場合は `[HOLD-01]` 形式の連番タグを付与して記録                                         |
| `Not verified`（`skip_specs: true` 等による `Not applicable` 以外の証跡不足） | **阻止 (`LGTM: false`)** — 証跡を補完して再 Verify（外部環境制約で検証不能な場合のみ理由を明記し UAT でユーザー判断を仰ぐ） |

3. **UAT（ユーザー受け入れ判断）の提示項目・承認証跡・差し戻しルート**:
   - 2-6 Verify（`LGTM: true`）および Gate 2 コミット完了後、親エージェントは以下の 4 項目をユーザーへ提示して UAT を依頼する:
     1. `proposal.md` の Acceptance Criteria（受け入れ基準）の達成状況一覧
     2. 2-5 DoD テスト・カバレッジ実行結果サマリとエビデンス出力先パス
     3. 2-6 Apply 完了時 Verify の結果サマリ（保留指摘 `[HOLD-01]` 等や `Not verified` 理由がある場合はその内容）
     4. ユーザーがローカルで動作確認するための実行コマンド・確認手順
   - **差し戻しルート**: UAT でユーザーから修正指示があった場合、実装バグであれば `2. Apply` の修正タスクへ戻し、仕様・設計の変更を伴う場合は先に `specs/` / `design.md` を更新してから Apply 修正 → 2-5 DoD 再実行 → 2-6 再 Verify を行って再度 UAT へ提示する。
   - **承認証跡**: UAT 承認後、`sdd-archive` 開始時に作成する `handover.md` のメタデータ欄に `- **UAT承認**: 承認済み (<YYYY-MM-DD>)` を記録し、Gate 3 で機械検査する。
4. **インストーラのクリーンアップと非破壊案内**:
   - `install.ps1` / `install.sh` は解決されたターゲットエージェント（`$resolvedTargets`）に公式 `openspec-verify-change/SKILL.md` が存在しない場合、グローバル設定を変更せず `openspec config profile` による有効化コマンドと同梱 `verify-fallback.md` で動作する旨の情報メッセージのみを表示する。
   - 旧バージョンから残存する `skills/sdd-archive/scripts/run_archive_review.py`（および削除後に空となった `skills/sdd-archive/scripts/` ディレクトリ）と `openspec/templates/checklist_archive.md` について:
     - `-Force`（`--force`）指定時は削除（`-WhatIf` / `--dry-run` 時は予定表示のみ）し、ファイルロックや権限不足で削除に失敗した場合は対象パスと手動削除の復旧コマンドを出力して非ゼロ終了コードで停止する。
     - `-Force` なし実行時に旧ファイルが残存していた場合は削除せず、「廃止済みの旧ファイルが残存しているため `-Force`（`--force`）での再実行を推奨する」警告を出力する。
     - `-SkipConfig` 等で保持された既存の `openspec/config.yaml` 内に `checklist_archive.md` への参照が残っている場合は、設定更新を促す注意喚起を出力する。
   - なお、`openspec-kit/skills/sdd-archive/references/antigravity-orchestration.md` は 3 スキル共通のファイル構造一貫性のため存続させ、内容を「Archive フェーズでは LLM サブエージェントを起動せず、`se-reviewer` Verify は Apply 完了時に実施済みであるため Gate 3 とアーカイブ・PR 作成のみを親エージェントが実行する」旨の軽量ガイドに更新する。

### Decision 3: Gate 1/2/3（`verify-gate.ps1` / `verify-gate.sh`）の機械検証アルゴリズム

1. **共通 `Assert-ReviewsValid` の強化（ロール別最新 LGTM 検査 ＋ 指摘セクション単位の保留タグ付け忘れ検知）**:
   - **ロール別最新 LGTM 検査**: `reviews.md` 内の各レビュー記録ブロック（`- **レビュアー**: <role>` と `- **LGTM**: true|false` の組）を走査し、登場した各ロール（`user`, `se`, `pg`, `qa`）それぞれの最新 `LGTM` 値がすべて `true` であることを検査する（ロール記載がない単一ブロックの場合はファイル末尾の `LGTM` が `true` であることを検査）。これにより、Cycle 1 で `se` が `LGTM: false`・`user` が `LGTM: true` のまま未解消で通過するバグを防ぐ。
   - **指摘セクション単位の保留タグ付け忘れ検知**: `reviews.md`（HTML コメント `<!-- ... -->` 除外後）を各指摘見出し（`### 指摘...` または `#### 指摘...` から次の指摘見出し・次章 `## `・`---` まで）単位で分割して走査し、`- **対応方針**: 保留` が含まれる指摘セクション内に `\[HOLD-[0-9]{2,}\]` タグが存在しない場合は「保留とした指摘に `[HOLD-01]` 形式のタグが付与されていません（`reviews.md` の該当指摘に `[HOLD-01]` 等を追記してください）」として `Fail` にする（同一レビューブロック内に複数の保留指摘があり片方だけタグを付け忘れたケースも確実に検出する）。
2. **Gate 3（`archive`）での Apply Verify & UAT 承認証跡の無条件機械検査**:
   - **裏口なしの一貫検証**: 本番ゲートに後方互換の裏口は設けず（既存テスト `tests/openspec-kit.verify-gate.Tests.ps1` / `sh.Tests.ps1` の Gate 3 フィクスチャを Task 3.1 で新仕様に更新する）、Gate 3 では無条件で以下の 2 点を機械検査する:
     1. **`reviews.md` 末尾ブロックの `apply-verify` 検証**: `reviews.md` 内の**最新（末尾）のレビュー記録ブロック**が、`- **フェーズ**: apply-verify`、`- **レビュアー**: se`（`se-reviewer`）、かつ `- **LGTM**: true` であることを検証する。これにより、Apply 完了時 Verify を丸ごとスキップしたケースだけでなく、UAT 差し戻し後に Apply グループ修正（`pg`/`qa` レビュー追記）だけを行って **2-6 再 Verify を実施し忘れたケース** も確実に `Fail` で阻止する。
     2. **`handover.md` の UAT 承認記録検証**: `handover.md` に `<change-name>` / `<YYYY-MM-DD>` 等の未記入プレースホルダがないことに加え、`(?m)^-\s*\*\*UAT承認\*\*:\s*承認済み\b` が記載されていることを検証し、未記載時は UAT 実施と `handover.md` への記録手順を案内して `Fail` とする。
3. **Gate 3（`archive`）でのテストエビデンス鮮度・XML 構文/属性合否・未コミット変更ゼロ検査（自爆ゼロ設計）**:
   - **エビデンスディレクトリの解決**: パラメータ `-EvidenceDir`（PowerShell 版）および `--evidence-dir`（Bash 版）を追加する。明示指定時は `<TargetPath>/<EvidenceDir>` を使用し、未指定（または未置換プレースホルダ `'{{EVIDENCE_DIR}}'`）時は `<TargetPath>/test-results` → `<TargetPath>/test/TestResults` の順で存在するディレクトリを自動解決する（どちらも存在しなければ既定 `test-results` としてエラー報告する）。これで `install.ps1` の既定値 `test/TestResults/` とも完全に整合する。
   - **有効なテスト結果 XML の存在・構文破損（自己閉じタグ対応）・テスト総数 0 件検査**:
     - エビデンスディレクトリ配下（再帰）の `*.xml` を走査する。ファイルサイズが 0 バイトの XML は即座に `Fail` とする。
     - 複数行に跨る開始タグにも対応できるよう改行を空白に正規化した上で、テスト結果要素（`<(testsuites?|test-run|test-results)\b[^>]*>`）を抽出する（当該要素を持たない `coverage*.xml` 等はテスト結果 XML 対象外としてスキップする）。
     - **構文破損検査（自己閉じタグ `/>` 許容）**: PowerShell 版では `[xml]` キャスト（`[System.Xml.XmlDocument]::LoadXml`）による整形式 XML 検証を行い、Bash 版では抽出した各テスト結果要素について「開始タグが自己閉じ `/>` で終わっているか、またはファイル内に対応する終了タグ `</(testsuites?|test-run|test-results)>` が存在し XML が途中で切れていないこと」を検証する。これにより `<testsuite name="empty" tests="0" />` のような正当な自己閉じタグを破損と誤判定しない。
     - **実行テスト総数 0 件検査（マルチスイート混在対応）**: 有効なテスト結果 XML が **1 件以上** 存在することを必須とし（0 件なら `Fail`）、各テスト結果 XML ファイルについて、ファイル内の全テスト結果開始タグから抽出した `tests="<N>"` / `total="<N>"` 属性値（整数）の**最大値（または合計値）が 0**（または属性自体が 1 つもない）の場合のみ「実行テスト 0 件」として `Fail` にする。これにより、`<testsuites tests="12">` 配下に空スイート `<testsuite name="empty" tests="0" />` が混在する Jest / Vitest / pytest の正常 XML で誤 FAIL しない。
   - **開始タグ属性限定の合否検査（`<message>` / `<system-out>` 誤爆防止）**:
     - 各テスト結果 XML について、ファイル全体ではなく改行正規化後の `<(testsuites?|test-run|test-results)\b[^>]*>` の**開始タグ文字列内のみ**から属性 `\b(failures|errors|failed)\s*=\s*["']([1-9][0-9]*)["']` を検査する。これにより、`<message>` や `<stack-trace>` 内に `failures="1"` というテスト文字列が含まれていても絶対に誤爆しない。マッチした場合は該当 XML ファイル名と失敗/エラー件数、再テスト実行コマンドを出力して `Fail` にする。
   - **`.gitignore` 対応のワーキングツリーコード `mtime` 基準による鮮度検査（レビュー〜コミット時差・テスト副産物での自爆防止）**:
     - **監視対象コード・テストファイルの列挙（`.gitignore` 連動）**:
       - `<TargetPath>` が Git 管理下（`.git` 存在）にある場合、`git -C <TargetPath> ls-files -z --cached --others --exclude-standard` を実行して **`.gitignore` で無視されているテスト副産物・ビルドキャッシュ（`__pycache__/*.pyc`, `.pytest_cache/`, `.venv/`, `dist/`, `coverage/`, `node_modules/` 等）を自動的に除外** したファイル一覧を取得する。
       - 非 Git 環境（一時ディレクトリ等）の場合のみ、フォールバック除外パターン（`openspec/`, `*.md`, `.git/`, `<EvidenceDir>/`, `node_modules/`, `bin/`, `obj/`, `__pycache__/`, `.pytest_cache/`, `.venv/`, `dist/`, `coverage/`, `TestResults/`）を除外して通常ファイルを列挙する。
       - 上記一覧から `openspec/` 配下、`*.md`、および `<EvidenceDir>/` 配下を除いた実在する通常ファイル群を「監視対象コード・テストファイル」とする。
     - **最大 `mtime` の算出と比較**:
       - 監視対象コード・テストファイルが 0 件の場合（ドキュメントのみのリポジトリ等）は `$maxCodeMtime = 0`（鮮度検査 PASS）とする。1 件以上ある場合はその最大最終更新時刻（UTC UNIX 秒 `$maxCodeMtime`）を取得する。
       - 検出されたすべてのテスト結果 XML の最終更新時刻の最小値（`$oldestXmlMtime`）について、**`$oldestXmlMtime + 1 -ge $maxCodeMtime`** であることを検査する（古い失敗/古い実行 XML の混在も防止）。
       - `git commit` はコードファイルの `mtime` を変えず、また `.gitignore` 済みの `__pycache__` 等も除外されるため、通常フローやテスト実行副産物で誤 FAIL（自爆）することは一切ない。逆に UAT 差し戻し等でコード・テストを 1 文字でも編集すれば即座に `$maxCodeMtime > $oldestXmlMtime` となって確実に `Fail` で捕捉できる。失敗時は最古の XML パス・更新時刻と最新のコードファイルパス・更新時刻、および回復コマンド（テスト再実行・古い XML の削除）を出力する。
     - さらに、`-SkipGitCheck` が指定されておらず `<TargetPath>` が Git 管理下（`.git` 存在）にある場合は、`git -C <TargetPath> status --porcelain -- . ":(exclude)openspec" ":(exclude)*.md"` を実行し、監視対象コード・テストファイルに未コミット/未追跡の変更が残っていればファイル一覧と `git commit` 案内を出して `Fail` にする（`git log` を使わないためコミット 0 件リポジトリでも exit 128 クラッシュが起きない）。
4. **Gate 3（`archive`）での保留指摘タグ `[HOLD-01]` 転記照合**:
   - `reviews.md` から HTML コメント（`<!-- ... -->`）を除外した上で、指摘見出しや保留欄から正規表現 **`\[HOLD-[0-9]{2,}\]`**（2 桁以上の数字連番のみ。例: `[HOLD-01]`, `[HOLD-02]`）に一致するタグを抽出する（テンプレート説明文の `[HOLD-xx]` には一切マッチしない）。
   - 後続サイクルで `- **解消済み保留タグ**: [HOLD-01]` のように解消宣言されたタグは抽出リストから除外する。
   - 残った有効な `[HOLD-01]` 等のタグが 1 件以上ある場合、`handover.md` 内にすべてのタグが含まれているかを検査し、1 件でも欠落していれば欠落タグ一覧と `handover.md` への転記案内を出力して `Fail` にする（0 件なら `Pass`）。

### Decision 4: ロール担当セクション限定・NG ロール差分再レビュー・成果物と規約のスリム化

1. **`run_propose_review.py` の担当セクション限定と `roles` 引数拡張**:
   - `openspec-kit/skills/sdd-propose/scripts/run_propose_review.py` に `ROLE_SECTIONS` 辞書を定義し、`openspec-kit/templates/checklist_propose.md` の実見出しと完全一致する担当セクション（`user-reviewer`: `## 1. 仕様書（specs/**/spec.md）のブラインド比較レビュー` および `## 4. UIモック（mockup.html）の初心者ペルソナ検証（UI変更時のみ）`、`se-reviewer`: `## 2. 設計書（design.md）の故障シミュレーション`、`## 3. テスト計画書（test_plan.md）の死角告発`、および `## 5. タスクリスト（tasks.md）の手戻りリスク検証`）のみをプロンプトで指示する。
   - `args` にオプションの `"roles"`（リストまたはカンマ区切り文字列、例: `{"change_name": "foo", "roles": ["se-reviewer"]}`）を追加する。未指定時は `("user-reviewer", "se-reviewer")` の両方を起動し、Cycle 2+ で片方のロールのみ再レビューが必要な場合は `"roles"` で対象ロールのみを指定可能とする（不正なロール名は `ValueError` で拒否）。
   - Cycle 2+ 再レビュー規約として、「直前サイクルで `LGTM: false` だったロール、または NG 指摘の修正によって担当成果物（`specs/` 等）へ仕様変更が波及したロールのみを起動し、修正差分と未解消指摘のみを検証させる」ことを全スキルに明記する。
2. **Apply オーケストレーションのコンテキスト圧縮**:
   - `sdd-apply/SKILL.md` のサイクル単位を「各機能グループ（`tasks.md` の `## 1. ...` 見出し単位。グループ見出しがない L1 等の `tasks.md` はファイル全体を単一グループとして扱う）」に統一する。
   - `tasks.md` の各グループまたは `test_plan.md` のトレーサビリティマトリクスに対象ケース ID（`UT-xx` / `IT-xx` / `E2E-xx`）を明記し、サブエージェント起動時は当該グループの対象ケース ID と関連セクションのみを渡し、返却も「変更ファイル・合否・ケース ID・指摘要約」に限定する。
3. **テンプレート軽量化と三重規約の単一ソース化**:
   - `openspec-kit/templates/test_plan.md`: 個別単体テストや結合テストの入力値・期待値の事前表記述を廃止し、① カバレッジ目標とモック境界、② シナリオ・トレーサビリティマトリクス（`Scenario` ↔ 対応機能グループ ↔ ケース ID `UT-xx`/`IT-xx`/`E2E-xx` と検証観点の 1 行要約）、③ C2 複合条件デシジョンテーブル対象ロジックの特定の 3 セクション構成（4,500B 未満）へ圧縮する。
   - `openspec-kit/templates/review_record.md` & `handover.md`: `review_record.md` は担当設問のみを記述し、保留指摘には `[HOLD-01]`（2 桁以上の数字連番）タグを必須とし、解消済み保留タグ欄（`- **解消済み保留タグ**: なし / [HOLD-01]`）を設ける。`handover.md` は変更サマリ・UAT 承認記録・テスト/カバレッジ実績・保留指摘（`[HOLD-01]` 転記）・残課題/運用注意のみに圧縮する。
   - **規約の単一ソース化と必須キーワード保持**: `openspec-kit/AGENTS.openspec.md` を全体規約の正本とし、`openspec-kit/config.yaml`（`templates.checklist.archive` キーを廃止し `verify_fallback` 参照へ更新、`context` / `rules` / `operations` の重複長文を圧縮して 10,000B 未満へ削減）および各スキル `references/sdd-reference.md`（各フェーズ固有基準と CLI コマンドのみに圧縮）から重複を排除する。その際、既存テストおよびガードレールが要求する必須キーワード（6 ロール名、C0/C1/C2 数値、単一ライター原則、`verify-gate.ps1` / `verify-gate.sh`、`git checkout {{BASE_BRANCH}}` 等）は確実に保持する。

## Risks / Trade-offs

- **[Risk] テスト実行（2-5）後に Verify（2-6）や `git commit` を行う通常フローでエビデンス鮮度チェックが誤 FAIL する懸念** → **Mitigation**: Decision 3 の通り、鮮度比較基準を「Git コミット時刻」ではなく「監視対象コード・テストファイルのワーキングツリー上の最大 `mtime`」とし、さらに 1 秒の丸め許容マージン（`$oldestXmlMtime + 1 -ge $maxCodeMtime`）を設けることで、レビューやコミットによる時間経過での自爆を完全に排除した。
- **[Risk] Apply の途中グループで `openspec-kit/` を更新した際、本リポジトリの `.agents/` 等と未同期だと既存テスト `[E2E-01]` が失敗する懸念** → **Mitigation**: `tasks.md` の各グループ内で `openspec-kit/` のスキル・テンプレート・インストーラを更新した際は、Prettier 整形後に本リポジトリへの再同期（`install.ps1 -TargetPath . ...`）を併せて実行するタスク構成とし、全グループの Gate 2 で `[E2E-01]` を含む全テストが 100% Pass するようにした。

## Migration Plan

1. Group 1〜3 で `openspec-kit/` 配下のテンプレート・規約・スクリプト・スキル・インストーラ・ゲートスクリプトを順次実装し、Prettier 整形と本リポジトリ再同期を行って全 Pester スイートを Green に保つ。
2. Group 4 で最終再同期・DoD 一括実行（全テスト・カバレッジ XML 出力）・`se-reviewer` による Apply 完了時 Verify を実施し、UAT を経て Archive・PR 作成へ進む。
3. ロールバック時はマージコミットを `git revert` し、`pwsh ./openspec-kit/install.ps1 -TargetPath . -BaseBranch main -EvidenceDir test-results/ -AgentTargets all -Force -SkipConfig` を再実行するだけで即座に旧構成へ復元できる。
