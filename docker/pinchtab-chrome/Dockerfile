ARG PINCHTAB_VERSION=0.15.2

# glibc base → real Google Chrome is installable (Alpine variant is musl-only).
# Same VNC/noVNC scaffolding as the alpine pinchtab image.
FROM jlesage/baseimage-gui:debian-13-v4
ARG PINCHTAB_VERSION
ARG TARGETARCH

LABEL org.opencontainers.image.source="https://github.com/pinchtab/pinchtab"
LABEL org.opencontainers.image.description="pinchtab on real Google Chrome (VNC headed)"

RUN set -ex \
    # google-chrome-stable hard-depends on systemd; its postinst does a bare
    # `mkdir /var/log`, which fails on this base image's dangling
    # /var/log -> /config/log symlink. Materialize the target first.
    && mkdir -p /config/log \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
       wget gnupg ca-certificates \
       fonts-noto-cjk fonts-noto-color-emoji \
       dumb-init socat libnss3 \
    # Google Chrome repo (glibc)
    && wget -qO- https://dl.google.com/linux/linux_signing_key.pub \
         | gpg --dearmor -o /usr/share/keyrings/google-chrome.gpg \
    && echo "deb [arch=amd64 signed-by=/usr/share/keyrings/google-chrome.gpg] https://dl.google.com/linux/chrome/deb/ stable main" \
         > /etc/apt/sources.list.d/google-chrome.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends google-chrome-stable \
    # Pin: no silent auto-upgrades in a long-lived container (rebuild to bump)
    && apt-mark hold google-chrome-stable \
    && rm -rf /var/lib/apt/lists/*

RUN mkdir -p /data && chmod 777 /data

# bind-mount parents (e.g. /data/.config) are created root-owned by docker;
# make them app-writable before the app starts (Chrome needs $XDG_CONFIG_HOME)
COPY --chmod=0755 cont-init-data-dirs.sh /etc/cont-init.d/12-data-dirs.sh

# add-pkg helper (jlesage) works on debian; extra runtime libs chrome may need
RUN add-pkg xdg-utils libu2f-udev libvulkan1

ADD --chmod=755 https://github.com/pinchtab/pinchtab/releases/download/v${PINCHTAB_VERSION}/pinchtab-linux-${TARGETARCH} /usr/local/bin/pinchtab
COPY --chmod=0755 docker-entrypoint.sh /startapp.sh

ENV HOME=/data \
    XDG_CONFIG_HOME=/data/.config \
    KEEP_APP_RUNNING=1 \
    VNC_RESOLUTION="1920x1080" \
    APP_NAME="PinchTab"

EXPOSE 9867 5900 5800

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD /bin/sh -lc 'pinchtab health >/dev/null' || exit 1
