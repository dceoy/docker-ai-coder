# syntax=docker/dockerfile:1
FROM dhi.io/sbx-templates:shell-docker AS base

ARG USER_NAME='agent'
ARG USER_UID='1000'
ARG USER_GID='1000'

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

# The sbx base image runs as the non-root `agent` user by default; package
# installation below needs root.
# hadolint ignore=DL3002
USER root

ENV MISE_CACHE_DIR=/opt/cli/.mise/cache
ENV MISE_CONFIG_DIR=/opt/cli/.mise/config
ENV MISE_DATA_DIR=/opt/cli/.mise/data
ENV MISE_GLOBAL_CONFIG_FILE=/opt/cli/mise.toml
ENV MISE_STATE_DIR=/opt/cli/.mise/state
ENV MISE_USE_VERSIONS_HOST_TRACK=false
ENV GH_TELEMETRY=false
ENV CHECKPOINT_DISABLE=1
ENV TRIVY_DISABLE_TELEMETRY=true
ENV TRIVY_SKIP_VERSION_CHECK=true
ENV PI_TELEMETRY=0
ENV PI_SKIP_VERSION_CHECK=1
ENV HERMES_SKIP_UPDATE_CHECK=1
ENV OTEL_SDK_DISABLED=true
ENV PNPM_HOME=/opt/pnpm
ENV RUSTUP_HOME=/opt/cli/rustup
ENV CARGO_HOME=/opt/cli/cargo
ENV UV_PYTHON_INSTALL_DIR=/opt/uv/python
ENV UV_PYTHON_PREFERENCE=only-managed
ENV PATH="/opt/cli/.mise/data/shims:/opt/cli/cargo/bin:/opt/cli/node_modules/.bin:/opt/cli/.venv/bin:/opt/pnpm/bin:${PATH}"

RUN \
      rm -f /etc/apt/apt.conf.d/docker-clean \
      && echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' \
        > /etc/apt/apt.conf.d/keep-cache

# hadolint ignore=DL3008
RUN \
      --mount=type=cache,target=/var/cache/apt,sharing=locked \
      --mount=type=cache,target=/var/lib/apt,sharing=locked \
      apt-get -yqq update \
      && DEBIAN_FRONTEND=noninteractive apt-get -yqq -o Dpkg::Options::=--force-confold upgrade \
      && apt-get -yqq install --no-install-recommends --no-install-suggests \
        apt-file apt-utils bats bubblewrap build-essential ca-certificates curl extrepo ffmpeg file git gnupg jq \
        libffi-dev ripgrep rsync socat tini tree unzip util-linux vim wget zsh

# hadolint ignore=DL3008
RUN \
      --mount=type=cache,target=/var/cache/apt,sharing=locked \
      --mount=type=cache,target=/var/lib/apt,sharing=locked \
      extrepo enable mise \
      && curl -fsSL -o /usr/share/keyrings/githubcli-archive-keyring.gpg \
        https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      && chmod go+r /usr/share/keyrings/githubcli-archive-keyring.gpg \
      && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        > /etc/apt/sources.list.d/github-cli.list \
      && apt-get -yqq update \
      && apt-get -yqq install --no-install-recommends --no-install-suggests gh mise \
      && gh skill --help > /dev/null

# The base image sets HOME=/home/agent. Use root's home here so the installers
# leave no root-owned files there; they would break first-start volume seeding.
RUN \
      export HOME=/root \
      && curl -fsSL https://astral.sh/uv/install.sh \
        | env UV_INSTALL_DIR=/usr/local/bin UV_NO_MODIFY_PATH=1 sh \
      && curl -fsSL https://get.pnpm.io/install.sh \
        | env SHELL=/bin/bash sh -

RUN \
      curl -fsSL -o /usr/local/bin/print-github-tags \
        https://raw.githubusercontent.com/dceoy/print-github-tags/master/print-github-tags \
      && chmod +x /usr/local/bin/print-github-tags

RUN \
      curl -fsSL -o /usr/local/bin/cursor.install.sh https://cursor.com/install \
      && chmod +x /usr/local/bin/cursor.install.sh

RUN \
      mkdir -p /opt/agent /opt/cli/.mise /opt/cli/rustup /opt/cli/cargo /opt/pnpm /opt/uv \
      && chown "${USER_UID}:${USER_GID}" /opt/agent /opt/cli /opt/cli/.mise /opt/cli/rustup /opt/cli/cargo /opt/uv \
      && chown -R "${USER_UID}:${USER_GID}" /opt/pnpm

RUN \
      test "$(id -u "${USER_NAME}")" = "${USER_UID}" \
      && test "$(id -g "${USER_NAME}")" = "${USER_GID}" \
      && install -d -m 0700 -o "${USER_UID}" -g "${USER_GID}" \
        /workspace /workspace/repos /workspace/.agsrv-stage /workspace/.agsrv-state \
      && install -d -m 0755 -o "${USER_UID}" -g "${USER_GID}" /opt/agsrv

USER agent

HEALTHCHECK NONE


FROM base AS mise-tools

ARG USER_NAME='agent'
ARG USER_UID='1000'
ARG USER_GID='1000'

# hadolint ignore=DL3066
USER "${USER_NAME}"
WORKDIR /opt/agent

ENV HOME=/opt/agent
ENV PATH="/opt/cli/.mise/data/shims:${PATH}"

ENV UV_LINK_MODE=copy

# The ARM64 Google Cloud SDK requires Python while mise installs its tools.
RUN \
      --mount=type=bind,source=pyproject.toml,target=/tmp/pyproject.toml \
      --mount=type=bind,source=uv.lock,target=/tmp/uv.lock \
      --mount=type=cache,target=/opt/agent/.cache/uv,uid="${USER_UID}",gid="${USER_GID}",sharing=locked \
      cp /tmp/pyproject.toml /tmp/uv.lock /opt/cli/ \
      && uv sync --project /opt/cli --locked \
      && python --version \
      && find /opt/cli/.venv -type d -name __pycache__ -prune -exec rm -rf {} +

# hadolint ignore=DL4006
RUN \
      --mount=type=bind,source=mise.toml,target=/tmp/mise.toml \
      --mount=type=bind,source=mise.lock,target=/tmp/mise.lock \
      --mount=type=cache,target=/opt/cli/.mise/cache,uid="${USER_UID}",gid="${USER_GID}",sharing=locked \
      --mount=type=secret,id=GH_TOKEN,env=MISE_GITHUB_TOKEN,required=true \
      cp /tmp/mise.toml /tmp/mise.lock /opt/cli/ \
      && mise install --locked --include-lazy \
      && mise which install.sh > /dev/null \
      && aws --version 2>&1 | grep -q '^aws-cli/2[.]' \
      && gcloud --version > /dev/null \
      && go version \
      && rustc --version \
      && cargo --version \
      && terraform version > /dev/null \
      && trivy --version > /dev/null


FROM mise-tools AS dependencies

ARG USER_NAME='agent'
ARG USER_UID='1000'
ARG USER_GID='1000'

# hadolint ignore=DL3066
USER "${USER_NAME}"
WORKDIR /opt/cli

# Keep the pnpm store in the image: the managed Node runtime links into it.
RUN \
      --mount=type=bind,source=package.json,target=/tmp/package.json \
      --mount=type=bind,source=pnpm-lock.yaml,target=/tmp/pnpm-lock.yaml \
      --mount=type=bind,source=pnpm-workspace.yaml,target=/tmp/pnpm-workspace.yaml \
      cp /tmp/package.json /tmp/pnpm-lock.yaml /tmp/pnpm-workspace.yaml /opt/cli/ \
      && pnpm install --frozen-lockfile --store-dir /opt/pnpm/store \
      && node --version \
      && npm --version \
      && npx --version

# agsrv runs in its own environment so its dependencies cannot change the dev tools in /opt/cli/.venv.
RUN \
      --mount=type=cache,target=/opt/agent/.cache/uv,uid="${USER_UID}",gid="${USER_GID}",sharing=locked \
      UV_PROJECT_ENVIRONMENT=/opt/agsrv/.venv uv sync --project /opt/cli --locked --no-default-groups \
        --group agsrv --python 3.13 --no-install-project \
      && /opt/agsrv/.venv/bin/python -c 'from agsrv.main import app' \
      && /opt/agsrv/.venv/bin/uvicorn --version \
      && find /opt/agsrv/.venv -type d -name __pycache__ -prune -exec rm -rf {} +

RUN \
      --mount=type=cache,target=/opt/agent/.cache/uv,uid="${USER_UID}",gid="${USER_GID}",sharing=locked \
      HERMES_VERSION="$(mise tool github:NousResearch/hermes-agent --requested)" \
      && HERMES_VERSION="${HERMES_VERSION#v}" \
      && env -u UV_PYTHON_PREFERENCE mise exec -- install.sh --branch "v${HERMES_VERSION}" --dir /opt/cli/hermes \
        --hermes-home /home/agent/.hermes --skip-setup --skip-browser \
      && env -u UV_PYTHON_PREFERENCE HERMES_HOME=/home/agent/.hermes \
        /opt/cli/hermes/.hermes/bin/hermes webapp --build-only \
      && test -f /opt/cli/hermes/apps/desktop/dist-webapp/index.html \
      && env -u UV_PYTHON_PREFERENCE HERMES_HOME=/home/agent/.hermes \
        /opt/cli/hermes/.hermes/bin/hermes config set model.provider openai \
      && env -u UV_PYTHON_PREFERENCE HERMES_HOME=/home/agent/.hermes \
        /opt/cli/hermes/.hermes/bin/hermes config set model.openai_runtime codex_app_server \
      && env -u UV_PYTHON_PREFERENCE HERMES_HOME=/home/agent/.hermes \
        /opt/cli/hermes/.hermes/bin/hermes config set model.codex_bin /opt/cli/node_modules/.bin/codex \
      && env -u UV_PYTHON_PREFERENCE HERMES_HOME=/home/agent/.hermes \
        /opt/cli/hermes/.hermes/bin/hermes config set terminal.cwd /workspace \
      && codex_tmp="$(mktemp -d /tmp/codex-migrate.XXXXXX)" \
      && env -u UV_PYTHON_PREFERENCE HERMES_HOME=/home/agent/.hermes CODEX_HOME="${codex_tmp}" \
        /opt/cli/hermes/.hermes/bin/hermes codex-runtime migrate \
      && install -D -m 0600 "${codex_tmp}/config.toml" /opt/agent/.codex/config.toml \
      && rm -rf "${codex_tmp}" \
      && rm -rf /opt/cli/hermes/.build \
      && hermes_pnpm=(/home/agent/.hermes/tools/pnpm-*/pnpm) \
      && test "${#hermes_pnpm[@]}" -eq 1 \
      && "${hermes_pnpm[0]}" store prune --store-dir /home/agent/.hermes/cache/pnpm/store \
      && mv /home/agent/.hermes /opt/cli/hermes-home \
      && printf '%s\n' "${HERMES_VERSION}" > /opt/cli/hermes-runtime-stamp \
      && find /opt/cli/hermes -type d -name __pycache__ -prune -exec rm -rf {} +

# hadolint ignore=DL3002,DL3066
USER root

RUN \
      --mount=type=cache,target=/var/cache/apt,sharing=locked \
      --mount=type=cache,target=/var/lib/apt,sharing=locked \
      ln -s /opt/cli/hermes/.hermes/bin/hermes /usr/local/bin/hermes \
      && test -x /usr/local/bin/hermes \
      && playwright install-deps chromium

RUN \
      install -d -m 0755 /etc/hermes \
      && printf 'telemetry:\n  shared_metrics:\n    enabled: false\n    send: false\n' \
        > /etc/hermes/config.yaml \
      && chmod 0644 /etc/hermes/config.yaml


FROM dependencies AS cli

ARG USER_NAME='agent'
ARG USER_UID='1000'
ARG USER_GID='1000'
ARG GIT_USER_NAME='claude'
ARG GIT_USER_EMAIL='noreply@anthropic.com'

# hadolint ignore=DL3066
USER "${USER_NAME}"

WORKDIR /opt/agent

ENV HOME=/opt/agent
ENV SHELL=/usr/bin/zsh
ENV PLAYWRIGHT_BROWSERS_PATH=/opt/cli/ms-playwright
ENV MUSE_CONTRIBUTOR_MODE=0
ENV PATH="/opt/cli/muse/bin:/opt/cli/.mise/data/shims:/opt/cli/node_modules/.bin:/opt/cli/.venv/bin:/opt/pnpm/bin:${PATH}"

# hadolint ignore=DL3059
RUN \
      --mount=type=cache,target=/opt/agent/.cache,uid="${USER_UID}",gid="${USER_GID}",sharing=locked \
      playwright-cli install-browser chromium \
      && test -d "${PLAYWRIGHT_BROWSERS_PATH}"

RUN \
      --mount=type=cache,target=/opt/agent/.cache,uid="${USER_UID}",gid="${USER_GID}" \
      /usr/local/bin/cursor.install.sh \
      && for name in agent cursor-agent; do \
        link="${HOME}/.local/bin/${name}" \
        && target="$(readlink -f "${link}")" \
        && ln -sfn "$(realpath --relative-to="$(dirname "${link}")" "${target}")" "${link}" || exit 1; \
      done

# hadolint ignore=DL4006
RUN \
      mkdir -p /opt/cli/muse/bin \
      && curl -fsSL https://dev.meta.ai/install.sh \
        | env MUSE_INSTALL_DIR=/opt/cli/muse/bin MUSE_NO_MODIFY_PATH=1 bash \
      && muse --version

RUN \
      mkdir -p "${HOME}/.vim/autoload" \
      && curl -fsSL -o "${HOME}/.vim/autoload/plug.vim" \
        https://raw.githubusercontent.com/junegunn/vim-plug/master/plug.vim

# hadolint ignore=DL3059
RUN \
      --mount=type=cache,target=/opt/agent/.cache,uid="${USER_UID}",gid="${USER_GID}",sharing=locked \
      --mount=type=secret,id=GH_TOKEN,env=GH_TOKEN,required=true \
      gh skill install microsoft/playwright-cli skills/playwright-cli --scope user --agent universal --force \
      && gh skill install vercel-labs/agent-browser skills/agent-browser --scope user --agent universal --force \
      && gh skill install herdrdev/herdr skills/herdr --scope user --agent universal --force \
      && gh skill install cloudflare/security-audit-skill skills/security-audit --scope user --agent universal --force \
      && gh skill install getsentry/skills skills/security-review --scope user --agent universal --force \
      && gh skill install cloudflare/skills --all --scope user --agent universal --force \
      && gh skill install GoogleChrome/modern-web-guidance --all --scope user --agent universal --force \
      && gh skill install dceoy/pr-loop --all --scope user --agent universal --force \
      && gh skill install dceoy/ai-coding-agent-skills --all --scope user --agent universal --force \
      && mkdir -p "${HOME}/.claude" "${HOME}/.codex" "${HOME}/.playwright" \
      && ln -s ../.agents/skills "${HOME}/.claude/skills" \
      && ln -s ../.agents/skills "${HOME}/.codex/skills" \
      && test -f "${HOME}/.agents/skills/modern-web-guidance/SKILL.md" \
      && test -d "${HOME}/.claude/skills" \
      && test -d "${HOME}/.codex/skills" \
      && jq -n '{browser: {browserName: "chromium", launchOptions: {chromiumSandbox: false}}}' \
        > "${HOME}/.playwright/cli.config.json"

RUN \
      curl -fsSL -o /tmp/zshrc \
        https://raw.githubusercontent.com/dceoy/ansible-dev-server/master/roles/cli/files/zshrc \
      && curl -fsSL -o /tmp/litmus.zsh \
        https://raw.githubusercontent.com/dceoy/litmus-zsh-theme/main/litmus.zsh \
      && { \
        cat /tmp/zshrc; \
        printf '\n# litmus-zsh-theme\n'; \
        sed '1{/^#!/d;}' /tmp/litmus.zsh; \
      } > "${HOME}/.zshrc" \
      && rm -f /tmp/zshrc /tmp/litmus.zsh \
      && zsh -n "${HOME}/.zshrc" \
      && { \
        echo 'alias l="ls"'; \
        echo 'alias g="git"'; \
        echo 'alias v="vim"'; \
      } >> "${HOME}/.zprofile"

RUN \
      echo '.DS_Store' > "${HOME}/.gitignore" \
      && git config --global color.ui auto \
      && git config --global core.pager '' \
      && git config --global core.quotepath false \
      && git config --global core.precomposeunicode false \
      && git config --global gui.encoding utf-8 \
      && git config --global fetch.prune true \
      && git config --global push.default matching \
      && git config --global user.name "${GIT_USER_NAME}" \
      && git config --global user.email "${GIT_USER_EMAIL}"

RUN \
      mkdir -p "${HOME}/.config/herdr" \
      && printf '\n[terminal]\nshell_mode = "login"\n' \
        >> "${HOME}/.config/herdr/config.toml"

RUN \
      --mount=type=cache,target=/opt/agent/.cache,uid="${USER_UID}",gid="${USER_GID}",sharing=locked \
      export CLAUDE_CONFIG_DIR='/opt/agent/.claude' \
      && claude plugin marketplace add --scope=user anthropics/claude-plugins-official \
      && claude plugin install --scope=user claude-security@claude-plugins-official \
      && claude plugin install --scope=user security-guidance@claude-plugins-official \
      && claude plugin marketplace add --scope=user anthropics/knowledge-work-plugins \
      && claude plugin marketplace add --scope=user openai/codex-plugin-cc \
      && claude plugin install --scope=user codex@openai-codex \
      && for metadata in \
        "${CLAUDE_CONFIG_DIR}/plugins/installed_plugins.json" \
        "${CLAUDE_CONFIG_DIR}/plugins/known_marketplaces.json"; do \
        test -s "${metadata}" \
        && sed -i "s|${HOME}/|/home/${USER_NAME}/|g" "${metadata}" \
        && jq empty "${metadata}" \
        && ! grep -Fq "${HOME}/" "${metadata}" || exit 1; \
      done

ENV HOME="/home/${USER_NAME}"
ENV PATH="/home/${USER_NAME}/.local/bin:/home/${USER_NAME}/.opencode/bin:${PATH}"
WORKDIR "/home/${USER_NAME}"

RUN \
      --mount=type=bind,source=entrypoint.sh,target=/tmp/entrypoint.sh \
      install -m 0755 /tmp/entrypoint.sh /opt/cli/entrypoint.sh \
      && ! find "/home/${USER_NAME}" ! -user "${USER_NAME}" | grep .

USER agent

ENTRYPOINT ["/usr/bin/tini", "--", "/opt/cli/entrypoint.sh"]
CMD ["herdr", "server"]
