# AI features: setup & operations

Chef's Kiss AI runs on **free, shared models through public keyless gateways**. There is no account, key,
proxy or server to set up. Everything else in the app works fully offline.

| Feature | Where | Model call |
|---|---|---|
| Food scan (meal → calories, macros, allergens) | Scan tab → Meal | Vision + JSON |
| Ingredient scan (fridge/pantry → ingredients, ideas) | Scan tab → Ingredients | Vision + JSON |
| Recipe from a photo / web page / messy text | Add recipe → Scan a recipe, Import | Vision or text + JSON |
| Recipe generation | Add recipe → Create with AI | Text + JSON |
| Nutrition gap-filling for unknown ingredients | Recipe → Nutrition → "Estimate the rest with AI" | Text + JSON |

Recipe nutrition itself is computed **offline** from a USDA-derived reference table
(`packages/recipe_domain/lib/src/nutrition/food_catalog.dart`); AI only fills gaps when asked.

## Gateway chain (`lib/core/ai/chef_kiss_ai.dart`)

Same keyless chain as the VinR app (see VinR's `model.md`), checked 2026-12-12:

| # | Gateway | Base URL | Models | Photos | Notes |
|---|---|---|---|---|---|
| 1 | Kilo | `https://ai-gateway.kilo.ai/api/v1` | `nvidia/nemotron-3.5-super-vl:free`, `cohere/north-mini-code:free`, `reflection/beam-free`, `nvidia/nemotron-3.5-lightning:free` (photos: super-vl, `stealth/crouton-alpha`) | yes | ~200 requests/hour per internet address, counted in Settings. Gets `reasoning: {enabled: false}`. |
| 2 | GrexLabs | `https://api.grexlabs.in/v1` | `moonshotai/kimi-k4:free`, `deepseek/deepseek-v4:free`, `zhipu/glm-5.3:free` | no (unverified) | Whole reply arrives at once (2–7 s). Accepts JSON mode. |
| 3 | BlockRun | `https://blockrun.ai/api/v1` | `nvidia/nemotron-3-super-120b` | no (unverified) | Shared free capacity; thinks first (reasoning arrives in `reasoning_content`, not `content`). |

Rules:
- A busy (429) model rests 2 min; a failing / gone / wrong-shape model rests 1 min, and the next is tried.
- A gateway that says its free allowance is used up (`PROMOTION_MODEL_LIMIT_REACHED`) rests as a whole for 10 min
  (or longer if it says so): its other models would only say the same.
- A gateway that can't be reached is skipped. It rests 2 min only if another gateway answered (so the phone is
  online); if none can be reached the app says "out of reach" and nothing rests.
- Photos go only to models that can see (Kilo's). Requests that are invalid for every model (too large, refused)
  stop at once.
- Structured answers are asked for in the prompt plus JSON mode; a model that rejects `response_format` is asked
  again without it (`gateway_client.dart`). Every parsed value is re-validated client-side.

To re-check the free models, probe **one at a time with pauses**: parallel probing used up Kilo's quota in VinR.

## Privacy

Only what the user explicitly analyzes is sent: the photo, an optional note, pasted text, a web page's text, or
ingredient lines. Recipes, the food log and settings never leave the device. The free providers may log what they
receive; the in-app legal screen and `PRIVACY_POLICY.md` say so and name the gateways.

---

## Legacy: Claude client (not wired in)

`lib/core/ai/claude_client.dart` (a raw Anthropic Messages API client) is still in the tree and tested, but
`aiClientProvider` no longer uses it. The notes below describe it for anyone who wires a paid, no-logging
provider back in.

### How the Claude client makes requests

`lib/core/ai/claude_client.dart` is a small raw-HTTP client (Dart has no official Anthropic SDK). It follows
the SDKs' behavior:

- API version `2026-10-21`; no `temperature`/`top_p`/`top_k` (rejected on this version).
- Model `claude-opus-5-5` with adaptive thinking (the model default) and explicit `output_config.effort`
  (`medium` for scans and recipes, `low` for nutrition gap-filling).
- **Structured outputs** (`output_config.format` with a JSON schema) for every call — schemas live in
  `lib/core/ai/ai_prompts.dart`. All parsed values are re-validated client-side (clamped, defaulted).
- **Retries**: up to 2 on 408/409/429/5xx/network errors, honoring `x-should-retry`, `retry-after-ms` and
  `retry-after`; otherwise exponential backoff 0.5 s → 8 s with jitter. Server-requested waits longer than
  30 s fail fast with a friendly "rate limited" message instead of a frozen spinner.
- **Refusals** (`stop_reason: refusal`) and truncation (`max_tokens`) surface as typed failures, never as
  partial data. `fallbacks: "default"` lets Anthropic retry a declined request on its recommended fallback model.
- Images are sent before the text prompt; meals are downscaled to 1568 px, recipe pages to 2048 px so small
  print stays legible. HEIC and oversized originals are re-encoded on device.

Every request logs elapsed time, attempts and the `request-id` header (never prompts, photos or keys) through
`AppLogger`, which redacts recipe content.


### Claude cost guidance

A meal photo at 1568 px is roughly ⌈1568/28⌉ × ⌈1176/28⌉ ≈ 2,350 image tokens plus prompt and output. At current
Claude Opus 5.5 list prices that is on the order of a few US cents per scan — confirm against your usage dashboard
and set per-user limits in the proxy accordingly.
