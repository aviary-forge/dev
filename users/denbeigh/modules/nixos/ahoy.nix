{ config, lib, ... }:

let
  inherit (lib) mkEnableOption mkIf;

  cfg = config.dev.denbeigh.ahoy;

  groupName = "media";
  serviceConfig = {
    enable = true;
    group = groupName;
  };
in
{
  imports = [
    ../../../../modules/reverse-proxy
    ./transmission.nix
  ];

  options.dev.denbeigh.ahoy = {
    enable = mkEnableOption "ahoy";
  };

  config = mkIf cfg.enable {
    users.groups."${groupName}".gid = 94;

    dev.denbeigh = {
      # Use the custom transmission wrapper (handles transmission_4, settings, etc.)
      services.transmission = {
        enable = true;
        group = groupName;
      };
    };

    services.dev.reverse-proxy.services = {
      jackett = {
        enable = true;
        backend = "http://localhost:9117";
        tailscale = true;
      };

      jellyfin = {
        enable = true;
        backend = "http://localhost:8096";
        tailscale = true;
        extraConfig = {
          locations = {
            "= /web/".proxyPass = "http://localhost:8096/web/index.html";
            "= /".return = "302 http://$host/web/";

            " = socket".proxyWebsockets = true;

            "/" = {
              proxyPass = "http://localhost:8096";
              extraConfig = ''
                client_max_body_size 20M;
                proxy_buffering off;

                proxy_set_header Host $host;
                proxy_set_header X-Real-IP $remote_addr;
                proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                proxy_set_header X-Forwarded-Proto $scheme;
                proxy_set_header X-Forwarded-Protocol $scheme;
                proxy_set_header X-Forwarded-Host $http_host;
              '';
            };
          };
        };
      };

      prowlarr = {
        enable = true;
        backend = "http://localhost:9696";
        tailscale = true;
      };

      radarr = {
        enable = true;
        backend = "http://localhost:7878";
        tailscale = true;
      };

      sonarr = {
        enable = true;
        backend = "http://localhost:8989";
        tailscale = true;
      };

      transmission = {
        enable = true;
        backend = "http://localhost:9091";
        tailscale = true;
      };
    };

    services = {
      jellyfin.enable = true;
      # TODO: Create a PR that adds group/package/etc. to this config
      prowlarr.enable = true;
      sonarr = serviceConfig;
      radarr = serviceConfig;
      jackett = serviceConfig;
    };

    # nixpkgs' prowlarr module doesn't ship the hardening that the other
    # servarr modules (radarr/sonarr) set; mirror it here.
    systemd.services.prowlarr.serviceConfig = {
      CapabilityBoundingSet = "";
      LockPersonality = true;
      NoNewPrivileges = true;
      PrivateDevices = true;
      PrivateTmp = true;
      PrivateUsers = true;
      ProtectClock = true;
      ProtectControlGroups = true;
      ProtectHome = true;
      ProtectHostname = true;
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      ProtectProc = "invisible";
      RemoveIPC = true;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_UNIX"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [
        "@system-service"
        "~@privileged"
        "~@debug"
        "~@mount"
        "@chown"
      ];
    };

    # Sonarr creates its config dir/files with the default umask, leaving
    # config.xml (which holds the API key) world-readable. Tighten the
    # existing paths on activation/boot; a service UMask would also apply to
    # imported media files that Jellyfin (not in the media group) needs to
    # read.
    systemd.tmpfiles.rules = [
      "d /var/lib/sonarr/.config/NzbDrone 0700 sonarr media -"
      "z /var/lib/sonarr/.config/NzbDrone/config.xml 0600 sonarr media -"
    ];
  };
}
