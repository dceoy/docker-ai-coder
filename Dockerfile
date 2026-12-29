# syntax=docker/dockerfile:1
FROM dhi.io/sbx-templates:shell-docker AS base

ARG USER_NAME='agent'

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

# /opt/agent is the home that entrypoint.sh copies into the home-data volume.
ENV HOME=/opt/agent
ENV MISE_CACHE_DIR=/opt/cli/.mise/cache
ENV MISE_CONFIG_DIR=/opt/cli/.mise/config
ENV MISE_DATA_DIR=/opt/cli/.mise/data
ENV MISE_GLOBAL_CONFIG_FILE=/opt/cli/mise.toml
ENV MISE_STATE_DIR=/opt/cli/.mise/state
ENV GH_TELEMETRY=false
ENV CHECKPOINT_DISABLE=1
ENV TRIVY_DISABLE_TELEMETRY=true
ENV TRIVY_SKIP_VERSION_CHECK=true
ENV PI_TELEMETRY=0
ENV PI_SKIP_VERSION_CHECK=1
ENV MUSE_CONTRIBUTOR_MODE=0
ENV OTEL_SDK_DISABLED=true
ENV PLAYWRIGHT_BROWSERS_PATH=/opt/cli/ms-playwright
ENV PNPM_HOME=/opt/pnpm
ENV RUSTUP_HOME=/opt/cli/rustup
ENV CARGO_HOME=/opt/cli/cargo
ENV UV_LINK_MODE=copy
ENV UV_PYTHON_INSTALL_DIR=/opt/uv/python
ENV UV_PYTHON_PREFERENCE=only-managed
ENV PATH="/home/${USER_NAME}/.local/bin:/home/${USER_NAME}/.opencode/bin:/opt/cli/muse/bin:/opt/cli/.mise/data/shims:/opt/cli/node_modules/.bin:/opt/cli/.venv/bin:/opt/pnpm/bin:/opt/cli/cargo/bin:${PATH}"

USER root

# hadolint ignore=DL3008
RUN \
      --mount=type=cache,target=/var/cache/apt,sharing=locked \
      --mount=type=cache,target=/var/lib/apt,sharing=locked \
      rm -f /etc/apt/apt.conf.d/docker-clean \
      && echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' \
        > /etc/apt/apt.conf.d/keep-cache \
      && apt-get -yqq update \
      && DEBIAN_FRONTEND=noninteractive apt-get -yqq -o Dpkg::Options::=--force-confold upgrade \
      && apt-get -yqq install --no-install-recommends --no-install-suggests \
        apt-file apt-utils bats bubblewrap build-essential ca-certificates curl extrepo ffmpeg file git gnupg jq \
        libffi-dev ripgrep rsync socat tini tree unzip util-linux vim wget zsh \
      && extrepo enable mise \
      && curl -fsSL -o /usr/share/keyrings/githubcli-archive-keyring.gpg \
        https://cli.github.com/packages/githubcli-archive-keyring.gpg \
      && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        > /etc/apt/sources.list.d/github-cli.list \
      && apt-get -yqq update \
      && apt-get -yqq install --no-install-recommends --no-install-suggests gh mise

RUN \
      curl -fsSL https://astral.sh/uv/install.sh | env UV_UNMANAGED_INSTALL=/usr/local/bin sh \
      && curl -fsSL -o /usr/local/bin/print-github-tags \
        https://raw.githubusercontent.com/dceoy/print-github-tags/master/print-github-tags \
      && curl -fsSL -o /usr/local/bin/cursor.install.sh https://cursor.com/install \
      && chmod +x /usr/local/bin/print-github-tags /usr/local/bin/cursor.install.sh \
      && install -d -o "${USER_NAME}" -g "${USER_NAME}" \
        /opt/agent /opt/agsrv /opt/cli /opt/cli/.mise /opt/pnpm /opt/uv \
      && install -d -m 0700 -o "${USER_NAME}" -g "${USER_NAME}" \
        /workspace /workspace/repos /workspace/.agsrv-stage /workspace/.agsrv-state

USER agent
WORKDIR /opt/agent

RUN \
      curl -fsSL https://get.pnpm.io/install.sh | env SHELL=/bin/bash sh -

HEALTHCHECK NONE


FROM base AS mise-tools

# The ARM64 Google Cloud SDK requires Python while mise installs its tools.
RUN \
      --mount=type=bind,source=pyproject.toml,target=/tmp/pyproject.toml \
      --mount=type=bind,source=uv.lock,target=/tmp/uv.lock \
      --mount=type=cache,target=/opt/agent/.cache/uv,uid=1000,gid=1000,sharing=locked \
      cp /tmp/pyproject.toml /tmp/uv.lock /opt/cli/ \
      && uv sync --project /opt/cli --locked \
      && find /opt/cli/.venv -type d -name __pycache__ -prune -exec rm -rf {} +

RUN \
      --mount=type=bind,source=mise.toml,target=/tmp/mise.toml \
      --mount=type=bind,source=mise.lock,target=/tmp/mise.lock \
      --mount=type=cache,target=/opt/cli/.mise/cache,uid=1000,gid=1000,sharing=locked \
      --mount=type=secret,id=GH_TOKEN,env=MISE_GITHUB_TOKEN,required=true \
      cp /tmp/mise.toml /tmp/mise.lock /opt/cli/ \
      && mise install --locked --include-lazy \
      && aws --version && gcloud --version && go version && rustc --version && cargo --version \
      && terraform version && trivy --version


FROM mise-tools AS dependencies

WORKDIR /opt/cli

# Keep the pnpm store in the image: the managed Node runtime links into it.
RUN \
      --mount=type=bind,source=package.json,target=/tmp/package.json \
      --mount=type=bind,source=pnpm-lock.yaml,target=/tmp/pnpm-lock.yaml \
      --mount=type=bind,source=pnpm-workspace.yaml,target=/tmp/pnpm-workspace.yaml \
      --mount=type=cache,target=/opt/agent/.cache,uid=1000,gid=1000,sharing=locked \
      cp /tmp/package.json /tmp/pnpm-lock.yaml /tmp/pnpm-workspace.yaml /opt/cli/ \
      && pnpm install --frozen-lockfile --store-dir /opt/pnpm/store \
      && node --version && npm --version && npx --version

# agsrv runs in its own environment so its dependencies cannot change the dev tools in /opt/cli/.venv.
RUN \
      --mount=type=cache,target=/opt/agent/.cache/uv,uid=1000,gid=1000,sharing=locked \
      UV_PROJECT_ENVIRONMENT=/opt/agsrv/.venv uv sync --project /opt/cli --locked --no-default-groups \
        --group agsrv --python 3.13 --no-install-project \
      && /opt/agsrv/.venv/bin/python -c 'from agsrv.main import app' \
      && find /opt/agsrv/.venv -type d -name __pycache__ -prune -exec rm -rf {} +

# Hermes pins absolute paths, so install it in the final home, then move it to the staged one.
RUN \
      --mount=type=cache,target=/opt/agent/.cache/uv,uid=1000,gid=1000,sharing=locked \
      unset UV_PYTHON_PREFERENCE \
      && export HERMES_HOME="/home/${USER_NAME}/.hermes" \
      && hermes=/opt/cli/hermes/.hermes/bin/hermes \
      && version="$(mise tool github:NousResearch/hermes-agent --requested)" \
      && mise exec -- install.sh --branch "v${version#v}" --dir /opt/cli/hermes \
        --hermes-home "${HERMES_HOME}" --skip-setup --skip-browser \
      && "${hermes}" webapp --build-only \
      && test -f /opt/cli/hermes/apps/desktop/dist-webapp/index.html \
      && "${hermes}" config set model.provider openai \
      && "${hermes}" config set model.openai_runtime codex_app_server \
      && "${hermes}" config set model.codex_bin /opt/cli/node_modules/.bin/codex \
      && "${hermes}" config set terminal.cwd /workspace \
      && for key in telemetry.shared_metrics.enabled telemetry.shared_metrics.send nous.guest \
        tools.connectors.enabled updates.check model_catalog.enabled; do \
        "${hermes}" config set "${key}" false || exit 1; \
      done \
      && "${hermes}" config set telemetry.shared_metrics.offer_version 2 \
      && mkdir /tmp/codex \
      && CODEX_HOME=/tmp/codex "${hermes}" codex-runtime migrate \
      && install -D -m 0600 /tmp/codex/config.toml /opt/agent/.codex/config.toml \
      && rm -rf /tmp/codex /opt/cli/hermes/.build \
      && env "${HERMES_HOME}"/tools/pnpm-*/pnpm store prune --store-dir "${HERMES_HOME}/cache/pnpm/store" \
      && mkdir /opt/cli/hermes-runtime \
      && mv "${HERMES_HOME}"/{installs,tools} /opt/cli/hermes-runtime/ \
      && mv "${HERMES_HOME}" "${HOME}/.hermes" \
      && echo "${version#v}" > /opt/cli/hermes-runtime/version \
      && find /opt/cli/hermes -type d -name __pycache__ -prune -exec rm -rf {} +

USER root

RUN \
      --mount=type=cache,target=/var/cache/apt,sharing=locked \
      --mount=type=cache,target=/var/lib/apt,sharing=locked \
      ln -s /opt/cli/hermes/.hermes/bin/hermes /usr/local/bin/hermes \
      && playwright install-deps chromium

USER agent


FROM dependencies AS cli

WORKDIR /opt/agent

RUN \
      --mount=type=cache,target=/opt/agent/.cache,uid=1000,gid=1000,sharing=locked \
      playwright-cli install-browser chromium \
      && test -d "${PLAYWRIGHT_BROWSERS_PATH}"

RUN \
      --mount=type=cache,target=/opt/agent/.cache,uid=1000,gid=1000,sharing=locked \
      cursor.install.sh \
      && for link in "${HOME}/.local/bin/agent" "${HOME}/.local/bin/cursor-agent"; do \
        ln -sfnr "$(readlink -f "${link}")" "${link}"; \
      done

# hadolint ignore=DL4006
RUN \
      mkdir -p /opt/cli/muse/bin \
      && curl -fsSL https://dev.meta.ai/install.sh \
        | env MUSE_INSTALL_DIR=/opt/cli/muse/bin MUSE_NO_MODIFY_PATH=1 bash \
      && muse --version

RUN \
      --mount=type=cache,target=/opt/agent/.cache,uid=1000,gid=1000,sharing=locked \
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
      && mkdir -p "${HOME}/.claude" "${HOME}/.playwright" \
      && ln -s ../.agents/skills "${HOME}/.claude/skills" \
      && ln -s ../.agents/skills "${HOME}/.codex/skills" \
      && echo '{"browser": {"browserName": "chromium", "launchOptions": {"chromiumSandbox": false}}}' \
        > "${HOME}/.playwright/cli.config.json"

RUN \
      --mount=type=cache,target=/opt/agent/.cache,uid=1000,gid=1000,sharing=locked \
      export CLAUDE_CONFIG_DIR="${HOME}/.claude" \
      && claude plugin marketplace add --scope=user anthropics/claude-plugins-official \
      && claude plugin install --scope=user claude-security@claude-plugins-official \
      && claude plugin install --scope=user security-guidance@claude-plugins-official \
      && claude plugin marketplace add --scope=user anthropics/knowledge-work-plugins \
      && claude plugin marketplace add --scope=user openai/codex-plugin-cc \
      && claude plugin install --scope=user codex@openai-codex \
      && sed -i "s|${HOME}/|/home/${USER_NAME}/|g" \
        "${CLAUDE_CONFIG_DIR}/plugins/installed_plugins.json" \
        "${CLAUDE_CONFIG_DIR}/plugins/known_marketplaces.json"

ARG GIT_USER_NAME='claude'
ARG GIT_USER_EMAIL='noreply@anthropic.com'

RUN \
      curl -fsSL --create-dirs -o "${HOME}/.vim/autoload/plug.vim" \
        https://raw.githubusercontent.com/junegunn/vim-plug/master/plug.vim \
      && curl -fsSL --fail-early \
        https://raw.githubusercontent.com/dceoy/ansible-dev-server/master/roles/cli/files/zshrc \
        https://raw.githubusercontent.com/dceoy/litmus-zsh-theme/main/litmus.zsh \
        > "${HOME}/.zshrc" \
      && zsh -n "${HOME}/.zshrc" \
      && printf 'alias %s\n' 'l="ls"' 'g="git"' 'v="vim"' >> "${HOME}/.zprofile" \
      && mkdir -p "${HOME}/.config/herdr" \
      && printf '[terminal]\nshell_mode = "login"\n' > "${HOME}/.config/herdr/config.toml" \
      && echo '.DS_Store' > "${HOME}/.gitignore" \
      && git config --global color.ui auto \
      && git config --global core.excludesfile "/home/${USER_NAME}/.gitignore" \
      && git config --global core.pager '' \
      && git config --global core.quotepath false \
      && git config --global core.precomposeunicode false \
      && git config --global gui.encoding utf-8 \
      && git config --global fetch.prune true \
      && git config --global push.default matching \
      && git config --global safe.directory /workspace \
      && git config --global user.name "${GIT_USER_NAME}" \
      && git config --global user.email "${GIT_USER_EMAIL}"

RUN \
      --mount=type=bind,source=entrypoint.sh,target=/tmp/entrypoint.sh \
      install -m 0755 /tmp/entrypoint.sh /opt/cli/entrypoint.sh \
      && ! find "/home/${USER_NAME}" ! -user "${USER_NAME}" | grep .

ENV HOME="/home/${USER_NAME}"
ENV SHELL=/usr/bin/zsh
WORKDIR "/home/${USER_NAME}"

ENTRYPOINT ["/usr/bin/tini", "--", "/opt/cli/entrypoint.sh"]
CMD ["herdr", "server"]
