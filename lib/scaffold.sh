#!/usr/bin/env bash
# `task-agent --init` — install the Docker Sandbox Kit into the current project.
#
# This is the whole of --init. It does not touch .gitignore, does not stage or
# commit anything, and does not create agent configuration in the project. What
# the kit contains comes from a preset name, a selection (lib/compose.sh) or, at
# a terminal, the wizard (lib/wizard.sh).

if [[ -n "${AGENT_SCAFFOLD_SH_LOADED:-}" ]]; then
  return 0
fi
AGENT_SCAFFOLD_SH_LOADED=1

# Where the kit template and the Java version catalogue are published: this
# repository itself, so the authored file and the downloaded file are the same
# file and cannot drift apart. Overridable so
# tests can point at a local directory via file:// (curl handles that natively)
# instead of depending on GitHub being reachable.
: "${TASK_AGENT_PRESET_BASE_URL:=https://raw.githubusercontent.com/SebastianKuehnau/agent-cli/main}"

readonly AGENT_KIT_RELATIVE_DIR=".sbx/kit"
readonly AGENT_KIT_RELATIVE_SPEC=".sbx/kit/spec.yaml"

# The preset used when `--init` is given no argument and there is nobody to ask.
readonly AGENT_DEFAULT_PRESET="generic"

# Placeholder a spec from TASK_AGENT_KIT_URL may use where the project's own
# name belongs. A spec that does not use it is copied byte for byte.
readonly AGENT_PRESET_SENTINEL="__PROJECT__"

# scaffold_kit_dir <main-repo-root>
scaffold_kit_dir() {
  printf '%s/%s' "${1%/}" "$AGENT_KIT_RELATIVE_DIR"
}

# scaffold_kit_spec <main-repo-root>
scaffold_kit_spec() {
  printf '%s/%s' "${1%/}" "$AGENT_KIT_RELATIVE_SPEC"
}

# scaffold_require_kit <main-repo-root>
#
# Used by the session workflow: a sandbox must never be started without the
# project's own kit.
scaffold_require_kit() {
  local spec
  spec="$(scaffold_kit_spec "$1")"

  [[ -f "$spec" ]] ||
    die "No Sandbox Kit found at $AGENT_KIT_RELATIVE_SPEC." \
      "A sandbox is built from it, so nothing was started. Create it once per project:" \
      "" \
      "  task-agent --init" \
      "" \
      "This asks which agent, JDK and tools the sandbox should have."
}

# scaffold_kit_agent <main-repo-root>
#
# Print the name of the agent the project's kit is for, from its line
#
#   # task-agent: agent=codex
#
# A comment, because the kit schema is strict and has no field for it, and in
# spec.yaml rather than in a file of its own, because the plugin steps in there
# belong to that agent. This is project configuration, not session state: it is
# written by the project and says nothing about what exists. The kit digest
# covers it, so a changed agent is offered as a rebuild like any kit change.
#
# A kit without the line is for Claude: every kit written before there was a
# choice, and most written by hand. An unknown name dies; starting Claude
# instead would hide the typo.
scaffold_kit_agent() {
  local line name
  line="$(grep -m 1 -E '^#[[:space:]]*task-agent:[[:space:]]*agent[[:space:]]*=' \
    "$(scaffold_kit_spec "$1")")" || {
    printf '%s' "$AGENT_DEFAULT_NAME"
    return 0
  }
  name="${line#*=}"
  name="${name//[[:space:]]/}"
  agents_is_known "$name" ||
    die "$AGENT_KIT_RELATIVE_SPEC names an unknown agent: '$name'" \
      "Use one of: $AGENT_NAMES"
  printf '%s' "$name"
}

# scaffold_kit_is_legacy <main-repo-root>
#
# 0 when the project kit is a schema v1/v2 kit, which sbx v0.51.0 and later
# cannot compose with the claude agent: `claude` resolves to a v3 kit there, and
# sbx refuses to mix formats in one sandbox (issue #43).
#
# Deliberately narrow: only an uncommented top-level `schemaVersion: "1"`/`"2"`
# counts. Anything else — v3 in any of its authoring forms, or a file this
# cannot read — is left for sbx to judge, so this can never refuse a kit sbx
# would have accepted.
scaffold_kit_is_legacy() {
  local spec
  spec="$(scaffold_kit_spec "$1")"
  [[ -f "$spec" ]] || return 1
  grep -Eq '^schemaVersion:[[:space:]]*"?[12]"?[[:space:]]*$' "$spec"
}

# scaffold_legacy_kit_lines — the explanation both refusals of a legacy kit
# print, one argument per line, for `die` or `warning`.
scaffold_legacy_kit_lines() {
  printf '%s\n' \
    "$AGENT_KIT_RELATIVE_SPEC is a schema v2 Sandbox Kit, and sbx v0.51.0 and later" \
    "only combine the claude agent with v3 kits." \
    "" \
    "Migrate it by creating a new kit and carrying your changes over:" \
    "" \
    "  mv .sbx/kit .sbx/kit.v2" \
    "  task-agent --init" \
    ""
}

# scaffold_require_current_kit <main-repo-root>
#
# Fail before a sandbox would be created from a legacy kit. Called right before
# sandbox_create on the paths that create, so attaching to a sandbox that
# already exists keeps working with the kit it was built from.
scaffold_require_current_kit() {
  scaffold_kit_is_legacy "$1" || return 0
  local lines=()
  local line
  while IFS= read -r line; do lines+=("$line"); done < <(scaffold_legacy_kit_lines)
  die "${lines[@]}"
}

# scaffold_kit_hash <main-repo-root>
#
# Print a digest of the project's *entire* Sandbox Kit, or fail if there is no
# kit directory. This is what `task-agent <branch>` compares against the kit
# that was last applied to an existing sandbox (issue #7).
#
# Every file under .sbx/kit contributes both its path relative to the kit
# directory and its content, in a stable (LC_ALL=C) order. Consequences worth
# knowing:
#
#   - The digest covers the whole kit, not just spec.yaml: a kit may reference
#     further files, and editing one of those is just as much a kit change.
#   - Adding, removing and renaming a file all change the digest, because paths
#     are hashed too — a content-only digest would miss a pure rename.
#   - The digest is independent of where the repository lives, so moving a
#     checkout does not look like a kit change.
#   - The executable bit is included, since a kit may ship setup scripts whose
#     bit matters, and a chmod is otherwise invisible to a content digest.
#
# A file name containing a newline would confuse the line-oriented read below.
# That is accepted deliberately: the effect is a differing digest, i.e. the kit
# is re-applied more often than needed, never a missed change.
scaffold_kit_hash() {
  local kit_dir
  kit_dir="$(scaffold_kit_dir "$1")"

  [[ -d "$kit_dir" ]] || return 1

  local path
  while IFS= read -r path; do
    printf '%s\n' "${path#"$kit_dir/"}"
    if [[ -x "$path" ]]; then
      printf 'mode:exec\n'
    else
      printf 'mode:plain\n'
    fi
    cat -- "$path"
  done < <(find "$kit_dir" -type f | LC_ALL=C sort) | naming_stream_hash
}

# scaffold_preset_selection <preset>
#
# Print the selection a preset name stands for, or die naming the presets that
# exist. A preset is nothing but a short name for a selection.
#
# The files presets/{generic,vaadin,vaadin-claude}/spec.yaml are *not* what
# these names produce: they are frozen, and only there because task-agent up to
# v0.10.1 downloads them by URL.
scaffold_preset_selection() {
  case "$1" in
    generic) printf 'temurin25' ;;
    vaadin) printf 'jbr25-vaadin-playwright' ;;
    vaadin-claude) printf 'jbr25-vaadin-playwright-skills-statusline' ;;
    *)
      die "Unknown preset: $1" \
        "" \
        "Available presets:" \
        "  generic         JDK 25, Maven/GitHub network access" \
        "  vaadin          JetBrains Runtime 25, Vaadin skills and MCP, Playwright" \
        "  vaadin-claude   vaadin, plus general skills and a context-usage status line" \
        "" \
        "Or name the parts yourself, starting with the JDK:" \
        "  task-agent --init jbr25-vaadin-playwright" \
        "" \
        "'task-agent --init' without an argument asks. To use a spec of your own" \
        "instead, set TASK_AGENT_KIT_URL."
      ;;
  esac
}

# scaffold_download <url> <target> <what>
scaffold_download() {
  curl --fail --silent --show-error --location --output "$2" "$1" ||
    die "Failed to download the $3 from:" \
      "  $1" \
      "$AGENT_KIT_RELATIVE_SPEC was not created."
  [[ -s "$2" ]] ||
    die "The downloaded $3 is empty:" \
      "  $1" \
      "$AGENT_KIT_RELATIVE_SPEC was not created."
}

# scaffold_init <main-repo-root> [preset-or-selection]
#
# Create <main-repo-root>/.sbx/kit/spec.yaml.
#
#   TASK_AGENT_KIT_URL set   that spec, whatever else was given
#   an argument              the preset or selection it names
#   nothing, at a terminal   whatever the user picks in the wizard
#   nothing, otherwise       the generic preset
#
# Everything happens in a temporary directory, and the project is only touched
# by the last step. A failed download, an argument error or a cancelled wizard
# therefore leaves nothing behind.
scaffold_init() {
  local main_root="${1%/}"
  local argument="${2:-}"

  command -v curl >/dev/null 2>&1 ||
    die "curl is not installed or not on PATH." \
      "Install curl and try again."

  local spec
  spec="$(scaffold_kit_spec "$main_root")"

  if [[ -e "$spec" ]]; then
    die "Sandbox Kit already exists at $AGENT_KIT_RELATIVE_SPEC" \
      "Edit that file directly; task-agent will not overwrite it." \
      "To start over, move it away first: mv .sbx/kit .sbx/kit.old"
  fi

  local tmp
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/task-agent.XXXXXX")" ||
    die "Could not create a temporary directory."
  # shellcheck disable=SC2064  # $tmp must be expanded now, not at trap time.
  trap "rm -rf -- '$tmp'" EXIT

  if [[ -n "${TASK_AGENT_KIT_URL:-}" ]]; then
    [[ -z "$argument" ]] ||
      warning "TASK_AGENT_KIT_URL is set; ignoring '$argument'."
    info "Downloading Sandbox Kit from $TASK_AGENT_KIT_URL"
    scaffold_download "$TASK_AGENT_KIT_URL" "$tmp/spec.yaml" "Sandbox Kit"
    scaffold_substitute_project "$main_root" "$tmp/spec.yaml"
    scaffold_install "$main_root" "$tmp/spec.yaml"
    success "Created $AGENT_KIT_RELATIVE_SPEC"
    info "Edit it to describe this project's toolchain and network policy."
    return
  fi

  # Checked before downloading, so that a typo fails at once and offline.
  local ask=0
  if [[ -z "$argument" ]] && wizard_possible; then
    ask=1
  else
    scaffold_select "$argument"
  fi

  local base="${TASK_AGENT_PRESET_BASE_URL%/}/presets"
  info "Downloading the kit template from $base"
  scaffold_download "$base/java-versions.conf" "$tmp/java-versions.conf" "Java version catalogue"
  scaffold_download "$base/template/spec.yaml" "$tmp/template.yaml" "kit template"

  if ((ask)) && ! wizard_run "$tmp/java-versions.conf"; then
    info "Cancelled. Nothing was created."
    exit 1
  fi

  local ids build
  ids="$(jdks_ids "$tmp/java-versions.conf")" || exit 1
  build="$(jdks_build "$tmp/java-versions.conf" "$AGENT_SEL_JDK")" ||
    die "Unknown JDK: $AGENT_SEL_JDK" \
      "Available: $ids"

  compose_render "$tmp/template.yaml" "$build" "$(naming_project_id "$main_root")" \
    >"$tmp/spec.yaml"
  scaffold_install "$main_root" "$tmp/spec.yaml"

  success "Created $AGENT_KIT_RELATIVE_SPEC for $(agents_label "$AGENT_SEL_AGENT")"
  scaffold_notes
}

# scaffold_select <argument>
#
# Turn --init's argument into the current selection.
scaffold_select() {
  local argument="$1" selection
  if [[ -z "$argument" ]]; then
    argument="$AGENT_DEFAULT_PRESET"
    info "No terminal to ask at, so this creates the '$argument' preset."
    info "To choose, name the parts: task-agent --init jbr25-vaadin-playwright"
  fi

  if compose_is_selection "$argument"; then
    compose_parse "$argument"
  else
    selection="$(scaffold_preset_selection "$argument")" || exit 1
    info "The '$argument' preset is: $selection"
    compose_parse "$selection"
  fi
}

# scaffold_substitute_project <main-repo-root> <spec-file>
#
# Replace the project placeholder in a spec from TASK_AGENT_KIT_URL, but only
# when it is used: any other spec stays a byte-for-byte copy.
#
# naming_project_id yields only [a-z0-9-], so it can never contain a sed
# delimiter, `&`, a backslash or a newline. That is what makes a plain `s///`
# safe here without quoting the replacement.
scaffold_substitute_project() {
  local file="$2" project
  LC_ALL=C grep -q -- "$AGENT_PRESET_SENTINEL" "$file" || return 0
  project="$(naming_project_id "$1")"
  if ! LC_ALL=C sed "s/$AGENT_PRESET_SENTINEL/$project/g" "$file" >"$file.new" ||
    ! mv -- "$file.new" "$file"; then
    die "Could not set the project name in the downloaded Sandbox Kit."
  fi
}

# scaffold_install <main-repo-root> <spec-file>
#
# Put a finished spec into the project. It is copied next to its target first,
# so the final `mv` is a rename on one filesystem and never leaves half a file.
scaffold_install() {
  local kit_dir spec tmp
  kit_dir="$(scaffold_kit_dir "$1")"
  spec="$(scaffold_kit_spec "$1")"

  mkdir -p "$kit_dir" ||
    die "Could not create $AGENT_KIT_RELATIVE_DIR in $1"
  tmp="$kit_dir/.spec.yaml.$$"
  if ! cat -- "$2" >"$tmp" || ! mv -- "$tmp" "$spec"; then
    rm -f -- "$tmp"
    die "Could not write $spec"
  fi
}

# scaffold_notes
#
# Everything the user has to know, or do on the host, that the kit cannot do for
# them. Printed once, after --init, for the current selection.
scaffold_notes() {
  local hint
  info "It is yours to edit. The same kit for another project:"
  info "  task-agent --init $(compose_selection)"

  hint="$(agents_login_hint "$AGENT_SEL_AGENT")"
  if [[ -n "$hint" ]]; then
    info ""
    info "Once per machine, sign $(agents_label "$AGENT_SEL_AGENT") in:"
    info "  $hint"
  fi
  if [[ "$AGENT_SEL_AGENT" == "codex" ]]; then
    # sbx holds one openai secret. Signed in with OAuth it serves chatgpt.com
    # only, so apps in every sandbox lose their access to api.openai.com.
    info "An API key you already stored works too. Add --oauth to use a ChatGPT"
    info "plan instead; that replaces the API key, also for apps in your sandboxes."
  fi
  if [[ "$AGENT_SEL_AGENT" != "copilot" ]]; then
    info ""
    info "git push and gh need your GitHub token as an sbx secret; see 'GitHub in"
    info "the sandbox' in the README."
  fi
  if compose_word_in vaadin "$AGENT_SEL_PARTS"; then
    info ""
    info "Vaadin Pro components and TestBench need a licence inside the sandbox."
    info "task-agent does not deliver one; see 'Vaadin licence in the sandbox'"
    info "in the README for what works and what does not."
  fi
  if compose_word_in port8080 "$AGENT_SEL_PARTS"; then
    info ""
    info "sbx picks the host port for 8080. 'sbx port ls <sandbox>' shows it."
  fi
}
