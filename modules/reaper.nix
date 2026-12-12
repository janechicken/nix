{
  config,
  inputs,
  pkgs,
  lib,
  ...
}:

let
  # PipeWire's JACK-compatible client library. `services.pipewire.jack.enable`
  # used to put it on the global `LD_LIBRARY_PATH`, which is deprecated because
  # it is impure; the clients below that need it point at it themselves instead.
  pipewireJack = pkgs.pipewire.jack;

  # REAPER links `libjack`; build it against PipeWire's implementation.
  reaper = pkgs.reaper.override { jackLibrary = pipewireJack; };

  # qjackctl links libjack2, which would look for a real `jackd` on a socket
  # PipeWire does not serve. Prepend PipeWire's libjack through its Qt wrapper.
  qjackctl = pkgs.qjackctl.overrideAttrs (old: {
    qtWrapperArgs = (old.qtWrapperArgs or [ ]) ++ [
      "--prefix"
      "LD_LIBRARY_PATH"
      ":"
      (lib.makeLibraryPath [ pipewireJack ])
    ];
  });
in
{
  environment.systemPackages = [
    reaper
    qjackctl
    # Provides `pw-jack`, for the remaining JACK clients (e.g. the
    # `lsp-plugins-*-jack` standalone binaries): `pw-jack lsp-plugins-...`.
    pipewireJack
  ]
  ++ (with pkgs; [
    lsp-plugins
    qpwgraph
  ])
  ++ lib.optionals pkgs.stdenv.hostPlatform.isx86_64 (
    with pkgs;
    [
      yabridge
      yabridgectl
    ]
  );
}
