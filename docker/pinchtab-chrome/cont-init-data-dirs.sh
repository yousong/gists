#!/bin/sh
# Runs as root via jlesage cont-init, before the app user starts.
#
# Docker auto-creates the parent directories of bind-mounted files (e.g.
# /data/.config/pinchtab/config.json) as root:root 755 *inside* the /data
# volume. Chrome then fails to create its Crashpad database under
# $XDG_CONFIG_HOME (=/data/.config) and aborts with int3:
#   chrome failed to start: chrome_crashpad_handler: --database is required
# Ensure the data tree is writable by the app user on every container start.
set -eu

data_dir="${DATA_DIR:-/data}"
app_uid="${USER_ID:-1000}"
app_gid="${GROUP_ID:-1000}"

mkdir -p "$data_dir/.config" "$data_dir/.pinchtab"
chown -R "$app_uid:$app_gid" \
    "$data_dir/.config" "$data_dir/.pinchtab" \
    "$data_dir/.cache" "$data_dir/.local" 2>/dev/null || true
chmod 775 "$data_dir/.config" "$data_dir/.pinchtab"
