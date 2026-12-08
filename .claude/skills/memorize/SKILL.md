---
name: memorize
description: Save the lessons ("maxims") learned in this chat as concise sub .md files in the project's memory folder and update the MEMORY.md index. "/memorize append [topic]" instead quickly writes a new, short MEMORY-APPENDIX file with only the latest messages - no reading, no analysis. Use only when the user runs /memorize or says "memorize", "ricorda", "salva in memoria", "save to memory". For a full context-transfer file use /handoff instead. Optional argument = topic hint or "append".
---

# Memorize — save lessons to project memory

The user runs this when they want Claude to remember things. Chats get deleted after `cleanupPeriodDays`; `memory/` stays.
Two modes:
- `/memorize [topic]` → steps 1, 2, 4, 5: maxims (sub .md files) + `MEMORY.md` index. Detailed overall, concise per line.
- `/memorize append [topic]` → step 3 only: fast and light in tokens.
Full context transfer (HANDOFF.md) is a different skill: `/handoff`.
Same language as the chat. Absolute dates `YYYY-MM-DD`.
**Never save** passwords, tokens, API keys, private personal data.

Memory folder: auto-memory path from your system prompt ("persistent file-based memory at …"); if none: `~/.claude/projects/<cwd with every non-letter/digit char replaced by "-">/memory/` (e.g. `/Users/x/Desktop/Claude's spot` → `-Users-x-Desktop-Claude-s-spot`). Create it if missing.

## 1. Read first (default mode)
`MEMORY.md` and the list of existing `.md` files.

## 2. Maxims — lessons learned, for Claude (default mode)
Short, reusable rules Claude should follow next time in this project. Cover everything useful (enough files), but each line concise. From this chat keep:
- decisions made and **why** · approaches that worked / failed
- problems hit + fix · mistakes to avoid · commands that work
- The user's preferences stated in this chat
Skip dead ends, chit-chat, anything obvious from code.
- One topic = one file `<topic-slug>.md` (use topic hint if given). Topic already has a file → **update it**: merge, replace outdated lines, no duplicates. Removed-but-maybe-useful text → verbatim to `memory/backup/<file>`.
- Each maxim: the rule, then `**Why:**` and `**How to apply:**` lines.
- Frontmatter: `name`, `description` (one line), `metadata: type: feedback|project`.
- **Max 150 lines per file.** Over → split by sub-topic.
- Nothing new learned → write no maxim file, say so.

## 3. MEMORY-APPENDIX — fast, latest messages only (append mode)
Don't read any file, don't analyse, don't change other files. Just write.
- Source: messages after the last `/memorize` (or `/memorize append`) in this chat; none → whole chat. Topic given → only that topic.
- Concise bullets: decisions + why, fixes, commands, the user's preferences.
- File: `MEMORY-APPENDIX-YYYY-MM-DD[-<topic-slug>].md` (add `-2`, `-3` if taken). Max 4,000 characters.
- Frontmatter: `name: memory-appendix-<date>[-topic]`, `description: <one-line summary>`, `metadata: type: feedback`.
- Index: add one line without reading `MEMORY.md`:
  `echo "- [Memory appendix <date>](<file>) — <one-line summary>" >> MEMORY.md`
  (Why: MEMORY.md is what loads into every chat; an unlisted file is never found.)
- Report: one line, file + character count.

## 4. Update index (default mode)
`MEMORY.md`, one line per file, no content: maxims first (`- [Title](file.md) — what's inside`), then memory appendices. Don't remove lines for files that still exist.

## 5. Report (default mode)
One line per file written/updated. Nothing else.
