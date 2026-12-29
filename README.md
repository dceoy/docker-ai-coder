# docker-ai-coder

Container configurations for AI coding agents

[![CI](https://github.com/dceoy/docker-ai-coder/actions/workflows/ci.yml/badge.svg)](https://github.com/dceoy/docker-ai-coder/actions/workflows/ci.yml)

## Docker image

Built on `dhi.io/sbx-templates:shell-docker` (Debian 13; non-root `agent`
UID/GID 1000, `/home/agent`, passwordless sudo, Docker Engine).

Pull the multi-arch (`linux/amd64` and `linux/arm64`) image from
[Docker Hub](https://hub.docker.com/r/dceoy/ai-coder):

```sh
docker image pull dceoy/ai-coder:latest
```

To build the image yourself instead (requires a `dhi.io` login and
`GH_TOKEN`; GitHub Actions uses `DOCKER_TOKEN` for both `dhi.io` and
`docker.io`):

```sh
docker login dhi.io
docker compose build
```

Also usable as a Docker Sandboxes (`sbx`) template:

```sh
sbx run -t dceoy/ai-coder:latest shell <workspace>
```

## Hermes Agent

The `hermes` Compose profile shares the `home-data` volume (`/home/agent`) with
`herdr`. Remove `~/.local/bin/hermes` from the volume if it is an older
installation that shadows `/usr/local/bin/hermes`.

### Codex App Server setup

Hermes runs turns via local `codex app-server` over stdio using a ChatGPT
subscription (no Nous account or OpenAI login on Hermes). Fresh `home-data`
volumes are already configured for it. Sign in and choose a model allowed by
your plan (e.g. `gpt-6-luna`):

```sh
docker compose run --rm hermes codex login --device-auth
docker compose run --rm hermes codex login status
docker compose run --rm hermes hermes config set model.default <model>
```

On existing volumes, apply the settings and regenerate `~/.codex/config.toml`.
Repeat `migrate` after Hermes upgrades (the `hermes-tools` entry pins paths that
upgrades replace) and after changing MCP servers or Codex plugins:

```sh
docker compose run --rm hermes hermes config set model.provider openai
docker compose run --rm hermes hermes config set model.openai_runtime codex_app_server
docker compose run --rm hermes hermes config set model.codex_bin /opt/cli/node_modules/.bin/codex
docker compose run --rm hermes hermes config set terminal.cwd /workspace
docker compose run --rm hermes hermes codex-runtime migrate
```

- **Before `migrate`:** back up `~/.codex/config.toml`. `migrate` rewrites the
  `# managed by hermes-agent` block and can reduce `[plugins.*]` tables anywhere
  in the file to their `enabled` flag. Codex may have saved its own settings in
  that block; move them out first: root keys above it, complete
  `[mcp_servers.<name>]` tables of servers you added with Codex below it. Leave
  the tables that `migrate` generates (`hermes-tools` and Hermes MCP servers) in
  place, including saved approvals (`[mcp_servers.<name>.tools.*]`), or Codex
  rejects the file.
- **After `migrate`:** before starting Codex, restore plugin restrictions such as
  `disabled_tools` from the backup without repeating a table header, and do not
  add a second `default_permissions`; duplicate keys are invalid TOML. Approve
  the generated servers' tools again. Changes take effect in the next session.
- Use `openai`, not `openai-codex` (which also requires
  `hermes auth add openai-codex`).
- Auxiliary tasks outside Codex turns use the OpenAI API; set `OPENAI_API_KEY`
  (`hermes config set OPENAI_API_KEY <key>`) or `auxiliary.<task>.provider`.

### Sandbox check

Verify on the deployment host:

1. In `docker compose run --rm hermes hermes chat`, check that `/model --runtime`
   reports `codex_app_server`, ask Codex to run
   `touch /workspace/.codex-write-test`, and run
   `test -f .codex-write-test && rm .codex-write-test` on the host.
2. Ask Codex to request approval for `touch /home/agent/.codex-deny-test`,
   choose **Deny**, and verify absence with
   `docker compose run --rm hermes test ! -e /home/agent/.codex-deny-test`.
3. If writes fail, check bind-mount permissions and host user-namespace
   support; if no prompt appears, the denial check is inconclusive.

### Usage

```sh
docker compose run --rm hermes hermes chat           # interactive CLI
docker compose run --rm hermes hermes gateway setup  # configure messaging platform
docker compose up -d hermes                          # start gateway (and Webapp)
docker compose exec -it hermes hermes --tui          # attach TUI to running gateway
```

### Browser UI (Webapp)

The gateway serves the Webapp on `127.0.0.1:9120` (the port `9119` Dashboard is
disabled). It listens on `0.0.0.0` in the container, so configure Basic Auth in
a gitignored `.env` (`chmod 600 .env`; generate with `openssl rand -hex 24` and
`openssl rand -hex 32`):

```dotenv
HERMES_UI_USER=admin
HERMES_UI_PASSWORD=<generated-password>
HERMES_UI_SECRET=<generated-session-secret>
```

Enable the Webapp and recreate the gateway (on a remote host, forward with
`ssh -L 9120:127.0.0.1:9120 user@remote-host`):

```sh
docker compose run --rm hermes hermes config set webapp.enabled true
docker compose run --rm hermes hermes config set webapp.host 0.0.0.0
docker compose run --rm hermes hermes config set webapp.port 9120
docker compose run --rm hermes hermes config set webapp.public_url http://localhost:9120
docker compose up -d --force-recreate hermes
docker compose exec hermes hermes webapp --status
```

## Runtime notes

- `herdr` and `hermes` run as `agent` with `cap_drop: ALL` and
  `no-new-privileges`, but share credentials (`home-data` and `GH_TOKEN`); do not
  run untrusted multi-tenant workloads.
- `AI_CODER_PIDS_LIMIT` defaults to `-1` (unlimited); tighten it (e.g.
  `AI_CODER_PIDS_LIMIT=2048`) after measuring workloads.
- `home-data` is seeded from `/opt/agent` only on its first start. Hermes upgrades
  refresh `~/.hermes/{installs,tools}` and keep user state. To take over another
  newer file, copy it, e.g. `cp /opt/agent/.zshrc ~/.zshrc`. Avoid
  `docker compose down -v`, which deletes the volume.
- Tools shared by all users live in `/opt` and `/usr/local`; agent skills are in
  `~/.agents/skills`, linked into `~/.claude/skills` and `~/.codex/skills`.

## Dependencies

Install locked tools and dependencies (pnpm manages the pinned Node/npm
runtime; add `node_modules/.bin` and `.venv/bin` to `PATH`):

```sh
mise install --locked
pnpm install --frozen-lockfile
uv sync --locked --no-dev
```

Refresh lockfiles (`mise lock --bump <tool>` for standalone tools; Dependabot
checks daily, pnpm/uv enforce a 1-day cooldown):

```sh
pnpm update --lockfile-only --ignore-scripts --no-save
uv lock --upgrade
```
