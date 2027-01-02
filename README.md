# agent-cli

Orchestrator CLI for isolated AI agent development. Each task gets its own git branch, its own linked
git worktree, and its own [Docker Sandbox](https://docs.docker.com/ai/sandboxes/) running an AI coding agent —
Claude Code, OpenAI Codex, GitHub Copilot CLI or Google Antigravity:

```
branch  →  worktree  →  sandbox  →  agent
```

Your edits and commits happen in a real worktree on your machine, so they are visible to your IDE and
to `git` immediately — the sandbox is the isolation boundary, not a copy of your code.

## Requirements

`bash`, `git`, `curl`, and the [Docker Sandboxes CLI](https://docs.docker.com/reference/cli/sbx/)
(`sbx`). Nothing else.

`sbx` **v0.51.0 or newer** is required. From v0.51.0 on, sbx runs its agents from published schema v3
kits and refuses to combine them with older kits, so `--init` writes v3 kits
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
  task-agent --init [<preset> | <selection>]
  task-agent <branch> [--base <branch>]
  task-agent <branch> --fork
  task-agent --done <branch> [--fork] [--force]
  task-agent --here
  task-agent --done --here
  task-agent --list [--all]
  task-agent --update
  task-agent --version

Commands:
  --init        Create the project's Docker Sandbox Kit, .sbx/kit/spec.yaml.
                An existing kit is never overwritten; it is yours to edit.
                Without an argument it asks which agent, JDK and tools you
                want, or takes the generic preset if there is no terminal.
                <preset> is one of:
                  generic         JDK 25, Maven/GitHub network access.
                  vaadin          JetBrains Runtime 25, the Vaadin skills and
                                  MCP, and Playwright.
                  vaadin-claude   vaadin, plus general engineering skills and
                                  a context-usage status line.
                <selection> is [<agent>-]<jdk>[-<part>...], for example
                jbr25-vaadin-playwright or codex-temurin21-docker.
                  agent   claude (default), codex, copilot, antigravity.
                  jdk     jbr<version> is JetBrains Runtime with HotswapAgent,
                          temurin<version> is Eclipse Temurin. The versions are
                          listed in presets/java-versions.conf.
                  part    vaadin       Vaadin skills, MCP and network access
                          playwright   Playwright with Chromium
                          skills       general engineering skills
                          statusline   context-usage status line (claude only)
                          docker       pull images from Docker Hub and ghcr.io
                          port8080     publish port 8080 to the host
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

Every kit sets `OPENAI_API_KEY=proxy-managed` and allows
`api.openai.com`, because apps such as Spring AI treat an empty variable as "not configured". The
value is only a placeholder: the real key is injected by the sbx proxy once you register it on the host.

```bash
sbx secret set openai -t "$OPENAI_API_KEY"                           # all sandboxes
sbx secret set openai --sandbox <sandbox-name> -t "$OPENAI_API_KEY"  # an existing one
```

Without that secret the app calls OpenAI and gets a 401 rather than its own "not configured" message.
An existing sandbox only gets the variable after it is rebuilt from the changed kit.

This needs an API key. sbx keeps one `openai` secret per scope, and `sbx secret set openai --oauth` (a
ChatGPT login, for Codex) **replaces** the key. That login is only valid for `chatgpt.com`, so apps then
get no access to `api.openai.com`. If an app needs that access, keep the API key; Codex works with it
too.

### Initialise a project

Once per project:

```bash
cd ~/projects/my-app
task-agent --init
```

At a terminal this asks three questions and shows a summary before it writes anything:

1. **Agent** — Claude Code, OpenAI Codex, GitHub Copilot CLI or Google Antigravity
2. **JDK** — JetBrains Runtime or Eclipse Temurin, in every LTS version and the releases after the last one
3. **What else** — tick what the sandbox should have

Arrow keys move, space ticks, enter confirms, `b` goes back, `q` or Ctrl-C cancels. Without a terminal
(a script, CI) the `generic` preset is created instead.

The result is a Sandbox Kit at `.sbx/kit/spec.yaml`, and nothing else — `--init` does not touch
`.gitignore`, does not stage or commit anything, and does not create any agent configuration in the
project. Edit the spec to describe your project's toolchain and network policy, then commit it. Anything
the questions do not cover, such as another apt package, is an install hook you add there.

An existing `.sbx/kit/spec.yaml` is never overwritten. To start over, move it away first
(`mv .sbx/kit .sbx/kit.old`).

#### Without questions

Name what you want instead: `[<agent>-]<jdk>[-<part>...]`. The wizard prints this line for the kit it
created, so the next project can have the same one.

```bash
task-agent --init jbr25-vaadin-playwright
task-agent --init codex-temurin21-docker-port8080
```

| Part | Adds |
| --- | --- |
| `vaadin` | the Vaadin skills and MCP server, and network access to Vaadin's docs, licence server and frontend build |
| `playwright` | Playwright's system libraries and Chromium, and Node for its installer |
| `skills` | general engineering skills (`mattpocock-skills`) |
| `statusline` | a status line showing context-window usage; Claude Code only |
| `docker` | network access to Docker Hub and `ghcr.io` |
| `port8080` | publishes port 8080 at a host port sbx picks |

Every kit also has `gh`, `git`, `jq` and a Docker daemon of its own, which come with the agent's image,
Maven and GitHub network access, and a step that updates the agent when the sandbox is built. An image
bakes in whichever version was current when it was published, so without that step an image a few weeks
old means an agent a few weeks old. The step cannot fail the build. A long-lived sandbox still ages:
`task-agent --done <branch>` and starting the task again rebuilds it.

**Databases and other services** run as containers inside the sandbox: with `docker`, `docker run
postgres` or a Compose file just works there, without your host's Docker.

#### Presets

Three names stand for a common selection:

| Preset | Selection |
| --- | --- |
| `generic` | `temurin25` |
| `vaadin` | `jbr25-vaadin-playwright` |
| `vaadin-claude` | `jbr25-vaadin-playwright-skills-statusline` |

So `vaadin` on its own is a complete preset, while `vaadin` after a JDK is only the Vaadin part.

#### Choosing the JDK

`jbr<version>` is JetBrains Runtime, `temurin<version>` is Eclipse Temurin. Which versions there are is
listed in [`presets/java-versions.conf`](presets/java-versions.conf). `--init` downloads that file, so a
version added there by pull request is offered by every installed `task-agent`, without a release.

Temurin is always the newest patch release at the time a sandbox is built; JetBrains Runtime is a fixed
build. If the download fails, so does the sandbox build: you never get a different JDK than the one you
asked for. The Vaadin version is your POM's business, not the kit's — pick a JDK that suits it.

#### Hotswapping with JetBrains Runtime

A `jbr` kit also installs [HotswapAgent](https://hotswapagent.org), so that a running application picks
up recompiled classes. It is off until the application is started with the arguments in
`$HOTSWAP_OPTS`:

```bash
./mvnw spring-boot:run -Dspring-boot.run.jvmArguments="$HOTSWAP_OPTS"
./mvnw compile        # after a change; the running application picks it up
```

The kit tells the agent to do this by itself. The arguments are deliberately not set for every JVM:
`JAVA_TOOL_OPTIONS` belongs to sbx, which keeps its proxy settings there, and Maven would load
HotswapAgent too. With `spring-boot-devtools`, also pass `-Dspring.devtools.restart.enabled=false`.

#### Choosing the agent

The kit names its agent in its second line, and every task of the project uses it:

```yaml
# task-agent: agent=codex
```

A kit without that line is for Claude Code. Sign the agent in once per machine, on your host:

| Agent | |
| --- | --- |
| `claude` | asks when it starts |
| `codex` | `sbx secret set openai` for an API key; nothing to do if one is stored. With `--oauth` it uses your ChatGPT plan, but [replaces the key](#using-openai-inside-a-sandbox) |
| `copilot` | the GitHub secret from [GitHub in the sandbox](#github-in-the-sandbox); the account needs Copilot |
| `antigravity` | `sbx secret set google` |

Changing the line is a kit change, so `task-agent <branch>` offers to rebuild the sandbox. If you
decline, sbx refuses to start that sandbox until you rebuild it or change the line back. The plugin steps
in the kit belong to the agent it was created for, so it is usually easier to create a new kit.

Two things work for Claude Code only: transcripts are rescued before a sandbox is removed, so **the
sessions of the other agents are lost with their sandbox**, and only `.claude/` is carried into a
worktree — commit `.codex/` and the like if a task should see it.

**Everybody on the project needs a `task-agent` that knows about agents**, i.e. newer than v0.10.1. An
older one ignores the line and starts Claude Code with a kit made for another agent, whose plugin steps
then fail while the sandbox is built. Update with `task-agent --update` or `git pull`.

**Gemini CLI** is not available: sbx retired it in v0.53.0, and its last published kit cannot be combined
with a v3 project kit. Antigravity is Google's successor and uses the same credentials.

#### The kit is yours

What `--init` writes is a **starting value, not a dependency**. It composes the kit from
[a template](presets/template/spec.yaml) once, and your project owns the result; nothing reads the
template again afterwards. Delete whatever you do not need. See
[ADR 0007](docs/adr/0007-the-kit-is-composed-at-init.md) for how and why.

`TASK_AGENT_KIT_URL` takes precedence over everything above, so you can start from a spec of your own:

```bash
TASK_AGENT_KIT_URL=https://example.com/my-kit.yaml task-agent --init
```

If that spec uses the `__PROJECT__` placeholder, `--init` replaces it with your project's directory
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
Everything the agent needs inside a sandbox comes from the kit (see
[ADR 0003](docs/adr/0003-agent-configuration-lives-in-the-preset-kit.md)). For Claude Code, the install
hooks and the `files:` entry of a kit with `vaadin`, `skills` and `statusline` do three things:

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

Vaadin Pro components and TestBench need a licence, and **`task-agent` does not deliver one**. What
works is a one-time `sbx` secret on your host. It carries your `proKey` to Vaadin's licence server
without the key ever entering a sandbox. Measured on `sbx` v0.55.0 (issue #57).

```bash
sbx secret set-custom --host tools.vaadin.com --header Cookie \
  --env VAADIN_PRO_KEY --placeholder 'pro-sbx-{rand}' \
  --command "$(command -v jq) -r .proKey $HOME/.vaadin/proKey"
```

How this works, read from `com.vaadin:license-checker` 3.1.6:

- The licence checker reads the key from `VAADIN_PRO_KEY` (before `~/.vaadin/proKey`), and accepts a
  value starting with `pro-` as a key. Inside the sandbox that value is the placeholder.
- It validates the key **online**, sending it as a `Cookie: proKey=…` header to
  `https://tools.vaadin.com/vaadin-license-server/licenses/pro`. The sbx proxy replaces the
  placeholder in that header with your real key. Measured: the server answers `"result":"ok"` with
  the placeholder, and `"notfound"` for a made-up key.
- `--header Cookie` is required. Without it the proxy only fills `Authorization`, `X-Api-Key` and the
  other default headers, and the licence server never sees the key. `sbx secret ls` warns about such a
  secret. Fix one you already have with
  `sbx secret set-custom --placeholder <placeholder> --header Cookie`.
- `--command` stores a *source*, like the GitHub secret below. sbx runs it on the host when the secret
  is needed, so a renewed `proKey` is picked up without setting the secret again. You need a `proKey`
  on the host first: log in once in a local Vaadin project, or run
  `mvn com.vaadin:vaadin-maven-plugin:download-license`.
- A kit with the `vaadin` part allows `tools.vaadin.com` at runtime. Any other kit must add it to its
  `network-policy@1` `runtime.allow` list.
- The secret is global. Add `--sandbox <name>` to limit it to one sandbox. A global and a
  sandbox-scoped secret with the same `--env` name conflict: in the measurement the global
  placeholder won.

Only the server's answer to the checker's request was measured, not a full Vaadin build with a Pro
component.

What does **not** work, each verified:

- **Mounting an offline key** (`offlineKey` / `offlineKeyV2`). Earlier versions of this README
  recommended `sbx mount … ~/.vaadin/offlineKey`, measured with a dummy file only. An offline key is
  bound to a machine ID, and `mid2` is derived from the home directory's path and timestamps. A
  sandbox has a different machine ID than your host, and every recreated sandbox gets a new one. Your
  host's offline key therefore fails the check inside a sandbox.
- **Kit variables.** They do not interpolate: a kit declaring `${VAADIN_PRO_KEY}` delivers that
  literal string. Putting the real value in the kit means committing it.
- **`sbx setup`** imports secrets only for the built-in agent services, not arbitrary ones.

If no key is found, the checker falls back to a browser login. It logs a `vaadin.com` URL and polls
`vaadin.com` until the login completes, with no callback to `localhost`. Opening that URL in your host
browser should therefore work too. This was not measured.

See also [ADR 0002](docs/adr/0002-ports-and-env-stay-outside-task-agent.md) for why `task-agent`
forwards no `--env`.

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
sandbox name. Every kit also allows `api.github.com` and `objects.githubusercontent.com` at runtime
so `gh` can reach its API.

Do not store the token itself (`-t "$(gh auth token)"`): a stored token that has expired or been
revoked is worse than none. The sbx proxy adds it to *every* request to github.com — including the
JDK, HotswapAgent and plugin downloads while the sandbox is built — and GitHub answers a bad token with
`401` instead of ignoring it. Sandbox creation then fails at the JDK step, or at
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
sbx port publish agent-my-app-feature-x-a1b2c3 8080:8080
```

The `port8080` part makes the kit ask for a port itself, with `com.docker.sandbox/port@1`. sbx then
picks the host side — a free loopback port, `127.0.0.1:49152` when measured on v0.51.0 — so look it
up with `sbx port ls <sandbox>`. A kit cannot pin the host port; use `sbx port publish` for that. (Before
sbx deprecated it, the command was `sbx ports <sandbox> --publish 8080`.)

```yaml
capabilities:
  - type: com.docker.sandbox/port@1
    config:
      name: devserver
      container: 8080
```

A published port listens on IPv4 only unless you name the protocol (`8080:8080/tcp` for dual-stack),
which is what makes `http://localhost:8080` reach a dev server inside the sandbox that binds IPv4. The
server must listen on `0.0.0.0`, not only on the sandbox's own `localhost`. Publish while the agent is
running: the command starts a stopped sandbox, but only for a moment.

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

Create a new kit and carry your own changes over:

```bash
mv .sbx/kit .sbx/kit.v2
task-agent --init
# port your additions from .sbx/kit.v2/spec.yaml, then delete .sbx/kit.v2
```

The format changed in more than its version number: `setup.install` became install hooks under
`com.docker.sandbox/lifecycle@1`, `permissions.network.allow` became `network-policy@1` with separate
`install` and `runtime` allowlists, `environment.variables` became `args` with `env:`, and `name:` is
gone. Install hooks see only `PATH`, `HOME` and a few shell basics; list anything else in the hook's
`env:`. The [v3 specification](https://github.com/docker/sandbox-kit-spec/blob/main/docs/spec/SPEC-v3.md)
has the details, and the kit `--init` writes is a worked example.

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
[task-agent] warning: Claude Code's transcripts are copied to the host first, so they still
[task-agent] warning: reach /insights, but the session itself cannot be resumed afterwards.
[task-agent] warning: Sessions of any other agent are lost.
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
starts the agent inside it. To base a new branch on something else:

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

`my-app` is the directory's name, not its path. Two checkouts of the same name in different places
therefore get the same sandbox names. `task-agent` notices and refuses to open, rebuild or remove a
sandbox of the other checkout. To use both, rename one of the directories; if it has worktrees, run
`git worktree repair` in it afterwards.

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

#### Volumes in your own kit

The kits `--init` writes keep nothing outside the sandbox. If you add storage with
`com.docker.sandbox/volume@1`, sbx keeps it when the sandbox is removed, and gives it back to the next
sandbox of that name — the same branch, or the workbench. `--done` does not delete it. To do so:

```bash
sbx volume ls --sandbox <sandbox-name>
sbx volume rm $(sbx volume ls -q --sandbox <sandbox-name>)
```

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

Up to v0.11.0, a single-file install could be mistaken for a git checkout: `--update` stopped with
`This install uses separate lib/ files` whenever a `lib` directory happened to sit next to its `bin`, such
as `~/.local/lib`. Such an install cannot fetch the fix itself. Download it once more by hand, and
`--update` works from then on:

```bash
curl -fLo ~/.local/bin/task-agent \
  https://github.com/SebastianKuehnau/agent-cli/releases/latest/download/task-agent
chmod +x ~/.local/bin/task-agent
```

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
