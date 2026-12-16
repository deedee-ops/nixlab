# shellcheck shell=bash

# Break-glass recovery of the KeePassXC master password: the password, sealed with age to post-quantum hybrid
# (age1tagpq1) identities on YubiKeys kept away from daily use. Unsealing needs one of those keys, its PIV PIN and a
# touch. The sealed file and the recipients list are safe to copy anywhere.

dir="${KDBX_BREAKGLASS_DIR:-$HOME/Sync/keepassxc}"
db="${KDBX_BREAKGLASS_DB:-$dir/Passwords.kdbx}"
recipients="$dir/breakglass.recipients"
sealed="$dir/Passwords.breakglass.age"
readme="$dir/breakglass.README.txt"

usage() {
  cat >&2 <<EOF
Usage: kdbx-breakglass <command>

  add-key [age-plugin-yubikey args]   create an identity on the plugged-in break-glass YubiKey and add its
                                      recipient to $recipients (pass --serial N when several keys are plugged in)
  seal                                encrypt the master password of $db to every recipient
                                      into $sealed (again after every password change or new key)
  recover [file]                      decrypt with a plugged-in break-glass YubiKey, print the password
                                      (default file: $sealed)

KDBX_BREAKGLASS_DIR (default ~/Sync/keepassxc) and KDBX_BREAKGLASS_DB override the paths.
The YubiKey needs pcscd (NixOS: services.pcscd.enable).
EOF
  exit 1
}

die() {
  echo "error: $*" >&2
  exit 1
}

add_key() {
  local identity recipient serial
  # PIN and touch for every decryption; on a YubiKey with the default PIN the plugin makes you change it first
  # (PUK := PIN) and moves the management key into PIN-protected metadata
  identity=$(age-plugin-yubikey --generate --type tagpq --name kdbx-breakglass \
    --pin-policy always --touch-policy always "$@")
  recipient=$(grep -o 'age1tagpq1[0-9a-z]*' <<<"$identity" | head -n 1)
  serial=$(grep -o 'Serial: [0-9]*, Slot: [0-9a-f]*' <<<"$identity" | head -n 1)
  [[ -n $recipient ]] || die "no age1tagpq1 recipient in the age-plugin-yubikey output"
  mkdir -p "$dir"
  printf '# %s, added %s\n%s\n' "${serial:-unknown YubiKey}" "$(date -I)" "$recipient" >>"$recipients"
  echo "added ${serial:-the key} to $recipients; run 'kdbx-breakglass seal' to include it"
}

seal() {
  local password again tmp
  [[ -s $recipients ]] || die "no recipients in $recipients, run add-key first"
  [[ -f $db ]] || die "$db not found"
  IFS= read -rsp "Master password of $db: " password
  echo >&2
  IFS= read -rsp "Again: " again
  echo >&2
  [[ $password == "$again" ]] || die "the passwords differ"
  printf '%s\n' "$password" | keepassxc-cli db-info --quiet "$db" >/dev/null ||
    die "that password does not open $db"

  tmp=$(mktemp "$sealed.XXXXXX")
  # armored: printable, and it survives copy-paste
  if ! printf '%s' "$password" | age --armor -R "$recipients" -o "$tmp"; then
    rm -f "$tmp"
    die "age failed"
  fi
  mv "$tmp" "$sealed"
  age-inspect --json "$sealed" | grep -q '"postquantum": "yes"' || echo "warning: $sealed is not post-quantum" >&2

  cat >"$readme" <<EOF
Break-glass recovery of the KeePassXC master password ($(basename "$db")), sealed $(date -I).

Needs a break-glass YubiKey listed in breakglass.recipients, its PIV PIN, and pcscd running
(NixOS: services.pcscd.enable = true, or 'sudo pcscd -f' from nixpkgs#pcsclite):

  nix shell nixpkgs#age nixpkgs#age-plugin-yubikey
  age-plugin-yubikey --identity > /tmp/id.txt   # regenerated from the plugged-in key, not secret
  age -d -i /tmp/id.txt $(basename "$sealed")

or, from a nixlab checkout: nix run .#kdbx-breakglass -- recover <file>
EOF
  echo "sealed to $(grep -c '^age1' "$recipients") key(s): $sealed"
  echo "copy it (and $readme) next to every break-glass key; test with 'kdbx-breakglass recover'"
}

recover() {
  local file="${1:-$sealed}" identities
  [[ -f $file ]] || die "$file not found"
  identities=$(mktemp)
  trap 'rm -f "$identities"' EXIT
  age-plugin-yubikey --identity >"$identities" 2>/dev/null || true
  grep -q '^AGE-PLUGIN-YUBIKEY-' "$identities" ||
    die "no age identity on the connected YubiKeys (break-glass key plugged in? pcscd running?)"
  age -d -i "$identities" "$file"
  echo
}

case "${1:-}" in
add-key)
  shift
  add_key "$@"
  ;;
seal) seal ;;
recover)
  shift
  recover "$@"
  ;;
*) usage ;;
esac
