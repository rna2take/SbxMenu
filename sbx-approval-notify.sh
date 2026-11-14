#!/bin/bash
# sbx の承認待ちを監視し、macOS のダイアログでリアルタイムに応答する（ホストの Mac で実行）
#
# - 承認待ち 1 件につきダイアログ 1 つ。押した応答はその 1 件にだけ適用する
# - 承認待ちごとに別々のダイアログを出す（1 件の確認待ちが他を止めない）
# - ボタン: 拒否 / 許可。許可はそのサンドボックスの、その接続先（ホスト名:ポート）にだけ効く
# - 承認の結果と、今のポリシー一覧を共有フォルダに書き出す（サンドボックス内の Claude が読む）
#
# 使い方:
#   ./sbx-approval-notify.sh                                        # 前面で実行（Ctrl+C で終了）
#   nohup ./sbx-approval-notify.sh > sbx-approval.log 2>&1 &        # 裏で実行
#   pkill -f sbx-approval-notify.sh                                 # 停止

INTERVAL=3              # 承認待ちを確認する間隔（秒）
POLICY_REFRESH=60       # ポリシー一覧を書き出し直す間隔（秒）

# 書き出し先。サンドボックスと共有されているフォルダにする（初期値: このスクリプトがあるフォルダ）
SHARE_DIR="$(cd "$(dirname "$0")" && pwd)"
APPROVALS_FILE="$SHARE_DIR/sbx-approvals.log"   # 承認の結果（1 行 1 件、追記）
POLICY_FILE="$SHARE_DIR/sbx-policy.txt"         # 今のポリシー一覧（毎回上書き）

log() { echo "$(date '+%H:%M:%S') $*"; }

# 承認の結果を 1 行追記する。列はタブ区切り: 日時 / サンドボックス / 接続先 / 結果
record() {
  # $1: サンドボックス  $2: 接続先  $3: 結果（pending / allow / dismiss / no-response / failed）
  printf '%s\t%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" "$2" "$3" >> "$APPROVALS_FILE"
}

# 今のポリシー一覧を書き出す。書きかけのファイルを読まれないよう、一時ファイルに書いてから置き換える
write_policy() {
  local tmp
  tmp=$(mktemp "$SHARE_DIR/.sbx-policy.XXXXXX") || return
  {
    echo "# 更新日時: $(date '+%Y-%m-%d %H:%M:%S')（sbx-approval-notify.sh が書き出し）"
    echo
    sbx policy ls --wide 2>&1
  } > "$tmp"
  mv "$tmp" "$POLICY_FILE"
}

BUTTON_DENY="拒否"
BUTTON_ALLOW="許可"

ask_dialog() {
  # $1: 表示テキスト  → 押されたボタン名
  # ボタンが押されるまで待つ。タイムアウトでエラーになった場合は、同じダイアログを出し直す
  osascript - "$1" "$BUTTON_DENY" "$BUTTON_ALLOW" 2>/dev/null <<'APPLESCRIPT'
on run argv
  repeat
    try
      activate
      set r to display dialog (item 1 of argv) buttons {item 2 of argv, item 3 of argv} default button (item 3 of argv) with title "sbx 通信承認"
      return button returned of r
    on error number errNum
      if errNum is not -1712 then return ""
    end try
  end repeat
end run
APPLESCRIPT
}

handle() {
  # $1: 承認待ち ID  $2: サンドボックス  $3: 接続先（host:port）
  id="$1"; sb="$2"; target="$3"

  record "$sb" "$target" pending

  answer=$(ask_dialog "サンドボックス: $sb
接続先: $target")

  if [ "$answer" = "$BUTTON_DENY" ]; then
    # 承認待ちを閉じる。ルールは作られない
    respond "$id" "$sb" "$target" dismiss

  elif [ "$answer" = "$BUTTON_ALLOW" ]; then
    # sbx がこのサンドボックスに「ホスト名:ポート」の許可ルールを作る
    respond "$id" "$sb" "$target" allow

  else
    log "応答なし: $sb → $target（承認待ちは残っています）"
    record "$sb" "$target" no-response
    return
  fi

  write_policy
}

respond() {
  # $1: 承認待ち ID  $2: サンドボックス  $3: 接続先  $4: 応答（allow / dismiss）
  if sbx policy approval respond "$1" --option "$4" >/dev/null 2>&1; then
    log "$4: $2 → $3"
    record "$2" "$3" "$4"
  else
    log "応答失敗: $2 → $3（既に他で応答済みの可能性）"
    record "$2" "$3" failed
  fi
}

# ダイアログを出した承認待ちの ID（一覧から消えたら、この記録からも消す）
shown_ids=()

was_shown() {
  local x
  for x in "${shown_ids[@]}"; do
    [ "$x" = "$1" ] && return 0
  done
  return 1
}

log "sbx 承認待ちを監視中...（Ctrl+C で終了）"
log "書き出し先: $APPROVALS_FILE / $POLICY_FILE"
write_policy
last_policy_write=$SECONDS

while true; do
  # 承認待ちの一覧を取得（1行 = 「ID サンドボックス 接続先 …」。見出しの行は除く）
  pending_list=$(sbx policy approval ls 2>/dev/null | awk 'NR>1 && NF>=3')

  still_pending=()
  while read -r id sb target _; do
    [ -z "$id" ] && continue
    if ! was_shown "$id"; then
      log "新しい承認待ち: $sb → $target"
      handle "$id" "$sb" "$target" &
    fi
    still_pending+=("$id")
  done <<< "$pending_list"

  # 今も一覧にある ID だけを記録に残す。応答済みで一覧から消えた ID は記録から消えるので、
  # 同じ ID の承認待ちがまた来たときは、改めてダイアログを出す
  shown_ids=("${still_pending[@]}")

  # ターミナルで手動でルールを変えた場合にも追いつくよう、一定間隔でポリシー一覧を書き出し直す
  if [ $((SECONDS - last_policy_write)) -ge "$POLICY_REFRESH" ]; then
    write_policy
    last_policy_write=$SECONDS
  fi

  sleep "$INTERVAL"
done
