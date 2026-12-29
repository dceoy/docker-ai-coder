#!/usr/bin/env bash
set -euo pipefail

# Refresh the Hermes runtime in the volume when the image ships another version.
# The version is written last, so an interrupted copy runs again on the next start.
runtime='/opt/cli/hermes-runtime'
current="${HOME}/.hermes/.docker-ai-coder-runtime-stamp"
(
  flock -x 9
  if ! cmp -s "${runtime}/version" "${current}"; then
    rm -f "${current}"
    # Packaged files share fixed mtimes across versions, so size and mtime prove
    # nothing. Keep the user's declined-dependency records.
    rsync -a --ignore-times --delete --exclude='declined-extras.json' --exclude='declined-packages.json' \
      "${runtime}/installs" "${runtime}/tools" "${HOME}/.hermes/"
    cp "${runtime}/version" "${current}"
  fi
) 9> "${HOME}/.docker-ai-coder-init.lock"

exec "${@}"
