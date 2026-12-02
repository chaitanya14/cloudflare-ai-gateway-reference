# Cloudflare AI Gateway — Capability Reference

A precise reference of what Cloudflare AI Gateway offers, what it doesn't, how each feature works, and what it costs.

- **Sources:** Cloudflare developer docs (developers.cloudflare.com/ai-gateway, /workers, /workers-ai) and hands-on calls against a live gateway.
- **As of:** 2026-12-02. Cloudflare changes fast — re-verify before relying on limits or prices.
- **Placeholders:** `{account_id}`, `{gateway}`, `<CF_TOKEN>`.

**Legend:** ✅ available · ⚠️ available with caveats · ❌ not available / not documented · 🧪 verified by a live call · 📄 from docs only

---

## Contents

1. [Summary matrix](#1-summary-matrix)
2. [Authentication model](#2-authentication-model)
3. [Endpoints](#3-endpoints)
4. [Models & providers](#4-models--providers)
5. [Per-request controls (headers)](#5-per-request-controls-headers)
6. [Rate limits & spend limits](#6-rate-limits--spend-limits)
7. [Guardrails](#7-guardrails)
8. [Dynamic routing](#8-dynamic-routing)
9. [Fallback & load balancing across providers](#9-fallback--load-balancing-across-providers)
10. [Azure OpenAI](#10-azure-openai)
11. [Multi-tenancy (per-client base URLs)](#11-multi-tenancy-per-client-base-urls)
12. [Client authentication: OAuth, client IDs, Entra, M2M](#12-client-authentication-oauth-client-ids-entra-m2m)
13. [Worker-in-front pattern](#13-worker-in-front-pattern)
14. [Logs, cost data & export](#14-logs-cost-data--export)
15. [Overhead vs calling providers directly](#15-overhead-vs-calling-providers-directly)
16. [Pricing](#16-pricing)
17. [Limits](#17-limits)
18. [Gotchas](#18-gotchas)
19. [Open questions](#19-open-questions)

---

## 1. Summary matrix

| Capability | Status | Notes |
|---|---|---|
| One API for OpenAI, Anthropic, Google, xAI, Workers AI… | ✅ 🧪 | Change only the `model` string |
| Pay providers through Cloudflare (Unified Billing) | ✅ 🧪 | No markup; 5% fee on credit purchases |
| Bring your own provider keys (BYOK) | ✅ | $0 Cloudflare inference fee |
| Response caching | ⚠️ 🧪 | Works on `gateway.ai.cloudflare.com` endpoints only, not `/ai/v1/*` |
| Request logging + cost/tokens per request | ✅ 🧪 | Cost is an estimate |
| Custom metadata (tenant/user tags) | ✅ 🧪 | Max 10 keys |
| Retries / timeouts | ✅ | Per request or gateway-wide |
| Gateway-wide rate limiting | ✅ | Request count only; no per-user split |
| Per-user / per-tenant rate & spend limits | ✅ | Via metadata (spend limits, dynamic routes) |
| Token-based (TPM) rate limiting | ❌ | |
| Guardrails (safety + prompt injection) | ⚠️ | Adds ~500 ms; not enforced on streamed responses on `/ai/v1/*` |
| DLP (sensitive data detection) | ✅ | Free; per gateway |
| Dynamic routing (A/B, conditional, fallback) | ⚠️ | Requires BYOK keys; chat-completions format only |
| Automatic cross-provider failover for the same model | ❌ | Must be configured (aliases, dynamic routes) |
| Health-aware load balancing | ⚠️ | Only Auto Router excludes unhealthy providers |
| Azure OpenAI | ⚠️ | Provider-native path only, BYOK only |
| Custom domain per gateway | ✅ | Not on `api.cloudflare.com` endpoints |
| Token scoped to a single gateway | ❌ | Tokens work on every gateway in the account |
| OAuth/OIDC for human clients | ⚠️ | Via Cloudflare Access on a custom domain |
| OAuth2 client-credentials (M2M) from your IdP | ❌ | Use a Worker in front |
| Export cost data to your own storage | ✅ | Logpush (encrypted) or Logs API |
| Unified Billing invoice / credit-usage export | ❌ | |
| Published latency overhead / SLA | ❌ | |

---

## 2. Authentication model

Two independent layers:

| Layer | Purpose | Options |
|---|---|---|
| **Client → gateway** | Who may use the gateway | Cloudflare API token (`Authorization: Bearer` on `api.cloudflare.com`; `cf-aig-authorization: Bearer` on `gateway.ai.cloudflare.com`), or a Cloudflare Access JWT on a custom domain (§12) |
| **Gateway → provider** | How the provider is paid | **Unified Billing** (Cloudflare's provider accounts, charged to CF credits) or **BYOK** (your key, stored in the gateway or sent per request) |

Provider credential precedence: key sent in the request → stored BYOK key (alias `default`) → Unified Billing. Disable the fallback with gateway setting `byok_only: true` or header `cf-aig-no-wholesale: true`.

Gateway authentication **cannot be turned off** once enabled.

### Token permissions

| Task | Permission |
|---|---|
| Call models on `/ai/v1/*`, `/ai/run` | Workers AI → Read |
| Send traffic through gateways | AI Gateway → Run |
| Read/change gateway config, logs, provider keys | AI Gateway → Edit |
| GraphQL analytics | Account Analytics → Read |

AI Gateway Read/Run/Edit **cannot be restricted to one gateway**.

Wrangler has **no AI Gateway commands**; manage gateways with the REST API.

---

## 3. Endpoints

| Endpoint | Format | Status |
|---|---|---|
| `POST https://api.cloudflare.com/client/v4/accounts/{account_id}/ai/v1/chat/completions` + header `cf-aig-gateway-id: {gateway}` | OpenAI Chat Completions | ✅ 🧪 |
| `POST .../ai/v1/responses` | OpenAI Responses — `input` is a **string or array**; use `max_output_tokens` | ✅ 🧪 |
| `POST .../ai/v1/messages` | Anthropic Messages | ✅ 🧪 |
| `POST .../ai/run/@cf/{author}/{model}` | Workers AI native (needs `cf-aig-gateway-id`) | ✅ 🧪 |
| `POST https://gateway.ai.cloudflare.com/v1/{account_id}/{gateway}/compat/chat/completions` | OpenAI-compatible, multi-provider | ✅ 🧪 |
| `https://gateway.ai.cloudflare.com/v1/{account_id}/{gateway}/{provider}/...` | Provider-native passthrough | ✅ 📄 |
| Universal endpoint (JSON array of steps) | Ordered fallback | ⚠️ deprecated |
| `wss://gateway.ai.cloudflare.com/v1/{account_id}/{gateway}` | WebSocket | ✅ 📄 |

Example:

```bash
curl https://api.cloudflare.com/client/v4/accounts/{account_id}/ai/v1/responses \
  -H "Authorization: Bearer <CF_TOKEN>" \
  -H "cf-aig-gateway-id: {gateway}" \
  -H "Content-Type: application/json" \
  -d '{"model":"openai/gpt-4.1","input":"What is Cloudflare?","max_output_tokens":512}'
```

---

## 4. Models & providers

Naming: third-party `author/model` (e.g. `openai/gpt-4.1`); Workers AI `@cf/author/model`; dynamic routes `dynamic/<name>`; aliases `custom/<name>`; Auto Router `cloudflare/auto`.

| Model | Result |
|---|---|
| `openai/gpt-4.1`, `openai/gpt-4.1-mini` | ✅ 🧪 |
| `anthropic/claude-sonnet-4.6` | ✅ 🧪 |
| `anthropic/claude-sonnet-4` | ❌ 🧪 deprecated |
| `google/gemini-3-flash`, `google/gemini-2.5-flash-lite` | ✅ 🧪 (served via `google-vertex-ai`) |
| `google/gemini-2.5-flash` | ⚠️ 🧪 failed with very small `max_tokens` |
| `xai/grok-3-mini` | ❌ 🧪 model not found |
| `@cf/meta/llama-3.1-8b-instruct` via `/ai/run` | ✅ 🧪 |

Unified Billing providers: OpenAI, Anthropic, Google AI Studio, Google Vertex AI, xAI, Groq.
Catalog: https://developers.cloudflare.com/ai/models/

---

## 5. Per-request controls (headers)

| Header | Values | Effect |
|---|---|---|
| `cf-aig-cache-ttl` | seconds (min 60, max 1 month) | Cache response |
| `cf-aig-skip-cache` | `true` | Bypass cache |
| `cf-aig-cache-key` | string | Custom cache key |
| `cf-aig-metadata` | JSON, ≤10 keys, string/number/bool, ≤12,288 bytes | Tags for logs, limits, routing |
| `cf-aig-collect-log` | `true`/`false` | Override logging |
| `cf-aig-collect-log-payload` | `false` | Log metadata only, no bodies |
| `cf-aig-request-timeout` | ms | Timeout to first byte |
| `cf-aig-max-attempts` | ≤5 | Retries |
| `cf-aig-retry-delay` | ms, ≤60000 | Delay between retries |
| `cf-aig-backoff` | `constant` / `linear` / `exponential` | Retry backoff |
| `cf-aig-custom-cost` | JSON per-token rates | Override logged cost |
| `cf-aig-no-wholesale` | `true` | Never use Unified Billing |
| `cf-aig-byok-alias` | alias | Choose stored key (provider-native only) |

Response headers: `cf-aig-log-id`, `cf-aig-request-id`, `cf-aig-event-id`, `cf-aig-trace-id`, `cf-aig-cache-status` (HIT/MISS), `cf-aig-step`, `cf-aig-model`, `cf-aig-provider`, `cf-aig-dlp`.

> ⚠️ 🧪 Caching works on `gateway.ai.cloudflare.com` endpoints. The `/ai/v1/*` endpoints ignore cache headers (`cache-control: no-store`).

---

## 6. Rate limits & spend limits

| Level | Limits | Scope | Per user/tenant? |
|---|---|---|---|
| **Gateway rate limit** | Request count per interval; fixed or sliding window | Whole gateway | ❌ |
| **Dynamic route — Rate Limit node** | Requests **or** dollars per window (seconds) | Keyed on `metadata.<key>` | ✅ |
| **Dynamic route — Budget Limit** | Dollars | Route | ✅ via key |
| **Spend limits** (≤20 rules/gateway) | Dollars, rolling or fixed window | Split/filter by provider, model, metadata key | ✅ |
| Per provider key | `rate_limit` / `rate_limit_period` fields exist in the API | — | ❓ undocumented |

- Exceeded → **HTTP 429**. Dynamic routes can instead route to a fallback (e.g. cheaper model).
- Spend limits are eventually consistent (bursts can briefly overshoot); apply to Unified Billing and BYOK.
- ❌ Token-based limits, ❌ rate-limit response headers, ❓ whether cache hits count.
- Unified Billing has a platform cap of **200 requests / 60 s per gateway** (error 2018); BYOK is exempt.
- **Cost: free.**

---

## 7. Guardrails

**Categories** (Llama Guard 3 8B): S1 Violent Crimes · S2 Non-Violent Crimes · S3 Sex-Related Crimes · S4 Child Sexual Exploitation · S5 Defamation · S6 Specialized Advice · S7 Privacy · S8 Intellectual Property · S9 Indiscriminate Weapons · S10 Hate · S11 Suicide & Self-Harm · S12 Sexual Content · S13 Elections · S14 Code Interpreter Abuse.
**P1 Prompt Injection** (Prompt Guard 2 86M).

| Aspect | Detail |
|---|---|
| Granularity | One policy per gateway; each category set to **Flag / Block / Ignore**, separately for prompts and responses |
| Per-request override | ❌ |
| Blocked response | Error `2016` (prompt) / `2017` (response) |
| Latency | ~**500 ms** per request; more for long inputs (chunked) |
| Streaming | Prompts enforced. Responses on `/ai/v1/*`: evaluated and logged, **not blocked**. On `gateway.ai.cloudflare.com`: buffered, returned non-streamed |
| Model types | Text generation: prompt + response. Embeddings / unknown: prompt only |
| Languages | EN, FR, DE, HI, IT, PT, ES, TH |
| Outage behaviour | Block categories → request blocked; Flag-only → passes unchecked |
| API | `PUT /accounts/{account_id}/ai-gateway/gateways/{gateway}` with `"guardrails": {"prompt": {...}, "response": {...}}` — omitting `guardrails` disables it |

**Cost** (Workers AI, billed even with BYOK): Llama Guard **$0.484 / M input tokens**, $0.030 / M output tokens. 10,000 free neurons/day; $0.011 per 1,000 neurons after. Prompt Guard price not published.
Estimate: 500-token prompt + 500-token response checked ≈ **$0.48 per 1,000 requests**; free tier ≈ 225 such requests/day.

---

## 8. Dynamic routing

A named, versioned flow invoked with `model: "dynamic/<name>"`.

**Prerequisites:** gateway authentication on; **provider keys stored via BYOK**.

**Where it works:** `/ai/v1/chat/completions`, `compat/chat/completions`, Workers AI binding. ❌ `/ai/run` (400/7003), ❌ Anthropic Messages format. `/responses` not documented.

| Node | Properties | Outputs |
|---|---|---|
| Start | — | `next` |
| Conditional | conditions on `metadata.<key>` | `true` / `false` |
| Percentage | — | ≤5 branches summing to 100% |
| Model | provider, model, timeout (ms), retries | `success` / `fallback` |
| Rate Limit | `limitType` count\|cost, `key`, `limit`, `window` (s) | `success` / `fallback` |
| End | — | last successful response |

- Conditions read **metadata only** (not body, headers or prompt). Operators: `$eq $ne $in $and $or $not $contains`.
- Every save creates a version; deploy to go live; instant rollback.
- Response headers: `cf-aig-model`, `cf-aig-provider`.
- Not documented: route/node limits, which errors trigger fallback, route-management API paths.
- **Cost:** free (pay for models used).

---

## 9. Fallback & load balancing across providers

**Not automatic.** `anthropic/claude-sonnet-4.6` won't fail over to Bedrock/Vertex, and `openai/*` won't fail over to Azure, unless configured.

| Option | Fallback | Load balancing | Health-aware |
|---|---|---|---|
| **Model alias** `custom/<name>` | ✅ ordered "until one responds"; per-model `providers` list sets provider order | ❌ (Smart routing picks per request) | ❓ |
| **Dynamic route** | ✅ Model `fallback` chain | ⚠️ random % split | ❌ |
| **Auto Router** `cloudflare/auto` | ✅ next-ranked model | quality vs cost | ✅ unhealthy providers excluded, auto-restored |
| Universal endpoint (deprecated) | ✅ array order, after retries | ❌ | ❌ |

- Fallback triggers: "an error" or timeout; exact status codes not documented.
- ❌ Circuit breaking, error-rate thresholds, weighted round-robin.
- Model aliases: 100/gateway, 1–50 models each. Auto Router supports session affinity (`cf-aig-session-id`).

---

## 10. Azure OpenAI

```
POST https://gateway.ai.cloudflare.com/v1/{account_id}/{gateway}/azure-openai/{resource}/{deployment}/chat/completions?api-version=2023-05-15
cf-aig-authorization: Bearer <CF_TOKEN>
api-key: <AZURE_KEY>          # omit to use a stored BYOK key
```

| Capability | Status |
|---|---|
| Provider-native path | ✅ |
| Stored key (BYOK) | ✅ |
| Unified `/ai/v1/*` or `compat` endpoints | ❌ |
| Unified Billing | ❌ — billed by Microsoft; $0 Cloudflare fee |
| Aliases / dynamic routes / Auto Router | ❌ not documented |
| Automatic OpenAI → Azure failover | ❌ — implement in a Worker |
| Caching, logging, rate limits, guardrails, DLP | ✅ |
| Cost tracking | ⚠️ deployment names may break cost estimates — use `cf-aig-custom-cost` |
| Entra ID / managed identity | ❌ static key only |
| Azure AI Foundry models | ❌ not documented |

---

## 11. Multi-tenancy (per-client base URLs)

| Building block | Status | Detail |
|---|---|---|
| Custom domain per gateway (`ai.client1.com`) | ✅ | Dashboard Domains tab or `POST .../gateways/{gateway}/custom-domains`. Works on `gateway.ai.cloudflare.com` routes only |
| Gateways per account | ⚠️ | **10 Free / 20 Paid** |
| Token scoped to one gateway | ❌ | Never give Cloudflare tokens to clients |
| Per-gateway settings, BYOK keys, aliases, guardrails | ✅ | |
| Per-tenant spend/rate limits on one gateway | ✅ | Via metadata |
| Per-tenant logs/analytics | ✅ | Filter by metadata |
| Cost per gateway/domain | ✅ free | |

| Pattern | Pros | Cons |
|---|---|---|
| A. Gateway per client + custom domain | Full isolation of settings/keys/logs | Max 10/20 clients; client auth still needs Access or a proxy |
| B. One gateway + metadata | Unlimited tenants | Shared URL and policies; clients could spoof tags |
| **C. Worker in front (recommended)** | Unlimited clients/URLs, your own keys, server-set tenant tag | You maintain the Worker |

---

## 12. Client authentication: OAuth, client IDs, Entra, M2M

### Options

| Method | Type | Endpoints | Per-client identity in gateway |
|---|---|---|---|
| Cloudflare token | Static, account-wide | All | ❌ |
| Cloudflare Access — IdP login (SSO) | OIDC via your IdP | Custom domain only | ✅ `metadata.cf.user_id` (Access `sub`) |
| Access Managed OAuth | OAuth 2.0 auth-code + refresh, PKCE, dynamic client registration; 15-min access tokens in docs example | Access-protected hosts | ✅ user |
| `cloudflared access login` → `cf-access-token` | Short-lived user token | Custom domain | ✅ user |
| Access service tokens | Static Client ID + Secret per client | Custom domain | ❌ |
| mTLS / bring-your-own JWT validation | — | ❌ | — |

### Per-client IDs

AI Gateway itself does not issue client IDs. Access service tokens give per-client credentials and revocation but no per-client attribution. A Worker in front gives both.

### Microsoft Entra ID (human users)

Entra as the IdP behind Access: SSO, MFA and Conditional Access apply; Access issues its own JWT to the gateway. Entra tokens are not accepted directly; groups/roles are not passed to the gateway; `cf.user_id` is not the email/object ID.

### Machine-to-machine (client credentials)

❌ **Not supported natively** — the gateway accepts only Cloudflare tokens or Access JWTs, and Access Managed OAuth documents no `client_credentials` grant.

✅ **Worker pattern:** service obtains an Entra token (`client_credentials`, scope `api://<api>/.default`) → calls the Worker → Worker validates signature (JWKS), `iss`, `aud`, `exp`, `roles`, reads `appid`/`azp` → calls the gateway via binding with `metadata: {client_id, tenant}`. Works with any IdP (Okta, Auth0, Keycloak).

---

## 13. Worker-in-front pattern

Production-grade and the approach Cloudflare's binding docs describe (`env.AI.run(model, input, {gateway: {id, metadata}})`, pre-authenticated within the account).

| Limit (Workers Paid) | Value |
|---|---|
| CPU per request | default 30 s, max 5 min — **waiting on upstream is not CPU** |
| Wall-clock (HTTP) | No limit while client is connected; streaming supported |
| Runtime updates | In-flight requests get up to 20 min |
| Memory | 128 MB (stream; don't buffer) |
| Subrequests | 10,000 per request |
| Response body | No limit |

| Pricing | |
|---|---|
| Base | $5/month |
| Requests | 10M included, then $0.30/M |
| CPU | 30M CPU-ms included, then $0.02/M CPU-ms |
| Duration, subrequests | Not billed |

Estimate (≈5 ms CPU/request): 10M req/month ≈ $5.40; 100M ≈ $41.

Caveats: no public SLA found; binding retry/timeout options undocumented; only BYOK `default` alias used via binding.

---

## 14. Logs, cost data & export

| Method | Data | Destination | Notes |
|---|---|---|---|
| **Logpush** | Timestamp, gateway, provider, model, status, cached, rate-limited, `Metrics` (cost, duration), metadata, encrypted bodies | Your storage (R2 documented; other Logpush destinations) | Requires RSA public key + Logpush job; metadata/bodies encrypted; 4 jobs/account; Logpush pricing |
| **Logs API** 🧪 | id, timestamps, provider, model, tokens, cost, cached, status, metadata, usage details | Pull into any system | `GET /accounts/{account_id}/ai-gateway/gateways/{gateway}/logs`; filters; 50/page; short retention (7 days Paid / 3 Free for gateways created after 2026-09-24) |
| **GraphQL analytics** | count, `sum { cost }` by model/provider/gateway/minute/metadata | BI | Sampled; ≤32-day window within last 62 days |
| **Worker metering** | `usage` tokens from responses; `getLog(logId)` | Your DB | |
| Unified Billing invoices | — | ❌ | |

Cost is an **estimate** from token counts ("refer to your provider's dashboard for the most accurate cost details"). Cache hits = $0. Use `cf-aig-custom-cost` to log your own rates.

### Sample Logs API record 🧪

```json
{
  "id": "01a23768-ad40-7703-be2b-10c2a5369c9f",
  "created_at": "2026-12-02T15:38:56.706Z",
  "provider": "openai",
  "model": "openai/gpt-4.1-mini",
  "model_type": "text-generation",
  "path": "chat/completions",
  "duration": 702,
  "status_code": 200,
  "success": true,
  "cached": false,
  "tokens_in": 17,
  "tokens_out": 8,
  "metadata": null,
  "step": 0,
  "timings": { "total": 701.87, "latency": 604.23 },
  "location": { "region": "Texas", "colo": "DFW" },
  "cost": 0.0000196,
  "custom_cost": false,
  "request": "",
  "response": "",
  "authentication": true,
  "wholesale": true,
  "byok": null,
  "collect_log_payload": false,
  "usage_metadata": {
    "input_tokens": 17, "output_tokens": 8, "total_tokens": 25,
    "output_reasoning_tokens": 0, "input_audio_tokens": 0, "input_cached_tokens": 0
  },
  "dlp_action": null
}
```

`wholesale: true` = paid via Unified Billing. `timings`, `location`, `usage_metadata`, `wholesale`, `byok` are returned but not in the API reference.

---

## 15. Overhead vs calling providers directly

| | Gateway + BYOK | Gateway + Unified Billing | Direct |
|---|---|---|---|
| Inference price | Provider price | Provider price (no markup) | Provider price |
| Cloudflare fee | **$0** | **+5% on credits** | — |
| Cache hits | Free | Free | — |
| Throughput cap | — | 200 req/60 s per gateway | Provider limits |

**Latency:** Cloudflare publishes no overhead figure. Observed log timings for short `gpt-4.1-mini` replies: `total − latency` ≈ 30–200 ms (median ~95 ms), an upper bound that includes body transfer. Guardrails add ~500 ms; cache hits skip the provider entirely.

---

## 16. Pricing

| Item | Cost |
|---|---|
| Core gateway (routing, caching, rate limiting, spend limits, analytics, dynamic routes) | Free |
| Inference via BYOK | $0 to Cloudflare (provider bills you) |
| Inference via Unified Billing | Provider price + **5% on credit purchases** (card only) |
| Guardrails | Workers AI token pricing (§7) |
| DLP | Free (2 predefined profiles without Zero Trust) |
| Logs | Workers Logs pricing for gateways created on/after 2026-09-24 |
| Logpush | Logpush pricing |
| Workers AI models (`@cf/...`) | Billed by Cloudflare |
| Workers (if used in front) | §13 |
| Cloudflare Access | Zero Trust pricing (not reviewed) |

**Recommendation:** Unified Billing for experimentation; BYOK + `byok_only` for production (saves 5%, removes the 200 req/min cap, required for dynamic routes). Set spend limits either way.

---

## 17. Limits

| Limit | Value |
|---|---|
| Gateways per account | 10 Free / 20 Paid |
| Gateway name | 64 chars |
| Custom metadata | 10 entries, 12,288 bytes |
| Cacheable request | 25 MB |
| Spend-limit rules | 20 per gateway |
| Model aliases | 100 per gateway, 1–50 models each |
| Percentage node branches | 5 |
| Unified Billing rate | 200 req / 60 s per gateway |
| Logpush jobs | 4 per account, 1 MB per log |
| Legacy log storage | 100k (Free, all gateways) / 10M per gateway (Paid) |

---

## 18. Gotchas

- `/ai/v1/responses` rejects `{"input": {"messages": [...]}}` — `input` must be a string or array.
- `/ai/v1/*` endpoints don't cache; use `gateway.ai.cloudflare.com` for caching.
- Custom domains and Cloudflare Access don't work on `api.cloudflare.com` endpoints.
- A gateway `PUT` that omits `guardrails` disables guardrails — read, modify, write back.
- Gateway authentication can't be disabled once enabled.
- Unified Billing requests are always logged (metadata only), even with logging off.
- Wrangler login fails while `CLOUDFLARE_API_TOKEN` is set; Wrangler has no AI Gateway commands anyway.

---

## 19. Open questions

Not documented by Cloudflare as of this writing:

- Gateway latency overhead and SLA
- Which HTTP errors trigger fallback
- Whether cache hits count toward rate limits; rate-limit response headers
- Per-provider-key `rate_limit` semantics
- Prompt Guard (P1) pricing
- Dynamic route limits and management API
- Azure as a provider in aliases / dynamic routes
- Whether `getLog()` returns cost
