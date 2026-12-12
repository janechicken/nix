# NixOS system module for Hyprland (Wayland) — used on hosts migrating off X11/AwesomeWM.
# Keeps all overrides out of global overlays so cache.nixos.org hits remain intact.
{
  pkgs,
  ...
}:

{
  programs.hyprland = {
    enable = true;
    xwayland.enable = true;
  };

  # Boot straight into the session instead of stopping at a login prompt: after
  # the LUKS unlock (passphrase or FIDO2) tty1 logs `jane` in automatically and
  # modules/hyprland-home.nix starts the compositor from the login shell.
  #
  # `autologinOnce` is what makes this safe (nixos/modules/services/ttys/
  # getty.nix): it wraps getty in a script that passes `--autologin` only when
  # $TTY is tty1 *and* /run/agetty.autologged does not exist yet, then touches
  # that marker. So tty2..tty6 keep the normal login prompt, and logging out of
  # tty1 (or a session that fails to start) lands on a plain login prompt
  # rather than an autologin -> Hyprland -> logout loop. The marker is in /run,
  # so it resets on every boot.
  #
  # No display manager is enabled on either host (`services.displayManager` is
  # off), which is what leaves tty1 free for this.
  services.getty.autologinUser = "jane";
  services.getty.autologinOnce = true;

  # programs.hyprland enables xdg-desktop-portal-hyprland and sets hyprland-portals.conf;
  # add the GTK backend for FileChooser / Settings fallback.
  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };

  # GPU-accelerated Wayland lock screen + systemd user hypridle service.
  # Add FIDO2/U2F PAM support matching modules/fido.nix.
  programs.hyprlock.enable = true;
  security.pam.services.hyprlock.u2f.enable = true;

  # Polkit for GUI privilege elevation (paired with hyprpolkitagent in HM).
  security.polkit.enable = true;

  # Accessibility bus for `cua-driver` (modules/cua-driver.nix): this registers
  # the D-Bus activatable `org.a11y.Bus` service plus its `at-spi-dbus-bus.service`
  # user unit (`at-spi-bus-launcher`), which is what GTK/Qt/Electron apps talk to
  # for their accessibility trees. Without it the module instead exports
  # `NO_AT_BRIDGE=1` and `GTK_A11Y=none`, so no tree exists to read over D-Bus.
  services.gnome.at-spi2-core.enable = true;

  # Prefer native Wayland backends for Electron/Chromium, GTK, Qt, SDL, and Firefox/LibreWolf.
  environment.sessionVariables = {
    NIXOS_OZONE_WL = "1";
    GDK_BACKEND = "wayland,x11,*";
    QT_QPA_PLATFORM = "wayland;xcb";
    QT_WAYLAND_DISABLE_WINDOWDECORATION = "1";
    SDL_VIDEODRIVER = "wayland";
    CLUTTER_BACKEND = "wayland";
    MOZ_ENABLE_WAYLAND = "1";
  };
}
