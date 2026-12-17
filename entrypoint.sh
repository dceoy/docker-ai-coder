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
      # The PM records explicit opt-outs as declined-extras.json and
      # declined-packages.json under installs/, which is replaced wholesale
      # below. Stash them (outside the deletion set, kept until the fresh
      # runtime is restored) so a declined dependency is not reintroduced.
      # The stash is built in a temporary directory and renamed into place
      # once capture completes, so a stash at the final path is always
      # complete; an interrupted reseed leaves it for the next start to
      # reuse as-is instead of recapturing from the partially replaced
      # runtime, which could overwrite the surviving user record with the
      # image-default one at the same relative path.
      declined_stash="${hermes_home}/.docker-ai-coder-declined"
      if [[ ! -d "${declined_stash}" ]]; then
        rm -rf "${hermes_home}"/.docker-ai-coder-declined.tmp.* \
          "${hermes_home}"/.docker-ai-coder-declined.retired.*
        declined_stash_tmp="$(mktemp -d "${hermes_home}/.docker-ai-coder-declined.tmp.XXXXXX")"
        for runtime_dir in installs tools; do
          runtime_src="${hermes_home}/${runtime_dir}"
          if [[ -d "${runtime_src}" ]]; then
            while IFS= read -r -d '' declined_file; do
              declined_rel="${declined_file#"${runtime_src}/"}"
              mkdir -p "${declined_stash_tmp}/${runtime_dir}/$(dirname "${declined_rel}")"
              cp -a "${declined_file}" "${declined_stash_tmp}/${runtime_dir}/${declined_rel}"
            done < <(find "${runtime_src}" \
              \( -name declined-extras.json -o -name declined-packages.json \) -print0)
          fi
        done
        mv "${declined_stash_tmp}" "${declined_stash}"
      fi
      for runtime_dir in installs tools; do
        if [[ -d "/opt/cli/hermes-home/${runtime_dir}" ]]; then
          rm -rf "${hermes_home:?}/${runtime_dir}"
          rsync -a "/opt/cli/hermes-home/${runtime_dir}/" "${hermes_home}/${runtime_dir}/"
        fi
      done
      for runtime_dir in installs tools; do
        if [[ -d "${declined_stash}/${runtime_dir}" ]]; then
          rsync -aI "${declined_stash}/${runtime_dir}/" "${hermes_home}/${runtime_dir}/"
        fi
      done
      # Retire the restored stash by renaming it to a unique sibling
      # before deleting its contents: an interruption during the recursive
      # deletion then leaves only the sibling (swept with the capture
      # orphans above), never a partial directory at the stash path that a
      # retry could mistake for a complete stash.
      if [[ -d "${declined_stash}" ]]; then
        declined_retired="$(mktemp -d "${hermes_home}/.docker-ai-coder-declined.retired.XXXXXX")"
        mv "${declined_stash}" "${declined_retired}/stash"
        rm -rf "${declined_retired}"
      fi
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
