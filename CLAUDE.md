# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project status

Phase 1 is implemented: `task-agent --init` and `task-agent <branch> [--base <branch>]`, backed by
Docker Sandboxes (`sbx`). The tool is **bash**, not Java — the `.idea/` directory is a leftover of the
original scaffold and is not used by the build or the tests.

`--done` and `--update` were added on top of Phase 1 by explicit decision (issues #3 and #4), and
`--version` by a further one (issue #6, which needed a version to compare), which is why none of them
are in the Phase 1 exclusion list under "Scope discipline" below. `--done --force` joined them by
issue #23, `--list` by issue #25, `--here` / `--done --here` by issue #34, and `--fork` by issue
#36. Everything else in that list still applies.

Issue #18 added the transcript rescue. It adds no flag and no argument: it is a step inside the two
teardown paths that already existed. A standalone `--rescue` was considered and deliberately left out
— see "Scope discipline".

`--init` gained an optional **preset** argument by a further explicit decision, and later a wizard, a
free selection of JDK and parts, and a choice of agent — see "How `--init` composes a kit" below. Those
decisions cover what `--init` writes and nothing else: they are not licence to start forwarding `sbx`
options. `task-agent` passes none, deliberately
(`docs/adr/0002-ports-and-env-stay-outside-task-agent.md`).

The command was renamed from `agent-task` to `task-agent` in v0.2.0 (issue #8). The rename covers the
executable, the `TASK_AGENT_*` environment overrides, the `[task-agent]` log prefix and the release
asset. It deliberately stops there: the repository is still `agent-cli`, the internal `AGENT_*`
variable prefix still refers to agent-cli rather than to the command, and — load-bearing — the
`agent-` sandbox prefix and every derived worktree path are **unchanged**, so tasks started before the
rename are still found afterwards. Do not "finish" the rename into those.

## Intent

`agent-cli` is an orchestrator CLI for isolated AI agent development. The model is
**branch → worktree → sandbox → agent**: each task gets its own git branch, its own linked git
worktree, and its own Docker Sandbox running the agent the project kit names (Claude Code by default).

Two analysis documents in `docs/` explain where the design comes from:

- `docs/current-script-analysis.md` — a function-by-function dissection of the predecessor tool
  `claude-task`, including the defects Phase 1 deliberately fixes.
- `docs/runtime-discussion.md` — the runtime comparison that led to Docker Sandboxes.

## Layout

```
bin/task-agent       argument parsing, dispatch, help — no git or sbx logic
lib/version.sh       TASK_AGENT_VERSION — the single source of truth for the version
lib/logging.sh       info / success / warning / error / die  (everything to stderr)
lib/naming.sh        pure naming functions: slug, short hash, worktree/sandbox/project ids
lib/git.sh           repo checks, main-root resolution, branch validation/detection/creation
lib/worktree.sh      worktree path derivation, registered-worktree lookup, create-or-reuse/remove
lib/sandbox.sh       sbx presence, existence check, argv construction, execution
lib/agents.sh        the agents task-agent can start: names, sbx references, login hints
lib/jdks.sh          reading the Java catalogue (presets/java-versions.conf)
lib/compose.sh       selections: parsing `jbr25-vaadin-playwright`, and rendering the kit template
lib/wizard.sh        the questions `--init` asks at a terminal; it only fills in a selection
lib/scaffold.sh      `--init`, the preset table and the kit digest: download template and catalogue,
                     compose spec.yaml and move it into .sbx/kit; also reads the kit's agent
lib/kit.sh           the applied-Sandbox-Kit cache under .git/agent-cli/kit (a cache, not state)
lib/transcripts.sh   rescuing the agent's *.jsonl session transcripts out of a sandbox to the
                     host, immediately before the sandbox is destroyed
lib/listing.sh       `--list`: the read-only view of what exists, related from `git worktree list`
                     and `sbx ls -q` alone
lib/projectconfig.sh carrying the project's own .claude/ into a task's worktree, and taking the
                     copies back out before the worktree is removed
lib/session.sh       orchestration of `task-agent <branch>`, `task-agent --done <branch>`, and the
                     workbench's `--here` and `--done --here`
lib/selfupdate.sh    `--update` only: version probe, then install the latest release in place
presets/template/spec.yaml   the kit template; published: every installed version downloads it
presets/java-versions.conf   the Java catalogue; published likewise
presets/{generic,vaadin,vaadin-claude}/  frozen, for task-agent up to v0.10.1 only — never edit
scripts/build-bundle.sh  dev-time only: concatenates bin/ + lib/ into the single-file release
                         artifact `.github/workflows/publish.yml` publishes; not runtime code
tests/               bats suite (see below)
```

`bin/task-agent` resolves its own directory through symlinks, so a symlinked install works.

## Architectural rules

These are load-bearing. Breaking one of them breaks the tool's core guarantees.

1. **No persisted session state, with one bounded exception.** What exists is rediscovered per
   invocation from `git worktree list --porcelain` and `sbx ls -q` — never read back from a file
   agent-cli wrote earlier. Do not add a session registry, a database, a lockfile,
   `~/.agent-cli/sessions/` or equivalent.

   The one exception, added by explicit decision for issue #7, is the applied-Sandbox-Kit cache in
   `lib/kit.sh` at `<main-repo>/.git/agent-cli/kit/<sandbox>`. It exists because Docker Sandboxes
   offers no way to ask a sandbox which kit it currently has — re-measured on sbx v0.42.1:
   `sbx ls --json` reports `name`, `id`, `agent`, `status` and `workspaces` and no kit at all, and
   `sbx kit inspect` takes a kit *reference*, not a sandbox. `sbx inspect --json <sandbox>` (seen on v0.48.0) does
   list a sandbox's `kits`, but as the reference it was given — a path — so a changed kit at the
   same path is indistinguishable, and the cache is still needed. It is permitted only as a **cache**,
   and that is what bounds the exception:

   - It may never be consulted to decide whether a branch, a worktree or a sandbox exists.
   - Losing, deleting or corrupting it may only cause the kit to be applied once more than
     necessary — never a wrong conclusion, never a failed start.

   Any new persisted data must meet the same two conditions, or it is not allowed.
2. **Identifiers are `<slug>-<hash>`, and the hash comes from the raw branch name.** This is what
   keeps `feature/foo`, `feature-foo` and `Feature/Foo` apart. Never use a bare sanitised branch name
   as a path or a sandbox name.
3. **A new branch is created from the resolved base, never from the caller's HEAD.** `--base` defaults
   to `main`. If the base does not exist locally or as `origin/<base>`, fail — do not fall back.
4. **An existing branch is reused untouched.** No reset, no rebase, no merge of the base into it.
5. **Git's registered worktree information is the source of truth.** If a branch already has a
   worktree, reuse that path even when it differs from the derived one — **unless it is the main
   checkout, which is never a task's worktree** (issue #36,
   [ADR 0006](docs/adr/0006-main-checkout-is-never-a-task-worktree.md)).
6. **Parse `git worktree list --porcelain` line-oriented, taking the whole remainder of the line as
   the value.** Splitting on whitespace breaks every path containing a space.
7. **External commands are invoked through bash arrays**, never by interpolating branch names or
   paths into a shell string. `lib/sandbox.sh` separates argv construction from execution so the argv
   can be asserted element by element in tests.
8. **`--clone` is never passed to `sbx`.** It would run the agent on an in-container clone, breaking
   the guarantee that edits and commits are immediately visible on the host.
9. **agent-cli does not manage Claude authentication.** No copying of credentials into or out of a
   sandbox, no `ANTHROPIC_API_KEY` forwarding. That is Docker Sandboxes' responsibility.

   The rule targets F32 of the predecessor, which bind-mounted `~/.claude-container/{claude,claude.json}`
   into the container to carry credentials. It is deliberately about **credentials**, not about
   `~/.claude` as a directory: rescuing the agent's *transcripts* out of a sandbox before it is
   destroyed is a separate, permitted concern (`lib/transcripts.sh`, issue #18). It runs in the
   opposite direction — sandbox to host — copies `*.jsonl` only, and never touches
   `.credentials.json`. `docs/current-script-analysis.md` lists "Agent auth / history" and
   "Agent conversation state" as two separate rows for exactly this reason.
10. **Every path handed to `sbx` must be the *physical* path.** Git canonicalises paths, so a linked
    worktree's `.git` pointer always names a physical path. Mounting a symlinked alias instead puts
    the workspace at a path the pointer does not name, and git inside the sandbox fails with
    `fatal: not a git repository`. agent-cli gets this right for free by deriving everything from
    `git_main_repo_root` and `git worktree list`, both of which git reports physically — so never
    introduce a path from another source (`$PWD`, an argument, `mktemp`) without canonicalising it
    with `cd -P … && pwd`.

## How the linked worktree works inside the sandbox

A linked worktree's `.git` is a *file* containing an absolute `gitdir:` path into the main
repository's metadata, and that metadata directory's `commondir` points back again. Neither target
lives under the worktree.

`sbx` mounts every workspace **at the same absolute path it has on the host**, so agent-cli simply
passes two workspaces — the worktree, and the main repository's `.git` directory — and both pointers
resolve unchanged. No path rewriting, no clone, no copy.

`tests/spike/sandbox-worktree.bats` exists specifically to keep this assumption honest.

## What task-agent asks `sbx`, and what it checks

Five commands, and nothing else: `sbx ls -q`, `sbx create`, `sbx run`, `sbx rm --force`, and — for the
transcript rescue — `sbx exec` and `sbx cp`. Two things about how they are called are easy to undo by
accident.

**The agent is named on create *and* on attach** — the one the project kit names, set by
`sandbox_use_agent` ([ADR 0008](docs/adr/0008-the-project-kit-names-the-agent.md)). `sbx create … claude <workspaces>` is the documented
mixin form (`sbx create claude --kit ./my-mixin/`), and `sbx run claude --name <sandbox>` is the
documented re-attach form that *verifies* the sandbox's stored agent — the CLI answers a mismatch with
`sandbox "<name>" already exists and runs the "shell" agent, not "claude"`. Attaching with
`sbx run --name <sandbox>` alone works too, but then a sandbox that merely happens to carry the derived
name — made by hand, by another tool, or for another agent — is silently attached to. The workspaces
are still not repeated on attach; only the agent is. `tests/spike/sandbox-attach.bats` checks both the
positive and the negative case against the real CLI.

**A listing that fails is never read as absence.** `sandbox_exists` and `sandbox_list_names` check
`sbx ls -q`'s exit status instead of discarding it, because "sbx could not answer" and "that sandbox is
not there" are different answers: with no daemon running, treating the first as the second makes
`--done` skip the rescue and the removal and still report the task torn down, and makes `--list` show
every task with a missing sandbox. Both capture the output *before* splitting it so the status
survives, and `sandbox_list_names` returns that status rather than dying on it — its caller reads it
through a command substitution, where a `die` would only kill the subshell. `sandbox_die_unreachable`
is the one wording both paths use.

**A sandbox is asked whose it is before it is used.** Sandbox names contain the project's directory
name, not its path, so `~/a/app` and `~/b/app` derive the same ones. Without a check, `--here` in one
opens the agent on the other's files and `--done` in one deletes the other's sandbox.
`sandbox_is_foreign` runs `test -e <main repo>/.git` inside the sandbox: every sandbox task-agent creates
mounts that path, and only that checkout's sandboxes do. Four things about it:

- **The names stay as they are.** Hashing the path into them would lose every existing sandbox.
- **Only a clear "foreign" counts.** The answer is a word on stdout, not an exit status. A sandbox that
  cannot answer is reported and treated as ours, because a broken sandbox must stay removable.
- **A start is refused before a branch or worktree is created**, and `TASK_AGENT_KIT_RECREATE=yes` does
  not get past it. `--done <branch>` skips the sandbox and still removes its own worktree.
- **`--list` does not check.** It would have to start every sandbox, so it can show another checkout's.

`tests/spike/sandbox-attach.bats` checks it against a real sandbox. The fake `sbx` logs it to `owner.log`
rather than `calls.log`.

## Dependencies

Runtime: `bash`, `git`, `curl`, `sbx`. Nothing else — no `jq`, no Node, no `docker` CLI, no `gh`.
`shasum` (macOS, via perl) or `sha256sum` is used for the short hash; one of the two is always present.

**Minimum `sbx`: v0.51.0** (measured against v0.51.0, issue #43). That release resolves the `claude`
agent to the published v3 kit `docker.io/sbx/claude` and refuses to compose it with v1/v2 kits, so the
kits `--init` writes are v3 and do not work on anything older. (The composed kits were validated on
v0.57.0.) Earlier floors are subsumed: v0.38.0 fixed a
destination-escape in `sbx cp`'s copy-out (CVE-2026-17106), v0.42.0 made transcript rule 3 below
true, and v0.51.0 additionally blocks symlinks in mounted directories from escaping onto host paths —
all three in the direction `lib/transcripts.sh` copies. There is deliberately no version check in the
code — a probe would mean parsing `sbx version --json` (a JSON parser, and `jq` is not a dependency)
or its text output. The one thing task-agent does check is the kit, see "A v2 project kit" below.

Development only: `bats-core` for the tests and, optionally, `shellcheck`.

## Testing

Tests are part of the implementation, not a follow-up. Every capability has automated tests.

```bash
tests/run-tests.sh                     # unit + integration (the default)
tests/run-tests.sh unit
tests/run-tests.sh integration
tests/run-tests.sh spike               # real Docker Sandboxes; auto-skips without sbx
tests/run-tests.sh all

TASK_AGENT_NETWORK_TESTS=1 tests/run-tests.sh unit   # also hits the real kit URL

shellcheck -x -s bash bin/task-agent lib/*.sh
```

Conventions:

- Git is **never** mocked. Integration tests build real temporary repositories, and remote behaviour
  uses local bare repositories as `origin` — no GitHub, no network.
- `sbx` **is** faked, via `make_fake_sbx` in `tests/helpers/common.bash`, which puts a recording stub
  earlier on `PATH`. It logs one line per argument so argument boundaries can be asserted.
- Assertions on constructed commands compare argv element by element (`assert_argv`), never a joined
  string.
- Tests that depend on the developer's environment must neutralise it — e.g. pass
  `-c core.excludesFile=/dev/null` when asserting on `git status`.
- **stdin is neutralised for the whole suite**, in `tests/helpers/common.bash` (issue #14). bats hands
  a test the terminal it was started from, so without this a suite run from a terminal blocks in
  `confirm` the moment a test reaches the changed-kit prompt, while the same test passes in CI. No
  test may therefore rely on inheriting a terminal: exercise a prompt by feeding it explicitly (see
  `tests/unit/logging.bats`), and drive the recreate path with `TASK_AGENT_KIT_RECREATE=yes`.
  Reproducing the hang needs a pty that stays open — `script` closes its master side, so `read` gets
  EOF and the test passes.
- **Keys for the wizard come through a pipe.** `lib/wizard.sh` never checks for a terminal itself
  (`wizard_possible` does, and its caller decides), so `tests/unit/wizard.bats` feeds it bytes. The end of
  input cancels, so such a test cannot hang.
- **Fixture paths are canonicalised by `make_tmpdir`.** On macOS `mktemp -d` returns `/var/folders/…`,
  which is a symlink to `/private/var/folders/…`, while git reports the physical path. Never build a
  fixture path that bypasses `make_tmpdir`. To reproduce the macOS condition on Linux:

  ```bash
  mkdir -p /tmp/symroot/real && ln -sfn /tmp/symroot/real /tmp/symroot/link
  TMPDIR=/tmp/symroot/link tests/run-tests.sh
  ```

## Scope discipline

Phase 1 is intentionally small. `--done` and `--update` were added on top of it by explicit decision
(issues #3 and #4) — see [`--done`](#how---done-tears-down-a-task) below — `--version` by another
one (issue #6), `--done --force` by issue #23, `--list` by issue #25, `--here` by issue #34 and `--fork`
by issue #36. The `--init` wizard, selections and the choice of agent were one more. Still
not implemented, and not to be added without a further explicit decision:
`--submit`, `--sync`, `--status`, `--shell`, `--plan`, `--rebuild`, `--rescue`; pull requests
and GitHub integration; branch deletion;
test or build execution; task specs and the `task-spec` skill; skill installation; Dev Containers; raw
`docker run`; project configuration files (sbx's own environment files included — `sbxenv.yaml` in a
project since sbx v0.42.0, with `~/.sbxenv.yaml` as the user-level base beneath it); custom template
images; **any
`sbx` option passthrough** (`--publish`, `--env`, `--env-file`, `--memory`, `--cpus`, `--template`,
`--static-mcp`); and any generic `runtime_*` abstraction (Docker Sandboxes is the only runtime, and a
one-implementation interface is unverifiable).

`sbx env` grew considerably in v0.42.0 — a plan it asks you to approve, its own `args:`, workspaces,
kits, ports, resources — and it still has no notion of a branch, so it cannot map one to a worktree and
a sandbox. That is the whole of what task-agent does, and the reason it exists next to `sbx env` rather
than in place of it. Also note `sandbox.resources` (v0.42.0) puts CPU and memory limits inside the kit,
where a project can set them without task-agent forwarding anything.

## How `--done` tears down a task

`session_done` (`lib/session.sh`) removes the sandbox and the worktree for a branch — never the
branch itself — and treats the two removals as independent: it checks and removes each on its own,
so a worktree that was deleted by hand can never block cleanup of an orphaned sandbox, or vice versa.

Worktree removal (`worktree_remove`, `lib/worktree.sh`) passes `--force` to `git worktree remove`
only when `task-agent --done <branch> --force` asked for it (issue #23). Without the flag git refuses
when the worktree has modified or untracked files, which is the only real hazard: because the branch
is never deleted, unpushed *commits* are never at risk — the branch ref keeps them reachable whether
or not a worktree for it still exists.

Three things about `--force` are deliberate:

- **It is spelled `force`, not `1`.** `bin/task-agent` turns the flag into the literal string, and
  `session_done` hands that string to `worktree_remove` unchanged, so the value being tested says
  what it means at every hop rather than being a bare boolean two calls from its meaning.
- **It reaches the worktree and nothing else.** The sandbox is removed with `sbx rm --force`
  regardless, the transcript rescue still runs first, and the branch is still kept — so `--force`
  can only ever cost the worktree's uncommitted and untracked *files*.
- **It is rejected everywhere else.** `--force` with `--init`, `--update`, `--version` or a plain
  branch invocation is an error, not a silently ignored argument, because there is nothing it could
  mean there.

## How `--list` shows what exists

`--list` (`lib/listing.sh`, issue #25) is a **view**, not a registry. It answers "what tasks are there
right now" by asking the same two systems every other command asks — `git worktree list --porcelain`
and `sbx ls -q` — and relating them with `naming_sandbox_name`. Nothing task-agent wrote earlier is
read, so architectural rule 1 is untouched, and the applied-kit cache is deliberately not consulted
even though it happens to hold sandbox names.

Five things about it are load-bearing.

1. **The two sides are looked up independently, so one missing never hides the other.** A worktree
   whose sandbox is gone and a sandbox whose worktree is gone are both rows, each with a `-` for the
   part that is not there. That is the same independence `session_done` has, for the same reason: a
   half-torn-down task is exactly the state a user needs to see.
2. **The relation only runs one way.** A sandbox name ends in a hash of the raw branch name and
   cannot be inverted, so an orphan sandbox is reported as itself, with `-` for the branch. Do not
   add a reverse lookup — it would have to guess, and `<slug>-<hash>` exists precisely so that
   guessing is impossible.
3. **The table is stdout.** It is data, like `--version`, and the second thing task-agent writes
   there. The "no tasks yet" hint stays on stderr, so a piped listing is only ever rows.
4. **Only `--list --all` reaches beyond the project.** Its `OTHER SANDBOXES` section is a plain list
   of names, with no claim about which of them task-agent created — the `agent-<project>-` prefix
   cannot tell a sandbox of another project from a hand-made one of the same shape.
5. **No bash 4.** `lib/listing.sh` wants a set and a map and uses neither: membership is a loop over
   a global array, because namerefs (`local -n`) and associative arrays (`declare -A`) are bash 4
   features, macOS still ships bash 3.2, and nothing else in agent-cli uses one. Do not introduce
   the first.

`scripts/build-bundle.sh` names each lib file explicitly, so a new module must be added there too;
`tests/integration/bundle.bats` compares that list against `lib/` and fails when they diverge.

## How `--here` and the workbench work

The **workbench** (issue #34, [ADR 0005](docs/adr/0005-workbench-sandbox-on-the-main-checkout.md)) is
one sandbox per project, `agent-<project>-workbench`, whose only workspace is the main checkout. It
exists so the agent can work on the files the developer's IDE has open, on whatever branch is checked
out there, without leaving the sandbox. It is **not a task**: it owns no branch and no worktree.

Five things about it are load-bearing.

1. **`--here` means "the checkout I am standing in".** `session_here` compares `git_checkout_root`
   with `git_main_repo_root`. Equal: the workbench. A linked worktree: that worktree's task, via
   `session_start` — never a second sandbox on the same directory. Detached: an error. Both roots
   are physical, which is what makes the comparison valid (architectural rule 10).
2. **One workspace, no seeding.** The main checkout's `.git` is inside it, so the git-metadata
   workspace a task needs does not apply, and `projectconfig_seed` does not run — `.claude/` is
   already there. `session_sync_kit` therefore takes the workspaces to recreate with as arguments
   rather than deriving a task's two.
3. **The name has no hash and cannot collide.** `naming_workbench_name` ends in `workbench`, which is
   not hex; every task name ends in a hex hash. Do not add a branch or a hash to it: the workbench is
   branch-independent by decision, and the branch under it changes whenever the developer switches.
4. **`--done --here` never touches the checkout, and is refused inside a task's worktree.** There is
   no worktree to remove and no branch to keep. In a task's worktree, reading it as
   `--done <branch>` would delete the directory the caller's shell and IDE are standing in.
5. **`--list` adds it before the orphan pass.** Its name carries the `agent-<project>-` prefix, so
   without that it would be listed as a sandbox with no worktree. Its branch column says
   `(workbench)`, never the checked-out branch, which can change at any moment.

Kit changes, the transcript rescue and `TASK_AGENT_KIT_RECREATE` behave exactly as for a task; only
the rebuild hint differs (`task-agent --done --here`). `--here` combines with `--done` and nothing
else.

`tests/spike/sandbox-workbench.bats` is the only check of the sbx side: git working over the main
checkout as the sole workspace, a host branch switch reaching the sandbox without a recreate, and
edits and commits crossing in both directions. It skips without a real sbx.

## How `--fork` works

`task-agent <branch> --fork` (issue #36, [ADR 0006](docs/adr/0006-main-checkout-is-never-a-task-worktree.md))
is `session_start "<branch>-fork" "<branch>"` behind a few checks in `session_fork`. A **fork** is an
ordinary task: `naming_fork_branch` derives its name, and everything else — worktree path, sandbox
name, teardown — follows from that name with no second scheme.

Four things about it are load-bearing.

1. **It exists because the main checkout is never a task's worktree.** `session_start` refuses a
   branch that `worktree_find_for_branch` reports at the main checkout (`worktree_is_main_checkout`),
   and names `--here` and `--fork` as the ways out. `worktree_find_for_branch` itself stays a plain
   lookup; the refusal lives in `lib/session.sh`.
2. **The forked branch must exist; it is never created.** Locally or as `origin/<branch>`, checked in
   `session_fork` before anything else. Falling through to `git_resolve_base` would create nothing
   either, but its error talks about `--base`, which `--fork` rejects.
3. **Nothing is synced, carried or recorded.** An existing fork is reused untouched (rule 4) with an
   info line saying so. Uncommitted changes in the main checkout are reported when the forked branch
   is the one checked out there, and never stashed, copied or committed. No record links the fork to
   its branch (rule 1).
4. **`--done` on the main checkout's branch removes at most a legacy sandbox.** A task-agent from
   before #36 could have created a task sandbox for that branch. `session_done` still rescues and
   removes it, never touches the checkout, and refuses `--force` there before removing anything.
   `--done <branch> --fork` is `--done <branch>-fork`, resolved in `bin/task-agent`.

`--fork` combines with a branch name, `--done` and (with `--done`) `--force`, and with nothing else.

## How the agent's transcripts get out of a sandbox

Every sandbox has its own `~/.claude`, so an agent's session transcripts
(`projects/<slug>/<session-id>.jsonl`) exist only there. Claude Code's `/insights` builds its report
by scanning the **host's** `$CLAUDE_CONFIG_DIR/projects`, so without help every session run through
`task-agent` is invisible to it — the sandbox is exactly where the transcripts are, and exactly what
`--done` deletes.

`lib/transcripts.sh` has one entry point, `transcripts_rescue <sandbox>`, called immediately **before**
`sandbox_remove` at every place that destroys a sandbox: `session_done`, `session_workbench_done` and
`session_sync_kit`.

- `sbx exec` runs `find -mindepth 2 -maxdepth 2 -name '*.jsonl'` over
  `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects`. Depth 2 matches `projects/<slug>/<session>.jsonl` and
  skips the subdirectories (`memory/`, `tool-results/`, subagent transcripts), which `/insights` does
  not read either. The config directory is resolved **inside** the sandbox, because a kit can set
  `CLAUDE_CONFIG_DIR` there.
- One `sbx cp` per file, into a staging directory next to the destination and then `mv` into place.
  Atomic for the same reason `kit_cache_write` is: a truncated `.jsonl` in the user's
  `~/.claude/projects` is worse than a missing one, because `/insights` reads whatever is there.
- The host slug is taken from the in-sandbox path verbatim, never re-derived. It matches anyway —
  `sbx` mounts every workspace at the same absolute path it has on the host — and re-deriving it would
  mean reimplementing Claude Code's path slugging.

Four rules hold this together:

1. **A rescue never blocks teardown.** It reports and returns non-zero; both call sites discard that.
   A broken rescue must never be able to leave an undeletable sandbox behind.
2. **All projects in the sandbox are rescued, not just the task's own slug.** The agent can work
   outside its worktree, and those transcripts vanish just the same.
3. **Every file is copied every time; there is no skip-if-unchanged check.** `sbx rm` destroys the
   container filesystem, so a recreated sandbox starts with an empty `projects/` and the same
   transcript is never rescued twice. This is a guarantee only from sbx v0.42.0 on, which fixed name
   reuse inheriting "files, Docker images, or agent session history" from a deleted sandbox; on older
   versions the same transcript could be rescued again, which costs a re-copy and nothing else. A
   size-or-mtime comparison would also rest on `sbx cp` preserving mtime, which `sbx cp --help` does
   not promise. Storage a kit declares with `volume@1` does outlive `sbx rm` and is reattached under the
   same name (docker/sandbox-kit-spec#209, issue #45; measured 2026-12-31). That would break this rule —
   and `--done`'s clean teardown — the day a volume covers `~/.claude`. None does: neither the claude
   agent nor the kit template declares one, and `tests/spike/sandbox-volume.bats` fails when the agent
   starts to. A volume in a user's own kit is kept on purpose; `--done` does not delete it, and the
   README names the command that does. Do not add a volume to the template without revisiting this.
4. **An invalid `TASK_AGENT_RESCUE_TRANSCRIPTS` fails, and fails early.** It is validated at the top of
   `session_start` and `session_done`, before anything is created or removed, so a typo costs a re-run
   rather than a half-torn-down task. Values are `yes` (the default) and `no`, matching
   `TASK_AGENT_KIT_RECREATE`'s vocabulary and its refusal to read a typo as "off".

Why this happens at teardown and not periodically, and why there is no lifecycle event to hook, is in
[ADR 0003](docs/adr/0003-rescue-transcripts-at-teardown-only.md). That ADR also records the known
limit: a `sbx prune`, `sbx reset` or `sbx rm` run by hand destroys transcripts without `task-agent`
ever being involved.

## How `--update` and the release bundle fit together

`bin/task-agent` + `lib/*.sh` is the only source layout and stays that way — it is what makes every
module unit-testable. `scripts/build-bundle.sh` is a release-time build step, not a second
implementation: it concatenates the lib files and `bin/task-agent` (minus its `source
"$AGENT_LIB_DIR/..."` lines) into one self-contained file with no text surgery beyond dropping those
lines. `.github/workflows/publish.yml` runs it for every release and publishes the result as
that release's `task-agent` asset — plus an identical copy named `agent-task`, because installs from
before the rename look for that asset name and would otherwise get a 404 from `--update` instead of
the release that renames the tool. Keep publishing both.

`cmd_update` (`bin/task-agent`) tells the two supported install shapes apart by asking which
file its own code was loaded from (`selfupdate_is_bundle`): if that is `lib/selfupdate.sh`, this is a
git checkout (or a symlink into one) and `--update` has nothing of its own to replace, so it refuses
with a `git pull` hint; if it is the running `task-agent` itself, this is a single-file bundle install
and `--update` downloads the latest release over it in place (`lib/selfupdate.sh`, mirroring
`scaffold_init`'s atomic-download pattern). Do not go back to checking whether `$AGENT_LIB_DIR`
exists: for a bundle in `~/.local/bin` that is `~/.local/lib`, which other tools create, and
`--update` then refused for good (issue #60). The bundle is also the fix for
the original bug report (issue #5): a bundle has no `source` lines to fail on in the first place, so
it can never hit the "`lib/*.sh`: No such file or directory" crash that a single file dropped next to
a `--init`-only script could.

## How a changed Sandbox Kit reaches an existing sandbox

`.sbx/kit` is read by `sbx create`. Before issue #7, editing it afterwards had no effect until the
sandbox was recreated by hand. Now `session_start` compares the kit against the one the sandbox was
built from and offers to rebuild it when they differ.

**Applying a kit means recreating the sandbox, and `sbx kit add` is not usable for this.** That was
established by running `tests/spike/sandbox-kit.bats` against a real sbx, and it is the reason the
implementation looks the way it does:

- `sbx kit add <name> <kit-dir>` recreates the sandbox "with the new kit **appended to its original
  kit list**" (its own `--help`). Handing it the project's own, already-applied kit therefore fails
  with `compose: duplicate kit name "<name>"`. The kit's name identifies the project's kit and does not
  change when its contents do, so this is the normal case, not an edge case — `sbx kit add` cannot
  express "this kit changed".
- There is nothing else to reach for: `sbx kit` offers `add`, `inspect`, `pack`, `pull`, `push` and
  `validate`. No replace, no remove.
- Applying a kit recreates the sandbox regardless. So `sandbox_remove` + `sandbox_create` is not a
  workaround; it is the same operation via commands the spike verifies.

One real trade-off comes with that. `sbx kit add`'s swap preserves kit-owned volumes — explicitly
including agent session state — whereas `sbx rm` does not, so recreating loses the agent's session
inside that sandbox. Getting the preserving behaviour would mean rewriting the kit's `name` per
version so it appends as a *new* kit, which leaves a kit list that grows forever with the old kit's
settings still composed in — i.e. "add a mixin", not "apply the current kit". That is why the loss is
accepted and the user is asked instead.

That argument used to carry a second half — that rewriting the name means YAML surgery without a
parser — and sbx v0.42.0 removed it: a kit can declare `args:` and take
`--kit-arg name=value`, so a per-version name needs no editing at all. The remaining objection is
unchanged and is the one that decides it, so this is recorded only so the decision is not reopened on
the obsolete half.

Do not reintroduce a `sbx kit add` call path without re-running that spike first. Re-measured on sbx
v0.42.1: still `add`, `inspect`, `pack`, `provenance`, `pull`, `push`, `sign`, `validate`, `verify` —
no replace, no remove, and `sbx kit add --help` still says "appended to its original kit list". Note it
also refuses sandboxes created before its recreate feature shipped, so it could never have been
depended on unconditionally.

**sbx v0.48.0 changed this, and the decision stands anyway (issue #37).** Re-adding the same-named
kit now succeeds and *replaces* it: one kit-list entry, changed content and network rules applied,
container files kept. But the new kit's install steps then run on top of the kept container on
*every* add — an unchanged step runs again, a removed step's effects stay — so the sandbox depends on
its kit history rather than on the current kit, and every install step in every kit would have to be
idempotent. task-agent cannot guarantee that for users' kits, so it keeps remove-then-create.
Since v0.51.0 adding a *changed* kit can also ask for confirmation on a terminal, with no flag to skip
it, and on v0.57.0 the command is **deprecated**: "In the future, you will only be able to add kits when
creating sandboxes". That settles #37. The six spikes that added a changed kit were removed; the two left
in `tests/spike/sandbox-kit.bats` hold the reason above and can go with the command.

**A v2 project kit (issue #43).** On sbx v0.51.0 a recreate from a v2 kit would succeed at
`sbx rm` and then fail at `sbx create`, leaving nothing. `scaffold_kit_is_legacy` recognises an
uncommented top-level `schemaVersion: "1"`/`"2"` and nothing else, so it can never refuse a kit sbx
would accept. `session_sync_kit` checks it **before asking and before removing**, reports the change
as not applicable and records nothing, so the existing sandbox stays usable and a migrated kit is
offered next time. The create paths (`session_start`, `session_workbench_start`) call
`scaffold_require_current_kit` right before `sandbox_create` and fail with the migration hint;
attaching to an existing sandbox is never refused. The check reads the kit file only — it is not a
version probe, and it does not loosen "no version check".

Three pieces, deliberately separate:

- `scaffold_kit_hash` (`lib/scaffold.sh`) digests the **whole** `.sbx/kit` directory — every file's
  path, executable bit and content, in `LC_ALL=C` order. Paths are in the digest so a pure rename
  counts as a change; the digest is independent of where the checkout lives, so moving a repository
  does not look like a kit change.
- `lib/kit.sh` remembers the digest a sandbox was built from, per sandbox. See architectural rule 1
  for the invariant that keeps this a cache rather than session state.
- `session_sync_kit` and `session_kit_should_recreate` (`lib/session.sh`) decide and act.

Because recreating destroys anything living only inside the container, it is never silent. The default
is to ask (`confirm` in `lib/logging.sh`), and `TASK_AGENT_KIT_RECREATE` overrides that with `yes` or
`no`. Three rules hold that together:

1. **No terminal means no.** In `ask` mode with a non-TTY stdin (a script, CI), `task-agent` reports
   the change and leaves the sandbox alone. Consent cannot be inferred from silence, and a piped
   "yes" is not a terminal either — `TASK_AGENT_KIT_RECREATE=yes` is the supported way to say yes
   non-interactively.
2. **A skip is never recorded.** Declining, `no`, and the non-TTY path all leave the digest untouched,
   so the next run offers again rather than treating the old kit as current.
3. **An invalid `TASK_AGENT_KIT_RECREATE` fails.** Treating a typo as `no` would silently switch kit
   updates off.

A sandbox with **no** cache entry — created by an older task-agent, or whose entry was lost — is
*adopted*: the current digest is recorded and nothing is rebuilt. Rebuilding would destroy a sandbox
nobody asked us to touch (every existing sandbox, on the first run after upgrading), and the cost of
adopting is missing at most one kit change — exactly the pre-issue-#7 behaviour. Do not "improve" this
into a rebuild. `--done` drops the entry, otherwise it would later claim that a freshly created
sandbox of the same name already has that kit.

`tests/spike/sandbox-kit.bats` is the only place the real CLI contract is exercised, and it skips
itself when sbx is unavailable. A green `tests/run-tests.sh` therefore says nothing about whether
Docker Sandboxes still behaves as described above.

## How `--init` composes a kit

`--init` turns a **selection** (agent, JDK, parts) into one `spec.yaml`, composed from
`presets/template/spec.yaml` and `presets/java-versions.conf`. Both are downloaded from this repository's
default branch, so a new JDK needs a pull request and no release. Why it is built this way is in
[ADR 0007](docs/adr/0007-the-kit-is-composed-at-init.md).

The selection comes from the wizard, from an argument, or from a preset name, which `lib/scaffold.sh`
resolves to a selection (`scaffold_preset_selection`). `TASK_AGENT_KIT_URL` wins over all of them and is
copied, not composed; it warns when it overrides an explicit argument.

Seven things about this are load-bearing.

1. **`presets/` is published, not sample material.** Editing the template or the catalogue changes what
   `--init` writes, on the next push, for every installed version. When an older renderer would get the
   new template wrong, raise `# @format` in the template and `AGENT_TEMPLATE_FORMAT` together: installed
   versions then ask for `--update` instead of writing a broken kit.
2. **The three old preset files are frozen.** task-agent up to v0.10.1 downloads them as they are. A test
   holds their checksums.
3. **The wizard can do nothing an argument cannot.** It fills in `AGENT_SEL_*` and touches no file, and
   `--init` prints the equivalent command afterwards. Keep new questions that way.
4. **An existing kit stops `--init` before the first question, and nothing is created on a cancel or a
   failure.** Everything happens in a temporary directory; the project is touched last.
5. **No terminal means `generic`, with a hint.** Not an error, and never a question.
6. **HotswapAgent comes with every `jbr`, and only through `HOTSWAP_OPTS`.** Never through
   `JAVA_TOOL_OPTIONS`: sbx keeps its proxy settings there. `-DautoHotswap=true` is required; without it
   nothing is swapped, because no debugger is attached.
7. **A failed JDK download fails the sandbox build.** No `|| true` there: a sandbox with another JDK than
   the one asked for would be worse than none.

**Exactly one `--kit` goes to `sbx`.** Composition by the runtime (`mixins:`, `extends:`, several
`--kit`) stays rejected, see [ADR 0001](docs/adr/0001-presets-as-url-lookup-not-kit-composition.md).

**The `__PROJECT__` value** comes from `naming_project_id`, whose output is `[a-z0-9-]` only. It is
cosmetic: v3 has no `name:` field, so it sits in `displayName`. For a `TASK_AGENT_KIT_URL` spec the
substitution is opt-in and byte-preserving: without the placeholder the file is moved into place untouched.

**To add a part:** `AGENT_PARTS` and `compose_part_label` in `lib/compose.sh` (and
`compose_part_supported` if an agent lacks it), an `# @if` block in the template, the README table and the
help text. **To add an agent:** `lib/agents.sh`, its update and plugin steps in the template, and a test in
`tests/spike/sandbox-agents.bats`. Keep `# @if` words in the template to agents, JDK families and parts;
`tests/unit/compose.bats` checks every combination it can afford to.

## How the project's own .claude reaches the sandbox

`git worktree add` checks out **tracked** files, and a project's `.claude/` is usually untracked —
at least `settings.local.json`, which is personal by convention. So a task's worktree had no
`.claude/` at all, and since the sandbox mounts that worktree at its host path, the agent inside
started without the project's permissions, commands or overrides (issue #24,
[ADR 0004](docs/adr/0004-project-claude-config-is-copied-into-the-worktree.md)).

`lib/projectconfig.sh` fills that gap by copying, because copying is the only option that puts the
files where Claude Code actually looks: it reads project settings from `<cwd>/.claude`, so mounting
the main repository's `.claude` somewhere else would be read by nothing.

Two entry points, deliberately symmetric — `projectconfig_seed` from `session_start`, right after
`worktree_ensure`, and `projectconfig_prune` from `session_done`, right before `worktree_remove`.

Five rules hold it together:

1. **Nothing is ever overwritten, and nothing is ever deleted by the seed.** It fills gaps. That is
   what makes it safe on *every* start rather than only the one that created the worktree: a
   restarted task picks up configuration added since, and a file the agent changed is left alone.
2. **The prune re-derives what to remove and never guesses.** A file goes only when the main
   repository has one at the same relative path, the two are byte-identical, and git does not track
   it in the worktree. Nothing is written down about what was copied — architectural rule 1 holds,
   and a changed copy is recognised as the agent's by being different.
3. **The prune is what keeps `--force` exceptional.** Untracked files make `git worktree remove`
   refuse, so without it every `--done` of such a project would need `--force` — and a user in the
   habit of passing `--force` eventually loses real work with it. `tests/integration/projectconfig.bats`
   has the test for this, verified to fail when the prune is removed.
4. **Neither step may fail a task.** Both are called with `|| true`, like the transcript rescue.
5. **It is `.claude` and nothing else.** Not a general file-copying feature, not configurable to
   another path. `TASK_AGENT_PROJECT_CONFIG` is `yes` (the default) or `no`, validated early in both
   `session_start` and `session_done`, and a typo fails rather than reading as "off" — the same
   vocabulary and the same strictness as `TASK_AGENT_KIT_RECREATE`.

This does **not** loosen ADR 0003 below: that is about the agent's configuration *inside* a sandbox
(`~/.claude`, skills, MCP, the status line), which is still kit content task-agent never writes.
This is the project's own configuration, which lives in the repository and is missing only because
of how a worktree is built. task-agent still knows nothing about Claude's configuration format — it
copies opaque files.

Note the machine-dependence: where `.claude` is in the developer's **global** gitignore it was never
dirt to begin with and the prune is invisible; where it is not, the prune is the difference between
`--done` working and refusing. Tests must neutralise `core.excludesFile`, or they only pass on the
first kind of machine.

## How agent configuration reaches the sandbox

This section is about the agent's configuration *inside* a sandbox. For the *project's* `.claude/`,
which is a different thing with a different answer, see the section above.

Skills and Claude Code configuration are **kit content, not a task-agent feature** (issue #20,
`docs/adr/0003-agent-configuration-lives-in-the-preset-kit.md`). `--init` still writes
`.sbx/kit/spec.yaml` and nothing else, and the predecessor's `.claude/settings.json` / `.mcp.json` /
`CLAUDE.md` generation (F55–F57 in `docs/current-script-analysis.md`) stays unimplemented. Do not add
a flag, a template or a `.claude/` writer for this.

The kit template is where the configuration lives, as parts: `vaadin` and `skills` install a plugin with
the chosen agent's own command, and `statusline` (Claude Code only) is a `lifecycle@1` `files:` entry
that writes `~/.claude/statusline.sh` plus an install hook that configures it. Text for the agent goes
into an `agent-context@1` capability, which sbx puts where that agent looks; no kit writes a `CLAUDE.md`.

Four facts about the sandbox that the hook depends on, all established by inspecting a running one
(re-measured on sbx v0.51.0 with `docker.io/sbx/claude`, Claude Code 2.1.319):

- `~/.claude/settings.json` is container-local **and seeded by Docker Sandboxes**, so the hook merges
  into it with `jq`. Writing the file would discard what sbx seeded.
- `~/.claude/skills` is a **read-write mount of the host's** skills directory. A kit must never write
  there — it would install onto the developer's machine. Plugins are container-local; skills go
  through `claude plugin install`.
- `jq` is in the images of all four agents.
- The status line payload carries `.context_window.used_percentage` (Claude Code 2.1.251).

`tests/unit/compose.bats` asserts the shape of the composed kit — status line present, settings merged
rather than overwritten, nothing written to `~/.claude/skills`, both plugins installed. Whether
any of it *works* is only knowable from `tests/spike/sandbox-preset-claude.bats`, which needs a real
sbx and skips without one.

## How the agent itself is kept up to date

Every agent is baked into its workload image (`docker.io/sbx/claude` and so on), and nothing inside a
sandbox ever refreshes it — a sandbox built from a three-week-old image runs a three-week-old agent
(issue #19). Every composed kit therefore updates its agent in the first install hook, for Claude Code
with `claude update || true`.

Four things about that decision:

- **It is kit content, not a task-agent feature.** The same boundary as agent configuration
  (ADR 0003): `task-agent` does not manage the agent, it runs it. There is deliberately no flag, no
  per-start `sbx exec claude update`, and no version check in `session_start` — a refresh on every
  start would add latency to every task and put task-agent back in charge of the agent.
- **`|| true` is load-bearing here, unlike the SDKMAN case below.** A best-effort update that cannot
  reach the network must not fail sandbox creation, because the image's version still works. Without
  the guard every offline `task-agent <branch>` would fail at creation. This is the opposite of a
  `|| true` that hides a command which can never work.
- **It is not a part.** An out-of-date agent is a problem for every selection.
- **It only runs at creation, so a long-lived sandbox still ages.** The accepted answer is `--done`
  and start the task again. Verified against a real sandbox: the step took ~7s and moved a fresh
  sandbox from the image's 2.1.246 to 2.1.267, with no addition to the kit's network allowlist —
  the claude agent kit's own allowlist already reaches the release host. Re-verified on sbx v0.51.0
  as a v3 install hook: 2.1.318 to 2.1.319, still with no install-phase allowlist entry for it.

`tests/unit/compose.bats` asserts that the step is there for every agent and keeps the guard;
`tests/spike/sandbox-preset-claude.bats` is the only check that it actually updates anything, and it
skips without a real sbx.

## No custom template image

agent-cli passes no `-t`, and there is no Dockerfile here. That is a measured decision, not an
omission. Since sbx v0.51.0 the workload is `docker.io/sbx/claude` (Docker Hardened Images, Debian 13),
measured on v0.51.0: Python 3.14, a Docker daemon, passwordless `sudo` for the `agent` user, `jq`,
`git`, `curl` and `apt-get` with `deb.debian.org` and `dhi.io` as sources. **No JDK and no Node** —
the previous image (`docker/sandbox-templates:claude-code`) had OpenJDK 25 and Node 22, so the kits
now install them. The codex, copilot and antigravity images are built on the same base:

- **The JDK** from the catalogue, as a tarball into `/usr/lib/jvm/<id>`: Temurin from Adoptium's API
  (always the newest patch release), JetBrains Runtime from JetBrains (a pinned build). `JAVA_HOME`
  points at the `/usr/lib/jvm/default-java` symlink the hook creates.
- **A truststore from the system's certificates**, written with `p11-kit`'s `trust extract`. A JDK's own
  `cacerts` does not know the sbx proxy's certificate, so Maven would fail; and Debian's
  `ca-certificates-java` finds no JRE when the JDK is not a Debian package.
- **Playwright**, with Debian's Node (v20) for its installer, as two hooks: `install-deps` as root,
  `install chromium` as the agent, so the browser lands in the agent's `~/.cache`. The Chromium download
  comes from `storage.googleapis.com`, which is therefore in the install-phase allowlist only. Vaadin 25's
  own frontend build wants a newer Node and installs it into `~/.vaadin` itself.

`mvn` is absent, but Vaadin projects carry the Maven wrapper and `repo.maven.apache.org` is in the
kit's allowlist. SDKMAN is absent, so a `sdk install java …` line in a kit is dead code. Reach for a
custom image only when the per-sandbox install cost becomes the problem, and note it would require a
`-t` passthrough, which "Scope discipline" forbids.

Two v3 rules every install hook depends on: the **install phase has its own network allowlist**
(`network-policy@1` `config.install.allow`), closed before the agent starts, and the global sbx policy
does not apply to it; and a hook's **environment is deny-by-default** — it sees `PATH`, `HOME` and a
few shell basics, anything else only when listed in its `env:`.

## How the version and `--update`'s version check work

`lib/version.sh`'s `TASK_AGENT_VERSION` is the only place the version is written down, and
`task-agent --version` prints it. It is a plain constant rather than something derived from git: the
release bundle has no repository to ask, and asking git would make an installed bundle's version
depend on whichever directory it was run from.

`.github/workflows/publish.yml` refuses to publish a tag that does not match `TASK_AGENT_VERSION`.
That check is load-bearing, not hygiene — it is the only thing that makes a version comparison
against the latest release mean anything. The constant belongs in the commit that is tagged, which is
why `prepare-release.yml` writes it and tags it in one step — see "How a release is cut" below.

`selfupdate_latest_version` (`lib/selfupdate.sh`) resolves the latest released version from where
`https://github.com/<repo>/releases/latest` **redirects** to (`…/releases/tag/vX.Y.Z`), read off
`curl --head`'s `%{url_effective}`. Deliberately not the GitHub API: that would mean a JSON parser
(`jq` is not a dependency and must not become one) and the unauthenticated rate limit. A repository
with no releases redirects to `…/releases`, so the `v` prefix is required before a segment is
believed to be a tag.

Two decisions in `selfupdate_run` worth keeping:

- The comparison is **"differs"**, not "is newer". There is no version ordering to get wrong, and a
  deliberate rollback (a release republished at a lower version) still installs.
- If the latest version **cannot be determined**, the download is attempted anyway, with a warning.
  Refusing would turn any hiccup in the probe into a broken `--update`, whereas an unnecessary
  download is merely wasteful — and an offline machine fails at the download with its own clear
  message regardless. Do not "fix" this into a hard failure.

## How a release is cut

Run **Prepare release** from the Actions tab and pick `patch`, `minor` or `major`. That is the whole
procedure; nothing is edited or tagged by hand.

Three workflow files, and the split between them is deliberate:

- `prepare-release.yml` (`workflow_dispatch`) — runs CI, computes the next version from
  `lib/version.sh`, rewrites the constant, commits, tags, and pushes branch and tag with
  `git push --atomic`. Then it calls `publish.yml`.
- `publish.yml` (`workflow_call`, input `tag`) — checks out **the tag**, verifies it against
  `TASK_AGENT_VERSION`, builds the bundle and creates the release with both assets.
- `release.yml` (`on: push` of `v*`) — a thin caller of `publish.yml` for a tag pushed by hand, which
  stays supported.

Four things about this are load-bearing.

**The version is computed, never typed.** `patch`/`minor`/`major` is applied to what `lib/version.sh`
declares, and an existing tag is refused. A release can therefore neither skip a number nor reuse one.

**The bump and the tag are one act, pushed atomically.** Separating them is what produced v0.3.1
through v0.3.3 (issue #16): three tags on commits declaring a different version, each refused by the
version guard, so no release was built at all while `--update` kept resolving v0.3.0. `--atomic` means
a tag can never arrive without the commit that declares its version.

**`prepare-release.yml` publishes inside its own run.** GitHub does not trigger `on: push` workflows
for pushes made with the default `GITHUB_TOKEN`, so its tag push does *not* start `release.yml`. That
is why publishing lives in a reusable workflow both callers share rather than in `release.yml` — a
second copy of the build is exactly how the two paths would drift. Do not "simplify" this by inlining
the build, and do not add a PAT to make the tag push trigger: a token with write access, kept fresh by
hand, is a worse dependency than one `uses:` line.

**The version guard in `publish.yml` stays, even though `prepare-release.yml` cannot violate it.**
Hand-tagging remains possible, and the guard is the only reason `--update`'s "already the latest
release" is trustworthy.

## Agent skills

### Issue tracker

Issues live in GitHub Issues (`SebastianKuehnau/agent-cli`), via the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Domain docs

Single-context: `CONTEXT.md` + `docs/adr/` at the repo root. `CONTEXT.md` is the glossary — in
particular it separates **template** (an image), **kit**, **project kit** and **preset**, which are
easy to confuse. See `docs/agents/domain.md`.
