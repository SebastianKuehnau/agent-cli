#!/usr/bin/env bats
#
# Tests for `task-agent --init`.
#
# The download URL is redirected to a local file:// URL, which curl handles
# natively, so these tests need no network and never touch GitHub. A separate
# opt-in test at the bottom exercises the real URL.

bats_require_minimum_version 1.5.0

setup() {
  load '../helpers/common'

  TMP="$(make_tmpdir)"
  REPO="$TMP/my-app"
  make_repo "$REPO" >/dev/null

  FIXTURE="$TMP/spec.yaml"
  cat >"$FIXTURE" <<'EOF'
# syntax=docker/sandbox-kit:3
schemaVersion: "3"
kind: mixin
displayName: my-project
EOF
}

# init_in <dir> — run `task-agent --init` from <dir> with the fixture URL.
init_in() {
  run --separate-stderr env \
    TASK_AGENT_KIT_URL="file://$FIXTURE" \
    bash -c "cd '$1' && '$TASK_AGENT' --init"
}

# init_with_url <dir> <url>
init_with_url() {
  run --separate-stderr env \
    TASK_AGENT_KIT_URL="$2" \
    bash -c "cd '$1' && '$TASK_AGENT' --init"
}

# --- happy path -------------------------------------------------------------

@test "a fresh project gets .sbx/kit/spec.yaml" {
  init_in "$REPO"
  assert_success
  assert_file_exists "$REPO/.sbx/kit/spec.yaml"
}

@test "the downloaded content lands byte-for-byte at the exact target" {
  init_in "$REPO"
  assert_success
  run diff "$FIXTURE" "$REPO/.sbx/kit/spec.yaml"
  assert_success
}

@test "missing .sbx and .sbx/kit directories are created" {
  assert_file_not_exists "$REPO/.sbx"
  init_in "$REPO"
  assert_success
  [[ -d "$REPO/.sbx/kit" ]] || fail ".sbx/kit was not created"
}

@test "--init works from a subdirectory and writes to the main repo root" {
  mkdir -p "$REPO/src/main/java"
  init_in "$REPO/src/main/java"
  assert_success
  assert_file_exists "$REPO/.sbx/kit/spec.yaml"
  assert_file_not_exists "$REPO/src/main/java/.sbx"
}

@test "--init from a linked worktree writes to the main repository" {
  git_quiet -C "$REPO" branch feature/x
  git_quiet -C "$REPO" worktree add --quiet "$TMP/wt" feature/x

  init_in "$TMP/wt"
  assert_success
  assert_file_exists "$REPO/.sbx/kit/spec.yaml"
  assert_file_not_exists "$TMP/wt/.sbx/kit/spec.yaml"
}

@test "--init works when the repository path contains spaces" {
  local spacey="$TMP/my project with spaces"
  make_repo "$spacey" >/dev/null
  init_in "$spacey"
  assert_success
  assert_file_exists "$spacey/.sbx/kit/spec.yaml"
}

@test "--init leaves no temporary files behind" {
  init_in "$REPO"
  assert_success
  local leftovers
  leftovers="$(find "$REPO/.sbx/kit" -name '.spec.yaml.*' | wc -l | tr -d ' ')"
  assert_equal "$leftovers" "0"
}

# --- scope: --init touches nothing else -------------------------------------

@test "--init does not modify .gitignore, stage, or commit" {
  local head_before
  head_before="$(git -C "$REPO" rev-parse HEAD)"

  init_in "$REPO"
  assert_success

  assert_file_not_exists "$REPO/.gitignore"
  assert_equal "$(git -C "$REPO" rev-parse HEAD)" "$head_before"

  # Nothing staged: the new file is untracked, not in the index.
  run git -C "$REPO" diff --cached --name-only
  assert_success
  assert_equal "$output" ""

  # And the only change in the tree is the kit itself. core.excludesFile is
  # neutralised so the assertion does not depend on the developer's global
  # gitignore (which may well list .sbx).
  run git -C "$REPO" -c core.excludesFile=/dev/null status --porcelain
  assert_success
  assert_equal "$output" "?? .sbx/"
}

@test "--init creates no Claude config, task directories or extra files" {
  init_in "$REPO"
  assert_success

  assert_file_not_exists "$REPO/.claude"
  assert_file_not_exists "$REPO/CLAUDE.md"
  assert_file_not_exists "$REPO/tasks"
  assert_file_not_exists "$REPO/.mcp.json"
  assert_file_not_exists "$REPO/.devcontainer"

  # .sbx contains exactly one file.
  local count
  count="$(find "$REPO/.sbx" -type f | wc -l | tr -d ' ')"
  assert_equal "$count" "1"
}

# --- refusal ----------------------------------------------------------------

@test "an existing spec.yaml is refused and never overwritten" {
  mkdir -p "$REPO/.sbx/kit"
  printf 'my own edits\n' >"$REPO/.sbx/kit/spec.yaml"

  init_in "$REPO"
  assert_failure
  [[ "$stderr" == *"already exists at .sbx/kit/spec.yaml"* ]] ||
    fail "unexpected stderr: $stderr"
  assert_equal "$(cat "$REPO/.sbx/kit/spec.yaml")" "my own edits"
}

@test "--init outside a git repository fails" {
  local outside="$TMP/not-a-repo"
  mkdir -p "$outside"
  init_in "$outside"
  assert_failure
  [[ "$stderr" == *"Not inside a git repository"* ]] ||
    fail "unexpected stderr: $stderr"
}

# --- atomicity --------------------------------------------------------------

@test "a failed download leaves no spec.yaml behind" {
  init_with_url "$REPO" "file://$TMP/does-not-exist.yaml"
  assert_failure
  assert_file_not_exists "$REPO/.sbx/kit/spec.yaml"
  [[ "$stderr" == *"Failed to download"* ]] || fail "unexpected stderr: $stderr"
}

@test "a failed download leaves no temporary file behind" {
  init_with_url "$REPO" "file://$TMP/does-not-exist.yaml"
  assert_failure
  local leftovers
  leftovers="$(find "$REPO/.sbx/kit" -name '.spec.yaml.*' 2>/dev/null | wc -l | tr -d ' ')"
  assert_equal "$leftovers" "0"
}

@test "an empty download leaves no spec.yaml behind" {
  : >"$TMP/empty.yaml"
  init_with_url "$REPO" "file://$TMP/empty.yaml"
  assert_failure
  assert_file_not_exists "$REPO/.sbx/kit/spec.yaml"
  [[ "$stderr" == *"empty"* ]] || fail "unexpected stderr: $stderr"
}

@test "a failed download does not clobber an unrelated pre-existing kit dir" {
  mkdir -p "$REPO/.sbx/kit"
  printf 'notes\n' >"$REPO/.sbx/kit/README.md"

  init_with_url "$REPO" "file://$TMP/does-not-exist.yaml"
  assert_failure
  assert_file_exists "$REPO/.sbx/kit/README.md"
}

# --- scaffold_require_kit ---------------------------------------------------

@test "scaffold_require_kit fails with an actionable message when the kit is missing" {
  run --separate-stderr bash -c "
    source '$AGENT_LIB/logging.sh'
    source '$AGENT_LIB/scaffold.sh'
    scaffold_require_kit '$REPO'
  "
  assert_failure
  [[ "$stderr" == *"No Sandbox Kit found at .sbx/kit/spec.yaml"* ]] ||
    fail "unexpected stderr: $stderr"
  [[ "$stderr" == *"task-agent --init"* ]] ||
    fail "error message lacks the --init hint: $stderr"
}

@test "scaffold_require_kit succeeds once the kit exists" {
  init_in "$REPO"
  assert_success
  run bash -c "
    source '$AGENT_LIB/logging.sh'
    source '$AGENT_LIB/scaffold.sh'
    scaffold_require_kit '$REPO'
  "
  assert_success
}

# --- presets and selections --------------------------------------------------
#
# TASK_AGENT_PRESET_BASE_URL points at this checkout, which is laid out the way
# the publishing repository is — it is that repository — so --init is exercised
# with the shipped template and without network. TASK_AGENT_KIT_URL must be
# unset for these: it deliberately wins over any argument.

# init_kit <dir> [argument...] — run --init against this checkout's presets/.
init_kit() {
  local dir="$1"
  shift
  run --separate-stderr env \
    -u TASK_AGENT_KIT_URL \
    TASK_AGENT_PRESET_BASE_URL="${BASE:-file://$AGENT_REPO_ROOT}" \
    bash -c "cd '$dir' && '$TASK_AGENT' --init $*"
}

# made_from <selection> — assert which selection the project's kit came from.
made_from() {
  grep -qF "task-agent --init $1\`" "$REPO/.sbx/kit/spec.yaml" ||
    fail "expected a kit made from '$1', got: $(grep -F -- '--init' "$REPO/.sbx/kit/spec.yaml")"
}

@test "--init without an argument and without a terminal creates the generic preset" {
  init_kit "$REPO"
  assert_success
  made_from temurin25
  [[ "$stderr" == *"No terminal to ask at"* ]] || fail "unexpected stderr: $stderr"
}

@test "each preset is a short name for a selection" {
  local pair
  for pair in generic=temurin25 vaadin=jbr25-vaadin-playwright \
    vaadin-claude=jbr25-vaadin-playwright-skills-statusline; do
    rm -rf "$REPO/.sbx"
    init_kit "$REPO" "${pair%%=*}"
    assert_success
    made_from "${pair#*=}"
  done
}

@test "--init takes a selection" {
  init_kit "$REPO" codex-temurin21-vaadin
  assert_success
  made_from codex-temurin21-vaadin
  grep -q '^# task-agent: agent=codex$' "$REPO/.sbx/kit/spec.yaml" ||
    fail "the kit does not name its agent"
}

@test "--init prints the selection that creates the same kit again" {
  init_kit "$REPO" vaadin
  assert_success
  [[ "$stderr" == *"task-agent --init jbr25-vaadin-playwright"* ]] ||
    fail "unexpected stderr: $stderr"
}

@test "an unknown preset fails, names the known ones, and creates nothing" {
  init_kit "$REPO" nosuchpreset
  assert_failure
  [[ "$stderr" == *"Unknown preset: nosuchpreset"* ]] ||
    fail "unexpected stderr: $stderr"
  [[ "$stderr" == *"generic"* && "$stderr" == *"vaadin"* &&
    "$stderr" == *"vaadin-claude"* ]] ||
    fail "error does not list the available presets: $stderr"
  assert_file_not_exists "$REPO/.sbx"
}

@test "a wrong selection fails before anything is downloaded or created" {
  BASE="file://$TMP/nowhere"
  local arg
  for arg in jbr25-nosuch codex-vaadin codex-jbr25-statusline gemini-jbr25; do
    init_kit "$REPO" "$arg"
    assert_failure
    [[ "$stderr" != *"Downloading"* ]] || fail "'$arg' got as far as: $stderr"
    assert_file_not_exists "$REPO/.sbx"
  done
}

@test "a JDK that is not in the catalogue fails and lists the ones that are" {
  init_kit "$REPO" jbr8
  assert_failure
  [[ "$stderr" == *"Unknown JDK: jbr8"* && "$stderr" == *"temurin8"* ]] ||
    fail "unexpected stderr: $stderr"
  assert_file_not_exists "$REPO/.sbx"
}

@test "an unreachable template creates nothing" {
  BASE="file://$TMP/nowhere"
  init_kit "$REPO" jbr25
  assert_failure
  [[ "$stderr" == *"Failed to download"* ]] || fail "unexpected stderr: $stderr"
  assert_file_not_exists "$REPO/.sbx"
}

@test "a template of a newer format creates nothing and asks for --update" {
  mkdir -p "$TMP/base/presets/template"
  cp "$AGENT_REPO_ROOT/presets/java-versions.conf" "$TMP/base/presets/"
  printf '# @format 999\n' >"$TMP/base/presets/template/spec.yaml"
  BASE="file://$TMP/base"
  init_kit "$REPO" jbr25
  assert_failure
  [[ "$stderr" == *"task-agent --update"* ]] || fail "unexpected stderr: $stderr"
  assert_file_not_exists "$REPO/.sbx"
}

@test "a failed --init leaves an already-present kit directory untouched" {
  mkdir -p "$REPO/.sbx/kit"
  printf 'notes\n' >"$REPO/.sbx/kit/README.md"
  init_kit "$REPO" nosuchpreset
  assert_failure
  assert_equal "$(ls -A "$REPO/.sbx/kit")" "README.md"
}

@test "--init leaves only spec.yaml in the kit, and nothing in the temporary directory" {
  mkdir -p "$TMP/tmp"
  TMPDIR="$TMP/tmp" init_kit "$REPO" vaadin
  assert_success
  assert_equal "$(ls -A "$REPO/.sbx/kit")" "spec.yaml"
  assert_equal "$(ls -A "$TMP/tmp")" ""
}

@test "the project's name is used, slugified" {
  local spacey="$TMP/My Vaadin App"
  make_repo "$spacey" >/dev/null
  init_kit "$spacey" vaadin
  assert_success
  grep -q '^displayName: my-vaadin-app dev environment$' "$spacey/.sbx/kit/spec.yaml" ||
    fail "unexpected name: $(grep displayName "$spacey/.sbx/kit/spec.yaml")"
}

# --- the __PROJECT__ placeholder in a spec of one's own ----------------------

@test "__PROJECT__ is replaced everywhere in a TASK_AGENT_KIT_URL spec" {
  printf 'displayName: __PROJECT__ env\ndescription: __PROJECT__ kit\n' >"$FIXTURE"
  init_in "$REPO"
  assert_success
  assert_equal "$(cat "$REPO/.sbx/kit/spec.yaml")" \
    $'displayName: my-app env\ndescription: my-app kit'
}

# --- precedence and interaction ---------------------------------------------

@test "TASK_AGENT_KIT_URL wins over an argument, and says which one it ignores" {
  run --separate-stderr env \
    TASK_AGENT_KIT_URL="file://$FIXTURE" \
    bash -c "cd '$REPO' && '$TASK_AGENT' --init vaadin"
  assert_success
  [[ "$stderr" == *"ignoring 'vaadin'"* ]] || fail "unexpected stderr: $stderr"
  run diff "$FIXTURE" "$REPO/.sbx/kit/spec.yaml"
  assert_success
}

@test "TASK_AGENT_KIT_URL without an argument warns about nothing" {
  init_in "$REPO"
  assert_success
  [[ "$stderr" != *"ignoring"* ]] || fail "unexpected warning: $stderr"
}

@test "--base is still rejected when a preset is given" {
  init_kit "$REPO" "vaadin --base main"
  assert_failure
  [[ "$stderr" == *"--base is not valid with --init"* ]] ||
    fail "unexpected stderr: $stderr"
}

@test "two presets are rejected" {
  init_kit "$REPO" "generic vaadin"
  assert_failure
  [[ "$stderr" == *"Unexpected extra argument"* ]] ||
    fail "unexpected stderr: $stderr"
}

@test "only a kit with Vaadin points at the licence section of the README" {
  init_kit "$REPO" vaadin
  [[ "$stderr" == *"licence"* && "$stderr" == *"README"* ]] ||
    fail "no licence pointer: $stderr"
  rm -rf "$REPO/.sbx"
  init_kit "$REPO" generic
  [[ "$stderr" != *"licence"* ]] || fail "unexpected licence note: $stderr"
}

@test "--init says how to sign the selected agent in" {
  init_kit "$REPO" codex-temurin25
  [[ "$stderr" == *"sbx secret set openai"* ]] || fail "unexpected stderr: $stderr"
  rm -rf "$REPO/.sbx"
  init_kit "$REPO" copilot-temurin25
  [[ "$stderr" == *"sbx secret set github"* ]] || fail "unexpected stderr: $stderr"
  rm -rf "$REPO/.sbx"
  init_kit "$REPO" antigravity-temurin25
  [[ "$stderr" == *"sbx secret set google"* ]] || fail "unexpected stderr: $stderr"
}

# --- the frozen presets -----------------------------------------------------
#
# task-agent up to v0.10.0 downloads presets/<name>/spec.yaml from the default
# branch. Nothing in this version reads those files, so deleting or changing one
# breaks --init only for others, where no other test would notice.

@test "the presets older versions download are still there, unchanged" {
  local root="$AGENT_REPO_ROOT/presets"
  assert_equal "$(cat "$root/generic/spec.yaml" "$root/vaadin/spec.yaml" \
    "$root/vaadin-claude/spec.yaml" | cksum)" "4229416490 22215"
}

@test "the Codex login hint does not replace a stored API key unasked" {
  # `sbx secret set openai --oauth` overwrites the key that apps in every
  # sandbox use for api.openai.com.
  init_kit "$REPO" codex-temurin25
  assert_success
  local all="$stderr"
  [[ "$all" == *"sbx secret set openai"* ]] || fail "no login hint: $all"
  [[ "$all" != *"openai --oauth"* ]] || fail "suggests OAuth as the default: $all"
  [[ "$all" == *"replaces the API key"* ]] || fail "no warning about --oauth: $all"
}

@test "the preset base URL points at this repository" {
  run bash -c "
    source '$AGENT_LIB/logging.sh'
    source '$AGENT_LIB/scaffold.sh'
    printf '%s' \"\$TASK_AGENT_PRESET_BASE_URL\"
  "
  assert_success
  [[ "$output" == *"/agent-cli/"* ]] ||
    fail "presets are not published from this repository: $output"
}

# --- optional network test --------------------------------------------------

@test "--init works against the published files (TASK_AGENT_NETWORK_TESTS=1)" {
  # They are published from this repository's default branch, so this fails until
  # they are pushed there.
  [[ -n "${TASK_AGENT_NETWORK_TESTS:-}" ]] ||
    skip "set TASK_AGENT_NETWORK_TESTS=1 to test against the real URL"

  run --separate-stderr bash -c "cd '$REPO' && '$TASK_AGENT' --init vaadin"
  assert_success
  made_from jbr25-vaadin-playwright
}
