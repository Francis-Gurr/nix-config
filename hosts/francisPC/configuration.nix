{ lib, pkgs, ... }:
let
  # Root-only half: the firmware's BootNext variable needs root to write.
  bootWindowsNext = pkgs.writeShellApplication {
    name = "boot-windows-next";
    runtimeInputs = [ pkgs.efibootmgr ];
    text = ''
      # Look the entry up each time: the firmware renumbers entries when disks change.
      entry=$(efibootmgr | sed -n '/Windows Boot Manager/{s/^Boot\([0-9A-Fa-f]\{4\}\).*/\1/p;q}')
      if [[ -z $entry ]]; then
        echo "boot-windows-next: no Windows Boot Manager entry in the firmware." >&2
        exit 1
      fi
      efibootmgr --bootnext "$entry" > /dev/null
    '';
  };

  rebootToWindows = pkgs.writeShellApplication {
    name = "reboot-to-windows";
    text = ''
      sudo ${lib.getExe bootWindowsNext}
      systemctl reboot
    '';
  };
in
{
  imports = [
    ../common.nix
    ./hardware-configuration.nix
  ];

  networking.hostName = "francisPC";

  # Already authorised on GitHub and the homeserver; the VM rehearsed with it.
  sops.secrets = {
    ssh-key.sopsFile = ./secrets.yaml;
    gh-token.sopsFile = ./secrets.yaml;
  };

  boot.loader = {
    # Windows and Fedora are reached through F8 (or `reboot-to-windows`), so the menu only lists generations; hold Space for it.
    timeout = 0;
    systemd-boot = {
      # lanzaboote replaces it, and inherits configurationLimit.
      enable = lib.mkForce false;
      # The 600M ESP is shared with Fedora and holds every generation's kernel.
      configurationLimit = 5;
    };
    efi.canTouchEfiVariables = true;
  };

  # Secure Boot, which some Windows games require; signs each generation with keys from `sbctl create-keys`.
  boot.lanzaboote = {
    enable = true;
    pkiBundle = "/var/lib/sbctl";
  };
  environment.systemPackages = [
    pkgs.sbctl
    rebootToWindows
  ];

  # Passwordless, so reboot-to-windows also works from the launcher, where nothing can prompt.
  security.sudo.extraRules = [
    {
      users = [ "francis" ];
      commands = [
        {
          command = lib.getExe bootWindowsNext;
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];

  # The Xbox controller dongle; without it, mt76x2u claims the dongle as a Wi-Fi card.
  hardware.xone.enable = true;

  # The MT7922 card's Bluetooth; the VM has no adapter, so this stays per host.
  hardware.bluetooth.enable = true;
  # Its tray applet starts from XDG autostart, which UWSM runs.
  services.blueman.enable = true;

  # Windows keeps the hardware clock in local time.
  time.hardwareClockInLocalTime = true;
}
