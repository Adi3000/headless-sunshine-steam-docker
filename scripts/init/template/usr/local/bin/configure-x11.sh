#!/bin/bash

set -eux

# Seed every Heroic prefix with the host NVIDIA NGX loader so DX games can
# expose DLSS (missing seed dir or prefixes: quiet no-op). Best-effort on
# purpose: a stale or absent driver layout must never wedge boot.
if [[ -x /usr/local/bin/seed-proton-ngx ]]; then
    /usr/local/bin/seed-proton-ngx || true
fi

/usr/local/bin/generate-xorg-config


