---
name: handoff
description: Write or update HANDOFF.md in the project folder (not in ~/.claude) - a very detailed full current-state overview of the project, to transfer context to a new chat. Used rarely. "/handoff append [topic]" instead writes a new, short, dated HANDOFF-APPENDIX file with only the latest messages, ignoring all other files. Use only when the user runs /handoff or asks for a handoff. For lessons use /memorize instead. Optional argument = topic hint or "append".
---

# Handoff — full context transfer

The user runs this rarely, so a new chat (or another model) can pick up the project with full context.
Files go in the **project folder** (current working directory root), not in `~/.claude/projects/.../memory/`.
Two modes:
- `/handoff [topic]` → step 1: create or update `HANDOFF.md`. Super detailed.
- `/handoff append [topic]` → step 2: one **new** short dated file. Ignores everything else.
Lessons for Claude are a different skill: `/memorize`.
Same language as the chat. Absolute dates `YYYY-MM-DD`.
**Never save** passwords, tokens, API keys, private personal data (the project folder may be a git repo pushed online).

## 1. HANDOFF.md — full overview, super detailed
State of the art of the project **today**, not a diary. Detailed enough that a new chat needs nothing else. Max **16,000 characters** (check `wc -c`; over → cut detail, merge sections).
- Exists → first copy it verbatim to `memory/backup/HANDOFF-YYYY-MM-DD.md` (add `-2`, `-3` if taken; memory folder path below), then update it: re-check only what this chat touched + versions; keep the rest if still true.
  Why there: backups stay out of the project folder (and out of git).
- New → build it from the project files.
  Old `PROJECT.md` in the memory folder (`~/.claude/projects/<cwd with every non-letter/digit char replaced by "-">/memory/`) → use it as the base, then `mv` it to `memory/backup/` and remove its line from `MEMORY.md`.
- **Facts from the code, not from the chat**: read real files (`requirements.txt`, `package.json`, `Package.swift`, `platformio.ini`, sources…) for libraries, versions, commands.
- End with `## Appendices`: one line per `HANDOFF-APPENDIX-*.md` in the folder (file name only, don't open them).
- Format (drop sections that don't apply):
  ```markdown
  # <Project> — state of <YYYY-MM-DD>
  ## Purpose
  ## Status / version
  ## How it works        (architecture, data flow)
  ## File map            (path — what it does)
  ## Libraries           (name — version — why)
  ## Requirements        (OS, hardware, accounts, tools)
  ## Build / run / install
  ## Configuration
  ## Known issues
  ## Next steps
  ## Appendices
  ```

## 2. HANDOFF-APPENDIX — short, latest messages only (append mode)
Don't read or check any file. Don't analyse. Just write.
- Source: messages after the last `/handoff` (or `/handoff append`) in this chat; none → whole chat. Topic given → only that topic.
- Short and clear, not verbose like HANDOFF.md: headings + bullets, what changed, decisions + why, commands.
- File: `HANDOFF-APPENDIX-YYYY-MM-DD[-<topic-slug>].md` in the project folder (add `-2`, `-3` if taken). Max 4,000 characters.

## 3. Report
One line per file written + character count. Nothing else.
