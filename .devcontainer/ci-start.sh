#!/usr/bin/env sh
# Starts the dev container on a CI machine, where the toolchain check fails every build that runs outside it. A
# workflow runs this script once and then runs each command in the container with
# devcontainer exec --workspace-folder . <command>. The standard output is what devcontainer up prints, the last line
# of which names the container.
#
# The dev container keeps the Maven repository and the Airness caches in the volumes airness-m2 and airness-cache.
# Here each volume is bound to a directory of the machine, ~/.m2 and ~/.cache/airness, which the cache steps of a
# workflow can restore and save.
#
# Maven Central answers the shared addresses of hosted runners with HTTP 429 for longer than the resolver's default
# three retries wait, so a download is retried eight times, ten seconds longer each time. These options follow the
# MAVEN_ARGS the caller sets, and the dev container hands MAVEN_ARGS to every build it runs. In GitHub Actions they
# are also written to GITHUB_ENV, so that the later steps of the job hand the same options to the container.
#
# A mirror of the toolchain archives that AIRNESS_TOOLCHAIN_MIRROR names reaches the image build, which
# .devcontainer/build.sh runs before the container starts.
set -eu

repository="$(cd "$(dirname "${0}")/.." && pwd)"
for volume in "airness-m2:${HOME}/.m2" "airness-cache:${HOME}/.cache/airness"; do
    mkdir -p "${volume#*:}"
    docker volume create --driver local --opt type=none --opt o=bind --opt "device=${volume#*:}" \
        "${volume%%:*}" > /dev/null
done

MAVEN_ARGS="${MAVEN_ARGS:+${MAVEN_ARGS} }-Daether.transport.http.retryHandler.count=8"
MAVEN_ARGS="${MAVEN_ARGS} -Daether.transport.http.retryHandler.interval=10000"
export MAVEN_ARGS
if [ -n "${GITHUB_ENV-}" ]; then
    printf 'MAVEN_ARGS=%s\n' "${MAVEN_ARGS}" >> "${GITHUB_ENV}"
fi

# The installation reports on standard error, so the standard output stays what devcontainer up prints.
npm install --global @devcontainers/cli@0.92.0 >&2
devcontainer up --workspace-folder "${repository}"
