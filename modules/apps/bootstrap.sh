# shellcheck shell=bash

if (( $# != 1 )) && (( $# != 2 )); then
    >&2 echo "Usage: $0 <machine name> [machine ip]"
    exit 1
fi

MACHINE="$1"

cabundle="CA_BUNDLE_${MACHINE}"
if [[ ! -v $cabundle || -z ${!cabundle} ]]; then
  echo "'${MACHINE}' is not a nixosConfiguration"
  exit 1
fi

if (( $# != 2 )); then
  IP="$(nix eval --raw ".#deploy.nodes.${MACHINE}.hostname")"
else
  IP="$2"
fi

temp=$(mktemp -d)
cleanup() {
  rm -rf "${temp}"
}
trap cleanup EXIT

# host keys + the host's secrets file, rendered from KeePassXC; temp dir is private (mktemp -d is 0700)
secrets bootstrap "${MACHINE}" "${temp}"

# nixos-anywhere points the installer at the machine's substituters (nix.ajgon.casa), which is signed by the
# homelab CA the stock installer doesn't trust. Kexec first (no-op if the target already runs an installer),
# then make the installer's nix use the target host's own CA bundle, then do the actual install.
nixos-anywhere --phases kexec --no-use-machine-substituters --flake ".#${MACHINE}" "root@${IP}"
# installer host keys are ephemeral, nixos-anywhere doesn't check them either
# shellcheck disable=SC2016 # $HOME must expand on the target
ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no "root@${IP}" \
  'mkdir -p "$HOME/.config/nix" && cat > "$HOME/.config/nix/ca-bundle.crt" &&
   echo "ssl-cert-file = $HOME/.config/nix/ca-bundle.crt" >> "$HOME/.config/nix/nix.conf"' <"${!cabundle}"

nixos-anywhere --phases disko,install,reboot --disko-mode disko --extra-files "${temp}" --flake ".#${MACHINE}" "root@${IP}"
