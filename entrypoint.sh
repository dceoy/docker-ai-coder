#!/usr/bin/env bash
set -euo pipefail

(
  flock -x 9

  if [[ ! -e "${HOME}/.docker-ai-coder-initialized" ]]; then
    rsync -a --ignore-existing /opt/agent/ "${HOME}/"
    touch "${HOME}/.docker-ai-coder-initialized"
  fi

  # Refresh the Hermes runtime when the image ships another version. The stamp
  # is written last, so an interrupted refresh runs again on the next start.
  hermes_seed='/opt/cli/hermes-home'
  hermes_home="${HOME}/.hermes"
  image_stamp='/opt/cli/hermes-runtime-stamp'
  volume_stamp="${hermes_home}/.docker-ai-coder-runtime-stamp"
  if ! cmp -s "${image_stamp}" "${volume_stamp}"; then
    mkdir -p "${hermes_home}"
    rm -f "${volume_stamp}"
    # Replace installs/ and tools/ except the user's declined-dependency
    # records. Packaged files share fixed mtimes across versions, so the size
    # and mtime check cannot be trusted (--ignore-times).
    rsync -a --ignore-times --delete --exclude='declined-extras.json' --exclude='declined-packages.json' \
      "${hermes_seed}/installs" "${hermes_seed}/tools" "${hermes_home}/"
    # Add what is missing, without touching user state or its permissions.
    rsync -rlt --ignore-existing "${hermes_seed}/" "${hermes_home}/"
    chmod 600 "${hermes_home}/.env"
    cp "${image_stamp}" "${volume_stamp}"
  fi
) 9> "${HOME}/.docker-ai-coder-init.lock"

exec "${@}"
