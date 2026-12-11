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
    ../../modules/opencode.nix
    ../../modules/t3code.nix
    ../../modules/antigravity.nix
    ../../modules/messaging.nix
    ../../modules/syncthing.nix
    ../../modules/obsidian.nix
    ../../modules/renix.nix
    ../../modules/rea.nix
    ../../modules/cua-driver.nix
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
    # Blank the OLED after 3 min of inactivity (default 600 s) to cut idle
    # display + DPU draw sooner; lock stays at the default 300 s.
    idleDpmsTimeout = 180;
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

  # EasyEffects follows the output device that is actually connected, instead of
  # being pinned to the built-in speaker (b5542ea). The pin existed because
  # `StreamOutputs.useDefaultOutputDevice = true` makes
  # `Manager::refreshDefaultDevicesForEeDefault()` (pw_manager.cpp) pick the
  # highest-`priority.session` hardware sink — the mahua `Speaker` route is
  # `1009` while a connected A2DP headset is `1010` — and
  # `51-bluez-a2dp-only` (modules/audio.nix) used to auto-connect headsets, so a
  # headset that was merely powered on took every desktop stream while the
  # speakers stayed silent.
  #
  # The auto-connect is gone (`bluez5.auto-connect = []`), so a headset only
  # appears when it is explicitly connected from `bluetui` — which is exactly
  # when it should take over, and disconnecting it drops the sink and sends the
  # audio back to the speakers. Pinning `outputDevice` instead would keep
  # EasyEffects on the speaker forever, i.e. silence on the headset and a
  # volume/mute state on `easyeffects_sink` that no longer matches the device
  # that is playing (Waybar's `[MUTE]` desync).
  #
  # Written explicitly rather than left to the default so a stale
  # `useDefaultOutputDevice=false` in the mutable KConfig DB cannot survive.
  # `outputDevice` is deliberately *not* set: EasyEffects overwrites it from the
  # device list anyway, and keeping whatever the user last picked in the DB
  # leaves a sane fallback for the moment the daemon starts.
  services.easyeffects.settings.StreamOutputs.useDefaultOutputDevice = true;

  xdg.userDirs = {
    enable = true;
    createDirectories = true;
    setSessionVariables = false;
  };

  programs.home-manager.enable = true;
}
