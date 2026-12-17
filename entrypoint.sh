#!/usr/bin/env bash
set -euo pipefail

(
  flock -x 9

  if [[ ! -e "${HOME}/.docker-ai-coder-initialized" ]]; then
    rsync -a --ignore-existing /opt/agent/ "${HOME}/"
    if ! git config --global --get core.excludesfile > /dev/null; then
      git config --global core.excludesfile "${HOME}/.gitignore"
    fi
    touch "${HOME}/.docker-ai-coder-initialized"
  fi

  # Seed the installer-built Hermes runtime (installs/ and tools/) from the
  # image seed. The build-time stamp identifies the runtime; the completion
  # marker in the volume is published only after a successful seed, so an
  # image upgrade or an interrupted seed reseeds on the next start. User
  # state (config, .env, auth, sessions, ...) is never overwritten, and
  # existing directory permissions are left alone.
  hermes_seed_stamp='/opt/cli/hermes-runtime-stamp'
  hermes_home="${HOME}/.hermes"
  hermes_marker="${hermes_home}/.docker-ai-coder-runtime-stamp"
  if [[ -d /opt/cli/hermes-home && -r "${hermes_seed_stamp}" ]]; then
    seed_stamp="$(cat "${hermes_seed_stamp}" || true)"
    recorded_stamp=''
    if [[ -r "${hermes_marker}" ]]; then
      recorded_stamp="$(cat "${hermes_marker}" || true)"
    fi
    if [[ -n "${seed_stamp}" && "${recorded_stamp}" != "${seed_stamp}" ]]; then
      mkdir -p "${hermes_home}"
      rm -f "${hermes_marker}"
      for runtime_dir in installs tools; do
        if [[ -d "/opt/cli/hermes-home/${runtime_dir}" ]]; then
          rm -rf "${hermes_home:?}/${runtime_dir}"
          rsync -a "/opt/cli/hermes-home/${runtime_dir}/" "${hermes_home}/${runtime_dir}/"
        fi
      done
      rsync -rt --ignore-existing --exclude='/installs/' --exclude='/tools/' \
        /opt/cli/hermes-home/ "${hermes_home}/"
      if [[ -f "${hermes_home}/.env" ]]; then
        chmod 600 "${hermes_home}/.env"
      fi
      marker_tmp="$(mktemp "${hermes_home}/.docker-ai-coder-runtime-stamp.XXXXXX")"
      printf '%s\n' "${seed_stamp}" > "${marker_tmp}"
      mv -f "${marker_tmp}" "${hermes_marker}"
    fi
  fi

  if ! git config --global --get-all safe.directory | grep -Fxq -- /workspace; then
    git config --global --add safe.directory /workspace
  fi
) 9>"${HOME}/.docker-ai-coder-init.lock"

exec "${@}"
