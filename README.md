<p align="center"><img src="app/AppIcon.svg" width="160" alt="Claude's Spot icon"></p>

# Claude's Spot

A small native macOS app to look after what [Claude Code](https://claude.com/claude-code) keeps on your Mac: memories, settings and skills, all in one window.

Chats get deleted after a while (`cleanupPeriodDays`), but `memory/` folders stay. Claude's Spot helps you keep that knowledge tidy, find it again, and move it to another Mac.

Everything stays local. The app only works on `~/.claude` (handoff export also reads your project folders), it never sends anything anywhere, and deleted files go to the macOS Trash.

## What it does

**Memories**
- Every `memory/*.md` file of every project, including each project's `backup/` folder.
- Edit, copy the `@path` (paste it in a chat to point Claude to a file), move to Trash.

**Library**
- Search across memories, `HANDOFF` files and, optionally, chats.
- Files grouped automatically by shared words, plus your own tags from `tags.md`.
- Similar files, a word list, and "Make Tag" to turn a group into a tag.

**Skills**
- Personal skills, skills synced from claude.ai and plugin skills, with their `SKILL.md`.

**Settings**
- General: model, permission mode, chat retention, theme (with previews), plugins.
- Permissions: deny / ask / allow rules and extra folders, with suggestions from `permission-rules.md`.
- Raw JSON editor and the global `CLAUDE.md`.
- Every change to `settings.json` is backed up first (last 20 kept in `~/.claude/settings-backups/`).

**Export & Import**
- Settings, `CLAUDE.md`, skills, agents and commands → one `.zip`, to import on another Mac. Paths are adapted to the new user's home folder.
- All memories → one `.zip`, one folder per project.
- All handoffs → one `.zip`, one folder per project.

## Export skills

Exports work without them; two paid skills create the files worth exporting:

- [`/memorize`](https://agensi.io/r/ITSHAARTT?to=/skills/memorize-save-what-claude-learned-to-project-memory): saves a chat's lessons as short memory files.
- [`/handoff`](https://agensi.io/r/ITSHAARTT?to=/skills/handoff-full-project-overview-for-a-new-chat): writes `HANDOFF.md`, a full overview of the project's state for a new chat.

Install: unzip into `~/.claude/skills/`. The app notices them when you switch back to it.

## Install

Requires macOS 14 or later (Liquid Glass look on macOS 26+) and Xcode to build.

```
git clone https://github.com/haartt/Claude-s-Spot
cd Claude-s-Spot
app/build.sh
```

Then open `app/Claude's spot 2.2.app`. The folder is portable: move it anywhere.

## Files

| Path | What |
|---|---|
| `app/Sources/` | Swift source: `Core.swift` (file logic), `Store.swift` (state), `Views.swift` (UI), `Library*.swift` (search + tags), `Agensi.swift` (paid skill names + links) |
| `app/build.sh` | build script |
| `app/AppIcon.svg` | icon drawing (`AppIcon.icns` is made from it) |
| `permission-rules.md` | permission rule reference + the suggestion list used by the app |
| `tags.md` | your Library tags, one per line: `name: keyword, keyword` |
