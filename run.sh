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

# --update: invalidate the npm layer to install the latest claude version
if [[ "${1:-}" == "--update" ]]; then
  echo ">> Updating claude in image $IMAGE..."
  docker build -t "$IMAGE" --build-arg CACHEBUST="$(date +%s)" "$SCRIPT_DIR"
  docker run --rm "$IMAGE" --version
  exit 0
fi

# Build the image if missing; otherwise auto-update claude if the image is older than 2 days
MAX_AGE_DAYS=2
if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  echo ">> Building image $IMAGE..."
  docker build -t "$IMAGE" "$SCRIPT_DIR"
else
  created="$(docker image inspect -f '{{.Created}}' "$IMAGE")"
  created="${created%%.*}"; created="${created%Z}"
  created_epoch="$(date -j -u -f '%Y-%m-%dT%H:%M:%S' "$created" +%s 2>/dev/null \
    || date -u -d "$created" +%s 2>/dev/null || echo 0)"
  if (( created_epoch > 0 && $(date -u +%s) - created_epoch > MAX_AGE_DAYS * 86400 )); then
    echo ">> Image $IMAGE is older than ${MAX_AGE_DAYS} days, updating claude..."
    docker build -t "$IMAGE" --build-arg CACHEBUST="$(date +%s)" "$SCRIPT_DIR"
  fi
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
  ${CLAUDE_CODE_DISABLE_MOUSE:+-e CLAUDE_CODE_DISABLE_MOUSE} \
  ${GITHUB_TOKEN:+-e GITHUB_TOKEN} \
  ${GITHUB_TOKEN:+-e GIT_CONFIG_COUNT=1} \
  ${GITHUB_TOKEN:+-e GIT_CONFIG_KEY_0=credential.helper} \
  ${GITHUB_TOKEN:+-e "GIT_CONFIG_VALUE_0=!f() { echo username=x-access-token; echo password=\$GITHUB_TOKEN; }; f"} \
  "$IMAGE" "$@"
