#!/usr/bin/env bash
set -euo pipefail

runtime='/opt/cli/hermes-runtime'
stamp="${HOME}/.hermes/.docker-ai-coder-runtime-stamp"
(
  flock -x 9

  if [[ ! -e "${HOME}/.docker-ai-coder-initialized" ]]; then
    rsync -a --ignore-existing /opt/agent/ "${HOME}/"
    touch "${HOME}/.docker-ai-coder-initialized"
  fi

  # Refresh the Hermes runtime when the image ships another version. The stamp
  # is written last, so an interrupted refresh runs again on the next start.
  if ! cmp -s "${runtime}/version" "${stamp}"; then
    rm -f "${stamp}"
    # Packaged files share fixed mtimes across versions, so rsync must not trust
    # size and mtime. Add declined-dependency records only where the user has none.
    rsync -a --ignore-times --delete --exclude='declined-extras.json' --exclude='declined-packages.json' \
      "${runtime}/installs" "${runtime}/tools" "${HOME}/.hermes/"
    rsync -a --ignore-existing "${runtime}/installs" "${HOME}/.hermes/"
    cp "${runtime}/version" "${stamp}"
  fi
) 9> "${HOME}/.docker-ai-coder-init.lock"

exec "${@}"
