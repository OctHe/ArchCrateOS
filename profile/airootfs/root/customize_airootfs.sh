#!/usr/bin/env bash
# mkarchiso runs this script inside the airootfs chroot after packages are
# installed. Install the npm-based tools, then clean the npm cache.
set -euo pipefail

npm_cache="$(mktemp -d)"
trap 'rm -rf -- "$npm_cache"' EXIT

npm_config_cache="$npm_cache" npm install --global --prefix /usr/local \
    --no-audit --no-fund \
    @deepseek-ai/dsh

rm -rf -- /root/.npm
