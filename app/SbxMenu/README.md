# SbxMenu（PoC）

Docker Sandboxes（`sbx`）のサンドボックスを、Mac のメニューバーから扱うアプリ。

## 機能と状態

| 機能 | 状態 |
|---|---|
| 通信の承認の応答（拒否・許可） | 作った。Mac で動作確認済み |
| 状況の問い合わせ（MCP サーバー） | 作った。2 つのサンドボックスで動作確認済み。今のツールは、ポリシーを返す 1 つだけ |
| AWS の認証情報の付与（サンドボックスとロールを選ぶ） | 未着手。設計は `BACKLOG.md` |
| 通知センター対応、自動起動、パス単位のブロック | 未着手。設計は `BACKLOG.md` |

## 通信の承認の応答

sbx の承認待ちを見張り、ウィンドウで許可と拒否に答える。

- 承認待ち 1 件につき、ウィンドウ 1 つ。ボタンは「許可」と「拒否」
- 許可: `sbx policy approval respond <ID> --option allow`
- 拒否: `sbx policy approval respond <ID> --option dismiss`
- 答えずにウィンドウを閉じた場合、承認待ちは sbx 側に残る（ウィンドウは出し直さない）
- 別の場所（ターミナルなど）で応答されて、一覧から消えた場合は、ウィンドウを自動で閉じる
- メニューバーの表示: `sbx`（待ちなし）、`sbx 2`（2 件待ち）、`sbx ⚠`（エラー。メニューに内容が出る）

## ビルドと実行（Mac で）

必要なもの: Swift（Xcode、または Command Line Tools）、`sbx` コマンド

```
cd app/SbxMenu
swift build -c release
.build/release/SbxMenu
```

ターミナルから起動した場合は、ターミナルを閉じるとアプリも終わる。

## MCP サーバーとしての使い方（状況の問い合わせ）

同じ実行ファイルを、`--mcp --sandbox <名前>` を付けて起動すると、メニューバーのアプリではなく、MCP サーバー（標準入出力）として動く。sbx の MCP ゲートウェイが起動する。

- ツールは1つ: `sbxmenu_policy_status`（引数なし）。起動時に渡した名前のサンドボックスに適用されているポリシーを、`sbx policy ls <名前> --wide` で取って返す
- ツールに、サンドボックスの名前を受け取る引数は、付けていない。Claude が、別のサンドボックスを指定できないようにするため。見せる範囲は、起動時の `--sandbox` だけで決まる

サンドボックスごとに、別名で登録して、そのサンドボックスにだけ付ける（`app/SbxMenu` の中で実行する）。

```
sbx mcp add status-<名前> --command "$PWD/.build/release/SbxMenu" --args "--mcp,--sandbox,<名前>"
sbx mcp load status-<名前> --sandbox <名前>
```

- `--args` は、カンマ区切りで、1つの値にまとめる（公式ドキュメントの例に従った書き方）
- 登録の名前、`--args` の最後、`--sandbox` の後ろには、同じサンドボックスの名前を書く。ずれると、別のサンドボックスの情報を返す
- 消すとき: `sbx mcp unload status-<名前> --sandbox <名前>`、`sbx mcp rm status-<名前>`

MCP のメッセージの形（`initialize`、`tools/list`、`tools/call`）は、MCP の公式仕様（2025-06-18 版）と照らして確認した。

## 動作確認の状況

2026-11-23 に、Mac で確認した（macOS、`swift build -c release`）。

- ビルドは成功した
- 承認待ちを検知して、ウィンドウが前面に出た
- 「拒否」: 承認待ちが閉じ、同じリクエストは 403 のままだった（ルールは作られない）
- 「許可」: そのホスト（`example.org:443`）に、通信できるようになった（HTTP 200）
- `sbx` がサインインしていないとき: メニューバーに `sbx ⚠` が出た（エラーは `error: not signed in to Docker`）。`sbx login` でサインインすると、直った

MCP サーバー（2026-11-23、`sbx-gitlab-test` と `claude-sbx-sandbox` の2つで確認）:

- `sbxmenu_policy_status` が、ゲートウェイ経由で呼べた
- 返ったのは、そのサンドボックスの分だけだった。`APPLIES TO` の列は、`all`（全サンドボックス共通）と、`sandbox:<そのサンドボックス名>` だけで、もう一方のサンドボックスの行は、出なかった

未確認:

- 付けていないサーバーが、そのサンドボックスの Claude から見えないこと（`sbx inspect` に MCP の項目がなく、確認できなかった。ツールの一覧では、確認していない）

- 承認待ちが複数、同時に出たとき
- 答えずにウィンドウを閉じたとき（承認待ちが残り、ウィンドウは出し直されない想定）
- 別の場所（ターミナルなど）で応答したとき、ウィンドウが自動で閉じること

## 注意

- 動かす前に、今のスクリプト（`sbx-approval-notify.sh`）を止めること。2 つ動かすと、同じ承認待ちに、ウィンドウが 2 つ出て、応答が二重になる
  - `pkill -f sbx-approval-notify.sh`
- 承認の結果の書き出し（`sbx-approvals.log`、`sbx-policy.txt`）は、この PoC には入れていない。状況の共有は、MCP（②）で作る方針
- 先に `sbx login` でサインインしておくこと
