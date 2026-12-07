{
  config,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  # Camera capture for the ov08x40 sensor has no UVC node (/dev/video*), so
  # WebRTC must go through PipeWire/libcamera. nixpkgs' vesktop has no
  # `commandLineArgs` argument (its wrapper is a hand-written makeWrapper call),
  # so wrap the wrapped binary once more. `--add-flags` is additive for every
  # other switch/env, but Chromium keeps only the LAST `--enable-features`
  # (duplicates overwrite, they are not merged — verified against Electron 45),
  # and that wrapper already emits `--enable-features=WaylandWindowDecorations`
  # under NIXOS_OZONE_WL+WAYLAND_DISPLAY (both set on this host), so the same
  # switch is re-listed here or the Wayland decorations would be dropped.
  vesktopPipeWire = pkgs.symlinkJoin {
    name = "vesktop-${pkgs.vesktop.version}-pipewire-camera";
    paths = [ pkgs.vesktop ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram "$out/bin/vesktop" \
        --add-flags "--enable-features=WebRtcPipeWireCamera\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+,WaylandWindowDecorations}}"
    '';
    meta = pkgs.vesktop.meta;
  };
in
{
  imports = [ inputs.nixcord.homeModules.nixcord ];

  home.packages =
    if pkgs.stdenv.hostPlatform.isx86_64 then
      [
        pkgs.discover-overlay
        pkgs.arrpc
        (pkgs.discord.override {
          withVencord = true;
        })
      ]
    else
      [
        vesktopPipeWire
      ];
}
