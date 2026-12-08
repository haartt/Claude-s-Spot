# Permission rules — all forms
Source: code.claude.com/docs/en/permissions (checked 2026-11-20).
Used in `~/.claude/settings.json` → `permissions.deny / ask / allow`. The app reads the **Pick list** below for its dropdown.

## How rules work
- Form: `Tool` (every use) or `Tool(pattern)`.
- **Order: deny → ask → allow.** First match wins. An allow never overrides a deny.
- Deny on a bare tool (`Bash`, `WebFetch`) removes the tool completely.
- Not a hard security wall: `/usr/bin/curl` or `sh -c 'curl …'` can dodge `Bash(curl *)`.

## Tools you can name
| Tool | Pattern | Notes |
|---|---|---|
| `Bash` | command, `*` = any text | `Bash(ls *)` ≠ `lsof`. Old form `Bash(ls:*)` = same |
| `Read` | file path | also covers Grep, Glob, and `cat/head/tail/sed/tee` when Claude can parse the command |
| `Edit` | file path | covers every edit tool: Write, NotebookEdit, MultiEdit |
| `WebFetch` | `domain:site.com` | `domain:*.site.com` = subdomains only · `domain:*` = all |
| `WebSearch` | none | bare name only |
| `Agent` | subagent name | `Agent(Explore)`, `Agent(Plan)`, `Agent(model:opus)` |
| `Skill` | `skill:<name>` | deny form only |
| `Cd` | folder path | limits `/cd` |
| `mcp__<server>` | — | whole MCP server |
| `mcp__<server>__<tool>` | — | one tool · `mcp__<server>__*` = all its tools |
| `PowerShell` | command | Windows |
Don't use `Write(…)`, `Glob(…)`, `Grep(…)` with a pattern: accepted but never match → use `Edit(…)` / `Read(…)`.

## Bash details
- Chained commands split on `&&  ||  ;  |  |&  &` and newlines → **each part** must be allowed.
- Deny/ask also catch commands inside `$( )`, subshells, loops.
- Wrappers ignored when matching: `timeout`, `time`, `nice`, `nohup`, `command`, `xargs`. Not ignored: `npx`, `docker exec`.
- Put `*` after the subcommand: `Bash(git push *)`, not `Bash(git *push)`.

## Path patterns (Read / Edit / Cd)
| Pattern | Means |
|---|---|
| `//Users/x/file` | absolute (two slashes!) |
| `~/path` | inside home |
| `/path` | relative to project root (in global settings: to `~/.claude/`) |
| `path` or `./path` | relative to current folder |
| `*` / `**` | one level / any depth |
| `!pattern` | exception inside a deny/ask (`Read(*.env)` + `Read(!sample.env)`) |
- Allow with one folder (`src/**`) = only top-level `src`; deny/ask match at any depth.
- Read deny does **not** stop `grep -r` from inside the folder, or Python/Node scripts that open the file.

## Permission modes (`defaultMode`)
`default` (ask normally) · `acceptEdits` (file edits auto) · `plan` (read-only planning) · `auto` (Claude approves routine actions) · `dontAsk` (only pre-allowed tools, never asks) · `bypassPermissions` (never asks — dangerous)

## Pick list
### Deny
- `Bash(sudo *)` — no admin commands
- `Bash(rm -rf *)` — no forced recursive delete
- `Bash(osascript *)` — no control of other apps
- `Bash(automator *)` — no Automator workflows
- `Bash(curl *)` — no downloads/uploads via curl
- `Bash(wget *)` — no downloads via wget
- `Bash(git push --force *)` — no force push
- `Bash(chmod *)` — no permission changes
- `Bash(dd *)` — no raw disk writes
- `Read(~/.ssh/**)` — protect SSH keys
- `Edit(~/.ssh/**)` — protect SSH keys
- `Read(**/.env)` — protect secrets files
- `Read(**/.env.*)` — protect secrets files
- `Read(~/.aws/**)` — protect cloud credentials
- `Read(~/Library/Keychains/**)` — protect keychain
- `Edit(~/.zshrc)` — protect shell config
- `Edit(~/.claude/settings.json)` — Claude can't change its own settings
- `WebFetch(domain:*)` — no web pages at all (tool stays visible)
- `WebSearch` — no web search
- `mcp__*` — no MCP tools at all
### Ask
- `Bash(git push *)` — confirm every push
- `Bash(git commit *)` — confirm every commit
- `Bash(rm *)` — confirm every delete
- `Bash(mv *)` — confirm moves/renames
- `Bash(pip install *)` — confirm Python installs
- `Bash(npm install *)` — confirm Node installs
- `Bash(brew install *)` — confirm Homebrew installs
- `WebFetch` — confirm every web fetch
- `Agent(Explore)` — confirm before Explore subagents
### Allow
- `Bash(ls *)` — list folders freely
- `Bash(git status)` — check repo freely
- `Bash(git diff *)` — view changes freely
- `Bash(git log *)` — view history freely
- `Bash(python3 *)` — run Python freely
- `Bash(npm test)` — run tests freely
- `Bash(npm run *)` — run npm scripts freely
- `Read(~/Desktop/**)` — read Desktop without asking
- `Edit(/src/**)` — edit project src without asking
- `WebFetch(domain:docs.python.org)` — Python docs
- `WebFetch(domain:code.claude.com)` — Claude Code docs
- `WebFetch(domain:developer.apple.com)` — Apple docs
- `WebFetch(domain:github.com)` — GitHub pages
