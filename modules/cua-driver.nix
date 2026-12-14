# ===========================================================================
# Cua Driver — the `cua-driver` computer-use driver (a Rust binary packaged in
# pkgs/cua-driver/ from upstream's prebuilt GitHub release).
#
# `cua-driver` is a stdio MCP server (`cua-driver mcp`) plus a CLI that
# snapshots an app's accessibility tree, acts on snapshot-bound element tokens
# and verifies the result. It is registered natively in T3 Code
# (Settings -> MCP servers) as
#
#   command: ${pkgs.cua-driver}/bin/cua-driver
#   args:    [ "mcp" ]
#   env:     CUA_DRIVER_RS_ENABLE_WAYLAND=1
#
# rather than per harness from this repo — the same arrangement as the `rea`
# server in modules/rea.nix. The env var is what selects the native Wayland
# backend; without it the driver stays on XWayland/X11, which on Hyprland sees
# no windows of interest.
#
# Headless clients (e.g. `t3code.service`) have no Wayland/X11 environment of
# their own, so the driver is split in two:
#
#   - `cua-driver.service` runs `cua-driver serve --socket <cache>/cua-driver/
#     cua-driver.sock` under `hyprland-session.target` with
#     CUA_DRIVER_RS_ENABLE_WAYLAND=1, inheriting the graphical session's
#     environment (WAYLAND_DISPLAY, HYPRLAND_INSTANCE_SIGNATURE, ...).
#   - The `cua-driver` wrapper in PATH proxies bare `cua-driver mcp` to that
#     daemon via `--socket` when the socket exists and the caller did not pass
#     its own socket/direct/help flag; every other invocation (CLI calls, or
#     `mcp` without a live daemon) execs the real binary unchanged.
#
# No arch gate: upstream publishes x86_64 and arm64 Linux builds.
# ===========================================================================
{
  config,
  lib,
  pkgs,
  ...
}:

let
  socketPath = "${config.xdg.cacheHome}/cua-driver/cua-driver.sock";

  cuaDriverWrapper = pkgs.writeShellApplication {
    name = "cua-driver";
    meta = {
      description = "Cua Driver wrapper that proxies `mcp` to the Wayland daemon socket";
      mainProgram = "cua-driver";
    };
    text = ''
      if [ "''${1:-}" = "mcp" ]; then
        for arg in "''${@:2}"; do
          case "$arg" in
            --socket|--socket=*|--direct|-h|--help)
              exec ${lib.getExe pkgs.cua-driver} "$@"
              ;;
          esac
        done
        if [ -S ${lib.escapeShellArg socketPath} ]; then
          shift
          exec ${lib.getExe pkgs.cua-driver} mcp --socket ${lib.escapeShellArg socketPath} "$@"
        fi
      fi
      exec ${lib.getExe pkgs.cua-driver} "$@"
    '';
  };

  cuaDriverWrapped = pkgs.symlinkJoin {
    name = "cua-driver-wrapped";
    paths = [ pkgs.cua-driver ];
    postBuild = ''
      rm "$out/bin/cua-driver"
      ln -s ${cuaDriverWrapper}/bin/cua-driver "$out/bin/cua-driver"
    '';
    meta = pkgs.cua-driver.meta;
  };
in
{
  home.packages = [ cuaDriverWrapped ];

  # The driver's own skill pack, symlinked where Antigravity looks for user
  # skills (T3 Code links this directory into the ACP profile, see
  # modules/antigravity.nix). The pack is a directory of markdown files
  # (`SKILL.md`, `LINUX.md`, `WORKFLOW.md`, `RUNTIME.md`, ...) shipped by
  # pkgs/cua-driver under $out/share/cua-driver/skills.
  home.file.".gemini/config/skills/cua-driver".source = "${pkgs.cua-driver}/share/cua-driver/skills";

  systemd.user.services.cua-driver = {
    Unit = {
      Description = "Cua Driver Wayland desktop automation daemon";
      PartOf = [ "hyprland-session.target" ];
      After = [ "hyprland-session.target" ];
    };
    Service = {
      Type = "simple";
      Environment = [ "CUA_DRIVER_RS_ENABLE_WAYLAND=1" ];
      ExecStart = "${lib.getExe pkgs.cua-driver} serve --socket ${socketPath}";
      Restart = "on-failure";
      RestartSec = 2;
    };
    Install = {
      WantedBy = [ "hyprland-session.target" ];
    };
  };
}
