#!/usr/bin/env bats
#
# Spike: does the real sbx accept the kits --init composes?
#
# `sbx kit validate` decodes a kit strictly and needs no virtual machine, so
# this runs wherever sbx is installed and signed in — also where a sandbox could
# not be started. It covers every agent and every part, and one JDK per vendor:
# JDKs differ only inside a hook's command, which validate does not look at.

bats_require_minimum_version 1.5.0

setup_file() {
  load '../helpers/common'
  command -v sbx >/dev/null 2>&1 ||
    skip "sbx is not installed — Docker Sandboxes required for the spike"
  sbx kit validate "$AGENT_REPO_ROOT/presets/generic" >/dev/null 2>&1 ||
    skip "sbx cannot validate kits here (is it signed in?)"
}

setup() {
  load '../helpers/common'
  local module
  for module in logging naming agents jdks compose; do
    source "$AGENT_LIB/$module.sh"
  done
  TMP="$(make_tmpdir)"
}

# validate <selection>
validate() {
  local dir="$TMP/$1"
  mkdir -p "$dir"
  compose_parse "$1"
  compose_render "$AGENT_REPO_ROOT/presets/template/spec.yaml" \
    "$(jdks_build "$AGENT_REPO_ROOT/presets/java-versions.conf" "$AGENT_SEL_JDK")" \
    my-app >"$dir/spec.yaml"
  run sbx kit validate "$dir"
  assert_success
}

@test "sbx accepts a kit with nothing but a JDK" {
  validate temurin25
  validate jbr25
}

@test "sbx accepts a kit with everything, for each agent" {
  validate jbr25-vaadin-playwright-skills-statusline-docker-port8080
  local agent
  for agent in codex copilot antigravity; do
    validate "$agent-temurin25-vaadin-playwright-skills-docker-port8080"
  done
}

@test "sbx accepts each part on its own" {
  local part
  for part in $AGENT_PARTS; do
    validate "temurin25-$part"
  done
}
