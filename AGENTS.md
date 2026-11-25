# AGENTS.md

## Project Overview
**ReLang** is a macOS Swift application that converts previously typed text between English (QWERTY) and Thai (Kedmanee) keyboard layouts and switches the active input language when double-tapping the Caps Lock key (e.g., "อรกำน" → "video").

## Auto-load Skills
The following skills are configured for this repository. Any AI agent working in this workspace MUST consult and adhere to these skills:
- **`git-candy`** (`~/.gemini/config/skills/git-candy/SKILL.md`): Use for all Git operations, commit messages, and branch safety.
- **`karpathy-guidelines`** (`~/.gemini/config/skills/karpathy-guidelines/SKILL.md`): Follow defensive coding practices, avoid overengineering, and verify changes.

> **Agent Instruction**: Before starting relevant tasks or upon session initialization, read the corresponding `SKILL.md` files listed above and strictly follow their procedures.
