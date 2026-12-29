# shellcheck shell=bash

# `bt-headset-mode watch-playback` against a real PulseAudio with real streams; only the Bluetooth card, its mic and
# notify-send are faked. Run by the flake check `bt-headset-mode`; every scenario has its own server, all in parallel.
# usage: bt-headset-mode-test <bt-headset-mode.sh>

SCRIPT="$1"
ADDR="AA_BB_CC_DD_EE_FF"
PACTL="$(command -v pactl)"
export PACTL

setup() {
  DIR="$(mktemp -d)"
  export DIR HOME="$DIR" XDG_RUNTIME_DIR="$DIR" PULSE_SERVER="unix:$DIR/socket"
  # one name per bus: only one of the servers would start
  export DBUS_SESSION_BUS_ADDRESS="unix:path=$DIR/no-bus"
  mkdir "$DIR/bin"
  cat >"$DIR/bin/pactl" <<'FAKE'
#!/usr/bin/env bash
case "$*" in
  "-f json list cards") jq -n --arg active "$(cat "$DIR/profile")" '[{name: "bluez_card.AA_BB_CC_DD_EE_FF", active_profile: $active,
    profiles: {"a2dp-sink": {available: true, priority: 2}, "headset-head-unit": {available: true, priority: 1}}}]' ;;
  "-f json list sources") jq -n --arg state "$(cat "$DIR/mic")" '[{name: "bluez_input.AA:BB:CC:DD:EE:FF", state: $state}]' ;;
  set-card-profile*) echo "$3" >"$DIR/profile" ;;
  *) exec "$PACTL" "$@" ;;
esac
FAKE
  printf '#!/usr/bin/env bash\n' >"$DIR/bin/notify-send"
  sed -i "1s|.*|#!$BASH|" "$DIR/bin/"*
  chmod +x "$DIR/bin/"*
  export PATH="$DIR/bin:$PATH"

  echo a2dp-sink >"$DIR/profile"
  echo SUSPENDED >"$DIR/mic"
  pulseaudio -n --daemonize=no --exit-idle-time=-1 --use-pid-file=no \
    -L "module-native-protocol-unix socket=$DIR/socket auth-anonymous=1" \
    -L "module-null-sink sink_name=speakers" \
    -L "module-null-sink sink_name=bluez_output.$ADDR.1" &>"$DIR/pulse.log" &
  for _ in $(seq 100); do ! "$PACTL" info &>/dev/null || break; sleep 0.1; done
  "$PACTL" info >/dev/null || { cat "$DIR/pulse.log"; return 1; }
  bash -euo pipefail "$SCRIPT" watch-playback &>"$DIR/watch.log" &
  WATCHER=$!
  sleep 1
}

# what a real profile or mic change comes with: an event
poke() { "$PACTL" unload-module "$("$PACTL" load-module module-null-sink sink_name=poke)"; }
call_mode() { echo headset-head-unit >"$DIR/profile"; poke; }
mic() { echo "$1" >"$DIR/mic"; poke; }
# play <application.name> [sink] [seconds]
play() {
  timeout "${3:-60}" pacat --playback --device="${2:-bluez_output.$ADDR.1}" --client-name="$1" \
    --property="application.name=$1" /dev/zero &>/dev/null &
}
stream() { "$PACTL" -f json list sink-inputs | jq '.[0].index'; }

expect() {
  local want="$1" got
  got="$(cat "$DIR/profile")"
  if [ "$got" != "$want" ] || [ -s "$DIR/watch.log" ] || ! kill -0 "$WATCHER"; then
    echo "expected $want, got $got; watcher output: $(cat "$DIR/watch.log")"
    return 1
  fi
}
MUSIC=a2dp-sink
CALL=headset-head-unit

test_music_starts() { call_mode; sleep 5; play Spotify; sleep 5; expect $MUSIC; }
test_nothing_plays() { call_mode; sleep 8; expect $CALL; }
test_speakers() { call_mode; sleep 5; play Spotify speakers; sleep 6; expect $CALL; }
test_moved_to_headset() {
  call_mode; sleep 5; play Spotify speakers; sleep 4; expect $CALL
  "$PACTL" move-sink-input "$(stream)" "bluez_output.$ADDR.1"; sleep 3; expect $MUSIC
}
test_teams() { call_mode; sleep 5; play teams-for-linux; sleep 6; expect $CALL; }
test_vesktop() { call_mode; sleep 5; play vesktop; sleep 6; expect $CALL; }
test_telegram() { call_mode; sleep 5; play "Telegram Desktop"; sleep 6; expect $CALL; }
test_notification() { call_mode; sleep 5; play pw-play "" 1; sleep 6; expect $CALL; }
test_muted() {
  call_mode; sleep 4; play Firefox; sleep 0.5; "$PACTL" set-sink-input-mute "$(stream)" 1; sleep 5; expect $CALL
  "$PACTL" set-sink-input-mute "$(stream)" 0; sleep 5; expect $MUSIC
}
# joining a call with music on: stays in call mode before and during the call, music mode after it
test_music_before_call() {
  play Spotify; sleep 1; call_mode; sleep 8; expect $CALL
  mic RUNNING; sleep 5; expect $CALL
  mic SUSPENDED; sleep 7; expect $CALL
  sleep 6; expect $MUSIC
}
test_browser_during_call() { call_mode; mic RUNNING; play teams-for-linux; sleep 4; play Firefox; sleep 6; expect $CALL; }
test_mic_reopened() {
  call_mode; mic RUNNING; play Firefox; sleep 2; mic SUSPENDED; sleep 5; mic RUNNING; sleep 9; expect $CALL
}
test_second_call() {
  call_mode; sleep 5; play Spotify; sleep 5; expect $MUSIC
  call_mode; sleep 8; expect $CALL
}
# it must sleep, not poll or react to its own pactl calls
test_idle() {
  call_mode; sleep 5
  "$PACTL" subscribe >"$DIR/events" & sleep 5
  kill -0 "$WATCHER"
  [ "$(grep -c "'new' on client" "$DIR/events")" -le 1 ] || { echo "busy: $(wc -l <"$DIR/events") events"; return 1; }
}

run() {
  # not in an `if`, that would switch `set -e` off inside
  (
    set -e
    trap 'jobs -p | xargs -r kill 2>/dev/null || true' EXIT
    setup
    "$1"
  ) >"$RESULTS/$1" 2>&1
  # shellcheck disable=SC2181
  if [ $? = 0 ]; then echo "ok     $1"; else echo "FAILED $1: $(cat "$RESULTS/$1")"; touch "$RESULTS/failed"; fi
}

RESULTS="$(mktemp -d)"
mapfile -t TESTS < <(declare -F | sed -n 's/^declare -f \(test_\)/\1/p')
for name in "${TESTS[@]}"; do run "$name" & done
wait
[ "${#TESTS[@]}" -gt 0 ] && [ ! -e "$RESULTS/failed" ]
