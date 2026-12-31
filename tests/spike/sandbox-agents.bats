#!/usr/bin/env bats
#
# Spike: does a composed kit deliver what it promises, for every agent?
#
# tests/spike/kit-validate.bats shows that sbx accepts the kits. This one builds
# a real sandbox per agent, because the following can only be seen in one:
#
#   1. The install phase's network allowlist suffices for the JDK, HotswapAgent,
#      the plugins and Playwright. It does not include the global sbx policy.
#   2. HTTPS from Java works through the sbx proxy, i.e. the truststore written
#      with p11-kit knows the proxy's certificate.
#   3. HOTSWAP_OPTS reaches the agent's environment and swaps a class without a
#      debugger.
#   4. sbx passes the kit's agent-context on to this agent.
#   5. Re-attaching with the agent named is accepted — for antigravity that is a
#      published kit reference, not a short name.
#   6. Port 8080 is published, and the runtime allowlist lets Docker pull.
#
# One test per agent that reports every failed check, since building the sandbox
# is the slow part. Run one agent with:
#
#   bats -f codex tests/spike/sandbox-agents.bats

bats_require_minimum_version 1.5.0

setup() {
  load '../helpers/common'

  if ! command -v sbx >/dev/null 2>&1; then
    skip "sbx is not installed — Docker Sandboxes required for the spike"
  fi
  if ! sbx ls >/dev/null 2>&1; then
    skip "sbx is installed but not usable (is the Docker Sandboxes daemon running?)"
  fi
  if [[ "$(uname -s)" == "Linux" && ! -e /dev/kvm ]]; then
    skip "no /dev/kvm — sbx cannot start a sandbox here"
  fi

  local module
  for module in logging naming agents sandbox jdks compose; do
    source "$AGENT_LIB/$module.sh"
  done

  TMP="$(make_tmpdir)"
  REPO="$TMP/spike-agents-app"
  make_repo "$REPO" >/dev/null
  mkdir -p "$REPO/.sbx/kit"
  SANDBOX=""
  FAILED=""
}

teardown() {
  [[ -z "${SANDBOX:-}" ]] || sbx rm --force "$SANDBOX" >/dev/null 2>&1 || true
}

# check <name> <command> — run a command in the sandbox's login shell and note a
# failure instead of stopping at it.
check() {
  local out
  if out="$(sbx exec -w "$REPO" "$SANDBOX" bash -lc "$2" 2>&1)"; then
    printf '# ok: %s\n' "$1" >&3
  else
    printf '# FAILED: %s\n%s\n' "$1" "$(tail -n 15 <<<"$out" | sed 's/^/#   /')" >&3
    FAILED="$FAILED [$1]"
  fi
}

# try_agent <selection> <plugin-list-command>
try_agent() {
  compose_parse "$1"
  compose_render "$AGENT_REPO_ROOT/presets/template/spec.yaml" \
    "$(jdks_build "$AGENT_REPO_ROOT/presets/java-versions.conf" "$AGENT_SEL_JDK")" \
    spike-agents-app >"$REPO/.sbx/kit/spec.yaml"

  sandbox_use_agent "$AGENT_SEL_AGENT"
  SANDBOX="agent-cli-spike-$AGENT_SEL_AGENT"
  sbx rm --force "$SANDBOX" >/dev/null 2>&1 || true
  sandbox_create "$SANDBOX" "$REPO/.sbx/kit" "$REPO"

  cat >"$REPO/Net.java" <<'EOF'
import java.net.*;
public class Net { public static void main(String[] a) throws Exception {
  int s = ((HttpURLConnection) new URL("https://repo.maven.apache.org/maven2/").openConnection()).getResponseCode();
  if (s != 200) throw new Exception("status " + s);
} }
EOF
  # Prints its version every 200 ms for 20 s; the test recompiles it meanwhile.
  cat >"$REPO/Loop.java" <<'EOF'
public class Loop { static String v() { return "before"; }
  public static void main(String[] a) throws Exception {
    for (int i = 0; i < 100; i++) { System.out.println(v()); Thread.sleep(200); } } }
EOF

  check "java is on PATH and is JAVA_HOME" \
    '[ "$(readlink -f "$(command -v java)")" = "$(readlink -f "$JAVA_HOME/bin/java")" ]'
  check "HTTPS from Java through the proxy" \
    'mkdir -p /tmp/net && javac -d /tmp/net Net.java && java -cp /tmp/net Net'
  check "a recompiled class is swapped in" '
    mkdir -p /tmp/loop && javac -d /tmp/loop Loop.java || exit 1
    java $HOTSWAP_OPTS -cp /tmp/loop Loop >/tmp/loop.log 2>&1 & pid=$!
    sleep 5; mkdir -p /tmp/src; sed s/before/after/ Loop.java >/tmp/src/Loop.java
    javac -d /tmp/loop /tmp/src/Loop.java; wait $pid
    grep -qx before /tmp/loop.log && grep -qx after /tmp/loop.log || { cat /tmp/loop.log; exit 1; }'
  check "the agent is told about HotswapAgent" \
    'grep -rls "Hotswapping Java classes" "$HOME" "$(dirname "$PWD")" --include="*.md" | grep .'
  check "the Vaadin plugin is installed" "$2 | grep vaadin-skills"
  check "the general skills are installed" "$2 | grep mattpocock-skills"
  check "the Playwright browser is the agent's" 'ls "$HOME/.cache/ms-playwright" | grep chromium'
  check "Docker pulls and runs an image" 'docker run --rm hello-world'

  if ! sbx port ls "$SANDBOX" 2>&1 | grep -q 8080; then
    printf '# FAILED: port 8080 is published\n' >&3
    FAILED="$FAILED [port 8080]"
  fi

  sandbox_build_attach_argv "$SANDBOX"
  if ! "${AGENT_SBX_ARGV[@]}" -- --version >"$TMP/attach.log" 2>&1; then
    printf '# FAILED: re-attach\n%s\n' "$(sed 's/^/#   /' "$TMP/attach.log")" >&3
    FAILED="$FAILED [re-attach]"
  fi

  [[ -z "$FAILED" ]] || fail "failed for $AGENT_SEL_AGENT:$FAILED"
}

@test "claude: a kit with everything works" {
  try_agent jbr25-vaadin-playwright-skills-statusline-docker-port8080 "claude plugin list"
}

@test "codex: a kit with everything works" {
  # Its list also names plugins that are merely available.
  try_agent codex-jbr25-vaadin-playwright-skills-docker-port8080 \
    "codex plugin list | grep 'installed, enabled'"
}

@test "copilot: a kit with everything works" {
  try_agent copilot-jbr25-vaadin-playwright-skills-docker-port8080 "copilot plugin list"
}

@test "antigravity: a kit with everything works" {
  try_agent antigravity-jbr25-vaadin-playwright-skills-docker-port8080 "agy plugin list"
}

@test "temurin8: the oldest JDK works too" {
  compose_parse temurin8
  compose_render "$AGENT_REPO_ROOT/presets/template/spec.yaml" latest \
    spike-agents-app >"$REPO/.sbx/kit/spec.yaml"
  sandbox_use_agent claude
  SANDBOX="agent-cli-spike-temurin8"
  sbx rm --force "$SANDBOX" >/dev/null 2>&1 || true
  sandbox_create "$SANDBOX" "$REPO/.sbx/kit" "$REPO"
  check "it is Java 8" 'java -version 2>&1 | grep "1\.8\."'
  [[ -z "$FAILED" ]] || fail "failed:$FAILED"
}
