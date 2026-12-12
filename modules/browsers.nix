{
  config,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  # Camera capture for the ov08x40 sensor has no UVC node (/dev/video*), so
  # WebRTC must go through PipeWire/libcamera.
  # Chromium keeps only the LAST `--enable-features` switch (duplicates
  # overwrite each other instead of merging — verified against Electron 45:
  # `--enable-features=A --enable-features=B` yields exactly `B`). make-brave.nix
  # emits its own switch and appends `commandLineArgs` after it, so this list
  # has to repeat everything that switch carried or it would be lost:
  #   * AcceleratedVideoDecodeLinuxGL/AcceleratedVideoEncoder — the default
  #     `enableFeatures` (enableVideoAcceleration = libvaSupport = isLinux;
  #     `enableFeatures` is a `let` binding, not an override argument).
  #   * WaylandWindowDecorations — appended there under
  #     NIXOS_OZONE_WL+WAYLAND_DISPLAY (set on both hosts). `commandLineArgs` is
  #     shell-escaped, so it cannot be made conditional; the flag is inert off
  #     Wayland. `--enable-wayland-ime=true` is a separate switch and survives.
  bravePipeWire = pkgs.brave.override {
    commandLineArgs = "--enable-features=WebRtcPipeWireCamera,AcceleratedVideoDecodeLinuxGL,AcceleratedVideoEncoder,WaylandWindowDecorations";
  };

  # Helium (flake input, not an overlay) is `pkgs.callPackage ./package.nix {}` and
  # takes a `commandLineArgs` argument, so no extra wrapper derivation is needed.
  # It is appended as a SECOND `--add-flags`, i.e. AFTER the
  # NIXOS_OZONE_WL+WAYLAND_DISPLAY expansion that carries
  # `--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations
  # --enable-wayland-ime=true` — so the flag lands in the position that wins, and
  # `WaylandWindowDecorations` has to be re-listed or it would be dropped by the
  # last-`--enable-features`-wins rule. `--enable-wayland-ime=true` is a separate
  # switch and survives. `commandLineArgs` is shell-escaped, so it cannot be made
  # conditional; the flag is inert off Wayland.
  heliumPipeWire = inputs.helium.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
    commandLineArgs = "--enable-features=WebRtcPipeWireCamera,WaylandWindowDecorations";
  };
in
{
  programs.librewolf = {
    enable = true;
    # `librewolf-bin` is NOT usable right now: its prebuilt tarball URL
    # (codeberg.org/api/packages/librewolf/generic/...) returns 404 for both
    # linux-x86_64 and linux-arm64. `pkgs.librewolf` is the from-source build and
    # is fully substituted from cache.nixos.org on both hosts — verified for
    # aarch64-linux (yogabook) and x86_64-linux (jane-pc), so nothing compiles
    # locally. If a nixpkgs bump ever lands before Hydra caches it, `nh home
    # build` on yogabook would start a multi-hour Firefox build: check the
    # dry-run first.
    package = pkgs.librewolf;
    nativeMessagingHosts = [ pkgs.keepassxc ];
    policies = {
      SearchEngines = {
        Default = "Startpage";
      };
    };

    profiles.jane = {
      search.force = true;
      extensions.packages = with inputs.firefox-addons.packages.${pkgs.stdenv.hostPlatform.system}; [
        keepassxc-browser
        darkreader
        sponsorblock
        fastforwardteam
        violentmonkey
        clearurls
        user-agent-string-switcher
        canvasblocker
      ];
      search.engines = {
        "Nix Packages" = {
          urls = [
            {
              template = "https://search.nixos.org/packages";
              params = [
                {
                  name = "type";
                  value = "packages";
                }
                {
                  name = "query";
                  value = "{searchTerms}";
                }
              ];
            }
          ];
          icon = "${pkgs.nixos-icons}/share/icons/hicolor/scalable/apps/nix-snowflake.svg";
          definedAliases = [ "@np" ];
        };
      };
      settings = {
        "privacy.resistFingerprinting" = false;
        "webgl.disabled" = false;
        "privacy.clearOnShutdown.downloads" = true;
        "privacy.clearOnShutdown.history" = false;
        "privacy.clearOnShutdown.cookies" = false;
        "privacy.sanitize.sanitizeOnShutdown" = false;
        "network.cookie.lifetimePolicy" = 0;
        "xpinstall.signatures.required" = false;
        # Permit WebRTC camera capture through PipeWire/libcamera instead of
        # requiring a plain UVC /dev/video* node.
        "media.webrtc.camera.allow-pipewire" = true;
        # 0 = never draw tabs in titlebar -> no CSD -> no Firefox-drawn
        # min/max/close buttons. Awesome hides the server titlebar anyway.
        "browser.tabs.inTitlebar" = 0;
      };
    };
  };

  # Default browser is intentionally left non-declarative: no `xdg.mimeApps`
  # here (`xdg.mimeApps.enable` defaults to false, so no read-only
  # `mimeapps.list` is generated) — pick it once from the desktop's own chooser,
  # e.g. `xdg-settings set default-web-browser librewolf.desktop`.

  home.packages = with pkgs; [
    bravePipeWire
    # `github:amaanq/helium-flake` (flake input, not a local overlay). Its
    # wrapper expands NIXOS_OZONE_WL + WAYLAND_DISPLAY into
    # `--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations
    # --enable-wayland-ime=true`; `heliumPipeWire` adds the PipeWire camera flag
    # on top (see the `let` block above). User-level
    # `--enable-features`/`--disable-features` overrides are opt-in only.
    heliumPipeWire
  ];
}
