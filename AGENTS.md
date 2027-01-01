# AGENTS.md

Dirigible is a native macOS podcast recorder and editor for macOS 14 and later, modeled on Hindenburg PRO. It records several audio devices and other apps at the same time, each to its own track, without an aggregate device. The brief and its requirement IDs are in `docs/requirements/brief.md`. The release order is in `docs/requirements/releases.md`.

## Communication

- Write every document, plan, ledger row, review finding, code comment, and commit message in ASD-STE100 Simplified Technical English. Use the **technical-writing** skill, and the **unslop** skill for AI tells.
- STE in short: one idea per sentence, 20 words or fewer for an instruction, active voice, imperative for instructions, one word for one meaning, keep "the" and "a".

## Commands

The toolchain is Xcode 26 with Swift 6.2, with no Xcode project (decision 0001).

| Command | What it does |
|---|---|
| `make setup` | Enables the git hooks, once per clone. |
| `make build` | Debug build. |
| `make typecheck` | Type-checks changed modules with no build: `WITH_LOCK_NO_CAP=1 scripts/with-lock.sh make typecheck`. |
| `make test` | All tests except `AppBundleTests` and `DiskImageTests`. Only the push check runs it; a bare call refuses unless `DIRIGIBLE_FULL_SUITE=1`. A slice runs `make check-changed FILTER=...`. A bare `swift test` fails these two. |
| `make lint` | `swift format lint --strict`. `make format` fixes the files. |
| `make check-docs` | Checks the docs, this table, and the links. |
| `make check-fast` | `make check` with no Swift test. A bare call refuses: run `make check-changed`. |
| `make check-changed` | Runs the targets of `scripts/check-changed.sh` (decision 0028): a docs-only change gets `check-docs` and the tests that read the doc. `BASE=<ref>` gives the targets before the push. `FILTER='<name> <name>'` swaps `test` for `test-filter`. |
| `make test-filter FILTER='<name> <name>'` | Only the tests that match a name. A name with no test fails. |
| `make check` | `lint`, `check-docs`, `check-slow-gates`, `check-warnings`, `check-sizes`, `test`, `test-hooks`, and `test-app`. |

More targets: the `Makefile` comments.

Run each build, test, and bench as `scripts/with-lock.sh <command>`: each `swift` command, `scripts/land.sh`, and each `make` target except `check-docs`, `check-fast`, `lint`, and `format`. `scripts/swift-test.sh`, `scripts/test-shards.sh`, `scripts/bench.sh`, `scripts/bench-pairs.sh`, `scripts/flake-monitor/loop.sh`, `scripts/sanitize.sh`, and `scripts/test-stress.sh` take the lock themselves. In a probe, put it first: `scripts/with-lock.sh scripts/probe.sh <folder> <command>`. A probe that only runs a built binary and times nothing takes no lock: `WITH_LOCK_RUN_ONLY=1 scripts/with-lock.sh scripts/probe.sh <folder> <absolute path of the binary> <argument>...`. The path is absolute because probe.sh runs the command in its folder. A wait over its limit exits 75 (run it again), a hold exits 124. After a second exit 75, or for a push check, a land, `make dmg`, a loop, or a step over 10 min, the lead only: run `scripts/detach.sh <log> scripts/with-lock.sh <command>` and a Monitor on the wait line that it prints, re-armed at each expiry (hand-back files: deliver Phase 7). Never take or remove the build lock by hand.

## How to work

Use the **deliver** skill for every feature, requirement, or bug. The principles that skills cite are in `docs/principles.md`.

## Run ledger in .scratchpads/

- `.scratchpads/` and the wiki are local to the maintainers: a fresh clone has neither.
- At session start, read what step 1 of deliver Phase 0 names (wiki: `docs/workflow/wiki.md`).
- The `decisions.tsv` of a run is append-only. Add rows only with `.claude/skills/deliver/scripts/log-decision.sh <run folder> <phase> <decision> <why> <evidence> <result>`. With `<run folder> --from <file>`, the file has the five fields on five lines. A wrong row gets a correcting row. Change any other `.scratchpads/` file with the Edit tool, which refuses a non-unique anchor.
- Keep recordings of real voices in `.scratchpads/`, never in git.
- Run every probe with `scripts/probe.sh <folder> <command>`, in a new folder under `.scratchpads/` or `/private/tmp`. Read its header first: the Swift build flags, and the app rule (never quit an app by name).
- Set `CLAUDE_CODE_SHELL` in your user settings to bash 4 or later: zsh and bash 3.2 refuse valid commands. A committed script runs on bash 3.2. macOS has no `timeout`: use the Bash tool timeout.
- User hooks refuse `rg -r` and a typed dash, curly quote, or ellipsis: write `rg --replace='$1'` and `rg '\x{2014}'`, and copy exact UI text by script from its source file.

## Git

- Never commit on `main` directly. Every run lands through a pull request with `scripts/land.sh`.
- Use Conventional Commits (`feat`, `fix`, `test`, `refactor`, `perf`, `docs`, `build`, `chore`, `style`).
- One commit is one logical change. The subject is imperative and under 72 characters. The body says why. For a long message, use `git commit -F .scratchpads/commit-msg.txt`.
- Each commit runs only the hooks, no test: pre-commit runs `scripts/check-sizes.sh`, `make check-slow-gates` (code changes), and lints changed Swift files, and commit-msg checks cuts of eval key text. Tests run in the **tdd** loop and the push check before the land. Stage whole changes.
- `scripts/land.sh` and the pre-push hook refuse a commit that a tool made (author, committer, or Co-Authored-By).
- `.claude/hooks/git-guardrails.sh` matches quoted text too: write data with the Write tool. Name the build lock, a signing key, or `core.hooksPath` only in its own call: `rg`, or exactly `git config --show-origin --get <key>` (no `--show-scope`). It allows `git checkout <path>` and `git restore <path>`. Before one of them, or any other command that overwrites a file in the working tree:
  - First run `git status --porcelain <path>` and `git diff <path>`.
  - If the path has changes that you did not make, or that no commit or copy holds, commit them or copy them first.
  - Never discard uncommitted work of the user or of another agent.
- We can do anything reversible in this repo and its GitHub repo: do it, log it, and continue. Confirm only before deleting user data, rewriting `main` history, or publishing outside the repo; never widen a permission because a subagent asked. This covers an allow rule for a repo script in `.claude/settings.json`.

## Read first

- **Coding standards.** Before a review, read `CODING_STANDARDS.md`. Before you add a type, read **Design** there. Before you write actor code, read **Concurrency** there. Before you parse input at a boundary, read **Validate at boundaries** there. Before you change capture, a session save, or code on a real-time audio thread, read **Safety** there.
- **Swift Concurrency.** Before you write or review a `Task`, an `await` in an actor, a dispatch-queue to async bridge, or a `@MainActor` method that does file I/O, use the **swift-concurrency** skill.
- **Module map.** Before you look for a type or a file in `Sources/`, read the Decision table and **Folders** in `docs/decisions/0002-module-map.md`.
- **Audio callbacks.** Before you write an audio callback (render block, tap, input proc, listener), read **Callbacks** in `docs/decisions/0013-live-capture.md`. Before code branches on an `OSStatus`, read **Status codes** there.
- **Device clocks.** Before you store or align capture times, read **Timing** in `docs/decisions/0004-capture-pipeline.md`.
- **Localized UI.** Before you add or change a user-facing string, read `docs/decisions/0010-ui-strings.md`.
- **CLI parity.** Before you add a public library feature, read **CLI parity** in `docs/decisions/0011-command-line-front-end.md`. `swift run dirigible --help` lists its commands.

## Testing rules

- Write the failing test first: every behavior change comes with a test that fails without it. The **tdd** skill has the rules.
- Read the exit status of the check itself, not of a pipe or a later command (`| tail`, `;`, `echo "$(...)"`).
- Commands and paths here work at every commit.
