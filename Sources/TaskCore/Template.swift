import Foundation

/// Files written to `<root>/_template` on first launch. People can edit them there.
enum Template {
    /// SHA-256 of AGENTS.md and PROGRESS.md as shipped by earlier versions.
    static let shipped: Set = [
        "aa38d4a0d895ca6b9679b895db788e2daadc313ff4d6fa70318040edf56f641e",
        "9cb1761dce47c01b38e84e02dfafd53ea3be5261e6ab799041e00c4beda0d93b",
        "a5d5ea5e55d669fcf3a127aa6201d35280d82980eb148c0a8d55a93a508c8921",
        "0b5c4c0b28e79802f08c98189c94589a4b829959f63fedbd3ffbd2f74bb1ad68",
        "35b27c57fc8d0995e428ce6e0beda5c90d01149243a4ab688a32ec0ab1c364b5",
        "dd16405e8ce9e96d65bec188f130955cde40438d964ee4af162781008508cca6",
    ]

    static let files: [String: String] = [
        ".gitignore": """
        .DS_Store
        .env*
        *.pem
        *.key
        *.p12
        *.dump
        *.sql.gz
        *.bak
        *.csv
        *.xls
        *.xlsx

        """,
        "README.md": """
        # {{ID}}: {{TITLE}}

        {{DESCRIPTION}}

        """,
        "PROGRESS.md": """
        ---
        id: {{ID}}
        title: Untitled
        status: active            # active | needs_you | ready | paused | blocked | done
        waiting_for:              # plan | answer | review; only with needs_you
        mode: auto                # auto | plan | go; chosen by the user
        plan:                     # approved, only after the user says so
        priority: P2              # P0 | P1 | P2 | P3
        project:                  # sidebar group; empty = No project
        tags: []
        archived: false
        last_agent: user          # claude | codex | gemini | user
        updated_at:
        ---

        ## Resume here
        - **Current state:** Not started.
        - **Next step:** Read README.md and plan the first step.
        - **Blocked by:** Nothing.

        ## Linked repos
        | Path | Branch | Last commit | Uncommitted files |
        | --- | --- | --- | --- |
        {{REPOS}}

        ## Checklist
        - [ ] First step

        """,
        "BLOCKERS.md": """
        # Blockers and decisions

        Keep only open items here. Move resolved ones to LOG.md.

        ## Blockers

        ## Decisions needed

        ## Pending checks

        """,
        "LOG.md": """
        # Log

        Older progress and resolved blockers, newest first.

        """,
        "CLAUDE.md": """
        Read and follow AGENTS.md in this folder.

        """,
        "AGENTS.md": """
        # Rules for agents

        This folder tracks one task. It holds notes, not product code.

        ## When you start
        1. Do not commit, stash, or reset anything at the start, here or in a code repo.
           Uncommitted notes in this folder are normal; they go into your commit when you stop.
        2. Read `PROGRESS.md` ("Resume here" first), then `README.md` and `BLOCKERS.md`.
        3. If `project` is set, read its notes: the file in `../_projects/` whose `name` matches.

        ## If `title` is empty (new task)
        `README.md` holds the user's request in their own words. Do not change it.
        1. Explore the request and any linked repos until you understand the task.
        2. Fill in the `PROGRESS.md` header as soon as you do, because the user sees it live:
           - `title`: short and specific, about 3 to 7 words, in the language of the request.
           - `tags`: 1 to 4 lowercase labels. Reuse existing ones: `grep -h '^tags:' ../T-*/PROGRESS.md`.
           - `priority`: P0 (urgent) to P3 (someday). Keep P2 unless the request suggests otherwise.
        3. Fill in "Resume here", "Linked repos", and "Checklist".
        4. Keep the folder name.

        ## Plan first, or just do it
        Decide this before you change any product code. `mode` in the header is the user's choice:
        - `go`: do the work without stopping for approval. Write assumptions in `BLOCKERS.md`.
        - `plan`: always propose a plan first.
        - `auto`: if the task is simple, just do it. Propose a plan if it touches more than one repo,
          changes a database, permissions, or an API, is hard to undo, or leaves a business rule unclear.

        To propose a plan:
        1. Write `PLAN.md`, one page at most: goal, steps, decisions the user must make (each with your
           recommendation and what happens if it is wrong), risks, and how you will verify the result.
        2. Make the "Checklist" match the plan's steps.
        3. Set `status: needs_you` and `waiting_for: plan`, save your notes (see "Saving your notes"), and stop.
        4. Start only when the header says `plan: approved`, or the user approves in chat (then set it yourself).
           If you were asked only to plan or review, approval is not a request to build: set `plan: approved`
           and `status: ready`, save your notes, and stop. Whoever implements it sets `status: active`.
        5. If the user replies with changes, update the plan and propose it again.
        6. If an approved plan must change in a way the user would care about, clear `plan` and propose it again.

        In every mode, stop and ask before anything that is hard to undo.

        ## While you work
        - Tick off "Checklist" items and update "Next step" as you go, not only at the end. The user watches them live.
        - Product code stays in the linked repos. Follow each repo's own rules there.
        - Nothing in this file allows a commit, push, merge, or branch change in a code repo. Do that only when
          the user asks for it, and never directly on `main` or `master`.
        - Do not put passwords, tokens, or personal data in this folder.

        ## Before you stop
        1. Update `PROGRESS.md`:
           - Header: `status` (see below), `last_agent` (claude, codex, or gemini), and `updated_at`. Keep the header format.
           - "Resume here": current state, next step, blockers. Keep it under 15 lines.
           - "Linked repos": path, branch, last commit, and uncommitted files.
        2. Keep only open items in `BLOCKERS.md`. Move finished detail to `LOG.md`.
        3. Save your notes.

        ## Saving your notes
        Make one commit of this notes folder with exactly these two commands, from any directory:

        ```sh
        git -C "{{FOLDER}}" --git-dir=.git --work-tree=. add -A
        git -C "{{FOLDER}}" --git-dir=.git --work-tree=. commit -m "<agent>: <what changed>"
        ```

        They can only touch this folder. Never shorten them to plain `git add` or `git commit`, because your
        shell may be inside a code repo. If they fail, leave the notes uncommitted and tell the user. Never push.

        Choose the status honestly:
        - `needs_you`: the user must do something. Set `waiting_for` to `plan`, `answer` (put the question in
          `BLOCKERS.md`), or `review` (say in "Next step" what to check, for example an open PR).
        - `ready`: the plan is approved and nobody has started building it.
        - `done`: nothing is left for anyone. Work that is unmerged or unchecked is not done.

        Only one agent works on this task at a time.

        """,
    ]
}
