#!/usr/bin/env bats
#
# Spike: does anything in a sandbox outlive `sbx rm`? (issue #45)
#
# The kit spec changed on 2026-11-06 (docker/sandbox-kit-spec#209, BREAKING):
# `volume@1` block storage is keyed on (owner scope, sandbox name, path) and
# *survives sandbox deletion* — `sbx rm` followed by `sbx create` under the same
# name reattaches it. The spec's own config example puts that volume at
# /home/agent/.claude/projects.
#
# task-agent derives a task's sandbox name from its branch, so the same branch
# always gets the same name back. If retained storage ever covers ~/.claude:
#
#   - `--done` stops being a clean teardown: a later start of the same branch
#     inherits the old sessions, settings and plugins;
#   - transcript rule 3 in CLAUDE.md ("a recreated sandbox starts with an empty
#     projects/") no longer holds, and transcripts are rescued again;
#   - the kit-recreate warning ("the session itself cannot be resumed
#     afterwards") becomes wrong, in the harmless direction.
#
# Since sbx v0.57.0 (measured 2026-12-31) storage a kit declares does survive
# `sbx rm`; up to v0.53.0 it did not. The claude agent still puts no volume under
# ~/.claude, and neither does any kit `--init` writes, so for those `--done` is a
# clean teardown as before. A volume a user adds to their own kit is kept on
# purpose: that is what a volume is for. The tests on ~/.claude are the ones that
# matter to task-agent; if one fails, reopen #45 rather than adjust it.
#
# The third section answers the other open question from the same spec update:
# which of a task sandbox's two workspaces (the worktree, then the main
# repository's .git) the runtime-owned WORKSPACE_DIR names. Project kits use it
# in hooks, e.g. `cd "$WORKSPACE_DIR"` for a Maven warm-up.
#
# Skipped automatically when sbx is unavailable. Run explicitly with:
#
#   bats tests/spike/sandbox-volume.bats

bats_require_minimum_version 1.5.0

setup() {
  load '../helpers/common'

  if ! command -v sbx >/dev/null 2>&1; then
    skip "sbx is not installed — Docker Sandboxes required for the spike"
  fi
  if ! sbx ls >/dev/null 2>&1; then
    skip "sbx is installed but not usable (is the Docker Sandboxes daemon running?)"
  fi

  source "$AGENT_LIB/logging.sh"
  source "$AGENT_LIB/naming.sh"
  source "$AGENT_LIB/git.sh"
  source "$AGENT_LIB/agents.sh"
  source "$AGENT_LIB/sandbox.sh"

  TMP="$(make_tmpdir)"
  REPO="$TMP/spike-volume-app"
  make_repo "$REPO" >/dev/null

  KIT_DIR="$REPO/.sbx/kit"
  mkdir -p "$KIT_DIR"

  SANDBOX="agent-cli-spike-volume"
  spike_rm
  spike_rm_volumes
}

teardown() {
  spike_rm
  spike_rm_volumes
}

# spike_rm_volumes — delete what the kit's volume kept, or the next run would
# find it. Only after the sandbox is gone, which is what sbx requires.
spike_rm_volumes() {
  local volume
  for volume in $(sbx volume ls -q --sandbox "$SANDBOX" 2>/dev/null); do
    sbx volume rm --force "$volume" >/dev/null 2>&1 || true
  done
}

spike_rm() {
  sbx rm --force "$SANDBOX" >/dev/null 2>&1 || sbx rm "$SANDBOX" >/dev/null 2>&1 || true
}

# write_kit [extra capability YAML]
#
# A minimal v3 mixin. The argument is appended under `capabilities:` verbatim.
write_kit() {
  {
    cat <<'EOF'
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: mixin
displayName: agent-cli volume spike
description: Used only to measure what survives sbx rm (issue #45).
EOF
    if [[ -n "${1:-}" ]]; then
      printf 'capabilities:\n%s\n' "$1"
    fi
  } >"$KIT_DIR/spec.yaml"
}

# recreate <agent> <workspace>... — remove the sandbox and create it again under
# the same name, from the same kit and workspaces. This is exactly what
# `task-agent --done <branch>` followed by `task-agent <branch>` does.
recreate() {
  spike_rm
  sbx create --kit "$KIT_DIR" --name "$SANDBOX" "$@"
}

# in_sandbox <command>... — run a command inside the sandbox as the agent user,
# with carriage returns stripped (sbx exec may allocate a pty).
in_sandbox() {
  local out status=0
  out="$(sbx exec "$SANDBOX" "$@")" || status=$?
  printf '%s' "${out//$'\r'/}"
  return "$status"
}

# --- what task-agent relies on today: the claude agent's ~/.claude -----------

@test "the claude agent's ~/.claude/projects does not survive sbx rm and create" {
  # The invariant behind transcript rule 3 and behind --done being a clean
  # teardown, measured with the agent task-agent actually runs.
  write_kit
  sbx create --kit "$KIT_DIR" --name "$SANDBOX" claude "$REPO"

  local dir
  dir="$(in_sandbox sh -c 'printf %s "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/agent-cli-spike"')"
  in_sandbox sh -c "test ! -e '$dir/marker.jsonl'" || fail "a fresh sandbox already had $dir/marker.jsonl — storage from an earlier run was reattached"

  in_sandbox sh -c "mkdir -p '$dir' && echo kept > '$dir/marker.jsonl'"

  recreate claude "$REPO"

  in_sandbox sh -c "test ! -e '$dir/marker.jsonl'" || fail "$dir/marker.jsonl survived sbx rm — see issue #45 before changing this test"
}

@test "the claude agent mounts nothing under ~/.claude except the host's skills" {
  # Measured on v0.51.0: the only mount there is ~/.claude/skills (the host's
  # skills store). A volume on ~/.claude or below it would show up here even
  # before sbx retains it across deletion.
  write_kit
  sbx create --kit "$KIT_DIR" --name "$SANDBOX" claude "$REPO"

  # /proc/self/mountinfo field 5 is the mount point; no findmnt needed.
  run in_sandbox sh -c 'b="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
    awk -v base="$b" "\$5 == base || index(\$5, base \"/\") == 1 { print \$5 }" /proc/self/mountinfo |
      grep -vxF "$b/skills" || true'
  assert_success
  assert_equal "$output" ""
}

# --- volume@1 in a kit: characterised, not relied on --------------------------

VOLUME_PATH="/home/agent/agent-cli-spike-volume"

volume_capability() {
  cat <<EOF
  - type: com.docker.sandbox/volume@1
    config:
      path: $VOLUME_PATH
      mode: "0777"
EOF
}

@test "sbx accepts a kit declaring volume@1" {
  # If this fails, the two tests below say nothing; the output says why.
  write_kit "$(volume_capability)"
  run sbx create --kit "$KIT_DIR" --name "$SANDBOX" shell "$REPO"
  assert_success
}

@test "sbx mounts storage at a kit's volume@1 path" {
  # New in v0.53.0: up to the spec repo's TCK adapter of 2026-11-09, sbx mounted
  # nothing there and a write at the path failed. A mount alone changes nothing
  # for task-agent; the next test is the one that would.
  write_kit "$(volume_capability)"
  sbx create --kit "$KIT_DIR" --name "$SANDBOX" shell "$REPO"

  run in_sandbox awk -v p="$VOLUME_PATH" '$5 == p { print $5 }' /proc/self/mountinfo
  assert_success
  assert_equal "$output" "$VOLUME_PATH"
}

@test "a file at a kit's volume@1 path survives sbx rm, until sbx volume rm" {
  # What docker/sandbox-kit-spec#209 asks for. The README tells users how to
  # delete such storage; this checks that the command it names does so.
  write_kit "$(volume_capability)"
  sbx create --kit "$KIT_DIR" --name "$SANDBOX" shell "$REPO"
  in_sandbox sh -c "echo kept > '$VOLUME_PATH/marker'"

  recreate shell "$REPO"
  run in_sandbox cat "$VOLUME_PATH/marker"
  assert_success
  assert_equal "$output" "kept"

  spike_rm
  sbx volume rm --force $(sbx volume ls -q --sandbox "$SANDBOX")
  sbx create --kit "$KIT_DIR" --name "$SANDBOX" shell "$REPO"
  in_sandbox sh -c "test ! -e '$VOLUME_PATH/marker'" || fail "the volume was not deleted"
}

# --- which workspace WORKSPACE_DIR names ---------------------------------------

# workspace_dir_kit — an install hook that records what WORKSPACE_DIR it sees.
# Hooks are deny-by-default, so the variable is listed in `env:` — the way a
# project kit would have to ask for it. "<unset>" distinguishes absent from empty.
workspace_dir_kit() {
  write_kit "$(cat <<'EOF'
  - type: com.docker.sandbox/lifecycle@1
    config:
      install:
        - description: Record WORKSPACE_DIR
          user: "1000"
          env: [WORKSPACE_DIR]
          command: "printf %s \"${WORKSPACE_DIR-<unset>}\" > /tmp/spike-workspace-dir"
EOF
)"
}

@test "WORKSPACE_DIR in a task sandbox names the worktree, not the .git workspace" {
  local branch="feature/spike-volume" worktree="$TMP/spike-volume-app-worktrees/feature-spike-volume"
  git_quiet -C "$REPO" branch "$branch"
  mkdir -p "$(dirname "$worktree")"
  git_quiet -C "$REPO" worktree add --quiet "$worktree" "$branch"

  # The kit lives in the main checkout, as for a real task; the workspaces are
  # the ones session_start passes, in its order.
  workspace_dir_kit
  sandbox_create "$SANDBOX" "$KIT_DIR" "$worktree" "$(git_git_metadata_dir "$REPO")"

  run in_sandbox cat /tmp/spike-workspace-dir
  assert_success
  assert_equal "$output" "$worktree"
}

@test "WORKSPACE_DIR in the workbench names the main checkout" {
  workspace_dir_kit
  sandbox_create "$SANDBOX" "$KIT_DIR" "$REPO"

  run in_sandbox cat /tmp/spike-workspace-dir
  assert_success
  assert_equal "$output" "$REPO"
}
