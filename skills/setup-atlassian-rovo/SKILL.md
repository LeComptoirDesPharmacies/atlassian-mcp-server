---
name: setup-atlassian-rovo
description: Provide the API token that the vendored atlassian MCP plugin (our fork) needs, so the Jira, Confluence AND Bitbucket MCP operations connect. Use when onboarding a dev, when the atlassian MCP server is disconnected/failing to authenticate (401, "400 Invalid Authorization header"), when `discover` shows no Bitbucket operation, or when someone asks to set up the Atlassian token in Claude Code. Reads references/rovo-bitbucket-setup.md for the fixed values.
---

# Provide the Atlassian Rovo token (for the vendored `atlassian` MCP plugin)

The vendored `atlassian` plugin (our fork `LeComptoirDesPharmacies/atlassian-mcp-server`) **already
declares** the Rovo MCP server (`atlassian`, remote HTTP, `v2` endpoint, token auth) — see its
`.mcp.json`. It just needs the env var **`ATLASSIAN_ROVO_AUTH`** = `base64(email:token)` present in
the environment when Claude Code starts. That one server covers Jira, Confluence **and Bitbucket**
(Bitbucket through `discover` then `executeRead` / `executeWrite`: `createBitbucketRepoPullRequest`,
`listBitbucketRepoPullRequests`…). There is no Bitbucket REST path: a token created for the MCP v2
app gets a 401 from `api.bitbucket.org`. This skill helps the dev set that env var securely; nothing
is added to the MCP config, the plugin owns the server.

Fixed values (endpoint, token link, security) live in **`references/rovo-bitbucket-setup.md`**.

The org-side setup (API-token auth enabled for Rovo, Bitbucket workspace linked to the org) is
**already done by the LCDP admins** — nothing for the dev to do there.

## The token must never pass through Claude

A token pasted into a Claude prompt lands in the transcript (seen by the model, logged). So **this
skill never asks for, receives, or echoes the token.** The secret is entered by the dev in their
**own terminal**, via the bundled `setup-atlassian-rovo.sh` (same folder), which reads it silently
(`read -s`), checks it against the MCP, stores it in a `0600` file, and never prints it. Your job is
to guide and verify, **not** to handle the secret. If the user pastes a token anyway, tell them it is
compromised (rotate it) and continue with the script flow.

## Step 1 — Have the dev create the token for the MCP v2 app

Give them this link — it preselects the right app (`mcp-v2`), all scopes and no expiry:

<https://id.atlassian.com/manage-profile/security/api-tokens?autofillToken&expiryDays=max&appId=mcp-v2&selectedScopes=all>

**The app matters.** A token created for the older *Rovo MCP* app authenticates on `v2` but sees
Jira only: `discover` silently hides every Bitbucket operation, which looks exactly like "v2 has no
Bitbucket" (a false conclusion we once drew). They keep the token to themselves — do **not** ask for
it.

## Step 2 — Hand off the script (they run it, not you)

Give the dev the absolute path to `setup-atlassian-rovo.sh` (resolve it from this skill's directory)
and tell them to run it **in their own terminal**:

```
bash <path>/setup-atlassian-rovo.sh
```

Do **not** run it yourself (Bash tool / `!`) without `--check`: it prompts for the token, which must
not reach the conversation. The script asks for the email and the **raw** token Atlassian displays
(`ATATT…`), and does the encoding itself.

⚠️ **The variable holds `base64(email:token)`, never the raw token.** Storing the raw `ATATT…` value
(or encoding the token without `email:`) is the mistake already made once: the server answers
`400 Invalid Authorization header` or `401`, and every Atlassian tool disappears. The script encodes
on one line, refuses to write a value the MCP rejects, and checks that Bitbucket operations are
visible before writing anything. Anyone setting the variable by hand (CI, a secrets manager, Pill's
SSM parameter) must do the same: `printf '%s' 'email:token' | base64 -w0`.

It also cleans up any old standalone `atlassian-rovo` MCP entry that stored a token in clear.

## Step 3 — Finish and verify

Remind the dev to (per the script's output):
1. `source` the env file from their shell profile so Claude Code sees `ATLASSIAN_ROVO_AUTH` at
   startup, then **restart Claude Code** (the var must be in its environment).
2. Check `/mcp` shows the `atlassian` server connected.

Then verify, yourself, in the new session:
- `bash <path>/setup-atlassian-rovo.sh --check` — safe to run from Claude: it reads the variable
  from the environment and prints statuses only (raw token, MCP refusal, Bitbucket visibility),
  never the value. Never write `$ATLASSIAN_ROVO_AUTH` in a command yourself.
- `discover` with `"create a bitbucket pull request"` must return `createBitbucketRepoPullRequest`.
  Absent → the token was created for the wrong app: back to Step 1.

**If the env var is missing or wrong, the `atlassian` server fails to authenticate and every
Jira/Confluence/Bitbucket step breaks** (tickets, comments, pull requests) — there is no OAuth
fallback in this setup. So this token step is a required part of onboarding, not optional. The
`doctor` skill flags a missing `ATLASSIAN_ROVO_AUTH`.

## Step 4 — Rotation

If a token was ever pasted into a chat, or added in clear in a previous `atlassian-rovo` MCP entry,
it is compromised — rotate it at `id.atlassian.com/manage-profile/security/api-tokens`. The `0600`
env file holds `base64(email:token)` (decodable) — keep it uncommitted.
