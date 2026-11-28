{
  config,
  pkgs,
  inputs,
  lib,
  ...
}:

{
  imports = [
    ../../modules/desktop.nix
    ../../modules/hyprland-home.nix
    ../../modules/creative.nix
    ../../modules/git.nix
    ../../modules/spotify.nix
    ../../modules/discord.nix
    ../../modules/crypto.nix
    ../../modules/hex.nix
    ../../modules/gpg.nix
    ../../modules/u2f-keys.nix
    ../../modules/ssh.nix
    ../../modules/dolphin.nix
    ../../modules/chess.nix
    ../../modules/zed.nix
    ../../modules/pi.nix
    ../../modules/t3code.nix
    ../../modules/antigravity.nix
    ../../modules/messaging.nix
    ../../modules/syncthing.nix
    ../../modules/obsidian.nix
    ../../modules/renix.nix
    ../../modules/rea.nix
    ../../secrets/home-secrets.nix
  ];

  home.username = "jane";
  home.homeDirectory = "/home/jane";

  nixpkgs.config.permittedInsecurePackages = [
    "python3.13-ecdsa-0.19.2"
    "python3.14-ecdsa-0.19.2"
  ];

  home.stateVersion = "25.05";

  # Hyprland: 14" 1920x1200@60 OLED eDP @ 125% (previous 120 DPI X11 config),
  # 60Hz panel so VRR stays off, laptop features on.
  custom.hyprland = {
    monitors = [
      {
        output = "eDP-1";
        mode = "1920x1200@60";
        position = "0x0";
        scale = 1.25;
      }
    ];
    isLaptop = true;
    batteryName = "qcom-battmgr-bat";
    # The Mahua DTB exposes the lid switch as the "gpio-keys" input device
    # (`hyprctl devices` -> Switches), not the usual "Lid Switch".
    lidSwitchName = "gpio-keys";
    vrr = 0;
  };

  home.packages = with pkgs; [
    # `git push` over ssh needs the client binary; don't rely on it coming in
    # transitively.
    openssh
  ];

  # modules/git.nix signs every commit by default, but this host has no GPG key
  # provisioned (sops.secrets."gpg_key" is still commented out in
  # secrets/sops-nix.nix), so every `git commit` would fail. jane-pc has the key
  # and keeps signing on.
  programs.git.signing.signByDefault = lib.mkForce false;

  # Pin EasyEffects' output to the built-in speaker instead of following the
  # system default output device.
  #
  # `StreamOutputs.useDefaultOutputDevice` defaults to `true`, which makes
  # `Manager::refreshDefaultDevicesForEeDefault()` (pw_manager.cpp) call
  # `bestHardwareOutputDeviceName()` and set `outputDevice` to the
  # highest-`priority.session` hardware sink whenever the node list changes. The
  # mahua `Speaker` route sits at `1009` (UCM `PlaybackPriority 200`, the same
  # knob that keeps `HDMI0`/`HDMI1` at 721/705) while a connected A2DP headset is
  # `1010`, and `51-bluez-a2dp-only` (modules/audio.nix) auto-connects headsets
  # on boot — so a headset that is merely powered on always won, and every
  # EasyEffects start re-routed `ee_soe_output_level` to `bluez_output.*`: all
  # desktop audio to the buds, built-in speakers silent.
  #
  # Raising the speaker's `priority.session` above 1010 is *not* enough — tested
  # live with a WirePlumber `monitor.alsa.rules` override to 1100 (confirmed in
  # `pw-dump`), EasyEffects then *recorded* the speaker in `outputDevice` while
  # the actual graph link still went to `bluez_output.*`. Turning
  # `useDefaultOutputDevice` off is what makes EasyEffects put an explicit
  # target on its output stream; verified across three EasyEffects restarts with
  # the buds connected (`ee_soe_output_level ->
  # alsa_output.platform-sound.HiFi__Speaker__sink`).
  #
  # The headset stays reachable: pick it from EasyEffects' tray "Output Device"
  # menu, which sets `outputDevice` in its mutable KConfig DB (a later
  # `home-manager` activation re-applies this pin).
  services.easyeffects.settings = {
    StreamOutputs = {
      useDefaultOutputDevice = false;
      outputDevice = "alsa_output.platform-sound.HiFi__Speaker__sink";
    };
  };

  xdg.userDirs = {
    enable = true;
    createDirectories = true;
    setSessionVariables = false;
  };

  programs.home-manager.enable = true;
}
