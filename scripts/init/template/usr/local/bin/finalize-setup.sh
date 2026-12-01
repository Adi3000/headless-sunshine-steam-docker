#!/bin/bash
set -eux

existing_user="$(getent passwd 1000 | cut -d: -f1 || true)"; \
existing_group="$(getent group 1000 | cut -d: -f1 || true)"; \
\
if [ -n "$existing_group" ] && [ "$existing_group" != "${GAMER_USER}" ]; then \
    groupmod -n ${GAMER_USER} "$existing_group"; \
elif [ -z "$existing_group" ]; then \
    groupadd --gid 1000 ${GAMER_USER}; \
fi; \
\
if [ -n "$existing_user" ] && [ "$existing_user" != "${GAMER_USER}" ]; then \
    usermod \
        --login ${GAMER_USER} \
        --home /home/${GAMER_USER} \
        --move-home \
        --shell /bin/bash \
        "$existing_user"; \
elif [ -z "$existing_user" ]; then \
    useradd \
        --uid 1000 \
        --gid 1000 \
        --create-home \
        --shell /bin/bash \
        ${GAMER_USER}; \
fi \
&& install -d -o ${GAMER_USER} -g ${GAMER_USER} \
    /home/${GAMER_USER}/.config \
    /home/${GAMER_USER}/.local \
    /home/${GAMER_USER}/.local/share \
    /home/${GAMER_USER}/.local/state \
    /home/${GAMER_USER}/.cache \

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

# Avoid recursively changing ownership of persistent Steam data.
mkdir -p "$GAMER_HOME" /games
chown "$GAMER_USER:$GAMER_USER" "$GAMER_HOME"
chown "$GAMER_USER:$GAMER_USER" /games

# Seed the standard XDG directories and ensure they belong to the gamer
# user. A fresh persistent home can otherwise leave e.g. ~/.config owned by
# root (created while installing Sunshine's managed files), which makes GUI
# apps launched as gamer fail at startup because they cannot create their
# own config subdirectories.
# Only the top-level directories are chowned, never their contents.
mkdir -p \
    "$GAMER_HOME/.config" \
    "$GAMER_HOME/.local/share" \
    "$GAMER_HOME/.local/state" \
    "$GAMER_HOME/.cache"
chown "$GAMER_USER:$GAMER_USER" \
    "$GAMER_HOME/.config" \
    "$GAMER_HOME/.local" \
    "$GAMER_HOME/.local/share" \
    "$GAMER_HOME/.local/state" \
    "$GAMER_HOME/.cache"

# The shared /games mount holds every game library in one place:
# /games/SteamLibrary for Steam and /games/Heroic for Heroic
# (Epic/GOG/Amazon installs and Wine prefixes). The steamapps/ subdirectory
# marks SteamLibrary as a valid Steam library folder - without it the client
# drops the entry from libraryfolders.vdf on first launch.
mkdir -p /games/SteamLibrary/steamapps /games/Heroic
chown "$GAMER_USER:$GAMER_USER" /games/SteamLibrary /games/SteamLibrary/steamapps /games/Heroic

# Migrate Heroic data out of the Steam library for setups created before
# /games became the shared parent (back then /games was the Steam library
# itself, so Heroic lived at /games/Heroic == <old-library>/Heroic). Only
# moves when the new location is still empty, so existing data is never
# merged over or deleted; same-filesystem rename, nothing is copied.
LEGACY_HEROIC=/games/SteamLibrary/Heroic

if [[ -d "$LEGACY_HEROIC" ]] \
    && [[ -z "$(ls -A /games/Heroic)" ]] \
    && [[ -n "$(ls -A "$LEGACY_HEROIC")" ]]; then
    echo "Migrating legacy Heroic library $LEGACY_HEROIC to /games/Heroic..."
    mv "$LEGACY_HEROIC"/* "$LEGACY_HEROIC"/.* /games/Heroic/ 2>/dev/null || true
    rmdir --ignore-fail-on-non-empty "$LEGACY_HEROIC" 2>/dev/null || true
fi

# Seed Heroic's default install/prefix locations without ever touching
# existing user settings (Heroic merges these factory-style defaults under
# stored values on launch).
HEROIC_CONF_DIR="$GAMER_HOME/.config/heroic"
HEROIC_CONF="$HEROIC_CONF_DIR/config.json"

install -d \
    --owner="$GAMER_USER" \
    --group="$GAMER_USER" \
    "$HEROIC_CONF_DIR"

if [[ ! -e "$HEROIC_CONF" ]]; then
    install \
        --owner="$GAMER_USER" \
        --group="$GAMER_USER" \
        --mode=0644 \
        /usr/local/share/headless-sunshine-steam/heroic-config.json \
        "$HEROIC_CONF"
fi

# Clean up the legacy ~/Games/Heroic seed from earlier images, but only when
# empty so existing game data is never touched.
rmdir --ignore-fail-on-non-empty "$GAMER_HOME/Games/Heroic" 2>/dev/null || true
rmdir --ignore-fail-on-non-empty "$GAMER_HOME/Games" 2>/dev/null || true

install -d \
    --owner="$GAMER_USER" \
    --group="$GAMER_USER" \
    --mode=0700 \
    /run/user/1000


# Sunshine managed settings
# Only the Web UI origin and resolution commands are managed automatically.

SUNSHINE_DIR="${GAMER_HOME}/.config/sunshine"
SUNSHINE_CONF="${SUNSHINE_DIR}/sunshine.conf"

install -d \
    --owner="$GAMER_USER" \
    --group="$GAMER_USER" \
    "$SUNSHINE_DIR"

if [[ ! -e "${SUNSHINE_DIR}/apps.json" ]]; then
    install \
        --owner="$GAMER_USER" \
        --group="$GAMER_USER" \
        --mode=0644 \
        /usr/local/share/headless-sunshine-steam/apps.json \
        "${SUNSHINE_DIR}/apps.json"
fi

# Register Bolt before Sunshine reads its persistent app list. The installed
# executable is the source of truth: ENABLE_BOLT is a build-time option.
if [[ -x /usr/local/bin/bolt ]]; then
    /usr/local/bin/prepare-bolt-home
    /usr/local/bin/register-bolt-app \
        "${SUNSHINE_DIR}/apps.json" \
        /usr/local/share/headless-sunshine-steam/osrs-app.json
else
    /usr/local/bin/register-bolt-app "${SUNSHINE_DIR}/apps.json"
fi

# Register the shared Steam library (/games/SteamLibrary) in the client's
# libraryfolders.vdf. Safe here: no Steam process is running, the operation
# is idempotent, and an unrecognized file is left untouched.
/usr/local/bin/steam-register-library.py
