#!/usr/bin/env bash
# Keep files/crds identical to config/crd/bases of sartorproj/sartor.
#
#   scripts/sync-crds.sh <ref>     copy the CRDs of a branch, tag or commit and record its commit
#   scripts/sync-crds.sh --check   fail unless files/crds matches the recorded commit
#
# The check compares with the recorded commit, not with the newest one, so a
# merge in sartor never breaks this repository's CI. That commit must be on
# sartor's main branch. SARTOR_REPO overrides the repository, for example with
# the path of a local clone.
set -euo pipefail

usage() { sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//p;}' "$0" >&2; exit 2; }
[ $# -eq 1 ] || usage

repo=${SARTOR_REPO:-https://github.com/sartorproj/sartor}
source_dir=config/crd/bases
crds=$(cd "$(dirname "$0")/.." && pwd)/files/crds
recorded=$crds/SARTOR_COMMIT

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

git clone -q --no-checkout --filter=blob:none "$repo" "$tmp/sartor"
sartor() { git -C "$tmp/sartor" "$@"; }

checkout_crds() {
  sartor checkout -q "$1" -- "$source_dir"
  compgen -G "$tmp/sartor/$source_dir/*.yaml" >/dev/null || { echo "no CRDs in $source_dir at $1" >&2; exit 1; }
}

case $1 in
  --check)
    commit=$(<"$recorded")
    if ! sartor merge-base --is-ancestor "$commit" origin/main; then
      echo "files/crds comes from sartor $commit, which is not on main. Run: scripts/sync-crds.sh main" >&2
      exit 1
    fi
    checkout_crds "$commit"
    if ! diff -r --exclude="$(basename "$recorded")" "$tmp/sartor/$source_dir" "$crds"; then
      echo "files/crds differs from sartor $commit. Don't edit it by hand; run: scripts/sync-crds.sh $commit" >&2
      exit 1
    fi
    echo "files/crds matches sartor $commit"
    ;;
  -*) usage ;;
  *)
    commit=$(sartor rev-parse -q --verify "refs/remotes/origin/$1^{commit}" ||
      sartor rev-parse -q --verify "$1^{commit}") || { echo "$repo has no branch, tag or commit $1" >&2; exit 1; }
    checkout_crds "$commit"
    rm -f "$crds"/*.yaml
    cp "$tmp/sartor/$source_dir"/*.yaml "$crds/"
    echo "$commit" >"$recorded"
    echo "files/crds now matches sartor $commit"
    sartor merge-base --is-ancestor "$commit" origin/main ||
      echo "This commit is not on sartor's main, so the check in CI fails until you sync from main." >&2
    ;;
esac
