/**
 * CrowLLM Provider Extension
 *
 * Registers CrowLLM (https://crowllm.com/v1) — an [OI]-compatible hosted
 * gateway — as a provider in pi.
 *
 * Auth: reads CROWLLM_API_KEY from the environment. The key is provisioned out
 *       of band (sops-nix secret `crowllm_api_key` -> /run/secrets, exported by
 *       the pi wrapper); it is never baked into this file or the Nix store.
 *
 * Sources (verified 2026-11-23):
 *   - https://crowllm.com/v1/models      (catalog)
 *   - https://crowllm.com/v1/chat/completions
 *
 * Behaviour:
 *   - `SEED` holds the 10 verified shelf DeepSeek models with their exact
 *     metadata (context window, max output, vision support, USD/1M pricing).
 *   - Discovery (`GET /v1/models`) is public. Catalog rows whose id is in
 *     `SEED` keep the seed's verified metadata; ids only the catalog knows
 *     about are appended with conservative defaults. A discovery failure
 *     (offline, gateway error, rejected key) leaves the seed catalog intact.
 *
 * Wire quirks carried per model (not settable through registerProvider):
 * chat completions want `max_tokens` rather than `max_completion_tokens` and
 * reject both `store` and strict-mode tool schemas.
 *
 * Thinking traces (probed 2026-12-02, streaming `delta` keys):
 *   - Only the `*-thinking` model ids stream reasoning, and they stream it on
 *     `delta.reasoning_content` (pi maps that to a `thinking` block).
 *   - The plain ids (`deepseek-v4.1-flash`, `deepseek-v4.1-flash-1017`, ...)
 *     reason internally — the stream reports `usage.completion_tokens_details.
 *     reasoning_tokens` — but their `delta` only ever carries `role` and
 *     `content`. No request parameter recovers the trace: `reasoning_effort`,
 *     `thinking: {type: "enabled"}` and `reasoning: {effort}` were each
 *     verified against both `thinkingFormat` shapes and the gateway accepts
 *     them all while still omitting `reasoning_content`. So a plain id can
 *     never produce a pi `thinking` block; pick the `-thinking` sibling.
 *   - `thinkingFormat: "openai"` (plain `reasoning_effort`) is enough for the
 *     `-thinking` ids; the `deepseek` format's extra `thinking.type` adds
 *     nothing observable.
 */

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const BASE_URL = "https://crowllm.com/v1";
const API_KEY_ENV = "CROWLLM_API_KEY";

const DEFAULT_CONTEXT_WINDOW = 1_048_576;
const DEFAULT_MAX_TOKENS = 32_768;
const ZERO_COST = { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 };

type ThinkingLevelMap = {
  minimal: null;
  low: "low";
  medium: null;
  high: "high";
  max: "max";
};

type ModelCompat = {
  supportsStore: false;
  maxTokensField: "max_tokens";
  requiresReasoningContentOnAssistantMessages: true;
  thinkingFormat: "openai";
  supportsReasoningEffort: true;
  supportsStrictMode: false;
};

interface ProviderModel {
  id: string;
  name: string;
  reasoning: boolean;
  thinkingLevelMap: ThinkingLevelMap;
  input: ("text" | "image")[];
  cost: {
    input: number;
    output: number;
    cacheRead: number;
    cacheWrite: number;
  };
  contextWindow: number;
  maxTokens: number;
  compat: ModelCompat;
}

// CrowLLM exposes `off|low|high|max` effort; minimal and medium have no
// equivalent and are marked unsupported (null) so pi never sends them.
const THINKING_LEVEL_MAP: ThinkingLevelMap = {
  minimal: null,
  low: "low",
  medium: null,
  high: "high",
  max: "max",
};

// `supportsReasoningEffort: true` is explicit rather than left to pi's URL
// auto-detection: it is what makes the `openai` thinking format actually emit
// `reasoning_effort`, and the gateway honors it.
const COMPAT: ModelCompat = {
  supportsStore: false,
  maxTokensField: "max_tokens",
  requiresReasoningContentOnAssistantMessages: true,
  thinkingFormat: "openai",
  supportsReasoningEffort: true,
  supportsStrictMode: false,
};

/** Verified shelf models (maxTokens capped to 32768 so CrowLLM pre-auth holds stay small). */
const SEED: ProviderModel[] = [
  // Primary model: the `deepseek-ai/` namespaced id (still published in
  // GET /v1/models) and the default in modules/pi.nix + modules/antigravity.nix.
  {
    id: "deepseek-ai/deepseek-v4.1-flash-1017",
    name: "DeepSeek V4.1 Flash 1017 (deepseek-ai)",
    reasoning: true,
    thinkingLevelMap: THINKING_LEVEL_MAP,
    input: ["text", "image"],
    cost: { input: 0.3, output: 1.2, cacheRead: 0.01, cacheWrite: 0 },
    contextWindow: 1_048_576,
    maxTokens: 32_768,
    compat: COMPAT,
  },
  {
    id: "deepseek-v4.1-flash",
    name: "DeepSeek V4.1 Flash",
    reasoning: true,
    thinkingLevelMap: THINKING_LEVEL_MAP,
    input: ["text", "image"],
    cost: { input: 0.25, output: 1.15, cacheRead: 0.01, cacheWrite: 0 },
    contextWindow: 1_048_576,
    maxTokens: 32_768,
    compat: COMPAT,
  },
  {
    id: "deepseek-v4.1-flash-thinking",
    name: "DeepSeek V4.1 Flash Thinking",
    reasoning: true,
    thinkingLevelMap: THINKING_LEVEL_MAP,
    input: ["text", "image"],
    cost: { input: 0.25, output: 1.15, cacheRead: 0.01, cacheWrite: 0 },
    contextWindow: 1_048_576,
    maxTokens: 32_768,
    compat: COMPAT,
  },
  {
    id: "deepseek-v4.1-flash-1017",
    name: "DeepSeek V4.1 Flash 1017",
    reasoning: true,
    thinkingLevelMap: THINKING_LEVEL_MAP,
    input: ["text", "image"],
    cost: { input: 0.3, output: 1.2, cacheRead: 0.01, cacheWrite: 0 },
    contextWindow: 1_048_576,
    maxTokens: 32_768,
    compat: COMPAT,
  },
  // The only unnamespaced v4.1 1017 id that streams `delta.reasoning_content`;
  // the plain `deepseek-v4.1-flash-1017` above never does.
  {
    id: "deepseek-v4.1-flash-1017-thinking",
    name: "DeepSeek V4.1 Flash 1017 Thinking",
    reasoning: true,
    thinkingLevelMap: THINKING_LEVEL_MAP,
    input: ["text", "image"],
    cost: { input: 0.3, output: 1.2, cacheRead: 0.01, cacheWrite: 0 },
    contextWindow: 1_048_576,
    maxTokens: 32_768,
    compat: COMPAT,
  },
  {
    id: "deepseek-v4-flash",
    name: "DeepSeek V4 Flash",
    reasoning: true,
    thinkingLevelMap: THINKING_LEVEL_MAP,
    input: ["text", "image"],
    cost: { input: 0.14, output: 0.55, cacheRead: 0.01, cacheWrite: 0 },
    contextWindow: 1_048_576,
    maxTokens: 32_768,
    compat: COMPAT,
  },
  {
    id: "deepseek-v4-flash-vision-exp",
    name: "DeepSeek V4 Flash Vision Exp",
    reasoning: true,
    thinkingLevelMap: THINKING_LEVEL_MAP,
    input: ["text", "image"],
    cost: { input: 0.15, output: 0.6, cacheRead: 0.02, cacheWrite: 0 },
    contextWindow: 1_048_576,
    maxTokens: 32_768,
    compat: COMPAT,
  },
  {
    id: "deepseek-v4-flash-0731-thinking",
    name: "DeepSeek V4 Flash 0731 Thinking",
    reasoning: true,
    thinkingLevelMap: THINKING_LEVEL_MAP,
    input: ["text"],
    cost: { input: 0.1, output: 0.99, cacheRead: 0.01, cacheWrite: 0 },
    contextWindow: 1_048_576,
    maxTokens: 32_768,
    compat: COMPAT,
  },
  {
    id: "deepseek-v4-pro",
    name: "DeepSeek V4 Pro",
    reasoning: true,
    thinkingLevelMap: THINKING_LEVEL_MAP,
    input: ["text"],
    cost: { input: 0.55, output: 1.8, cacheRead: 0.06, cacheWrite: 0 },
    contextWindow: 1_048_576,
    maxTokens: 32_768,
    compat: COMPAT,
  },
  {
    id: "deepseek-v4-pro-0813",
    name: "DeepSeek V4 Pro 0813",
    reasoning: true,
    thinkingLevelMap: THINKING_LEVEL_MAP,
    input: ["text"],
    cost: { input: 1.19, output: 2.29, cacheRead: 0.1, cacheWrite: 0 },
    contextWindow: 1_048_576,
    maxTokens: 32_768,
    compat: COMPAT,
  },
  {
    id: "deepseek-v4.1-flash-abliterated",
    name: "DeepSeek V4.1 Flash Abliterated",
    reasoning: true,
    thinkingLevelMap: THINKING_LEVEL_MAP,
    input: ["text"],
    cost: { input: 0.99, output: 1.99, cacheRead: 0.1, cacheWrite: 0 },
    contextWindow: 1_048_576,
    maxTokens: 32_768,
    compat: COMPAT,
  },
];

/** A model the catalog lists but the seed does not describe. */
function unseededModel(id: string): ProviderModel {
  return {
    id,
    name: id,
    reasoning: true,
    thinkingLevelMap: THINKING_LEVEL_MAP,
    input: ["text"],
    cost: ZERO_COST,
    contextWindow: DEFAULT_CONTEXT_WINDOW,
    maxTokens: DEFAULT_MAX_TOKENS,
    compat: COMPAT,
  };
}

/** GET /v1/models — public; returns the ids CrowLLM currently serves. */
async function fetchCatalogIds(
  apiKey: string | undefined,
): Promise<string[]> {
  const response = await fetch(`${BASE_URL}/models`, {
    headers: apiKey ? { Authorization: `Bearer ${apiKey}` } : {},
    signal: AbortSignal.timeout(30_000),
  });
  if (!response.ok) {
    throw new Error(`GET /models failed: HTTP ${response.status}`);
  }
  const payload = (await response.json()) as { data?: unknown };
  if (!Array.isArray(payload.data))
    throw new Error("GET /models returned no data array");
  return payload.data
    .map((row) =>
      row && typeof row === "object" ? (row as { id?: unknown }).id : undefined,
    )
    .filter((id): id is string => typeof id === "string" && id.length > 0);
}

/** Seed first (verified metadata), then catalog-only ids in catalog order. */
function mergeWithCatalog(catalogIds: string[]): ProviderModel[] {
  const known = new Set(SEED.map((model) => model.id));
  const extra = catalogIds
    .filter((id) => !known.has(id))
    .filter((id, index, ids) => ids.indexOf(id) === index)
    .map(unseededModel);
  return [...SEED, ...extra];
}

export default async function (pi: ExtensionAPI) {
  const apiKey = process.env[API_KEY_ENV];
  let models = SEED;

  if (apiKey) {
    try {
      const catalogIds = await fetchCatalogIds(apiKey);
      if (catalogIds.length > 0) models = mergeWithCatalog(catalogIds);
    } catch (error) {
      console.error(
        `[crowllm-provider] catalog discovery failed, using seed models: ${
          error instanceof Error ? error.message : String(error)
        }`,
      );
    }
  } else {
    console.error(
      `[crowllm-provider] ${API_KEY_ENV} not set — registered seed models only. ` +
        `Provision the sops-nix secret crowllm_api_key (/run/secrets/crowllm_api_key) and /reload.`,
    );
  }

  pi.registerProvider("crowllm", {
    name: "CrowLLM",
    baseUrl: BASE_URL,
    apiKey: `$${API_KEY_ENV}`,
    api: "openai-completions",
    models,
  });
}
