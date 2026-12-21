#!/usr/bin/env bash
# Bumps everything pinned in this repo that `nix flake update` leaves alone: the packages
# in pkgs/, flake inputs pinned to a release tag and the BeamMP client mods. The home-ops
# nix-cache builder runs this after `nix flake update` and commits whatever it changes,
# with the lines it prints in the commit message. Also fine to run by hand.
#
# To track something new, add a line to `updates` at the bottom; the first word picks the
# update_<kind> function below that handles it.
# Needs git, curl, jq and nix (nix-update comes from the flake's own nixpkgs). Plain bash
# for the edits, because the builder's image has no sed.
set -euo pipefail
shopt -s inherit_errexit
cd "$(dirname "$0")/.."

export NIX_CONFIG="extra-experimental-features = nix-command flakes"$'\n'"${NIX_CONFIG:-}"

# replace FILE OLD NEW: swap the first occurrence of OLD for NEW in FILE.
replace() {
  local content
  content=$(<"$1")
  if [[ $content != *"$2"* ]]; then
    echo "$1: $2 not found" >&2
    return 1
  fi
  printf '%s\n' "${content/"$2"/"$3"}" >"$1"
}

# json_edit FILE JQ-ARGS...: rewrite the JSON in FILE through jq.
json_edit() {
  local file=$1 out
  shift
  out=$(jq "$@" "$file")
  printf '%s\n' "$out" >"$file"
}

# quiet CMD...: run CMD, showing its output only if it fails.
quiet() {
  local log
  if ! log=$("$@" 2>&1); then
    tail -n 20 <<<"$log" >&2
    return 1
  fi
}

# attr ATTR: a flake package attribute, as a string.
attr() {
  nix eval --raw ".#$1"
}

# pkg_file ATTR: the file in this repo that defines a package, from its meta.position.
pkg_file() {
  local pos
  pos=$(attr "$1.meta.position")
  pos=${pos#/nix/store/*-source/}
  echo "${pos%:*}"
}

# github PATH: GET PATH from the GitHub API, authenticated when GITHUB_TOKEN is set.
github() {
  local auth=()
  [ -z "${GITHUB_TOKEN:-}" ] || auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
  curl -fsSL --retry 4 --retry-all-errors --retry-delay 15 "${auth[@]}" "https://api.github.com/$1"
}

# prefetch URL: the hash fetchurl wants for URL. Nix's own download retries are
# milliseconds apart, so a short outage upstream (nightly.link answered HTTP 500 at 01:00
# on 2026-12-21) failed the whole nightly run; back off for up to ten minutes instead.
prefetch() {
  local attempt
  for attempt in 1 2 3 4 5; do
    nix store prefetch-file --json --name source "$1" | jq -er .hash && return 0
    [ "$attempt" -lt 5 ] || break
    echo "prefetch $1: attempt $attempt failed, retrying in $((attempt * 60))s" >&2
    sleep $((attempt * 60))
  done
  return 1
}

# fod_hash ATTR: the real hash of a fixed-output derivation whose hash is set to "".
fod_hash() {
  local log
  if log=$(nix build --no-link ".#$1" 2>&1); then
    echo "$1: built although its hash is empty" >&2
    return 1
  fi
  if ! grep -o 'got: *sha256-[A-Za-z0-9+/=]*' <<<"$log" | grep -o 'sha256-.*'; then
    tail -n 20 <<<"$log" >&2
    return 1
  fi
}

# package ATTR [NIX-UPDATE OPTIONS]: a package in pkgs/, bumped by nix-update, which
# also redoes its src hash and dependency hashes it knows (npmDeps, goModules, cargoDeps,
# ...). Takes the newest stable release; --version=unstable allows pre-releases and
# --version=branch follows the default branch.
update_package() {
  local name=$1 old new
  shift
  old=$(attr "$name.version")
  quiet "$nix_update" --flake --use-github-releases "$@" "$name"
  new=$(attr "$name.version")
  [ "$old" = "$new" ] || echo "$name: $old -> $new"
}

# cmake-lock ATTR PINS LOCKFILE: PINS is a JSON file of sources ATTR fetches itself, each
# {lock, ref, hash}, where lock names a set() variable in LOCKFILE, a file in ATTR's src.
# Moves every ref to the value the current src locks it to and rebuilds the hash of each
# entry that changed through ATTR.pins.<entry>. List it after ATTR's package line.
update_cmake_lock() {
  local name=$1 pins=$2 lockfile=$3 src line entries entry var ref old hash
  local re='^set\(([A-Za-z0-9_]+) ([^) ]+)\)'
  local -A locked=()
  src=$(nix build --no-link --print-out-paths ".#$name.src")
  while IFS= read -r line; do
    if [[ $line =~ $re ]]; then
      locked[${BASH_REMATCH[1]}]=${BASH_REMATCH[2]}
    fi
  done <"$src/$lockfile"

  entries=$(jq -r 'keys[]' "$pins")
  for entry in $entries; do
    var=$(jq -r --arg e "$entry" '.[$e].lock' "$pins")
    ref=${locked[$var]:-}
    if [ -z "$ref" ]; then
      echo "$name: $lockfile sets no $var" >&2
      return 1
    fi
    old=$(jq -r --arg e "$entry" '.[$e].ref' "$pins")
    [ "$old" != "$ref" ] || continue
    json_edit "$pins" --arg e "$entry" --arg r "$ref" '.[$e].ref = $r | .[$e].hash = ""'
    hash=$(fod_hash "$name.pins.$entry")
    json_edit "$pins" --arg e "$entry" --arg h "$hash" '.[$e].hash = $h'
    echo "$name $entry: $old -> $ref"
  done
}

# gha-artifact ATTR WORKFLOW: ATTR's src is a nightly.link URL for one run's artifact
# (https://nightly.link/OWNER/REPO/actions/runs/RUN/ARTIFACT.zip), with RUN written out
# in the package file. Moves it to the newest successful run of WORKFLOW on the default
# branch and sets the version to unstable-<run date>.
update_gha_artifact() {
  local name=$1 workflow=$2 file url old_hash old_version owner repo run branch runs latest date hash
  file=$(pkg_file "$name")
  url=$(attr "$name.src.url")
  old_hash=$(attr "$name.src.outputHash")
  old_version=$(attr "$name.version")
  IFS=/ read -r _ _ _ owner repo _ _ run _ <<<"$url"

  branch=$(github "repos/$owner/$repo" | jq -er .default_branch)
  runs=$(github "repos/$owner/$repo/actions/workflows/$workflow/runs?branch=$branch&status=success&per_page=1")
  read -r latest date <<<"$(jq -er '.workflow_runs[0] | "\(.id) \(.created_at[0:10])"' <<<"$runs")"
  [ "$run" != "$latest" ] || return 0

  hash=$(prefetch "${url/"$run"/"$latest"}")
  replace "$file" "\"$run\"" "\"$latest\""
  replace "$file" "$old_hash" "$hash"
  replace "$file" "\"$old_version\"" "\"unstable-$date\""
  echo "$name: $old_version -> unstable-$date (run $latest)"
}

# flake-tag INPUT: INPUT's url in flake.nix pins a GitHub release tag
# (github:OWNER/REPO/TAG). Moves it to the newest stable release and relocks INPUT.
update_flake_tag() {
  local input=$1 owner repo ref latest
  read -r owner repo ref <<<"$(jq -er --arg i "$input" \
    '.nodes[.nodes.root.inputs[$i]].original | "\(.owner) \(.repo) \(.ref)"' flake.lock)"
  latest=$(github "repos/$owner/$repo/releases/latest" | jq -er .tag_name)
  [ "$ref" != "$latest" ] || return 0

  replace flake.nix "\"github:$owner/$repo/$ref\"" "\"github:$owner/$repo/$latest\""
  quiet nix flake update "$input"
  echo "$input: $ref -> $latest"
}

# beamng FILE: moves every beamng.com resource download in FILE
# (https://www.beamng.com/resources/SLUG.ID/download?version=N) to the newest version its
# resource page offers. The URL's hash must be the first `hash = "..."` after it.
update_beamng() {
  local file=$1 urls url current latest new_url rest old_hash hash slug
  urls=$(grep -o 'https://www\.beamng\.com/resources/[^/"]*/download?version=[0-9]*' "$file")
  for url in $urls; do
    current=${url##*=}
    latest=$(curl -fsSL "${url%/download*}/" | grep -o 'download?version=[0-9]*' |
      cut -d= -f2 | sort -n | tail -n 1)
    [ "$current" != "$latest" ] || continue

    new_url=${url%=*}=$latest
    rest=$(<"$file")
    rest=${rest#*"$url"}
    old_hash=$(grep -o -m 1 'hash = "[^"]*"' <<<"$rest")
    hash=$(prefetch "$new_url")
    replace "$file" "$url" "$new_url"
    replace "$file" "$old_hash" "hash = \"$hash\""
    slug=${url#*/resources/}
    echo "${slug%%.*}: version $current -> $latest"
  done
}

# Everything to update, one per line: "<kind> <arguments>", run in order. A failed line
# has its changes undone; the others still run.
updates=(
  "package omp-bin"
  "package moonfin"
  "package beammp-server"
  "package sunshine --version=unstable"
  "cmake-lock sunshine pkgs/sunshine/pins.json package-lock.cmake"
  "gha-artifact jellyfin-desktop build-linux-appimage.yml"
  "flake-tag vicinae"
  "beamng hosts/odin/beammp.nix"
)

nix_update=$(nix build --no-link --print-out-paths --inputs-from . nixpkgs#nix-update)/bin/nix-update

status=0
for entry in "${updates[@]}"; do
  read -ra args <<<"$entry"
  # A snapshot of the worktree (empty when it is clean), to undo just this line on failure.
  before=$(git stash create)
  # The subshell keeps `set -e` in force inside the updater, which it would not be
  # if the call sat in an `if` or `||`.
  set +e
  (
    set -e
    "update_${args[0]//-/_}" "${args[@]:1}"
  )
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    echo "$entry: failed, its changes are undone" >&2
    git restore --source="${before:-HEAD}" --worktree -- .
    status=1
  fi
done
exit "$status"
