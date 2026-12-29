# 要件とテストの対応

`swift test`（Mac。`app/SbxMenu` の中で実行）で、**自動で確認できる要件**を、下の表に、一覧にします。
画面（承認ウィンドウ、メニュー、通知）と、OS との連携は、自動では、確認できません。「手動の確認」に、確認する内容を、書きます。

- テストの数: 251 件（すべての要件に、ID（`R-…`）が付いています。テストの中の、コメントに、同じ ID があります）
- テストの枠組みは、Swift Testing。**Xcode が無い Mac（コマンドラインツールだけ）では、動きません**（`TestingMacros` が見つからず、コンパイルが止まる。2026-12-29 に確認）。GitHub Actions（`.github/workflows/ci.yml`）では、Xcode のあるランナーで、同じテストを動かします（未確認）
- Linux でも、画面を使わない部分は、同じテストが動きます（`Tests/` の下に、画面を使うテストは、ありません）
- テストは、本物の `sbx` や `aws` を、呼びません（`Shell.runner` を、偽物に差し替えます）。記録ファイルは、一時フォルダに、作ります（`Config.directoryOverride`）
- 「サンドボックスの中で動くスクリプト」（`~/.aws/config` の書き換え）は、手元の bash で、一時フォルダを `HOME` にして、実際に動かします

## 自動で確認する要件

| 範囲 | 要件 | テストの ID |
|---|---|---|
| R-DUR | 時間（分）を、値と単位（分、時間、日）で、扱う。割り切れる最大の単位。1 未満とあふれは、不可 | DUR-1〜5 |
| R-CFG | 設定ファイル: 省略したときの既定値、読めないときのエラー、例の作成（既存は上書きしない）、承認を待つ時間（既定 55 秒、0 以下は、待ち続ける） | CFG-1〜8 |
| R-SH | シェルの実行: クォート、標準入力、標準出力と標準エラーの同時読み取り（止まらない）、時間切れで止める、起動の失敗 | SH-1〜11 |
| R-LOGIN | sbx のログアウトの判定と、Claude とユーザーへの案内 | LOGIN-1〜3 |
| R-APR | `sbx policy approval ls --json` の読み取り | APR-1〜5 |
| R-NT | 通信の対象の表示と、ワイルドカードの警告 | NT-1〜2 |
| R-AAS | 「常に許可」の記録: 追加（重複は、時間を変えない）、時間の変更、取り消し、存在しないサンドボックスの整理、壊れたファイルは、上書きせず、別名で残す | AAS-1〜8 |
| R-MCP | MCP のプロトコル（initialize、ping、tools/list、tools/call、通知には返事なし）、4 つのツールだけ、サンドボックスの名前を引数に取らない、説明が 4,096 文字以内 | MCP-1〜15 |
| R-NET | 通信の頼み: ホストの形（ポートの既定 443、範囲、ワイルドカードは 2 階層以上）、メソッド、パス、10 件まで、重複の統合、末尾の改行は不可、答えと、時間切れの文面（拒否ではない） | NET-1〜17 |
| R-POL | 承認待ちの一覧（このサンドボックスの分だけ）と、ポリシーの一覧、ログアウトの案内 | POL-1〜8 |
| R-AWS | AWS の頼み: profile と role は必須、省略した profile を補わない、名前の形、未知のロール、minutes の検証と上限、答え、時間切れの文面 | AWS-1〜13 |
| R-ENV | サンドボックスの中の AWS のプロファイル: 鍵の JSON、書き込み（権限 0600/0700）、他の設定を保つ、同名の他人のプロファイルを上書きしない、削除、終わりの目印がなくても、他の設定を消さない | ENV-1〜20 |
| R-KEY | 鍵の発行: assume-role のコマンド、期限（ロールの期限、残り時間、最小 900 秒）、極端に大きい・無限・数でない残り時間でも落ちない、出力の読み取り | KEY-1〜11 |
| R-LIFE | AWS の付与: 付与、ロール変更、停止、止まっているサンドボックスを起動しない、片づけ待ち、起動時の記録の読み込み、期限での終了（定期確認なし）、鍵の更新（余裕、止まっているときは待つ、失敗の通知）、更新中の停止やロール変更で、古い鍵を書き戻さない、状態を読めないだけでは、更新を止めない | LIFE-1〜37 |
| R-GRANT | 通信の許可: コマンドの選び方（承認待ちへの答え、範囲つきのルール）、ルール ID の記録、途中で失敗したら全部巻き戻す（一覧を読めなかったときは、再試行し、それでも読めなければ、確認を促す）、同時の許可を、取り違えない | GRANT-N1〜19 |
| R-EXP | 時間つきの許可の取り消し: 期限に 1 回だけ動くタイマー、複数の期限、スリープ明け、すでに無いルール、失敗の再試行、削除されたサンドボックス | EXP-1〜12 |
| R-BRG | 承認の橋渡し: 答えを返す、時間切れで取り下げる、0 以下は待ち続ける | BRG-1〜5 |
| R-LS | `sbx ls --json` の読み取り: 状態（動いている、止まっている、無い、読めない）、確実に読めたときだけ「無い」と判断、`sbx ls` は 1 回だけ | LS-1〜12 |
| R-WIN | 通信の承認ウィンドウの本文: すべての宛先と警告を、省略せずに出す | WIN-1〜3 |
| R-SOCK | アプリのソケット: 往復、宛先（サンドボックス）は、封筒から、見張りの接続、所有者だけ（0600）、止めると届かない | SOCK-1〜12 |
| R-BR | 橋渡し: アプリが止まっているときの代わりの返事、通知には返事なし、承認待ちが後ろのメッセージを止めない、アプリの復帰・再起動で `list_changed` を出す | BR-1〜13 |
| R-CANCEL | Claude が呼び出しを取り消したら（`notifications/cancelled`）、承認の頼みと、ウィンドウも、取り下げる。別の id、別の型の id、別のサンドボックスには、効かない | CANCEL-1〜7 |
| R-ONE | 二重起動の防止（ロックファイル） | ONE-1〜5 |

## 手動の確認（Mac の画面と、OS との連携）

自動では、確認できません。変更したときに、確認してください。「状況」は、これまでに、確認した記録です（日付）。

| ID | 確認する内容 | 状況 |
|---|---|---|
| M-1 | メニューバーに `sbx` が出る。メニューの「ログイン時に自動起動」で、システム設定のログイン項目に載る。**次のログインで、実際に起動する** | 登録まで確認（2026-12-29）。ログインでの起動は、未確認 |
| M-2 | Claude の頼みが来ると、通知のバナーが出る（おやすみモードでは、出ない）。ウィンドウは、自動では出ない。通知のクリックで、承認ウィンドウが前面に出る。拒否すると、通知が消える | 確認済み（2026-12-29） |
| M-3 | メニューの「許可待ち: …」を押すと、承認ウィンドウが前面に出る。答えると、項目が消える | 確認済み（2026-12-29） |
| M-4 | アイコン: `sbx`、`sbx N`（答え待ち）、`⏱N`（時間切れで取り下げ。メニューを開いて閉じると消える）、`⚠`（エラー。件数と `⏱` は、隠さない） | `⏱`、件数までは確認（2026-12-29）。`⚠` と並べた表示は、未確認 |
| M-5 | 通信の承認ウィンドウ: 10 件の宛先と、ワイルドカードの警告が、スクロールで、すべて見える。許可の時間（15 分、1 時間、8 時間、ずっと）。メッセージ欄。拒否 | スクロール欄は、未確認（今回の変更） |
| M-6 | AWS の承認ウィンドウ: 時間（値、矢印、単位）。不正な入力で、「許可」が押せない。Enter で「許可」。常に許可 | 確認済み（2026-12-29） |
| M-7 | 「AWS の認証情報の付与…」: 付与、停止、「常に許可」の表（時間の変更、取り消し）。**止まっているサンドボックスへの付与は、断られる** | 付与、停止は確認済み。止まっているサンドボックスへの付与の拒否は、未確認（今回の変更） |
| M-8 | 「ブロックされた通信を開く…」: 開いたときと「更新」だけ、取得する。許可と拒否が、sbx に反映される | 一覧と、ボタンの並びは確認済み（2026-12-29）。許可と拒否の反映は、未確認 |
| M-9 | sbx がログアウトされているとき、メニューを開くと `⚠`。Claude への返事に、`sbx login` の案内 | 確認済み（2026-12-17） |
| M-10 | アプリを、二重に起動すると、2 つ目は、「すでに動いています」と出て、終了する。1 つ目は、そのまま使える | 未確認（今回の変更） |
| M-11 | Mac がスリープから起きたとき、スリープ中に過ぎた、付与と許可の期限が、すぐに処理される | 未確認 |
| M-12 | 実機の AWS CLI と SDK（`boto3`、Node）で、プロファイルが使え、鍵の更新が、読み直される | 確認済み（2026-12-08、12-29） |
| M-13 | `.app` の設置（`/Applications`）と、MCP の登録。ツールの名前、説明文、引数、MCP の説明を変えたときは、MCP の付け直し | 確認済み（2026-12-29） |
| M-14 | 実際の Claude Code で、承認を待っている間に、別のツール（ポリシーの一覧など）が、止まらない | 未確認（今回の変更） |
| M-15 | 承認を待つ時間: 既定の 55 秒で、時間切れの文面（拒否ではない）が、Claude に返る。ウィンドウと項目が消え、通知と `⏱` が残る | 確認済み（20 秒の設定で、2026-12-29） |

## 範囲に入っていないもの

- 本物の `sbx`、`aws`、GitHub との通信（偽物で置き換えています）
- AppKit の画面の、見た目と操作（手動の確認）
- Claude Code 側が、MCP の説明を、どの程度、守るか（確認の方法が、ありません）

## 付録: テストの ID と、テストの名前

| ID | テスト | ファイル |
|---|---|---|
| R-AAS-1 | `testEmptyWhenNoFile` | AlwaysAllowStoreTests.swift |
| R-AAS-2 | `testAddAndFind` | AlwaysAllowStoreTests.swift |
| R-AAS-3 | `testAddingSameCombinationDoesNotChangeMinutes` | AlwaysAllowStoreTests.swift |
| R-AAS-4 | `testSetMinutesChangesOnlyThatEntry` | AlwaysAllowStoreTests.swift |
| R-AAS-5 | `testRemove` | AlwaysAllowStoreTests.swift |
| R-AAS-6 | `testPruneRemovesEntriesOfMissingSandboxesAndReturnsThem` | AlwaysAllowStoreTests.swift |
| R-AAS-7 | `testPruneKeepsFileWhenNothingToRemove` | AlwaysAllowStoreTests.swift |
| R-AAS-8 | `testBrokenFileIsNotOverwrittenByLaterSave` | AlwaysAllowStoreTests.swift |
| R-APR-1 | `testEmptyOutputAndNullAndEmptyArrayAreZeroItems` | ApprovalTests.swift |
| R-APR-2 | `testParsesFields` | ApprovalTests.swift |
| R-APR-3 | `testMissingFieldsGetPlaceholders` | ApprovalTests.swift |
| R-APR-4 | `testItemsWithoutIdAreSkipped` | ApprovalTests.swift |
| R-APR-5 | `testInvalidJSONAndWrongShapeThrow` | ApprovalTests.swift |
| R-AWS-1 | `testProfileAndRoleAreRequired` | McpAwsToolTests.swift |
| R-AWS-2 | `testProfileNameIsNeverDefaultedToDefault` | McpAwsToolTests.swift |
| R-AWS-3 | `testProfileNameValidation` | McpAwsToolTests.swift |
| R-AWS-4 | `testUnknownRoleIsRejectedWithTheListOfRoles` | McpAwsToolTests.swift |
| R-AWS-5 | `testRoleIsRejectedWhenConfigIsMissing` | McpAwsToolTests.swift |
| R-AWS-6 | `testValidRequestReachesApprovalWithAllFields` | McpAwsToolTests.swift |
| R-AWS-7 | `testMinutesIsOptional` | McpAwsToolTests.swift |
| R-AWS-8 | `testMinutesMustBeAPositiveInteger` | McpAwsToolTests.swift |
| R-AWS-9 | `testAbsurdlyLargeMinutesAreRejectedBeforeApproval` | McpAwsToolTests.swift |
| R-AWS-10 | `testReasonableLargeMinutesAreAccepted` | McpAwsToolTests.swift |
| R-AWS-11 | `testAnswersAreReturnedAsIs` | McpAwsToolTests.swift |
| R-AWS-12 | `testTimeoutSaysItIsNotADenial` | McpAwsToolTests.swift |
| R-AWS-13 | `testKeyValuesNeverAppearInReplies` | McpAwsToolTests.swift |
| R-BR-1 | `testAppDownGivesFallbackAnswers` | SocketAndBridgeTests.swift |
| R-BR-2 | `testAppDownGivesNoAnswerToNotifications` | SocketAndBridgeTests.swift |
| R-BR-3 | `testForwardsToTheAppAndWritesTheAnswer` | SocketAndBridgeTests.swift |
| R-BR-4 | `testTheBridgesSandboxIsUsedNotOneInTheMessage` | SocketAndBridgeTests.swift |
| R-BR-5 | `testNotificationsToTheAppProduceNoOutput` | SocketAndBridgeTests.swift |
| R-BR-6 | `testEmptyAndBrokenLinesAreIgnored` | SocketAndBridgeTests.swift |
| R-BR-7 | `testAPendingApprovalDoesNotBlockLaterMessages` | SocketAndBridgeTests.swift |
| R-BR-8 | `testTwoApprovalsCanBeWaitedForAtTheSameTime` | SocketAndBridgeTests.swift |
| R-BR-9 | `testNoNotificationWhenTheAppWasAlreadyRunning` | SocketAndBridgeTests.swift |
| R-BR-10 | `testListChangedIsSentWhenTheAppComesBack` | SocketAndBridgeTests.swift |
| R-BR-11 | `testListChangedIsSentWhenTheAppRestartsWithoutTheBridgeRestarting` | SocketAndBridgeTests.swift |
| R-BR-12 | `testStopWatchingEndsTheWatcher` | SocketAndBridgeTests.swift |
| R-BR-13 | `testCancelNotificationThroughTheBridgeWithdrawsTheApproval` | SocketAndBridgeTests.swift |
| R-BRG-1 | `testResponseFromTheMonitorIsReturned` | BridgeAndListerTests.swift |
| R-BRG-2 | `testTimeoutReturnsNilAndCancelsTheRequest` | BridgeAndListerTests.swift |
| R-BRG-3 | `testZeroOrNegativeTimeoutWaitsUntilTheAnswerArrives` | BridgeAndListerTests.swift |
| R-BRG-4 | `testAwsRequestsUseTheAwsMonitor` | BridgeAndListerTests.swift |
| R-BRG-5 | `testNoMonitorMeansNoAnswer` | BridgeAndListerTests.swift |
| R-CANCEL-1 | `testCancelledCallWithdrawsTheApprovalAndReturns` | McpNetworkToolTests.swift |
| R-CANCEL-2 | `testCancelOfAnotherRequestIdDoesNothing` | McpNetworkToolTests.swift |
| R-CANCEL-3 | `testCancelFromAnotherSandboxDoesNothing` | McpNetworkToolTests.swift |
| R-CANCEL-4 | `testStringIdsAreMatchedToo` | McpNetworkToolTests.swift |
| R-CANCEL-5 | `testCancelOfAnAwsRequestWithdrawsIt` | McpNetworkToolTests.swift |
| R-CANCEL-6 | `testCancelWithoutAMatchingCallIsHarmless` | McpNetworkToolTests.swift |
| R-CANCEL-7 | `testAnsweredRequestIsNotCancelledLater` | McpNetworkToolTests.swift |
| R-CFG-1 | `testDefaultsWhenOptionalKeysAreOmitted` | ConfigTests.swift |
| R-CFG-2 | `testExplicitValuesAreUsed` | ConfigTests.swift |
| R-CFG-3 | `testLoadFailsWhenFileIsMissing` | ConfigTests.swift |
| R-CFG-4 | `testLoadFailsOnBrokenJSON` | ConfigTests.swift |
| R-CFG-5 | `testExampleConfigIsValidAndIsCreatedOnlyIfMissing` | ConfigTests.swift |
| R-CFG-6 | `testApprovalTimeoutDefaultIs55Seconds` | ConfigTests.swift |
| R-CFG-7 | `testApprovalTimeoutFromConfigAndZeroMeansWaitForever` | ConfigTests.swift |
| R-CFG-8 | `testLabel` | ConfigTests.swift |
| R-DUR-1 | `testSplitUsesLargestDivisibleUnit` | DurationUnitTests.swift |
| R-DUR-2 | `testLabel` | DurationUnitTests.swift |
| R-DUR-3 | `testMinutesFromValueAndUnit` | DurationUnitTests.swift |
| R-DUR-4 | `testMinutesRejectsZeroNegativeAndOverflow` | DurationUnitTests.swift |
| R-DUR-5 | `testTitles` | DurationUnitTests.swift |
| R-ENV-1 | `testProfileNameValidation` | SandboxEnvTests.swift |
| R-ENV-2 | `testCredentialJSONHasAwsCredentialProcessShape` | SandboxEnvTests.swift |
| R-ENV-3 | `testWriteCreatesJsonAndConfigBlock` | SandboxEnvTests.swift |
| R-ENV-4 | `testWriteWithoutRegionWritesNoRegionLine` | SandboxEnvTests.swift |
| R-ENV-5 | `testDefaultProfileUsesDefaultHeader` | SandboxEnvTests.swift |
| R-ENV-6 | `testJsonIsOwnerOnlyAndDirectoryIs700` | SandboxEnvTests.swift |
| R-ENV-7 | `testOtherSettingsInConfigAreKept` | SandboxEnvTests.swift |
| R-ENV-8 | `testRewritingReplacesOnlyOwnBlock` | SandboxEnvTests.swift |
| R-ENV-9 | `testSeveralProfilesCoexist` | SandboxEnvTests.swift |
| R-ENV-10 | `testForeignProfileWithSameNameIsNotOverwritten` | SandboxEnvTests.swift |
| R-ENV-11 | `testWriteProfileRejectsInvalidNameWithoutRunningAnything` | SandboxEnvTests.swift |
| R-ENV-12 | `testWriteProfileSendsKeyViaStdinNotCommandLine` | SandboxEnvTests.swift |
| R-ENV-13 | `testWriteProfileReportsFailure` | SandboxEnvTests.swift |
| R-ENV-14 | `testRemoveDeletesJsonAndOwnBlockOnly` | SandboxEnvTests.swift |
| R-ENV-15 | `testRemoveWorksWhenNothingExists` | SandboxEnvTests.swift |
| R-ENV-16 | `testRemoveKeepsUserContentAroundTheBlock` | SandboxEnvTests.swift |
| R-ENV-17 | `testRemoveDoesNotEatTheRestOfTheFileWhenEndMarkerIsMissing` | SandboxEnvTests.swift |
| R-ENV-18 | `testWriteDoesNotEatTheRestOfTheFileWhenEndMarkerIsMissing` | SandboxEnvTests.swift |
| R-ENV-19 | `testRemoveProfileIgnoresInvalidNameAndUsesNonInteractiveExec` | SandboxEnvTests.swift |
| R-ENV-20 | `testRemoveProfileReportsFailure` | SandboxEnvTests.swift |
| R-EXP-1 | `testRulesAreLoadedFromDiskAtInit` | NetworkGrantTests.swift |
| R-EXP-2 | `testExpiredRuleIsRemovedAtStartWithForce` | NetworkGrantTests.swift |
| R-EXP-3 | `testFutureRuleIsNotRemoved` | NetworkGrantTests.swift |
| R-EXP-4 | `testTimerFiresAtTheExpiryTimeWithoutPolling` | NetworkGrantTests.swift |
| R-EXP-5 | `testMostUrgentRuleIsHandledFirstThenTheNext` | NetworkGrantTests.swift |
| R-EXP-6 | `testHandleWakeRemovesRulesThatExpiredWhileAsleep` | NetworkGrantTests.swift |
| R-EXP-7 | `testRuleAlreadyGoneIsDroppedFromTheRecord` | NetworkGrantTests.swift |
| R-EXP-8 | `testFailureKeepsTheRecordReportsAnErrorAndRetries` | NetworkGrantTests.swift |
| R-EXP-9 | `testRuleOfDeletedSandboxIsDropped` | NetworkGrantTests.swift |
| R-EXP-10 | `testSameRuleIsNotRemovedTwiceAtTheSameTime` | NetworkGrantTests.swift |
| R-EXP-11 | `testBrokenRecordFileIsTreatedAsEmpty` | NetworkGrantTests.swift |
| R-EXP-12 | `testBrokenRecordFileIsKeptAside` | NetworkGrantTests.swift |
| R-GRANT-N1 | `testPermanentGrantUsesAllowAndRecordsNothing` | NetworkGrantTests.swift |
| R-GRANT-N2 | `testTimedGrantRecordsTheNewRuleIdWithExpiry` | NetworkGrantTests.swift |
| R-GRANT-N3 | `testRulesThatExistedBeforeAreNotRecorded` | NetworkGrantTests.swift |
| R-GRANT-N4 | `testHttpScopeUsesMethodAndPath` | NetworkGrantTests.swift |
| R-GRANT-N5 | `testExistingPendingApprovalIsAnsweredInsteadOfAddingARule` | NetworkGrantTests.swift |
| R-GRANT-N6 | `testPendingOfAnotherSandboxIsNotAnswered` | NetworkGrantTests.swift |
| R-GRANT-N7 | `testScopedTargetAddsARuleEvenIfAPendingApprovalExists` | NetworkGrantTests.swift |
| R-GRANT-N8 | `testFailureMessageNamesTheTargetAndReason` | NetworkGrantTests.swift |
| R-GRANT-N9 | `testFailingToListRuleIdsIsAnError` | NetworkGrantTests.swift |
| R-GRANT-N10 | `testTimedGrantWithoutANewIdSaysTheGrantIsPermanent` | NetworkGrantTests.swift |
| R-GRANT-N11 | `testPartialFailureDoesNotLeaveEarlierRulesBehind` | NetworkGrantTests.swift |
| R-GRANT-N12 | `testPartialFailureAlsoRollsBackPermanentGrants` | NetworkGrantTests.swift |
| R-GRANT-N13 | `testRollbackDoesNotRemoveRulesThatExistedBefore` | NetworkGrantTests.swift |
| R-GRANT-N14 | `testConcurrentGrantsRecordOnlyTheirOwnRules` | NetworkGrantTests.swift |
| R-GRANT-N15 | `testGrantRecordsRulesToDiskAndCallsCompletionOnMain` | NetworkGrantTests.swift |
| R-GRANT-N16 | `testGrantFailureCallsCompletionWithErrorAndRecordsNothing` | NetworkGrantTests.swift |
| R-GRANT-N17 | `testRollbackThatFailsIsRecordedForRetry` | NetworkGrantTests.swift |
| R-GRANT-N18 | `testRollbackThatCannotListRulesTellsTheUser` | NetworkGrantTests.swift |
| R-GRANT-N19 | `testRollbackRetriesListingBeforeGivingUp` | NetworkGrantTests.swift |
| R-KEY-1 | `testAssumeRoleCommand` | GrantManagerTests.swift |
| R-KEY-2 | `testCallerProfileIsPassedWhenConfigured` | GrantManagerTests.swift |
| R-KEY-3 | `testSessionNameIsSanitized` | GrantManagerTests.swift |
| R-KEY-4 | `testDurationIsTheRolesDurationWhenGrantIsLongEnough` | GrantManagerTests.swift |
| R-KEY-5 | `testDurationIsCutToRemainingGrantTimeButNotBelow900` | GrantManagerTests.swift |
| R-KEY-6 | `testDefaultRoleDurationIs3600` | GrantManagerTests.swift |
| R-KEY-7 | `testHugeRemainingTimeDoesNotCrash` | GrantManagerTests.swift |
| R-KEY-8 | `testNaNRemainingTimeDoesNotCrash` | GrantManagerTests.swift |
| R-KEY-9 | `testParsesCredentialsAndFractionalExpiration` | GrantManagerTests.swift |
| R-KEY-10 | `testAssumeRoleFailureIsAnErrorWithTheReason` | GrantManagerTests.swift |
| R-KEY-11 | `testUnreadableOutputIsAnError` | GrantManagerTests.swift |
| R-LIFE-1 | `testGrantWritesProfileKeepsRecordAndSchedulesRenewal` | GrantLifecycleTests.swift |
| R-LIFE-2 | `testRecordFileNeverContainsKeyValues` | GrantLifecycleTests.swift |
| R-LIFE-3 | `testGrantUntilMatchesRequestedMinutes` | GrantLifecycleTests.swift |
| R-LIFE-4 | `testAssumeRoleFailureLeavesNoRecordAndNoWrite` | GrantLifecycleTests.swift |
| R-LIFE-5 | `testWriteFailureLeavesNoRecord` | GrantLifecycleTests.swift |
| R-LIFE-6 | `testSeveralProfilesInOneSandbox` | GrantLifecycleTests.swift |
| R-LIFE-7 | `testSameProfileWithAnotherRoleReplacesTheRole` | GrantLifecycleTests.swift |
| R-LIFE-8 | `testGrantsOfOtherSandboxesAreNotMixed` | GrantLifecycleTests.swift |
| R-LIFE-9 | `testStopOfRunningSandboxRemovesTheProfileAndTheRecord` | GrantLifecycleTests.swift |
| R-LIFE-10 | `testStopOfStoppedSandboxDoesNotStartItAndKeepsACleanupRecord` | GrantLifecycleTests.swift |
| R-LIFE-11 | `testStopOfMissingSandboxJustDropsTheRecord` | GrantLifecycleTests.swift |
| R-LIFE-12 | `testStopFailureKeepsACleanupRecordAndReportsTheError` | GrantLifecycleTests.swift |
| R-LIFE-13 | `testStopWithUnreadableSandboxListKeepsACleanupRecord` | GrantLifecycleTests.swift |
| R-LIFE-14 | `testPendingCleanupRunsWhenTheSandboxBecomesActive` | GrantLifecycleTests.swift |
| R-LIFE-15 | `testPendingCleanupOfOtherSandboxesIsNotTouched` | GrantLifecycleTests.swift |
| R-LIFE-16 | `testCleanupSkipsAProfileThatHasBeenGrantedAgain` | GrantLifecycleTests.swift |
| R-LIFE-17 | `testCleanupFailureKeepsTheRecordForNextTime` | GrantLifecycleTests.swift |
| R-LIFE-18 | `testStartResumesValidGrantsAndQueuesExpiredOnesWithoutTouchingSandboxes` | GrantLifecycleTests.swift |
| R-LIFE-19 | `testStartDropsRecordsOfSandboxesThatNoLongerExist` | GrantLifecycleTests.swift |
| R-LIFE-20 | `testStartKeepsRecordsWhenTheSandboxListCannotBeRead` | GrantLifecycleTests.swift |
| R-LIFE-21 | `testBrokenRecordFileIsIgnored` | GrantLifecycleTests.swift |
| R-LIFE-22 | `testGrantEndsAtItsTimeWithoutPolling` | GrantLifecycleTests.swift |
| R-LIFE-23 | `testHandleWakeEndsGrantsThatExpiredWhileAsleep` | GrantLifecycleTests.swift |
| R-LIFE-24 | `testKeyIsRenewedBeforeExpiry` | GrantLifecycleTests.swift |
| R-LIFE-25 | `testRenewalMarginIsOneThirdOfKeyLifetimeBetween120And600` | GrantLifecycleTests.swift |
| R-LIFE-26 | `testKeyWithEnoughTimeLeftIsNotRenewed` | GrantLifecycleTests.swift |
| R-LIFE-27 | `testRenewalOfStoppedSandboxWaitsAndResumesWhenActive` | GrantLifecycleTests.swift |
| R-LIFE-28 | `testRenewalOfMissingSandboxDropsTheRecord` | GrantLifecycleTests.swift |
| R-LIFE-29 | `testRenewalFailureReportsAnErrorAndKeepsTheGrant` | GrantLifecycleTests.swift |
| R-LIFE-30 | `testRenewalIsNotParkedForeverWhenTheSandboxListIsTemporarilyUnreadable` | GrantLifecycleTests.swift |
| R-LIFE-31 | `testStopDuringRenewalIsNotUndoneByTheRenewal` | GrantLifecycleTests.swift |
| R-LIFE-32 | `testRoleChangeDuringRenewalIsNotOverwrittenByTheOldRole` | GrantLifecycleTests.swift |
| R-LIFE-33 | `testRenewalIsNotStartedTwiceForTheSameProfile` | GrantLifecycleTests.swift |
| R-LIFE-34 | `testBrokenRecordFileIsKeptAsideNotOverwritten` | GrantLifecycleTests.swift |
| R-LIFE-35 | `testGrantToAStoppedSandboxIsRefusedWithoutTouchingIt` | GrantLifecycleTests.swift |
| R-LIFE-36 | `testGrantToAMissingSandboxIsRefused` | GrantLifecycleTests.swift |
| R-LIFE-37 | `testGrantIsRefusedWhenTheSandboxStateCannotBeRead` | GrantLifecycleTests.swift |
| R-LOGIN-1 | `testDetectsSignedOut` | ShellTests.swift |
| R-LOGIN-2 | `testClaudeTextReplacesReasonOnlyWhenSignedOut` | ShellTests.swift |
| R-LOGIN-3 | `testMessagesTellToRunSbxLoginAndNotToRetry` | ShellTests.swift |
| R-LS-1 | `testStateRunningStoppedMissing` | BridgeAndListerTests.swift |
| R-LS-2 | `testStatusIsCaseInsensitiveAndAnythingButRunningIsNotRunning` | BridgeAndListerTests.swift |
| R-LS-3 | `testUnknownWhenStatusFieldIsMissingOrListUnreadable` | BridgeAndListerTests.swift |
| R-LS-4 | `testExistingNamesIsNilUnlessReadReliably` | BridgeAndListerTests.swift |
| R-LS-5 | `testEmptyListMeansNoSandboxes` | BridgeAndListerTests.swift |
| R-LS-6 | `testIsGoneOnlyWhenListIsReadableAndLacksTheName` | BridgeAndListerTests.swift |
| R-LS-7 | `testListReadsNameAndWorkspace` | BridgeAndListerTests.swift |
| R-LS-8 | `testListThrowsOnFailure` | BridgeAndListerTests.swift |
| R-LS-9 | `testListAcceptsObjectWrappingAnArray` | BridgeAndListerTests.swift |
| R-LS-10 | `testSnapshotRunsSbxLsOnlyOnce` | BridgeAndListerTests.swift |
| R-LS-11 | `testSnapshotExistingIsNilWhenAnItemHasNoName` | BridgeAndListerTests.swift |
| R-LS-12 | `testSnapshotOfEmptyOutputIsEmptyAndReliable` | BridgeAndListerTests.swift |
| R-MCP-1 | `testInitializeEchoesProtocolVersionAndAdvertisesTools` | McpProtocolTests.swift |
| R-MCP-2 | `testInitializeUsesDefaultVersionWhenMissing` | McpProtocolTests.swift |
| R-MCP-3 | `testInstructionsMentionSandboxAndAllSections` | McpProtocolTests.swift |
| R-MCP-4 | `testInstructionsFitWithinClaudeCodeLimit` | McpProtocolTests.swift |
| R-MCP-5 | `testPingReturnsEmptyResult` | McpProtocolTests.swift |
| R-MCP-6 | `testToolsListHasExactlyFourTools` | McpProtocolTests.swift |
| R-MCP-7 | `testNoToolTakesASandboxArgument` | McpProtocolTests.swift |
| R-MCP-8 | `testAwsToolSchema` | McpProtocolTests.swift |
| R-MCP-9 | `testNetworkToolSchema` | McpProtocolTests.swift |
| R-MCP-10 | `testAwsToolDoesNotAdvertiseEmptyRoleEnumWhenConfigIsMissing` | McpProtocolTests.swift |
| R-MCP-11 | `testUnknownToolIsAnError` | McpProtocolTests.swift |
| R-MCP-12 | `testUnknownMethodWithIdIsAnError` | McpProtocolTests.swift |
| R-MCP-13 | `testNotificationsGetNoReply` | McpProtocolTests.swift |
| R-MCP-14 | `testMessageWithoutMethodIsIgnored` | McpProtocolTests.swift |
| R-MCP-15 | `testReplyIdIsTheRequestId` | McpProtocolTests.swift |
| R-NET-1 | `testPortDefaultsTo443` | McpNetworkToolTests.swift |
| R-NET-2 | `testExplicitPortIsKept` | McpNetworkToolTests.swift |
| R-NET-3 | `testInvalidPortsAreRejected` | McpNetworkToolTests.swift |
| R-NET-4 | `testWildcardsAreAcceptedOnlyWithTwoOrMoreLevels` | McpNetworkToolTests.swift |
| R-NET-5 | `testMalformedHostsAreRejected` | McpNetworkToolTests.swift |
| R-NET-6 | `testHostWithTrailingNewlineIsRejected` | McpNetworkToolTests.swift |
| R-NET-7 | `testMethodIsUppercasedAndValidated` | McpNetworkToolTests.swift |
| R-NET-8 | `testEmptyMethodAndPathMeanUnspecified` | McpNetworkToolTests.swift |
| R-NET-9 | `testPathValidation` | McpNetworkToolTests.swift |
| R-NET-10 | `testPathWithTrailingNewlineIsRejected` | McpNetworkToolTests.swift |
| R-NET-11 | `testTargetsCountLimits` | McpNetworkToolTests.swift |
| R-NET-12 | `testDuplicateTargetsAreMerged` | McpNetworkToolTests.swift |
| R-NET-13 | `testLegacyHostsFormIsStillAccepted` | McpNetworkToolTests.swift |
| R-NET-14 | `testMissingTargetsIsAnError` | McpNetworkToolTests.swift |
| R-NET-15 | `testRequestCarriesTheSandboxFromTheBridgeNotFromArguments` | McpNetworkToolTests.swift |
| R-NET-16 | `testAllowedAndDeniedAnswersAreReturnedAsIs` | McpNetworkToolTests.swift |
| R-NET-17 | `testTimeoutSaysItIsNotADenialAndCancelsTheRequest` | McpNetworkToolTests.swift |
| R-NT-1 | `testLabelAndScope` | ApprovalTests.swift |
| R-NT-2 | `testWildcardWarnings` | ApprovalTests.swift |
| R-ONE-1 | `testOnlyOneInstanceCanHoldTheLock` | SocketAndBridgeTests.swift |
| R-ONE-2 | `testLockIsReleasedWhenTheHolderGoesAway` | SocketAndBridgeTests.swift |
| R-ONE-3 | `testDifferentDirectoriesAreIndependent` | SocketAndBridgeTests.swift |
| R-ONE-4 | `testDirectoryIsCreatedWhenMissing` | SocketAndBridgeTests.swift |
| R-ONE-5 | `testSeparateProcessCannotTakeTheLock` | SocketAndBridgeTests.swift |
| R-POL-1 | `testListsOnlyThisSandboxesApprovals` | McpNetworkToolTests.swift |
| R-POL-2 | `testMultilineDetailIsJoined` | McpNetworkToolTests.swift |
| R-POL-3 | `testEmptyMessage` | McpNetworkToolTests.swift |
| R-POL-4 | `testCommandFailureIsAnError` | McpNetworkToolTests.swift |
| R-POL-5 | `testSignedOutGivesTheSignInGuidance` | McpNetworkToolTests.swift |
| R-POL-6 | `testBrokenJSONIsAnError` | McpNetworkToolTests.swift |
| R-POL-7 | `testPolicyStatusRunsForThisSandboxOnly` | McpNetworkToolTests.swift |
| R-POL-8 | `testPolicyStatusFailure` | McpNetworkToolTests.swift |
| R-SH-1 | `testQuoteWrapsInSingleQuotes` | ShellTests.swift |
| R-SH-2 | `testQuoteEscapesSingleQuoteSoShellSeesOriginal` | ShellTests.swift |
| R-SH-3 | `testRunCapturesStdoutStderrAndStatus` | ShellTests.swift |
| R-SH-4 | `testRunPassesInputToStdin` | ShellTests.swift |
| R-SH-5 | `testRunWithoutInputGivesEmptyStdin` | ShellTests.swift |
| R-SH-6 | `testRunnerOverrideIsUsedInsteadOfRealExecution` | ShellTests.swift |
| R-SH-7 | `testRunDoesNotDeadlockOnLargeStderr` | ShellTests.swift |
| R-SH-8 | `testRunDoesNotDeadlockOnLargeStdoutAndStderr` | ShellTests.swift |
| R-SH-9 | `testRunReportsLaunchFailure` | ShellTests.swift |
| R-SH-10 | `testRunStopsACommandThatNeverFinishes` | ShellTests.swift |
| R-SH-11 | `testFastCommandsAreNotAffectedByTheTimeout` | ShellTests.swift |
| R-SOCK-1 | `testPingRoundTrip` | SocketAndBridgeTests.swift |
| R-SOCK-2 | `testNotificationsGetAnEmptyEnvelope` | SocketAndBridgeTests.swift |
| R-SOCK-3 | `testGarbageAndIncompleteEnvelopesGetNoAnswer` | SocketAndBridgeTests.swift |
| R-SOCK-4 | `testTheSandboxComesFromTheEnvelopeAndIsolatesTheAnswer` | SocketAndBridgeTests.swift |
| R-SOCK-5 | `testSandboxActiveIsReportedOnEveryCall` | SocketAndBridgeTests.swift |
| R-SOCK-6 | `testWatchReturnsStartTimeAndStaysOpenUntilTheAppStops` | SocketAndBridgeTests.swift |
| R-SOCK-7 | `testStopMakesTheAppUnreachable` | SocketAndBridgeTests.swift |
| R-SOCK-8 | `testSocketFileIsOwnerOnly` | SocketAndBridgeTests.swift |
| R-SOCK-9 | `testStaleSocketFileFromAPreviousRunIsReplaced` | SocketAndBridgeTests.swift |
| R-SOCK-10 | `testLineHelpersRoundTrip` | SocketAndBridgeTests.swift |
| R-SOCK-11 | `testTooLongPathIsRefusedInsteadOfCrashing` | SocketAndBridgeTests.swift |
| R-SOCK-12 | `testNoAppMeansNoConnection` | SocketAndBridgeTests.swift |
| R-WIN-1 | `testAllTargetsAndWarningsAreIncludedEvenAtTheMaximum` | McpProtocolTests.swift |
| R-WIN-2 | `testCountAndSandboxAreShown` | McpProtocolTests.swift |
| R-WIN-3 | `testPlainHostsHaveNoWarning` | McpProtocolTests.swift |
