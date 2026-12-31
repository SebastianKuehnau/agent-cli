#!/usr/bin/env bash
# Composing a project kit from a selection: one agent, one JDK, any parts.
#
# The result is a single, ordinary spec.yaml. Composition happens here, once, at
# --init time; sbx is still handed exactly one kit and never learns that it was
# put together (docs/adr/0007-the-kit-is-composed-at-init.md).
#
# A selection is written as words joined by dashes:
#
#   [<agent>-]<jdk>[-<part>...]        codex-jbr25-vaadin-playwright
#
# presets/template/spec.yaml is a kit with everything in it, in which marked
# blocks are kept or dropped. That is a line filter, so no YAML parser is needed:
#
#   # @format 1          the template's version, checked against this file
#   # @if vaadin skills  keep the block if any of these words is selected
#   # @endif             blocks nest

if [[ -n "${AGENT_COMPOSE_SH_LOADED:-}" ]]; then
  return 0
fi
AGENT_COMPOSE_SH_LOADED=1

# Bump together with the template's `# @format` line when a change to the
# template needs a renderer that installed versions do not have. They then ask
# for --update instead of writing a broken kit.
readonly AGENT_TEMPLATE_FORMAT="1"

# In menu order.
readonly AGENT_PARTS="vaadin playwright skills statusline docker port8080"

# The current selection, set by compose_parse or by the wizard.
AGENT_SEL_AGENT="$AGENT_DEFAULT_NAME"
AGENT_SEL_JDK=""
AGENT_SEL_PARTS="" # space-separated, in AGENT_PARTS order

# compose_word_in <word> <space-separated-list>
compose_word_in() {
  [[ -n "$1" && " $2 " == *" $1 "* ]]
}

# compose_part_label <part>
compose_part_label() {
  case "$1" in
    vaadin) printf 'Vaadin skills and MCP server' ;;
    playwright) printf 'Playwright with Chromium' ;;
    skills) printf 'General engineering skills (mattpocock)' ;;
    statusline) printf 'Status line with context usage' ;;
    docker) printf 'Pull container images (Docker Hub, ghcr.io)' ;;
    port8080) printf 'Publish port 8080 to the host' ;;
  esac
}

# compose_part_supported <agent> <part>
compose_part_supported() {
  case "$2" in
    # Its script reads the JSON Claude Code passes to a status line command.
    statusline) [[ "$1" == "claude" ]] ;;
    *) return 0 ;;
  esac
}

# compose_set_parts <space-separated-parts>
#
# Set AGENT_SEL_PARTS in canonical order, without duplicates, so the same
# choice always renders the same kit.
compose_set_parts() {
  local part out=""
  for part in $AGENT_PARTS; do
    if compose_word_in "$part" "$1"; then out="$out $part"; fi
  done
  AGENT_SEL_PARTS="${out# }"
}

# compose_is_selection <word>
#
# Does this --init argument start like a selection rather than name a preset?
compose_is_selection() {
  local first="${1%%-*}"
  jdks_is_id "$first" || agents_is_known "$first" || [[ "$first" == "gemini" ]]
}

# compose_parse <selection>
#
# Fill AGENT_SEL_* from a selection string, or die explaining what is wrong.
# Whether the JDK is in the catalogue is checked later: that needs a download,
# and a typo should not.
compose_parse() {
  local selection="$1" rest word parts=""

  AGENT_SEL_AGENT="$AGENT_DEFAULT_NAME"
  AGENT_SEL_JDK=""
  AGENT_SEL_PARTS=""

  rest="$selection-"
  word="${rest%%-*}"

  if [[ "$word" == "gemini" ]]; then
    die "Docker Sandboxes no longer supports Gemini CLI (retired in sbx v0.53.0)." \
      "Its successor is Google Antigravity, which uses the same credentials:" \
      "  task-agent --init antigravity-<jdk>[-<part>...]"
  fi

  if agents_is_known "$word"; then
    AGENT_SEL_AGENT="$word"
    rest="${rest#*-}"
    word="${rest%%-*}"
  fi

  jdks_is_id "$word" ||
    die "'$selection' names no JDK." \
      "A selection is [<agent>-]<jdk>[-<part>...], for example:" \
      "  task-agent --init jbr25-vaadin-playwright"
  AGENT_SEL_JDK="$word"
  rest="${rest#*-}"

  while [[ -n "$rest" ]]; do
    word="${rest%%-*}"
    rest="${rest#*-}"
    if [[ "$word" == "hotswap" ]]; then
      die "'hotswap' is not a part: HotswapAgent always comes with a jbr JDK."
    fi
    compose_word_in "$word" "$AGENT_PARTS" ||
      die "Unknown part in '$selection': '$word'" \
        "Available parts: $AGENT_PARTS"
    compose_part_supported "$AGENT_SEL_AGENT" "$word" ||
      die "'$word' is not available for $(agents_label "$AGENT_SEL_AGENT")."
    parts="$parts $word"
  done

  compose_set_parts "$parts"
}

# compose_selection — print the current selection as a string that
# compose_parse reads back. The default agent is left out.
compose_selection() {
  local out="$AGENT_SEL_JDK" part
  [[ "$AGENT_SEL_AGENT" == "$AGENT_DEFAULT_NAME" ]] || out="$AGENT_SEL_AGENT-$out"
  for part in $AGENT_SEL_PARTS; do
    out="$out-$part"
  done
  printf '%s' "$out"
}

# compose_render <template-file> <jdk-build> <project>
#
# Print the kit for the current selection.
#
# Every substituted value is either from a table in this repository, validated
# by lib/jdks.sh, or — the project — from naming_project_id, so none of them can
# hold a character that means anything to YAML or to a shell.
compose_render() {
  local template="$1" build="$2" project="$3"

  local vendor="temurin"
  [[ "$AGENT_SEL_JDK" == jbr* ]] && vendor="jbr"
  local words="$AGENT_SEL_AGENT $vendor $AGENT_SEL_PARTS"

  local summary part
  summary="$(jdks_label "$AGENT_SEL_JDK" -)"
  for part in $AGENT_SEL_PARTS; do
    summary="$summary, $(compose_part_label "$part")"
  done

  local selection major
  selection="$(compose_selection)"
  major="$(jdks_major "$AGENT_SEL_JDK")"

  # `depth` counts open blocks; `dropped` is the depth at which output stopped,
  # or 0 while lines are being printed.
  local line trimmed word keep depth=0 dropped=0 format="" blank=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    trimmed="${line#"${line%%[![:space:]]*}"}"

    case "$trimmed" in
      "# @format "*)
        format="${trimmed#"# @format "}"
        [[ "$format" == "$AGENT_TEMPLATE_FORMAT" ]] || compose_die_format "$format"
        continue
        ;;
      "# @if "*)
        depth=$((depth + 1))
        if ((dropped == 0)); then
          keep=0
          for word in ${trimmed#"# @if "}; do
            if compose_word_in "$word" "$words"; then keep=1; fi
          done
          ((keep)) || dropped=$depth
        fi
        continue
        ;;
      "# @endif")
        ((depth > 0)) || die "The kit template is broken: '# @endif' without '# @if'."
        ((dropped == depth)) && dropped=0
        depth=$((depth - 1))
        continue
        ;;
      "# @"*)
        die "The kit template is broken: unknown directive '$trimmed'."
        ;;
    esac

    ((dropped == 0)) || continue

    # Dropping a block can leave the blank lines around it next to each other.
    if [[ -z "$trimmed" ]]; then
      blank=1
      continue
    fi
    if ((blank)); then printf '\n'; fi
    blank=0

    line="${line//__PROJECT__/$project}"
    line="${line//__SELECTION__/$selection}"
    line="${line//__SUMMARY__/$summary}"
    line="${line//__AGENT__/$AGENT_SEL_AGENT}"
    line="${line//__JDK__/$AGENT_SEL_JDK}"
    line="${line//__JDK_MAJOR__/$major}"
    line="${line//__JBR_VERSION__/${build%%-*}}"
    line="${line//__JBR_BUILD__/${build#*-}}"
    printf '%s\n' "$line"
  done <"$template"

  ((depth == 0)) || die "The kit template is broken: '# @if' without '# @endif'."
  [[ -n "$format" ]] || compose_die_format "none"
}

# compose_die_format <format>
compose_die_format() {
  die "The published kit template has format '$1', and this task-agent reads format '$AGENT_TEMPLATE_FORMAT'." \
    "Update task-agent and try again:" \
    "  task-agent --update"
}
