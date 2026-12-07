# 0002 — Ports and environment variables stay outside task-agent

- **Status:** accepted
- **Date:** 2026-08-21
- **Measured against:** Docker Sandboxes `sbx` v0.39.0 (`def8cb0523a77e757bdd6ef52b459fe374f3783e`)

## Context

Two things a project plausibly wants from its sandbox cannot be expressed in a project kit, so the
question arises whether `task-agent` should forward them to `sbx`.

**Ports.** A Vaadin dev server on 8080 is only reachable from the host if the port is published. The
kit schema has no `ports` field — `sbx kit validate` rejects one. Publishing happens either at creation
time (`sbx create --publish`) or afterwards on a running sandbox (`sbx ports <name> --publish 8080`).

**Environment variables carrying host secrets.** A Vaadin Pro or TestBench licence is the concrete
case. Three measurements bound it:

- Kit `environment.variables` does **not** interpolate. A kit declaring `${VAR}` delivers the literal
  string `${VAR}` into the sandbox (verified in a throwaway sandbox). So a kit cannot collect a value
  from the host, and putting the value in the kit means committing it.
- `sbx secret set-custom` delivers a **placeholder** to the sandbox, not the secret. Its own output
  says so: `Generated placeholder: sbx-cs-…`. The real value is substituted by the proxy into outbound
  **request headers** only. A Vaadin offline key is validated locally, against a signature — there is
  no request for the proxy to rewrite, so a placeholder fails.
- `sbx setup` imports secrets only for the built-in agent services, not arbitrary ones.

Together: getting a locally-validated key into a sandbox requires either an option passthrough in
`task-agent` or the secret in a version-controlled file. There is no third way in v0.39.0.

## Decision

`task-agent` forwards **no** `sbx` options. Its argument surface stays `--init [PRESET]`,
`<branch> [--base <branch>]`, `--done`, `--update`, `--version`.

- Ports are published by hand after the sandbox exists: `sbx ports <sandbox> --publish 8080`.
- Licence delivery is **documented, not implemented**. `README.md` records what works, what does not,
  and why; `--init vaadin` prints a pointer to that section.

## Consequences

- **`task-agent` keeps one job.** It maps a branch to a worktree and a sandbox. Every option it
  forwards is an option it must parse, validate, test and version, and each one invites the next —
  `--publish` invites `--env`, which invites `--memory`, `--cpus`, `--template`.
- **Two commands instead of one, for ports.** The user must look up the generated sandbox name. This is
  real friction and the main argument against this decision.
- **Consistency is the deciding factor.** A tool that forwards `-e` but not `-p` is harder to explain
  than one that forwards neither. If this is ever reopened, reopen it for both at once.
- **The licence limitation is visible rather than silently broken.** A reader who needs Pro components
  finds the measurements instead of rediscovering them.

## What would justify revisiting this

A single decision to add passthrough for `--publish` **and** `--env` together, with the argument that
`task-agent` is the only thing that knows the sandbox name at creation time. Note that both options are
create-time only: `sbx run` ignores `--publish` when re-attaching, and `--env` applies to the agent
session. Any passthrough must therefore be a pure argv addition in `lib/sandbox.sh` and must not be
remembered anywhere — architectural rule 1 still applies.

## Re-measured on sbx v0.42.1 (2026-09-10)

The decision is unchanged, and the list of options it would have to forward got *shorter*:

- **CPU and memory are kit content now.** v0.42.0 lets a kit set them in a `sandbox.resources` block,
  so a project that needs them writes them in its own `.sbx/kit/spec.yaml` and task-agent forwards
  nothing. `--cpus`/`--memory` are off the table for good; only `--publish` and `--env` are left, which
  is exactly the pair this decision says to reopen together or not at all.
- **Ports changed behaviour, in the direction of the documented workaround.** v0.42.0 is a `BREAKING`
  release for ports: `--publish` and kit-declared ports now default to `tcp4` instead of dual-stack
  `tcp`, so `http://localhost:<port>` reaches a sandbox service that listens only on IPv4 — which is
  the common case for a dev server. `sbx ports <sandbox> --publish 8080` also starts a stopped sandbox
  by itself now. The by-hand step this ADR documents therefore got more reliable, not less.
- The kit schema still has no `ports` field, and kit `environment.variables` still does not
  interpolate, so the two measurements that produced this decision stand.

## Re-measured on sbx v0.48.0 (2026-10-15)

The decision is unchanged. The licence case now has a by-hand route that needs no passthrough
([#31](https://github.com/SebastianKuehnau/agent-cli/issues/31)):

- **`sbx mount <sandbox> HOST:CTR_TARGET:ro`** bind-mounts a host file into a *running* sandbox at a
  chosen path. Measured with a dummy key: `~/.vaadin/offlineKey:/home/agent/.vaadin/offlineKey:ro`
  lands where Vaadin looks for it, is read-only for the agent, reflects a rewrite on the host, and
  survives stop/start. It does not survive the sandbox being recreated. A real Vaadin build accepting
  a real key was not measured.
- Kit `environment.variables` still does not interpolate (`${VAR}` arrives literally), and
  `sbx secret set-custom` still delivers a placeholder, so the original two measurements stand.

`task-agent` does **not** run that mount itself. It is not an option passthrough, but it would be the
first Vaadin-specific behaviour in a tool that is otherwise project-agnostic — the same boundary as
ADR 0003. It is documented in `README.md` as a step the user takes once per sandbox.

## Re-measured on sbx v0.51.0 (2026-11-07)

The decision is unchanged, and one of its premises is gone in a way that supports it
([#43](https://github.com/SebastianKuehnau/agent-cli/issues/43)):

- **A v3 kit can declare a port.** `com.docker.sandbox/port@1` with `container: 8080` was published
  on create, at a host port sbx chose (`127.0.0.1:49152`). The kit cannot pin the host side — the
  spec reserves that for the runtime's own UX — so `sbx ports <sandbox> --publish 8080` is still the
  way to get a fixed port. Either way the project expresses it, not task-agent: the kit route needs
  no passthrough at all.
- Environment variables are v3 `args` with `env:`. Their `default` is a literal in the kit file, so
  committing a secret is still the only way to put one there; interpolation of `${VAR}` in an arg
  default was not measured.

## Re-measured on sbx v0.55.0 (2026-12-07)

The decision is unchanged. Two licence premises above were wrong, and the route that does work
needs no passthrough either ([#57](https://github.com/SebastianKuehnau/agent-cli/issues/57)).

- **The offline-key mount from v0.48.0 does not work with a real key.** It was measured with a dummy
  file only. `com.vaadin:license-checker` binds an offline key to a machine ID, and `mid2` is derived
  from the home directory's path and timestamps. A sandbox's machine ID differs from the host's and
  changes on every recreate, so a host key fails the check inside a sandbox.
- **"There is no request for the proxy to rewrite" holds for the offline key only.** The `proKey` is
  validated online: the checker sends it as a `Cookie: proKey=…` header to
  `tools.vaadin.com/vaadin-license-server/licenses/pro`. `sbx secret set-custom` with
  `--header Cookie`, `--env VAADIN_PRO_KEY` and a `pro-`-prefixed placeholder delivers the key there
  without it entering the sandbox. Measured: `"result":"ok"` with the placeholder, `"notfound"` with
  a made-up key.

This is host-side setup the user does once, documented in `README.md`. `task-agent` stays out of it;
the only repository change is `tools.vaadin.com` in the Vaadin presets' runtime allowlist, which is
kit content.
