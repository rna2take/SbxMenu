# バックログ

## sbx-approval-notify を Mac アプリ化する（通知センター対応・自動起動）

- **状況（2026-12-08）:** Mac アプリ（`app/SbxMenu`）は、できている。承認ウィンドウ、通信の許可（MCP）、AWS の認証情報の付与が動く（`app/SbxMenu/README.md`）。**残り:** 通知センター対応、ログイン時の自動起動、`.app` 化
- 以下は、アプリの前の、スクリプト `sbx-approval-notify.sh` を前提にした記述

- 現状: `sbx-approval-notify.sh` を必要なときに手動で起動し、承認待ちごとにダイアログを前面に表示してリアルタイムに応答する（`nohup ./sbx-approval-notify.sh > sbx-approval.log 2>&1 &`）
- やりたいこと:
  1. 通知センターにボタン付き通知（許可／このサンドボックスで常に許可／却下）を出し、好きなタイミングで非同期に応答できるようにする
  2. `.app` にして `/Applications` に置き、ログイン時に自動起動する
- 方法:
  - 通知: Apple 標準の UserNotifications（`UNNotificationAction`）で自前実装する。`.app` として bundle ID を持つ必要がある
  - 自動起動: macOS 13 以降推奨の SMAppService でログイン項目に登録（システム設定 → 一般 → ログイン項目 に表示される）
- 通知の方針: 承認待ち 1 件につき通知 1 つ、応答はその 1 件にだけ適用。×で閉じた場合は応答しない（sbx 側に残る）
- 必要な設定: システム設定 → 通知 で通知スタイルを「通知パネル（Alerts）」にする（バナーだと数秒で消える）
- 置き場所の方針:
  - アプリ本体: `/Applications`
  - PID などの一時ファイル: `~/Library/Caches/sbx-approval-notify/`（現状は `$TMPDIR`、無ければ `/tmp`）
- 注意: `~/Documents` 配下は TCC 保護対象のため、自動起動から作業フォルダのスクリプトを直接実行しない

### パス単位のブロック

- **完了（2026-12-08）:** アプリで対応した。Claude が MCP で、ホスト:ポート、メソッド、パス、ワイルドカード（`*.`、`**.`）を指定して頼み、ユーザーが許可か拒否を決める。パスとメソッドの指定は、HTTPS で効いた（`GET /allowed/**` は届き、ほかのパスと POST は、ブロック）

### サンドボックスから状況を問い合わせる窓口（MCP）

- **実装済み・動作確認済み（2026-12-08）。** 方式は、sbx の MCP ゲートウェイ（2026-11-23 に決定）。ツールは 4 つ（承認待ちの一覧、通信の許可を頼む、ポリシーの一覧、AWS の認証情報を頼む）。仕組みは `app/SbxMenu/README.md`
- 構成: sbx が起動する MCP サーバー（橋渡し）は、メッセージにサンドボックスの名前を付けて、メニューバーのアプリに、ソケット（`app.sock`）で渡すだけ。機能は、アプリ側（`McpHandler`）にある
- 採用理由（ファイル方式・HTTP 窓口との比較）:
  - 作業フォルダにファイルが残らない。追加のネットワーク許可が要らない（MCP ゲートウェイは、すでに経由している）。問い合わせた時点の情報を返せる
- サンドボックスの区別: サンドボックスごとに別名で登録し（`status-<名前>`）、`--args` で、名前を固定する。ツールは、サンドボックスの名前を引数に取らない。2 つのサンドボックスで、他の分が見えないことを確認した（2026-11-23）
- 付け直し（`sbx mcp unload` / `load`）が要るのは、**ツールの名前、説明文、引数を変えたときだけ**（ゲートウェイが、最初の定義を覚えているため。再起動、`/mcp` の再接続では、更新されなかった）。処理の変更は、アプリの再起動だけで反映される（確認済み）
- アプリが止まっているときは、橋渡しが「アプリが動いていません」と返す。アプリが戻ると、橋渡しが `tools/list_changed` を出す（ツールが消えて、また現れることは確認した）
- 未確認:
  - `postCreate` での、サンドボックス作成時の自動付け
  - サーバー全体の説明（instructions）が、新しいセッションで、読まれて使われること
- 制約: ローカルの MCP サーバーは、Mac 上で、ユーザーの全権限で動く（公式ドキュメントの注意）。ポリシーの変更や、任意のコマンド実行の機能は、持たせない

### 検討済みの別案（不採用）

- alerter（vjeantet/alerter）で通知: 個人メンテのため単一障害点・サプライチェーンリスクがあり、一部機能は非公開 API 依存。外部依存を避けて自前実装する
- terminal-notifier: アクションボタン非対応
- スクリプトを `~/.local/bin/` に置き、`~/Library/LaunchAgents/` の plist から launchd で起動
- 読み取り専用の HTTP 窓口（`host.docker.internal:<ポート>` を許可して問い合わせる）: 宛先単位の許可なので、サンドボックス内のどのプログラムからでも読める。呼び出し元の区別が確認できていない。MCP のほうが、追加のネットワーク許可が要らない
- 作業フォルダへのファイル書き出し（今のスクリプトの方式）: プロジェクトごとにファイルが残り、`.gitignore` の対策と掃除が要る。Mac 側が、各サンドボックスの作業フォルダのパスを把握する必要がある

## 調査

- [x] スクリプト・Skill などを経由したリクエストを、sbx でブロックできるか確認する。2026-11-16 に確認済み。未許可の宛先への通信は、直接打った `curl`、スクリプトファイル、Skill に付けたスクリプト、plugin の Skill のスクリプトのどれも、403 でブロックされた
- [x] Anthropic の Skill 経由でのアクセスまわりの仕様を把握する（Anthropic 公式の、検索などの道具）。2026-12-29 に、公式ドキュメントと、このサンドボックスでの試験で確認済み。結果:
  - **WebFetch（ページの取得）:** サンドボックスの通信の制限に、従う。許可していない宛先（`www.iana.org`）は、`curl` と同じく、403 でブロックされた
  - **WebSearch（検索）:** サンドボックスの通信の制限に、かからない。許可していない宛先に関する検索でも、通信の許可なしで、成功した。検索は、Anthropic 側のサーバーが行い、サンドボックスからは、`api.anthropic.com`（許可済み）への通信だけが出るため。返るのは、題名と URL だけで、ページの中身ではない（公式ドキュメント）
  - **注意:** WebSearch は、Claude が書いた検索の文字列（クエリ）を、Anthropic の検索サーバーへ送る。クエリに、個人情報や鍵が入ると、サンドボックスの外へ出る。通信の制限は、送る文字列の中身を、見ない。止めるには、権限のルールで `WebSearch` を `deny` にする（細かい指定は、できない）。Anthropic の公式の委託先の一覧（`trust.anthropic.com/subprocessors`、2026-12-29 に確認）に、機能が「Web Search」の事業者が、載っている: Brave Search（すべての製品）、TurboPuffer、Parallel Web Systems, Inc.（どちらも Claude for Government を除く）。いずれも米国。つまり、検索の処理に、第三者が関わる。クエリのうち、どの事業者に、何が渡るかは、一覧からは、分からない。API のドキュメントと、サポートの記事には、この記載は、なかった（Trust Center に、ある）。この道具は、ゼロデータ保持（ZDR）と HIPAA の対象と書かれているが、第三者に渡らないことの証明では、ない。**WebSearch は、止めない（2026-12-29 に決定。委託先の一覧を確認したあとも、変更なし）。** 判断の前提: 会話の内容は、もともと Anthropic の API に送られている。WebSearch では、それに加えて、検索の文字列が、委託先の検索の事業者に、渡りうる
  - 未確認: Anthropic が提供する、ほかの公式スキル（文書の作成など）の、通信の仕様
  - **根拠（原文と URL。2026-12-29 に取得）:**
    - 委託先の一覧（Anthropic Trust Center）: https://trust.anthropic.com/subprocessors （WebFetch で取得。WebFetch は、小さなモデルが、ページを読んで、答える仕組みのため、下の表は、原文そのものでは、ない可能性がある。確実にするには、ブラウザで直接見る。HTML を直接取得すると、本文は、空だった）
      - `Brave Search | Web Search | All products | United States`
      - `TurboPuffer | Web Search | All Products except Claude for Government | United States`
      - `Parallel Web Systems, Inc. | Web Search | All products except Claude for Government | United States`
    - WebSearch の仕様（Claude Code）: https://code.claude.com/docs/en/tools-reference.md
      - "WebSearch runs a query against Anthropic's web search backend and returns result titles and URLs. It doesn't fetch the result pages."
    - WebSearch の仕様（API）: https://platform.claude.com/docs/en/agents-and-tools/tool-use/web-search-tool.md
      - "Web search tool is available on every model and eligible for zero data retention and HIPAA readiness."
    - データ保持: https://platform.claude.com/docs/en/manage-claude/api-and-data-retention.md
      - "Third-party integrations: Data processed by third-party websites, tools, or other integrations is not covered, though some may have similar offerings."
    - サポートの記事: https://support.claude.com/en/articles/10684626-enabling-and-using-web-search
      - "Image search is powered by Bing"（画像検索のみ。文字の検索の事業者は、この記事には、記載なし）
    - 試験: WebFetch は、未許可の宛先（`www.iana.org`）で 403。WebSearch は、通信の許可なしで成功（このサンドボックスで実行）
  - （sbx のスキルの共有ストアの仕様: `readonly` が初期値。`readwrite` は、ほかのサンドボックスが読むスキルも、書き換えられる。このサンドボックスは、`readonly`）
- [x] Bedrock 経由（Claude Code を Amazon Bedrock で使う場合）でも Docker Sandboxes（sbx）を使えるか確認する。2026-12-29 に、公式の資料を読んで確認（**動かしての確認は、しないと決定**）。結論: **公式の mixin 経由では、認証情報が届かない（公式に記載）。公式の mixin を使わずに、`claude` のキットと、環境変数、このアプリのプロファイル方式で、動く可能性がある。動かしては、未確認。** 根拠:
  - Docker 公式の実験的なキット `sbx/claude-bedrock-mixin`（https://hub.docker.com/r/sbx/claude-bedrock-mixin ）。原文: "Routes Claude Code at Amazon Bedrock with the AWS profile stored under the bedrock credential."、"`sbx secret set bedrock` takes an AWS profile name, not keys."
  - 同じページの注意書き。原文: "Until that release exists, the mixin composes but no credentials reach the container."（対応する sbx のリリースが出るまでは、認証情報が、コンテナに届かない）。対象のリリースは、名前も出ていない。キットも実験的: "The format and runtime behavior may change before v3 is stable."
  - sbx のリリースノート（v0.55.0〜v0.57.0。https://docs.docker.com/sandboxes-cli/release-notes/ ）の全文に、Bedrock、AWS の記述はない（HTML を直接取得して検索。0 件）
  - sbx の公式ドキュメント（Claude Code のページ https://docs.docker.com/sandboxes-cli/agents/claude-code/ 、認証情報のページ https://docs.docker.com/sandboxes-cli/configuration/credentials/ ）に、Bedrock の記述はない（WebFetch で確認。WebFetch は、小さなモデルが、ページを読んで答える仕組み）
  - Claude Code 側の仕様（https://code.claude.com/docs/en/amazon-bedrock.md ）。原文: "Claude Code uses the default AWS SDK credential chain."。有効にする設定は、環境変数 `CLAUDE_CODE_USE_BEDROCK=1`（必要なら `AWS_REGION`）。原文: "It reuses them until five minutes before they expire"（認証情報を、メモリに保持し、期限の 5 分前まで使う）
  - 動く可能性の理由: このアプリは、サンドボックスの中に、`credential_process` のプロファイルを作る。Claude Code が、AWS の標準の探し方を使うなら、`AWS_PROFILE` の指定で、鍵を読めるはず（理屈の上。未確認）。必要になるもの: 環境変数、Bedrock への通信の許可（`bedrock-runtime.*.amazonaws.com:443`）
  - 未確認: このサンドボックスで、実際に、Bedrock に、つながるか。sbx が、Anthropic の認証を、プロキシで差し替える仕組みと、干渉しないか。手元の sbx（v0.57.0）が、公式の mixin の認証情報に、対応しているか。Docker のリポジトリの要望（#832）とキットのプルリクエスト（#364）の原文（`github.com` を読んでいない）
- [x] AWS へのアクセスを制限し、トークンをそのまま渡すのではなく、必要な権限だけを渡せるか確認する。方式: Mac のアプリが、指定されたロールを `sts assume-role` で引き受け、**期限つきの一時的な鍵**だけを、サンドボックスに書く（ロールは、設定ファイルで、あらかじめ決めたものだけ。ユーザーが、承認の画面で、許可か拒否を決める）。長期の鍵は、サンドボックスに入らない。2026-12-08 に確認済み（付与、`--profile` での実行、自動更新、期限での削除、`boto3`、Node）。未確認: ロールの権限を超える操作が、拒否されること（このアプリでは、試していない）
- [x] 上記の GitLab 版（GitLab のトークンをそのまま渡さず、権限を絞って渡せるか）を確認する。2026-11-15 に確認済み。結果:
  - 方式: gitlab kit（`docker.io/sbx/gitlab-kit`）と、きめ細かいパーソナルアクセストークン（fine-grained PAT）を使う。トークンは `sbx secret set gitlab --sandbox <サンドボックス名>` で登録する
  - トークンの値はサンドボックスに入らない（`GITLAB_TOKEN` は仮の値 `proxy-…`）。プロキシが本物に差し替える
  - 許可したプロジェクトは、読み取りと書き込み（issue の作成・更新、ファイルの作成・更新）ができた。許可していない非公開プロジェクトは、どの操作も 403 で拒否された
  - 付けた権限だけが効く。権限が足りないと 403 `insufficient_granular_scope` になり、必要な権限名がメッセージに出る
  - 画面ではプロジェクトごとに別の権限を付けられない。付けるには API で作る
  - `GET /user`、プロジェクト一覧、グローバル検索は、「ユーザー」区分の権限（User: Read、Global Search: Use）が要る。付けていないと拒否される
  - ブランチの作成は Branch: Create が別に要る。MR の作成は、元のブランチが要るため、これがないと実質できない
  - gitlab kit は、git の HTTPS 認証に対応していない。clone と push はホストで行う
  - 注意: Repository の Create / Update で、保護されていないブランチに直接コミットできる。実際に使うプロジェクトでは、`main` を保護ブランチにする
  - 注意: SSH エージェント転送は sbx 全体で初期値が有効。SSH 鍵が使えると、トークンの制限を迂回できる。止めるかどうかは未決定
  - 未確認: MR の作成と更新、`glab` が `/user` なしでどこまで動くか
- [x] AWS のトークン（認証情報）単位で、料金の上限を設定できるか確認する。2026-12-29 に、AWS の公式ドキュメントで確認（動かしては、いない）。確認した範囲に、認証情報（セッション）単位で、金額の上限を設ける機能の記載は、なかった。確認できた事実:
  - **IAM のプリンシパル（ユーザー、ロール）ごとの費用の記録:** Bedrock のみ。https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/iam-principal-cost-allocation.html 原文: "AWS supports cost allocation for Amazon Bedrock based on IAM principal identity and tags"。原文: "AWS automatically records the caller identity (IAM principal ARN) for each Bedrock API call in the `line_item_iam_principal` column."。ページに、Bedrock 以外のサービスの記述は、なかった
  - **予算のアクション:** https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-controls.html 原文: "Your available actions include applying an IAM policy or a service control policy (SCP). They also include targeting specific Amazon EC2 or Amazon RDS instances in your account."。例（原文）: "Apply a custom `Deny IAM` policy that restricts the ability for a user, group, or role to provision additional Amazon EC2 resources."
  - **予算の更新の遅れ:** https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-managing-costs.html 原文: "AWS Budgets information is updated up to three times a day. Updates typically occur 8–12 hours after the previous update."。原文: "You might incur additional costs or usage that exceed your budget notification threshold before AWS Budgets can notify you"。AI 向けの予算は、例外（原文: "AI cost budgets are an exception. They update within minutes of usage."）
  - **AI 向けの予算（Bedrock、Kiro、AWS Quick）:** 同じページ。原文: "You can block new Amazon Bedrock requests when you reach the limit."。ユーザー、グループ単位の予算は、プレビューで、通知のみ（原文: "Budgets for individual users and groups (preview) send alerts but don't block usage."）
  - **プロジェクト単位の支出の上限（AWS Settings）:** https://docs.aws.amazon.com/accounts/latest/reference/create-spend-limit.html 原文: "Spend limits are at the project level."。原文: "AWS pauses your project and stops all resources."。有料プランが必要（原文: "You must be on a Paid Plan to create a spend limit."）。最低額は、$20 以上、または、見込みの支出の、大きいほう
  - **Bedrock のプリンシパル単位の追跡と上限（AWS 公式ブログ、2026-11-12）:** https://aws.amazon.com/blogs/machine-learning/tokenomics-at-scale-track-and-cap-amazon-bedrock-spend-per-iam-principal-with-cur-2-0-and-aws-budgets/ 原文: "Create an AWS Budget scoped to Amazon Bedrock and filtered to one identity or tag value, then attach a budget action that applies a Deny IAM policy when the threshold is crossed."。タグの反映は、最大 24 時間 + 最大 24 時間（原文: "It might take up to 24 hours for a newly applied tag key to appear for activation, then up to another 24 hours after you activate it before it begins populating billing data."）。遡っては、適用されない
  - 取得の方法: ブログ本文は、WebFetch では、読めず、`curl` で、HTML を取得して、本文を抽出した。AWS Budgets のページは、WebFetch で取得（WebFetch は、小さなモデルが、ページを読んで答える仕組みのため、引用は、原文そのものでは、ない可能性がある）
  - 未確認: AWS のアカウントのプラン（有料か）。上記の機能の、実際の動作
- [x] サンドボックスの初期セットアップ（デフォルトで plugin を導入する、特定のリポジトリを clone する など）ができる機能があるか確認する。2026-12-08 に、公式ドキュメントで確認済み（動かしては、いない）。結果:
  - **環境ファイル（`sbxenv.yaml`、`sbx env run` / `create`）。実験的な機能（コマンドと形式が変わる可能性がある、とドキュメントにある）:** エージェント、ワークスペース、kit、環境変数、ポート、認証情報、MCP サーバーを、1 つのファイルに書ける。作成のときに、適用される
    - `lifecycle`（`initialize`、`postCreate`、`preRemove`）は、**Mac 側で、ユーザーの権限で動く**コマンド。サンドボックスの中では、動かない。リポジトリの clone などに使える
    - `mcp.servers` に `command` を書くと、そのサンドボックス専用の MCP サーバーとして、作成時に登録される（今の `sbx mcp add` と `load` の代わりになる可能性がある）
    - 環境ファイルは、書き込めるフォルダの外に置く（Mac 側で動くコマンドを書けるため）
  - **kit（サンドボックスの中の設定）:** Dockerfile でツールを入れられる。`install` フック（作成のとき 1 回）、`startup` フック（起動のたび）、設定ファイルの生成がある
  - **テンプレート（`sbx template save` と `sbx run -t`）:** 設定したサンドボックスのスナップショットを保存して、新しいサンドボックスの作成に再利用できる
  - **動かして確認済み（2026-12-28）:** 最小の環境ファイル（`agent: claude`、`workspace` なし、`mcp.servers` に SbxMenu の橋渡しを 1 つ）で、`sbx env plan`（変更なしで、計画を見る）→ `sbx env create`（承認を 1 回）の順に、サンドボックス `sbx-env-test` ができた。作成と同時に、MCP サーバーが登録され、サンドボックスの中の Claude から、`sbxmenu_` の 4 つのツールが見えた（手での `sbx mcp add` と `load` は、していない）。`sbxmenu_policy_status` が返したのは、そのサンドボックスの分と、全体共通の分だけだった（ほかのサンドボックスの行は、なかった）
  - 作成時に、`--static-mcp … skipped` という警告が出たが、実際には、MCP は付いていた（警告は、紛らわしい）
  - `sbx mcp inspect` で、環境ファイルから登録した MCP は、`Sandbox:` と `Environment:` が付き、そのサンドボックス専用になる
  - 環境ファイルの置き場所: サンドボックスに、マウントされていない場所に置く（今回は、`sbx_sandbox` の隣の `sbxenv-test` フォルダ。サンドボックスからは、見えない）
  - **未確認:** plugin（Claude Code の plugin）を自動で入れる専用の機能は、ドキュメントの範囲では、見つかっていない。`lifecycle`（Mac 側のコマンド）、`kits`、`secrets` などは、動かしていない。今のサンドボックス（`sbx run … --kit` で作成）を、環境ファイルの形に置き換えられるか。ツールの名前、説明文、引数を変えたときに、環境ファイル側で、付け直しが要らなくなるか
  - **安全上の注意（解消済み。2026-12-29）:** 以前は、MCP の実行ファイル（`app/SbxMenu/.build/release/SbxMenu`）が、書き込み可能なマウント（`sbx_sandbox`）の中にあり、サンドボックスの中の Claude が、書き換えられる可能性があった（書き換えられると、次の起動で、Mac 側で、ユーザーの権限で動く。sbx も、実行ファイルを、書き込めるマウントの外に置くよう、警告している）。`.app` を `/Applications` に入れ、MCP の登録も、そこを指すようにして、解消した。開発中に、`.build/` から直接動かす場合は、同じ状況になる

## 動作確認

- [x] 「許可」の動作確認（許可ルールがそのサンドボックスにだけ追加され、以降は承認待ちが出ないこと）。2026-11-14 に example.net で確認済み

## 実装

- [ ] Yes/No 承認のアプリ化（上の「sbx-approval-notify を Mac アプリ化する」）。アプリは、できている。`.app` 化は、2026-12-29 に完了（`app/SbxMenu/scripts/build-app.sh --install` で、`/Applications/SbxMenu.app` に入れる。MCP の登録も、そこを指す）。ログイン時の自動起動は、2026-12-29 に実装（メニューの「ログイン時に自動起動」で登録。`SMAppService.mainApp`、macOS 13 以降）。登録の確認: メニューにチェックが付き、システム設定の、ログイン項目に載った。**次のログインで、実際に起動するかは、未確認**。残りは、通知センター対応
- [ ] CI/CD パイプラインの構築（**2026-12-29 に、作ることにした**。リポジトリが公開で、標準のランナーが無料のため。`.github/workflows/ci.yml` を追加。**まだ、一度も、動かしていない**。動かして、確認する。以下は、以前の保留の記録）。CI で Mac アプリ（`.app`）をビルドして、Mac では、その成果物を `/Applications` に入れて使う。開発中のように、共有フォルダ（`.build/`）から、直接、動かさない。前提は、リモートへの push（未実施）
  - 保留の理由: macOS のビルドは、GitHub Actions では、課金の対象になりうる（公式ドキュメントで確認。macOS 3〜4 コアは、1 分あたり $0.062。Linux の約 10 倍）
  - 確認できたこと（GitHub の公式ドキュメント）: GitHub Actions に、macOS のランナーがある（`macos-latest` など。arm64 の M1 と、Intel）。標準のランナーは、公開リポジトリでは、無料。非公開では、プランごとの、毎月の「含まれる利用額」（Free は $12、Pro と Team は $18）の範囲内なら、無料
  - 決まっていないこと: リポジトリの置き場（GitHub か GitLab か）、公開か非公開か、署名と公証の要否、成果物の配り方。`swift build` が、ランナーで通るかは、未確認
- [x] スキルの整備（`CLAUDE.md` の内容をスキルに移すかを含めて決める）。2026-12-29 に決定: **スキルには移さない**。Claude からアプリへの問い合わせは、MCP のツールで実現済み（当初の「スキルから問い合わせる」案は、MCP に置き換わった）。`CLAUDE.md` のうち、MCP のツールの使い方（通信の頼み方、AWS の認証情報の頼み方）は、MCP の説明（instructions）に同じ内容があったため、`CLAUDE.md` から削除した。サンドボックスに関する説明と、開発の注意は、`CLAUDE.md` に残した。確認済み（2026-12-29）: MCP の説明（instructions）の変更は、アプリの再起動と、新しいセッションだけでは、反映されず、MCP の付け直し（`sbx mcp unload` / `rm` / `add` / `load`）で反映された。未確認: MCP の説明が、`CLAUDE.md` と同じ程度に守られること
- [x] git 管理する（ローカル）。2026-11-14 に `git init` して最初のコミットを作成済み。作者は `local <local@localhost>`
- [ ] リモートに push する。先に、トークンの権限を絞って渡せるかを確認する（「調査」の AWS・GitLab の項目。GitHub に push する場合も同じ確認をする）
  - 送り先は **GitHub**。公開か非公開かは、未決定。GitHub のトークンの権限を、絞れるかの確認は、未実施
- [x] AWS の一時的な認証情報を、サンドボックスごとに、指定したロールで自動発行して渡す。Mac アプリの機能として作る（下の「AWS の認証情報を自動で渡す仕組み」）。2026-12-08 に確認済み（AWS CLI）

## AWS の認証情報を自動で渡す仕組み

- **実装済み・動作確認済み（2026-12-08、AWS CLI）。** 仕組みは `app/SbxMenu/README.md`
- 背景: sbx には、AWS の認証情報を、鍵を渡さずに使わせる組み込みの仕組みがない（要望 docker/sbx-releases #832 が open。2026-11-13 に Docker 社員が「今はできない」とコメント）。Bedrock だけは、Docker 社の `sbx/claude-bedrock-mixin` が自動更新で実現している
- **今の方式:** Claude が、MCP で、プロファイル名とロールを指定して頼む。ユーザーが、Mac の画面で、許可か拒否を決める。許可されると、Mac のアプリが、`assume-role` で鍵を発行し、`sbx exec` で、サンドボックスの中の `~/.aws/sbxmenu/<名前>.json` に書く。`~/.aws/config` に、`credential_process = cat <その JSON>` を書く。鍵は、環境変数には出さない。作業フォルダ（Mac と共有）には、置かない
- 更新: 期限の前に、アプリが JSON を上書きする。AWS CLI と SDK が、鍵が要るときに読み直す。付与の時間が過ぎたら、プロファイルと JSON を消す
- 確認済み（2026-12-08）: 環境変数なしで `--profile` と `AWS_PROFILE` が動く。プロファイルなしは使えない。自動更新（JSON の上書き）と、更新後の鍵での実行。付与の終了時の削除。日本語のプロファイル名も、AWS CLI は受け付けた（アプリは、英数字と `-` `_` だけに制限）
- 確認済み（AWS の公式ドキュメント。2026-11-23）: `credential_process` が返す JSON に `Expiration` があれば、AWS CLI と SDK は、期限の前に、そのコマンドを再実行する。`assume-role` の期限は、900 秒から、ロールの最大セッション時間まで。`--policy`（セッションポリシー）で、権限をさらに絞れる
- 未確認:
  - `boto3` と Node 以外の SDK での動作（必要になったときに確認する。指示は、「Node は必須」で、Node は確認済み）
  - `--policy`（セッションポリシー）での、権限の絞り込み（アプリは、まだ使っていない）
- 注意: 鍵の JSON は、サンドボックスの中のファイルで、Claude を含む、サンドボックスの中のプログラムが、期限内は、読める（同じユーザーで動くため、ファイルの権限では、止められない）。「鍵を表示しない」は、MCP の説明文での指示にとどまる。漏れても、使えるのは、ロールの権限の範囲で、期限までに限られる
- 関連: 「調査」の「AWS の権限を絞って渡せるか」の結果になる
- 設計の変遷: 最初の案は、鍵の JSON を、作業フォルダに書き、`AWS_CONFIG_FILE` で指す方式だった。作業フォルダは Mac と共有され、鍵が Mac 側にも出る（誤ってコミットする危険がある）ため、サンドボックスの中だけに置く、今の方式にした。次に、環境変数で渡す方式にしたが、期限が来ても、動き続けるプロセスが、新しい鍵を読めない、Bash ツールが古い値を持ち続ける、という問題が出て、`credential_process` に戻した

## コードレビューと、テストの整備（2026-12-29）

- [x] `app/SbxMenu/Sources` のコードレビュー（Claude の `code-review`、レベル high。読んだだけで、ビルドも実行も、していない）で、10 件の指摘と、軽微なもの（5 件）が出た。**すべて対応した。** 一部は、検証用の Linux の Swift で、再現してから、直した（1: 実際に落ちた、3、4、5、7、8、9）
- [x] 全要件を網羅するテストの整備。`app/SbxMenu/Tests/`（251 件。要件との対応は `Tests/REQUIREMENTS.md`）。Linux で、全件成功
- [ ] **Mac で `swift build` と `swift test` を実行して、確認する。**（この Mac は、コマンドラインツールだけで、Xcode が無い。最初の `swift test` は、XCTest が見つからずに失敗。Swift Testing に移したところ、`@Test` のマクロの実装（`TestingMacros`）が見つからずに、コンパイルが止まった（2026-12-29）。Linux では、251 件、成功。対応: マクロの場所の確認（`ls /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`）→ 見つからなければ、テストの枠組みに頼らない、自作の実行方法に移す。それまでは、GitHub Actions で、確認する） Mac でしかコンパイルできない部分（AppKit の画面、`AppDelegate`）の変更と、Mac 用のテストの設定（`Package.swift`）は、まだ、コンパイルして、いない
- [ ] 手動の確認（`Tests/REQUIREMENTS.md` の M-4、M-5、M-7、M-10、M-14）。今回の変更で、確認が必要になったもの
- 追加の対応（2026-12-29）: 指摘 3 の残り（巻き戻しで、ルールの一覧を読めなかったとき: 3 回まで再試行し、それでも読めなければ、確認を促す文を返す）と、指摘 6 の残り（Claude が呼び出しを取り消したとき、`notifications/cancelled` で、承認の頼みと、ウィンドウも、取り下げる）。どちらも、テストで確認
- 補足: 指摘 6（橋渡しが、承認待ちの間、後ろを止める）の、テストは、修正と同時に、書いた（修正前に、失敗することは、確認していない）。指摘 2（承認ウィンドウの見切れ）は、本文の生成だけを、テストした（画面の、スクロールは、手動の確認）

## 確認待ち・保留

- [x] ログアウト時の案内の動作確認。2026-12-17 に確認済み（sbx が、ログアウトされた状態で）。Claude への返事が、「ユーザーに `sbx login` を頼む。繰り返さず、回避もしない」という文になった。メニューバーが `sbx ⚠` になった（ユーザーが確認）。ログイン後は、通常の動きに戻った
- [x] SDK の確認。2026-12-08 に確認済み（`boto3` 1.44）。環境変数なしで、`credential_process` のプロファイルが使え、動き続けるプロセス（約 30 分）が、アプリによる鍵の更新を、読み直した。Node（`@aws-sdk` v3、Node 22）も、2026-12-29 に確認済み。プロファイル名を、コードに書く形（`fromIni`）と、環境変数 `AWS_PROFILE` で渡す形（コードに認証情報を書かない）の両方で、動き続けるプロセスが、鍵の更新を読み直した。このサンドボックスでは、`NODE_USE_ENV_PROXY=1` が必要。Java、Go などは、動かしていない
