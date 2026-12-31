#!/usr/bin/env bash
# The questions `task-agent --init` asks at a terminal: agent, JDK, parts.
#
# The wizard only fills in the current selection (AGENT_SEL_*, lib/compose.sh).
# It knows nothing about kits and touches no file, so everything it can do can
# also be typed as `--init <selection>`.
#
# Keys are read from stdin and everything is drawn on stderr. Nothing in here
# asks whether there is a terminal — the caller does — so the tests can feed it
# keys through a pipe.
#
# macOS ships bash 3.2, which is what the plain constructs are for: no
# associative arrays, no namerefs, no fractional `read -t`.

if [[ -n "${AGENT_WIZARD_SH_LOADED:-}" ]]; then
  return 0
fi
AGENT_WIZARD_SH_LOADED=1

# What wizard_read_key and wizard_menu report back.
WIZARD_KEY=""
WIZARD_RESULT=""

# The menu being shown. WIZARD_IDS and WIZARD_LABELS run in parallel;
# WIZARD_CHECKED is a space-separated list of ids, for checkbox menus.
WIZARD_IDS=()
WIZARD_LABELS=()
WIZARD_CHECKED=""

WIZARD_TTY_STATE=""
WIZARD_WIDTH=80

# wizard_possible — is there somebody to ask, on a terminal that can redraw?
wizard_possible() {
  [[ -t 0 && -t 2 && -n "${TERM:-}" && "$TERM" != "dumb" ]]
}

# wizard_read_key
#
# Read one keypress into WIZARD_KEY: up, down, left, right, space, enter, quit,
# back or other. The end of input is a quit: a question nobody can answer must
# not be answered for them.
wizard_read_key() {
  local key="" rest=""
  if ! IFS= read -rsn1 key; then
    WIZARD_KEY="quit"
    return
  fi

  if [[ "$key" == $'\033' ]]; then
    # An arrow key arrives as three bytes at once. The timeout is only ever
    # waited for after a lone Escape.
    IFS= read -rsn2 -t 1 rest || true
    case "$rest" in
      "[A" | OA) WIZARD_KEY="up" ;;
      "[B" | OB) WIZARD_KEY="down" ;;
      "[C" | OC) WIZARD_KEY="right" ;;
      "[D" | OD) WIZARD_KEY="left" ;;
      "") WIZARD_KEY="back" ;;
      *) WIZARD_KEY="other" ;;
    esac
    return
  fi

  case "$key" in
    "" | $'\r') WIZARD_KEY="enter" ;;
    " ") WIZARD_KEY="space" ;;
    q | Q) WIZARD_KEY="quit" ;;
    b | B) WIZARD_KEY="back" ;;
    k) WIZARD_KEY="up" ;;
    j) WIZARD_KEY="down" ;;
    *) WIZARD_KEY="other" ;;
  esac
}

# wizard_line <text> — one line, cut to the terminal's width: a wrapped line
# would count as one but take two, and the redraw would eat the text above.
wizard_line() {
  printf '%s\n' "${1:0:$((WIZARD_WIDTH - 1))}" >&2
}

# wizard_draw <one|many> <cursor> <title> <help>
wizard_draw() {
  local kind="$1" cursor="$2" i mark line
  wizard_line "$3"
  for ((i = 0; i < ${#WIZARD_IDS[@]}; i++)); do
    mark=""
    if [[ "$kind" == "many" ]]; then
      mark="[ ] "
      if compose_word_in "${WIZARD_IDS[$i]}" "$WIZARD_CHECKED"; then mark="[x] "; fi
    fi
    if ((i == cursor)); then
      line="> $mark${WIZARD_LABELS[$i]}"
      printf '%s' "$AGENT_C_GREEN" >&2
      wizard_line "$line"
      printf '%s' "$AGENT_C_RESET" >&2
    else
      wizard_line "  $mark${WIZARD_LABELS[$i]}"
    fi
  done
  printf '%s' "$AGENT_C_DIM" >&2
  wizard_line "$4"
  printf '%s' "$AGENT_C_RESET" >&2
}

# wizard_toggle <id>
wizard_toggle() {
  local id out=""
  if compose_word_in "$1" "$WIZARD_CHECKED"; then
    for id in $WIZARD_CHECKED; do
      [[ "$id" == "$1" ]] || out="$out $id"
    done
    WIZARD_CHECKED="${out# }"
  else
    WIZARD_CHECKED="${WIZARD_CHECKED:+$WIZARD_CHECKED }$1"
  fi
}

# wizard_menu <one|many> <preselected-id> <title>
#
# Show the menu in WIZARD_IDS/WIZARD_LABELS until it is answered. Sets
# WIZARD_RESULT to the chosen id (`one`) and returns 0; returns 1 for "back" and
# 2 for "quit". Once answered, the menu is erased: the caller prints the answer.
wizard_menu() {
  local kind="$1" preselected="$2" title="$3"
  local count=${#WIZARD_IDS[@]} cursor=0 i help

  for ((i = 0; i < count; i++)); do
    [[ "${WIZARD_IDS[$i]}" == "$preselected" ]] && cursor=$i
  done

  help="  arrows: move   enter: select   b: back   q: cancel"
  [[ "$kind" == "many" ]] &&
    help="  arrows: move   space: on/off   enter: continue   b: back   q: cancel"

  while :; do
    wizard_draw "$kind" "$cursor" "$title" "$help"
    wizard_read_key
    # Up over the title, the items and the help line, then clear to the end.
    printf '\033[%dA\r\033[J' "$((count + 2))" >&2

    case "$WIZARD_KEY" in
      up) cursor=$(((cursor + count - 1) % count)) ;;
      down) cursor=$(((cursor + 1) % count)) ;;
      space) [[ "$kind" == "many" ]] && wizard_toggle "${WIZARD_IDS[$cursor]}" ;;
      enter)
        WIZARD_RESULT="${WIZARD_IDS[$cursor]}"
        return 0
        ;;
      back | left) return 1 ;;
      quit) return 2 ;;
    esac
  done
}

# wizard_ask_agent
wizard_ask_agent() {
  local name
  WIZARD_IDS=()
  WIZARD_LABELS=()
  for name in $AGENT_NAMES; do
    WIZARD_IDS+=("$name")
    WIZARD_LABELS+=("$(agents_label "$name")")
  done
  wizard_menu one "$AGENT_SEL_AGENT" "Which agent should work in the sandbox?" || return
  AGENT_SEL_AGENT="$WIZARD_RESULT"
}

# wizard_ask_jdk <catalogue-lines>
wizard_ask_jdk() {
  local id lts _
  WIZARD_IDS=()
  WIZARD_LABELS=()
  while read -r id lts _; do
    WIZARD_IDS+=("$id")
    WIZARD_LABELS+=("$(jdks_label "$id" "$lts")")
  done <<<"$1"
  wizard_menu one "$AGENT_SEL_JDK" "Which JDK?" || return
  AGENT_SEL_JDK="$WIZARD_RESULT"
}

# wizard_ask_parts — only what the chosen agent supports is offered.
wizard_ask_parts() {
  local part status
  WIZARD_IDS=()
  WIZARD_LABELS=()
  WIZARD_CHECKED=""
  for part in $AGENT_PARTS; do
    compose_part_supported "$AGENT_SEL_AGENT" "$part" || continue
    WIZARD_IDS+=("$part")
    WIZARD_LABELS+=("$(compose_part_label "$part")")
    if compose_word_in "$part" "$AGENT_SEL_PARTS"; then wizard_toggle "$part"; fi
  done
  wizard_menu many "" "What else should be in the sandbox?"
  status=$?
  # Kept when going back, so that nothing has to be ticked twice.
  compose_set_parts "$WIZARD_CHECKED"
  return "$status"
}

# wizard_ask_confirm
wizard_ask_confirm() {
  local part lines=3
  wizard_line "Your sandbox:"
  wizard_line "  Agent   $(agents_label "$AGENT_SEL_AGENT")"
  wizard_line "  JDK     $(jdks_label "$AGENT_SEL_JDK" -)"
  for part in $AGENT_SEL_PARTS; do
    wizard_line "  +       $(compose_part_label "$part")"
    lines=$((lines + 1))
  done
  WIZARD_IDS=(create back cancel)
  WIZARD_LABELS=("Create the kit" "Back" "Cancel")
  local status=0
  wizard_menu one create "Create it?" || status=$?
  if ((status == 0)); then
    case "$WIZARD_RESULT" in
      back) status=1 ;;
      cancel) status=2 ;;
    esac
  fi
  if ((status == 1)); then
    # The summary will be shown again; take this one away.
    printf '\033[%dA\r\033[J' "$lines" >&2
  fi
  return "$status"
}

# wizard_run <catalogue-file>
#
# Ask everything and leave the answers in AGENT_SEL_*. Returns non-zero when the
# user cancelled. Must not be called in a subshell: the answers are globals.
wizard_run() {
  local catalogue
  catalogue="$(jdks_list "$1")" || exit 1

  AGENT_SEL_AGENT="$AGENT_DEFAULT_NAME"
  AGENT_SEL_JDK="${catalogue%%[[:space:]]*}"
  AGENT_SEL_PARTS="vaadin playwright"

  wizard_terminal_prepare

  local step=0 status
  while ((step >= 0 && step < 4)); do
    status=0
    case "$step" in
      0) wizard_ask_agent || status=$? ;;
      1) wizard_ask_jdk "$catalogue" || status=$? ;;
      2) wizard_ask_parts || status=$? ;;
      3) wizard_ask_confirm || status=$? ;;
    esac
    case "$status" in
      0) step=$((step + 1)) ;;
      1) ((step == 0)) || step=$((step - 1)) ;;
      *) step=-1 ;;
    esac
  done

  wizard_terminal_restore
  ((step == 4))
}

# wizard_terminal_prepare / wizard_terminal_restore
#
# Hide the cursor and make sure Ctrl-C gives it back. `read -s` turns echo off,
# so the whole terminal state is saved, not just the cursor.
wizard_terminal_prepare() {
  WIZARD_TTY_STATE=""
  if [[ -t 0 ]]; then
    WIZARD_TTY_STATE="$(stty -g 2>/dev/null)" || WIZARD_TTY_STATE=""
    local size
    size="$(stty size 2>/dev/null)" || size=""
    # "0 0" is what a terminal that does not know its size reports.
    [[ "${size#* }" =~ ^[1-9][0-9]+$ ]] && WIZARD_WIDTH="${size#* }"
  fi
  printf '\033[?25l' >&2
  trap 'wizard_terminal_restore; printf "\n" >&2; exit 130' INT
  trap 'wizard_terminal_restore; exit 143' TERM
}

wizard_terminal_restore() {
  trap - INT TERM
  printf '\033[?25h' >&2
  [[ -z "$WIZARD_TTY_STATE" ]] || stty "$WIZARD_TTY_STATE" 2>/dev/null || true
}
