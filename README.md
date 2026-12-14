# Gyeot (곁)

> A native, zero-dependency macOS floating AI workspace panel that unifies **Codex**, **Claude Code**, **Antigravity**, **Grok**, and **Cursor** — with in-app OAuth login, reasoning-effort control, Fast mode, `@MacApp` automation, shared MCP tools, `$skills`, and Git worktree branching.

[English](README.md) · [한국어](README.ko.md)

<!-- TODO: Add a 10-second demo GIF here before making the repo public! -->
<!-- ![Gyeot Demo](assets/demo.gif) -->

---

## Why Gyeot?

Most coding-agent workflows force you to bounce between terminal tabs, separate desktop apps, and disconnected MCP configs. **Gyeot** (*Korean for "beside you"*) sits quietly in your macOS menu bar and opens anywhere with a single chord (**Left ⇧ + Right ⌘**), giving you one fast, native panel across your local CLI agents.

- **Zero third-party Swift dependencies** — Pure Swift (`~11.8K LOC`), SQLite-backed local session store (`~/Library/Application Support/Gyeot/Gyeot.sqlite`), built specifically for Apple Silicon & macOS 26+.
- **One panel, five agents** — Switch seamlessly between **OpenAI Codex**, **Claude Code**, **Antigravity**, **Grok**, and **Cursor** with in-app OAuth login, account switching, and logout backed by each official CLI (`codex login`, `claude auth login`, `agy login`, `grok login --oauth`, `cursor-agent login`). No OAuth token copying.
- **Granular reasoning & Fast mode** — Scrub through model-specific reasoning levels with a tactile slider, or toggle Codex **Fast mode** (`priority` / `fast` service tier) per request without mutating global CLI settings.
- **Context-aware `@` and `$` mentions**:
  - `@MacApp` — Grant per-request Accessibility / Screen Recording control so agents can inspect, click, scroll, or read open Mac windows (with explicit approval prompts).
  - `@MCP / Connected Apps` — Use provider-connected tools or share MCP connections across providers (e.g., invoke a Codex-connected Google Drive tool from Claude Code).
  - `$Skill` — Autocomplete local or provider-supplied `SKILL.md` workflows directly from the prompt bar.
- **Three structured output tabs**: **Chat** (quick inline follow-ups), **Tasks** (editable deliverables, prerequisites, and completion criteria that can spin up child sub-sessions), and **Plan** (structured recommendations and execution steps).
- **Git diffs, Undo & Worktree branching** — Inspect per-file diffs in your workspace, safely revert verified changes without clobbering your staging area, or fork a conversation into an isolated Git worktree under `~/.codex/worktrees`.
- **Ambient focus atmosphere** — Subtle, shared weather overlays (snow, rain, cherry blossoms, fireflies, sunlight) that respect macOS *Reduce Motion*.

---

## Screenshots

| App & Window Control (`@`) | Skill Autocomplete (`$`) | Shared Connections |
| :---: | :---: | :---: |
| ![App Control](assets/Gyeot-Apps.png) | ![Skills](assets/Gyeot-Skills.png) | ![Connections](assets/Gyeot-Connections.png) |

---

## Requirements

- **macOS 26.0+** (Apple Silicon recommended)
- **Swift 6.2+** (for building from source)
- At least one supported CLI agent installed and authenticated locally:
  - **Codex**: `codex login`
  - **Claude Code**: `claude auth login`
  - **Antigravity**: `agy login`
  - **Grok**: `grok login --oauth`
  - **Cursor**: `cursor-agent login`

---

## Quick Start (Build from Source)

```bash
git clone https://github.com/hngl-dev/Gyeot.git
cd Gyeot

# Run unit tests
swift test

# Build Gyeot.app (ad-hoc signed for local use)
bash Scripts/build-app.sh

# Launch
open ../Gyeot.app
```

You can customize the build output and scratch paths:

```bash
DEST=/Applications/Gyeot.app SCRATCH=.build bash Scripts/build-app.sh
```

> **Note on code signing:** `Scripts/build-app.sh` applies local ad-hoc signing (`codesign --sign -`). For public distribution, Developer ID signing and notarization are required.

---

## Key Shortcuts

| Shortcut | Action |
| --- | --- |
| **Left ⇧ + Right ⌘** | Toggle the floating quick panel (falls back to `⌃⌥G` if Input Monitoring isn't granted; supports Karabiner `Left ⇧ + F13`) |
| **Enter** / **Shift + Enter** | Send message / New line |
| **⌘V** | Attach a clipboard image (resized up to 1,600px JPEG for supported models) |
| **⌘J** | Open the full Session window |
| **⌘K** | Search sessions, drafts, and projects |
| **@** / **$** | Mention running Mac apps, MCP/connected apps, or `$skills` |

---

## Architecture

```text
Sources/
├── GyeotCore/      # Provider adapters (Codex, Claude, Antigravity, Grok, Cursor), SQLite LocalStore,
│                   # shared MCP server bridge, session index, turn diffs, panel state
└── Gyeot/          # Native SwiftUI/AppKit floating panel, session sidebar,
                    # Accessibility & ScreenCapture Mac control, ambient weather UI
Tests/
└── GyeotCoreTests/ # Unit tests for core domain, integrations, sessions, transcripts, turns
Scripts/
├── Icon.swift      # Programmatic app icon generator
└── build-app.sh    # Release build & .app bundler
```

---

## Privacy & Security

- **Local-first storage:** Conversations, drafts, and file change logs stay on your Mac in `~/Library/Application Support/Gyeot/Gyeot.sqlite`.
- **No silent capture:** No background screen recording or clipboard harvesting. Images and window contents are only sent when you explicitly attach them or approve a Mac-control tool call.
- **Credential isolation:** Gyeot relies on your existing official CLI sessions and never copies OAuth tokens across providers.

---

## License

MIT License — see [LICENSE](LICENSE) for details.

Provider logos in `Sources/Gyeot/ProviderLogos` are from [Lobe Icons](https://github.com/lobehub/lobe-icons) (MIT).

---

*Note: Gyeot (곁) is an independent open-source macOS AI workspace panel and is not affiliated with any identically named macOS display utility on the App Store.*
