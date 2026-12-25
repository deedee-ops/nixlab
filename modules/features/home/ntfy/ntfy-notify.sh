# shellcheck shell=bash
# Desktop notifications for one ntfy topic. `ntfy subscribe` loses everything sent while it is
# disconnected; this resumes from the last seen message, so alerts sent during suspend still show up.
#
# since=<id> also returns other messages from that id's second, so remember recent ids to skip repeats.
seen_file="$STATE_DIRECTORY/seen-ids"
touch "$seen_file"

handle() {
  local line id title message priority urgency expire
  while IFS= read -r line; do
    [ "$(jq -r .event <<<"$line")" = message ] || continue
    id=$(jq -r .id <<<"$line")
    if grep -qxF -- "$id" "$seen_file"; then continue; fi
    title=$(jq -r '.title // .topic' <<<"$line")
    message=$(jq -r '.message // ""' <<<"$line")
    priority=$(jq -r '.priority // 3' <<<"$line")
    urgency=normal
    expire=-1 # the notification daemon's default
    # 0: stays on screen until dismissed
    if [ "$priority" -ge 4 ]; then urgency=critical expire=0; fi
    if [ "$priority" -le 2 ]; then urgency=low; fi
    notify-send --app-name=ntfy --urgency="$urgency" --expire-time="$expire" -- "$title" "$message"
    { tail -n 199 "$seen_file"; printf '%s\n' "$id"; } >"$seen_file.new"
    mv "$seen_file.new" "$seen_file"
  done
}

while true; do
  since=$(tail -n 1 "$seen_file")
  # the server sends a keepalive every 45 s: two minutes of silence means a dead connection (resume, roaming).
  # The token goes through a config file to stay out of the process list.
  curl --silent --show-error --fail --no-buffer --connect-timeout 10 --speed-limit 1 --speed-time 120 \
    --config <(printf 'header = "Authorization: Bearer %s"\n' "$(<"$NTFY_TOKEN_FILE")") \
    "$NTFY_URL/json?since=${since:-all}" | handle || true
  sleep 10
done
