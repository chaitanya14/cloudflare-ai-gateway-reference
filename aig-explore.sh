#!/usr/bin/env bash
# Cloudflare AI Gateway capability tour.
# Usage: CLOUDFLARE_API_TOKEN=... CF_ACCOUNT_ID=... [CF_GATEWAY=...] ./aig-explore.sh [demo...]
ACC=${CF_ACCOUNT_ID:?set CF_ACCOUNT_ID}
GW=${CF_GATEWAY:-mygateway}
BASE=https://api.cloudflare.com/client/v4/accounts/$ACC/ai
H=(-H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" -H "cf-aig-gateway-id: $GW" -H "Content-Type: application/json")
# classic gateway endpoint (needed for caching)
COMPAT=https://gateway.ai.cloudflare.com/v1/$ACC/$GW/compat/chat/completions
C=(-H "cf-aig-authorization: Bearer $CLOUDFLARE_API_TOKEN" -H "Content-Type: application/json")
hdr() { grep -i '^cf-aig' ; }

say() { printf '\n\033[1m== %s ==\033[0m\n' "$1"; }

d_responses() { say "1. Responses API (openai/gpt-4.1)"
  curl -sS "$BASE/v1/responses" "${H[@]}" -d '{"model":"openai/gpt-4.1","input":"Say hi in 5 words.","max_output_tokens":30}' \
  | jq -r '.output[0].content[0].text // .'; }

d_chat() { say "2. Chat Completions API (openai/gpt-4.1-mini)"
  curl -sS "$BASE/v1/chat/completions" "${H[@]}" -d '{"model":"openai/gpt-4.1-mini","messages":[{"role":"user","content":"Name 3 colors."}],"max_tokens":30}' \
  | jq -r '.choices[0].message.content // .'; }

d_anthropic() { say "3. Anthropic Messages API (anthropic/claude-sonnet-4.6)"
  curl -sS "$BASE/v1/messages" "${H[@]}" -d '{"model":"anthropic/claude-sonnet-4.6","max_tokens":30,"messages":[{"role":"user","content":"Name 3 fruits."}]}' \
  | jq -r '.content[0].text // .'; }

d_cross() { say "4. Same OpenAI-shaped endpoint, different providers"
  for m in anthropic/claude-sonnet-4.6 google/gemini-3-flash; do
    printf '%s -> ' "$m"
    curl -sS "$BASE/v1/chat/completions" "${H[@]}" -d "{\"model\":\"$m\",\"messages\":[{\"role\":\"user\",\"content\":\"Reply with just your model family name.\"}],\"max_tokens\":200}" \
    | jq -rc '.choices[0].message.content // .'
  done; }

d_workersai() { say "5. Workers AI model (@cf/meta/llama-3.1-8b-instruct)"
  curl -sS "$BASE/run/@cf/meta/llama-3.1-8b-instruct" "${H[@]}" -d '{"messages":[{"role":"user","content":"Name 3 planets."}],"max_tokens":40}' \
  | jq -r '.result.response // .'; }

d_cache() { say "6. Caching (cf-aig-cache-ttl) - call twice, expect MISS then HIT"
  for i in 1 2; do
    curl -sS -D - -o /dev/null "$COMPAT" "${C[@]}" -H "cf-aig-cache-ttl: 300" \
      -d '{"model":"openai/gpt-4.1-mini","messages":[{"role":"user","content":"Cache test: what is 2+2?"}],"max_tokens":10}' | grep -i cf-aig-cache-status
  done
  echo "-- with cf-aig-skip-cache: true"
  curl -sS -D - -o /dev/null "$COMPAT" "${C[@]}" -H "cf-aig-cache-ttl: 300" -H "cf-aig-skip-cache: true" \
    -d '{"model":"openai/gpt-4.1-mini","messages":[{"role":"user","content":"Cache test: what is 2+2?"}],"max_tokens":10}' | grep -i cf-aig-cache-status; }

d_meta() { say "7. Custom metadata + timeout/retries (filter logs by these in dashboard)"
  curl -sS -D - -o /dev/null "$BASE/v1/chat/completions" "${H[@]}" \
    -H 'cf-aig-metadata: {"user":"demo-user","feature":"explore","test":true}' \
    -H "cf-aig-request-timeout: 15000" -H "cf-aig-max-attempts: 3" -H "cf-aig-retry-delay: 500" -H "cf-aig-backoff: exponential" \
    -d '{"model":"openai/gpt-4.1-mini","messages":[{"role":"user","content":"ok"}],"max_tokens":5}' | head -1; }

d_stream() { say "8. Streaming (SSE)"
  curl -sSN "$BASE/v1/chat/completions" "${H[@]}" -d '{"model":"openai/gpt-4.1-mini","stream":true,"messages":[{"role":"user","content":"Count 1 to 5."}],"max_tokens":20}' \
  2>/dev/null | head -6; }

d_nolog() { say "9. Logging control (cf-aig-collect-log-payload: false -> metadata only)"
  curl -sS -D - -o /dev/null "$BASE/v1/chat/completions" "${H[@]}" -H "cf-aig-collect-log-payload: false" \
    -d '{"model":"openai/gpt-4.1-mini","messages":[{"role":"user","content":"private stuff"}],"max_tokens":5}' | head -1; }

d_analytics() { say "10. Analytics via GraphQL (needs Account Analytics Read)"
  S=$(date -u -v-1d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '-1 day' +%Y-%m-%dT%H:%M:%SZ); E=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  Q="{ viewer { accounts(filter:{accountTag:\\\"$ACC\\\"}) { aiGatewayRequestsAdaptiveGroups(limit:20, filter:{datetimeHour_geq:\\\"$S\\\", datetimeHour_leq:\\\"$E\\\"}) { count sum { cost } dimensions { model provider gateway } } } } }"
  curl -sS https://api.cloudflare.com/client/v4/graphql -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" -H "Content-Type: application/json" \
    -d "{\"query\":\"$Q\"}" | jq -c '.data.viewer.accounts[0].aiGatewayRequestsAdaptiveGroups[]? // .errors'; }

ALL="responses chat anthropic cross workersai cache meta stream nolog analytics"
for d in ${1:-$ALL}; do "d_$d"; done
