# pinchtab-chrome

pinchtab on **real Google Chrome** (glibc, Debian base) instead of the Alpine
musl Chromium of `../pinchtab`. Real Chrome brings a stock browser fingerprint,
proprietary codecs / Widevine, and full browser-level Google account sign-in —
useful whenever site-side client classification treats musl-Chromium as an
anomaly.

## Build

```bash
docker build -t yousong/test:pinchtab-chrome .
```

## Run

```bash
docker run -d --name pinchtab-chrome \
  -e PINCHTAB_TOKEN="<token>" \
  -e PINCHTAB_MODE=headed \
  -v pinchtab-chrome-data:/data \
  -p 5800:5800 -p 9867:9867 yousong/test:pinchtab-chrome
```

Use a **fresh volume** for `/data` — profile state built by musl Chromium
should not be mixed with a real Chrome profile.

## Smoke checklist

1. `docker exec pinchtab-chrome pinchtab doctor` → all checks pass, Chrome
   binary found and starts.
2. Open the web desktop (`http://<host>:5800`) → real Chrome launches headed
   (`pinchtab config get browser.binary` = `/usr/bin/google-chrome-stable`).
3. Sign into accounts **inside that Chrome** when needed — the profile persists
   under `/data` across restarts.
4. `GET :9867/health` with the token → `defaultInstance.status == running`.

## Deploy

```yaml
services:
  pinchtab:
    image: yousong/test:pinchtab-chrome
    volumes:
      - pinchtab-chrome-data:/data   # new volume, not the Chromium one
    # Chrome's security machinery is CPU-heavy; give it room to breathe
    deploy:
      resources:
        limits:
          cpus: "4"
```

`docker compose up -d`, then re-run the checklist against the deployed instance.

## MCP client

PinchTab exposes an MCP server over stdio via `pinchtab mcp`. The container
already has the binary, config and server token under `/data/.pinchtab`, so the
simplest setup is to run the MCP process **inside the running container** with
`docker exec -i` — no local `pinchtab` install or token copy is needed.

Always use `-i` (never `-t`) so stdin/stdout stay clean JSON-RPC. Add
`--context <name>` before `exec` if the container is not in the current Docker
context (the examples below use `--context default`).

### OpenCode (`opencode.jsonc`)

```jsonc
{
  "$schema": "https://opencode.ai/config.json",
  "mcp": {
    "pinchtab": {
      "type": "local",
      "command": [
        "docker", "--context", "default", "exec", "-i",
        "-e", "HOME=/data",
        "-e", "PINCHTAB_CONFIG=/data/.pinchtab/config.json",
        "pinchtab-chrome", "pinchtab", "mcp"
      ],
      "enabled": true
    }
  }
}
```

The `-e` flags make `docker exec` find the same config the server uses; the
token is read from that config, so it never needs to be stored in the client
config.

### Other MCP clients (Claude Desktop / Cursor / VS Code)

For clients using the `mcpServers` shape, the equivalent is:

```json
{
  "mcpServers": {
    "pinchtab": {
      "command": "docker",
      "args": [
        "--context", "default", "exec", "-i",
        "-e", "HOME=/data",
        "-e", "PINCHTAB_CONFIG=/data/.pinchtab/config.json",
        "pinchtab-chrome", "pinchtab", "mcp"
      ]
    }
  }
}
```

For remote/tunneled use with a host-installed `pinchtab`, point it at the API
instead: `PINCHTAB_TOKEN=<token> pinchtab --server http://<host>:9867 mcp`.

## Rollback

Switch the service `image:` back to `yousong/test:pinchtab` (kept in
`../pinchtab`) along with its original volume.

## Notes

- **Never `pinchtab server restart` via `docker exec` in this image** — the exec
  env lacks `DISPLAY`, so the restarted server spawns Chrome without an X
  display, and the instance health-check loops (`instance not ready`). Use
  `docker restart <container>` instead (jlesage init re-provides the full env).
- **Bind-mounted config files need app-writable parent dirs.** Docker creates
  bind-mount parent dirs (e.g. `/data/.config`) as `root:root 755` inside the
  volume → Chrome can't create its Crashpad dir under `XDG_CONFIG_HOME` and
  aborts (`int3` traps in dmesg; logs show
  `chrome failed to start: chrome_crashpad_handler: --database is required`).
  Fixed in-image by `cont-init-data-dirs.sh` (`/etc/cont-init.d/12-data-dirs.sh`,
  runs as root pre-app, chowns `/data/.config` + `/data/.pinchtab`).
- The debian-13 baseimage forces `HOME=/config` on the app user (alpine's
  cinit kept the image ENV). The entrypoint re-exports `HOME=/data` so
  pinchtab state (`/data/.pinchtab`) lives on the mounted volume.
- Cookie export / sensitive endpoints need `security.allowCookies=true` and the
  target domains in `security.allowedDomains` (or IDPI strict mode off).
- `google-chrome-stable` hard-depends on `systemd`; its postinst fails on this
  base image unless the dangling `/var/log -> /config/log` symlink is
  materialized first (`mkdir -p /config/log` before apt — already in Dockerfile).
- `google-chrome-stable` is `apt-mark hold`-ed → no silent auto-updates; bump
  by rebuilding the image.
- Chrome runs **headed** on the baseimage's X display as the `app` user;
  pinchtab adds `--no-sandbox` itself (verified in process args).
