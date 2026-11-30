# agent-cli

Orchestrator CLI for isolated AI agent development. Each task gets its own git branch, its own linked
git worktree, and its own [Docker Sandbox](https://docs.docker.com/ai/sandboxes/) running Claude Code:

```
branch  →  worktree  →  sandbox  →  agent
```

Your edits and commits happen in a real worktree on your machine, so they are visible to your IDE and
to `git` immediately — the sandbox is the isolation boundary, not a copy of your code.

## Requirements

`bash`, `git`, `curl`, and the [Docker Sandboxes CLI](https://docs.docker.com/reference/cli/sbx/)
(`sbx`). Nothing else.

`sbx` **v0.51.0 or newer** is required. From v0.51.0 on, sbx runs the claude agent from a published
schema v3 kit and refuses to combine it with older kits, so the presets `--init` hands out are v3 kits
— and a project kit written by an earlier `--init` has to be migrated once (see
[Migrating a v2 kit](#migrating-a-v2-kit-sbx-v0510)). v0.51.0 also stops `sbx cp` from following
symbolic links out of a mounted directory, which is the direction `task-agent` copies an agent's
transcripts in.

## Install

Two ways to install, each updated differently:

**Git checkout** — `bin/` and `lib/` stay side by side; update with `git pull`.

```bash
git clone https://github.com/SebastianKuehnau/agent-cli.git
ln -s "$PWD/agent-cli/bin/task-agent" ~/.local/bin/task-agent
```

**Single file** — download the self-contained release bundle; update with `task-agent --update`.

```bash
curl -Lo ~/.local/bin/task-agent \
  https://github.com/SebastianKuehnau/agent-cli/releases/latest/download/task-agent
chmod +x ~/.local/bin/task-agent
```

### Coming from `agent-task`

The command was called `agent-task` up to v0.1.0 and is `task-agent` from v0.2.0 on. Nothing about
your existing tasks changes — branches, worktrees and sandboxes keep their names, so tasks started
with `agent-task` are picked up by `task-agent` unchanged.

Only how you invoke it changes:

```bash
# git checkout
ln -sfn "$PWD/agent-cli/bin/task-agent" ~/.local/bin/task-agent
rm ~/.local/bin/agent-task

# single file: --update keeps working and installs the renamed tool in place,
# because each release also publishes the bundle under the old asset name.
agent-task --update
mv ~/.local/bin/agent-task ~/.local/bin/task-agent
```

## Usage

```
Usage:
  task-agent --init [<preset>]
  task-agent <branch> [--base <branch>]
  task-agent <branch> --fork
  task-agent --done <branch> [--fork] [--force]
  task-agent --here
  task-agent --done --here
  task-agent --list [--all]
  task-agent --update
  task-agent --version

Commands:
  --init        Download the Docker Sandbox Kit into the current project,
                starting from <preset>. Default: generic.
                  generic         JAVA_HOME, Maven/GitHub network access.
                  vaadin          generic, plus the Vaadin skills and MCP,
                                  and Playwright browsers.
                  vaadin-claude   vaadin, plus general engineering skills and
                                  a context-usage status line.
                The kit is a starting value: it is yours to edit afterwards,
                and a later change to the preset does not affect it.
  <branch>      Create or reuse the branch, its worktree and its sandbox,
                then start the agent inside it.
  --done        Remove the sandbox and worktree for <branch>. The branch
                itself is kept.
  --here        Start the agent for the checkout you are standing in. In the
                main checkout that is the project's workbench: one sandbox
                working directly in the main checkout, beside your IDE, on
                whatever branch is checked out there. No branch or worktree
                is created. Inside a task's worktree it starts that task.
                With --done: remove the workbench sandbox. The checkout is
                not touched. Refused inside a task's worktree.
  --list        List this project's tasks: every branch that has a worktree,
                and the sandbox belonging to it, plus the workbench. A '-'
                means that side is not there.
  --update      Install the latest task-agent release, unless it is already
                installed. Only works for a single-file install; a git
                checkout is updated with 'git pull' instead.
  --version     Print the installed version.

Options:
  --base        Base branch for a newly created branch. Default: main.
                Ignored when the branch already exists.
  --fork        Work on <branch>-fork instead, a new branch created from the
                tip of <branch>: a parallel task on top of it, also for the
                branch checked out in the main checkout. An existing fork is
                reused as it is, not synced. Uncommitted changes are not
                part of it. With --done: tear down <branch>-fork.
  --force       Only with --done: remove the worktree even when it has
                uncommitted or untracked changes, discarding them. Commits
                are never at risk — the branch is kept either way.
  --all         Only with --list: also list every other sandbox on this
                machine, whether or not task-agent created it.
  --help, -h    Show this help.
```

### Using OpenAI inside a sandbox

The `vaadin` and `vaadin-claude` presets set `OPENAI_API_KEY=proxy-managed` and allow
`api.openai.com`, because apps such as Spring AI treat an empty variable as "not configured". The
value is only a placeholder: the real key is injected by the sbx proxy once you register it on the host.

```bash
sbx secret set -g openai -t "$OPENAI_API_KEY"                        # all future sandboxes
sbx secret set openai --sandbox <sandbox-name> -t "$OPENAI_API_KEY"  # an existing one
```

Without that secret the app calls OpenAI and gets a 401 rather than its own "not configured" message.
An existing sandbox only gets the variable after it is rebuilt from the changed kit. `generic` sets
nothing; add the same `args:` entry to your project kit if you need it.

### Initialise a project

Once per project:

```bash
cd ~/projects/my-app
task-agent --init
```

This downloads a Sandbox Kit to `.sbx/kit/spec.yaml` and does nothing else — it does not touch
`.gitignore`, does not stage or commit anything, and does not create any agent configuration. Edit the
spec to describe your project's toolchain and network policy, then commit it.

An existing `.sbx/kit/spec.yaml` is never overwritten.

#### Presets

`--init` takes an optional preset, which decides what the kit starts out containing:

```bash
task-agent --init            # generic (the default)
task-agent --init vaadin
task-agent --init vaadin-claude
```

| Preset | Contains |
| --- | --- |
| `generic` | JDK 25 and `JAVA_HOME`, Maven and GitHub network access, and a Claude Code update. Deliberately small. |
| `vaadin` | the above, plus the Vaadin skills and MCP, and Node with Playwright browsers |
| `vaadin-claude` | the above, plus general engineering skills and a status line showing context-window usage |

All three are schema v3 kits and install a JDK, because the claude workload image sbx v0.51.0 uses
(`docker.io/sbx/claude`, Debian 13) ships none. It does ship Python, Docker, `sudo`, `jq`, `git` and
`curl`.

All three update Claude Code when the sandbox is built. The workload image bakes in whichever
version was current when it was published, and nothing inside a sandbox ever refreshes it, so without
this step an image a few weeks old means an agent a few weeks old. The step costs a few seconds per
sandbox and cannot fail the build: if it cannot reach the network it gives up and the image's version
is used.

A long-lived sandbox still ages, because the step only runs at creation. `task-agent --done <branch>`
followed by starting the task again rebuilds it on the current release.

The presets themselves live in this repository under
[`presets/`](presets/) and are downloaded from its default branch, so the file you read is the file
`--init` hands out.

> **Changed in this version.** `--init` previously downloaded a single kit from a separate repository,
> and that kit was Vaadin-specific even though it was the default. `generic` is now genuinely generic;
> use `--init vaadin` for the Vaadin one.

A preset is a **starting value, not a dependency**. `--init` writes a copy that your project then owns;
nothing reads the preset again afterwards, so a preset edited upstream never changes a project that was
already initialised from it. Delete whatever you do not need — dropping the Playwright install step
from the `vaadin` kit is three lines.

Presets do not compose: `vaadin` contains Playwright rather than being combined with a `playwright`
preset. See [ADR 0001](docs/adr/0001-presets-as-url-lookup-not-kit-composition.md) for why.

`TASK_AGENT_KIT_URL` still takes precedence over any preset, so you can start from a spec of your own:

```bash
TASK_AGENT_KIT_URL=https://example.com/my-kit.yaml task-agent --init
```

If a preset uses the `__PROJECT__` placeholder, `--init` replaces it with your project's directory
name. A spec without the placeholder is copied byte for byte.

#### Your project's own `.claude` comes along

A linked worktree is a checkout of **tracked** files, and `.claude/` is usually untracked — at least
`settings.local.json`, which is personal by convention. Left alone, an agent started by `task-agent`
would run without the project's permission allowlist, slash commands or instructions, even though the
same agent has them in your main checkout.

So `task-agent <branch>` copies `.claude/` from your repository into the task's worktree, and
`--done` removes those copies again just before removing the worktree.

- **Gaps only.** A file already in the worktree is never overwritten — tracked, copied earlier, or
  written by the agent, it is left as it is. Starting the same task again picks up anything you have
  added since.
- **Only identical copies are taken back out.** A file the agent changed stays, and stops `--done`
  exactly as any other uncommitted change would, until you commit it or pass `--force`.
- **Only `.claude`.** Nothing else is copied, and there is no setting to point it elsewhere.

Turn it off with `TASK_AGENT_PROJECT_CONFIG=no`.

This is your *project's* configuration. The agent's own configuration inside the sandbox — skills,
MCP servers, the status line — is a separate thing, and comes from the kit:

#### Agent configuration in the sandbox

`task-agent` writes no agent configuration — no `.claude/settings.json`, no `CLAUDE.md`, no MCP file.
Everything the agent needs inside a sandbox comes from the kit, which is why the `vaadin-claude`
preset exists (see [ADR 0003](docs/adr/0003-agent-configuration-lives-in-the-preset-kit.md)). Its
install hooks and `files:` entry do three things:

- install the Vaadin skills and MCP (`vaadin-skills@vaadin-marketplace`);
- install general engineering skills — tdd, code review, bug diagnosis and so on
  (`mattpocock-skills@claude-plugins-official`);
- write `~/.claude/statusline.sh` and configure it as Claude Code's status line, so every prompt
  shows the model and how much of the context window is used:

  ```
  Opus 5 [####------] 42%
  ```

Two details are load-bearing if you edit those steps:

- `~/.claude/settings.json` is seeded by Docker Sandboxes, so the step **merges** into it with `jq`
  rather than writing it. Overwriting it throws away what sbx put there.
- `~/.claude/skills` is a **read-write mount of your host's** skills directory. Never write into it
  from a kit: the file would land on your machine, not in the sandbox. Skills belong in plugins,
  which are container-local.

If sandbox creation fails at **Install the … plugin** with `HTTPS authentication failed`, see
[GitHub in the sandbox](#github-in-the-sandbox): a stale GitHub secret is the usual cause.

The kit is yours once `--init` has copied it: deleting the status-line step, or moving it into a
kit that started from `generic`, is an ordinary edit. A changed kit reaches an existing sandbox only
by recreating it, which `task-agent <branch>` offers to do.

#### Vaadin licence in the sandbox

Vaadin Pro components and TestBench need a licence, and **`task-agent` does not deliver one**. This
section records what was measured against `sbx` v0.39.0, and again against v0.48.0, so you do not
have to rediscover it.

The two Vaadin licence kinds behave differently, and that decides everything:

| Kind | Validated | Needs to be *inside* the sandbox? |
| --- | --- | --- |
| `proKey` (development builds) | online, interactively via your Vaadin account | — interactive login is a non-starter in a sandbox |
| `offlineKey` / `offlineKeyV2` (production builds) | locally, against a signature | **yes** |

Vaadin's own [licence documentation](https://vaadin.com/docs/latest/flow/configuration/licenses) names
the offline key as the container answer: place the file in the build's home directory, or pass it via
the `vaadin.offlineKey` system property or the `VAADIN_OFFLINE_KEY` environment variable.

Three things that do **not** work, each verified:

- **`sbx secret set-custom`** delivers a *placeholder* to the sandbox, not the secret. Its own output
  says `Generated placeholder: sbx-cs-…`; the real value is substituted by the proxy into outbound
  request headers. An offline key is checked locally, so there is no request to rewrite and the
  placeholder fails the signature check.
- **Kit variables do not interpolate.** Measured with v2 `environment.variables`: a kit declaring
  `${VAADIN_OFFLINE_KEY}` delivers the literal string `${VAADIN_OFFLINE_KEY}`. In v3 a variable is an
  `args` entry whose `default` is likewise a literal in the kit file. Either way, putting the real
  value in the kit means committing it.
- **`sbx setup`** imports secrets only for the built-in agent services, not arbitrary ones.

What **does** work, since `sbx mount` (measured on v0.48.0): mount your offline key file read-only
into the running sandbox, at the path Vaadin looks for it.

```bash
task-agent --list                             # find the sandbox name
sbx mount agent-my-app-feature-x-a1b2c3 \
  ~/.vaadin/offlineKey:/home/agent/.vaadin/offlineKey:ro
```

- The key is **not copied** into the sandbox or into any file you could commit. It is a bind mount of
  the file on your host, and `:ro` keeps the agent from changing it.
- It **survives** stopping and starting the sandbox, so `task-agent <branch>` and `task-agent --here`
  re-attach with the key still there.
- It does **not survive** the sandbox being recreated: after `--done` or a kit rebuild, mount it
  again.
- Mount the **file**, not the whole `~/.vaadin` directory, which would expose everything in it, and
  read-write by default.
- `~/.vaadin` inside the sandbox then belongs to `root`, so nothing else can be written there.
- A single-file mount follows the file, not its name: if something *replaces* `offlineKey` on your
  host instead of rewriting it, the sandbox keeps seeing the old one until you mount it again.

Only the mount was measured, with a dummy file — not a real Vaadin build accepting a real key.

The other option is to publish the key yourself with `sbx create --env`, outside `task-agent`. Adding
a `--env` passthrough to `task-agent`, or a Vaadin-specific mount step, is a deliberate non-decision —
see [ADR 0002](docs/adr/0002-ports-and-env-stay-outside-task-agent.md).

#### GitHub in the sandbox

`git push`, `gh` and anything else that talks to GitHub from inside a sandbox needs your GitHub token
stored as an `sbx` secret. Without it you get `401 Bad credentials` or
`could not read Username for 'https://github.com'`. `task-agent` does not manage credentials, so run
this once on your **host**:

```bash
sbx secret set github --command "$(command -v gh) auth token" --refresh on-demand                            # all future sandboxes
sbx secret set github --sandbox <sandbox-name> --command "$(command -v gh) auth token" --refresh on-demand   # an existing sandbox, at once
```

`--command` stores a *source*, not a token: sbx runs `gh auth token` on the host whenever it needs
the secret, so it follows your `gh` login and cannot go stale. The path is absolute because sbx runs
the command from a fresh temporary directory, not from your shell. `task-agent --list` shows the
sandbox name. The presets also allow `api.github.com` and `objects.githubusercontent.com` at runtime
so `gh` can reach its API.

Do not store the token itself (`-t "$(gh auth token)"`): a stored token that has expired or been
revoked is worse than none. The sbx proxy adds it to *every* request to github.com — including the
public plugin marketplaces the `vaadin-claude` preset clones while the sandbox is built — and GitHub
answers a bad token with `401` instead of ignoring it. Sandbox creation then fails at
**Install the … plugin** with `HTTPS authentication failed` / `unable to get password from user`
(issue #52). Replace such a secret with the `--command` form above, or remove it with
`sbx secret rm github` — public repositories need no token.

A secret stored for one sandbox (`sbx secret ls` shows its name as the scope) is separate from the
global one and can be just as stale: `sbx secret rm github --sandbox <name>`. A fine-grained PAT
behind `gh auth token` (e.g. in `GH_TOKEN`) still expires on its own date.

#### Ports

To publish a port on a running sandbox, at a host port you choose:

```bash
sbx ls                                        # find the sandbox name
sbx ports agent-my-app-feature-x-a1b2c3 --publish 8080
```

Since schema v3 a kit can also ask for a port itself, with `com.docker.sandbox/port@1`. sbx then
picks the host side — a free loopback port, `127.0.0.1:49152` when measured on v0.51.0 — so look it
up with `sbx ports <sandbox>`. A kit cannot pin the host port; use `sbx ports --publish` for that.

```yaml
capabilities:
  - type: com.docker.sandbox/port@1
    config:
      name: devserver
      container: 8080
```

Since `sbx` v0.42.0 a published port listens on IPv4 only unless you name the protocol
(`--publish 8080:8080/tcp` for dual-stack), which is what makes `http://localhost:8080` reach a dev
server inside the sandbox that binds IPv4. The same version made `sbx ports --publish` start a stopped
sandbox by itself, so the command above no longer has to be typed while the agent is running.

Inside the sandbox, `localhost` is the sandbox itself. Services on your **host** are reachable as
`host.docker.internal`, and the network rule for them is written with the loopback name — a
`localhost:11434` entry in the kit's `network-policy@1` `runtime.allow` list is what makes
`host.docker.internal:11434` reachable.

### Migrating a v2 kit (sbx v0.51.0)

A project initialised before sbx v0.51.0 has a schema v2 kit (`schemaVersion: "2"`), and sbx v0.51.0
refuses to create a sandbox from it. `task-agent` checks first and stops before creating anything:

```text
[task-agent] error: .sbx/kit/spec.yaml is a schema v2 Sandbox Kit, and sbx v0.51.0 and later
only combine the claude agent with v3 kits.
```

Start from a v3 preset and carry your own changes over:

```bash
mv .sbx/kit .sbx/kit.v2
task-agent --init vaadin            # or generic / vaadin-claude
# port your additions from .sbx/kit.v2/spec.yaml, then delete .sbx/kit.v2
```

The format changed in more than its version number: `setup.install` became install hooks under
`com.docker.sandbox/lifecycle@1`, `permissions.network.allow` became `network-policy@1` with separate
`install` and `runtime` allowlists, `environment.variables` became `args` with `env:`, and `name:` is
gone. Install hooks see only `PATH`, `HOME` and a few shell basics; list anything else in the hook's
`env:`. The [v3 specification](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md)
has the details, and the shipped presets are worked examples.

Sandboxes that already exist keep working with the kit they were built from: `task-agent` still
attaches to them. It will not rebuild one from a v2 kit, though — that would remove the sandbox and
then fail to create its replacement — so a changed v2 kit is reported and left alone until it is
migrated.

### Updating the Sandbox Kit

Edit `.sbx/kit` whenever your project's toolchain or network policy changes, then run
`task-agent <branch>` again. It notices:

```text
New sandbox:      task-agent uses .sbx/kit when creating it.
Existing sandbox: task-agent compares .sbx/kit against the kit that sandbox was built from,
                  and offers to rebuild the sandbox when they differ.
Unchanged kit:    nothing happens.
```

The comparison covers the whole `.sbx/kit` directory — not just `spec.yaml` — so editing, adding,
removing or renaming any file in it counts as a change. Moving your checkout somewhere else does not.

**Applying a kit means recreating the sandbox.** `task-agent` removes the sandbox and creates it again
from the current kit. It does not use `sbx kit add`. Since sbx v0.48.0 that command can replace a kit
in place and keep the container, but it reruns the kit's install steps on top of whatever the
container already holds, so the result depends on the sandbox's history rather than on the kit
([#37](https://github.com/SebastianKuehnau/agent-cli/issues/37)); since v0.51.0 it also asks for
confirmation on a terminal whenever the kit changed. Recreating loses whatever exists
only inside the container, so `task-agent` asks first, and tells you what is at stake:

```text
[task-agent] warning: The Sandbox Kit changed since sandbox 'agent-my-app-…' was created.
[task-agent] warning: Applying it recreates that sandbox from scratch, so anything that exists
[task-agent] warning: only inside the container is lost.
[task-agent] warning: The agent's transcripts are copied to the host first, so they still
[task-agent] warning: reach /insights, but the session itself cannot be resumed afterwards.
[task-agent] warning: The checkout on the host, its files and its commits are not affected.
[task-agent] Recreate 'agent-my-app-…' from the current kit? [y/N]
```

Answer `n` and the sandbox is left exactly as it was; you are asked again next time, so nothing is
silently forgotten. Set `TASK_AGENT_KIT_RECREATE` to skip the question:

```bash
TASK_AGENT_KIT_RECREATE=yes task-agent feature/new-crud   # rebuild without asking
TASK_AGENT_KIT_RECREATE=no  task-agent feature/new-crud   # never rebuild, just report
```

Without a terminal to ask at (a script, CI), the answer is no and `task-agent` says so rather than
rebuilding your sandbox unasked.

Which kit a sandbox was built from is remembered in `.git/agent-cli/kit/` in your repository. It is a
cache, not state: delete it and the only consequence is that those sandboxes are treated as up to date
again, so the next kit change is the one that gets offered.

### Work on a task

```bash
task-agent feature/new-crud
```

That single command creates the branch from `main`, creates a worktree for it, creates a sandbox, and
starts Claude Code inside it. To base a new branch on something else:

```bash
task-agent feature/new-crud --base develop
```

Run the same command again later and everything is reused — same branch, same worktree, same sandbox:

```bash
task-agent feature/new-crud       # resumes where you left off
```

### What gets created

For a repository at `~/projects/my-app` and branch `feature/new-crud`:

| | |
|---|---|
| Branch | `feature/new-crud`, created from `main` |
| Worktree | `~/projects/my-app-worktrees/feature-new-crud-a84c91` |
| Sandbox | `agent-my-app-feature-new-crud-a84c91` |

The trailing hash is derived from the raw branch name, so `feature/foo` and `feature-foo` never
collide.

There is no state file. What exists is rediscovered from `git worktree list` and `sbx ls`, so you can
inspect and clean up with plain `git` and `sbx` commands. The one thing written down — which Sandbox
Kit a sandbox last got, under `.git/agent-cli/kit/` — is a cache that nothing depends on being there.

### Work beside your IDE: the workbench

A task runs in its own worktree, which your IDE does not show unless you open it as a second
project. For a quick question about the code, or a change on the branch you already have checked
out, start the **workbench** instead:

```bash
cd ~/projects/my-app
task-agent --here
```

| | |
|---|---|
| Branch | none created — whatever is checked out in `~/projects/my-app` |
| Worktree | none — the main checkout itself |
| Sandbox | `agent-my-app-workbench` |

The agent edits the files your IDE has open, so changes show up there immediately, while it still
runs in a sandbox. Switch branches in the IDE and the agent sees the new branch; it is the same
sandbox either way, and it persists between runs, so the next `--here` re-attaches straight away.
There is one workbench per project. For work you want to run in parallel, start a task as before.

Run `--here` inside a task's worktree and it starts that task instead — never a second sandbox on the
same directory.

A changed Sandbox Kit is offered to the workbench exactly as to a task. To remove the workbench:

```bash
task-agent --done --here
```

This rescues its transcripts and removes the sandbox. Your checkout is not touched. Inside a task's
worktree it is refused, because it would delete the directory you are standing in; run
`task-agent --done <branch>` from the main checkout instead.

### Run a task on top of a branch: `--fork`

A task needs a branch of its own, and git allows a branch in only one worktree. So `task-agent
<branch>` refuses the branch checked out in your main checkout, and tells you what to do instead:

```text
[task-agent] error: 'feature/x' is checked out in the main checkout, which is never a task's worktree:
  /Users/me/projects/my-app
To work on it there, beside your IDE, start the workbench:
  task-agent --here
To run a parallel task on top of it, fork it:
  task-agent feature/x --fork
```

`--here` works on that branch in place, in the workbench. `--fork` runs a parallel task on top of it:

```bash
task-agent feature/x --fork          # a task on feature/x-fork, created from the tip of feature/x
task-agent --done feature/x --fork   # tear it down again; both branches are kept
```

The fork is an ordinary task on `feature/x-fork`, and works for any existing branch, not only the
checked-out one. Three things to know:

- **It starts from the last commit** on `feature/x`. Uncommitted changes in your checkout are not part
  of it; `task-agent` says so when there are any, and never stashes, copies or commits them.
- **It is not kept in sync.** Running `--fork` again reuses the existing `feature/x-fork` as it is, even
  after `feature/x` moved on. Merge or rebase it yourself when you want to.
- **Nothing remembers where it came from.** `task-agent --done feature/x-fork` works just as well.

### See what exists

```bash
task-agent --list
```

```
BRANCH             SANDBOX                              WORKTREE
(workbench)        agent-my-app-workbench               /Users/me/projects/my-app
feature/new-crud   agent-my-app-feature-new-crud-a84c9  /Users/me/projects/my-app-worktrees/feature-new-crud-a84c91
spike/grid         -                                    /Users/me/projects/my-app-worktrees/spike-grid-1f0b2e
-                  agent-my-app-old-branch-77c3de       -
```

One row per task — plus the workbench, if there is one — and a `-` where one side of it is missing: a worktree whose sandbox was removed, or
a sandbox whose worktree was. Nothing is read from a file `task-agent` wrote — the table is built from
`git worktree list` and `sbx ls` on the spot, which is exactly why it can show a half-torn-down task
at all.

The table goes to stdout, so it pipes:

```bash
task-agent --list | grep ' - '     # tasks missing a sandbox or a worktree
```

Sandboxes belonging to other projects are left out. `--list --all` adds them, along with every other
sandbox on the machine, under an `OTHER SANDBOXES` heading — task-agent cannot tell which of those it
once created, and does not guess.

### Tear down a task

```bash
task-agent --done feature/new-crud
```

Removes the sandbox and the worktree for `feature/new-crud`, if they exist. The branch itself is
always kept — `--done` tears down the ephemeral parts of a task, not the branch it lives on. It is
idempotent: running it again when nothing is left just reports that.

If the worktree has uncommitted or untracked changes, `--done` refuses to remove it (git's own
worktree-removal safety check, not a separate one agent-cli adds) rather than silently discarding
work. Commit, stash, or remove those changes and run it again — or, when the changes are genuinely
scratch, discard them with `--force`:

```bash
task-agent --done feature/new-crud --force
```

`--force` affects the worktree's *files* only. Commits are never at risk: the branch is kept either
way, and its ref keeps every commit reachable whether or not a worktree for it still exists.

#### Your agent sessions are kept

The agent runs inside the sandbox, so its session transcripts are written inside the sandbox too — and
Claude Code's `/insights` reads transcripts from **your** machine. Left alone, every session you run
through `task-agent` would be missing from that report, because the sandbox holding it is exactly what
gets deleted.

So before removing a sandbox — on `--done`, and when a changed Sandbox Kit forces a rebuild —
`task-agent` copies the agent's transcripts out to `~/.claude/projects/` (or `$CLAUDE_CONFIG_DIR`, if
you set one):

```text
[task-agent] Rescuing 3 agent transcript(s) from 'agent-my-app-…' to /Users/you/.claude/projects
[task-agent] Rescued 3 agent transcript(s) from 'agent-my-app-…'
```

Only the session transcripts are copied, in that one direction. Nothing else is read out of the
sandbox, and nothing — credentials included — is copied into it.

This never stands between you and a teardown: if the copy fails, `task-agent` says so, tells you how
to fetch the files by hand, and removes the sandbox anyway. To switch it off:

```bash
TASK_AGENT_RESCUE_TRANSCRIPTS=no task-agent --done feature/new-crud
```

One limit worth knowing: this only covers teardowns `task-agent` performs. Removing a sandbox yourself
with `sbx rm`, `sbx prune` or `sbx reset` takes its transcripts with it.

### Updating task-agent

```bash
task-agent --update
```

Installs the latest release in place — but only if it is not already installed:

```bash
$ task-agent --version
0.2.0
$ task-agent --update
[task-agent] task-agent 0.2.0 is already the latest release.
```

The installed version is the one printed by `task-agent --version`; the latest released version is
read from where `…/releases/latest` redirects to, which needs no GitHub token and no API quota. If
that check cannot be made at all, `task-agent` says so and downloads anyway, so a hiccup in the check
can never leave you unable to update.

This only works for a single-file install (see [Install](#install) above) — a git checkout has
nothing for `--update` to replace, and is told to run `git pull` instead.

## Development

```bash
brew install bats-core     # or: npm install -g bats
tests/run-tests.sh         # unit + integration; needs no Docker and no network
```

The default run deliberately leaves out one group. Run it separately whenever you touch how the
worktree or the sandbox is mounted:

```bash
tests/run-tests.sh spike   # real Docker Sandboxes; auto-skips when sbx is unavailable
```

The spike is what keeps this project's assumptions about Docker Sandboxes honest — that a *linked* git
worktree keeps working inside a sandbox, including committing to the host repository from within it,
and that recreating a sandbox really does apply a changed kit to it. It is
excluded from the default run because it creates real sandboxes and takes minutes rather than seconds,
so a green `tests/run-tests.sh` on its own does not mean those assumptions still hold.

### Releasing

Run the **Prepare release** workflow from the Actions tab and choose `patch`, `minor` or `major`.
That is the whole procedure — nothing is edited or tagged by hand.

It runs the test suite, works the next version out from `lib/version.sh`, writes the constant back,
commits, tags, and pushes the commit and the tag together. Then it builds the single-file bundle with
`scripts/build-bundle.sh` and publishes it as that release's `task-agent` asset — the exact file
`task-agent --update` downloads. `bin/` and `lib/` remain the source of truth; the bundle is a
release-time build artifact, not something committed to the repository.

Computing the version instead of accepting one typed in is what makes a release unable to skip or
reuse a number, and doing the bump and the tag in one atomic push is what keeps them from disagreeing.
Pushing a `v*` tag by hand still works and publishes through the same steps, but then the tag must sit
on a commit whose `TASK_AGENT_VERSION` matches it — otherwise the release is refused.

That check is what makes `--update` trustworthy: a release named `vX.Y.Z` always contains a bundle
that reports `X.Y.Z`, so "already the latest release" can never be a lie.

See [CLAUDE.md](./CLAUDE.md) for the module layout, the architectural rules, and the testing
conventions. Background reading lives in [`docs/`](./docs).
