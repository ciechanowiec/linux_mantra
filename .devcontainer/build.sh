#!/usr/bin/env sh
# Builds the dev container image under the name devcontainer.json gives it, which the dev container tools then find
# on this machine and start. The tools run this script before they start the dev container, so every start builds
# what the repository pins, and a build whose inputs have not changed only reuses the layers it built before.
#
# The image is built here rather than by the tools because it starts from scratch, which the tools would try to
# pull. The published image of the same name serves as a cache: a layer it holds is not built again, and when it is
# missing or cannot be reached, the build makes every layer itself from the pinned archives.
#
# Docker receives a build context that holds the image's inputs alone: the toolchain manifest and its installer, the
# Ubuntu Base archive, the script that starts the inner Docker daemon and the certificate authorities this machine
# adds. The repository's own .dockerignore, written for the images the project ships, decides nothing here, and no
# build output of the working tree is sent to Docker.
#
# A certificate authority the machine needs, such as the one of a proxy that inspects TLS, is a .crt file in
# ~/.airness/extra-ca-certificates, which the dev container of every repository on the machine then trusts, or in
# .devcontainer/extra-ca-certificates, which only this repository's does. Git ignores the second.
#
# A mirror of the toolchain archives that AIRNESS_TOOLCHAIN_MIRROR names serves the Ubuntu Base archive and every
# archive the image installs, held to the same checksums.
set -eu

repository="$(cd "$(dirname "${0}")/.." && pwd)"
image="$(sed -n 's/^ *"image": "\(.*\)",$/\1/p' "${repository}/.devcontainer/devcontainer.json")"
if [ -z "${image}" ]; then
    printf 'The dev container configuration %s names no image\n' "${repository}/.devcontainer/devcontainer.json" >&2
    exit 1
fi
sh "${repository}/.airness/toolchain.sh" fetch ubuntu "${repository}/.devcontainer/ubuntu-base.tgz"

context="$(mktemp -d)"
trap 'rm -rf "${context}"' EXIT
mkdir -p "${context}/.airness" "${context}/.devcontainer/extra-ca-certificates"
cp "${repository}/.airness/toolchain.properties" "${repository}/.airness/toolchain.sh" "${context}/.airness/"
cp "${repository}/.devcontainer/ubuntu-base.tgz" "${repository}/.devcontainer/start-docker.sh" \
    "${context}/.devcontainer/"
for certificate in "${HOME}"/.airness/extra-ca-certificates/*.crt \
    "${repository}"/.devcontainer/extra-ca-certificates/*.crt; do
    if [ -f "${certificate}" ]; then
        cp "${certificate}" "${context}/.devcontainer/extra-ca-certificates/"
    fi
done

# A mirror that AIRNESS_TOOLCHAIN_MIRROR names reaches the toolchain installer of the image as a secret, which the
# layer cache does not key on, so the published image still serves as the cache of a build through a mirror.
set -- --build-arg BUILDKIT_INLINE_CACHE=1 --cache-from "${image}" --tag "${image}"
if [ -n "${AIRNESS_TOOLCHAIN_MIRROR-}" ]; then
    set -- "$@" --secret id=airness-toolchain-mirror,env=AIRNESS_TOOLCHAIN_MIRROR
fi
docker build "$@" --file "${repository}/.devcontainer/Dockerfile" "${context}"
