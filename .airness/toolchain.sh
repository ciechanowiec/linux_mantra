#!/usr/bin/env sh
# Installs the toolchain that toolchain.properties beside this script pins, and activates it. It needs no root
# privileges, only curl, tar and a SHA-256 tool, and installs into ~/.airness/toolchain/<digest>, named by the
# digest of the manifest and this script, so the toolchains of different Airness versions sit side by side.
#
#   sh .airness/toolchain.sh install              installs every tool the manifest pins for this platform
#   sh .airness/toolchain.sh env                  installs, then prints the settings that activate the toolchain,
#                                                 for eval "$(sh .airness/toolchain.sh env)"
#   sh .airness/toolchain.sh run <command>...     installs, then runs the command with the toolchain activated
#   sh .airness/toolchain.sh fetch <tool> <file>  writes the archive of a tool scoped to the dev container image,
#                                                 for the Linux of this machine's processor, to the file
#   sh .airness/toolchain.sh mirror <directory>   writes the archive of every tool for every platform into the
#                                                 directory, as a mirror serves them
#
# When AIRNESS_TOOLCHAIN_MIRROR names the address of a mirror, every archive comes from there instead of from its
# publisher, at <tool>/<version>/<platform>/<archive> under that address, which is where the mirror command writes it.
# A mirror is held to the same checksums, so it needs no trust of its own, and an archive it lacks fails rather than
# being fetched from the publisher.
set -eu

fail() {
    printf '%s\n' "${1}" >&2
    exit 1
}

usage() {
    printf 'Usage: sh .airness/toolchain.sh install | env | run <command>... | fetch <tool> <file>%s\n' \
        ' | mirror <directory>' >&2
    exit 2
}

# The value of a tool's key, where the entry for this platform replaces the one for every platform.
pin() {
    value="$(sed -n "s|^${1}[.]${2}[.]${platform}=||p" "${manifest}")"
    if [ -z "${value}" ]; then
        value="$(sed -n "s|^${1}[.]${2}=||p" "${manifest}")"
    fi
    printf '%s\n' "${value}"
}

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum | cut -d ' ' -f 1
    else
        shasum -a 256 | cut -d ' ' -f 1
    fi
}

# Wraps a value in single quotes for a shell to read back, so a path holding a space or a quote survives eval.
quote() {
    escaped="$(printf '%s' "${1}" | sed "s/'/'\\\\''/g")"
    printf "'%s'\n" "${escaped}"
}

# Sets applies to whether a tool is installed where the installer runs. A tool scoped to the dev container is
# installed only inside it, which the marker its Dockerfile writes before running this installer identifies. A tool
# scoped to the dev container image is never installed: the image is built from it, and fetch writes its archive.
scope_of() {
    scope="$(pin "${1}" scope)"
    applies=true
    case "${scope}" in
        '') ;;
        devcontainer)
            if [ ! -f /etc/airness/devcontainer ]; then
                applies=false
            fi
            ;;
        image) applies=false ;;
        *) fail "The toolchain manifest names ${scope} as ${1}.scope, which is neither devcontainer nor image" ;;
    esac
}

# The directory under a tool's home that joins PATH.
bin_of() {
    bin="$(pin "${1}" bin)"
    printf '%s\n' "${bin:-bin}"
}

# Sets expected to the SHA-256 the manifest pins for a tool's archive on this platform.
expect() {
    expected="$(pin "${1}" sha256)"
    if [ -z "${expected}" ]; then
        fail "The toolchain manifest ${manifest} pins no ${1} archive for ${platform}"
    fi
}

# Downloads a tool's archive for this platform to the file and holds it to its pinned SHA-256. A server that turns
# requests away for a while, as Maven Central does with 429 when many machines ask at once, or fails for a moment is
# asked again with a doubling pause, or the pause it names, for about four minutes in all. An archive the server
# does not have fails at once. A mirror, when one is named, serves every archive in place of its publisher.
download() {
    expect "${1}"
    version="$(pin "${1}" version)"
    base="$(pin "${1}" base)"
    archive="$(pin "${1}" archive)"
    if [ -z "${base}" ] || [ -z "${archive}" ]; then
        fail "The toolchain manifest ${manifest} pins no ${1} archive for ${platform}"
    fi
    address="${base}${archive}"
    shown="${address}"
    if [ -n "${AIRNESS_TOOLCHAIN_MIRROR-}" ]; then
        address="${AIRNESS_TOOLCHAIN_MIRROR%/}/${1}/${version}/${platform}/${archive}"
        # The address of a mirror may carry the credentials it asks for, which nothing this script prints names, up to
        # the last @ before the path, since a password may hold an @ of its own.
        shown="$(printf '%s' "${address}" | sed 's|^\([A-Za-z][A-Za-z0-9+.-]*://\)[^/]*@|\1|')"
    fi
    printf 'Downloading %s %s from %s\n' "${1}" "${version}" "${shown}" >&2
    curl --fail --silent --show-error --location --retry 8 --retry-connrefused --output "${2}" "${address}" \
        || fail "The ${1} archive could not be downloaded from ${shown}"
    actual="$(sha256 < "${2}")"
    if [ "${actual}" != "${expected}" ]; then
        fail "The ${1} archive from ${shown} has SHA-256 ${actual}, but ${manifest} pins ${expected}"
    fi
}

# Unpacks a tool's archive, a gzipped tar or a zip, into the staging directory's unpacked directory. Without a
# directory key, the archive's single top directory is the tool, and its name is dropped.
unpack() {
    mkdir "${staging}/unpacked"
    case "${archive}" in
        *.zip)
            if ! command -v unzip >/dev/null 2>&1; then
                fail "The ${tool} archive is a zip, and unzip, which unpacks it, is not installed"
            fi
            unzip -q "${staging}/archive" -d "${staging}/unpacked"
            ;;
        *) tar -xzf "${staging}/archive" -C "${staging}/unpacked" ;;
    esac
    if [ -z "${directory}" ]; then
        top="$(ls -A "${staging}/unpacked")"
        count="$(printf '%s\n' "${top}" | wc -l)"
        if [ -z "${top}" ] || [ "${count}" -ne 1 ] || [ ! -d "${staging}/unpacked/${top}" ]; then
            fail "The ${tool} archive ${archive} holds no single top directory"
        fi
        mv "${staging}/unpacked/${top}" "${staging}/tool"
    else
        mv "${staging}/unpacked" "${staging}/tool"
    fi
}

install_tool() {
    tool="${1}"
    directory="$(pin "${tool}" directory)"
    target="${root}/${directory:-${tool}}"
    if [ -d "${target}" ]; then
        return 0
    fi
    staging="$(mktemp -d "${root}/.staging.XXXXXX")"
    download "${tool}" "${staging}/archive"
    executable="$(pin "${tool}" executable)"
    if [ -n "${executable}" ]; then
        bin="$(bin_of "${tool}")"
        mkdir -p "${staging}/tool/${bin}"
        mv "${staging}/archive" "${staging}/tool/${bin}/${executable}"
        chmod 755 "${staging}/tool/${bin}/${executable}"
    else
        unpack
    fi
    mkdir -p "$(dirname "${target}")"
    mv "${staging}/tool" "${target}"
    rm -rf "${staging}"
}

# One installer at a time per toolchain, so two builds starting together install each tool once. The lock is a
# directory, because creating one is atomic, and it names the process that holds it. An installer waits for one
# that runs; a lock whose process is gone is left by an installer that was killed, and it is reported rather than
# taken over, because two installers taking it over at once could both proceed.
install_toolchain() {
    if [ -f "${root}/.installed" ]; then
        return 0
    fi
    lock="${root}.lock"
    mkdir -p "${HOME}/.airness/toolchain"
    announced=false
    until mkdir "${lock}" 2>/dev/null; do
        holder="$(cat "${lock}/pid" 2>/dev/null || true)"
        if [ -n "${holder}" ] && ! kill -0 "${holder}" 2>/dev/null; then
            fail "A killed installer, process ${holder}, left the lock ${lock}; remove it once no installer runs"
        fi
        if [ "${announced}" = false ]; then
            printf 'Waiting for the toolchain installer that process %s runs\n' "${holder:-unknown}" >&2
            announced=true
        fi
        sleep 1
    done
    trap 'rm -rf "${root}"/.staging.* "${lock}"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    printf '%s\n' "$$" > "${lock}/pid"
    mkdir -p "${root}"
    while IFS= read -r each; do
        scope_of "${each}"
        if [ "${applies}" = true ]; then
            install_tool "${each}"
        fi
    done <<TOOLS
${tools}
TOOLS
    : > "${root}/.installed"
    rm -rf "${lock}"
    trap - EXIT INT TERM
}

# Writes the archive of every tool for every platform the manifest pins one for into the directory, where a mirror
# serves it, through the same download as an installation, so a mirror can also be filled from another. An archive
# the directory already holds is kept.
mirror_toolchain() {
    mkdir -p "${1}"
    while IFS= read -r each; do
        for platform in linux-x64 linux-arm64 macos-arm64; do
            expected="$(pin "${each}" sha256)"
            archive="$(pin "${each}" archive)"
            if [ -z "${expected}" ] || [ -z "${archive}" ]; then
                continue
            fi
            held="${1}/${each}/$(pin "${each}" version)/${platform}/${archive}"
            if [ -f "${held}" ]; then
                sum="$(sha256 < "${held}")"
                if [ "${sum}" = "${expected}" ]; then
                    continue
                fi
            fi
            mkdir -p "$(dirname "${held}")"
            partial="$(mktemp "${held}.XXXXXX")"
            trap 'rm -f "${partial}"' EXIT
            download "${each}" "${partial}"
            mv "${partial}" "${held}"
            trap - EXIT
        done
    done <<TOOLS
${tools}
TOOLS
}

# Writes the archive of a tool scoped to the dev container image to the file, for the Linux of this machine's
# processor, which is the Linux the dev container runs whatever the host is. A file that already holds the pinned
# archive is kept, and a download replaces the file only once it holds the pinned archive.
fetch_tool() {
    scope="$(pin "${1}" scope)"
    if [ "${scope}" != image ]; then
        fail "Only a tool scoped to the dev container image is fetched, and ${1} is not one"
    fi
    platform="linux-${platform#*-}"
    expect "${1}"
    if [ -f "${2}" ]; then
        held="$(sha256 < "${2}")"
        if [ "${held}" = "${expected}" ]; then
            return 0
        fi
    fi
    partial="$(mktemp "${2}.XXXXXX")"
    trap 'rm -f "${partial}"' EXIT
    download "${1}" "${partial}"
    mv "${partial}" "${2}"
    trap - EXIT
}

# Sets PATH and each tool's home variable in this shell, and keeps the settings as lines a shell can eval.
activate() {
    tool_path=''
    settings=''
    while IFS= read -r each; do
        scope_of "${each}"
        if [ "${applies}" = false ]; then
            continue
        fi
        directory="$(pin "${each}" directory)"
        if [ -n "${directory}" ]; then
            # A tool a program finds in the directory that holds it joins no PATH, and its variable names that
            # directory.
            home="$(dirname "${root}/${directory}")"
        else
            home="${root}/${each}"
            inner="$(pin "${each}" home)"
            if [ -n "${inner}" ]; then
                home="${home}/${inner}"
            fi
            bin="$(bin_of "${each}")"
            tool_path="${tool_path}${home}/${bin}:"
        fi
        variable="$(pin "${each}" variable)"
        case "${variable}" in
            '') ;;
            [!A-Z_]* | *[!A-Z0-9_]*) fail "The toolchain manifest names ${variable} as ${each}.variable" ;;
            *)
                export "${variable}=${home}"
                quoted="$(quote "${home}")"
                settings="${settings}export ${variable}=${quoted}
"
                ;;
        esac
    done <<TOOLS
${tools}
TOOLS
    PATH="${tool_path}${PATH}"
    export PATH
    quoted="$(quote "${PATH}")"
    settings="${settings}export PATH=${quoted}"
}

manifest="$(cd "$(dirname "${0}")" && pwd)/toolchain.properties"
system="$(uname -s)"
machine="$(uname -m)"
case "${system}-${machine}" in
    Linux-x86_64 | Linux-amd64) platform=linux-x64 ;;
    Linux-aarch64 | Linux-arm64) platform=linux-arm64 ;;
    Darwin-arm64) platform=macos-arm64 ;;
    *) fail "The Airness toolchain supports linux-x64, linux-arm64 and macos-arm64, not ${system} ${machine}" ;;
esac
tools="$(sed -n 's/^\([a-z0-9-]*\)[.]version=.*$/\1/p' "${manifest}")"
digest="$(cat "${manifest}" "${0}" | sha256)"
digest="$(printf '%s' "${digest}" | cut -c 1-16)"
root="${HOME}/.airness/toolchain/${digest}"

case "${1-}" in
    install)
        if [ "$#" -ne 1 ]; then
            usage
        fi
        install_toolchain
        ;;
    env)
        if [ "$#" -ne 1 ]; then
            usage
        fi
        install_toolchain
        activate
        printf '%s\n' "${settings}"
        ;;
    run)
        if [ "$#" -lt 2 ]; then
            usage
        fi
        shift
        install_toolchain
        activate
        exec "$@"
        ;;
    fetch)
        if [ "$#" -ne 3 ]; then
            usage
        fi
        fetch_tool "${2}" "${3}"
        ;;
    mirror)
        if [ "$#" -ne 2 ]; then
            usage
        fi
        mirror_toolchain "${2}"
        ;;
    *)
        usage
        ;;
esac
