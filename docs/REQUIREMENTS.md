# Task Manager — Requirements Specification (v0.8)

## 1. Vision & Problem Statement

You juggle many concurrent tasks, often pause halfway to handle urgent priorities, and work across multiple AI agents (**Claude**, **Codex**, **Gemini**). Today, context gets lost between switches and agents lack a shared, durable place to track progress.

This app is a **minimal, fast, low-memory macOS task manager** built around one idea:

- **One task = one self-contained folder + its own Git repo.**
- **Every task gets a short, stable ID** (e.g., `T-0001`) that you can hand to Claude, Codex, or Gemini so they immediately know *where* to read context and *where* to record progress.
- **When you come back to a paused task**, you see the **latest Git change only**—not a wall of history—so resuming takes seconds.

---

## 2. Core Workflow

```mermaid
flowchart LR
    A["Describe Task\n(Pick Project, Write, Return)"] --> B["Scaffold Folder\n(T-0001/ + git init)"]
    B --> C["Copy Task ID / Prompt\nto Claude, Codex, or Gemini"]
    C --> D["Agent Names New Task,\nUpdates Files\n+ One Commit When It Stops"]
    D --> E["Pause for Priority Task\n(Checkpoint if needed)"]
    E --> F["Resume Later\n(Resume Here + Latest Change)"]
    F --> C
```

---

## 3. Task Folder Structure (Template Only)

No built-in agent harness or persona folders—Claude, Codex, and Gemini already have their own harnesses. Each task is simply a clean, editable folder under a configurable root directory (e.g., `~/Tasks/T-0001/`):

```text
T-0001/
├── .git/                  # Isolated per-task git repository
├── .gitignore             # Excludes secrets, database dumps, data exports
├── README.md              # Task ID, title, description
├── PROGRESS.md            # Status header, "Resume here", linked repo state
├── BLOCKERS.md            # Open blockers, decisions, and pending checks only
├── LOG.md                 # Older progress and resolved blockers
├── AGENTS.md              # Short rules every agent follows
└── CLAUDE.md              # One-line pointer to AGENTS.md
```

- **Filesystem is the single source of truth.** Plain Markdown + Git, zero proprietary DB lock-in.
- **Customizable template:** Users can edit the template folder directly (e.g., add a `notes.md` or `sql/` folder) and every new task copies it. `PROGRESS.md` and its header are required; the other files can be changed.

### 3.1 `PROGRESS.md` Format

The header is the only place status, priority, and last agent are stored. The app and the agents both read and update it.

```markdown
---
id: T-0001
title: Fix auth timeout
status: active            # active | needs_you | paused | blocked | done
waiting_for:              # plan | answer | review; only with needs_you
mode: auto                # auto | plan | go; chosen by the user
plan:                     # approved, only after the user says so
priority: P1              # P0 | P1 | P2 | P3
project: Website           # sidebar group; empty = No project
tags: [auth, backend]     # any number of short labels
archived: false
last_agent: codex         # claude | codex | gemini | user
updated_at: 2026-12-28T19:30:00+06:00
---

## Resume here
- **Current state:** Token timeout reproduced; guard half written.
- **Next step:** Finish the refresh guard, then run the auth tests.
- **Blocked by:** Nothing.

## Linked repos
| Path | Branch | Last commit | Uncommitted files |
| --- | --- | --- | --- |
| /path/to/repo | fix/auth-timeout | a1b2c3d | src/auth/guard.ts |

## Checklist
- [x] Reproduced token timeout
- [ ] Add refresh guard
```

- **Keep it short:** "Resume here" stays under about 15 lines. Finished detail and resolved blockers move to `LOG.md`.
- **Task Git tracks the notes, not the product code.** Unfinished code stays in the linked repo, so "Linked repos" must say exactly where it is.
- **Invalid or missing header:** the app still lists the task, shows a warning, and never overwrites the file to repair it.

### 3.2 Commit Rules

1. **On start:** the agent commits nothing. Uncommitted notes go into its commit when it stops.
2. **On stop:** the agent updates `PROGRESS.md`, then makes **one** commit (`<agent>: <what changed>`, e.g., `codex: added refresh guard`).
3. **The user** can commit at any time with the Checkpoint button (`checkpoint: <note>`).
4. **Code repos are never touched by these rules.** Agents save notes with an exact command locked to the task folder (`git -C "<task folder>" --git-dir=.git --work-tree=. ...`), so it cannot act on the repo their shell is in. They commit, push, or merge code only when the user asks, and never directly on `main`.
5. Only one agent works on a task at a time.

---

## 4. Functional Requirements

### 4.1 Task Management (MVP)
- **FR-1 Create Task:** A chat-style start page. Pick a project, describe the task in plain words, and press Return (Shift-Return adds a line). There is no title, tag, or priority to fill in. Code folders can be attached with `+`.
- **FR-2 Auto-Provisioning:** On creation, automatically:
  1. Assign the next sequential ID (`T-0001`, `T-0002`, ...): highest existing ID plus one, counting archived and deleted tasks. New task folders are named with the ID only, so the path never changes when the task is named.
  2. Copy the user's task template into `<root>/T-0001/`. `README.md` gets the description word for word; `PROGRESS.md` gets the project and linked repo paths.
  3. Run `git init` and create an initial commit (`chore: initialize task T-0001`).
- **FR-3 Task List & Switching:** Display tasks in the left sidebar with title, ID, tags, status (`active`, `paused`, `blocked`, `done`), and a dot for uncommitted changes.
- **FR-4 Status, Pause/Resume & Archive:** One-click status change (`Needs You` / `Active` / `Paused` / `Blocked` / `Done`), saved to the `PROGRESS.md` header. **Archive** sets `archived: true` and hides the task from the default list. The folder never moves, so paths and IDs keep working.

- **FR-15 Projects:** The sidebar groups tasks into collapsible project sections. Creating a project asks for a name, an optional goal, and code folders; these are saved in `<root>/_projects/<name>.md`, where agents read them, and new tasks link to the project's folders. Clicking a project opens its page with the chat box and its tasks. A task belongs to a project through the `project` value in its header, so moving it never changes its folder or ID.
- **FR-16 Tags:** Add or remove any number of tags on a task, with suggestions from tags already in use. Click a tag to filter the list.
- **FR-17 Search:** One search box matches ID, title, project, tags, status, and priority as you type, plus text inside each task's Markdown files. Several words must all match. `#auth` searches tags only.
- **FR-18 Copy Task Name:** A one-click copy button on each task copies its ID and title (e.g., `T-0001 Fix auth timeout`).
- **FR-19 Agent Names the Task:** A new task has an empty `title`, and the app shows the start of the description until it is named. The first agent explores the request, then sets the title, tags, and priority and fills in the checklist. The app updates live. The user can rename it at any time.

- **FR-20 Plan When It Matters:** The chat box offers `Auto` (default), `Plan first`, and `Just do it`. In `Auto`, simple tasks run straight through. The agent stops with a one-page `PLAN.md` when a task touches more than one repo, changes a database, permissions, or an API, is hard to undo, or leaves a business rule unclear. In every mode it asks before anything hard to undo.
- **FR-21 Needs You:** Tasks waiting for a plan approval, an answer, or a review are grouped at the top of the sidebar. The task shows a bar to approve the plan, reply, or mark it done. Approving or replying saves the decision in the task folder and copies the prompt that continues the work.
- **FR-22 Visible Progress:** The sidebar and task header show steps done (e.g., `6/7`) and the next step, read from `PROGRESS.md`. Agents update it as they work.

- **FR-23 Delete:** Delete a task or a project after confirming. A task moves to the Trash with its notes and history, and its ID is never reused. Deleting a project trashes only its notes file; its tasks are kept under No project. Linked code is never touched.

- **FR-24 Images:** Paste or drop images into the chat box, a reply, or a Markdown file. They are saved as `attachments/image-N.png` in the task folder and linked from the text, and the agent prompt says to look at them. Clicking an image file shows it.

### 4.2 File Explorer & Editor (MVP)
- **FR-5 Explorer:** The first collapsible section of the middle column: the task's folder tree, hiding `.git/` internals.
- **FR-6 Preview & Editor:** Markdown opens as a formatted preview (headings, checklists, tables, code, images) with a Preview/Edit switch (`Shift+Cmd+V`). Other text files open in the editor, with `Cmd+S` save and an unsaved indicator. Links open task files in the app and code in VS Code or Finder.
- **FR-7 File CRUD:** Create, rename, and delete files or subfolders inside the task directory.
- **FR-8 Live External Reload:** Watch the whole tasks root so edits by Claude, Codex, or Gemini update the open file, the task list, and every uncommitted-change dot without restarting. If the user has unsaved edits in a file that changed on disk, warn and never overwrite either version silently.

### 4.3 Per-Task Git Changes & History (MVP)
- **FR-9 Changes:** The second collapsible section lists uncommitted files, including new and deleted ones. Click one to see its diff. This replaces the earlier global Files / Latest Change switch.
- **FR-10 Commit:** A message box and button in the Changes section commit everything in the task folder (respecting `.gitignore`), as `checkpoint: <message>`. Code repos are never touched.
- **FR-11 History:** The third collapsible section lists commits, newest first. Click one to see its full diff.

### 4.4 Multi-Agent Handoff (MVP)
- **FR-12 One-Click Copy Handoff:** Action to copy either:
  - Just the Task ID & path (e.g., `T-0001 (/Users/me/Tasks/T-0001-fix-auth)`), or
  - A short ready-to-paste prompt telling Claude / Codex / Gemini:
    - Exact absolute path of the task folder.
    - Instruction to read `README.md`, `PROGRESS.md`, and `BLOCKERS.md` first.
    - Instruction to record progress updates inside the task folder and follow the commit rules in `AGENTS.md`.
- **FR-13 Agent Attribution:** `last_agent` and `updated_at` in the `PROGRESS.md` header, plus the agent name in each commit message, show who touched the task last.
- **FR-14 Resolve Task by ID:** A shared skill lets any agent, opened in any repo, turn `T-0001` into `<root>/T-0001-*`, then read `AGENTS.md` and `PROGRESS.md` first. It stops and asks if there is no match or more than one.

### 4.5 Agent Integration (No CLI, No MCP)
- **Direct file access is the integration layer.** Agents read/write the task folder directly—no CLI companion and no MCP server required.
- **`AGENTS.md`:** Tells any agent how to update `PROGRESS.md`, `BLOCKERS.md`, and `LOG.md`, and contains the commit rules from 3.2. `CLAUDE.md` points to it.
- **Shared skill (required for MVP):** One skill, `~/.agents/skills/task-tracker`, linked into `~/.claude/skills`, implements FR-14. Confirm that Codex and Gemini both load it; if one does not, add the same rule to its global instructions file. The copied prompt (FR-12) always works as a fallback because it contains the full path.

### 4.6 Future / Nice-to-Have (Post-MVP)
- Optional "Open in VS Code / Finder / Terminal" button for the active task folder.
- Task-level linked repo status snippet (read-only branch/dirty indicator for any external repos listed in `PROGRESS.md`).

---

## 5. Non-Functional Requirements

| Category | Target |
| --- | --- |
| **Platform** | macOS only (Apple Silicon primary; universal build optional). |
| **Memory Footprint** | Target **< 50 MB**, measured as macOS memory footprint, not RSS. RSS also counts shared system libraries, so even a bare native app shows about 85 MB. Results in section 10. |
| **Startup Time** | Target: cold start **< 200 ms**; task switching **< 50 ms**. No option clearly met 200 ms (section 10). Task switching is not measured yet. |
| **Reliability** | All state lives on disk as plain files + Git. Save by writing a temporary file and renaming it, so a crash cannot leave a half-written file. |
| **Text** | Bangla and English must display, edit, and save correctly. |
| **Sensitive Data** | The default `.gitignore` covers `.env*`, keys, database dumps, and `.csv` / `.xlsx` exports. |
| **Offline / Privacy** | 100% local, zero cloud sync or telemetry. |
| **Dependencies** | Apple frameworks only (AppKit, with SwiftUI where it fits), the installed `git` CLI, and macOS FSEvents for file watching. No third-party packages by default. |

---

## 6. UI Layout (Simple & Minimal)

Three columns:

```text
+--------------------+---------------------+------------------------------------------+
| New task           | v Explorer       +  | F01.md                  [Preview | Edit] |
| New project        |     PROGRESS.md  M  |------------------------------------------|
| Search...          |     F01.md       A  | Opening the register                     |
|                    |---------------------|                                          |
| NEEDS YOU          | v Changes        2  | [x] Location names need a lookup per ID  |
|   Fix early logout |   [Message]         | [ ] Hidden columns delay rows       |
| WEBSITE            |   [Commit]          |                                          |
|   Fix auth timeout |     F01.md       A  |                                          |
|                    |---------------------|                                          |
|                    | v History           |                                          |
|                    |   o codex: audit    |                                          |
+--------------------+---------------------+------------------------------------------+
```

- **Left:** tasks grouped by project, with waiting tasks on top.
- **Middle:** Explorer, Changes, and History, each collapsible and resizable by dragging the lines between them.
- **Right:** the file as a preview or in the editor, or the diff of the selected change or commit. The task's title, status, and progress sit above.

---

## 7. Desktop GUI Stack Options (macOS Only, No Terminal UI)

| Option | Type | Typical RAM | Pros | Trade-offs |
| --- | --- | --- | --- | --- |
| **Rust + `egui` (`eframe`)** | Pure Rust GPU GUI | 75–128 MB (measured) | Single tiny binary, instant startup, zero web stack, great for personal tools. | Utility-style look; text editor & diff view need custom work; Bangla editing is broken (section 10). |
| **SwiftUI (macOS Native)** | Native Apple GUI | 21–23 MB (measured, AppKit) | Best macOS feel, built-in `NSTextView` editor & shortcuts, fast startup. | Not Rust. Builds with the installed Command Line Tools; full Xcode not needed for the test app. |
| **Rust + `Tauri 2`** | Rust + WKWebView | 70–87 MB (measured) | Uses built-in macOS WebKit (no Chromium), easiest VS Code-like tree/editor/diff UX. | Slowest startup; adds a tiny web frontend; very large diffs need a virtualized list. |

**Choice:** **Native macOS (Swift)**, confirmed 2026-12-28. The editor uses `NSTextView` and the diff uses `NSTableView`, as tested in section 10.

---

## 8. Out of Scope (First Version)

- Cloud sync, multi-user collaboration, or auth.
- Built-in agent harness / persona orchestration (Claude, Codex, Gemini bring their own).
- CLI companion binary and MCP server (direct filesystem read/write + `AGENTS.md` is faster and simpler).
- Running Claude/Codex/Gemini *inside* the app.
- Full IDE features (LSP, debugging, integrated terminal tabs, git branches/PR merging).
- Replacing Git repos of the target codebases themselves (each task folder has its own tiny progress repo).

---

## 9. Decisions (v0.8)

1. **Desktop GUI Stack:** **Native macOS (Swift)**. `egui` failed the Bangla editing test; `Tauri 2` uses more memory and starts slower (section 10).
2. **Default Tasks Root Folder:** `~/Tasks/` (created automatically if missing).
3. **ID Format:** Sequential (`T-0001`, `T-0002`, ...).
4. **Template:** Editable folder template (section 3) — no built-in agent harness.
5. **Agent Integration:** Direct file read/write only — no CLI companion, no MCP server.
6. **Status Storage:** `PROGRESS.md` header only; no database.
7. **Commits:** One per agent session, plus user checkpoints (section 3.2).
8. **Archive:** Hidden by a flag; the folder never moves and archived IDs are not reused.
9. **Grouping:** Projects and tags live in the `PROGRESS.md` header; task folders stay flat under one root.
10. **Look:** Modern, standard macOS design: sidebar, toolbar, system colors, light and dark mode.

---

## 10. GUI Stack Test Results (2026-12-28)

Small throwaway apps, release builds, same window size, on this Mac (Apple Silicon, macOS 27.3).

| Check | `egui` 0.38.1 | `Tauri 2` | Native macOS (AppKit) |
| --- | --- | --- | --- |
| Bangla display | Pass | Pass | Pass |
| Bangla edit and save | **Fail** | Pass | Pass |
| Typical task diff (292 lines) | Readable | Readable, 17 ms per frame | Readable |
| 20,000-line diff | Smooth | 68 ms per frame (plain list) | Smooth |
| Memory footprint | 75–128 MB | 70–87 MB | 21–23 MB |
| RSS | 110–119 MB | 167–172 MB | 84–89 MB |
| Startup, median of repeat launches | 197–203 ms | 491 ms | 225 ms |

- **Why `egui` failed:** `ো` and `ৌ` count as one caret position too many. Every one of them shifts later edits in the file, so Backspace did nothing at the end of the Bangla test file. Fixing this means patching `egui` itself.
- **`egui` ranges** cover its two renderers (`wgpu` and `glow`).
- **Not tested:** typing with a real Bangla keyboard (input was scripted), startup after a reboot, and the full app's memory with file watching and Git.
