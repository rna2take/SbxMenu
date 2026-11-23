# SbxMenu（PoC）

sbx の承認待ちを見張り、ウィンドウで許可と拒否に答える、メニューバーのアプリ。

今の PoC の範囲は、「③ 承認の応答」だけ。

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

## 動作確認の状況

2026-11-23 に、Mac で確認した（macOS、`swift build -c release`）。

- ビルドは成功した
- 承認待ちを検知して、ウィンドウが前面に出た
- 「拒否」: 承認待ちが閉じ、同じリクエストは 403 のままだった（ルールは作られない）
- 「許可」: そのホスト（`example.org:443`）に、通信できるようになった（HTTP 200）
- `sbx` がサインインしていないとき: メニューバーに `sbx ⚠` が出た（エラーは `error: not signed in to Docker`）。`sbx login` でサインインすると、直った

未確認:

- 承認待ちが複数、同時に出たとき
- 答えずにウィンドウを閉じたとき（承認待ちが残り、ウィンドウは出し直されない想定）
- 別の場所（ターミナルなど）で応答したとき、ウィンドウが自動で閉じること

## 注意

- 動かす前に、今のスクリプト（`sbx-approval-notify.sh`）を止めること。2 つ動かすと、同じ承認待ちに、ウィンドウが 2 つ出て、応答が二重になる
  - `pkill -f sbx-approval-notify.sh`
- 承認の結果の書き出し（`sbx-approvals.log`、`sbx-policy.txt`）は、この PoC には入れていない。状況の共有は、MCP（②）で作る方針
- 先に `sbx login` でサインインしておくこと
