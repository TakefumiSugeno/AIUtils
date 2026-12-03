# Spec Delta: review-framework

## MODIFIED Requirements

### Requirement: 成果物別挑戦的レビュープロトコル

システムは、レビュー対象成果物の種別（仕様書、設計書、UIモック、実装コード、テストコード、引き継ぎ書）ごとに、トートロジーを排除した挑戦的設問およびレビュープロトコルを提供し、各レビュアーには当該ロールの担当セクションのみを割り当て、Cycle 2以降の再レビューでは直前サイクルで `LGTM: false` を判定したロール（または修正により担当成果物へ仕様変更が波及したロール）および修正差分・未解消指摘箇所のみを対象としなければならない（SHALL）。

#### Scenario: 仕様書のブラインド比較レビュー

- **WHEN** レビュアーが仕様書（`specs/`）のレビューを実施する
- **THEN** レビュアーは背景（`proposal.md`）から独自推論した異常系・境界条件を先に出力し、実際の仕様書との差分から抜け漏れを指摘しなければならない。

#### Scenario: UIモックの初心者ペルソナレビュー

- **WHEN** レビュアーがUIモック（`mockup.html`）のレビューを実施する
- **THEN** レビュアーはデータ0件の初期状態（Zero-State）およびエラー発生時の回復導線（Error-State）の不備を指摘しなければならない。

#### Scenario: ロール担当セクションへの限定とNGロール差分再レビュー

- **WHEN** ProposeまたはApplyフェーズで複数ロールによるレビューおよびCycle 2以降の再レビューを実施する
- **THEN** 初回レビューでは各レビュアーにチェックリストの当該ロール担当セクションのみを検証させ、Cycle 2以降の再レビューでは直前サイクルで `LGTM: false` となったロール（およびNG指摘の修正により担当成果物へ変更が波及したロール）のみを起動し、修正差分と前回指摘箇所のみを検証させなければならない（変更波及のない `LGTM: true` 済みロールを再起動してはならない）。

### Requirement: レビュープロトコルの機械的フェーズゲート検証

フェーズゲート検証スクリプト（`verify-gate.ps1` / `verify-gate.sh`）は、必須設問への回答、ロール別の最新LGTM判定、保留指摘へのタグ付与、ならびにGate 3（`archive`）におけるApply完了時Verify・UAT承認の記録、テスト結果XMLの構文・合否・コード更新時刻（`mtime`）に対する鮮度・未コミットコード変更ゼロ、および有効な保留指摘タグ（`[HOLD-01]` 形式）の `handover.md` への転記完了を機械的に検査し、失敗時は原因と回復コマンドを出力しなければならない（SHALL）。

#### Scenario: レビュープロトコル検証の正常通過

- **WHEN** `reviews.md` に各必須設問への具体的な回答と対象全ロールの最新 `LGTM: true` が記録されている
- **THEN** ゲート検証スクリプトは `PASS` を出力し、終了コード 0 で正常終了しなければならない。

#### Scenario: レビュー指摘未解決時のゲート停止

- **WHEN** `reviews.md` においていずれかのロールの最新判定が `LGTM: false` であるか、未回答の必須設問が存在するか、または「対応方針: 保留」の指摘セクション（`### 指摘` 単位）に `[HOLD-01]` 形式のタグが付与されていない
- **THEN** ゲート検証スクリプトは原因箇所と対処方法を伴う `FAIL` を出力し、終了コード 1 で処理を停止しなければならない。

#### Scenario: Gate 3におけるテストエビデンス鮮度およびXML合否の機械検証

- **WHEN** `verify-gate.ps1 -Gate archive` または `verify-gate.sh --gate archive` を実行する
- **THEN** スクリプトはエビデンスディレクトリ（`-EvidenceDir` 指定、または `test-results` / `test/TestResults` 自動解決）内に0バイトや構文破損（自己閉じタグ `/>` は正常終端として許容）でない有効なテスト結果XML（`<testsuite` / `<testsuites` / `<test-run` / `<test-results` 要素を持ちファイル内の実行テスト総数が1件以上のもの）が1件以上存在し、全テスト結果XMLの更新日時が監視対象コード・テストファイル（Git管理下では `git ls-files` により `.gitignore` 無視対象を除外した上で `openspec/`・`*.md`・エビデンスディレクトリ等を除いた実在ファイル、対象0件時は鮮度PASS）の最大更新日時（`mtime`、1秒の丸め誤差許容）以上であり、開始タグ属性の `failures`・`errors`・`failed` がすべて 0 であり、かつ未コミットのコード・テスト変更が存在しない（`-SkipGitCheck` 時を除く）ことを検証し、未達の場合は原因ファイル・比較時刻・再テスト等の回復手順を出力して終了コード 1 で停止しなければならない。

#### Scenario: Gate 3における保留指摘タグの転記漏れ検出

- **WHEN** Gate 3 検証を実行する
- **THEN** スクリプトは `reviews.md`（HTMLコメントを除く指摘見出しおよび保留タグ欄）から2桁以上の数字連番を持つ `[HOLD-01]` 形式の保留タグ（後続サイクルで解消済みと宣言されたタグを除く）をすべて抽出し、`handover.md` にすべての有効タグが記載されている（または有効タグが0件である）場合は通過させ、1件でも欠落している場合は欠落タグ名と転記案内を出力して終了コード 1 で停止しなければならない。

## ADDED Requirements

### Requirement: Apply完了時VerifyとUATを経たフェーズ責務分離

システムは、Applyフェーズの全機能グループ完了後に①全テスト・カバレッジの一括実行（DoDエビデンス出力）と② `se-reviewer` 1体によるApply完了時Verify（仕様・設計と実装のずれ、メイン仕様SSoTとの整合、ロールバック安全性の検証）を実施・記録し、その通過後にユーザー受け入れ判断（UAT）の承認記録を経て、ArchiveフェーズではLLMレビュアーを起動せず `handover.md` 作成とGate 3機械検証のみで完了させなければならない（SHALL）。

#### Scenario: 公式Verifyスキル優先と内蔵フォールバックのハイブリッド実行

- **WHEN** Apply全機能グループのGate 2完了後にApply完了時Verifyを実行する
- **THEN** 導入済みエージェントのスキルディレクトリを横断検索して公式 `openspec-verify-change` スキルが存在する場合はそれを使用し、不在または読み取りエラー時は同梱の `references/verify-fallback.md` を使用して `se-reviewer`（`pro`）1体のみでCompleteness・Correctness・Coherence・メイン仕様SSoT整合・ロールバック安全性を検証して使用プロトコルと共に `reviews.md`（フェーズ `apply-verify`）へ記録し、`CRITICAL` 指摘、Scenario未カバー警告、または未解消の仕様/設計乖離警告がある場合はUATへの進行を阻止して「修正→DoD再実行→再Verify」（最大3サイクル、超過時はユーザーへエスカレーション）を実施しなければならない。

#### Scenario: UAT差し戻しとArchiveにおけるLLMレビューゼロ化

- **WHEN** Apply完了時Verify通過後にユーザーがUATを実施し、その後 `sdd-archive` およびGate 3を実行する
- **THEN** UATでは受け入れ基準達成状況・DoDエビデンス・Verify結果（`Not verified` 理由含む）・動作確認手順をユーザーへ提示し、差し戻し時は仕様変更を伴うなら `specs/`・`design.md` 更新後にApply修正→DoD再実行→再Verifyへ戻し、UAT承認時は承認証跡を記録してGate 3で `reviews.md` の最新（末尾）レビューブロックがフェーズ `apply-verify`（`se` ロール・`LGTM: true`）であることおよび `handover.md` に `- **UAT承認**: 承認済み` が記録されていることを無条件で機械検証し、`sdd-archive` フェーズではLLMサブエージェントを一切起動せずにアーカイブ・PR作成へ進まなければならない。

### Requirement: 計画・記録成果物と規約のトークン効率化

システムは、`test_plan.md`・`reviews.md`・`handover.md` の各テンプレートおよび `AGENTS.openspec.md`・`config.yaml`・各スキル `sdd-reference.md` の規約記述において、必須ガードレールを維持しつつ成果物間・設定ファイル間の重複記述を排除した軽量構造を提供しなければならない（SHALL）。

#### Scenario: テスト計画テンプレートの方針化と二重記述排除

- **WHEN** `openspec-kit/templates/test_plan.md` を検査する
- **THEN** テンプレートはカバレッジ目標、モック境界、ScenarioとテストケースID（および対応機能グループ）のトレーサビリティマトリクス、およびC2デシジョンテーブル対象ロジックの特定のみで構成され、個別単体・結合テストケースの入力値と期待値を表形式で二重記述するセクションを持たず、Apply時にテストコード内でケースIDを付与して実装する規約となっていなければならない。

#### Scenario: レビュー記録・引き継ぎ書の要約化と三重規約の単一ソース化

- **WHEN** `review_record.md`・`handover.md`・`config.yaml`・`AGENTS.openspec.md`・各スキル `sdd-reference.md` を検査する
- **THEN** `review_record.md` は担当設問回答・破壊テスト結果要約・指摘事項（保留時は `[HOLD-01]` 形式タグ必須）・判定のみに圧縮され、`handover.md` は `design.md` と重複しない残課題・`[HOLD-01]` 転記・UAT承認・運用注意のみに絞られ、`config.yaml` および `sdd-reference.md` は必須規約キーワード（C0/C1/C2基準・単一ライター原則・ゲートコマンド）を保持しつつ重複長文を削減した構成でなければならない。
