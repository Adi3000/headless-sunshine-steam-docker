#!/bin/bash

/usr/local/bin/configure-x11.sh

Xorg :0 \
    -noreset \
    -nolisten tcp \
    -ac \
    >/var/log/Xorg.0.log 2>&1 &



XORG_PID="$!"

cleanup() {
    kill "$SESSION_PID" 2>/dev/null || true
    kill "$XORG_PID" 2>/dev/null || true
}

SESSION_PID=""

trap cleanup TERM INT EXIT


echo -n "Waiting for X11..."

for _ in $(seq 1 100); do
    if DISPLAY=:0 xrandr >/dev/null 2>&1; then
        break
    fi

    if ! kill -0 "$XORG_PID" 2>/dev/null; then
        echo "Xorg exited unexpectedly:" >&2
        tail -100 /var/log/Xorg.0.log >&2 || true
        exit 1
    fi
    echo -n "."
    sleep 0.1
done

if ! DISPLAY=:0 xrandr >/dev/null 2>&1; then
    echo "Xorg did not become ready." >&2
    tail -100 /var/log/Xorg.0.log >&2 || true
    exit 1
fi

su - "$GAMER_USER" -c \
    'exec dbus-run-session -- /usr/local/bin/gaming-session'
