# docker-ai-coder

Container configurations for AI coding agents

[![CI](https://github.com/dceoy/docker-ai-coder/actions/workflows/ci.yml/badge.svg)](https://github.com/dceoy/docker-ai-coder/actions/workflows/ci.yml)

## Docker image

The image builds on the Docker Hardened Images Sandbox template
`dhi.io/sbx-templates:shell-docker` (Debian 13). It inherits the template's
non-root `agent` user (UID/GID 1000, home `/home/agent`, passwordless sudo),
APT toolchain, and Docker Engine.

Pull the published image from
[Docker Hub](https://hub.docker.com/r/dceoy/ai-coder):

```sh
docker image pull dceoy/ai-coder:latest
```

The published image is `linux/arm64` only. The Dockerfile also builds for
`linux/amd64`, and CI checks that build on pull requests. On an `amd64` host,
build locally instead of pulling (the pulled image fails there with
`exec format error`). The build needs a Docker Hub login for DHI and
`GH_TOKEN` for the build secret:

```sh
docker login dhi.io
docker compose build
```

In GitHub Actions, the repository secret `DOCKER_TOKEN` (a Docker Hub access
token) authenticates to both `dhi.io` and `docker.io`.

The image can also be used as a Docker Sandboxes (`sbx`) template. Its default
`herdr server` command and entrypoint work the same way as under Compose:

```sh
sbx run -t dceoy/ai-coder:latest shell <workspace>
```

## Hermes Agent

Hermes Agent is installed with its upstream installer at the version in
`mise.toml`. The `hermes` service uses the `hermes` Compose profile and shares
the `home-data` volume under `/home/agent` with `herdr`; Hermes stores its
state in `~/.hermes` (`HERMES_HOME`) and Codex in `~/.codex` (`CODEX_HOME`).

Before setup, and after each upgrade, check
`docker compose run --rm hermes which -a hermes`. The image launcher is
`/usr/local/bin/hermes`; if an old `~/.local/bin/hermes` in `home-data`
shadows it (it comes first on `PATH`), inspect it and move it aside.

### Codex App Server setup

Hermes hands each turn to `codex app-server`, which it starts locally over
stdio (no extra service or port). Only Codex signs in, with a ChatGPT
subscription; Hermes needs no Nous account and no OpenAI login of its own.

On a fresh `home-data` volume, the image seeds the required Codex App Server
defaults (`model.provider=openai`, `model.openai_runtime=codex_app_server`,
`model.codex_bin=/opt/cli/node_modules/.bin/codex`, `terminal.cwd=/workspace`,
and the Hermes-managed block in `~/.codex/config.toml`). Sign in to Codex and
select a model your ChatGPT plan allows:

```sh
docker compose run --rm hermes codex login --device-auth
docker compose run --rm hermes codex login status
docker compose run --rm hermes hermes config set model.default <model>
```

On an existing `home-data` volume (where seeded defaults do not overwrite your
files), or after changing Hermes MCP servers or installing Codex plugins,
apply the settings and regenerate the managed block in `~/.codex/config.toml`:

```sh
docker compose run --rm hermes hermes config set model.provider openai
docker compose run --rm hermes hermes config set model.openai_runtime codex_app_server
docker compose run --rm hermes hermes config set model.codex_bin /opt/cli/node_modules/.bin/codex
docker compose run --rm hermes hermes config set terminal.cwd /workspace
docker compose run --rm hermes hermes codex-runtime migrate
```

- `<model>` must be a model your ChatGPT plan allows in Codex (for example
  `gpt-6-luna`). Codex rejects other models for ChatGPT sign-in.
- Use `openai`, not `openai-codex`: with `openai-codex`, Hermes also requires
  its own ChatGPT login (`hermes auth add openai-codex`).
- `codex-runtime migrate` writes `default_permissions = ":workspace"`, the
  `hermes-tools` MCP callback, Hermes MCP servers, and installed Codex plugins
  into the `# managed by hermes-agent` block of `~/.codex/config.toml`,
  preserving edits outside that block (such as overriding
  `default_permissions = ":read-only"`). Runtime changes take effect in the
  next session.
- Chat turns run through Codex. Hermes's auxiliary model tasks (side calls
  outside the Codex turn) go to the OpenAI API, so they need `OPENAI_API_KEY`
  (stored in `~/.hermes/.env` with
  `hermes config set OPENAI_API_KEY <key>`) or an `auxiliary.<task>.provider`
  setting.

### Verify sandbox writes and approvals

Test on the deployment host with `cap_drop: ALL` and `no-new-privileges`
unchanged. Use fresh filenames for both probes.

1. Start `docker compose run --rm hermes hermes chat`. Use `/model --runtime`
   to confirm `codex_app_server`, then ask Codex to run
   `pwd && touch /workspace/.codex-write-test` in its sandbox. Expect
   `/workspace`. In a second host shell in the repository, verify and clean
   up with `test -f .codex-write-test && rm .codex-write-test`.
2. Ask Codex to request approval to run `touch /home/agent/.codex-deny-test`
   outside the workspace and stop if denied. Choose **Deny** at the Hermes
   prompt. Expect a rejection and verify the file is absent with
   `docker compose run --rm hermes test ! -e /home/agent/.codex-deny-test`.
3. If the prompt never appears, the denial check is inconclusive. If writes
   fail, check bind mount permissions and host support for sandboxed user
   namespaces. Keep the sandbox and container restrictions enabled.

### Interactive CLI and TUI

Start an interactive chat session directly against `/workspace`:

```sh
docker compose run --rm hermes hermes chat
```

To attach a terminal UI to a running gateway container:

```sh
docker compose exec -it hermes hermes --tui
```

### Messaging gateway

Configure a messaging platform, then start the gateway:

```sh
docker compose run --rm hermes hermes gateway setup
docker compose up -d hermes
```

### Browser UI (Webapp)

The gateway also serves the Desktop-style Webapp built into the image
(`/opt/cli/hermes/apps/desktop/dist-webapp`). Compose binds port `9120` to the
host's loopback interface (`http://127.0.0.1:9120`). Because the Webapp
listens on `0.0.0.0` inside Docker, Hermes serves it only with a sign-in
provider.

Add credentials to your local `.env` (gitignored; protect it with
`chmod 600 .env` and never commit it). Generate the password with
`openssl rand -hex 24` and the session-signing secret with
`openssl rand -hex 32`:

```dotenv
HERMES_UI_USER=admin
HERMES_UI_PASSWORD=<generated-password>
HERMES_UI_SECRET=<generated-session-secret>
```

Enable the Webapp in `~/.hermes` and restart the gateway:

```sh
docker compose run --rm hermes hermes config set webapp.enabled true
docker compose run --rm hermes hermes config set webapp.host 0.0.0.0
docker compose run --rm hermes hermes config set webapp.port 9120
docker compose run --rm hermes hermes config set webapp.public_url http://localhost:9120
docker compose up -d --force-recreate hermes
docker compose exec hermes hermes webapp --status
```

Open `http://localhost:9120` on the Docker host and sign in. For a remote
Docker host, keep the port private and forward it over SSH:

```sh
ssh -L 9120:127.0.0.1:9120 user@remote-host
```

The management Dashboard (port 9119) is not enabled: the image uses `tini`,
not the upstream image's s6 supervisor.

## Runtime isolation

`herdr` and `hermes` (through Compose `extends`) run as the unprivileged
`agent` user, drop all Linux capabilities, and set `no-new-privileges`.

`AI_CODER_PIDS_LIMIT` sets each service's PIDs cgroup limit. It defaults to
`-1` (unlimited) so parallel agents and Chromium workers keep working; set a
limit, for example `AI_CODER_PIDS_LIMIT=2048 docker compose up -d`, after
measuring task counts under representative workloads.

These settings do **not** isolate credentials between agents: the shared
`home-data` volume may hold CLI login state, and `GH_TOKEN` is available to
the services that receive it. Do not run untrusted multi-tenant workloads
under this configuration.

## Image layout

- **Home:** at runtime, `HOME` is `/home/agent` on the `home-data` volume,
  `HERMES_HOME` is `/home/agent/.hermes`, and `CODEX_HOME` is
  `/home/agent/.codex`. On a volume's first start, `entrypoint.sh` seeds
  missing files from `/opt/agent` (including `~/.codex/config.toml`). When the
  image's Hermes version changes, it replaces `~/.hermes/installs` and
  `~/.hermes/tools` from `/opt/cli/hermes-home` (keeping declined-dependency
  records) and adds missing files (including the default `~/.hermes/config.yaml`)
  without overwriting your config or state. It serializes this with `flock`
  and registers `/workspace` as a Git safe directory. Do not use
  `docker compose down -v` if you want to keep your configuration.
- **Tools:** Mise manages Go, Rust, and standalone CLIs (including AWS CLI v2
  and Google Cloud CLI) under `/opt/cli/.mise`; Rust uses
  `RUSTUP_HOME=/opt/cli/rustup` and `CARGO_HOME=/opt/cli/cargo`. pnpm lives
  under `/opt/pnpm`, uv under `/usr/local/bin`, and uv-managed Python under
  `/opt/uv/python`. The pnpm and uv project environments live in `/opt/cli`,
  outside the home volume. Playwright Chromium is in `/opt/cli/ms-playwright`.
- **Shell:** At build time, the Dockerfile downloads `zshrc` from
  [dceoy/ansible-dev-server](https://github.com/dceoy/ansible-dev-server) and appends the
  [litmus](https://github.com/dceoy/litmus-zsh-theme) prompt, without Oh My
  Zsh. An existing volume keeps its old `~/.zshrc`; to switch, run
  `cp /opt/agent/.zshrc ~/.zshrc` in the container and start a new shell.
- **Agent config and skills:** installed into `/opt/agent` at build time.
  Skills are stored once in `~/.agents/skills` and linked into the Claude Code
  and Codex skill directories. They include
  [Modern Web Guidance](https://github.com/GoogleChrome/modern-web-guidance),
  for example
  `npx modern-web-guidance@latest search "responsive data table"`.
- **Build inputs:** the Dockerfile stages files with BuildKit
  `RUN --mount=type=bind`, not `COPY` or `ADD`.

## Dependencies

Install the latest pnpm and uv with their official installers, then install
the locked tools and dependencies:

```sh
mise install --locked
pnpm install --frozen-lockfile
uv sync --locked --no-dev
```

pnpm also installs the pinned Node runtime and npm CLI from `package.json`, so
no system Node.js, npm, or Python packages are needed. Add
`node_modules/.bin` and `.venv/bin` to your `PATH`.

To refresh dependencies within declared constraints:

```sh
pnpm update --lockfile-only --ignore-scripts --no-save
uv lock --upgrade
```

Update a standalone tool with `mise lock --bump <tool>` and commit `mise.lock`
with `mise.toml`. Dependabot checks dependencies daily, and the pnpm and uv
resolvers exclude releases newer than one day.
