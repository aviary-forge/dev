{ dev, members, ... }:

dev.nix.nixos.eval {
  # Platform declared as data: reading .system on the target must not force
  # the module fixpoint (CI drvmap filters foreign systems without eval).
  system = "x86_64-linux";

  configuration =
    {
      pkgs,
      config,
      lib,
      ...
    }:
    let
      gpuUnlock = dev.third_party.gpu_unlock;
    in
    {
      imports = [
        ../../users/denbeigh/profiles/nixos.nix
      ];

      config = {
        nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
        dev.denbeigh = {
          machine = {
            hostname = "esmerelda";
            location = dev.users.denbeigh.utils.locations.locations.sf;
          };
        };
        dev = {
          nix-cache.enable = false;
          ssh.enable = true;
        };

        environment.systemPackages = with pkgs; [
          vim
          nano
          nix
          git
          htop
          wget
          curl
          zsh
          llama-cpp-server
          python3Packages.huggingface-hub

          # tmp: putting some vllm-specific stuff in global for ed
          iconv
          nvtopPackages.nvidia
          python3
        ];
        home-manager.users.denbeigh.programs.pi-coding-agent.enable = true;

        # Experimenting with llama-cpp before committing
        networking.firewall.allowedTCPPorts = [
          8001
          18020
        ];

        services = {
          openssh = {
            enable = true;
            openFirewall = true;
            settings = {
              PasswordAuthentication = false;
              PermitRootLogin = "no";
            };
          };
          # Apple TV3,2 bring-up: allow unprivileged USB access to Apple DFU /
          # Recovery devices (pwned_client etc. talk raw control transfers).
          udev.extraRules = ''
            SUBSYSTEM=="usb", ATTRS{idVendor}=="05ac", ATTRS{idProduct}=="1227", MODE="0660", GROUP="users"
            SUBSYSTEM=="usb", ATTRS{idVendor}=="05ac", ATTRS{idProduct}=="1281", MODE="0660", GROUP="users"
          '';

          # Load nvidia driver for Xorg and Wayland
          xserver.videoDrivers = [ "nvidia" ];
        };

        # Enable OpenGL + NVIDIA
        hardware = {
          graphics.enable = true;
          # gpu-unlock firmware: modules-closure copies the module's
          # MODULE_FIRMWARE files from here into the initrd, where the
          # module request_firmware()s them at load time.
          firmware = [ gpuUnlock.firmware ];
          nvidia = {
            modesetting.enable = true;
            powerManagement.enable = false;
            powerManagement.finegrained = false;
            open = false;
            nvidiaSettings = false;
            package = config.boot.kernelPackages.nvidiaPackages.stable;
          };
          cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
        };

        system.stateVersion = "25.11"; # Did you read the comment?

        boot = {
          loader.systemd-boot = {
            enable = true;
            configurationLimit = 3;
          };
          loader.efi.canTouchEfiVariables = true;
          initrd.availableKernelModules = [
            "xhci_pci"
            "ahci"
            "nvme"
            "usb_storage"
            "usbhid"
            "sd_mod"
          ];
          # gpu-unlock: load in the initrd, before nvidia binds the card
          # in stage 2 (nvidia is not in the initrd here, so ordering is
          # automatic). It is inert without gpu_unlock.targets=, which
          # is also the rollback switch.
          initrd.kernelModules = [ "gpu_unlock" ];
          kernelModules = [ "kvm-intel" ];
          extraModulePackages = [ (gpuUnlock.mkModule config.boot.kernelPackages) ];
          kernelParams = [ "gpu_unlock.targets=all" ];
        };

        users = {
          users = {
            denbeigh = {
              isNormalUser = true;
              description = "Alice";
              extraGroups = [ "wheel" ];
              home = "/home/denbeigh";
            };
            ed = {
              isNormalUser = true;
              packages = [ ];
              openssh.authorizedKeys.keys = [
                "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGQ0Kc8JurSG+a5YQpLIH9KbRuXPfD6kRFQExCNbbK7L"
              ];
            };
          };

          groups.denbeigh = { };
          groups.ed = { };
        };

        fileSystems."/" = {
          device = "/dev/disk/by-label/NIXROOT";
          fsType = "ext4";
        };

        fileSystems."/boot" = {
          device = "/dev/disk/by-label/NIXBOOT";
          fsType = "vfat";
          options = [
            "fmask=0022"
            "dmask=0022"
          ];
        };

        swapDevices = [ ];

        # tmp: more c-building stuff in global for ed
        environment.sessionVariables = {
          LD_LIBRARY_PATH = "${pkgs.stdenv.cc.libc}";
        };

      };
    };

  meta = {
    owners = with members; [ denbeigh ];
    # I don't really want to build this most of the time, because the
    # source-built llama-cpp makes builds very slow.
    ci.skip = true;
  };
}
