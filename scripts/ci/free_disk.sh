#!/bin/bash
# Frees disk space on a GitHub-hosted runner before the 5 GB image is built.
# Only removes toolchains this repository never uses; missing folders are skipped.
set -euo pipefail

df -h /
for dir in /usr/share/dotnet /usr/local/lib/android /opt/ghc /usr/local/.ghcup \
           /opt/hostedtoolcache/CodeQL /usr/share/swift; do
    if [[ -d "$dir" ]]; then
        sudo rm -rf "$dir"
        echo "removed $dir"
    fi
done
docker system prune -af > /dev/null
df -h /
