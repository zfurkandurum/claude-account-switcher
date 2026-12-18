#!/bin/bash
# Claude Account Switcher wrapper.
# The Claude Code extension runs: wrapper <bundled claude binary> <claude args...>
#
# ~/.claude-switcher/active holds one of:
#   max          default login in ~/.claude (never modified)
#   sub:<name>   extra subscription account, own config dir (logged in once)
#   api:<name>   API key from the macOS Keychain, own config dir; if <cfg>/endpoint exists the
#                key is used as ANTHROPIC_AUTH_TOKEN against that base URL (optional <cfg>/model)
#   <name>       legacy (v0.1) form, treated as api:<name>
DIR="${CLAUDE_SWITCHER_DIR:-$HOME/.claude-switcher}"
SHARED="settings.json settings.local.json CLAUDE.md skills agents commands plugins ide"
# Conversation data: shared so a chat started under one profile can be resumed under another.
HISTORY="projects file-history"

active=""
[ -f "$DIR/active" ] && active="$(tr -d '\n' < "$DIR/active")"
[ -z "$active" ] && active="max"

link_shared() { # $1 = config dir; share settings/skills/IDE link with ~/.claude
  mkdir -p "$1"
  for f in $SHARED; do
    [ -e "$HOME/.claude/$f" ] && [ ! -e "$1/$f" ] && ln -s "$HOME/.claude/$f" "$1/$f"
  done
  for f in $HISTORY; do
    [ -L "$1/$f" ] && continue
    mkdir -p "$HOME/.claude/$f"
    # v0.2 profiles kept their own copy: merge it into ~/.claude (never overwriting), then link.
    if [ -d "$1/$f" ]; then
      cp -Rn "$1/$f/." "$HOME/.claude/$f/" 2>/dev/null && rm -rf "${1:?}/$f" || continue
    fi
    [ -e "$1/$f" ] || ln -s "$HOME/.claude/$f" "$1/$f"
  done
}

valid_name() { [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$ ]]; }

case "$active" in
  max)
    unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN
    ;;
  sub:*)
    name="${active#sub:}"
    valid_name "$name" || { echo "claude-switcher: invalid profile name '$name'" >&2; exit 1; }
    cfg="$DIR/accounts/$name"
    link_shared "$cfg"
    unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN
    export CLAUDE_CONFIG_DIR="$cfg"
    ;;
  *)
    name="${active#api:}"
    valid_name "$name" || { echo "claude-switcher: invalid profile name '$name'" >&2; exit 1; }
    key="$(security find-generic-password -s claude-switcher -a "$name" -w 2>/dev/null)"
    if [ -z "$key" ]; then
      echo "claude-switcher: no API key found in Keychain for profile '$name'. Switch profile or re-add the key." >&2
      exit 1
    fi
    # Claude Code only honours ANTHROPIC_API_KEY once its last 20 chars are listed as
    # approved in the config dir's .claude.json, so API profiles get their own config dir.
    cfg="$DIR/api-config/$name"
    link_shared "$cfg"
    tail20="${key: -20}"
    export CLAUDE_CONFIG_DIR="$cfg"
    if [ -s "$cfg/endpoint" ]; then
      # Custom Anthropic-compatible gateway: the key goes out as a bearer token to that URL.
      unset ANTHROPIC_API_KEY
      # An "approved" key makes Claude Code warn about a conflict with ANTHROPIC_AUTH_TOKEN: drop it.
      if grep -qs "$tail20" "$cfg/.claude.json"; then
        perl -0pi -e 's/"\Q'"$tail20"'\E",?\s*//g' "$cfg/.claude.json" 2>/dev/null
      fi
      [ -f "$cfg/.claude.json" ] || printf '{"hasCompletedOnboarding":true}\n' > "$cfg/.claude.json"
      export ANTHROPIC_BASE_URL="$(tr -d '\n' < "$cfg/endpoint")"
      export ANTHROPIC_AUTH_TOKEN="$key"
      [ -s "$cfg/model" ] && export ANTHROPIC_MODEL="$(tr -d '\n' < "$cfg/model")"
    else
      unset ANTHROPIC_BASE_URL
      if ! grep -qs "$tail20" "$cfg/.claude.json"; then
        printf '{"hasCompletedOnboarding":true,"customApiKeyResponses":{"approved":["%s"],"rejected":[]}}\n' "$tail20" > "$cfg/.claude.json"
      fi
      export ANTHROPIC_API_KEY="$key"
    fi
    ;;
esac

exec "$@"
