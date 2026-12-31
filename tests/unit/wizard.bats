#!/usr/bin/env bats
#
# The --init wizard, driven by keys fed through a pipe.
#
# A run ends when the keys do: the end of input is a cancel, so a test can never
# hang waiting for one more key.

bats_require_minimum_version 1.5.0

UP=$'\033[A'
DOWN=$'\033[B'
LEFT=$'\033[D'
ENTER=$'\n'

setup() {
  load '../helpers/common'
  local module
  for module in logging naming agents jdks compose wizard; do
    source "$AGENT_LIB/$module.sh"
  done
  TMP="$(make_tmpdir)"
  CATALOGUE="$TMP/java.conf"
  printf 'jbr25 lts 25.0.1-b1.1\njbr21 lts 21.0.1-b1.1\ntemurin27 - latest\n' >"$CATALOGUE"
}

# answer <keys> — run the wizard on <keys>. Prints the resulting selection.
answer() {
  run --separate-stderr wizard_with_keys "$1"
}

wizard_with_keys() {
  # A here-string would add a newline, which is an Enter.
  wizard_run "$CATALOGUE" < <(printf '%s' "$1") || return 1
  compose_selection
}

key() {
  wizard_read_key < <(printf '%s' "$1")
  printf '%s' "$WIZARD_KEY"
}

# --- keys -------------------------------------------------------------------

@test "keys are recognised, in both forms a terminal sends arrows in" {
  assert_equal "$(key "$UP")" up
  assert_equal "$(key "$DOWN")" down
  assert_equal "$(key $'\033OA')" up
  assert_equal "$(key $'\033OB')" down
  assert_equal "$(key "$LEFT")" left
  assert_equal "$(key ' ')" space
  assert_equal "$(key "$ENTER")" enter
  assert_equal "$(key $'\r')" enter
  assert_equal "$(key q)" quit
  assert_equal "$(key b)" back
  assert_equal "$(key x)" other
}

@test "a lone Escape goes back, and the end of input cancels" {
  assert_equal "$(key $'\033')" back
  assert_equal "$(key '')" quit
}

# --- answers ----------------------------------------------------------------

@test "Enter all the way through takes the suggestions" {
  answer "$ENTER$ENTER$ENTER$ENTER"
  assert_success
  assert_equal "$output" "jbr25-vaadin-playwright"
}

@test "the arrows choose agent and JDK" {
  answer "$DOWN$ENTER$DOWN$DOWN$ENTER$ENTER$ENTER"
  assert_equal "$output" "codex-temurin27-vaadin-playwright"
}

@test "the cursor wraps around at both ends" {
  answer "$UP$ENTER$DOWN$DOWN$DOWN$ENTER$ENTER$ENTER"
  assert_equal "$output" "antigravity-jbr25-vaadin-playwright"
}

@test "Space turns parts on and off" {
  # Vaadin off, Playwright untouched, skills on.
  answer "$ENTER$ENTER $DOWN$DOWN $ENTER$ENTER"
  assert_equal "$output" "jbr25-playwright-skills"
}

@test "every part can be turned off" {
  answer "$ENTER$ENTER $DOWN $ENTER$ENTER"
  assert_equal "$output" "jbr25"
}

@test "going back keeps the answers given so far" {
  # Codex, jbr21, Vaadin off; back twice to the JDK; forward again unchanged.
  answer "$DOWN$ENTER$DOWN$ENTER ${LEFT}b$ENTER$ENTER$ENTER$ENTER"
  assert_equal "$output" "codex-jbr21-playwright"
}

@test "back on the first question stays there" {
  answer "bb$ENTER$ENTER$ENTER$ENTER"
  assert_equal "$output" "jbr25-vaadin-playwright"
}

@test "the summary can go back and can cancel" {
  answer "$ENTER$ENTER$ENTER$DOWN$ENTER $ENTER$ENTER"
  assert_equal "$output" "jbr25-playwright"
  answer "$ENTER$ENTER$ENTER$UP$ENTER"
  assert_failure
}

@test "q cancels at every question" {
  answer "q"
  assert_failure
  answer "${ENTER}q"
  assert_failure
  answer "$ENTER${ENTER}q"
  assert_failure
  answer "$ENTER$ENTER${ENTER}q"
  assert_failure
}

@test "the end of input cancels, and never counts as consent" {
  answer "$ENTER$ENTER$ENTER"
  assert_failure
}

# --- what is offered --------------------------------------------------------

@test "a part the agent does not support is not offered" {
  answer "$ENTER$ENTER$ENTER$ENTER"
  [[ "$stderr" == *"Status line"* ]] || fail "not offered for Claude"
  answer "$DOWN$ENTER$ENTER$ENTER$ENTER"
  [[ "$stderr" != *"Status line"* ]] || fail "offered for Codex"
}

@test "switching to an agent without it drops a part that was already chosen" {
  # Claude with a status line, back to the agent, Codex, forward.
  answer "$ENTER$ENTER$DOWN$DOWN$DOWN ${LEFT}b$DOWN$ENTER$ENTER$ENTER$ENTER"
  assert_equal "$output" "codex-jbr25-vaadin-playwright"
}

@test "the summary shows the choice" {
  answer "$ENTER$ENTER$ENTER$ENTER"
  [[ "$stderr" == *"JetBrains Runtime 25"* && "$stderr" == *"Agent   Claude Code"* ]] ||
    fail "unexpected summary: $stderr"
}

@test "the cursor is visible again afterwards, also after a cancel" {
  answer "$ENTER$ENTER$ENTER$ENTER"
  [[ "$stderr" == *$'\033[?25h' ]] || fail "the cursor stayed hidden"
  answer "q"
  [[ "$stderr" == *$'\033[?25h' ]] || fail "the cursor stayed hidden after a cancel"
}

@test "lines are cut to the terminal's width" {
  WIZARD_WIDTH=10
  run wizard_line "0123456789abcdef"
  assert_equal "$output" "012345678"
}

@test "every choice the wizard can make is a valid selection" {
  answer "$ENTER$DOWN$ENTER$DOWN$DOWN $DOWN $DOWN $DOWN $ENTER$ENTER"
  assert_success
  local printed="$output"
  compose_parse "$printed"
  assert_equal "$(compose_selection)" "$printed"
}
