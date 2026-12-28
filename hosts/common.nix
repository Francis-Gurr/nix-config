{
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [ ./update.nix ];

  nixpkgs.config.allowUnfree = true;
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  boot = {
    kernelPackages = pkgs.linuxPackages_latest;
    # Keep kernel errors off the tty, where they overwrite tuigreet's fields; they stay in the journal.
    consoleLogLevel = 3;
    # Not tmpfs like Fedora: Nix builds in /tmp and a large one could exhaust RAM.
    tmp.cleanOnBoot = true;
  };

  # Fedora's default; with no swap partition, memory pressure goes straight to the OOM killer.
  zramSwap.enable = true;

  time.timeZone = "Europe/Berlin";
  i18n.defaultLocale = "en_GB.UTF-8";

  networking.networkmanager = {
    enable = true;
    # Declared so a fresh install joins Wi-Fi on its own; the PSK comes from sops.
    ensureProfiles = {
      environmentFiles = [ config.sops.secrets.wifi-env.path ];
      profiles.Camelot = {
        connection = {
          id = "Camelot";
          type = "wifi";
        };
        wifi.ssid = "Camelot";
        wifi-security = {
          key-mgmt = "wpa-psk";
          psk = "$WIFI_PSK";
        };
      };
    };
  };
  security = {
    rtkit.enable = true;
    # Unlock the keyring with the login password.
    pam.services.greetd.enableGnomeKeyring = true;
  };

  programs = {
    # Pinned so an unattended clone never stops at "Host key verification failed".
    ssh.knownHosts."github.com".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
    zsh.enable = true;
    hyprland = {
      enable = true;
      # Ties the session's units to the compositor, so logging out stops them instead of leaving them to crash-loop.
      withUWSM = true;
    };
    # GUI fallback to Yazi, for dragging files into apps and Firefox's "Show in folder".
    thunar.enable = true;
    gamemode.enable = true;
    steam = {
      enable = true;
      # Steam has no global launch options, so the client itself turns GameMode on while it runs.
      package = pkgs.steam.override {
        extraLibraries = steamPkgs: [ steamPkgs.gamemode.lib ];
        extraEnv.LD_PRELOAD = "libgamemodeauto.so.0";
      };
      remotePlay.openFirewall = true;
      localNetworkGameTransfers.openFirewall = true;
    };
  };

  services = {
    # Device firmware from LVFS; the `update` command applies it.
    fwupd.enable = true;
    # Trash and network locations in Thunar.
    gvfs.enable = true;
    # Thumbnails in Thunar.
    tumbler.enable = true;
    # Removable drives, which udiskie mounts on plug-in.
    udisks2.enable = true;
    # Secret Service for app login tokens; without it Electron apps store them under a fixed key.
    gnome.gnome-keyring.enable = true;
    pipewire = {
      enable = true;
      alsa.enable = true;
      pulse.enable = true;
    };
    greetd = {
      enable = true;
      useTextGreeter = true;
      settings.default_session.command = "${pkgs.tuigreet}/bin/tuigreet --time --cmd 'uwsm start hyprland-uwsm.desktop'";
    };
  };

  # Set explicitly because programs.steam is the only other definition.
  hardware.graphics.enable = true;
  # udev rules so I can flash keyboards without sudo; the QMK tools live in qmk_userspace's devShell.
  hardware.keyboard.qmk.enable = true;

  sops = {
    defaultSopsFile = ../secrets.yaml;
    age.keyFile = "/var/lib/sops-nix/key.txt";
    secrets = {
      francis-password.neededForUsers = true;
      samba-credentials = { };
      # Each host sets sopsFile to its own key and token.
      gh-token.owner = "francis";
      ssh-key = {
        owner = "francis";
        path = "/home/francis/.ssh/id_ed25519";
      };
      wifi-env = { };
    };
  };

  fileSystems = import ./homeserver-mounts.nix { inherit config lib; };

  systemd = {
    # sops-nix would otherwise create ~/.ssh as root when placing the SSH key.
    tmpfiles.rules = [ "d /home/francis/.ssh 0700 francis users -" ];
    # A switch restarts changed user units, and restarting uwsm's ends the session.
    # From 26.11 nixpkgs covers bindpid@ and wm@ (NixOS/nixpkgs#532275); wm-env@ stays, as stopping it stops wm@ too.
    user.services =
      lib.genAttrs
        [
          "wayland-session-bindpid@"
          "wayland-session-waitenv"
          "wayland-wm@"
          "wayland-wm-env@"
          "wayland-wm-app-daemon"
        ]
        (_: {
          restartIfChanged = false;
          # Otherwise the drop-in sets a minimal PATH over the one uwsm imports for Hyprland.
          enableDefaultPath = false;
        });
  };

  users = {
    mutableUsers = false;
    users.francis = {
      isNormalUser = true;
      extraGroups = [
        "wheel"
        "networkmanager"
        # GameMode's polkit rule lets this group change the CPU governor without a prompt.
        "gamemode"
      ];
      shell = pkgs.zsh;
      hashedPasswordFile = config.sops.secrets.francis-password.path;
    };
  };

  system.stateVersion = "26.05";
}
