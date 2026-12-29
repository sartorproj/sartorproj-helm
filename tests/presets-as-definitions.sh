#!/usr/bin/env bash
# The presets in files/target-kinds and targetKinds.definitions have the same
# format, so each preset must work as a definition. Fails when values.schema.json
# lacks a field that a preset uses, or when the permissions differ.
#
#   tests/presets-as-definitions.sh
set -euo pipefail

chart=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

{
  printf 'targetKinds:\n  definitions:\n'
  for file in "$chart"/files/target-kinds/*.yaml; do
    printf '  -\n'
    sed 's/^/    /' "$file"
  done
} >"$tmp/values.yaml"

roles() {
  helm template sartor "$chart" -s templates/controller/rbac.yaml -s templates/server/rbac.yaml \
    --set controller.image.tag=main --set server.image.tag=main --set server.enabled=true --set server.autoDiscover.enabled=true "$@"
}
roles >"$tmp/presets"
roles -f "$tmp/values.yaml" >"$tmp/definitions"
diff "$tmp/presets" "$tmp/definitions"
echo "ok   every preset works as a definition"
