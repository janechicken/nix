{
  ...
}:

let
  # ===========================================================================
  # Provider catalogs
  #
  # Both gateways are OpenAI-compatible (`@ai-sdk/openai-compatible`) and
  # stream reasoning on the `reasoning_content` channel. Ids, display names and
  # context windows below are the stable parts of each API; pricing is
  # deliberately omitted because both gateways run discounts, so a frozen card
  # would only be wrong.
  #
  # API keys come from sops-nix (`/run/secrets/*`) through OpenCode's
  # `{file:...}` substitution, which reads them at request time — nothing
  # secret is tracked here.
  # ===========================================================================

  mkModel =
    {
      name,
      context,
      variants,
      vision ? true,
    }:
    {
      inherit name;
      attachment = vision;
      reasoning = true;
      tool_call = true;
      modalities = {
        input = [ "text" ] ++ (if vision then [ "image" ] else [ ]);
        output = [ "text" ];
      };
      # Both gateways stream the reasoning trace on `reasoning_content`.
      interleaved = {
        field = "reasoning_content";
      };
      limit = {
        context = context;
        output = 32768;
      };
      inherit variants;
    };

  # Refuseless (https://docs.refuseless.com) serves a 1M window on everything
  # except Gemma, and accepts the `low|medium|high` effort scale.
  refuselessEfforts = {
    low = { };
    medium = { };
    high = { };
  };

  # CrowLLM (https://crowllm.com/v1) is 1M across the shelf and accepts
  # `low|high|max` — it has no `medium` equivalent.
  crowllmEfforts = {
    low = { };
    high = { };
    max = { };
  };
in
{
  # ===========================================================================
  # OpenCode coding agent (opencode.ai)
  #
  # Config: $XDG_CONFIG_HOME/opencode/opencode.json (settings) plus
  #         $XDG_CONFIG_HOME/opencode/AGENTS.md (global context).
  # Auth:   each provider reads its key via `{file:/run/secrets/...}`.
  # MCP:    managed centrally in T3 Code, so the per-harness integration is off.
  # ===========================================================================

  programs.opencode = {
    enable = true;

    # Fail activation rather than write an opencode.json that OpenCode 2.4.1
    # would reject against its bundled share/config.json schema.
    validateFiles.config = true;

    # MCP servers are registered in T3 Code, not per harness.
    enableMcpIntegration = false;

    # Written to $XDG_CONFIG_HOME/opencode/AGENTS.md.
    context = ''
      # Agent Identity

      Direct, precise coding assistant. No filler.

      # Hard Rules

      - Verify tool/subagent results before trusting them (stat, read output, run the test).
      - Unknown facts: look them up, never guess from training data.
      - Never emit a code block you have not read from the actual file.
      - This is NixOS: a missing system tool is `nix-shell -p <pkg>`, never apt/pip/npm.
    '';

    settings = {
      model = "refuseless/deepseek-v4.1-flash-fast";

      compaction = {
        auto = true;
        reserved = 16384;
      };

      provider = {
        refuseless = {
          npm = "@ai-sdk/openai-compatible";
          name = "Refuseless";
          options = {
            baseURL = "https://api.refuseless.com/v1";
            apiKey = "{file:/run/secrets/refuseless_api_key}";
          };
          models = {
            "deepseek-v4.1-flash-fast" = mkModel {
              name = "DeepSeek V4.1 Flash Fast";
              context = 1048576;
              variants = refuselessEfforts;
            };
            "deepseek-v4.1-flash-abliterated" = mkModel {
              name = "DeepSeek V4.1 Flash Abliterated";
              context = 1048576;
              variants = refuselessEfforts;
            };
            "deepseek-v4.1-flash-abliterated-fast" = mkModel {
              name = "DeepSeek V4.1 Flash Abliterated Fast";
              context = 1048576;
              variants = refuselessEfforts;
            };
            "glm-5.3-abliterated" = mkModel {
              name = "GLM 5.3 Abliterated";
              context = 1048576;
              variants = refuselessEfforts;
              # The only Refuseless model whose /v1/models entry reports
              # "vision": false; everything else on the shelf is multimodal.
              vision = false;
            };
            "glm-5.3-flash-abliterated" = mkModel {
              name = "GLM 5.3 Flash Abliterated";
              context = 1048576;
              variants = refuselessEfforts;
            };
            "kimi-k3.1-pro" = mkModel {
              name = "Kimi K3.1 Pro";
              context = 1048576;
              variants = refuselessEfforts;
            };
            "kimi-k3.1-pro-abliterated" = mkModel {
              name = "Kimi K3.1 Pro Abliterated";
              context = 1048576;
              variants = refuselessEfforts;
            };
            "minimax-m3.1-flash" = mkModel {
              name = "MiniMax M3.1 Flash";
              context = 1048576;
              variants = refuselessEfforts;
            };
            gemma-4-26b-storyteller = mkModel {
              name = "Gemma 4 26B Storyteller";
              context = 262144;
              variants = refuselessEfforts;
            };
          };
        };

        crowllm = {
          npm = "@ai-sdk/openai-compatible";
          name = "CrowLLM";
          options = {
            baseURL = "https://crowllm.com/v1";
            apiKey = "{file:/run/secrets/crowllm_api_key}";
          };
          models = {
            "deepseek-ai/deepseek-v4.1-flash-1017" = mkModel {
              name = "DeepSeek V4.1 Flash 1017 (deepseek-ai)";
              context = 1048576;
              variants = crowllmEfforts;
            };
            "deepseek-v4.1-flash" = mkModel {
              name = "DeepSeek V4.1 Flash";
              context = 1048576;
              variants = crowllmEfforts;
            };
            "deepseek-v4.1-flash-thinking" = mkModel {
              name = "DeepSeek V4.1 Flash Thinking";
              context = 1048576;
              variants = crowllmEfforts;
            };
            "deepseek-v4.1-flash-1017" = mkModel {
              name = "DeepSeek V4.1 Flash 1017";
              context = 1048576;
              variants = crowllmEfforts;
            };
            "deepseek-v4.1-flash-1017-thinking" = mkModel {
              name = "DeepSeek V4.1 Flash 1017 Thinking";
              context = 1048576;
              variants = crowllmEfforts;
            };
            deepseek-v4-flash = mkModel {
              name = "DeepSeek V4 Flash";
              context = 1048576;
              variants = crowllmEfforts;
            };
            deepseek-v4-flash-vision-exp = mkModel {
              name = "DeepSeek V4 Flash Vision Exp";
              context = 1048576;
              variants = crowllmEfforts;
            };
            deepseek-v4-flash-0731-thinking = mkModel {
              name = "DeepSeek V4 Flash 0731 Thinking";
              context = 1048576;
              variants = crowllmEfforts;
            };
            deepseek-v4-pro = mkModel {
              name = "DeepSeek V4 Pro";
              context = 1048576;
              variants = crowllmEfforts;
            };
            deepseek-v4-pro-0813 = mkModel {
              name = "DeepSeek V4 Pro 0813";
              context = 1048576;
              variants = crowllmEfforts;
            };
            "deepseek-v4.1-flash-abliterated" = mkModel {
              name = "DeepSeek V4.1 Flash Abliterated";
              context = 1048576;
              variants = crowllmEfforts;
            };
          };
        };
      };
    };
  };
}
