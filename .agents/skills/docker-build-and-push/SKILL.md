---
name: docker-build-and-push
description: >-
  How this repo's docker/ directory and the Build-and-push GitHub Actions
  workflow (docker-build-and-push) are organized and how they work together to
  build & publish container images for docker/* to Docker Hub — release tags and
  testing tags. Use this whenever the user wants to (re)build or publish an image
  under docker/, trigger the docker build workflow, cut a new *-testing tag,
  build all images at once, add a new docker/<name>/ recipe, or understand why a
  docker build run failed or built the wrong tag/directory. Also use for "ship
  <tool> as a docker image", "redeploy the <x> image", or "the docker workflow
  didn't pick up my change". Covers the gh-CLI + device-flow auth needed to
  trigger it, and verifying the pushed tag.
---

# docker/ images and the build-and-push workflow

This repo stores one recipe per container image under `docker/<name>/`, and a
single GitHub Actions workflow builds those recipes and pushes the resulting
images to Docker Hub. The two pieces — the directory layout and the workflow —
are tightly coupled: the workflow reads each directory's `docker-build-env` to
decide what to tag and publish. Knowing both halves lets you trigger exactly the
build you want and diagnose why a run produced the wrong tag or skipped a
directory.

Two things to keep in mind about how the pieces fit together:

- **The workflow checks out from GitHub, not your working tree.** Whatever you
  dispatch, it builds the committed state of the chosen ref. Uncommitted or
  unpushed changes to a `docker/<name>/` directory are not what gets built.
- **A run is a thin wrapper around a shell script.** All real behavior (which
  dirs, which tags, release vs testing) lives in
  `.github/workflows/docker-build-and-push.sh`, so when behavior is confusing,
  read that script rather than guessing from the YAML.

## Layout of docker/

Each `docker/<name>/` is a self-contained image recipe. Three files define how
the workflow treats it:

| File | Required? | Role |
|---|---|---|
| `Dockerfile` | yes | The build context root. The workflow runs `docker build .` with the directory as context. |
| `docker-build-env` | yes, to be built | A bash snippet defining `DOCKER_IMAGE_TAGS=( ... )`. Read (sourced) by the build script. |
| `README.md` | convention | Run instructions (`docker run` + compose). See `docker/AGENTS.md` for conventions. |

Everything else in the directory (`docker-entrypoint.sh`, `cont-init-*.sh`,
`root/`, `bin/`, helper scripts, etc.) is just extra build context the Dockerfile
may `COPY`/`ADD`. The workflow does not care what they are; they only matter to
the Dockerfile.

**A directory is only built if `docker-build-env` exists and is non-empty.** The
script's `build_and_push` skips any directory whose env file is missing or empty
(logs `skipping (missing env file)`). So a `docker/<name>/` with only a
`Dockerfile` is intentionally unbuilt by CI.

### docker-build-env and the tag family

`docker-build-env` exports a bash array of full image tags to publish. Example:

```bash
DOCKER_IMAGE_TAGS=(
	yousong/test:foo-2.4.0
	yousong/test:foo-2.4
	yousong/test:foo-2
	yousong/test:foo
)
```

The array is a **tag family built from a single image**. The script builds and
pushes the **first** tag, then for each remaining tag it does `docker tag <first>
<tag>` and pushes — no rebuild. So one Dockerfile build publishes every version
alias in one run. Order matters: put the canonical/`latest`-style tag first if
you want it to be the one actually built (the others become aliases of it).

To deliberately not build a recipe in CI, leave `DOCKER_IMAGE_TAGS` unset/empty
(the script logs `nothing built (empty or null $DOCKER_IMAGE_TAGS)`).

## The workflow: docker-build-and-push.yaml + .sh

`on:` has two triggers:

1. **`workflow_dispatch`** (manual) with two inputs:
   - `dirs` (string, default `ALL`, required): whitespace-separated directories,
     relative to the repo root, e.g. `docker/foo docker/bar`.
   - `is_testing` (boolean, default false): build `*-testing-*` tags instead of
     the release tags.
2. **`push` to the `testing` branch**, limited to `paths: docker/**`.

The job runs on `ubuntu-latest`: checkout → `docker/login-action` using repo
secrets `DOCKERHUB_USERNAME` / `DOCKERHUB_TOKEN` → run `docker-build-and-push.sh`
with `DOCKER_BUILD_AND_PUSH_DIRS` and `DOCKER_BUILD_AND_PUSH_IS_TESTING` set from
the inputs.

### How the script turns those inputs into builds

Reading `docker-build-and-push.sh` is the reliable way to predict a run. Key
points:

- **Release vs testing tagging.** For each tag, if `is_testing` is true it
  rewrites `repo/name:ver` → `repo/name:testing-ver`
  (`tag="${tag%:*}:testing-${tag#*:}"`). So the same recipe yields a parallel set
  of testing tags without touching the Dockerfile. `is_testing` becomes true two
  ways: the dispatch input, **or** the run being on `refs/heads/testing` (the
  script forces it there). Pushing to the `testing` branch therefore always
  produces testing tags.

- **Which dirs get built.** `build_and_push_dirs` iterates `$DOCKER_BUILD_AND_PUSH_DIRS`
  **unquoted**, so multiple space-separated directories each get built.

- **The "build everything" path is an empty `dirs`, not the literal `ALL`.** The
  expand-to-all guard is:
  ```bash
  if test -z "$DOCKER_BUILD_AND_PUSH_DIRS" || test "$DOCKER_IMAGE_TAGS" = ALL; then
  	DOCKER_BUILD_AND_PUSH_DIRS="$(cd $topdir; echo docker/*)"
  fi
  ```
  It expands to every `docker/*` only when `dirs` is **empty**. The second
  condition checks `DOCKER_IMAGE_TAGS` (which is unset in that scope), so it is
  effectively dead. The input's advertised default of `ALL` is therefore
  misleading: dispatching with the literal string `ALL` does *not* build
  everything — it tries to `cd "$topdir/ALL"`, fails, and `set -o errexit` aborts
  the job. **To build every image, pass an empty `dirs`; to build one or a few,
  name them.** (The `push`→testing trigger hits the empty case naturally, because
  a push run has no `inputs.dirs`.)

- **`set -x` is on**, so the run log echoes every command. That is your ground
  truth for what the run decided: grep the log for `DOCKER_BUILD_AND_PUSH_DIRS:`
  and `build_and_push: <dir>: build and push <tag>` to confirm it targeted the
  directory and tag you intended.

## Prerequisites to trigger a build

You need GitHub auth that can start a workflow run, and the Docker Hub push
credentials already live in the repo. Nothing else is needed on your machine —
the build happens on a GitHub runner.

1. **A GitHub token with permission to dispatch workflows.** `workflow_dispatch`
   requires the classic PAT `repo` scope, or a fine-grained token with
   *Actions: write*. The simplest interactive route, including on a headless box,
   is the `gh` CLI device/web flow (see below). `GITHUB_TOKEN` in an Actions
   context also works if you are chaining from another workflow.

2. **Docker Hub credentials as repo secrets.** Settings → Secrets and variables →
   Actions, named exactly `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN`. The workflow
   references these by name; if either is missing the `Login to Docker Hub` step
   fails and nothing is pushed. You supply them **once** at repo level — not per
   run. (This is repo config, not anything in a working tree.)

3. **The recipe committed and pushed** to the branch you will dispatch on
   (usually the default branch), since the runner checks out from GitHub.

### gh CLI + device flow (works without a browser on this machine)

`gh` auto-detects the repository from the git remote when run inside the clone, so
commands below need no explicit `-R`.

```bash
# install gh if absent (pick your platform's route: release tarball, apt, brew, …)
gh --version || echo "install the GitHub CLI first"

gh auth status   # already logged in with repo scope? if yes, skip to triggering.
```

Device flow (no interactive TTY prompts needed for the browser step; ideal when
the shell has no browser/clipboard):

```bash
# Prints a one-time code; the process stays alive waiting for you to authorize.
gh auth login --hostname github.com --git-protocol ssh --web
#   -> "First copy your one-time code: XXXX-XXXX"
# Open https://github.com/login/device in any browser, enter the code, authorize.
# The code is single-use and expires in ~15 minutes; re-run to get a fresh one
# if it lapses (or is reported expired) before you authorize.
gh auth status   # confirm "Logged in" and that scopes include repo
```

## Triggering a build

Run from the repo (so `gh` knows the repository). Pick the ref whose committed
state you want built — usually the default branch.

```bash
# one image, release tags
gh workflow run docker-build-and-push.yaml --ref <branch> \
  -f dirs=docker/<name> -f is_testing=false

# several images in one run
gh workflow run docker-build-and-push.yaml --ref <branch> \
  -f "dirs=docker/<a> docker/<b>" -f is_testing=false

# build every recipe — pass EMPTY dirs (not "ALL"; see the script gotcha above)
gh workflow run docker-build-and-push.yaml --ref <branch> -f dirs= -f is_testing=false

# testing tags for one image
gh workflow run docker-build-and-push.yaml --ref <branch> \
  -f dirs=docker/<name> -f is_testing=true
```

Confirm the dispatch was accepted and find the run id:

```bash
gh run list --workflow docker-build-and-push.yaml --limit 3
```

## Watching and verifying

```bash
gh run watch <run-id>              # blocks until the run finishes
gh run view <run-id> --log | \
  grep -aE "DOCKER_BUILD_AND_PUSH_DIRS|build_and_push: |docker build|naming to|digest:"
```

Healthy run, in order: `Set up job`, `Checkout`, `Login to Docker Hub`,
`Build and push` all succeed. In the `Build and push` log you want to see the
`set -x` echo confirming your directory and tag, then `naming to
docker.io/<user>/<image>:<tag>` and a push line
`<tag>: digest: sha256:… size: …`. Absence of the expected tag, or a
`skipping (missing env file)` / `nothing built` line, means the recipe's
`docker-build-env` was empty or the dir name was wrong.

Independently verify the tag actually landed on Docker Hub (no auth needed):

```bash
curl -s "https://hub.docker.com/v2/repositories/<user>/<image>/tags/<tag>" | \
  head -c 400
```

A `"message":"not found"` means it wasn't pushed; a body with `"name":"<tag>"`
and a `digest` confirms it.

## Adding a new docker/<name>/ recipe

1. Create `docker/<name>/Dockerfile`, `docker/<name>/docker-build-env`
   (`DOCKER_IMAGE_TAGS=( yousong/test:<name> )`, add version aliases as needed),
   and `docker/<name>/README.md` following `docker/AGENTS.md` (pinned base tags,
   `set -ex`, clean package caches in the same layer, `docker run` + compose
   examples).
2. Commit and push to the branch you'll build from.
3. Dispatch as above with `dirs=docker/<name>`.

## Troubleshooting

- **Run failed almost immediately at the build step** → likely passed literal
  `dirs=ALL` (see the gotcha) or a directory that doesn't exist; the script
  `cd`s into it and `errexit` aborts. Use a real path or empty `dirs`.
- **`Login to Docker Hub` failed** → repo secrets missing/misnamed or the token
  lacks push rights for the target namespace.
- **Image didn't update after a code change** → the change wasn't on the ref you
  dispatched (runner builds committed state), or you dispatched `--ref` at an old
  commit.
- **Wrong tag / testing vs release** → check `is_testing`; a push run on the
  `testing` branch always forces testing tags.
- **A directory silently skipped** → its `docker-build-env` is absent or empty
  (`skipping (missing env file)` / `nothing built` in the log).
