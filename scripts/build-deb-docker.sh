#!/bin/sh

set -eu

project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
platform=${DEB_PLATFORM:-linux/amd64}
image=${DEB_IMAGE:-node:20-bullseye}
version=${VERSION:-1.1.3}

command -v docker >/dev/null 2>&1 || {
  printf 'ERROR: Docker is required for make deb-docker\n' >&2
  exit 1
}

case "$platform" in
  linux/amd64|linux/arm64) ;;
  *)
    printf 'ERROR: DEB_PLATFORM must be linux/amd64 or linux/arm64\n' >&2
    exit 1
    ;;
esac

printf 'Building %s Debian package in %s for %s\n' \
  "$version" "$image" "$platform"

docker run --rm \
  --platform "$platform" \
  -e "VERSION=$version" \
  -e "HOST_UID=$(id -u)" \
  -e "HOST_GID=$(id -g)" \
  -v "$project_root:/src" \
  -w /src \
  "$image" \
  sh -ec '
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y --no-install-recommends \
      build-essential \
      cups-client \
      cups-filters \
      dpkg-dev \
      ghostscript \
      libcups2-dev \
      libcupsimage2-dev \
      python3

    # Build from an isolated copy so Docker never replaces host-side
    # local binaries or node_modules with root-owned Linux files.
    worktree=/work/ocom-driver
    rm -rf "$worktree"
    mkdir -p "$worktree"
    tar \
      --exclude="./.git" \
      --exclude="./build" \
      --exclude="./dist" \
      --exclude="./pdf-renderer/node_modules" \
      -C /src -cf - . |
      tar -C "$worktree" -xf -
    cd "$worktree"

    make clean
    make deb VERSION="$VERSION"

    install -d /src/dist
    for artifact in dist/*.deb; do
      install -m 0644 "$artifact" /src/dist/
    done
    chown -R "$HOST_UID:$HOST_GID" /src/dist 2>/dev/null || true
  '
