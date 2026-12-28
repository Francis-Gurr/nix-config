{
  config,
  lib,
  pkgs,
  ...
}:
let
  lua = lib.generators.mkLuaInline;
  openWith = app: mimeTypes: lib.genAttrs mimeTypes (_: app);
  bind = key: dispatcher: {
    _args = [
      key
      (lua dispatcher)
    ];
  };
  bindWith = options: key: dispatcher: {
    _args = [
      key
      (lua dispatcher)
      options
    ];
  };
  # Locked binds keep working on the lock screen.
  mediaBind = bindWith { locked = true; };
  repeatingMediaBind = bindWith {
    locked = true;
    repeating = true;
  };

  # One key both opens and closes the qmk_userspace layout, so it is quick to glance at.
  toggleKeyboardLayout = pkgs.writeShellScript "toggle-keyboard-layout" ''
    svg=${config.home.homeDirectory}/dev/qmk_userspace/svg
    pkill -f "imv.*$svg" && exit

    plugged() {
      for device in /sys/bus/usb/devices/*; do
        [ "$(cat "$device/idVendor" 2>/dev/null):$(cat "$device/idProduct" 2>/dev/null)" = "$1" ] && return 0
      done
      return 1
    }
    # The Unicorne draws the shared layout without the Redox's extras, so it wins unless only the Redox is plugged in.
    board=unicorne
    if plugged 4d44:5244 && ! plugged 4273:7563; then
      board=redox
    fi

    file=$svg/$board.svg
    # imv shows a blank window rather than failing when the file is missing.
    if [ ! -e "$file" ]; then
      exec notify-send "Keyboard layout" "No $board.svg in $svg: pull qmk_userspace or run scripts/draw-layout.sh."
    fi
    # Size the window to the drawing so it shows at full size.
    read -r width height < <(grep -o -m1 '<svg width="[0-9]*" height="[0-9]*"' "$file" | grep -o '[0-9]\+' | tr '\n' ' ')
    exec imv -w keyboard-layout -W "$width" -H "$height" -b ffffff "$file"
  '';

  workspaceBinds = lib.concatMap (
    workspace:
    let
      # Hyprland rejects workspace 0, so key 0 opens workspace 1.
      key = toString (workspace - 1);
      number = toString workspace;
    in
    [
      (bind "SUPER + ${key}" "hl.dsp.focus({ workspace = ${number} })")
      (bind "SUPER + SHIFT + ${key}" "hl.dsp.window.move({ workspace = ${number} })")
    ]
  ) (lib.range 1 10);
in
{
  imports = [
    ./common.nix
    ./repos.nix
  ];

  home = {
    homeDirectory = "/home/francis";

    packages = with pkgs; [
      brightnessctl
      grimblast
      hyprpicker
      hyprshutdown
      imv
      libnotify
      pavucontrol
      playerctl
      wl-clipboard
    ];
  };

  systemd.user = {
    # Electron only uses the keyring on desktops it recognises, not Hyprland; claude-desktop's launcher reads this.
    sessionVariables = {
      CLAUDE_PASSWORD_STORE = "gnome-libsecret";
      # uwsm starts Hyprland from this environment, which home.sessionVariables never reaches.
      XCURSOR_THEME = config.home.pointerCursor.name;
      XCURSOR_SIZE = config.home.pointerCursor.size;
    };

    services = {
      # PAM starts and unlocks the keyring at login, but outside GNOME nothing tells it to serve
      # secrets, so D-Bus starts a second, locked daemon instead.
      gnome-keyring-start = {
        Unit = {
          Description = "Hand the PAM-unlocked keyring to the session";
          After = [ "graphical-session-pre.target" ];
          PartOf = [ "graphical-session.target" ];
        };
        Service = {
          Type = "oneshot";
          ExecStart = "${pkgs.gnome-keyring}/bin/gnome-keyring-daemon --start --components=secrets";
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };

      # The user manager outlives logout, so clear units that died with the last compositor.
      reset-failed-units = {
        Unit = {
          Description = "Clear units that failed when the last session ended";
          Before = [ "graphical-session-pre.target" ];
          PartOf = [ "graphical-session-pre.target" ];
        };
        Service = {
          Type = "oneshot";
          ExecStart = "${pkgs.systemd}/bin/systemctl --user reset-failed";
        };
        Install.WantedBy = [ "graphical-session-pre.target" ];
      };

      # The tty hides boot errors behind the greeter, so raise failed units where they will be seen.
      notify-failed-units = {
        Unit = {
          Description = "Notify about units that failed during boot";
          After = [ "graphical-session.target" ];
          PartOf = [ "graphical-session.target" ];
        };
        Service = {
          Type = "oneshot";
          ExecStart = lib.getExe (
            pkgs.writeShellApplication {
              name = "notify-failed-units";
              runtimeInputs = [ pkgs.libnotify ];
              text = ''
                failed=$({
                  systemctl --failed --plain --no-legend
                  systemctl --user --failed --plain --no-legend
                } | awk '{ print $1 }')
                if [ -n "$failed" ]; then
                  notify-send --urgency=critical --app-name=systemd "Failed units" \
                    "$failed"$'\n\nInspect with systemctl status <unit>.'
                fi
              '';
            }
          );
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };
    };
  };

  # Apps read this through the GTK portal; full theming comes later with Stylix.
  gtk = {
    enable = true;
    colorScheme = "dark";
  };

  # Tokyo Night variant to match kitty and VS Code.
  home.pointerCursor = {
    package = pkgs.simp1e-cursors;
    name = "Simp1e-Tokyo-Night-Light";
    size = 24;
    gtk.enable = true;
  };

  # Apps such as grimblast and Firefox save to these; without them they fall back to ~.
  xdg.userDirs = {
    enable = true;
    createDirectories = true;
  };

  # Owning the file means apps can no longer register handlers themselves; add them here.
  xdg.mimeApps = {
    enable = true;
    defaultApplications =
      openWith "org.pwmt.zathura-pdf-mupdf.desktop" [ "application/pdf" ]
      // openWith "thunar.desktop" [ "inode/directory" ]
      // openWith "imv.desktop" [
        "image/bmp"
        "image/gif"
        "image/jpeg"
        "image/png"
        "image/svg+xml"
        "image/tiff"
        "image/webp"
      ]
      // openWith "mpv.desktop" [
        "audio/aac"
        "audio/flac"
        "audio/mp4"
        "audio/mpeg"
        "audio/ogg"
        "audio/opus"
        "audio/wav"
        "video/mp4"
        "video/quicktime"
        "video/webm"
        "video/x-matroska"
        "video/x-msvideo"
      ]
      // openWith "firefox.desktop" [
        "text/html"
        "x-scheme-handler/http"
        "x-scheme-handler/https"
      ]
      // openWith "bitwarden.desktop" [ "x-scheme-handler/bitwarden" ];
  };

  wayland.windowManager.hyprland = {
    enable = true;
    # The NixOS module installs Hyprland and its portal.
    package = null;
    portalPackage = null;
    # UWSM starts graphical-session.target and imports the environment; this would duplicate it.
    systemd.enable = false;
    settings = {
      # Updates arrive through the flake, so the post-update changelog popup is noise.
      config = {
        ecosystem.no_update_news = true;
        general = {
          gaps_in = 0;
          gaps_out = 0;
        };
        # Show a plain dark background, not Hyprland's own wallpaper, until hyprpaper draws.
        misc = {
          disable_hyprland_logo = true;
          force_default_wallpaper = 0;
          # Fullscreen only: VRR can make VA panels flicker on the desktop.
          vrr = 2;
        };
      };
      monitor = [
        {
          output = "";
          mode = "preferred";
          position = "auto";
          scale = "auto";
        }
      ];
      # An overlay, not a window: floats at the bottom centre of every workspace and leaves focus where it was.
      window_rule = [
        {
          name = "keyboard-layout-overlay";
          match.title = "^keyboard-layout$";
          float = true;
          move = "(monitor_w-window_w)/2 monitor_h-window_h";
          pin = true;
          no_initial_focus = true;
          no_focus = true;
          border_size = 0;
          no_shadow = true;
          no_anim = true;
        }
      ];
      bind = [
        (bind "SUPER + RETURN" "hl.dsp.exec_cmd(\"kitty\")")
        (bind "SUPER + D" "hl.dsp.exec_cmd(\"hyprlauncher\")")
        (bind "SUPER + K" "hl.dsp.exec_cmd(\"${toggleKeyboardLayout}\")")

        (bind "SUPER + Q" "hl.dsp.window.close()")
        # Closes apps gracefully first; UWSM ends the session once Hyprland exits.
        (bind "SUPER + SHIFT + Q" "hl.dsp.exec_cmd(\"hyprshutdown\")")
        (bind "SUPER + V" "hl.dsp.window.float({ action = \"toggle\" })")
        (bind "SUPER + P" "hl.dsp.window.pseudo()")
        (bind "SUPER + J" "hl.dsp.layout(\"togglesplit\")")

        (bind "SUPER + left" "hl.dsp.focus({ direction = \"left\" })")
        (bind "SUPER + right" "hl.dsp.focus({ direction = \"right\" })")
        (bind "SUPER + up" "hl.dsp.focus({ direction = \"up\" })")
        (bind "SUPER + down" "hl.dsp.focus({ direction = \"down\" })")

        (bind "SUPER + S" "hl.dsp.workspace.toggle_special(\"magic\")")
        (bind "SUPER + SHIFT + S" "hl.dsp.window.move({ workspace = \"special:magic\" })")
        (bind "SUPER + mouse_down" "hl.dsp.focus({ workspace = \"e+1\" })")
        (bind "SUPER + mouse_up" "hl.dsp.focus({ workspace = \"e-1\" })")

        (bindWith { mouse = true; } "SUPER + mouse:272" "hl.dsp.window.drag()")
        (bindWith { mouse = true; } "SUPER + mouse:273" "hl.dsp.window.resize()")

        (repeatingMediaBind "XF86AudioRaiseVolume" "hl.dsp.exec_cmd(\"wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+\")")
        (repeatingMediaBind "XF86AudioLowerVolume" "hl.dsp.exec_cmd(\"wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-\")")
        (repeatingMediaBind "XF86AudioMute" "hl.dsp.exec_cmd(\"wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle\")")
        (repeatingMediaBind "XF86AudioMicMute" "hl.dsp.exec_cmd(\"wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle\")")
        (repeatingMediaBind "XF86MonBrightnessUp" "hl.dsp.exec_cmd(\"brightnessctl -e4 -n2 set 5%+\")")
        (repeatingMediaBind "XF86MonBrightnessDown" "hl.dsp.exec_cmd(\"brightnessctl -e4 -n2 set 5%-\")")

        (mediaBind "XF86AudioNext" "hl.dsp.exec_cmd(\"playerctl next\")")
        (mediaBind "XF86AudioPause" "hl.dsp.exec_cmd(\"playerctl play-pause\")")
        (mediaBind "XF86AudioPlay" "hl.dsp.exec_cmd(\"playerctl play-pause\")")
        (mediaBind "XF86AudioPrev" "hl.dsp.exec_cmd(\"playerctl previous\")")
      ]
      ++ workspaceBinds;
    };
  };

  programs = {
    # Hyprland sizes windows; a remembered maximized state reopens kitty over the tiling layout.
    kitty.settings.remember_window_size = "no";

    mpv.enable = true;
    yazi.enable = true;
    zathura.enable = true;

    waybar = {
      enable = true;
      systemd.enable = true;
      # Waybar's built-in config only uses Sway modules.
      settings.mainBar = {
        modules-left = [ "hyprland/workspaces" ];
        # Label workspaces from 0 to match their keys.
        "hyprland/workspaces" = {
          format = "{icon}";
          format-icons = lib.genAttrs (map toString (lib.range 1 10)) (id: toString (lib.toInt id - 1));
        };
        modules-center = [ "hyprland/window" ];
        modules-right = [
          "pulseaudio"
          "network"
          "clock"
          "tray"
        ];
      };
    };
  };

  services = {
    hyprlauncher = {
      enable = true;
      # Give each app its own scope, so restarting the launcher does not kill everything it opened.
      settings.finders.desktop_launch_prefix = "systemd-run --user --scope --quiet --";
    };
    mako.enable = true;
    hypridle = {
      enable = true;
      settings = {
        # Monitors can stay off across suspend; wake them on resume.
        general.after_sleep_cmd = "hyprctl dispatch 'hl.dsp.dpms({ action = \"on\" })'";
        listener = [
          {
            timeout = 300;
            on-timeout = "hyprctl dispatch 'hl.dsp.dpms({ action = \"off\" })'";
            on-resume = "hyprctl dispatch 'hl.dsp.dpms({ action = \"on\" })'";
          }
          {
            timeout = 900;
            on-timeout = "systemctl suspend";
          }
        ];
      };
    };
    hyprpolkitagent.enable = true;
    cliphist.enable = true;
    # Mounts USB drives on plug-in, since Yazi never mounts and Thunar only on click.
    udiskie.enable = true;
    hyprpaper = {
      enable = true;
      settings.wallpaper = [
        {
          monitor = "";
          path = "${./wallpaper.png}";
        }
      ];
    };
  };
}
