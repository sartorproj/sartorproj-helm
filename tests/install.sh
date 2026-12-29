#!/usr/bin/env bash
# Install and upgrade the chart on the cluster of the current kubeconfig. It
# deletes the Sartor CRDs and everything of kind Atelier, so only use a
# throwaway cluster. It must run pods, for example a kind cluster.
#
#   tests/install.sh
#
# CHART is the chart to test. PREVIOUS and LAST are the released versions to
# upgrade from: the last one with the old CRDs, and the last one. RELEASED is
# the chart they are pulled from.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
CHART=${CHART:-$here/..}
PREVIOUS=${PREVIOUS:-0.2.1}
LAST=${LAST:-0.4.0}
RELEASED=${RELEASED:-oci://ghcr.io/sartorproj/charts/sartor}
# The new settings need images newer than the last release: those of the commit the CRDs come from.
image=$(cut -c1-7 "$here/../files/crds/SARTOR_COMMIT")
new_images=(--set-string "controller.image.tag=$image" --set-string "server.image.tag=$image")
ns=sartor-system
group=autoscaling.sartorproj.io
crds=(ateliers fitprofiles tailorings)

step() { printf '\n== %s\n' "$*"; }
expect() { # <what> <actual> <expected>
  if [ "$2" != "$3" ]; then
    printf 'FAIL %s\n  got:  %s\n  want: %s\n' "$1" "$2" "$3" >&2
    exit 1
  fi
  echo "ok   $1"
}
atelier() { kubectl get atelier default -o "jsonpath=$1"; }
# Without the image tags, which follow the version of the chart.
deployments() {
  kubectl get deploy -n "$ns" -o json |
    jq -cS '[.items[] | {(.metadata.name): .spec}] | walk(if type == "object" and has("image") then .image |= sub(":[^:]+$"; "") else . end)'
}
quiet() { "$@" >/dev/null; }
# Waits, because the API server needs a moment to serve new CRDs.
install_released() { quiet helm install sartor "$RELEASED" --version "$1" -n "$ns" --wait "${@:2}"; }
reset() {
  helm uninstall sartor -n "$ns" --ignore-not-found >/dev/null 2>&1 || true
  # The API server starts to serve a CRD with its first request, and can't delete it cleanly before that.
  kubectl get ateliers,fitprofiles,tailorings -A >/dev/null 2>&1 || true
  sleep 2
  kubectl delete crd "${crds[@]/%/.$group}" --ignore-not-found --timeout=120s >/dev/null
}

kubectl create namespace apps --dry-run=client -o yaml | quiet kubectl apply -f -
reset

step "first install with an Atelier"
quiet helm install sartor "$CHART" -n "$ns" --create-namespace -f "$here/values/clickhouse.yaml" "${new_images[@]}" --wait
expect "metrics source" "$(atelier '{.spec.metricsSource.type}/{.spec.metricsSource.clickhouse.preset}')" clickhouse/otel
expect "secretRef namespace" "$(atelier '{.spec.metricsSource.clickhouse.secretRef.namespace}')" "$ns"
expect "pricing" "$(atelier '{.spec.pricing.provider}/{.spec.pricing.region}')" aws/eu-west-1

step "the first upgrade makes the Atelier part of the release, later ones keep its status"
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set atelier.spec.pricing.region=us-east-1
expect "changed value" "$(atelier '{.spec.pricing.region}')" us-east-1
expect "Atelier is part of the release" "$(helm get manifest sartor -n "$ns" | grep -c '^kind: Atelier')" 1

uid=$(atelier '{.metadata.uid}')
quiet kubectl wait atelier default --for=condition=SecretRefsValid --timeout=60s
since='{.status.conditions[?(@.type=="SecretRefsValid")].lastTransitionTime}'
status=$(atelier "$since")
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set atelier.spec.pricing.region=us-east-2
expect "changed value" "$(atelier '{.spec.pricing.region}')" us-east-2
expect "uid" "$(atelier '{.metadata.uid}')" "$uid"
expect "status of the controller" "$(atelier "$since")" "$status"

step "rollback to the first revision, and an upgrade after it"
quiet helm rollback sartor 1 -n "$ns"
expect "value of the first revision" "$(atelier '{.spec.pricing.region}')" eu-west-1
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set atelier.spec.pricing.region=us-east-2
expect "changed value" "$(atelier '{.spec.pricing.region}')" us-east-2

step "uninstall keeps the CRDs, and a new install adopts them"
quiet helm uninstall sartor -n "$ns"
expect "CRDs" "$(kubectl get crd "${crds[@]/%/.$group}" -o name | wc -l | tr -d ' ')" 3
expect "Atelier" "$(kubectl get atelier -o name)" ""
quiet helm install sartor "$CHART" -n "$ns" -f "$here/values/prometheus.yaml" "${new_images[@]}"
expect "metrics source" "$(atelier '{.spec.prometheus.url}')" http://prometheus.monitoring:9090
reset

step "upgrade from $PREVIOUS without changing values"
install_released "$PREVIOUS" \
  --set server.enabled=true --set ui.enabled=true --set controller.gitWriteback.enabled=true
quiet kubectl apply -f "$here/existing-resources.yaml"
before=$(deployments)
own_uid=$(atelier '{.metadata.uid}')
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values
expect "Deployments with --reuse-values" "$(deployments)" "$before"
quiet helm upgrade sartor "$CHART" -n "$ns" --reset-values \
  --set server.enabled=true --set ui.enabled=true --set controller.gitWriteback.enabled=true --wait
expect "Deployments with the same values" "$(deployments)" "$before"
echo "ok   the default images start"
expect "own Atelier" "$(atelier '{.metadata.uid}')" "$own_uid"
expect "Tailoring" "$(kubectl get tailoring example-api -n apps -o jsonpath='{.spec.analysisWindow}')" 168h

step "the new CRDs keep the new status fields and reject 7d"
# A dry run returns what the API server would store, without a race against the running controller.
status_field() {
  kubectl patch tailoring example-api -n apps --subresource=status --type=merge --dry-run=server \
    -p "$(cat "$here/status.json")" -o "jsonpath={.status.$1}"
}
expect "status.changes" "$(status_field 'changes[0].prNumber')" 12
expect "status.changes[].target" "$(status_field 'changes[0].target.name')" example-old
expect "status.recommendationHistory" "$(status_field 'recommendationHistory[0].time')" 2026-12-01T00:00:00Z
expect "status.observedTarget" "$(status_field 'observedTarget.name')" example-api
if error=$(kubectl patch tailoring example-api -n apps --type=merge -p '{"spec":{"analysisWindow":"7d"}}' 2>&1); then
  expect "analysisWindow: 7d" accepted rejected
fi
grep -q 'must be a duration' <<<"$error"
echo "ok   analysisWindow: 7d is rejected"

step "an Atelier the release doesn't own is never taken over"
if error=$(helm upgrade sartor "$CHART" -n "$ns" -f "$here/values/clickhouse.yaml" "${new_images[@]}" 2>&1); then
  expect "foreign Atelier" "taken over" refused
fi
grep -q 'invalid ownership metadata' <<<"$error"
expect "own Atelier" "$(atelier '{.metadata.uid}/{.spec.prometheus.url}')" "$own_uid/http://prometheus.monitoring:9090"
quiet kubectl delete atelier default

step "a new install updates CRDs that $PREVIOUS left behind"
reset
install_released "$PREVIOUS"
quiet helm uninstall sartor -n "$ns"
quiet helm install sartor "$CHART" -n "$ns" -f "$here/values/clickhouse.yaml" "${new_images[@]}"
expect "metrics source" "$(atelier '{.spec.metricsSource.type}')" clickhouse

step "upgrade from $PREVIOUS straight to a ClickHouse Atelier"
reset
install_released "$PREVIOUS"
quiet helm upgrade sartor "$CHART" -n "$ns" -f "$here/values/clickhouse.yaml" "${new_images[@]}"
expect "metrics source" "$(atelier '{.spec.metricsSource.type}')" clickhouse

step "upgrade from $LAST to new images with an existing Tailoring, and back"
reset
# With the default interval, the first analysis can take 10 minutes to start.
install_released "$LAST" --set controller.analysisInterval=20s
quiet kubectl apply -f "$here/existing-resources.yaml"
tailoring() { kubectl get tailoring example-api -n apps -o "jsonpath=$1"; }
tailoring_uid=$(tailoring '{.metadata.uid}')
upgrade_from_last() {
  quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values "${new_images[@]}" --wait
  quiet kubectl wait tailoring example-api -n apps --for=jsonpath='{.status.observedTarget.name}'=example-api --timeout=90s
  echo "ok   the controller stores status.observedTarget"
}
upgrade_from_last
quiet helm rollback sartor 1 -n "$ns" --wait
expect "Tailoring after the rollback" "$(tailoring '{.metadata.uid}/{.spec.target.name}')" "$tailoring_uid/example-api"
upgrade_from_last
expect "Tailoring after the second upgrade" "$(tailoring '{.metadata.uid}/{.spec.target.name}')" "$tailoring_uid/example-api"
quiet kubectl delete atelier default

step "discovery only in some namespaces"
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values \
  --set server.enabled=true --set server.autoDiscover.enabled=true --set 'server.autoDiscover.namespaces={apps}' \
  --set controller.gitWriteback.trackPullRequests=true --set controller.gitWriteback.prCheckInterval=10m --wait
echo "ok   controller and server start with the new flags"
can() { kubectl auth can-i list deployments --as="system:serviceaccount:$ns:sartor-server" "$@" 2>/dev/null || true; }
expect "list in apps" "$(can -n apps)" yes
expect "list in default" "$(can -n default)" no
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set-json 'server.autoDiscover.namespaces=[]'
expect "list everywhere without namespaces" "$(can -A)" yes

reset
echo
echo "All checks passed."
