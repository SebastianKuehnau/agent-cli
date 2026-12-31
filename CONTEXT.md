# Context

Domain vocabulary for agent-cli. Glossary only — no implementation details, no architectural rules
(those live in `CLAUDE.md`), no decisions (those live in `docs/adr/`).

## The core model

**Task** — one unit of agent work, identified by a **branch** name. A task owns exactly one branch,
one worktree and one sandbox. `task-agent <branch>` starts a task; `task-agent --done <branch>` tears
it down. Nothing about a task is written down: it is rediscovered from git and the sandbox runtime on
every invocation.

**Worktree** — the linked git worktree a task's agent edits. It lives outside the main repository,
under a sibling `<project>-worktrees/` directory, and its edits and commits are immediately visible on
the host.

**Sandbox** — the isolated Docker Sandboxes container a task's agent runs in. Named
`agent-<project>-<branch-slug>-<hash>`. Created from a **template** and one **kit**.

**Workbench** — a project's one sandbox that works directly in the main checkout, alongside the
developer and their IDE, on whatever branch is checked out there. Started with `task-agent --here`
from the main checkout; the same command run inside a task's worktree reaches that task instead, so
`--here` always means "the agent for the checkout I am standing in".
Unlike a task it owns no branch and no worktree: switching branches in the main checkout changes what
the workbench's agent sees. It persists between invocations, so a quick question does not pay for a
new sandbox. A workbench is not a task; tasks remain the way to run work in parallel.

**Fork** — a task whose branch was derived from another branch's tip: `task-agent <branch> --fork`
works on `<branch>-fork`. It is how to run a parallel task on top of a branch, including the one
checked out in the main checkout, which is never a task's worktree. A fork is a task like any other:
nothing links it back to the branch it came from, and it is not kept in sync with it.

**Agent** — the AI coding tool running inside the sandbox: Claude Code, OpenAI Codex, GitHub Copilot
CLI or Google Antigravity. The **project kit** names it, so all tasks of a project use the same one; a
kit that names none is for Claude Code. See [ADR 0008](docs/adr/0008-the-project-kit-names-the-agent.md).

**Transcript** — the record of one agent session, belonging to the agent rather than to agent-cli. It
is written inside the sandbox and is therefore destroyed with it, unlike anything in the worktree.
The analysis Claude Code offers over a developer's sessions reads transcripts on the developer's own
machine, which is why a transcript that never leaves its sandbox counts as lost even though the work
it describes was committed.

**Transcript Rescue** — copying a task's transcripts out of its sandbox to the host before the sandbox
is destroyed. It is the last step of a task's life rather than an ongoing sync, and it never blocks the
teardown it precedes. See [ADR 0003](docs/adr/0003-rescue-transcripts-at-teardown-only.md).

## Sandbox configuration

These four terms are easy to confuse. The distinction matters because each one can express things the
others cannot.

**Template** — a container **image** that a sandbox runs, in the sense `sbx template` and `sbx run -t`
use the word. It carries installed software: language runtimes, system packages, browsers. It cannot
express network policy, ports, secrets or MCP servers. agent-cli uses the agent's default template and
supplies no template of its own.

> Note the collision: in everyday speech "template" suggests a reusable starting configuration, which
> is what a **preset** or a **selection** is here. When this repo says *template* it means the image,
> with one exception that is always spelled out: the **kit template**.

**Kit** — a declarative YAML artifact (`spec.yaml`, schema version 3) that extends a sandbox with
network permissions, environment variables, setup and startup commands, files, ports, credentials and
agent instructions. Read by the sandbox runtime at creation time. A kit cannot choose the host side of
a port, and it cannot name the agent or a template in a way the runtime reads.

**Project Kit** — the kit belonging to one project, at `<project>/.sbx/kit/spec.yaml`. Version
controlled with the project, editable by hand, and the only kit agent-cli passes to a sandbox. It is
the single configurable layer of a task's environment.

**Selection** — what a new project kit should contain, written `[<agent>-]<jdk>[-<part>...]`, for
example `codex-jbr25-vaadin-playwright`. The **wizard** and the `--init` argument are two ways to give
one. A selection is a starting value, not a live dependency: `--init` writes the kit once, and from then
on the project owns it.

**Part** — one optional ingredient of a selection: `vaadin`, `playwright`, `skills`, `statusline`,
`docker` or `port8080`. Not every agent supports every part.

**Preset** — a short name for a selection: `generic`, `vaadin`, `vaadin-claude`. Note that `vaadin` is
both a preset (on its own) and a part (after a JDK).

**Wizard** — the questions `task-agent --init` asks at a terminal when it is given no argument. It
produces a selection and nothing else.

**Kit Template** — the published file a project kit is composed from. It holds every part for every
agent; composing keeps the lines the selection asks for.

**Java Catalogue** — the published list of JDKs a selection can name, and the build each one installs.

**Kit Digest** — a content hash over a project kit's entire directory, used to notice that the kit
changed since the sandbox was built from it. It answers "is this sandbox's kit still current?", a
question the sandbox runtime cannot answer itself.

## Boundaries worth naming

**Host state** — configuration that lives on the developer's machine and is not version controlled:
the global network policy, the sandbox runtime login, agent authentication, registered MCP servers,
stored secrets. A kit cannot carry any of it. Some of it is required once per machine before any
task can start.

**Project agent configuration** — the `.claude/` directory in the project itself: permission
allowlists, slash commands, project instructions. It belongs to the repository, but is typically
untracked, so a linked worktree never gets it from the checkout — task-agent copies it in, and takes
the copies back out at teardown ([ADR 0004](docs/adr/0004-project-claude-config-is-copied-into-the-worktree.md)).
Distinct from **agent configuration** below, which lives inside the sandbox and is the kit's job.

**Agent configuration** — the agent's own settings *inside* a sandbox: installed skill plugins, MCP
servers, the status line, `~/.claude/settings.json`. It is neither host state nor a task-agent
concern: it is **kit content**, delivered by the install hooks of the project kit
([ADR 0003](docs/adr/0003-agent-configuration-lives-in-the-preset-kit.md)). Note `~/.claude/skills`
inside a sandbox is a mount of the *host's* skills directory, and so is host state that a kit must
not write to.

**Passthrough** — forwarding a `sbx` option through `task-agent` to the sandbox runtime. agent-cli
deliberately has none; see [ADR 0002](docs/adr/0002-ports-and-env-stay-outside-task-agent.md).
