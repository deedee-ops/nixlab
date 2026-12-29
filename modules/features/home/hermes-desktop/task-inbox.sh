# shellcheck shell=bash
# One-line prompt whose text goes to a chat of a Hermes agent; the agent's reply comes back as a notification.
export SSH_AUTH_SOCK="${SSH_AUTH_SOCK:-$XDG_RUNTIME_DIR/$AGENT_SOCKET}"

escape() {
  local s="$1"
  # quoted: a bare & in the replacement is the matched text
  s="${s//&/"&amp;"}"
  s="${s//</"&lt;"}"
  printf '%s' "${s//>/"&gt;"}"
}

notify() {
  notify-send --app-name=Hermes --icon=hermes-desktop "$@"
}

# nothing typed, Esc and a lost focus all end it
ask() {
  vicinae dmenu --navigation-title "Task inbox" --placeholder "New task" --no-section --no-footer \
    --width 770 --height 64 --query "$1" </dev/null 2>"$errors"
}

errors="$(mktemp)"
trap 'rm -f "$errors"' EXIT
exec 9>"$XDG_RUNTIME_DIR/hermes-task-inbox.lock"

text=""
while text="$(ask "$text")" && [ -n "${text//[[:space:]]/}" ]; do
  # one at a time: a message must not reach the chat while the agent still files the previous one
  flock 9
  status=0
  # the remote shell parses the command, the text only ever travels through stdin
  reply="$(printf '%s' "$text" | timeout 300 ssh -o BatchMode=yes -o ConnectTimeout=10 "$HERMES_HOST" \
    "hermes -p '$HERMES_AGENT' chat -Q -c '$HERMES_CHAT' --query-file -" 2>"$errors" 9>&-)" || status=$?
  flock -u 9

  if [ "$status" -eq 0 ]; then
    notify "Task inbox" "$(escape "${reply:-Sent: $text}")"
    exit 0
  fi

  case "$status" in
    3) reason="The chat needs you, open it in Hermes. The task may already be queued there." ;;
    124) reason="No reply within 5 minutes. The task may still get filed, check the chat first." ;;
    *) reason="$(grep -v '^Session: ' "$errors" | tail -n 3 || true)" ;;
  esac
  # waits until the notification is closed; the prompt opens again with the text in it
  action="$(notify --urgency=critical --action=edit="Edit and resend" "Task not confirmed" \
    "$(escape "$text"$'\n\n'"${reason:-exit code $status}")")"
  [ "$action" = edit ] || exit 1
done

# vicinae itself failed; closing the prompt prints nothing
if [ -s "$errors" ] && [ -z "$text" ]; then
  notify --urgency=critical "Task inbox" "$(escape "$(<"$errors")")"
  exit 1
fi
