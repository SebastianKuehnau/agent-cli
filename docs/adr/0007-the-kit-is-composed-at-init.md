# 0007 — The project kit is composed at `--init`, from one template

- **Status:** accepted
- **Date:** 2026-12-31
- **Measured against:** Docker Sandboxes `sbx` v0.57.0
- **Supersedes:** the "one preset is one file" half of
  [ADR 0001](0001-presets-as-url-lookup-not-kit-composition.md). Its other half stands: `sbx` still gets
  exactly one `--kit`.

## Context

`--init` used to download one of three finished files. A project that wanted Java 21, or Vaadin without
Playwright, or Codex instead of Claude Code, had to edit the kit by hand and know which hosts to allow.
We wanted `--init` to ask, and to take the same answers as an argument.

Four agents, ten JDKs and six parts are far more combinations than files anyone could maintain. ADR 0001
rejected composition, but what it measured and rejected was composition *by the sandbox runtime*: several
kits in one sandbox, resolved at `sbx create`. That would still break the single-tree kit digest.
Composing one file, once, while `--init` runs, has none of those problems.

The constraints from ADR 0001 still hold: the release bundle has no files next to it, `jq` and a YAML
parser are not dependencies, and macOS ships bash 3.2.

## Decision

`--init` downloads two files from `presets/` in this repository's default branch and composes the kit
from them:

- `presets/template/spec.yaml` — a complete kit containing every part, with `# @if <word>...` and
  `# @endif` comment lines around what is optional. A block stays when **any** of its words is part of
  the selection; nesting blocks means **all**. A few `__PLACEHOLDER__`s are filled in.
- `presets/java-versions.conf` — one line per JDK: name, `lts` or `-`, and the build. The order is the
  order in the wizard, and the first line is preselected.

The result is a plain `spec.yaml` without directives, owned by the project.

`generic`, `vaadin` and `vaadin-claude` are now names for a selection. The wizard only produces a
selection, so there is nothing it can do that an argument cannot, and it prints that argument.

## Consequences

- **Adding a JDK is a pull request, not a release.** Every installed version downloads the list.
- **The template can outgrow an installed version.** Its first line carries `# @format 1`. A task-agent
  that does not know the format stops and says to run `--update`, instead of writing a broken kit. Raise
  the number only when an older renderer would get the new template wrong.
- **The old files are frozen.** task-agent up to v0.10.0 downloads
  `presets/{generic,vaadin,vaadin-claude}/spec.yaml` as they are. They may not be deleted, renamed or
  turned into templates; a test holds their checksums.
- **`generic` changed.** It installs Eclipse Temurin 25 rather than Debian's OpenJDK 25, because the
  catalogue is the only place JDKs come from.
- **Every combination must be valid, not just three.** `tests/unit/compose.bats` checks the composed text,
  and `tests/spike/kit-validate.bats` hands it to `sbx kit validate`, which needs no running sandbox.
- **HotswapAgent is part of JetBrains Runtime, not a part of its own.** Without it that JDK has no
  advantage over Temurin here. Its arguments are only offered in `HOTSWAP_OPTS`: putting them in
  `JAVA_TOOL_OPTIONS` would load the agent into Maven too, and sbx sets that variable itself for its
  proxy.

## Rejected

**Embedding the template in task-agent.** It would work offline, but every new JDK build or changed
download host would need a release, and installed versions would keep handing out the old one.

**One file per part, concatenated.** YAML lists such as the network allowlists would have to be merged
across files, which needs a parser.

**Kit arguments (`args:` with `--kit-arg`).** They substitute values; they cannot leave out a block, and
they would add an option to every `sbx create`.
