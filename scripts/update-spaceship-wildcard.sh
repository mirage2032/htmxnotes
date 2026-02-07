#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'

usage() {
  cat <<'EOF'
Update a wildcard A record via Spaceship API v1.

Required environment variables:
  SPACESHIP_API_KEY     API key with dnsrecords:write scope
  SPACESHIP_API_SECRET  API secret paired with the key

Optional environment variables:
  SPACESHIP_DOMAIN      Domain to update (default: lzylab.org)
  SPACESHIP_RECORD_NAME Record name (default: *)
  SPACESHIP_TTL         TTL in seconds, 60-3600 (default: 300)
  SPACESHIP_API_BASE    Base API URL (default: https://spaceship.dev/api/v1)
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

if ! command -v curl >/dev/null 2>&1; then
  echo "Error: curl is required but not installed." >&2
  exit 1
fi

: "${SPACESHIP_API_KEY:?SPACESHIP_API_KEY is required}"
: "${SPACESHIP_API_SECRET:?SPACESHIP_API_SECRET is required}"

API_BASE="${SPACESHIP_API_BASE:-https://spaceship.dev/api/v1}"
DOMAIN="${SPACESHIP_DOMAIN:-lzylab.org}"
RECORD_NAME="${SPACESHIP_RECORD_NAME:-*}"
TTL="${SPACESHIP_TTL:-300}"

if ! [[ "$TTL" =~ ^[0-9]+$ ]]; then
  echo "Error: SPACESHIP_TTL must be an integer." >&2
  exit 1
fi
if (( TTL < 60 || TTL > 3600 )); then
  echo "Error: SPACESHIP_TTL must be between 60 and 3600." >&2
  exit 1
fi

valid_ipv4() {
  local ip=$1
  local IFS=.
  local -a octets
  read -r -a octets <<<"$ip" || return 1
  [[ ${#octets[@]} -eq 4 ]] || return 1
  local octet
  for octet in "${octets[@]}"; do
    [[ "$octet" =~ ^[0-9]+$ ]] || return 1
    (( octet >= 0 && octet <= 255 )) || return 1
  done
}

get_public_ipv4() {
  local ip=""
  local urls=(
    "https://api.ipify.org"
    "https://ipv4.icanhazip.com"
    "https://ifconfig.me/ip"
  )
  local url
  for url in "${urls[@]}"; do
    if ip="$(curl -fsS "$url" 2>/dev/null)"; then
      ip="${ip//[[:space:]]/}"
      if valid_ipv4 "$ip"; then
        printf '%s' "$ip"
        return 0
      fi
    fi
  done
  return 1
}

PUBLIC_IP="$(get_public_ipv4 || true)"
if [[ -z "$PUBLIC_IP" ]]; then
  echo "Error: failed to determine public IPv4 address." >&2
  exit 1
fi

payload=$(printf '{"items":[{"type":"A","name":"%s","address":"%s","ttl":%s}]}\n' \
  "$RECORD_NAME" "$PUBLIC_IP" "$TTL")

tmp_body="$(mktemp)"
trap 'rm -f "$tmp_body"' EXIT

status="$(curl -sS -o "$tmp_body" -w '%{http_code}' \
  -X PUT "$API_BASE/dns/records/$DOMAIN" \
  -H "X-API-Key: $SPACESHIP_API_KEY" \
  -H "X-API-Secret: $SPACESHIP_API_SECRET" \
  -H "Content-Type: application/json" \
  --data "$payload")"

if [[ "$status" != "204" ]]; then
  echo "Error: Spaceship API request failed (HTTP $status)." >&2
  if [[ -s "$tmp_body" ]]; then
    echo "Response body:" >&2
    cat "$tmp_body" >&2
  fi
  exit 1
fi

echo "Updated *.${DOMAIN} to ${PUBLIC_IP} (TTL ${TTL}s)."
