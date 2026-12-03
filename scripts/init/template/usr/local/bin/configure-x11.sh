#!/bin/bash

set -eux


# Match the gamer user to host device-node groups dynamically.

add_device_group() {
    local path="$1"

    [[ -e "$path" ]] || return 0

    local gid
    local group

    gid="$(stat -c '%g' "$path")"
    group="$(getent group "$gid" | cut -d: -f1 || true)"

    if [[ -z "$group" ]]; then
        group="hostdev-${gid}"
        groupadd --gid "$gid" "$group"
    fi

    usermod -aG "$group" "$GAMER_USER"
}

add_device_group /dev/uinput
add_device_group /dev/input
add_device_group /dev/dri

for device in /dev/dri/card* /dev/dri/renderD* /dev/input/event* /dev/input/js*; do
    [[ -e "$device" ]] && add_device_group "$device"
done


# Seed every Heroic prefix with the host NVIDIA NGX loader so DX games can
# expose DLSS (missing seed dir or prefixes: quiet no-op). Best-effort on
# purpose: a stale or absent driver layout must never wedge boot.
if [[ -x /usr/local/bin/seed-proton-ngx ]]; then
    /usr/local/bin/seed-proton-ngx || true
fi

GPU_BDF="$(nvidia-smi --query-gpu=pci.bus_id --format=csv,noheader | head -n1)"

if [[ -z "$GPU_BDF" ]]; then
    echo "No NVIDIA GPU visible inside container." >&2
    exit 1
fi

IFS=':.' read -r DOMAIN BUS SLOT FUNCTION <<< "$GPU_BDF"

BUS_DEC=$((16#$BUS))
SLOT_DEC=$((16#$SLOT))
FUNCTION_DEC=$((16#$FUNCTION))

XORG_BUS_ID="PCI:${BUS_DEC}:${SLOT_DEC}:${FUNCTION_DEC}"

XORG_DISPLAY="${XORG_DISPLAY:-DP-0}"
XORG_WIDTH="${XORG_WIDTH:-3840}"
XORG_HEIGHT="${XORG_HEIGHT:-2160}"

# These values enter Xorg configuration text. Accept one display identifier and
# bounded decimal dimensions, not arbitrary configuration or modeline content.
if [[ ! "$XORG_DISPLAY" =~ ^(DP|DVI-D|DVI-I|HDMI|DFP|CRT)-[0-9]+$ ]] \
    || [[ ! "$XORG_WIDTH" =~ ^[1-9][0-9]{1,4}$ ]] \
    || [[ ! "$XORG_HEIGHT" =~ ^[1-9][0-9]{1,4}$ ]]; then
    echo 'Invalid XORG_DISPLAY, XORG_WIDTH or XORG_HEIGHT.' >&2
    exit 1
fi
if (( XORG_WIDTH > 32768 || XORG_HEIGHT > 32768 )); then
    echo 'Xorg startup dimensions must not exceed 32768.' >&2
    exit 1
fi

# Preserve the original 4K timings unless an installation overrides the size.
if [[ "$XORG_WIDTH" == 3840 && "$XORG_HEIGHT" == 2160 ]]; then
    XORG_MODE=3840x2160_60
    XORG_MODELINE='Modeline "3840x2160_60" 533.25 3840 3888 3920 4000 2160 2163 2168 2222 +HSync -VSync'
else
    XORG_MODELINE="$(cvt -r "$XORG_WIDTH" "$XORG_HEIGHT" 60 | grep '^Modeline')"
    XORG_MODE="$(awk '{print $2}' <<< "$XORG_MODELINE" | tr -d '\"')"
fi

mkdir -p /etc/X11/xorg.conf.d

export XORG_MODELINE XORG_BUS_ID XORG_DISPLAY XORG_MODE XORG_WIDTH XORG_HEIGHT
envsubst < /etc/X11/xorg.conf.d/20-nvidia.conf.template \
  > /etc/X11/xorg.conf.d/20-nvidia.conf

echo "Configured Xorg on ${GPU_BDF} as ${XORG_BUS_ID}: ${XORG_DISPLAY} ${XORG_MODE}"

