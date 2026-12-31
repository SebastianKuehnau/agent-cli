#!/usr/bin/env bash
# The catalogue of JDKs `task-agent --init` offers: presets/java-versions.conf.
#
# The catalogue is data, not code, so that a new Java release is a one-line pull
# request. It is downloaded together with the kit template, and everything in it
# ends up in a generated shell script — which is why every field is validated
# here and a malformed line is an error rather than something to skip.

if [[ -n "${AGENT_JDKS_SH_LOADED:-}" ]]; then
  return 0
fi
AGENT_JDKS_SH_LOADED=1

# jdks_is_id <word> — does <word> have the shape of a JDK id?
#
# Shape only, no catalogue needed: this is how a kit selection is told apart
# from a preset name before anything is downloaded.
jdks_is_id() {
  [[ "$1" =~ ^(temurin|jbr)[1-9][0-9]*$ ]]
}

# jdks_list <catalogue-file>
#
# Print the catalogue as `<id> <lts|-> <build>` lines, validated, comments and
# blank lines removed. Dies on the first malformed line.
jdks_list() {
  local file="$1" line id lts build rest n=0 count=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    n=$((n + 1))
    line="${line%$'\r'}"
    line="${line%%#*}"
    read -r id lts build rest <<<"$line"
    [[ -n "$id" ]] || continue

    if ! jdks_is_id "$id" ||
      [[ "$lts" != "lts" && "$lts" != "-" ]] ||
      [[ -n "$rest" ]] ||
      ! jdks_is_build "$id" "$build"; then
      die "Malformed line $n in the Java version catalogue:" "  $line"
    fi
    printf '%s %s %s\n' "$id" "$lts" "$build"
    count=$((count + 1))
  done <"$file"
  ((count > 0)) || die "The Java version catalogue lists no JDK."
}

# jdks_is_build <id> <build>
jdks_is_build() {
  case "$1" in
    temurin*) [[ "$2" == "latest" ]] ;;
    jbr*) [[ "$2" =~ ^[0-9]+(\.[0-9]+)*-b[0-9]+(\.[0-9]+)*$ ]] ;;
    *) return 1 ;;
  esac
}

# jdks_build <catalogue-file> <id> — print the build of one JDK, or fail.
jdks_build() {
  local list id lts build
  list="$(jdks_list "$1")" || exit 1
  while read -r id lts build; do
    if [[ "$id" == "$2" ]]; then
      printf '%s' "$build"
      return 0
    fi
  done <<<"$list"
  return 1
}

# jdks_ids <catalogue-file> — all ids on one line, for error messages.
jdks_ids() {
  local list id lts build out=""
  list="$(jdks_list "$1")" || exit 1
  while read -r id lts build; do
    out="$out $id"
  done <<<"$list"
  printf '%s' "${out# }"
}

# jdks_major <id>
jdks_major() {
  local id="${1#temurin}"
  printf '%s' "${id#jbr}"
}

# jdks_label <id> <lts|-> — how the wizard shows it.
jdks_label() {
  local major label
  major="$(jdks_major "$1")"
  case "$1" in
    jbr*) label="JetBrains Runtime $major" ;;
    *) label="Eclipse Temurin $major" ;;
  esac
  [[ "$2" == "lts" ]] && label="$label (LTS)"
  [[ "$1" == jbr* ]] && label="$label, with HotswapAgent"
  printf '%s' "$label"
}
