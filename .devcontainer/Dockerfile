# The dev container in which the repository develops and builds. It starts from Ubuntu Base, takes the system
# packages the build needs from a snapshot of the Ubuntu archive at a fixed date, and installs the toolchain that
# .airness/toolchain.properties pins with .airness/toolchain.sh. Building it reads no container registry: every
# download is an archive held to its pinned checksum or to the signatures of the Ubuntu archive.
#
# Ubuntu Base is the archive the toolchain manifest pins for the Linux of the building machine's processor, which
# .devcontainer/build.sh fetches and checks before every build, and ADD unpacks.
FROM scratch
ADD .devcontainer/ubuntu-base.tgz /
ARG DEBIAN_FRONTEND=noninteractive
# Without a locale, Java encodes file names and the arguments of the processes it starts as ASCII, which turns
# every other character into a question mark. The C.UTF-8 locale is part of the C library, so no package adds it.
ENV LANG=C.UTF-8

# Ubuntu Base trusts no certificate authority yet, so the certificate authorities come over plain HTTP from the
# release pocket, which never changes after the release, and apt holds them to the signatures of the archive.
RUN rm /etc/apt/sources.list.d/ubuntu.sources \
    && printf '%s\n' 'Types: deb' 'URIs: http://archive.ubuntu.com/ubuntu/' 'Suites: resolute' 'Components: main' \
        'Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg' > /etc/apt/sources.list.d/release.sources \
    && apt-get update \
    && apt-get install --yes --no-install-recommends ca-certificates=20260223 \
    && rm -rf /var/lib/apt/lists/*

# A machine whose HTTPS passes a proxy that inspects TLS trusts the proxy's certificate authority, and so does the
# dev container it builds once the authority's PEM certificate lies in .devcontainer/extra-ca-certificates as a
# .crt file, which Git ignores. Every download stays held to its checksum, so trusting the proxy changes nothing
# that is installed.
COPY .devcontainer/extra-ca-certificates/ /usr/local/share/ca-certificates/extra/

# Every other package comes from the snapshot of the archive at a fixed date, at the version that snapshot holds,
# and every package Ubuntu Base holds is upgraded to the version of the snapshot, so the security fixes published by
# that date are in the image. The toolchain-refresh goal of Airness moves the date and the pins below.
RUN update-ca-certificates \
    && rm /etc/apt/sources.list.d/release.sources \
    && printf '%s\n' 'Types: deb' 'URIs: https://snapshot.ubuntu.com/ubuntu/20261219T000000Z/' \
        'Suites: resolute resolute-updates resolute-security' 'Components: main universe' \
        'Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg' > /etc/apt/sources.list.d/snapshot.sources \
    && apt-get update \
    && apt-get upgrade --yes --no-install-recommends \
    && apt-get install --yes --no-install-recommends \
        ca-certificates=20261130ubuntu0.26.04.1 \
        curl=8.18.0-1ubuntu2.9 \
        git=1:2.53.0-1ubuntu1.2 \
        iptables=1.8.11-2ubuntu3 \
        libatomic1=16-20260322-1ubuntu1.1 \
        openssh-client=1:10.2p1-2ubuntu3.8 \
        python3=3.14.3-0ubuntu2 \
        unzip=6.0-29ubuntu1 \
    && rm -rf /var/lib/apt/lists/*

# The libraries and fonts the pinned Chromium needs, which renders the compliance report and runs the browser
# sweep: the list Playwright installs with install-deps for this Ubuntu release, at the versions of the snapshot.
RUN apt-get update \
    && apt-get install --yes --no-install-recommends \
        fonts-freefont-ttf=20211204+svn4273-4build1 \
        fonts-ipafont-gothic=00303-23ubuntu1 \
        fonts-liberation=1:2.1.5-3build1 \
        fonts-noto-color-emoji=2.051-1build1 \
        fonts-tlwg-loma-otf=1:0.7.3-1build1 \
        fonts-unifont=1:16.0.04-1build1 \
        fonts-wqy-zenhei=0.9.45-8build1 \
        libasound2t64=1.2.15.3-1ubuntu1.3 \
        libatk-bridge2.0-0t64=2.60.4-0ubuntu0.1 \
        libatk1.0-0t64=2.60.4-0ubuntu0.1 \
        libatspi2.0-0t64=2.60.4-0ubuntu0.1 \
        libcairo2=1.18.4-3 \
        libcups2t64=2.4.16-1ubuntu1.6 \
        libdbus-1-3=1.16.2-2ubuntu4.1 \
        libdrm2=2.4.134-3~ubuntu0.26.04.1 \
        libfontconfig1=2.17.1-3ubuntu1 \
        libfreetype6=2.14.2+dfsg-1ubuntu0.2 \
        libgbm1=26.2.4-1ubuntu1~26.04.1 \
        libglib2.0-0t64=2.88.0-1ubuntu0.1 \
        libnspr4=2:4.38.2-1ubuntu1 \
        libnss3=2:3.120-1ubuntu2.2 \
        libpango-1.0-0=1.57.0-1ubuntu0.1 \
        libx11-6=2:1.8.13-1ubuntu0.1 \
        libxcb1=1.17.0-2ubuntu1 \
        libxcomposite1=1:0.4.6-1build1 \
        libxdamage1=1:1.1.7-1 \
        libxext6=2:1.3.4-1build3 \
        libxfixes3=1:6.0.0-2build2 \
        libxkbcommon0=1.13.1-1 \
        libxrandr2=2:1.5.4-1build1 \
        xfonts-cyrillic=1:1.0.5+nmu1build1 \
        xfonts-scalable=1:1.0.3-1.3build1 \
        xvfb=2:21.1.22-1ubuntu1.3 \
    && rm -rf /var/lib/apt/lists/*

# The user every command of the dev container runs as. The dev container tools give it the uid of the owner of
# the repository on a Linux host, so what a build writes there belongs to that owner. It reaches the inner Docker
# daemon through the docker group and holds no other privilege. The marker identifies the dev container to the
# toolchain installer and to the harness.
RUN groupadd --system docker \
    && useradd --create-home --uid 1000 --groups docker --shell /bin/bash airness \
    && mkdir /etc/airness \
    && touch /etc/airness/devcontainer
COPY .devcontainer/start-docker.sh /usr/local/share/airness/start-docker.sh

USER 1000:1000
WORKDIR /home/airness
# Every Node, the one a tool downloads for itself included, adds the certificate authorities of the system to its
# own, so it trusts what the other tools trust.
ENV NODE_EXTRA_CA_CERTS=/etc/ssl/certs/ca-certificates.crt
# pnpm keeps its store on the file system of the project it installs, which in the container is the mounted
# repository, so without a store of its own it writes one into the working tree. This one lies in the cache volume,
# which every container of the repository shares.
ENV pnpm_config_store_dir=/home/airness/.cache/airness/pnpm-store

# The volumes that keep the Maven repository and the Airness caches take their owner from these directories.
RUN mkdir -p .m2 .cache/airness .airness/installer
COPY --chown=1000:1000 .airness/toolchain.properties .airness/toolchain.sh .airness/installer/

# The JDK reads a trust store of its own, so the certificate authorities added above enter it as well. A mirror the
# build names comes in as a secret, which no layer keeps and the layer cache does not key on, so a build through a
# mirror reuses the layers of the published image, whose archives the same checksums held.
RUN --mount=type=secret,id=airness-toolchain-mirror,uid=1000 \
    AIRNESS_TOOLCHAIN_MIRROR="$(cat /run/secrets/airness-toolchain-mirror 2>/dev/null || true)" \
    sh .airness/installer/toolchain.sh install \
    && sh .airness/installer/toolchain.sh run sh -eu -c ' \
        for certificate in /usr/local/share/ca-certificates/extra/*.crt; do \
            if [ -f "${certificate}" ]; then \
                keytool -importcert -noprompt -cacerts -storepass changeit \
                    -alias "extra-$(basename "${certificate}" .crt)" -file "${certificate}"; \
            fi; \
        done'

# The daemon runs as root and finds the executables it starts on root's PATH, and the Docker CLI finds its
# plugins in a directory of its own, so each Docker executable is linked where its reader looks. A login shell,
# which the dev container tools start every command in, activates the toolchain.
USER 0:0
RUN HOME=/home/airness sh /home/airness/.airness/installer/toolchain.sh run sh -eu -c ' \
        mkdir -p /usr/local/lib/docker/cli-plugins; \
        ln -s "$(command -v docker-compose)" "$(command -v docker-buildx)" /usr/local/lib/docker/cli-plugins/; \
        for executable in "$(dirname "$(command -v dockerd)")"/*; do \
            ln -s "${executable}" /usr/local/bin/; \
        done' \
    && HOME=/home/airness sh /home/airness/.airness/installer/toolchain.sh env > /etc/profile.d/airness-toolchain.sh

USER 1000:1000
CMD ["sh", "/usr/local/share/airness/start-docker.sh"]
