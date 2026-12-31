#!/usr/bin/env bats
#
# The Java version catalogue (presets/java-versions.conf) and its parser.

bats_require_minimum_version 1.5.0

setup() {
  load '../helpers/common'
  source "$AGENT_LIB/logging.sh"
  source "$AGENT_LIB/jdks.sh"
  TMP="$(make_tmpdir)"
  SHIPPED="$AGENT_REPO_ROOT/presets/java-versions.conf"
  CONF="$TMP/java.conf"
}

@test "the shipped catalogue parses" {
  run jdks_list "$SHIPPED"
  assert_success
}

@test "the shipped catalogue offers every LTS since 8 and the releases after the last one" {
  local ids id
  ids=" $(jdks_ids "$SHIPPED") "
  for id in temurin8 temurin11 temurin17 temurin21 temurin25 temurin26 temurin27 \
    jbr17 jbr21 jbr25; do
    [[ "$ids" == *" $id "* ]] || fail "$id is missing from:$ids"
  done
}

@test "JetBrains Runtime comes first, so the wizard preselects it" {
  run jdks_list "$SHIPPED"
  [[ "${lines[0]}" == "jbr25 "* ]] || fail "first line: ${lines[0]}"
}

@test "comments, blank lines, CRLF and a missing final newline are accepted" {
  printf '# c\n\njbr25 lts 25.0.1-b1.2 # note\r\ntemurin8   lts\tlatest' >"$CONF"
  run jdks_list "$CONF"
  assert_success
  assert_equal "$output" $'jbr25 lts 25.0.1-b1.2\ntemurin8 lts latest'
}

@test "a malformed line is an error that names its line number" {
  local bad
  for bad in 'openjdk25 lts latest' 'jbr25 lts latest' 'temurin25 yes latest' \
    'temurin25 lts' 'temurin25 lts latest extra' 'temurin25 lts 25.0.1' \
    'jbr25 lts 25$(id)-b1' 'jbr25 lts 25/../x-b1'; do
    printf '# c\n%s\n' "$bad" >"$CONF"
    run jdks_list "$CONF"
    assert_failure
    assert_output_contains "line 2"
  done
}

@test "an empty catalogue is an error" {
  printf '# nothing\n' >"$CONF"
  run jdks_list "$CONF"
  assert_failure
}

@test "the build of a JDK is looked up by its exact id" {
  printf 'jbr25 lts 25.0.1-b1.2\ntemurin25 lts latest\n' >"$CONF"
  assert_equal "$(jdks_build "$CONF" jbr25)" "25.0.1-b1.2"
  run jdks_build "$CONF" jbr2
  assert_failure
}

@test "only temurin<N> and jbr<N> look like a JDK id" {
  jdks_is_id temurin8
  jdks_is_id jbr25
  local bad
  for bad in vaadin generic jbr temurin jbr025 openjdk25 jbr25x ''; do
    ! jdks_is_id "$bad" || fail "'$bad' was taken for a JDK id"
  done
}

@test "labels name the vendor, LTS status and HotswapAgent" {
  assert_equal "$(jdks_label jbr25 lts)" "JetBrains Runtime 25 (LTS), with HotswapAgent"
  assert_equal "$(jdks_label temurin27 -)" "Eclipse Temurin 27"
}

@test "every shipped JDK can be downloaded (TASK_AGENT_NETWORK_TESTS=1)" {
  [[ -n "${TASK_AGENT_NETWORK_TESTS:-}" ]] ||
    skip "set TASK_AGENT_NETWORK_TESTS=1 to test against the real URLs"
  local id lts build arch url
  while read -r id lts build; do
    for arch in x64 aarch64; do
      case "$id" in
        jbr*) url="https://cache-redirector.jetbrains.com/intellij-jbr/jbr-${build%%-*}-linux-$arch-${build#*-}.tar.gz" ;;
        *) url="https://api.adoptium.net/v3/binary/latest/$(jdks_major "$id")/ga/linux/$arch/jdk/hotspot/normal/eclipse" ;;
      esac
      curl -fsSIL -o /dev/null "$url" || fail "$id ($arch) is not downloadable: $url"
    done
  done < <(jdks_list "$SHIPPED")
}
