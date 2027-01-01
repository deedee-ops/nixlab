# shellcheck shell=bash
[ "${SSH_ASKPASS_PROMPT:-}" = none ] || exit 1
prompt="$1"

# argv of a process, one line, without nix wrapper noise
cmdline() {
  local args=()
  mapfile -d '' -t args <"/proc/$1/cmdline"
  [ "${#args[@]}" -gt 0 ] || return 1
  local name="${args[0]##*/}"
  name="${name#-}"
  name="${name#.}"
  args[0]="${name%-wrapped}"
  local line="${args[*]}"
  line="${line// -F $SSH_CONFIG/}"
  line="${line// -o SendEnv=GIT_PROTOCOL/}"
  line="${line//$'\n'/ }"
  [ "${#line}" -le 80 ] || line="${line:0:79}…"
  printf '%s' "$line"
}

# The agent doesn't say who asked, but the client stays connected to its socket while it waits for the signature.
clients() {
  local sockets
  sockets="$(ss -xpH)"
  awk -v path="$XDG_RUNTIME_DIR/$AGENT_SOCKET" '
    NR == FNR { if ($5 == path) peer[$8] = 1; next }
    $6 in peer
  ' <(printf '%s\n' "$sockets") <(printf '%s\n' "$sockets") |
    while read -r line; do
      # a forked child may share the connection, the oldest process is the one that opened it
      grep -o 'pid=[0-9]*' <<<"$line" | cut -d= -f2 | sort -n | head -n1
    done
}

# summary: the command the user ran; body: where, and how it got to the agent
describe() {
  local pid="$1" client line name cwd chain="" origin="" outer=""
  client="$(cmdline "$pid")"
  cwd="$(readlink "/proc/$pid/cwd")"
  while [ "$pid" -gt 1 ]; do
    line="$(cmdline "$pid")" || break
    name="${line%% *}"
    [ "$name" != systemd ] || break
    chain="$name${chain:+ › $chain}"
    case "$line" in
      # a shell running a command, or the terminal: what is above did not ask for this
      zsh | bash | fish | "zsh -"* | "bash -"* | "sh -"* | kitty* | zellij*) outer=1 ;;
    esac
    if [ -z "$outer" ]; then
      origin="$line"
      cwd="$(readlink "/proc/$pid/cwd" || printf '%s' "$cwd")"
    fi
    pid="$(awk '$1 == "PPid:" { print $2 }' "/proc/$pid/status")"
  done
  printf '%s\n' "${origin:-$client}"
  [ "$client" = "$origin" ] || printf '%s\n' "$client"
  printf 'in %s\nvia %s\n' "${cwd/#$HOME/\~}" "$chain"
}

summary="Touch the security key"
body=""
for pid in $(clients || true); do
  info="$(describe "$pid" || true)"
  [ -n "$info" ] || continue
  body="$body${body:+$'\n\n'}$info"
done
# e.g. a root process (sudo), whose sockets are not ours to look into
body="${body:-unknown requester
$prompt}"
# quoted: a bare & in the replacement is the matched text
body="${body//&/"&amp;"}"
body="${body//</"&lt;"}"
body="${body//>/"&gt;"}"

id="$(notify-send --print-id --app-name=ssh --icon=dialog-password --urgency=critical "$summary" "$body")" || true
close() {
  kill "${sleeper:-}" 2>/dev/null || true
  gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications \
    --method org.freedesktop.Notifications.CloseNotification "$id" >/dev/null || true
  exit 0
}
trap close TERM INT
sleep 60 &
sleeper=$!
wait
# The security key gives up waiting for a touch long before this, so it hangs. The agent has no timeout and serves
# nobody else meanwhile: without the helper it fails this one signature and goes on.
pkill -P "$PPID" -x ssh-sk-helper || true
close
