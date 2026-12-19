#!/usr/bin/env sh
# Runs the Docker daemon of the dev container as the container's main process, as root. The daemon runs the
# containers a build starts, such as scanners and databases, inside the dev container, so a path the build mounts
# and a port a test reaches on localhost mean there what they mean to the build.
set -eu

# On cgroup v2 a cgroup that holds processes cannot hand controllers to child cgroups, and the daemon puts each of
# its containers in a child cgroup. The processes of the dev container therefore move into a child cgroup of their
# own first, as Docker's own Docker-in-Docker image does, and the controllers are handed down.
if [ -f /sys/fs/cgroup/cgroup.controllers ]; then
    mkdir -p /sys/fs/cgroup/init
    xargs -rn1 < /sys/fs/cgroup/cgroup.procs > /sys/fs/cgroup/init/cgroup.procs || :
    sed -e 's/ / +/g' -e 's/^/+/' < /sys/fs/cgroup/cgroup.controllers > /sys/fs/cgroup/cgroup.subtree_control
fi
exec dockerd --group docker
