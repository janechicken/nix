# Liquid Glass Quickshell: the pop-out system tray card. The 32px Waybar has
# no tray and no inline drawer (modules/hyprland-home.nix, `custom/tray`);
# clicking it runs `liquid-glass-tray-toggle`, which talks to this long-lived
# Quickshell instance over its IPC socket.
#
# Everything lives under modules/liquid-glass/:
#   shell.qml              Quickshell ShellRoot: the tray, nothing else
#   effects/TrayPopup.qml  Overlay-layer tray card, `tray` IPC target
#
# Hyprland blurs the card through the `quickshell-tray` namespace (layer rule
# `liquid-glass-layers` in modules/hyprland-home.nix).
{
  pkgs,
  ...
}:

let
  liquidGlassShell = pkgs.runCommand "liquid-glass-shell" { } ''
    mkdir -p $out/effects

    install -m644 ${./liquid-glass/shell.qml} $out/shell.qml
    install -m644 ${./liquid-glass/effects/TrayPopup.qml} $out/effects/TrayPopup.qml
  '';

  # Waybar's `custom/tray` runs this: it hands the toggle to the running shell
  # over Quickshell's IPC socket, so the bar never has to know where the shell
  # state lives.
  liquidGlassTrayToggle = pkgs.writeShellScriptBin "liquid-glass-tray-toggle" ''
    exec ${pkgs.quickshell}/bin/quickshell ipc -p ${liquidGlassShell}/shell.qml call tray toggle
  '';
in
{
  # Deliberately not gated behind `custom.hyprland.liquidGlass`: that switch
  # only controls the glass *look*, while the Waybar tray button must always
  # work.
  home.packages = [
    pkgs.quickshell
    liquidGlassTrayToggle
  ];

  # The shell talks to Hyprland over its IPC socket, so it belongs to the
  # compositor's own target rather than to graphical-session.target: it is
  # started by Hyprland (which pulls the target in) and stops with it.
  systemd.user.services.liquid-glass-tray = {
    Unit = {
      Description = "Liquid Glass Quickshell system tray pop-out";
      PartOf = [ "hyprland-session.target" ];
      After = [ "hyprland-session.target" ];
    };
    Service = {
      # `-p` takes the shell.qml entry point directly, so no config directory
      # under ~/.config/quickshell is involved.
      ExecStart = "${pkgs.quickshell}/bin/quickshell -p ${liquidGlassShell}/shell.qml";
      Restart = "on-failure";
      RestartSec = 2;
    };
    Install.WantedBy = [ "hyprland-session.target" ];
  };
}
