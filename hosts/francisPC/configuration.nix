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

  services = {
    # With no display attached the GPU runtime-suspends and misses the monitor's hotplug, so switching the KVM back shows no signal.
    # Upstream treats this as by design and suggests waking the GPU from userspace (drm/amd#6275, #6180):
    # https://gitlab.freedesktop.org/drm/amd/-/work_items/6275
    # https://gitlab.freedesktop.org/drm/amd/-/work_items/6180
    # The KVM's USB hub reappears as it switches back, so wake the GPU then and re-probe its outputs.
    udev.extraRules = ''
      ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="05e3", ATTR{idProduct}=="0610", TAG+="systemd", ENV{SYSTEMD_WANTS}+="kvm-wake-gpu.service"
    '';

    # A tap sleeps rather than shuts down; the case's reset button covers a hung system.
    logind.settings.Login = {
      HandlePowerKey = "suspend";
      HandlePowerKeyLongPress = "poweroff";
    };

    # Bluetooth's tray applet starts from XDG autostart, which UWSM runs.
    blueman.enable = true;
  };

  systemd.services.kvm-wake-gpu = {
    description = "Wake the GPU to detect the monitor after a KVM switch";
    serviceConfig.Type = "oneshot";
    script = ''
      gpus=(/sys/class/drm/card[0-9]/device)
      trap 'for gpu in "''${gpus[@]}"; do echo auto > "$gpu/power/control"; done' EXIT
      for gpu in "''${gpus[@]}"; do echo on > "$gpu/power/control"; done
      # The video can switch a few seconds after the USB hub.
      for _ in 1 2 3 4 5; do
        sleep 2
        for output in /sys/class/drm/card[0-9]-{DP,HDMI-A}-*/status; do echo detect > "$output"; done
      done
    '';
  };

  # The Xbox controller dongle; without it, mt76x2u claims the dongle as a Wi-Fi card.
  hardware.xone.enable = true;

  # The MT7922 card's Bluetooth; the VM has no adapter, so this stays per host.
  hardware.bluetooth.enable = true;

  # Windows keeps the hardware clock in local time.
  time.hardwareClockInLocalTime = true;
}
