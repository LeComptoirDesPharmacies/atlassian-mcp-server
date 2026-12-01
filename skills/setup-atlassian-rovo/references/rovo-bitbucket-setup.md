# Atlassian Rovo MCP — token setup

Fixed procedure and values used by the `setup-atlassian-rovo` skill. Edit here — do not hardcode in
the SKILL.md.

## How the Atlassian MCP is wired (LCDP)

The vendored **`atlassian`** plugin — **our fork** `LeComptoirDesPharmacies/atlassian-mcp-server`
(upstream + patch) — owns the Atlassian MCP server: its `.mcp.json` declares a remote HTTP server
(`atlassian`) pointing at the Rovo endpoint with a **token** header referencing an env var:

```json
{ "mcpServers": { "atlassian": {
    "type": "http",
    "url": "https://mcp.atlassian.com/v2/mcp",
    "headers": { "Authorization": "Basic ${ATLASSIAN_ROVO_AUTH}" }
} } }
```

Claude Code **expands `${ATLASSIAN_ROVO_AUTH}` at connection time**, so the plugin ships **no secret** —
each dev just provides the env var. This is the only Atlassian server (there is no OAuth plugin
anymore).

**Why token and not OAuth:** a token connects without a browser (headless runs such as Pill).

**Bitbucket goes through the MCP too, never REST.** On `v2`, Bitbucket is behind `discover` then
`executeRead` / `executeWrite` / `executeDestructive` (`listBitbucketRepositories`,
`createBitbucketRepoPullRequest`, `getBitbucketRepoPullRequestDiff`,
`addBitbucketRepoPullRequestComment`, `approveBitbucketRepoPullRequest`…) — **provided the token was
created for the `mcp-v2` app**. `discover` hides the operations a token is not granted: a token of
the older *Rovo MCP* app sees no Bitbucket operation at all, which once passed for "v2 has no
Bitbucket" and led to a REST workaround, now removed. The `mcp-v2` token gets a **401 from the
Bitbucket REST API** (`api.bitbucket.org`), so there is no REST path.

**`v2` tool surface.** `v2` lists only the most used tools (Jira/Confluence: `getJiraIssue`,
`createJiraIssue`, `editJiraIssue`, `transitionJiraIssue`, `addOrEditJiraIssueComment`,
`searchJiraIssuesUsingJql`, `getConfluenceContent`, `searchConfluence`…); everything else is found with
`discover` and run with `executeRead` / `executeWrite` / `executeDestructive`.

## Fixed values

| Key | Value |
|---|---|
| endpoint | `https://mcp.atlassian.com/v2/mcp` (`/v1/mcp` removed on 2027-03-01) |
| Bitbucket | same MCP server, via `discover` + `execute*` (no REST: the token gets a 401 there) |
| token link | <https://id.atlassian.com/manage-profile/security/api-tokens?autofillToken&expiryDays=max&appId=mcp-v2&selectedScopes=all> (app `mcp-v2`, all scopes, no expiry) |
| transport | `http` (streamable HTTP) |
| `cloudId` | `lecomptoirdespharmacies.atlassian.net` |
| MCP server name | `atlassian` (provided by the vendored `atlassian` plugin — our fork) |
| env var | `ATLASSIAN_ROVO_AUTH` = `base64(email:token)` |
| env file | `${XDG_CONFIG_HOME:-$HOME/.config}/lcdp/atlassian-rovo.env` (mode `0600`) |

## Org-side setup — already done (LCDP)

The org-level prerequisites (API-token auth enabled for Rovo, and the Bitbucket Cloud workspace
linked to the org) are **already configured by the LCDP admins** — no dev action. Debug hints:
`setup-atlassian-rovo.sh --check` prints which of these it is, without ever printing the value.

| Symptom | Cause |
|---|---|
| `400 Invalid Authorization header`, or 401 everywhere | the variable holds the raw `ATATT…` token instead of `base64(email:token)` |
| Jira works, `discover` shows no Bitbucket operation | token created for the wrong app — recreate it with the link above (`appId=mcp-v2`) |
| persists with a `mcp-v2` token | ping the admins (workspace not linked to the org) |

## Token + the env var (never in a prompt)

- Create the token with the link above: app **`mcp-v2`**, all scopes (Jira, Confluence and
  Bitbucket), no expiry.
- **Never paste the token into a Claude prompt** — it would land in the conversation transcript. The
  token is entered only in the dev's own terminal, by `setup-atlassian-rovo.sh`, which reads it
  silently, base64-encodes `email:token` on one line, checks it against the MCP (refusing to write a
  value that does not authenticate or does not see Bitbucket), and writes it to the `0600` env file as:

  ```bash
  export ATLASSIAN_ROVO_AUTH=<base64 value>
  ```

- ⚠️ **Never the raw token.** Anyone setting the variable by hand (CI, a secrets manager, Pill's SSM
  parameter) stores `base64(email:token)`: `printf '%s' 'email:token' | base64 -w0`. The raw value
  is the mistake already made once (`400 Invalid Authorization header`).

- The dev then `source`s that file from `~/.bashrc`/`~/.zshrc` so Claude Code sees the var **at
  startup**, and restarts Claude Code. The plugin's server picks it up — no `claude mcp add`, nothing
  in `~/.claude.json`.

For a shared/CI machine, a **service-account API key** works too; use a **Bearer** header instead of
Basic (adjust the plugin's `.mcp.json` header, or set the env var to the full `Bearer …` — keep the
scheme consistent).

## Missing env var = broken Jira

There is **no OAuth fallback**: if `ATLASSIAN_ROVO_AUTH` is unset (or wrong), the `atlassian` server
fails to authenticate and **every Jira/Confluence/Bitbucket skill breaks**. So setting it is a required
onboarding step, and the `doctor` skill checks for it.

## Security

The `Basic` value is `base64(email:token)` — trivially decodable, **not** encryption. It lives only
in the `0600` env file (never in the MCP config, never in a prompt). Treat that file like a password:
keep it `0600` and uncommitted, use a token scoped to the **`mcp-v2`** app, and rotate the token if
it leaks (including if it was ever pasted into a chat or added inline in an old `atlassian-rovo` MCP
entry).
