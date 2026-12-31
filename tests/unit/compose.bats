#!/usr/bin/env bats
#
# Kit selections and the renderer that turns presets/template/spec.yaml into a
# project kit.

bats_require_minimum_version 1.5.0

setup() {
  load '../helpers/common'
  local module
  for module in logging naming agents jdks compose; do
    source "$AGENT_LIB/$module.sh"
  done
  TMP="$(make_tmpdir)"
  TEMPLATE="$AGENT_REPO_ROOT/presets/template/spec.yaml"
  CATALOGUE="$AGENT_REPO_ROOT/presets/java-versions.conf"
}

# render <selection> — the shipped template, rendered into $output.
render() {
  compose_parse "$1"
  local build
  build="$(jdks_build "$CATALOGUE" "$AGENT_SEL_JDK")"
  run compose_render "$TEMPLATE" "$build" my-app
  assert_success
}

# render_text <template-text> — a made-up template for the current selection.
render_text() {
  printf '%s\n' "$1" >"$TMP/t.yaml"
  run compose_render "$TMP/t.yaml" latest my-app
}

# --- selections -------------------------------------------------------------

@test "a selection is a JDK followed by parts, for Claude by default" {
  compose_parse jbr25-vaadin-playwright
  assert_equal "$AGENT_SEL_AGENT" claude
  assert_equal "$AGENT_SEL_JDK" jbr25
  assert_equal "$AGENT_SEL_PARTS" "vaadin playwright"
}

@test "a JDK alone is a selection" {
  compose_parse temurin8
  assert_equal "$AGENT_SEL_JDK" temurin8
  assert_equal "$AGENT_SEL_PARTS" ""
}

@test "an agent may come first" {
  compose_parse codex-temurin21-docker
  assert_equal "$AGENT_SEL_AGENT" codex
  assert_equal "$AGENT_SEL_JDK" temurin21
}

@test "parts are put in one order, without duplicates" {
  compose_parse jbr25-port8080-vaadin-docker-vaadin
  assert_equal "$AGENT_SEL_PARTS" "vaadin docker port8080"
}

@test "a selection survives being printed and parsed again" {
  local s
  for s in jbr25 codex-temurin8 antigravity-jbr21-vaadin-playwright-skills-docker-port8080 \
    temurin27-vaadin-statusline; do
    compose_parse "$s"
    assert_equal "$(compose_selection)" "$s"
  done
  compose_parse claude-jbr25
  assert_equal "$(compose_selection)" jbr25
}

@test "a selection without a JDK, or with an unknown part, is rejected" {
  local s
  for s in codex codex-vaadin jbr25-nosuch jbr25--vaadin jbr25- codex-codex-jbr25 jbr25-codex; do
    run compose_parse "$s"
    assert_failure
  done
  run compose_parse jbr25-nosuch
  assert_output_contains "'nosuch'"
  assert_output_contains "vaadin playwright"
}

@test "a part the agent does not support is rejected" {
  run compose_parse codex-jbr25-statusline
  assert_failure
  assert_output_contains "not available for OpenAI Codex"
}

@test "hotswap is explained rather than reported as unknown" {
  run compose_parse jbr25-hotswap
  assert_failure
  assert_output_contains "always comes with a jbr JDK"
}

@test "gemini points at its successor" {
  run compose_parse gemini-jbr25
  assert_failure
  assert_output_contains "antigravity"
}

@test "preset names are not selections" {
  local s
  for s in generic vaadin vaadin-claude nosuchpreset feature/x; do
    ! compose_is_selection "$s" || fail "'$s' was taken for a selection"
  done
  for s in jbr25 temurin8-vaadin codex-jbr25 claude gemini-jbr25; do
    compose_is_selection "$s" || fail "'$s' was not taken for a selection"
  done
}

# --- the renderer -----------------------------------------------------------

@test "a block is kept when any of its words is selected, and blocks nest" {
  compose_parse temurin21-vaadin
  render_text '# @format 1
a
  # @if vaadin skills
  b
  # @if skills
  c
  # @if vaadin
  hidden
  # @endif
  # @endif
  d
  # @endif
# @if jbr
e
# @endif
f'
  assert_success
  assert_equal "$output" $'a\n  b\n  d\nf'
}

@test "blank lines left by a dropped block collapse into one" {
  compose_parse temurin21
  render_text $'# @format 1\na\n\n# @if vaadin\nx\n\n# @endif\n\nb'
  assert_equal "$output" $'a\n\nb'
}

@test "a broken template is refused" {
  compose_parse temurin21
  render_text $'# @format 1\n# @if vaadin\na'
  assert_failure
  render_text $'# @format 1\n# @endif'
  assert_failure
  render_text $'# @format 1\n# @else'
  assert_failure
}

@test "a template of another format asks for --update" {
  compose_parse temurin21
  render_text $'# @format 2\na'
  assert_failure
  assert_output_contains "task-agent --update"
  render_text 'a'
  assert_failure
  assert_output_contains "task-agent --update"
}

@test "the template only tests words that a selection can contain" {
  local word known="$AGENT_NAMES $AGENT_PARTS jbr temurin"
  for word in $(sed -n 's/^ *# @if //p' "$TEMPLATE"); do
    compose_word_in "$word" "$known" || fail "the template tests unknown word '$word'"
  done
}

# --- the shipped template ---------------------------------------------------

@test "every selection renders completely" {
  # All agents and all JDKs, with nothing and with everything selected. No
  # directive or placeholder may survive, and line 1 must be the syntax line:
  # without it sbx parses the file as a Dockerfile.
  local agent jdk parts part
  for agent in $AGENT_NAMES; do
    parts=""
    for part in $AGENT_PARTS; do
      if compose_part_supported "$agent" "$part"; then parts="$parts-$part"; fi
    done
    for jdk in $(jdks_ids "$CATALOGUE"); do
      for part in "" "$parts"; do
        render "$agent-$jdk$part"
        assert_equal "${lines[0]}" "# syntax=docker/sandbox-kit:3"
        assert_output_not_contains "# @"
        [[ ! "$output" =~ __[A-Z_]+__ ]] || fail "placeholder left: ${BASH_REMATCH[0]}"
      done
    done
  done
}

@test "a kit says which agent it is for and how it was made" {
  render codex-jbr25-vaadin
  assert_output_contains "# task-agent: agent=codex"
  assert_output_contains "task-agent --init codex-jbr25-vaadin"
  assert_output_contains "displayName: my-app dev environment"
}

@test "a kit holds what was selected and nothing else" {
  render temurin21
  assert_output_not_contains "playwright"
  assert_output_not_contains "storage.googleapis.com"
  assert_output_not_contains "plugin install"
  assert_output_not_contains "statusLine"
  assert_output_not_contains "docker.io"$'\n'
  assert_output_not_contains "sandbox/port@1"
  assert_output_not_contains "HOTSWAP"
  assert_output_not_contains "jetbrains"
  [[ "$output" != *[Vv]aadin* ]] || fail "a kit without vaadin mentions it"
}

@test "a jbr kit brings HotswapAgent, its arguments and the agent's instructions" {
  render jbr25
  assert_output_contains "intellij-jbr/jbr-25"
  assert_output_contains "lib/hotswap/hotswap-agent.jar"
  assert_output_contains "env: HOTSWAP_OPTS"
  # Without this one, nothing is swapped unless a debugger is attached.
  assert_output_contains "-DautoHotswap=true"
  assert_output_contains "agent-context@1"
  assert_output_not_contains "api.adoptium.net"
}

@test "no kit sets JAVA_TOOL_OPTIONS, which holds sbx's proxy settings" {
  render jbr25-vaadin
  assert_output_not_contains "env: JAVA_TOOL_OPTIONS"
}

@test "a kit fails to build rather than fall back to another JDK" {
  render jbr25
  assert_output_contains 'Could not download jbr25'
  assert_output_not_contains "openjdk-"
}

@test "every kit builds the JDK's truststore from the system's certificates" {
  local s
  for s in temurin8 jbr25; do
    render "$s"
    assert_output_contains "trust extract --format=java-cacerts"
  done
}

@test "plugins are installed with the selected agent's own command" {
  render temurin21-vaadin-skills
  assert_output_contains "claude plugin install vaadin-skills@vaadin-marketplace"
  assert_output_contains "claude plugin install mattpocock-skills@claude-plugins-official"
  render codex-temurin21-vaadin-skills
  assert_output_contains "codex plugin add vaadin-skills@vaadin-marketplace"
  assert_output_not_contains "claude plugin"
  render copilot-temurin21-vaadin-skills
  assert_output_contains "copilot plugin install vaadin-skills@vaadin-marketplace"
  assert_output_not_contains "claude plugin"
  render antigravity-temurin21-vaadin-skills
  assert_output_contains "agy plugin install https://github.com/vaadin/agent-skills"
  assert_output_not_contains "claude plugin"
}

@test "every kit updates its agent, and a failed update cannot fail the build" {
  # The image bakes in whatever was current when it was built (issue #19), and
  # its version still works when the network does not.
  render temurin21
  assert_output_contains 'claude update || true'
  render codex-temurin21
  assert_output_contains 'codex update </dev/null || true'
  render copilot-temurin21
  assert_output_contains 'copilot update </dev/null || true'
  render antigravity-temurin21
  assert_output_contains 'agy update </dev/null || true'
}

@test "the status line merges settings.json rather than replacing it" {
  # ~/.claude/settings.json is seeded by Docker Sandboxes.
  render temurin21-statusline
  assert_output_contains 'jq --arg cmd'
  assert_output_contains 'used_percentage'
  assert_output_not_contains 'cat >"$settings"'
}

@test "no kit writes into ~/.claude/skills" {
  # A read-write mount of the *host's* skills directory. The template explains
  # the hazard in a comment, which is not doing it.
  render jbr25-vaadin-playwright-skills-statusline-docker-port8080
  ! grep -v '^[[:space:]]*#' <<<"$output" | grep -q '\.claude/skills' ||
    fail "the kit writes into the host's skills directory"
}

@test "the vaadin part allows the licence server (#57) and the frontend build" {
  render temurin21-vaadin
  assert_output_contains "- tools.vaadin.com"
  assert_output_contains "- nodejs.org"
}

@test "every kit reaches the GitHub API and carries the OPENAI_API_KEY placeholder (#55)" {
  render temurin21
  assert_output_contains "- api.github.com"
  assert_output_contains "env: OPENAI_API_KEY"
  assert_output_contains "default: proxy-managed"
  assert_output_contains "- api.openai.com"
}

@test "a rendered kit is not mistaken for a legacy one" {
  source "$AGENT_LIB/scaffold.sh"
  render jbr25
  mkdir -p "$TMP/p/.sbx/kit"
  printf '%s\n' "$output" >"$TMP/p/.sbx/kit/spec.yaml"
  run scaffold_kit_is_legacy "$TMP/p"
  assert_failure
}
