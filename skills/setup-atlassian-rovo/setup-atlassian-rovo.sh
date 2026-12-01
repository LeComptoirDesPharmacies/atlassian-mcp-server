#!/usr/bin/env bash
#
# Provide the ATLASSIAN_ROVO_AUTH secret for the vendored atlassian MCP plugin, WITHOUT exposing the token.
#
# RUN THIS IN YOUR OWN TERMINAL — not through Claude, not with the `!` prefix.
#
# The vendored atlassian plugin already declares the Rovo MCP server (v2 endpoint, token auth). It only
# needs the env var ATLASSIAN_ROVO_AUTH = base64(email:token) to be present when Claude Code starts.
# This script reads the token silently (read -s), never prints it, and writes it to a 0600 file you
# source from your shell profile. Nothing is added to the MCP config; no secret is stored there.
#
#   setup-atlassian-rovo.sh           store a new token
#   setup-atlassian-rovo.sh --check   check the variable already in the environment (statuses only,
#                                     never the value) — safe to run from Claude too
#
set -euo pipefail

ENV_VAR="ATLASSIAN_ROVO_AUTH"
ENV_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/lcdp/atlassian-rovo.env"
MCP_URL="https://mcp.atlassian.com/v2/mcp"
TOKEN_URL="https://id.atlassian.com/manage-profile/security/api-tokens?autofillToken&expiryDays=max&appId=mcp-v2&selectedScopes=all"

# Checks a base64(email:token) value against the MCP v2 endpoint. Prints statuses, never the value.
# The value reaches curl on stdin (-H @-), so it is not in the process list either.
check() {
  local v="$1" decoded code sid ops
  case "$v" in
    "") echo "✗ $ENV_VAR is not set in this environment."; return 1 ;;
    ATATT*) echo "✗ $ENV_VAR holds a RAW token. It must be base64(email:token) — rerun this script."
            return 1 ;;
  esac
  decoded="$(printf '%s' "$v" | base64 -d 2>/dev/null || true)"
  if [ "${decoded#*@*:}" = "$decoded" ]; then
    echo "✗ $ENV_VAR does not decode to email:token — rerun this script."; return 1
  fi
  unset decoded
  local h=(-H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream'
           -H 'Mcp-Protocol-Version: 2025-06-18')
  local init='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"setup-check","version":"1"}}}'
  code="$(printf 'Authorization: Basic %s\n' "$v" | curl -s -m 20 -o /dev/null -w '%{http_code}' \
    "${h[@]}" -H @- "$MCP_URL" -d "$init")"
  if [ "$code" != "200" ]; then
    echo "✗ MCP v2 refused the token (HTTP $code). Wrong email, revoked/expired token, or a token"
    echo "  not created for the mcp-v2 app."
    return 1
  fi
  echo "✓ MCP v2 accepts the token."
  sid="$(printf 'Authorization: Basic %s\n' "$v" | curl -s -m 20 -D - -o /dev/null "${h[@]}" -H @- \
    "$MCP_URL" -d "$init" | tr -d '\r' | awk 'tolower($1) == "mcp-session-id:" { print $2 }')"
  printf 'Authorization: Basic %s\n' "$v" | curl -s -m 20 -o /dev/null "${h[@]}" -H @- \
    -H "Mcp-Session-Id: $sid" "$MCP_URL" -d '{"jsonrpc":"2.0","method":"notifications/initialized"}'
  ops="$(printf 'Authorization: Basic %s\n' "$v" | curl -s -m 60 "${h[@]}" -H @- \
    -H "Mcp-Session-Id: $sid" "$MCP_URL" \
    -d '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"discover","arguments":{"query":"create a bitbucket pull request"}}}' \
    | grep -o 'createBitbucketRepoPullRequest' | head -1 || true)"
  if [ -n "$ops" ]; then
    echo "✓ Bitbucket operations visible (createBitbucketRepoPullRequest)."
  else
    echo "✗ No Bitbucket operation visible: the token was not created for the mcp-v2 app."
    echo "  Recreate it here: $TOKEN_URL"
    return 1
  fi
}

if [ "${1:-}" = "--check" ]; then
  check "${!ENV_VAR:-}"
  exit $?
fi

echo "Create the token first (app mcp-v2, all scopes, no expiry):"
echo "  $TOKEN_URL"
echo
read -rp  "Atlassian account email : " EMAIL
read -rsp "API token (the raw ATATT… value Atlassian shows you) : " TOKEN; echo
[ -n "${EMAIL:-}" ] && [ -n "${TOKEN:-}" ] || { echo "email and token are both required" >&2; exit 1; }
case "$EMAIL" in *@*) ;; *) echo "that is not an email address" >&2; exit 1 ;; esac
case "$TOKEN" in *[[:space:]]*) echo "the token contains a space or a line break — copy it again" >&2; exit 1 ;; esac

# Basic auth value = base64(email:token), on ONE line. Never printed. Storing the raw token instead
# is the classic mistake: the server answers "400 Invalid Authorization header" / 401.
B64="$(printf '%s' "${EMAIL}:${TOKEN}" | base64 | tr -d '\n')"
unset TOKEN

if ! check "$B64"; then
  unset B64
  echo "Nothing written." >&2
  exit 1
fi

umask 077
mkdir -p "$(dirname "$ENV_FILE")"
printf 'export %s=%s\n' "$ENV_VAR" "$B64" > "$ENV_FILE"
chmod 600 "$ENV_FILE"
unset B64
echo "Secret written to $ENV_FILE (mode 600)."

# Clean up any earlier standalone entry that stored the token in clear (pre-plugin approach).
if command -v claude >/dev/null 2>&1; then
  claude mcp remove atlassian-rovo --scope user >/dev/null 2>&1 || true
fi

cat <<EOF

Finish in your terminal:

  1. Load the secret from your shell profile so Claude Code sees it at startup. Add to
     ~/.bashrc / ~/.zshrc (or your secrets manager):
         source "$ENV_FILE"
     …then reload:  source "$ENV_FILE"

  2. Restart Claude Code (fresh session, so the env var is in its environment) and check /mcp shows
     the 'atlassian' server connected. Jira, Confluence AND Bitbucket all go through it.

Security follow-ups:
  - If a token was ever added in clear (an old 'atlassian-rovo' entry) or pasted into a chat, it is
    compromised — rotate it at id.atlassian.com/manage-profile/security/api-tokens.
  - $ENV_FILE holds base64(email:token) — decodable, treat it like a password (0600, never commit).
EOF
