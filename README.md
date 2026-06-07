# claude-agent-docker

Claude Code in `--dangerously-skip-permissions` mode, isolated in a Docker container.
The bypass is safe here: the agent only sees the mounted project directory, nothing else
on the machine.

## Usage

```bash
./run.sh                           # open Claude on the current directory
./run.sh ~/path/to/project         # open Claude on a given project
./run.sh . -p "run the tests and fix the failures"   # non-interactive
```

On first launch the image builds automatically (`docker build -t claude-agent .`).

## Recommended alias

Add to your `~/.zshrc` (or `~/.bashrc`):

```zsh
# Claude Code agent in a Docker container (bypass permissions, isolated)
# Usage:
#   cagent                                       # current directory
#   cagent ~/path/to/project                     # given project
#   cagent --effort max                          # args passed to claude (low|medium|high|xhigh|max)
#   cagent . -p "run the tests and fix them"     # non-interactive (print mode)
#   cagent --update                              # update claude in the image
# The 1st arg is only treated as the project dir if it is an existing directory.
alias cagent='~/path/to/claude-agent-docker/run.sh'
```

## Auth

Two options:

- **Claude subscription (recommended)**: on first run, `claude` offers the OAuth login in
  the terminal. Auth is persisted in the `claude-agent-config` Docker volume, so you only
  log in once.
- **API key**: export `ANTHROPIC_API_KEY` before `./run.sh`, it is passed to the container.

## Pushing to GitHub

To let the agent `git push`, export a GitHub token before launching — `run.sh` injects it as
a git credential helper for HTTPS remotes (via `GIT_CONFIG_*` env vars, so nothing is written
to disk and the token stays on the host):

```bash
export GITHUB_TOKEN=ghp_xxx     # create one at GitHub → Settings → Developer settings → PATs
cagent
```

The helper is only wired up when `GITHUB_TOKEN` is set, so runs without it are unaffected. Use a
fine-grained token scoped to the repos you actually push to. To make it permanent, add the
`export` line to your `~/.zshrc`.

For SSH remotes (`git@github.com:...`) instead, mount your keys read-only by adding
`-v "$HOME/.ssh":/home/agent/.ssh:ro` to the `docker run` in `run.sh` (less isolated: it exposes
all your SSH keys to the container).

## Notes

- The project is mounted at the same path as on the host (read/write) — it is the only
  part of the host that is accessible. The identical path lets Claude keep a separate
  conversation history per project (`--resume`/`--continue` work just like locally).
- Full network access by default (required: the agent must reach the Anthropic API —
  `--network none` would make it unusable). To restrict it, the right approach is an
  allowlist firewall inside the container (see Anthropic's official devcontainer).
- To reset auth/config: `docker volume rm claude-agent-config`.
- To rebuild after changing the Dockerfile: `docker build -t claude-agent .`

## Playwright / browser testing

The image ships the Chromium **OS libraries** (the only part that needs root, installed
once at build via `playwright install-deps`). They are stable across Playwright versions
and shared by every project, so any frontend agent is browser-ready out of the box.

The browser **binaries** are version-specific per project, so the agent installs the one
matching the project on first use — no root required:

```bash
npx playwright install chromium      # downloads the matching browser
npx playwright test                  # just works
```

Binaries land in the `claude-agent-playwright` volume (`PLAYWRIGHT_BROWSERS_PATH`), so they
are downloaded once and reused across runs and projects. Reset with
`docker volume rm claude-agent-playwright`. To add Firefox/WebKit libs too, change
`install-deps chromium` to `install-deps` in the Dockerfile and rebuild.

## Updating claude

The CLI is frozen into the image at build time (no self-update possible in a disposable
container). Two mechanisms:

- **Auto**: on each launch, if the image is older than 2 days (`MAX_AGE_DAYS` in
  `run.sh`), the npm layer is rebuilt before starting.
- **Manual**:

```bash
./run.sh --update    # or: cagent --update
```

This rebuilds only the `npm install` layer (via the `CACHEBUST` build arg); the apt
layers below stay cached. Auth is untouched (separate volume).
