{ config, ... }:
let
  inherit (config.hosts.work.container) idBase localAddress;
in
{
  # The work container (hosts.work.container, features-nixos-containers), liadtop's own part of it
  flake.nixosModules.hosts-liadtop-work =
    {
      config,
      pkgs,
      ...
    }:
    let
      user = config.features.nixos.user.name;
      stateDir = "/var/lib/work";
      image = "${stateDir}/projects.img";
      projects = "${stateDir}/projects";
    in
    {
      features.nixos.containers.work.forwardPorts = [ 44391 ];

      containers.work = {
        # openconnect
        enableTun = true;
        bindMounts."/home/${user}/Projects" = {
          hostPath = projects;
          isReadOnly = false;
        };
      };

      # Projects lives in a fixed-size image, so it can't outgrow 10G or fill the laptop's disk; sparse, discard
      # gives freed blocks back. Owned by the container's user (uid 1000, group users), unreadable for liadtop's.
      systemd = {
        services.work-projects-image = {
          description = "Create the work container's Projects image";
          unitConfig.ConditionPathExists = "!${image}";
          path = [
            pkgs.coreutils
            pkgs.e2fsprogs
          ];
          serviceConfig.Type = "oneshot";
          script = ''
            install -d -m 0700 ${stateDir}
            truncate -s 10G ${image}.tmp
            mkfs.ext4 -q -m 0 -E root_owner=${toString (idBase + 1000)}:${toString (idBase + 100)} ${image}.tmp
            mv ${image}.tmp ${image}
          '';
        };

        # pulled in by container@work (RequiresMountsFor); nofail keeps it out of local-fs.target, which comes
        # before the image service could run
        mounts = [
          {
            what = image;
            where = projects;
            type = "ext4";
            options = "loop,nodev,nosuid,discard,nofail";
            requires = [ "work-projects-image.service" ];
            after = [ "work-projects-image.service" ];
          }
        ];
      };

      home-manager.users.${user} = {
        home.shellAliases.w = "ssh work";

        programs.ssh.settings.work = {
          ForwardAgent = false;
          HostName = localAddress;
          IdentitiesOnly = true;
          Port = 22;
          User = user;
        };
      };
    };
}
