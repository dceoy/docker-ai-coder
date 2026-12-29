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

Hermes answers through a local Codex App Server on your ChatGPT subscription (no
Nous account needed). Its Webapp runs on port `9120`.

### Quick start

1. Get the Compose file:

   ```sh
   git clone https://github.com/dceoy/docker-ai-coder.git
   cd docker-ai-coder
   ```

2. Sign in to Codex with the link and code it prints:

   ```sh
   docker compose run --rm hermes codex login --device-auth
   ```

3. Set the Webapp password for the user `admin`:

   ```sh
   docker compose run --rm hermes hermes webapp password
   ```

4. Choose a model that your plan allows:

   ```sh
   docker compose run --rm hermes hermes config set model.default gpt-6-luna
   ```

5. Start Hermes, then sign in at <http://localhost:9120>, or at
   `http://<host-ip>:9120` from another machine on your LAN:

   ```sh
   docker compose up -d hermes
   ```

The Webapp stays off until a password is set. To change the password, repeat step
3 and run `docker compose restart hermes`. If the page does not open, look for
`Webapp unavailable` in `docker compose logs hermes`.

> [!WARNING]
> Port `9120` is open to the network over plain HTTP. Use a long password and a
> trusted LAN only. On a public server, publish `127.0.0.1:9120:9120` in
> `compose.yml` instead.

### Optional

- **Terminal:** `docker compose exec hermes hermes --tui`.
- **Desktop app:** add a **Remote machine** with the URL `http://localhost:9120`
  ([guide](https://github.com/NousResearch/hermes-agent/blob/main/apps/docs/content/en/user-guide/multi-connection-desktop.md)).
- **Mobile app:** needs an HTTPS tunnel to port `9120`, never a plain port
  forward
  ([guide](https://github.com/NousResearch/hermes-agent/blob/main/apps/docs/content/en/user-guide/mobile.md)).
- **Auxiliary tasks** outside Codex turns use the OpenAI API: set
  `hermes config set OPENAI_API_KEY <key>` or `auxiliary.<task>.provider`.

### Sharing with Nous Research

New volumes turn off usage metrics, the guest account, hosted connectors, update
checks, and the online model catalog. Hermes still downloads its plugin catalog
from Nous. To stop that, set both `plugins.auto_update_check_hours` to `0` and
`security.allow_lazy_installs` to `false`. Hermes then no longer updates plugins
or installs default plugins and optional packages by itself.

### Codex configuration

Regenerate `~/.codex/config.toml` after a Hermes upgrade, because it pins paths
that change, and after changing MCP servers or Codex plugins:

```sh
docker compose run --rm hermes hermes codex-runtime migrate
```

- **Before:** back up the file. `migrate` rewrites the `# managed by hermes-agent`
  block and can reduce `[plugins.*]` tables to their `enabled` flag. Move your own
  settings out of that block: root keys above it, whole `[mcp_servers.<name>]`
  tables below it. Leave the tables that `migrate` generated in place.
- **After:** restore plugin restrictions such as `disabled_tools` from the backup
  without repeating a table header, and approve the generated servers' tools
  again.

### Sandbox check

Verify on the deployment host:

1. In a Hermes chat, check that `/model --runtime` reports `codex_app_server`, ask
   Codex to run `touch /workspace/.codex-write-test`, and run
   `test -f .codex-write-test && rm .codex-write-test` on the host.
2. Ask Codex to request approval for `touch /home/agent/.codex-deny-test`,
   choose **Deny**, and verify absence with
   `docker compose run --rm hermes test ! -e /home/agent/.codex-deny-test`.
3. If writes fail, check bind-mount permissions and host user-namespace
   support; if no prompt appears, the denial check is inconclusive.

## Runtime notes

- `herdr` and `hermes` run as `agent` with `cap_drop: ALL` and
  `no-new-privileges`, but share credentials (`home-data` and `GH_TOKEN`); do not
  run untrusted multi-tenant workloads.
- `AI_CODER_PIDS_LIMIT` defaults to `-1` (unlimited); tighten it (e.g.
  `AI_CODER_PIDS_LIMIT=2048`) after measuring workloads.
- `home-data` is seeded from `/opt/agent` only on its first start. Newer images
  refresh `~/.hermes/{installs,tools}` and leave your other files alone. To take
  over a newer file, copy it, e.g. `cp /opt/agent/.zshrc ~/.zshrc`. Avoid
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
