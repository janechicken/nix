{
  config,
  pkgs,
  ...
}:

# ===========================================================================
# REA (Reverse Engineer Anything) + the IDA Pro deep-analysis provider.
#
# REA is a Node CLI/MCP server that drives agents through app, JS, .NET and
# native reverse engineering. Native binary analysis is delegated to a "deep
# analysis provider"; here that is IDA Pro 9.5 through ida-pro-mcp's headless
# `idalib-mcp` supervisor, so no IDA GUI needs to be running.
#
# Two pieces of configuration make that work:
#
# 1. `~/.config/rea/ida-mcp.json` — the provider registration REA reads from
#    `REA_IDA_MCP_CONFIG`. It is the exact schema in
#    dist/ida/IdaConfiguration.js: a *strict* object, so only
#    command/args/env/mode/timeoutMs (plus type/protocol/workspaceRoot/
#    sensitive) are allowed. `mode: "headless"` selects the database
#    supervisor protocol, and the IDA_MCP_* env vars match
#    ida_pro_mcp/idalib_supervisor.py. IDADIR points at the out-of-band IDA
#    install that pkgs.ida-pro wraps.
#
# 2. The `rea mcp` server itself. REA is a stdio MCP server;
#    `REA_ANALYSIS_PROVIDER=ida` pins the provider so no interactive
#    `rea setup` selection is needed. It is registered natively in T3 Code
#    (Settings -> MCP servers), not per harness from this repo.
#
# IDA Pro is native on both hosts (x86_64-linux on jane-pc, arm64 on the
# Snapdragon yogabook), so nothing here is arch-gated.
# ===========================================================================
let
  idaMcpRegistration = {
    command = "${pkgs.ida-pro}/bin/idalib-mcp";
    args = [
      "--stdio"
      "--max-workers"
      "1"
    ];
    mode = "headless";
    timeoutMs = 900000;
    env = {
      IDADIR = "${config.home.homeDirectory}/.local/opt/ida";
      # Matches idalib_supervisor.py's own defaults; spelled out so the
      # registration is self-documenting. Both are seconds.
      IDA_MCP_OPEN_TIMEOUT = "1800";
      IDA_MCP_WORKER_CALL_TIMEOUT = "900";
    };
  };
in
{
  home.packages = [
    pkgs.rea
    pkgs.ida-pro
  ];

  # Provider registration consumed through REA_IDA_MCP_CONFIG. `force` so the
  # declarative symlink replaces any hand-edited regular file left behind by
  # earlier workarounds (e.g. a manually exported PYTHONPATH).
  xdg.configFile."rea/ida-mcp.json" = {
    text = builtins.toJSON idaMcpRegistration;
    force = true;
  };

  # The desktop entry from pkgs.ida-pro carries `Icon=ida-pro`; the icon
  # itself lives next to the out-of-band install, so link it into the hicolor
  # theme out of store instead of copying a proprietary blob into the nix
  # store. The file is 128x128, matching the theme directory.
  xdg.dataFile."icons/hicolor/128x128/apps/ida-pro.png".source =
    config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/.local/opt/ida/appico.png";

  # The `rea` MCP server (`rea mcp`, with REA_ANALYSIS_PROVIDER=ida and
  # REA_IDA_MCP_CONFIG=${config.xdg.configHome}/rea/ida-mcp.json) is registered
  # natively in T3 Code (Settings -> MCP servers), so no per-harness MCP client
  # config is written here.

  # REA's own skill, symlinked where Antigravity looks for user skills
  # (T3 Code links this directory into the ACP profile, see modules/antigravity.nix).
  home.file.".gemini/config/skills/reverse-engineer-anything".source =
    "${pkgs.rea}/lib/rea/skills/reverse-engineer-anything";
}
