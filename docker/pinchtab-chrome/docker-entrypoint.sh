#!/bin/sh
set -eu

# The debian-13 jlesage baseimage forces HOME=/config on the app user
# (its alpine sibling keeps the image ENV). PinchTab state must live under
# /data so it survives on the mounted volume.
export HOME=/data
home_dir="$HOME"
xdg_config_home="${XDG_CONFIG_HOME:-$home_dir/.config}"
# PinchTab's actual default config location (~/.pinchtab/config.json)
default_config_path="$home_dir/.pinchtab/config.json"

mkdir -p "$home_dir" "$xdg_config_home" "$(dirname "$default_config_path")"

# Generate a persisted config on first boot.
# The PINCHTAB_TOKEN env var can be used to set an auth token via Docker secrets
# or environment variables. Prefer Docker secrets for sensitive data:
#   docker run -e PINCHTAB_TOKEN_FILE=/run/secrets/pinchtab_token
if [ -z "${PINCHTAB_CONFIG:-}" ] && [ ! -f "$default_config_path" ]; then
  /usr/local/bin/pinchtab config init >/dev/null
  # Pin the real Google Chrome binary (this image's whole point).
  # Only written on first boot; for pre-existing configs run once:
  #   docker exec <ctr> pinchtab config set browser.binary /usr/bin/google-chrome-stable
  #   docker exec <ctr> pinchtab config set browsers.default chrome
  #   docker exec <ctr> pinchtab server restart
  /usr/local/bin/pinchtab config set browser.binary /usr/bin/google-chrome-stable >/dev/null
  /usr/local/bin/pinchtab config set browsers.default chrome >/dev/null
  # Docker containers need to bind to 0.0.0.0 for port publishing to work
  /usr/local/bin/pinchtab config set server.bind "0.0.0.0" >/dev/null
  # VNC image defaults to headed mode so the browser is visible in the desktop
  if [ "${PINCHTAB_MODE:-}" = "headed" ]; then
    /usr/local/bin/pinchtab config set instanceDefaults.mode headed >/dev/null
  fi
  if [ -n "${PINCHTAB_TOKEN:-}" ]; then
    /usr/local/bin/pinchtab config set server.token "$PINCHTAB_TOKEN" >/dev/null
  fi
fi

# Default to pinchtab server if no arguments provided
if [ $# -eq 0 ]; then
  set -- pinchtab server
fi

# Redirect stdin from /dev/null for the main process.
# This makes isInteractiveTerminal() return false, so the security wizard
# runs in non-interactive mode instead of blocking waiting for input.
# (jlesage baseimage allocates a TTY, which would otherwise trigger the wizard)
exec "$@" < /dev/null
