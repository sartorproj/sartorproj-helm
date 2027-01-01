#!/usr/bin/env bash
# Keep files/crds, files/target-kinds and files/agent identical to the CRDs, the
# target kind presets and the admission policy of the agent in sartorproj/sartor.
# All come from the same commit, whose images are the default: appVersion in Chart.yaml.
#
#   scripts/sync-crds.sh <ref>     copy those of a branch, tag or commit and record its commit
#   scripts/sync-crds.sh --check   fail unless they match the recorded commit, and values.yaml lists every preset
#
# The check compares with the recorded commit, not with the newest one, so a
# merge in sartor never breaks this repository's CI. That commit must be on
# sartor's main branch. SARTOR_REPO overrides the repository, for example with
# the path of a local clone.
set -euo pipefail

usage() { sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//p;}' "$0" >&2; exit 2; }
[ $# -eq 1 ] || usage

repo=${SARTOR_REPO:-https://github.com/sartorproj/sartor}
chart=$(cd "$(dirname "$0")/.." && pwd)
recorded=$chart/files/crds/SARTOR_COMMIT
# Directories in sartor, and where the chart has them.
copies=(config/crd/bases=files/crds internal/targetkind/presets=files/target-kinds)
policy=config/agent/apply_policy.yaml
chart_policy=files/agent/apply_policy.yaml

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

git clone -q --no-checkout --filter=blob:none "$repo" "$tmp/sartor"
sartor() { git -C "$tmp/sartor" "$@"; }

checkout() {
  local source
  for source in "${copies[@]%%=*}"; do
    sartor checkout -q "$1" -- "$source"
    compgen -G "$tmp/sartor/$source/*.yaml" >/dev/null || { echo "no YAML files in $source at $1" >&2; exit 1; }
  done
  sartor checkout -q "$1" -- "$policy"
}

# Every preset needs its switch in values.yaml, and every switch a preset.
check_values() {
  if ! diff <(sed -n 's/^name: //p' "$chart"/files/target-kinds/*.yaml | sort) \
    <(sed -n '/^targetKinds:/,/^[a-z]/s/^    \([a-z0-9-]*\): {enabled: true}$/\1/p' "$chart/values.yaml" | sort); then
    echo "targetKinds.presets in values.yaml (right) doesn't list the presets in files/target-kinds (left)." >&2
    exit 1
  fi
}

case $1 in
  --check)
    commit=$(<"$recorded")
    if ! sartor merge-base --is-ancestor "$commit" origin/main; then
      echo "The files come from sartor $commit, which is not on main. Run: scripts/sync-crds.sh main" >&2
      exit 1
    fi
    checkout "$commit"
    for copy in "${copies[@]}"; do
      target=${copy#*=}
      if ! diff -r --exclude="$(basename "$recorded")" "$tmp/sartor/${copy%%=*}" "$chart/$target"; then
        echo "$target differs from sartor $commit. Don't edit it by hand; run: scripts/sync-crds.sh $commit" >&2
        exit 1
      fi
    done
    if ! diff "$tmp/sartor/$policy" "$chart/$chart_policy"; then
      echo "$chart_policy differs from sartor $commit. Don't edit it by hand; run: scripts/sync-crds.sh $commit" >&2
      exit 1
    fi
    if ! grep -qx "appVersion: \"${commit:0:7}\"" "$chart/Chart.yaml"; then
      echo "appVersion in Chart.yaml isn't ${commit:0:7}, the commit of the CRDs. Run: scripts/sync-crds.sh $commit" >&2
      exit 1
    fi
    check_values
    echo "files/crds, files/target-kinds and $chart_policy match sartor $commit"
    ;;
  -*) usage ;;
  *)
    commit=$(sartor rev-parse -q --verify "refs/remotes/origin/$1^{commit}" ||
      sartor rev-parse -q --verify "$1^{commit}") || { echo "$repo has no branch, tag or commit $1" >&2; exit 1; }
    checkout "$commit"
    for copy in "${copies[@]}"; do
      target=$chart/${copy#*=}
      mkdir -p "$target"
      rm -f "$target"/*.yaml
      cp "$tmp/sartor/${copy%%=*}"/*.yaml "$target/"
    done
    mkdir -p "$chart/${chart_policy%/*}"
    cp "$tmp/sartor/$policy" "$chart/$chart_policy"
    echo "$commit" >"$recorded"
    sed "s/^appVersion:.*/appVersion: \"${commit:0:7}\"/" "$chart/Chart.yaml" >"$tmp/Chart.yaml"
    cat "$tmp/Chart.yaml" >"$chart/Chart.yaml"
    echo "files/crds, files/target-kinds and $chart_policy now match sartor $commit"
    sartor merge-base --is-ancestor "$commit" origin/main ||
      echo "This commit is not on sartor's main, so the check in CI fails until you sync from main." >&2
    check_values
    ;;
esac
