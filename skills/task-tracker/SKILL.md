---
name: task-tracker
description: Find and continue a personal task by its ID, such as T-0001. Use whenever the user mentions a task ID like T-0001, asks to continue, pause, or record progress on a tracked task, starts a new unnamed task, or pastes a task name copied from the Tasks app.
---

# Task tracker

Each task is a folder of notes with its own Git repo, managed by the user's Tasks app.

## Find the task

1. Get the tasks root: run `defaults read io.github.erfan7135.tasks root 2>/dev/null || echo ~/Tasks`.
2. List folders matching `<root>/<ID>-*` or exactly `<root>/<ID>`.
3. If there is no match, or more than one, stop and ask the user. Never guess or create a task folder yourself.

## If `title` is empty

The task is new. `README.md` holds the user's request in their own words; do not change it. Explore the request and linked repos until you understand it, then fill in the `PROGRESS.md` header straight away: a short specific `title`, 1 to 4 lowercase `tags` (reuse existing ones), and `priority`. Also fill in "Resume here", "Linked repos", and "Checklist". Keep the folder name.

## Plan first, or just do it

Decide before changing product code, unless the header already says `plan: approved`. `mode` is the user's choice:

- `go`: do the work; write assumptions in `BLOCKERS.md`.
- `plan`: always propose a plan first.
- `auto` or missing: do simple work directly. Propose a plan if the task touches more than one repo, changes a database, permissions, or an API, is hard to undo, or leaves a business rule unclear.

To propose a plan, write a one-page `PLAN.md` (goal, steps, decisions the user must make with your recommendation, risks, how you will verify), match the "Checklist" to it, set `status: needs_you` and `waiting_for: plan`, save your notes as described below, and stop. Continue only after `plan: approved` or the user's approval in chat. If a reply asks for changes, revise and propose again.

In every mode, stop and ask before anything that is hard to undo.

## Work on it

1. Read `AGENTS.md` in the task folder and follow it. It has the progress rules. If it asks for a `recovered:` commit at the start, skip that step.
2. Read `PROGRESS.md` ("Resume here" first), then `README.md` and `BLOCKERS.md`. If `project` is set, also read the file in `<root>/_projects/` whose `name` matches. Look at any images these files link to in `attachments/`; they are part of the request. Another agent may have revised `PLAN.md` or `PROGRESS.md` between turns in the same chat: always re-read both from disk in full when resuming or after the user says the plan was updated.
3. Do the product work in the repos listed under "Linked repos", following each repo's own rules. If asked to review/revise a plan or review an implementation, stay read-only on product code and write updates/findings only to the task folder. In that role, approval of the plan approves the document only: set `plan: approved` and `status: ready` with an empty `waiting_for`, save, and stop. Whoever implements it sets `status: active` first. When told it is implemented, review the diff against each `PLAN.md` step and its "Done when" test.
4. Tick off the "Checklist" and update "Next step" as you go; the user watches them live.
5. When you stop, use `status: needs_you` with `waiting_for: answer` or `review` if anything is left for the user. Use `done` only when nothing is left; unmerged or unchecked work is not done. If an approved `PLAN.md` or the user asks to open a PR, open it before stopping (unless `PLAN.md` explicitly defers PRs to the end).
6. Before stopping, update `PROGRESS.md` and save your notes.

## Save your notes

Commit only the notes folder, with exactly these commands and the task folder's absolute path:

```sh
git -C "<task folder>" --git-dir=.git --work-tree=. add -A
git -C "<task folder>" --git-dir=.git --work-tree=. commit -m "<agent>: <what changed>"
```

Never shorten them to plain `git add` or `git commit`, because your shell may be inside a code repo. If they fail, leave the notes uncommitted and tell the user. Never push.

Nothing here allows a commit, push, merge, or branch change in a code repo. Do that only when the user asks for it, and never directly on `main` or `master`.
