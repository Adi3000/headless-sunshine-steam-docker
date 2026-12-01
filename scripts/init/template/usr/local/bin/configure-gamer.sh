#!/bin/bash


SUNSHINE_DIR="~/.config/sunshine"
SUNSHINE_CONF="${SUNSHINE_DIR}/sunshine.conf"
STEAM_CLIENT="${GAMER_HOME}/.steam/debian-installation/ubuntu12_32/steam"

configure_sunshine() {
    touch "$SUNSHINE_CONF"

    TMP="$(mktemp)"

    awk \
        -v origin="${SUNSHINE_CORS_ORIGIN:-}" \
        -v prep='[{"do":"/usr/local/bin/sunshine-resolution-do","undo":"/usr/local/bin/sunshine-resolution-undo"}]' '
        BEGIN {
            cors_replaced = 0
            prep_replaced = 0
        }

        /^[[:space:]]*csrf_allowed_origins[[:space:]]*=/ {
            if (origin == "") {
                print
            } else if (!cors_replaced) {
                print "csrf_allowed_origins = " origin
                cors_replaced = 1
            }
            next
        }

        /^[[:space:]]*global_prep_cmd[[:space:]]*=/ {
            if (!prep_replaced) {
                print "global_prep_cmd = " prep
                prep_replaced = 1
            }
            next
        }

        {
            print
        }

        END {
            if (origin != "" && !cors_replaced) {
                print "csrf_allowed_origins = " origin
            }

            if (!prep_replaced) {
                print "global_prep_cmd = " prep
            }
        }
    ' "$SUNSHINE_CONF" > "$TMP"

    cat "$TMP" > "$SUNSHINE_CONF"
    rm -f "$TMP"
}

shutdown_steam() {
    local status

    timeout --signal=TERM --kill-after=1s 5s \
        su - "$GAMER_USER" -c \
        'PATH="/tmp/steam-headless-bin:/usr/local/bin:/usr/games:/usr/bin:/bin" DISPLAY=:0 steam -shutdown' \
        && return 0

    status=$?

    if [[ "$status" -eq 124 || "$status" -eq 137 ]]; then
        echo "Steam shutdown timed out after 5 seconds; continuing."
    else
        echo "Steam shutdown exited with status ${status}; continuing."
    fi
}

if [[ ! -x "$STEAM_CLIENT" ]]; then
    echo "Steam client missing; bootstrapping into ${GAMER_HOME}..."

    PATH="/tmp/steam-headless-bin:/usr/local/bin:/usr/games:/usr/bin:/bin" DISPLAY=:0 steam -silent &

    STEAM_BOOTSTRAP_PID="$!"

    for _ in $(seq 1 600); do
        [[ -x "$STEAM_CLIENT" ]] && break

        if ! kill -0 "$STEAM_BOOTSTRAP_PID" 2>/dev/null; then
            break
        fi

        sleep 1
    done

    if [[ ! -x "$STEAM_CLIENT" ]]; then
        echo "Steam bootstrap did not complete." >&2
        exit 1
    fi

    # Give the updater a moment to finish committing files.
    sleep 5

    shutdown_steam

    kill "$STEAM_BOOTSTRAP_PID" 2>/dev/null || true
    sleep 1
    kill -KILL "$STEAM_BOOTSTRAP_PID" 2>/dev/null || true

    wait "$STEAM_BOOTSTRAP_PID" 2>/dev/null || true
else
    echo "Checking Steam client installation/update..."

    # Run the updater without leaving Steam active before Sunshine starts it.
    shutdown_steam
fi

# Do not let an updater-owned Steam process leak into the Sunshine session.
for _ in $(seq 1 10); do
    if ! pgrep -u "$GAMER_UID" -x steam >/dev/null 2>&1; then
        break
    fi
    sleep 0.5
done

pkill -KILL -u "$GAMER_UID" -x steam 2>/dev/null || true
configure_sunshine