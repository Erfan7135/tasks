# Tasks

A small native macOS app for people who juggle many tasks across AI coding agents.

Describe a task in a chat box, then hand it to Claude, Codex, or Gemini. Each task is a plain folder of Markdown notes with its own Git history, so any agent can pick up where the last one stopped, and you can see exactly what changed.

## What it does

- **Chat-style start:** pick a project and describe the work. The agent names the task, tags it, and writes the checklist.
- **Plans when they matter:** simple tasks run straight through. Bigger ones are told to stop with a `PLAN.md` for your approval.
- **Needs You:** tasks waiting for an approval, an answer, or a review rise to the top.
- **Prompts by role:** copy a Review Plan, Implement, or Review Code prompt, so one agent can plan and another build. An approved plan waits as Ready to Implement.
- **Explorer, Changes, History:** browse a task's files, commit its notes, and read past commits.
- **Markdown preview and editor**, with pasted images and attached files such as Excel or PDF. Bangla displays, edits, and saves correctly.
- **Local only:** plain files and Git. No account, database, or telemetry.

## Build and run

You need macOS 15 or later and Apple's Command Line Tools (`xcode-select --install`). Full Xcode is not required.

```sh
scripts/build-app.sh
open dist/Tasks.app
```

Your tasks live in `~/Tasks`. To try the app on throwaway data:

```sh
open -n --env TASKS_ROOT=/tmp/tasks-demo dist/Tasks.app
```

## Let agents find tasks by ID

**Copy Agent Prompt** works with any agent and no setup. To also say just "continue T-0001", install the skill:

```sh
mkdir -p ~/.agents/skills ~/.claude/skills
cp -R skills/task-tracker ~/.agents/skills/
ln -s ~/.agents/skills/task-tracker ~/.claude/skills/task-tracker
```

## How a task is stored

```text
~/Tasks/T-0001/
├── README.md      Your request, in your own words
├── PROGRESS.md    Status, next step, linked repos, checklist
├── PLAN.md        A proposed plan, for bigger tasks
├── BLOCKERS.md    Open questions and decisions
├── LOG.md         Older progress
├── AGENTS.md      Rules every agent follows
└── attachments/   Pasted images and attached files
```

Agents save notes with a Git command locked to this folder, so it cannot commit to the code repo they are working in. The rules are written instructions, not enforcement: protect `main` in your code repos.

## Project layout

| Path | What it holds |
| --- | --- |
| `Sources/TaskCore` | Storage, Git, diffs, Markdown, and agent rules. No UI. |
| `Sources/Tasks` | The app (SwiftUI and AppKit, no third-party packages). |
| `Tests` | Run with `swift test`. |
| `scripts` | Builds the app bundle and its icon. |
| `skills` | The shared agent skill. |
| `docs/REQUIREMENTS.md` | Requirements, decisions, and GUI test results. |

## License

[MIT](LICENSE)
