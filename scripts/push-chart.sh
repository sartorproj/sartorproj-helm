#!/usr/bin/env bash
# Push a packaged chart, unless the registry already has this version: that
# would replace the published chart. To publish, raise "version" in Chart.yaml.
#
#   scripts/push-chart.sh sartor-1.2.3.tgz oci://ghcr.io/<owner>/charts
#
# HELM_ARGS are passed on to helm, for example --plain-http.
set -euo pipefail

[ $# -eq 2 ] || { sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//p;}' "$0" >&2; exit 2; }
metadata=$(helm show chart "$1")
name=$(sed -n 's/^name: *//p' <<<"$metadata")
version=$(sed -n 's/^version: *//p' <<<"$metadata")
read -ra args <<<"${HELM_ARGS:-}"

if error=$(helm show chart "$2/$name" --version "$version" ${args[@]+"${args[@]}"} 2>&1 >/dev/null); then
  echo "$2/$name already has $version, so nothing is pushed."
  exit 0
fi
# Any other error leaves open whether the version exists.
if ! grep -q "$name:$version: not found" <<<"$error"; then
  echo "$error" >&2
  exit 1
fi
helm push "$1" "$2" ${args[@]+"${args[@]}"}
