# syntax=docker/dockerfile:1.29

ARG ENABLE_BOLT=false

# Compile against the same Ubuntu userspace and CEF bundle used at runtime.
FROM ubuntu:24.04 AS bolt-builder
ARG DEBIAN_FRONTEND=noninteractive
ARG ENABLE_BOLT
ARG BOLT_VERSION=0.24.0
ARG BOLT_COMMIT=d8589d80f9849e51f121646e31daa5be7038da28
ARG CEF_VERSION=139.0.7258.139
ARG CEF_SHA256=aeb98ff1f621c8f7c5f0be6c34acefaf4fe4be763004a9d2a9e933d1cd914650
ARG BOLT_BUILD_JOBS=2

WORKDIR /home/gamer

RUN mkdir -p /out \
    && case "$ENABLE_BOLT" in \
        true) \
            test "$(dpkg --print-architecture)" = amd64 \
            && apt-get update \
            && apt-get install -y --no-install-recommends \
                ca-certificates curl git build-essential cmake ninja-build \
                pkg-config libx11-dev libxcb1-dev libarchive-dev xz-utils \
                libnss3 libnspr4 libatk1.0-0t64 libatk-bridge2.0-0t64 \
                libatspi2.0-0t64 libgtk-3-0t64 libcups2t64 libasound2t64 \
                libgbm1 libdrm2 libxkbcommon0 libxcomposite1 libxdamage1 \
                libxfixes3 libxrandr2 libglib2.0-0t64 libdbus-1-3 \
                libxext6 libxshmfence1 \
            && /usr/local/bin/build-bolt ;; \
        false) ;; \
        *) echo 'ENABLE_BOLT must be true or false' >&2; exit 1 ;; \
    esac

# Stage optional integration assets only when Bolt is enabled. Bind mounts keep
# the cover, app template, and home helper out of disabled image layers entirely.
RUN --mount=type=bind,source=sunshine-config,target=/assets \
    --mount=type=bind,source=scripts,target=/scripts \
    if [ "$ENABLE_BOLT" = true ]; then \
        install -d -m 0755 /out/usr/local/share/headless-sunshine-steam/covers \
        && chmod 0755 /out/usr/local/share/headless-sunshine-steam \
        && install -m 0644 /assets/osrs-app.json /out/usr/local/share/headless-sunshine-steam/osrs-app.json \
        && install -m 0644 /assets/covers/bolt-rs.png /out/usr/local/share/headless-sunshine-steam/covers/bolt-rs.png \
        && install -m 0755 /scripts/prepare-bolt-home /out/usr/local/bin/prepare-bolt-home \
        && install -m 0755 /scripts/stop-bolt-session /out/usr/local/bin/stop-bolt-session \
        && install -m 0755 /scripts/osrs-controller /out/usr/local/bin/osrs-controller; \
    fi

FROM ubuntu:24.04 AS runtime

ARG DEBIAN_FRONTEND=noninteractive
ARG ENABLE_BOLT

# renovate: datasource=github-releases depName=LizardByte/Sunshine
ARG SUNSHINE_VERSION=v2026.914.233613
# renovate: datasource=github-releases depName=Heroic-Games-Launcher/HeroicGamesLauncher
ARG HEROIC_VERSION=v2.22.3
ARG SUNSHINE_DEB_NAME

ENV NVIDIA_DRIVER_CAPABILITIES=all
ENV GAMER_UID=1000 \
    GAMER_USER=gamer \
    GAMER_HOME=/home/gamer

# Install Steam and the graphics, desktop and audio dependencies.

COPY --from=bolt-builder /out/ /
RUN dpkg --add-architecture i386 \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        wget \
        python3 \
        software-properties-common \
    && add-apt-repository -y multiverse \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        \
        # X11
        xserver-xorg-core \
        xserver-xorg-input-libinput \
        x11-xserver-utils \
        x11-utils \
        xcvt \
        mesa-utils \
        vulkan-tools \
        \
        # Desktop/window management
        openbox \
        picom \
        wmctrl \
        xdotool \
        \
        # User session
        dbus-x11 \
        tini \
        procps \
        psmisc \
        \
        # Audio
        pipewire \
        pipewire-pulse \
        pipewire-audio \
        wireplumber \
        pulseaudio-utils \
        \
        # Steam
        steam-installer \
        steam-devices \
        \
        # 32-bit Steam libraries
        libxtst6:i386 \
        libgtk2.0-0:i386 \
        libpipewire-0.3-0:i386 \
        libxcb-res0:i386 \
        libgl1:i386 \
        libglx0:i386 \
        libegl1:i386 \
        libvulkan1:i386 \
        gettext-base \
        # Controller diagnostics
        joystick \
    # Ubuntu installs the Steam launcher under /usr/games.
    && ln -sfv /usr/games/steam /usr/local/bin/steam \
    && sunshine_deb="${SUNSHINE_DEB_NAME:-sunshine_${SUNSHINE_VERSION#v}-1+ubuntu24.04_amd64.deb}" \
    && curl -fL \
        "https://github.com/LizardByte/Sunshine/releases/download/${SUNSHINE_VERSION}/${sunshine_deb}" \
        -o /tmp/sunshine.deb \
    && apt-get install -y /tmp/sunshine.deb \
    && rm -fv /tmp/sunshine.deb \
    # Install Heroic Games Launcher (Epic/GOG/Amazon) from its official .deb.
    # The .deb installs the Electron app under /opt/Heroic with a
    # /usr/share/applications/heroic.desktop entry (Exec=/opt/Heroic/heroic).
    && curl -fL \
        "https://github.com/Heroic-Games-Launcher/HeroicGamesLauncher/releases/download/${HEROIC_VERSION}/Heroic-${HEROIC_VERSION#v}-linux-amd64.deb" \
        -o /tmp/heroic.deb \
    && apt-get install -y /tmp/heroic.deb \
    && rm -fv /tmp/heroic.deb \
    && rm -rfv /var/lib/apt/lists/* \
    # Expose Heroic on PATH (mirrors the steam symlink above) so Sunshine's
    # detached commands can invoke it, and seed Sunshine's assets with the
    # Heroic cover art so "image-path": "heroic.png" resolves to a real icon.
    && ln -sfv /opt/Heroic/heroic /usr/local/bin/heroic \
    && for size in 512x512 256x256 128x128 64x64; do \
        if [ -f "/usr/share/icons/hicolor/${size}/apps/heroic.png" ]; then \
            cp -v "/usr/share/icons/hicolor/${size}/apps/heroic.png" /usr/share/sunshine/heroic.png; \
            break; \
        fi; \
    done \
    && test -f /usr/share/sunshine/heroic.png \
    # Only runtime libraries and Java for RuneLite enter the optional gaming image.
    && if [ "$ENABLE_BOLT" = true ]; then \
        apt-get update \
        && apt-get install -y --no-install-recommends \
            libarchive13t64 libstdc++6 libnss3 libnspr4 libatk1.0-0t64 \
            libatk-bridge2.0-0t64 libatspi2.0-0t64 libgtk-3-0t64 \
            libcups2t64 libasound2t64 libgbm1 libdrm2 libxkbcommon0 \
            libxcomposite1 libxdamage1 libxfixes3 libxrandr2 \
            libglib2.0-0t64 libdbus-1-3 libx11-6 libxcb1 libxext6 \
            libxshmfence1 fonts-dejavu-core openjdk-17-jre python3-evdev libxtst6 \
        && rm -rfv /var/lib/apt/lists/*; \
    fi \
    # Fail the image build on missing libraries or incompatible symbol versions.
    && if [ "$ENABLE_BOLT" = true ]; then \
        for binary in /opt/bolt-launcher/bolt /opt/bolt-launcher/*.so*; do \
            ldd "$binary" > /tmp/bolt-ldd.txt 2>&1 \
                || { cat /tmp/bolt-ldd.txt; exit 1; }; \
            cat /tmp/bolt-ldd.txt; \
            if grep -q 'not found' /tmp/bolt-ldd.txt; then exit 1; fi; \
        done; \
        rm -fv /tmp/bolt-ldd.txt; \
    fi
    # Create the user that owns the persistent home directory.
COPY scripts/init/template /
RUN /usr/local/bin/finalize-setup.sh
    
EXPOSE \
    47984/tcp \
    47989/tcp \
    47990/tcp \
    48010/tcp \
    47998/udp \
    47999/udp \
    48000/udp 

ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/container-entrypoint.sh"]
