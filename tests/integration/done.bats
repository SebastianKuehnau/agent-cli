#!/usr/bin/env bats
#
# End-to-end `task-agent --done <branch>` over a real git repository and a
# fake `sbx`. Mirrors session.bats' setup so a session can be started and then
# torn down within the same test.

bats_require_minimum_version 1.5.0

setup() {
  load '../helpers/common'

  TMP="$(make_tmpdir)"
  REPO="$TMP/my-app"
  make_repo "$REPO" >/dev/null

  mkdir -p "$REPO/.sbx/kit"
  printf '# syntax=docker/sandbox-kit:3\nschemaVersion: "3"\nkind: mixin\n' >"$REPO/.sbx/kit/spec.yaml"

  make_fake_sbx "$TMP/fake"

  # Keep the transcript rescue inside the fixture. Without this the suite would
  # write into the developer's real ~/.claude/projects.
  CLAUDE_CONFIG_DIR="$TMP/claude"
  export CLAUDE_CONFIG_DIR
}

task() {
  run --separate-stderr bash -c \
    "cd '$REPO' && '$TASK_AGENT' $(printf '%q ' "$@")"
}

expected_worktree() {
  bash -c "source '$AGENT_LIB/naming.sh'
    source '$AGENT_LIB/worktree.sh'
    worktree_path '$REPO' '$1'"
}

expected_sandbox() {
  bash -c "source '$AGENT_LIB/naming.sh'
    naming_sandbox_name \"\$(naming_project_id '$REPO')\" '$1'"
}

# sbx_subcommands — the sbx subcommands invoked, in order, one per line.
sbx_subcommands() {
  grep -E '^arg:(create|rm|run|ls|kit|exec|cp)$' "$FAKE_SBX_DIR/calls.log" || true
}

# --- removal ------------------------------------------------------------

@test "--done removes an existing worktree and sandbox, keeps the branch" {
  task feature/new-crud
  assert_success

  local wt
  wt="$(expected_worktree feature/new-crud)"
  [[ -d "$wt" ]] || fail "worktree was not created: $wt"

  task --done feature/new-crud
  assert_success
  [[ "$stderr" == *"Removing sandbox"* ]] || fail "sandbox removal not reported: $stderr"
  [[ "$stderr" == *"Removing worktree"* ]] || fail "worktree removal not reported: $stderr"
  [[ "$stderr" == *"was kept"* ]] || fail "branch-kept message missing: $stderr"

  [[ ! -e "$wt" ]] || fail "worktree still exists: $wt"
  run git -C "$REPO" worktree list --porcelain
  assert_success
  assert_output_not_contains "$wt"

  run cat "$FAKE_SBX_DIR/sandboxes"
  assert_output_not_contains "agent-my-app-feature-new-crud"

  # The branch itself is untouched.
  run git -C "$REPO" show-ref --verify --quiet refs/heads/feature/new-crud
  assert_success
}

@test "--done drops the applied-kit record" {
  # A record left behind would claim a later sandbox of the same name already
  # has this kit, and the kit would silently never be applied to it.
  task feature/new-crud
  assert_success
  local record="$REPO/.git/agent-cli/kit/$(expected_sandbox feature/new-crud)"
  assert_file_exists "$record"

  task --done feature/new-crud
  assert_success
  assert_file_not_exists "$record"
}

@test "a sandbox recreated after --done gets the current kit" {
  task feature/new-crud
  assert_success
  task --done feature/new-crud
  assert_success

  # Recreated from the kit as it is now, and recorded as such — so the next run
  # neither re-applies it nor skips a later change.
  task feature/new-crud
  assert_success
  assert_equal "$(fake_sbx_kit_call_count)" "0"
  assert_file_exists "$REPO/.git/agent-cli/kit/$(expected_sandbox feature/new-crud)"
}

@test "--done removes an orphaned kit record when no sandbox is left" {
  task feature/new-crud
  assert_success
  local record="$REPO/.git/agent-cli/kit/$(expected_sandbox feature/new-crud)"

  # The sandbox is gone from sbx's point of view, but the record is still there.
  : >"$FAKE_SBX_DIR/sandboxes"

  task --done feature/new-crud
  assert_success
  [[ "$stderr" == *"No sandbox found"* ]] || fail "unexpected stderr: $stderr"
  assert_file_not_exists "$record"
}

@test "--done is a no-op with an informative message when nothing exists" {
  task --done feature/never-started
  assert_success
  [[ "$stderr" == *"No sandbox found"* ]] || fail "unexpected stderr: $stderr"
  [[ "$stderr" == *"No worktree found"* ]] || fail "unexpected stderr: $stderr"
}

@test "--done stops instead of reporting success when the runtime is unreachable" {
  # The worst shape of reading a failed listing as "not there": --done would
  # skip the rescue and the removal, remove the worktree, and still end with
  # "Branch ... was kept" while the sandbox and its transcripts lived on.
  task feature/new-crud
  assert_success

  local wt
  wt="$(expected_worktree feature/new-crud)"

  run --separate-stderr env FAKE_SBX_LS_EXIT=1 bash -c \
    "cd '$REPO' && '$TASK_AGENT' --done feature/new-crud"
  assert_failure
  [[ "$stderr" == *"did not answer"* ]] || fail "unexpected stderr: $stderr"
  [[ "$stderr" != *"No sandbox found"* ]] || fail "read the failure as absence: $stderr"
  [[ "$stderr" != *"was kept"* ]] || fail "claimed the task was torn down: $stderr"

  # Nothing was torn down, so both sides are still there to try again with.
  assert_file_exists "$wt/README.md"
  run cat "$FAKE_SBX_DIR/sandboxes"
  assert_output_contains "agent-my-app-feature-new-crud"
}

@test "--done removes an orphaned sandbox even if the worktree is already gone" {
  task feature/new-crud
  assert_success

  local wt
  wt="$(expected_worktree feature/new-crud)"
  git -C "$REPO" worktree remove "$wt"

  task --done feature/new-crud
  assert_success
  [[ "$stderr" == *"Removing sandbox"* ]] || fail "sandbox not cleaned up: $stderr"
  [[ "$stderr" == *"No worktree found"* ]] || fail "unexpected stderr: $stderr"

  run cat "$FAKE_SBX_DIR/sandboxes"
  assert_output_not_contains "agent-my-app-feature-new-crud"
}

# --- safety ---------------------------------------------------------------

@test "--done refuses to remove a dirty worktree, and leaves it in place" {
  task feature/new-crud
  assert_success

  local wt
  wt="$(expected_worktree feature/new-crud)"
  printf 'uncommitted\n' >"$wt/dirty.txt"

  task --done feature/new-crud
  assert_failure
  [[ "$stderr" == *"Failed to remove the worktree"* ]] || fail "unexpected stderr: $stderr"

  [[ -d "$wt" ]] || fail "worktree was removed despite being dirty: $wt"
  assert_file_exists "$wt/dirty.txt"

  # The sandbox was still cleaned up — removal is independent per resource.
  run cat "$FAKE_SBX_DIR/sandboxes"
  assert_output_not_contains "agent-my-app-feature-new-crud"
}

@test "unpushed commits alone do not block --done, because the branch is kept" {
  task feature/new-crud
  assert_success

  local wt
  wt="$(expected_worktree feature/new-crud)"
  add_commit "$wt" only-local.txt "local only, never pushed"

  task --done feature/new-crud
  assert_success

  [[ ! -e "$wt" ]] || fail "worktree still exists: $wt"
  run git -C "$REPO" cat-file -e feature/new-crud:only-local.txt
  assert_success
}

# --- validation -------------------------------------------------------------

@test "--done validates the branch name before touching anything" {
  task --done 'feature/x..y'
  assert_failure
  [[ "$stderr" == *"Invalid branch name"* ]] || fail "unexpected stderr: $stderr"
}

@test "--done outside a git repository fails" {
  local outside="$TMP/not-a-repo"
  mkdir -p "$outside"
  run --separate-stderr bash -c "cd '$outside' && '$TASK_AGENT' --done feature/x"
  assert_failure
  [[ "$stderr" == *"Not inside a git repository"* ]] ||
    fail "unexpected stderr: $stderr"
}

# --- transcript rescue ------------------------------------------------------

@test "--done rescues the agent's transcripts before removing the sandbox" {
  task feature/new-crud
  assert_success
  : >"$FAKE_SBX_DIR/calls.log"
  fake_sbx_add_transcript "/home/agent/.claude/projects/-wt-feature-new-crud/abc.jsonl"

  task --done feature/new-crud
  assert_success

  # Listed and copied while the sandbox still existed, and only then removed.
  # If this ever reorders, the transcripts are gone before anyone reads them.
  assert_equal "$(sbx_subcommands)" "arg:ls
arg:exec
arg:cp
arg:rm"

  assert_file_exists "$CLAUDE_CONFIG_DIR/projects/-wt-feature-new-crud/abc.jsonl"
  [[ "$stderr" == *"Rescued"* ]] || fail "rescue not reported: $stderr"
}

@test "a failing rescue still tears the task down" {
  # A broken rescue must never be able to leave an undeletable sandbox behind.
  task feature/new-crud
  assert_success
  fake_sbx_add_transcript "/home/agent/.claude/projects/-wt-feature-new-crud/abc.jsonl"

  local wt
  wt="$(expected_worktree feature/new-crud)"

  FAKE_SBX_CP_EXIT=1 task --done feature/new-crud
  assert_success
  [[ "$stderr" == *"Could not rescue"* ]] || fail "failure not reported: $stderr"

  [[ ! -e "$wt" ]] || fail "worktree still exists: $wt"
  run cat "$FAKE_SBX_DIR/sandboxes"
  assert_output_not_contains "agent-my-app-feature-new-crud"
}

@test "a sandbox that cannot be listed still gets removed" {
  task feature/new-crud
  assert_success

  FAKE_SBX_EXEC_EXIT=1 task --done feature/new-crud
  assert_success
  [[ "$stderr" == *"Could not list the agent transcripts"* ]] ||
    fail "failure not reported: $stderr"

  run cat "$FAKE_SBX_DIR/sandboxes"
  assert_output_not_contains "agent-my-app-feature-new-crud"
}

@test "TASK_AGENT_RESCUE_TRANSCRIPTS=no skips the rescue entirely" {
  task feature/new-crud
  assert_success
  : >"$FAKE_SBX_DIR/calls.log"
  fake_sbx_add_transcript "/home/agent/.claude/projects/-wt-feature-new-crud/abc.jsonl"

  export TASK_AGENT_RESCUE_TRANSCRIPTS=no
  task --done feature/new-crud
  unset TASK_AGENT_RESCUE_TRANSCRIPTS
  assert_success

  assert_equal "$(sbx_subcommands)" "arg:ls
arg:rm"
  assert_file_not_exists "$CLAUDE_CONFIG_DIR/projects/-wt-feature-new-crud/abc.jsonl"
}

@test "an invalid TASK_AGENT_RESCUE_TRANSCRIPTS fails before anything is removed" {
  # Fail fast: a typo costs a re-run, never a half-torn-down task.
  task feature/new-crud
  assert_success

  local wt
  wt="$(expected_worktree feature/new-crud)"

  export TASK_AGENT_RESCUE_TRANSCRIPTS=0
  task --done feature/new-crud
  unset TASK_AGENT_RESCUE_TRANSCRIPTS
  assert_failure
  [[ "$stderr" == *"Invalid TASK_AGENT_RESCUE_TRANSCRIPTS"* ]] ||
    fail "unexpected stderr: $stderr"

  [[ -d "$wt" ]] || fail "worktree was removed despite the invalid setting: $wt"
  run cat "$FAKE_SBX_DIR/sandboxes"
  assert_output_contains "agent-my-app-feature-new-crud"
}

# --- --force (issue #23) ----------------------------------------------------
#
# A modified *tracked* file is the dirt these tests rely on: unlike an untracked
# file it cannot be hidden by the developer's global gitignore, so what git
# refuses here does not depend on whose machine the suite runs on.

@test "--done refuses a worktree with uncommitted changes and keeps it" {
  task feature/new-crud
  assert_success

  local wt
  wt="$(expected_worktree feature/new-crud)"
  printf 'edited by the agent\n' >"$wt/README.md"

  task --done feature/new-crud
  assert_failure
  [[ -d "$wt" ]] || fail "worktree was removed despite uncommitted changes: $wt"
  [[ "$stderr" == *"uncommitted or untracked changes"* ]] ||
    fail "unexpected stderr: $stderr"
}

@test "the refusal points at --done --force, not at raw git" {
  task feature/new-crud
  assert_success

  local wt
  wt="$(expected_worktree feature/new-crud)"
  printf 'edited by the agent\n' >"$wt/README.md"

  task --done feature/new-crud
  assert_failure
  [[ "$stderr" == *"task-agent --done <branch> --force"* ]] ||
    fail "the hint should name task-agent's own flag: $stderr"
}

@test "--done --force removes a worktree with uncommitted changes" {
  task feature/new-crud
  assert_success

  local wt
  wt="$(expected_worktree feature/new-crud)"
  printf 'edited by the agent\n' >"$wt/README.md"

  task --done feature/new-crud --force
  assert_success
  assert_file_not_exists "$wt"
}

@test "--done --force removes a worktree with untracked files" {
  task feature/new-crud
  assert_success

  local wt
  wt="$(expected_worktree feature/new-crud)"
  printf 'scratch\n' >"$wt/untracked-agent-file.txt"

  task --done feature/new-crud --force
  assert_success
  assert_file_not_exists "$wt"
}

@test "--done --force still keeps the branch" {
  # --force is about the worktree's files only. Commits stay reachable through
  # the branch ref, which task-agent never deletes.
  task feature/new-crud
  assert_success

  local wt
  wt="$(expected_worktree feature/new-crud)"
  printf 'work in progress\n' >"$wt/notes.md"
  git_quiet -C "$wt" add notes.md
  git_quiet -C "$wt" commit --quiet -m "committed in the worktree"
  local sha
  sha="$(git -C "$wt" rev-parse HEAD)"
  printf 'and then some uncommitted edit\n' >"$wt/README.md"

  task --done feature/new-crud --force
  assert_success

  run git -C "$REPO" show-ref --verify --quiet refs/heads/feature/new-crud
  assert_success
  assert_equal "$(git -C "$REPO" rev-parse refs/heads/feature/new-crud)" "$sha"
}

@test "--done --force reports that changes are being discarded" {
  task feature/new-crud
  assert_success

  local wt
  wt="$(expected_worktree feature/new-crud)"
  printf 'edited by the agent\n' >"$wt/README.md"

  task --done feature/new-crud --force
  assert_success
  [[ "$stderr" == *"Discarding any uncommitted and untracked changes"* ]] ||
    fail "the loss was not reported: $stderr"
}

@test "--done --force still rescues transcripts before removing the sandbox" {
  # --force changes how the worktree is removed and nothing else; the sandbox
  # path, transcript rescue included, is untouched by it.
  task feature/new-crud
  assert_success
  fake_sbx_add_transcript "/home/agent/.claude/projects/-wt-feature-new-crud/abc.jsonl"

  local wt
  wt="$(expected_worktree feature/new-crud)"
  printf 'edited by the agent\n' >"$wt/README.md"

  task --done feature/new-crud --force
  assert_success
  assert_file_exists "$CLAUDE_CONFIG_DIR/projects/-wt-feature-new-crud/abc.jsonl"
}

@test "--done --force works when only the sandbox is left" {
  # The two removals stay independent: --force must not make a missing worktree
  # an error.
  task feature/new-crud
  assert_success

  local wt
  wt="$(expected_worktree feature/new-crud)"
  git_quiet -C "$REPO" worktree remove --force "$wt"

  task --done feature/new-crud --force
  assert_success
  run cat "$FAKE_SBX_DIR/sandboxes"
  assert_output_not_contains "agent-my-app-feature-new-crud"
}

# --- the main checkout (issue #36) ------------------------------------------

@test "--done for the main checkout's branch removes nothing when there is no sandbox" {
  git_quiet -C "$REPO" checkout --quiet -b feature/here
  printf 'wip\n' >"$REPO/wip.txt"

  task --done feature/here
  assert_success
  [[ "$stderr" == *"main checkout"* ]] || fail "main checkout not named: $stderr"
  assert_equal "$(fake_sbx_subcommand_call_count rm)" "0"
  assert_file_exists "$REPO/wip.txt"
  run git -C "$REPO" branch --show-current
  assert_equal "$output" "feature/here"
}

@test "--done removes a legacy task sandbox on the main checkout, never the checkout" {
  # A task-agent from before issue #36 could put a task on the main checkout.
  git_quiet -C "$REPO" checkout --quiet -b feature/here
  fake_sbx_add_sandbox "$(expected_sandbox feature/here)"
  printf 'wip\n' >"$REPO/wip.txt"

  task --done feature/here
  assert_success
  [[ "$stderr" == *"--done --here"* ]] || fail "workbench hint missing: $stderr"

  run cat "$FAKE_SBX_DIR/sandboxes"
  assert_equal "$output" ""
  # Rescued before removal.
  run sbx_subcommands
  [[ "$output" == *"arg:exec"*"arg:rm"* ]] || fail "not rescued before removal: $output"
  assert_file_exists "$REPO/wip.txt"
  run git -C "$REPO" branch --show-current
  assert_equal "$output" "feature/here"
}

@test "--done --force for the main checkout's branch is refused before removing anything" {
  git_quiet -C "$REPO" checkout --quiet -b feature/here
  fake_sbx_add_sandbox "$(expected_sandbox feature/here)"

  task --done feature/here --force
  assert_failure
  [[ "$stderr" == *"main checkout"* ]] || fail "unexpected stderr: $stderr"
  assert_equal "$(fake_sbx_subcommand_call_count rm)" "0"
}

# --- --done --fork -----------------------------------------------------------

@test "--done <branch> --fork removes the fork's worktree and sandbox, keeps the branches" {
  git_quiet -C "$REPO" branch feature/base
  task feature/base --fork
  assert_success
  [[ -d "$(expected_worktree feature/base-fork)" ]] || fail "fork not created"

  task --done feature/base --fork
  assert_success

  [[ ! -d "$(expected_worktree feature/base-fork)" ]] || fail "fork worktree left behind"
  run cat "$FAKE_SBX_DIR/sandboxes"
  assert_equal "$output" ""
  run git -C "$REPO" show-ref --verify --quiet refs/heads/feature/base-fork
  assert_success
  run git -C "$REPO" show-ref --verify --quiet refs/heads/feature/base
  assert_success
}

@test "--done <branch>-fork works without --fork" {
  git_quiet -C "$REPO" branch feature/base
  task feature/base --fork
  assert_success
  task --done feature/base-fork
  assert_success
  [[ ! -d "$(expected_worktree feature/base-fork)" ]] || fail "fork worktree left behind"
}

@test "--done <branch> --fork --force discards the fork's uncommitted changes" {
  git_quiet -C "$REPO" branch feature/base
  task feature/base --fork
  assert_success
  printf 'scratch\n' >"$(expected_worktree feature/base-fork)/scratch.txt"

  task --done feature/base --fork --force
  assert_success
  [[ ! -d "$(expected_worktree feature/base-fork)" ]] || fail "fork worktree left behind"
}

# --- a sandbox of another checkout with the same directory name --------------

@test "--done keeps another checkout's sandbox but removes its own worktree" {
  task feature/new-crud
  assert_success
  echo task-agent:foreign >"$FAKE_SBX_DIR/owner"

  task --done feature/new-crud
  assert_success
  [[ "$stderr" == *"belongs to another checkout"* ]] || fail "not reported: $stderr"
  assert_equal "$(fake_sbx_subcommand_call_count rm)" "0"
  assert_equal "$(fake_sbx_subcommand_call_count cp)" "0"
  [[ ! -e "$(expected_worktree feature/new-crud)" ]] || fail "the worktree is still there"
}

@test "--done still removes a sandbox that cannot say whose it is" {
  task feature/new-crud
  : >"$FAKE_SBX_DIR/owner"
  task --done feature/new-crud
  assert_success
  [[ "$stderr" == *"Could not check"* ]] || fail "not reported: $stderr"
  assert_equal "$(fake_sbx_subcommand_call_count rm)" "1"
}
