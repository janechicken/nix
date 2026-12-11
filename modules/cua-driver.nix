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
# No arch gate: upstream publishes x86_64 and arm64 Linux builds.
# ===========================================================================
{
  pkgs,
  ...
}:

{
  home.packages = [ pkgs.cua-driver ];

  # The driver's own skill pack, symlinked where Antigravity looks for user
  # skills (T3 Code links this directory into the ACP profile, see
  # modules/antigravity.nix). The pack is a directory of markdown files
  # (`SKILL.md`, `LINUX.md`, `WORKFLOW.md`, `RUNTIME.md`, ...) shipped by
  # pkgs/cua-driver under $out/share/cua-driver/skills.
  home.file.".gemini/config/skills/cua-driver".source = "${pkgs.cua-driver}/share/cua-driver/skills";
}
