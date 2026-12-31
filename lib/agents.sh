#!/usr/bin/env bash
# The AI coding agents a project kit can be made for.
#
# Everything task-agent itself has to know about an agent is in this table: its
# name, what `sbx` calls it, and how to sign in to it. How to install plugins
# for it or where it reads instructions from is kit content, and lives in
# presets/template/spec.yaml.
#
# Gemini CLI is missing on purpose. sbx v0.53.0 retired it, and the last kit
# published for it is schema v2, which sbx refuses to combine with a v3 project
# kit. Antigravity is Google's successor and uses the same stored secret.

if [[ -n "${AGENT_AGENTS_SH_LOADED:-}" ]]; then
  return 0
fi
AGENT_AGENTS_SH_LOADED=1

# In menu order; the first one is the default.
# shellcheck disable=SC2034  # both are read by other modules.
readonly AGENT_NAMES="claude codex copilot antigravity"
# shellcheck disable=SC2034
readonly AGENT_DEFAULT_NAME="claude"

# agents_is_known <name>
agents_is_known() {
  case "$1" in
    claude | codex | copilot | antigravity) return 0 ;;
    *) return 1 ;;
  esac
}

# agents_label <name>
agents_label() {
  case "$1" in
    claude) printf 'Claude Code' ;;
    codex) printf 'OpenAI Codex' ;;
    copilot) printf 'GitHub Copilot CLI' ;;
    antigravity) printf 'Google Antigravity (successor of Gemini CLI)' ;;
  esac
}

# agents_sbx_ref <name> — what `sbx create` and `sbx run` are given.
#
# Antigravity has no built-in short name (sbx v0.57.0), so it is named by the
# published kit that Docker's own documentation uses.
agents_sbx_ref() {
  case "$1" in
    antigravity) printf 'docker.io/sbx/antigravity:latest' ;;
    *) printf '%s' "$1" ;;
  esac
}

# agents_login_hint <name> — the one-time host command that signs the agent in,
# or nothing when sbx handles it by itself.
agents_login_hint() {
  # shellcheck disable=SC2016  # printed for the user to run, not expanded here.
  case "$1" in
    codex) printf 'sbx secret set openai --oauth' ;;
    copilot) printf 'sbx secret set github --command "$(command -v gh) auth token" --refresh on-demand' ;;
    antigravity) printf 'sbx secret set google' ;;
  esac
}
