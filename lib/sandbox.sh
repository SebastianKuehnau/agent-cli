#!/usr/bin/env bash
# Docker Sandboxes (`sbx`) interaction for agent-cli.
#
# Command construction is kept separate from command execution: the
# `sandbox_build_*_argv` functions only fill the global array AGENT_SBX_ARGV, so
# they can be unit tested element by element with no Docker involved. The two
# `sandbox_create` / `sandbox_attach` functions are the only ones that actually
# invoke sbx, and they always do so as "${AGENT_SBX_ARGV[@]}" — branch names and
# paths stay separate argv elements and are never interpolated into a shell
# string.

if [[ -n "${AGENT_SANDBOX_SH_LOADED:-}" ]]; then
  return 0
fi
AGENT_SANDBOX_SH_LOADED=1

# The agent sbx runs inside the sandbox, as sbx names it. Set from the project
# kit by sandbox_use_agent; Claude until then, and for every kit that names none.
AGENT_SBX_AGENT="claude"

# Populated by the sandbox_build_*_argv functions.
declare -a AGENT_SBX_ARGV=()

# sandbox_use_agent <name> — select the agent for the argv functions below.
sandbox_use_agent() {
  AGENT_SBX_AGENT="$(agents_sbx_ref "$1")"
}

# sandbox_require_cli
sandbox_require_cli() {
  command -v sbx >/dev/null 2>&1 ||
    die "The Docker Sandboxes CLI (sbx) is not installed or not on PATH." \
      "Install Docker Sandboxes, then run task-agent again."
}

# sandbox_exists <name>
#
# `sbx ls -q` prints one sandbox name per line, which is why agent-cli needs no
# JSON parser. Docker Sandboxes is the source of truth for sandbox existence —
# agent-cli keeps no session state of its own.
#
# The listing's exit status is checked rather than discarded, because "sbx could
# not answer" and "that sandbox is not there" are different answers and reading
# the first as the second is silently wrong: with the daemon down, `--done`
# would report success while the sandbox and its transcripts lived on. Output
# and status are captured before the output is split, so the status is not
# swallowed by a pipeline or a process substitution — the same reason
# transcripts_list captures first. stderr is deliberately not redirected: sbx's
# own message is what explains the failure, exactly as for sandbox_create.
#
# `die` is correct here: every caller tests this function directly, never inside
# a command substitution, so there is no subshell for the exit to be lost in.
sandbox_exists() {
  local name="$1" out status line
  out="$(sbx ls -q)"
  status=$?
  ((status == 0)) || sandbox_die_unreachable "$status"

  while IFS= read -r line; do
    [[ "$line" == "$name" ]] && return 0
  done <<<"$out"
  return 1
}

# sandbox_list_names
#
# Every sandbox the runtime knows about, one name per line — the same `sbx ls
# -q` sandbox_exists asks, for the caller that needs the whole set rather than
# one answer (lib/listing.sh). Kept here so `sbx` stays invoked from one module.
#
# This one returns sbx's exit status instead of dying on it: its caller reads
# the names through a command substitution, and a `die` in a subshell would only
# kill the subshell. The caller must check the status and call
# sandbox_die_unreachable itself.
sandbox_list_names() {
  sbx ls -q
}

# sandbox_die_unreachable <status>
#
# One wording for "the runtime did not answer", shared by every caller of the
# two functions above so the message cannot drift between them.
sandbox_die_unreachable() {
  die "Docker Sandboxes did not answer: 'sbx ls' exited with status $1." \
    "The sbx output above should explain why; 'sbx version' shows whether the daemon is running."
}

# Runs inside a sandbox. The answers are words rather than an exit status,
# because `sbx exec` failing must not read as an answer.
# shellcheck disable=SC2016  # expanded by the shell in the sandbox, not here.
readonly AGENT_SANDBOX_OWNER_SCRIPT='if [ -e "$1" ]; then echo task-agent:mine; else echo task-agent:foreign; fi'

# sandbox_build_owner_argv <name> <git-metadata-dir>
sandbox_build_owner_argv() {
  AGENT_SBX_ARGV=(sbx exec "$1" sh -c "$AGENT_SANDBOX_OWNER_SCRIPT" sh "$2")
}

# sandbox_is_foreign <name> <git-metadata-dir>
#
# Does this sandbox belong to another checkout? Sandbox names contain the
# project's directory name but not its path, so ~/a/app and ~/b/app derive the
# same ones: without this check `--here` in one opens the agent on the other's
# files, and `--done` in one deletes the other's sandbox.
#
# Every workspace is mounted at its host path, and every sandbox task-agent
# creates mounts the main repository's git metadata, on its own or as part of
# the main checkout. So that path exists inside exactly the sandboxes of this
# checkout. Asking the sandbox needs no JSON parser; that `sbx exec` starts a
# stopped one is accepted, since what follows starts it anyway.
#
# Only a clear "no" counts as foreign. A sandbox that cannot answer is reported
# and treated as ours: a broken sandbox must stay removable.
sandbox_is_foreign() {
  local out line
  sandbox_build_owner_argv "$1" "$2"
  out="$("${AGENT_SBX_ARGV[@]}" 2>/dev/null </dev/null)" || true

  while IFS= read -r line; do
    case "${line%$'\r'}" in
      task-agent:mine) return 1 ;;
      task-agent:foreign) return 0 ;;
    esac
  done <<<"$out"

  warning "Could not check that sandbox '$1' belongs to this checkout."
  return 1
}

# sandbox_build_create_argv <name> <kit-dir> <workspace> [extra-workspace...]
#
# The first workspace is the git worktree the agent works in. Every workspace is
# mounted inside the sandbox at the same absolute path it has on the host, which
# is what makes a *linked* worktree work: its .git file holds an absolute
# `gitdir:` path into the main repository, and that metadir's commondir points
# back again. Passing the main repository's git metadata directory as a second
# workspace makes both pointers resolve unchanged, with no rewriting.
#
# Note --clone is deliberately not used: it would run the agent on an
# in-container clone, so edits and commits would no longer be immediately
# visible on the host.
sandbox_build_create_argv() {
  local name="$1" kit_dir="$2"
  shift 2

  AGENT_SBX_ARGV=(sbx create --kit "$kit_dir" --name "$name" "$AGENT_SBX_AGENT")

  local workspace
  for workspace in "$@"; do
    AGENT_SBX_ARGV+=("$workspace")
  done
}

# sandbox_build_attach_argv <name>
#
# `sbx run --name X` re-attaches to an existing sandbox and reads the agent and
# the workspaces from that sandbox's stored spec, so the workspaces do not have
# to be repeated.
#
# The agent *is* repeated, on purpose. `sbx run --name X` alone attaches to
# whatever carries that name; naming the agent as well makes sbx verify the
# sandbox's stored agent against it ("Re-attach to an existing sandbox by name
# and verify the expected agent" — `sbx run --help`, v0.42.1). Without it a
# sandbox that happens to match the derived name — made by hand, by another
# tool, or for another agent — is silently attached to instead of refused.
# tests/spike/sandbox-attach.bats checks this against the real CLI.
sandbox_build_attach_argv() {
  AGENT_SBX_ARGV=(sbx run "$AGENT_SBX_AGENT" --name "$1")
}

# sandbox_create <name> <kit-dir> <workspace> [extra-workspace...]
sandbox_create() {
  sandbox_build_create_argv "$@"
  "${AGENT_SBX_ARGV[@]}" ||
    die "Failed to create the sandbox '$1'." \
      "The sbx output above should explain why."
}

# sandbox_attach <name>
#
# Replaces the current process so the agent owns the terminal directly.
sandbox_attach() {
  sandbox_build_attach_argv "$1"
  exec "${AGENT_SBX_ARGV[@]}"
}

# There is deliberately no `sbx kit add` wrapper here. Up to sbx v0.42.1 it
# could not re-apply the project's own kit at all:
#
#   compose: duplicate kit name "<name>" — each kit in a composition must have
#   a unique name
#
# From v0.48.0 it replaces a same-named kit, but runs the kit's install steps
# again on top of the kept container, every time: an unchanged step runs twice,
# a removed step's effects stay. A sandbox would then depend on its kit history
# rather than on the current kit, and every install step in every kit would
# have to be idempotent (issue #37, measured in tests/spike/sandbox-kit.bats).
#
# So a changed kit is applied by remove-then-create, which always yields exactly
# the current kit. What that gives up is the container state `sbx kit add`
# would keep — including the agent's session — which is why the user is asked
# first. See lib/session.sh's session_sync_kit.

# sandbox_build_remove_argv <name>
sandbox_build_remove_argv() {
  AGENT_SBX_ARGV=(sbx rm --force "$1")
}

# sandbox_remove <name>
sandbox_remove() {
  sandbox_build_remove_argv "$@"
  "${AGENT_SBX_ARGV[@]}" ||
    die "Failed to remove the sandbox '$1'." \
      "The sbx output above should explain why."
}
