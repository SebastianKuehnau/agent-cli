# 0008 — The project kit names the agent

- **Status:** accepted
- **Date:** 2026-12-31
- **Measured against:** Docker Sandboxes `sbx` v0.57.0

## Context

task-agent always started Claude Code. sbx runs other agents just as well, and takes the agent as an
argument of `sbx create` and `sbx run`. So task-agent has to know, on every start, which agent a project
uses — and it keeps no state of its own (architectural rule 1).

The kit schema has no field for it. Decoding is strict, so an extra key makes sbx reject the kit.

## Decision

The kit says it in a comment, which `--init` writes:

```yaml
# syntax=docker/sandbox-kit:3
# task-agent: agent=codex
```

`scaffold_kit_agent` reads that line; `sandbox_use_agent` selects the agent for create and attach. A kit
without the line is for Claude Code, which covers every kit written before this decision. An unknown name
is an error, raised before anything is created.

It is in `spec.yaml` rather than a file of its own or a flag because the plugin steps in the same file
only work for that agent, and because it is then versioned with the project and covered by the kit digest.
Changing the agent is therefore an ordinary kit change: task-agent offers to rebuild the sandbox.

The agents are `claude`, `codex`, `copilot` and `antigravity`. sbx has no short name for Antigravity, so
it is passed as `docker.io/sbx/antigravity:latest`.

## Consequences

- **Declining the rebuild after a changed agent leaves a sandbox that does not start.** sbx checks the
  agent on attach and refuses. That is the guarantee attach relies on, so it stays; the message says so.
- **This is project configuration, not session state.** It says what the project wants, never what exists.
- **Transcript rescue and carrying `.claude/` stay Claude-only.** The rescue feeds Claude Code's
  `/insights`; no other agent here has a counterpart. Their sessions are lost with their sandbox, and the
  rebuild warning says so.
- **Plugins are installed per agent.** All four can install the Vaadin and the general skills, each with
  its own command, so the template has a block per agent.

## Rejected

**Gemini CLI.** sbx retired it in v0.53.0, and its last published kit is not v3, so it cannot be combined
with a project kit. Antigravity is Google's successor.

**An `--agent` option.** It would let two tasks of one project run different agents against one kit whose
plugin steps fit only one of them.
