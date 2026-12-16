// Hides every model provider not in PI_ONLY_PROVIDERS, a comma-separated
// list. With the variable unset, every provider stays.

import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

// The built-in providers of pi 1.4. An empty model list removes a provider.
// The session_start pass also catches a provider that a newer pi adds.
const BUILTIN = [
	"amazon-bedrock", "ant-ling", "anthropic", "azure", "baseten", "cerebras",
	"cloudflare-ai-gateway", "cloudflare-workers-ai", "deepseek", "fireworks",
	"github-copilot", "google", "google-vertex", "groq", "huggingface",
	"kimi-coding", "meta", "minimax", "minimax-cn", "mistral", "moonshotai",
	"moonshotai-cn", "nvidia", "openai", "openai-codex", "opencode",
	"opencode-go", "openrouter", "qwen-token-plan", "qwen-token-plan-cn",
	"qwen-token-plan-individual", "radius", "together", "vercel-ai-gateway",
	"xai", "xiaomi", "xiaomi-token-plan-ams", "xiaomi-token-plan-cn",
	"xiaomi-token-plan-sgp", "zai", "zai-coding-cn",
];

export function keepList(raw: string | undefined): Set<string> {
	return new Set((raw ?? "").split(",").map((s) => s.trim()).filter(Boolean));
}

export default function (pi: ExtensionAPI) {
	const keep = keepList(process.env.PI_ONLY_PROVIDERS);
	if (keep.size === 0) return;

	const hidden = new Set<string>();
	function hide(id: string) {
		if (keep.has(id) || hidden.has(id)) return;
		hidden.add(id);
		pi.registerProvider(id, { models: [] });
	}

	for (const id of BUILTIN) hide(id);

	pi.on("session_start", (_event, ctx) => {
		for (const model of ctx.modelRegistry.getAll()) hide(model.provider);
	});
}
