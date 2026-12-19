# docker-ai-coder

Container configurations for AI coding agents

[![CI](https://github.com/dceoy/docker-ai-coder/actions/workflows/ci.yml/badge.svg)](https://github.com/dceoy/docker-ai-coder/actions/workflows/ci.yml)

## Docker Hardened Images

The image builds on the Docker Hardened Images Sandbox template `dhi.io/sbx-templates:shell-docker` (Debian 13), so it can also be used as a Docker Sandboxes (`sbx`) template. It inherits the template's non-root `agent` user (UID/GID 1000, home `/home/agent`, passwordless sudo), APT toolchain, and Docker Engine for use inside a sandbox. Authenticate with Docker Hub credentials before building locally:

```sh
docker login dhi.io
```

For GitHub Actions builds, configure the repository secret `DOCKER_TOKEN` with a Docker Hub access token. The reusable workflow uses it to authenticate to both DHI (`dhi.io`) and Docker Hub (`docker.io`) before publishing the image.

## Docker image

Pull the image from [Docker Hub](https://hub.docker.com/r/dceoy/ai-coder).

```sh
docker image pull dceoy/ai-coder:latest
```

The published image is built for `linux/arm64` only. The Dockerfile also
builds for `linux/amd64`, and CI checks that build on pull requests. On an
`amd64` host, build the image locally with `docker compose build` (this
needs the `dhi.io` login above and `GH_TOKEN` set for the build secret)
instead of pulling it; the pulled image fails there with `exec format error`.

### Docker Sandboxes (`sbx`)

Because the image layers on `shell-docker`, it can be used directly as an
`sbx` template with the default `herdr server` command, and its entrypoint
seeds the sandbox home from the image on first start just as under Compose:

```sh
sbx run -t dceoy/ai-coder:latest shell <workspace>
```

## Hermes Agent

Hermes Agent is installed with its upstream installer at the version in
`mise.toml`. Herdr and Hermes share the `home-data` volume under `/home/agent`.
Hermes stores its state in `~/.hermes`, and Codex stores its state in `~/.codex`.
Hermes starts `codex app-server` locally over stdio. No separate service or port
is needed.

On upgrades, check `docker compose run --rm hermes which -a hermes`.
If an old `~/.local/bin/hermes` in `home-data` shadows the image launcher,
inspect it and move it aside before setup. The image launcher is
`/usr/local/bin/hermes`.

### Enable the Codex App Server runtime

Hermes can use the Codex App Server as its engine. In this mode only Codex
signs in (with a ChatGPT subscription): Hermes sends each turn to
`codex app-server` and uses no Nous account and no OpenAI login of its own.

Sign in to Codex and check the login:

```sh
docker compose run --rm hermes codex login --device-auth
docker compose run --rm hermes codex login status
```

Select the `openai` provider and a model available to your account, enable
the runtime, and migrate Hermes MCP servers and plugins into the managed
section of `~/.codex/config.toml`. The runtime takes effect in the next
session.

```sh
docker compose run --rm hermes hermes config set model.provider openai
docker compose run --rm hermes hermes config set model.default <model>
docker compose run --rm hermes hermes config set model.openai_runtime codex_app_server
docker compose run --rm hermes hermes codex-runtime migrate
docker compose run --rm hermes hermes config set terminal.cwd /workspace
```

Use `openai`, not `openai-codex`: with `openai-codex`, Hermes also requires
its own ChatGPT login (`hermes auth add openai-codex`) before it hands the
turn to Codex. Chat turns run through Codex, but Hermes's auxiliary model
tasks (side calls outside the Codex turn) go to the OpenAI API, so they need
`OPENAI_API_KEY` or an `auxiliary.<task>.provider` setting.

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

### Start the messaging gateway

Configure a messaging platform before starting the gateway:

```sh
docker compose run --rm hermes hermes gateway setup
docker compose up -d hermes
```

### Browser UI (Webapp)

The Hermes gateway can serve the Desktop-style Webapp without another service.
The image builds the Webapp bundle at build time
(`/opt/cli/hermes/apps/desktop/dist-webapp`), so no runtime build is needed.
The Compose port is bound to the host's loopback interface at
`http://127.0.0.1:9120`, not exposed to the LAN or internet. The Webapp
requires a sign-in provider because it listens on `0.0.0.0` *inside* Docker.

Add the following values to your local `.env` (already gitignored), using
`openssl rand -hex 24` to generate a password and `openssl rand -hex 32`
for a stable session-signing secret:

```dotenv
HERMES_UI_USER=admin
HERMES_UI_PASSWORD=<generated-password>
HERMES_UI_SECRET=<generated-session-secret>
```

Protect the file with `chmod 600 .env`. Do not commit the credentials.
The credentials are optional for other Compose services; if the Webapp is
enabled without a valid sign-in provider, Hermes refuses to serve it.

After enabling the Codex App Server runtime above, enable the Webapp in
`~/.hermes` within the shared `home-data` volume:

```sh
docker compose run --rm hermes hermes config set webapp.enabled true
docker compose run --rm hermes hermes config set webapp.host 0.0.0.0
docker compose run --rm hermes hermes config set webapp.port 9120
docker compose run --rm hermes hermes config set webapp.public_url http://localhost:9120
docker compose up -d --force-recreate hermes
docker compose exec hermes hermes webapp --status
```

Open `http://localhost:9120` on the Docker host and sign in with the
configured credentials. For a remote Docker host, keep the port private and
forward it over SSH rather than publishing it publicly:

```sh
ssh -L 9120:127.0.0.1:9120 user@remote-host
```

The Webapp and messaging clients use the same gateway and persistent data.
For a terminal UI, use `docker compose exec -it hermes hermes --tui`.
The separate management Dashboard on port 9119 is not enabled here: the
custom image uses `tini`, not the upstream image's s6 supervisor.

## Runtime isolation

`herdr` and `hermes` run as the unprivileged `agent` user, drop all Linux
capabilities, and disallow gaining privileges with `no-new-privileges`.
`hermes` inherits these controls from `herdr` through Compose `extends`.

The optional `AI_CODER_PIDS_LIMIT` environment variable sets each service's
PIDs cgroup limit. It defaults to `-1` (unlimited) to avoid breaking parallel
coding agents and Chromium workers without workload measurements. For example,
`AI_CODER_PIDS_LIMIT=2048 docker compose up -d` enables a limit after verifying
the task/thread count under representative workloads.

These settings reduce privilege escalation risk, but do **not**
isolate credentials between agents. The shared `home-data` volume may contain
CLI login state, and `GH_TOKEN` remains available to
the services that receive them. Do not run untrusted multi-tenant workloads
under this configuration. Separate service homes and a credential broker would
require a migration plan and are not implemented here.

## Dependencies

Go, Rust, and standalone CLI tools, including AWS CLI v2 and Google Cloud CLI,
are managed with Mise. JavaScript dependencies are managed with pnpm, and Python
dependencies are managed with uv. Install the latest pnpm
and uv using their official installation scripts before installing the
locked tools and dependencies locally:

```sh
mise install --locked
pnpm install --frozen-lockfile
uv sync --locked --no-dev
```

pnpm also installs the project's pinned Node 24 runtime and the pinned npm
CLI from `package.json`, which provides both `npm` and `npx`. In the Docker
image, uv downloads and manages the Python runtime required by `pyproject.toml`;
no system Node.js, npm, or Python packages are required. Add
`node_modules/.bin` and `.venv/bin` to your PATH to run the installed tools.

The Docker image installs the latest pnpm and uv using their official scripts,
with pnpm under `/opt/pnpm`, uv under `/usr/local/bin`, and uv-managed Python
under `/opt/uv/python`. The Mise configuration and lockfile sit alongside
`package.json` and `pyproject.toml` in `/opt/cli`; Mise-managed tools and state
are kept in `/opt/cli/.mise`. pnpm and uv project environments also live under
`/opt/cli`, outside the persistent home volume.
Rust toolchains use `RUSTUP_HOME=/opt/cli/rustup` and Cargo uses
`CARGO_HOME=/opt/cli/cargo`, so both remain available with an existing initialized
home volume. Cargo-installed binaries in `/opt/cli/cargo/bin` are on `PATH`.

The build installs agent configuration and skills directly into `/opt/agent`
without duplicating a populated build home. Skills are stored once in
`.agents/skills` and linked into the Claude Code and Codex skill directories.
Playwright Chromium is installed in `/opt/cli/ms-playwright` rather than in
an agent home cache.

The image installs [Modern Web Guidance](https://github.com/GoogleChrome/modern-web-guidance)
(including the `modern-web-guidance` and `chrome-extensions` skill packs) via
`gh skill install` with the universal agent scope. The skills live under
`~/.agents/skills` and are shared with Claude Code and Codex through the
existing skill directory symlinks. For example, retrieve up-to-date web
platform guidance on demand with:

```sh
npx modern-web-guidance@latest search "responsive data table"
```

The CLI is fetched on first use if not already in the npm cache; the skill
installation itself is performed during the Docker image build.

At runtime, `HOME` is `/home/agent`, backed by the shared `home-data` volume.
Hermes uses `HERMES_HOME=/home/agent/.hermes` in that same volume. The image
builds the Hermes runtime (dependency environment and tool store) for that path
and keeps a seed copy at `/opt/cli/hermes-home`. On the first
start of a home volume, `entrypoint.sh` seeds missing files
from `/opt/agent` before starting Herdr or Hermes and records an initialization
marker. When `~/.hermes/installs` is missing (for example, an existing volume
initialized by Herdr before Hermes ever ran), it also seeds missing files from
`/opt/cli/hermes-home` without overwriting existing files or state. It uses
`flock` to serialize initialization when containers share
`home-data`. It also registers `/workspace` as a Git safe directory without
adding duplicate entries. Later container recreations preserve the home volume,
including user edits and intentional deletions. Existing volumes are initialized
without overwriting their files. Do not use `docker compose down -v` if you
want to keep your configuration.

Dockerfile input files are staged with BuildKit `RUN --mount=type=bind`,
rather than `COPY` or `ADD`.

To refresh dependencies within declared version constraints, run:

```sh
pnpm update --lockfile-only --ignore-scripts --no-save
uv lock --upgrade
```

Dependabot monitors root npm and uv dependencies daily. The package resolvers
exclude releases newer than one day.

Standalone CLI versions and download URLs are recorded in `mise.lock`; checksum
recording depends on the selected backend.
Update a standalone tool with `mise lock --bump <tool>` and commit the resulting
lockfile with `mise.toml`.
