{
  pkgs,
  inputs,
  ...
}:

let
  # Local provider extensions wired via --extension so pi loads them from the
  # repo tree; API keys come from sops-nix (/run/secrets/*), never tracked here.
  refuselessExtension = ../dotfiles/pi/extensions/refuseless-provider.ts;
  crowllmExtension = ../dotfiles/pi/extensions/crowllm-provider.ts;

  # Sourced by the pi wrapper. Each key is read from the sops-nix tmpfs only if
  # provisioned, so a host without it still launches pi (extensions fall back
  # to their bundled seed models).
  piEnv = pkgs.writeText "pi-env.sh" ''
    if [ -r /run/secrets/refuseless_api_key ]; then
      REFUSELESS_API_KEY="$(cat /run/secrets/refuseless_api_key)"
      export REFUSELESS_API_KEY
    fi
    if [ -r /run/secrets/crowllm_api_key ]; then
      CROWLLM_API_KEY="$(cat /run/secrets/crowllm_api_key)"
      export CROWLLM_API_KEY
    fi
  '';
in
{
  imports = [ inputs.pi-nix.homeManagerModules.default ];

  # Standalone Home Manager sets osConfig = lib.mkDefault null (priority 1000),
  # which causes pi-nix's `osConfig.wsl.enable or false` check to fail with a
  # type error. A plain definition (priority 100) cleanly overrides mkDefault null
  # without a conflicting-definitions error.
  _module.args.osConfig = {
    wsl.enable = false;
  };

  # ===========================================================================
  # pi coding agent (pi.dev)
  #
  # Package: pi.nix (github:lukasl-dev/pi.nix) — buildNpmPackage build with a
  #          Cachix binary cache (pi.cachix.org).
  # Config:  ~/.pi/agent (settings.json, mcp.json). Auth and other secrets stay
  #          in env vars fed by sops-nix; nothing secret is tracked here.
  # ===========================================================================

  programs.pi.coding-agent = {
    enable = true;

    # Appended to the system prompt via --append-system-prompt.
    rules = ''
      # Agent Identity

      Direct, precise coding assistant. No filler.

      # Hard Rules

      - Verify tool/subagent results before trusting them (stat, read output, run the test).
      - Unknown facts: look them up, never guess from training data.
      - Never emit a code block you have not read from the actual file.
      - This is NixOS: a missing system tool is `nix-shell -p <pkg>`, never apt/pip/npm.
    '';

    # Only local provider extensions (refuseless + crowllm); no remote packages.
    extensions = [
      refuselessExtension
      crowllmExtension
    ];

    settings = {
      defaultProvider = "crowllm";
      defaultModel = "deepseek-ai/deepseek-v4.1-flash-1017";
      hideThinkingBlock = true;
      compaction = {
        enabled = true;
        reserveTokens = 16384;
        keepRecentTokens = 20000;
      };
      retry = {
        enabled = true;
        maxRetries = 3;
      };
    };

    # Runtime env sourced by the wrapper (see piEnv above). A store-path string
    # is what the option's `path` type accepts; derivations are not paths.
    environment = "${piEnv}";
  };

  # IDA Pro (wrapper + ida-pro-mcp / idalib-mcp) and the REA MCP server are
  # wired up in modules/rea.nix — IDA 9.5 is native on both hosts, so there is
  # no arch gate left here.
}
