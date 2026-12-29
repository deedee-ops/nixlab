# shellcheck shell=bash

# Switch Bluetooth headsets between music (A2DP) and call (HSP/HFP) profiles.
# usage: bt-headset-mode toggle|call|music|status
#        bt-headset-mode watch <idle-seconds>  - go back to music once the headset mic is unused for that long
#        bt-headset-mode watch-playback        - go back to music once another app than a call app starts playing to it

CALL_PREFIX="headset-head-unit"
MUSIC_PREFIX="a2dp-sink"
WATCH_INTERVAL=10

# Call apps, matched against the names a stream reports. Vesktop and Teams run as plain "electron", only their
# application.name tells them apart.
CALL_APPS="teams|vesktop|discord|telegram"
# watch-playback, in seconds: streams move between sinks right after a profile switch
SETTLE_TIME=3
# shorter sounds (notifications) don't count
MIN_PLAY_TIME=2
# an app may drop the mic for a moment and reopen it during a call (Teams does after a profile switch)
CALL_END_TIME=10

notify() {
  notify-send -a "Bluetooth headset" "$@" || true
}

cards() {
  pactl -f json list cards | jq -c '.[] | select(.name | startswith("bluez_card."))'
}

# highest priority available profile of a card whose name starts with the given prefix
best_profile() {
  jq -r --arg prefix "$2" '
    .profiles | to_entries
    | map(select((.key | startswith($prefix)) and .value.available))
    | max_by(.value.priority) | .key // empty' <<<"$1"
}

in_call_mode() {
  [[ "$(jq -r '.active_profile' <<<"$1")" == "$CALL_PREFIX"* ]]
}

set_mode() {
  local mode="$1" prefix card name profile switched=0
  if [ "$mode" = "call" ]; then prefix="$CALL_PREFIX"; else prefix="$MUSIC_PREFIX"; fi

  while read -r card; do
    name="$(jq -r '.name' <<<"$card")"
    profile="$(best_profile "$card" "$prefix")"
    if [ -n "$profile" ]; then
      pactl set-card-profile "$name" "$profile"
      switched=1
    fi
  done < <(cards)

  if [ "$switched" = 1 ]; then
    notify "Headset: $mode mode"
  else
    notify "No Bluetooth headset with $mode mode connected"
  fi
}

any_in_call_mode() {
  local card
  while read -r card; do
    in_call_mode "$card" && return 0
  done < <(cards)
  return 1
}

# Apps record from WirePlumber's loopback source (bluez_input.<AA:BB:...>), the raw SCO source behind it
# stays running as long as the profile is active, so only fall back to it when there is no loopback.
mic_in_use() {
  local addr="${1#bluez_card.}"
  pactl -f json list sources | jq -e --arg loop "bluez_input.${addr//_/:}" --arg raw "bluez_input.$addr." '
    map(select(.name == $loop)) as $loopback
    | (if ($loopback | length) > 0 then $loopback else map(select(.name | startswith($raw))) end)
    | any(.state == "RUNNING")' >/dev/null
}

watch() {
  local timeout="$1" card name profile
  declare -A idle=()

  while true; do
    declare -A seen=()
    while read -r card; do
      name="$(jq -r '.name' <<<"$card")"
      in_call_mode "$card" || continue
      seen[$name]=1

      if mic_in_use "$name"; then
        idle[$name]=0
        continue
      fi

      idle[$name]=$((${idle[$name]:-0} + WATCH_INTERVAL))
      if [ "${idle[$name]}" -ge "$timeout" ]; then
        profile="$(best_profile "$card" "$MUSIC_PREFIX")"
        if [ -n "$profile" ] && pactl set-card-profile "$name" "$profile"; then
          notify "Headset: music mode" "Microphone unused for ${timeout}s"
        fi
        idle[$name]=0
      fi
    done < <(cards || true)

    for name in "${!idle[@]}"; do
      [ -n "${seen[$name]:-}" ] || unset "idle[$name]"
    done
    unset seen

    sleep "$WATCH_INTERVAL"
  done
}

# "<stream index> <true if it plays to one of the given cards>" for every stream that plays (not paused, not muted)
# and isn't a call app's; streams without any name are skipped, nothing tells what they are
other_playback() {
  jq -rn --argjson cards "$1" --arg call_apps "$CALL_APPS" \
    --slurpfile sinks <(pactl -f json list sinks) --slurpfile inputs <(pactl -f json list sink-inputs) '
    [$cards[].name | ltrimstr("bluez_card.") | ., gsub("_"; ":")] as $addrs
    | [$sinks[0][] | select(.name as $sink | any($addrs[]; . as $addr | $sink | contains($addr))) | .index] as $headset
    | $inputs[0][]
    | select((.corked or .mute) | not)
    | ([.properties["application.name", "application.id", "application.process.binary"] // empty] | join(" ")) as $app
    | select($app != "" and ($app | test($call_apps; "i") | not))
    | "\(.index) \(.sink as $sink | any($headset[]; . == $sink))"'
}

# Playback that was already there when call mode was switched on doesn't count (music still playing while joining a
# call), until a call took place. Nothing counts during a call, i.e. while the headset mic is in use.
watch_playback() {
  local event call_cards name id on_headset switch pending timeout
  local in_call=0 mic=0 settle_until=0 hold_until=0
  local -A since=() ignored=() current=()

  exec 3< <(pactl subscribe)

  while true; do
    pending=0
    switch=0
    call_cards="$(cards | jq -cs --arg prefix "$CALL_PREFIX" 'map(select(.active_profile | startswith($prefix)))')"

    if [ "$call_cards" = "[]" ]; then
      in_call=0
      mic=0
    else
      if [ "$in_call" = 0 ]; then
        in_call=1
        since=()
        ignored=()
        settle_until=$((SECONDS + SETTLE_TIME))
        hold_until=$settle_until
      fi

      local mic_now=0
      while read -r name; do
        if mic_in_use "$name"; then mic_now=1; fi
      done < <(jq -r '.[].name' <<<"$call_cards")

      if [ "$mic_now" = 1 ]; then
        mic=1
        since=()
        ignored=()
        settle_until=0
      else
        if [ "$mic" = 1 ]; then
          mic=0
          hold_until=$((SECONDS + CALL_END_TIME))
        fi

        current=()
        while read -r id on_headset; do
          current[$id]=1
          if [ "$SECONDS" -lt "$settle_until" ]; then ignored[$id]=1; fi
          if [ -n "${ignored[$id]:-}" ]; then continue; fi
          : "${since[$id]:=$SECONDS}"
          if [ "$on_headset" = false ]; then continue; fi
          if [ "$SECONDS" -ge "$hold_until" ] && [ $((SECONDS - since[$id])) -ge "$MIN_PLAY_TIME" ]; then
            switch=1
          else
            pending=1
          fi
        done < <(other_playback "$call_cards")

        # paused or stopped: playing again is a new start
        for id in "${!since[@]}"; do [ -n "${current[$id]:-}" ] || unset "since[$id]"; done
        for id in "${!ignored[@]}"; do [ -n "${current[$id]:-}" ] || unset "ignored[$id]"; done

        if [ "$SECONDS" -lt "$settle_until" ]; then pending=1; fi
      fi

      if [ "$switch" = 1 ]; then
        set_mode music
        # if a headset stays in call mode, don't try again for the same playback
        for id in "${!since[@]}"; do ignored[$id]=1; done
      fi
    fi

    # sleep until something changes: at most a second when only time is missing, and in call mode look again now and
    # then in case a change came without an event
    if [ "$pending" = 1 ]; then timeout=1; else timeout=$WATCH_INTERVAL; fi
    while true; do
      if [ "$in_call" = 1 ]; then
        event=""
        read -r -t "$timeout" event <&3 || [ $? -gt 128 ] || return 1
        if [ -z "$event" ]; then break; fi
      else
        read -r event <&3 || return 1
      fi
      # pactl calls are clients themselves: reacting to those would never end
      case "$event" in *" on client "*) ;; *) break ;; esac
    done
    # changes come in bursts
    sleep 0.3
    while read -r -t 0.01 event <&3; do :; done
  done
}

case "${1:-toggle}" in
  call | music) set_mode "$1" ;;
  toggle)
    if any_in_call_mode; then set_mode music; else set_mode call; fi
    ;;
  status)
    if any_in_call_mode; then echo call; else echo music; fi
    ;;
  watch) watch "${2:?idle timeout in seconds required}" ;;
  watch-playback) watch_playback ;;
  *)
    echo "usage: $0 toggle|call|music|status|watch <idle-seconds>|watch-playback" >&2
    exit 1
    ;;
esac
