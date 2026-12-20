# shellcheck shell=bash

if (( $# != 1 )) && (( $# != 2 )); then
    >&2 echo "Usage: $0 <machine name> [machine ip]"
    exit 1
fi

MACHINE="$1"

container="CONTAINER_HOST_${MACHINE}"
if [[ -v $container ]]; then
  echo "'${MACHINE}' is a container, it comes with ${!container}"
  exit 1
fi

cabundle="CA_BUNDLE_${MACHINE}"
if [[ ! -v $cabundle || -z ${!cabundle} ]]; then
  echo "'${MACHINE}' is not a nixosConfiguration"
  exit 1
fi

if (( $# != 2 )); then
  IP="$(nix eval --raw ".#hostnames.${MACHINE}")"
else
  IP="$2"
fi

temp=$(mktemp -d)
cleanup() {
  rm -rf "${temp}"
}
trap cleanup EXIT

# host keys + the host's secrets file, rendered from KeePassXC; temp dir is private (mktemp -d is 0700).
# The LUKS passphrase (encrypted hosts only) stays outside the extra files: it goes to the installer's tmpfs, at the
# path features-nixos-disks gives disko as passwordFile.
secrets bootstrap --disk-key "${temp}/disk.key" "${MACHINE}" "${temp}/root"
disk_key=()
if [[ -e "${temp}/disk.key" ]]; then
  disk_key=(--disk-encryption-keys /tmp/disk.key "${temp}/disk.key")
fi

# nixos-anywhere points the installer at the machine's substituters (nix.ajgon.casa), which is signed by the
# homelab CA the stock installer doesn't trust. Kexec first (no-op if the target already runs an installer),
# then make the installer's nix use the target host's own CA bundle, then do the actual install.
nixos-anywhere --phases kexec --no-use-machine-substituters --flake ".#${MACHINE}" "root@${IP}"
# installer host keys are ephemeral, nixos-anywhere doesn't check them either
# shellcheck disable=SC2016 # $HOME must expand on the target
ssh -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no "root@${IP}" \
  'mkdir -p "$HOME/.config/nix" && cat > "$HOME/.config/nix/ca-bundle.crt" &&
   echo "ssl-cert-file = $HOME/.config/nix/ca-bundle.crt" >> "$HOME/.config/nix/nix.conf"' <"${!cabundle}"

nixos-anywhere --phases disko,install,reboot --disko-mode disko "${disk_key[@]}" --extra-files "${temp}/root" \
  --flake ".#${MACHINE}" "root@${IP}"
