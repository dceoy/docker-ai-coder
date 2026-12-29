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

Installed at the `mise.toml` version under the `hermes` Compose profile,
sharing `home-data` (`/home/agent`) with `herdr` (`HERMES_HOME=~/.hermes`,
`CODEX_HOME=~/.codex`).

Before setup and after upgrades, check
`docker compose run --rm hermes which -a hermes`: `/usr/local/bin/hermes`
must not be shadowed by an older `~/.local/bin/hermes` in `home-data`.

### Codex App Server setup

Hermes runs turns via local `codex app-server` over stdio using a ChatGPT
subscription (no Nous account or OpenAI login on Hermes).

Fresh `home-data` volumes seed `model.provider=openai`,
`model.openai_runtime=codex_app_server`,
`model.codex_bin=/opt/cli/node_modules/.bin/codex`, `terminal.cwd=/workspace`,
and `~/.codex/config.toml`. Sign in and choose a model allowed by your plan
(e.g. `gpt-6-luna`):

```sh
docker compose run --rm hermes codex login --device-auth
docker compose run --rm hermes codex login status
docker compose run --rm hermes hermes config set model.default <model>
```

On existing `home-data` volumes, after Hermes upgrades (the `hermes-tools`
entry pins paths that upgrades replace), or after changing MCP servers or Codex
plugins, apply the settings and regenerate `~/.codex/config.toml`. Back up that
file first: `migrate` can reduce `[plugins.*]` tables to their `enabled` flag,
even outside the managed block. Before starting Codex again, restore plugin
restrictions such as `disabled_tools` from the backup, without repeating a table
header that `migrate` wrote.

```sh
docker compose run --rm hermes hermes config set model.provider openai
docker compose run --rm hermes hermes config set model.openai_runtime codex_app_server
docker compose run --rm hermes hermes config set model.codex_bin /opt/cli/node_modules/.bin/codex
docker compose run --rm hermes hermes config set terminal.cwd /workspace
docker compose run --rm hermes hermes codex-runtime migrate
```

- Use `openai`, not `openai-codex` (which also requires
  `hermes auth add openai-codex`).
- `codex-runtime migrate` updates only the `# managed by hermes-agent` block
  (`default_permissions = ":workspace"`, `hermes-tools` MCP callback, MCP
  servers, plugins) and preserves edits outside it, except `[plugins.*]` tables.
  Do not add a second `default_permissions` outside the block; duplicate keys
  are invalid TOML. Runtime changes take effect next session.
- Codex can save its own settings (e.g. the default model or `codex mcp add`
  servers) inside that block, and rerunning `migrate` drops them. Move them out
  first: root keys above the block, complete `[mcp_servers.<name>]` tables of
  servers you added with Codex below it. Do not move tables of servers that
  `migrate` generates (`hermes-tools` and Hermes MCP servers), including saved
  tool approvals (`[mcp_servers.<name>.tools.*]`): Codex then rejects the file.
  Approve those tools again after `migrate`.
- Auxiliary tasks outside Codex turns use the OpenAI API; set `OPENAI_API_KEY`
  (`hermes config set OPENAI_API_KEY <key>`) or `auxiliary.<task>.provider`.

### Sandbox check

Verify on the deployment host with `cap_drop: ALL` and `no-new-privileges`
enabled:

1. Start `docker compose run --rm hermes hermes chat`, check `/model --runtime`
   reports `codex_app_server`, ask Codex to run
   `pwd && touch /workspace/.codex-write-test`, and verify/clean up on the host
   with `test -f .codex-write-test && rm .codex-write-test`.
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

The gateway serves the pre-built Webapp on `127.0.0.1:9120` (the port `9119`
Dashboard is disabled since the image uses `tini`, not `s6`). Because it
listens on `0.0.0.0` in the container, configure Basic Auth in a gitignored
`.env` (`chmod 600 .env`; generate with `openssl rand -hex 24` and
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

## Runtime isolation

- `herdr` and `hermes` run as `agent` with `cap_drop: ALL` and
  `no-new-privileges`.
- `AI_CODER_PIDS_LIMIT` defaults to `-1` (unlimited); tighten it (e.g.
  `AI_CODER_PIDS_LIMIT=2048`) after measuring workloads.
- Credentials are **not** isolated between agents (`home-data` and `GH_TOKEN`
  are shared); do not run untrusted multi-tenant workloads.

## Image layout

- **Home:** `HOME=/home/agent` (`home-data`), `HERMES_HOME=~/.hermes`,
  `CODEX_HOME=~/.codex`. `entrypoint.sh` (serialized via `flock`) seeds
  missing files from `/opt/agent` (including `~/.codex/config.toml`) on a
  volume's first start, refreshes
  `~/.hermes/{installs,tools}` from `/opt/cli/hermes-home` on Hermes upgrades
  without overwriting user state (keeping declined-dependency records), and
  registers `/workspace` as a Git safe directory. Avoid `docker compose down -v`
  to preserve state.
  If startup fails with `rsync: ... Operation not permitted`, the volume was
  created from an image with root-owned files in `/home/agent`; repair it once
  (keeps existing data):

  ```sh
  docker compose run --rm --user root --cap-add CHOWN --cap-add DAC_READ_SEARCH \
    --entrypoint chown herdr -R agent:agent /home/agent
  ```

- **Tools:** Mise (`/opt/cli/.mise`), Rust (`/opt/cli/{rustup,cargo}`), pnpm
  (`/opt/pnpm`), uv (`/usr/local/bin`, Python in `/opt/uv/python`), project
  envs (`/opt/cli`), Playwright Chromium (`/opt/cli/ms-playwright`).
- **Shell:** Self-contained `zshrc` from
  [dceoy/ansible-dev-server](https://github.com/dceoy/ansible-dev-server) +
  [litmus](https://github.com/dceoy/litmus-zsh-theme) prompt (no Oh My Zsh);
  on existing volumes, run `cp /opt/agent/.zshrc ~/.zshrc`.
- **Skills:** Stored in `~/.agents/skills` (seeded from `/opt/agent`),
  symlinked into `~/.claude/skills` and `~/.codex/skills`, including
  [Modern Web Guidance](https://github.com/GoogleChrome/modern-web-guidance).
- **Build inputs:** Staged with BuildKit `RUN --mount=type=bind`, not
  `COPY`/`ADD`.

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
