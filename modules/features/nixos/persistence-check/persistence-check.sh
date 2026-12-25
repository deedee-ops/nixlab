# shellcheck shell=bash
# Reports files that start code in the user's session but don't come from the deployed home-manager generation.
# Everything under $home is attacker-controlled here: only list and resolve paths, never read or run anything.
home=$(realpath -- "$(getent passwd "$CHECK_USER" | cut -d: -f6)")
uid=$(id -u "$CHECK_USER")
runtime="/run/user/$uid"

# every file below these is loaded by name, so all of them have to be managed
directories=(
  "$home/.config/autostart"
  "$home/.config/environment.d"
  "$home/.config/systemd/user"
  "$home/.config/systemd/user.control"
  "$home/.local/share/dbus-1/services"
  "$home/.local/share/systemd/user"
  "$runtime/dbus-1/services"
  "$runtime/systemd/user"
  "$runtime/systemd/user.control"
)
files=(
  "$home/.bash_login"
  "$home/.bash_profile"
  "$home/.bashrc"
  "$home/.config/niri/config.kdl"
  "$home/.config/ssh/config"
  "$home/.profile"
  "$home/.ssh/authorized_keys"
  "$home/.ssh/authorized_keys2"
  "$home/.ssh/config"
  "$home/.ssh/rc"
)
# zsh prefers a newer compiled .zwc over the file itself
for dir in "$home" "$home/.config/zsh"; do
  for name in .zshenv .zprofile .zshrc .zlogin .zlogout; do
    files+=("$dir/$name" "$dir/$name.zwc")
  done
done

is_allowed() {
  local pattern
  while IFS= read -r pattern; do
    # shellcheck disable=SC2053 # the allow list holds globs
    if [ -n "$pattern" ] && [[ $1 == $pattern ]]; then return 0; fi
  done <<<"$ALLOWED"
  return 1
}

# Comparing against the generation built into the system, not just any store path: every user can add store paths.
is_managed() {
  local expected
  [[ $1 == "$home"/* ]] || return 1
  expected="$HOME_FILES/${1#"$home"/}"
  [ -e "$expected" ] && [ "$(realpath -m -- "$1")" = "$(realpath -- "$expected")" ]
}

check() {
  local shown="${1/#"$home"/\~}"
  if is_managed "$1" || is_allowed "$shown"; then return; fi
  printf '%q\n' "$shown" | sed 's/^\\~/~/'
}

scan() {
  local dir file
  for dir in "${directories[@]}"; do
    # a symlinked directory is a finding by itself, and following it would let the user point the scan anywhere
    if [ "$(realpath -m -- "$dir")" != "$dir" ]; then
      check "$dir"
    elif [ -d "$dir" ]; then
      while IFS= read -r -d '' file; do check "$file"; done \
        < <(find "$dir" -mindepth 1 ! -type d -print0 2>/dev/null)
    fi
  done
  for file in "${files[@]}"; do
    if [ -e "$file" ] || [ -L "$file" ]; then check "$file"; fi
  done
}

# keeps the last reported findings per channel, so each set is announced once per boot
announce() {
  local channel=$1
  shift
  if [ "$findings" = "$(cat "$RUNTIME_DIRECTORY/$channel" 2>/dev/null)" ]; then return; fi
  if "$@"; then
    printf '%s\n' "$findings" >"$RUNTIME_DIRECTORY/$channel"
  else
    echo "could not notify via $channel, retrying on the next run" >&2
  fi
}

title="Unmanaged autostart files on $(uname -n)"

desktop() {
  local body
  # toasts show three lines and parse markup
  body=$(head -n 2 <<<"$findings" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')
  body+=$'\n'"$(wc -l <<<"$findings") in total: journalctl -u persistence-check"
  # expire-time 0: stays on screen until dismissed
  setpriv --reuid="$uid" --regid="$(id -g "$CHECK_USER")" --clear-groups \
    env DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime/bus" \
    timeout 10 notify-send --app-name=persistence-check --urgency=critical --expire-time=0 -- "$title" "$body"
}

ntfy() {
  # the token goes through a config file to stay out of the process list
  curl --silent --show-error --fail --max-time 20 --output /dev/null \
    --config <(printf 'header = "Authorization: Bearer %s"\n' "$(<"$NTFY_TOKEN_FILE")") \
    --header "Title: $title" --header "Priority: urgent" --data-binary "$findings" "$NTFY_URL"
}

findings=$(scan | sort)
if [ -n "$findings" ] && [ "$findings" != "$(cat "$RUNTIME_DIRECTORY/findings" 2>/dev/null)" ]; then
  # home-manager replaces its links during a deploy; look again before crying wolf
  sleep "$RECHECK_DELAY"
  findings=$(scan | sort)
fi

printf '%s\n' "$findings" >"$RUNTIME_DIRECTORY/findings"
if [ -z "$findings" ]; then
  rm -f "$RUNTIME_DIRECTORY/desktop" "$RUNTIME_DIRECTORY/ntfy"
  exit 0
fi

printf 'unmanaged: %s\n' "${findings//$'\n'/$'\n'unmanaged: }"
# without a session there is nobody to show it to; the next run tries again
if [ -S "$runtime/bus" ]; then announce desktop desktop; fi
if [ -n "${NTFY_URL:-}" ]; then announce ntfy ntfy; fi
