#!/usr/bin/env bash
# Run Claude Code in bypass-permissions mode inside a Docker container.
#
# Usage:
#   ./run.sh [project-dir] [claude args...]
#
# Examples:
#   ./run.sh                          # mount the current directory
#   ./run.sh ~/path/to/project        # mount a given project
#   ./run.sh . -p "fix the tests"     # non-interactive (print) mode
#   ./run.sh --update                 # update claude (rebuild the npm layer)
set -euo pipefail

IMAGE="claude-agent"
CONFIG_VOLUME="claude-agent-config"   # persists auth/config across runs
PW_VOLUME="claude-agent-playwright"   # persists Playwright browser binaries across runs/projects
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Latest claude version published on npm (empty if offline). Keeping the CLI current is what
# keeps model aliases current: `opus` is resolved by the CLI, so a stale image silently keeps
# selecting the previous generation of models even when /model says otherwise.
latest_claude_version() {
  local json
  json="$(curl -fsSL --max-time 5 \
    https://registry.npmjs.org/@anthropic-ai/claude-code/latest 2>/dev/null)" || return 1
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$json" | jq -re '.version'
  else
    printf '%s' "$json" | sed -n 's/.*"version":"\([^"]*\)".*/\1/p' | grep .
  fi
}

# claude version baked into the current image (empty if the image is missing or unlabelled)
image_claude_version() {
  docker image inspect -f '{{index .Config.Labels "claude.version"}}' "$IMAGE" 2>/dev/null
}

build_image() {  # build_image <version-or-empty>
  if [[ -n "${1:-}" ]]; then
    docker build -t "$IMAGE" --build-arg CLAUDE_VERSION="$1" "$SCRIPT_DIR"
  else
    docker build -t "$IMAGE" "$SCRIPT_DIR"
  fi
}

# --update: force a rebuild on the latest published version
if [[ "${1:-}" == "--update" ]]; then
  latest="$(latest_claude_version || true)"
  if [[ -z "$latest" ]]; then
    echo ">> Cannot reach the npm registry, aborting update." >&2
    exit 1
  fi
  echo ">> Updating claude to $latest in image $IMAGE..."
  build_image "$latest"
  docker run --rm "$IMAGE" --version
  exit 0
fi

# On every launch: make sure the image carries the latest published claude.
# The version comparison is a label read (instant), so the common case costs nothing.
latest="$(latest_claude_version || true)"
current="$(image_claude_version || true)"
if [[ -z "$current" ]]; then
  echo ">> Building image $IMAGE${latest:+ (claude $latest)}..."
  build_image "$latest"
elif [[ -z "$latest" ]]; then
  echo ">> npm registry unreachable, keeping claude $current." >&2
elif [[ "$current" != "$latest" ]]; then
  echo ">> claude $current -> $latest, updating image $IMAGE..."
  build_image "$latest"
fi

# First arg = project dir if it exists, otherwise current directory
PROJECT_DIR="$(pwd)"
if [[ $# -gt 0 && -d "$1" ]]; then
  PROJECT_DIR="$(cd "$1" && pwd)"
  shift
fi

# -it only when attached to a real terminal (allows scripting: cagent . -p "..." | jq)
TTY_FLAGS=""
[[ -t 0 && -t 1 ]] && TTY_FLAGS="-it"

# Mounted at the same path as on the host: Claude keys conversation history
# by project path, so each project keeps its own separate history (--resume, etc.)
exec docker run $TTY_FLAGS --rm \
  -v "$PROJECT_DIR":"$PROJECT_DIR" \
  -w "$PROJECT_DIR" \
  -v "$CONFIG_VOLUME":/home/agent/.claude \
  -v "$PW_VOLUME":/home/agent/.cache/ms-playwright \
  ${ANTHROPIC_API_KEY:+-e ANTHROPIC_API_KEY} \
  ${ANTHROPIC_MODEL:+-e ANTHROPIC_MODEL} \
  ${CLAUDE_CODE_DISABLE_MOUSE:+-e CLAUDE_CODE_DISABLE_MOUSE} \
  ${GITHUB_TOKEN:+-e GITHUB_TOKEN} \
  ${GITHUB_TOKEN:+-e GIT_CONFIG_COUNT=1} \
  ${GITHUB_TOKEN:+-e GIT_CONFIG_KEY_0=credential.helper} \
  ${GITHUB_TOKEN:+-e "GIT_CONFIG_VALUE_0=!f() { echo username=x-access-token; echo password=\$GITHUB_TOKEN; }; f"} \
  "$IMAGE" "$@"
