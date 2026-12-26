_: {
  # BIOS "RGB off" only covers the board; RAM (G.Skill Trident Z Neo) and GPU (ASUS TUF 3070 Ti) have their own
  # ENE controllers running a rainbow. Both have OFF saved in their flash; this re-checks at boot and fixes any
  # module that comes back lit (new/second RAM stick, a reset controller). ENE protocol from OpenRGB
  # (Controllers/ENESMBusController); writes go only to addresses that pass the ENE signature check, never SPD.
  flake.nixosModules.hosts-computress-rgb =
    { lib, pkgs, ... }:
    let
      rgbOff = pkgs.writeShellApplication {
        name = "rgb-off";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.gnugrep
          pkgs.i2c-tools
        ];
        text = ''
          ptr() { i2cset -y "$1" "$2" 0x00 "$(printf '0x%04x' $(( (($3 << 8) & 0xFF00) | (($3 >> 8) & 0xFF) )))" w; }
          wr() { ptr "$1" "$2" "$3"; i2cset -y "$1" "$2" 0x01 "$4" b; }
          rd() { ptr "$1" "$2" "$3"; i2cget -y "$1" "$2" 0x81 b; }
          alive() { i2cget -y "$1" "$2" >/dev/null 2>&1; }
          # ENE controllers echo 0..15 from registers 0xA0..0xAF
          is_ene() {
            alive "$1" "$2" || return 1
            for i in $(seq 0 15); do
              [ "$(( $(i2cget -y "$1" "$2" $((0xA0 + i)) b 2>/dev/null || echo -1) ))" -eq "$i" ] || return 1
            done
          }
          bus() {
            for a in /sys/bus/i2c/devices/i2c-*; do
              if grep -q "^$1" "$a/name"; then echo "''${a##*-}"; return; fi
            done
            return 1
          }
          off() {
            local mode
            mode=$(( $(rd "$1" "$2" 0x8021) ))
            if [ "$mode" -eq 0 ]; then echo "$3: off"; return; fi
            wr "$1" "$2" 0x8021 0x00
            wr "$1" "$2" 0x80A0 0x01 # apply
            wr "$1" "$2" 0x80A0 0xAA # save to the controller's flash
            echo "$3: mode $mode -> off (saved)"
          }

          if dram=$(bus "SMBus PIIX4 adapter port 0 "); then
            # unmapped modules all answer on 0x77; move each to the first free 0x70.. address
            addr=0x70
            for slot in 0 1 2 3 4 5 6 7; do
              alive "$dram" 0x77 || break
              while alive "$dram" "$addr"; do addr=$(printf '0x%02x' $((addr + 1))); done
              [ $((addr)) -lt $((0x77)) ] || break
              wr "$dram" 0x77 0x80F8 "$slot"
              wr "$dram" 0x77 0x80F9 "$(printf '0x%02x' $((addr << 1)))"
            done
            for a in 0x70 0x71 0x72 0x73 0x74 0x75 0x76; do
              if is_ene "$dram" "$a"; then off "$dram" "$a" "RAM at $a"; fi
            done
          else
            echo "PIIX4 SMBus port 0 not found" >&2
          fi

          # the GPU bus appears once the nvidia driver is up
          for _ in $(seq 60); do gpu=$(bus "NVIDIA i2c adapter 1 ") && break; sleep 1; done
          if [ -n "''${gpu:-}" ] && is_ene "$gpu" 0x67; then
            off "$gpu" 0x67 "GPU"
          else
            echo "GPU ENE controller not found" >&2
          fi
        '';
      };
    in
    {
      boot.kernelModules = [ "i2c-dev" ];

      systemd.services.rgb-off = {
        description = "Turn off RAM and GPU RGB LEDs";
        wantedBy = [ "multi-user.target" ];
        after = [ "systemd-modules-load.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe rgbOff;
        };
      };
    };
}
