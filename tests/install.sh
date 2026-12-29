#!/usr/bin/env bash
# Install and upgrade the chart on the cluster of the current kubeconfig. It
# deletes the Sartor CRDs and everything of kind Atelier, so only use a
# throwaway cluster. The API server is enough: nothing waits for pods.
#
#   tests/install.sh
#
# CHART is the chart to test, PREVIOUS the released version to upgrade from.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
CHART=${CHART:-$here/..}
PREVIOUS=${PREVIOUS:-0.2.1}
released=oci://ghcr.io/sartorproj/charts/sartor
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
deployments() { kubectl get deploy -n "$ns" -o json | jq -cS '[.items[] | {(.metadata.name): .spec}]'; }
quiet() { "$@" >/dev/null; }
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
quiet helm install sartor "$CHART" -n "$ns" --create-namespace -f "$here/values/clickhouse.yaml"
expect "metrics source" "$(atelier '{.spec.metricsSource.type}/{.spec.metricsSource.clickhouse.preset}')" clickhouse/otel
expect "secretRef namespace" "$(atelier '{.spec.metricsSource.clickhouse.secretRef.namespace}')" "$ns"
expect "pricing" "$(atelier '{.spec.pricing.provider}/{.spec.pricing.region}')" aws/eu-west-1

step "the first upgrade makes the Atelier part of the release, later ones keep its status"
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set atelier.spec.pricing.region=us-east-1
expect "changed value" "$(atelier '{.spec.pricing.region}')" us-east-1
expect "Atelier is part of the release" "$(helm get manifest sartor -n "$ns" | grep -c '^kind: Atelier')" 1

uid=$(atelier '{.metadata.uid}')
quiet kubectl patch atelier default --subresource=status --type=merge -p '{"status":{"managedTailorings":3}}'
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set atelier.spec.pricing.region=us-east-2
expect "changed value" "$(atelier '{.spec.pricing.region}')" us-east-2
expect "uid" "$(atelier '{.metadata.uid}')" "$uid"
expect "status" "$(atelier '{.status.managedTailorings}')" 3

step "rollback to the first revision, and an upgrade after it"
quiet helm rollback sartor 1 -n "$ns"
expect "value of the first revision" "$(atelier '{.spec.pricing.region}')" eu-west-1
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set atelier.spec.pricing.region=us-east-2
expect "changed value" "$(atelier '{.spec.pricing.region}')" us-east-2

step "uninstall keeps the CRDs, and a new install adopts them"
quiet helm uninstall sartor -n "$ns"
expect "CRDs" "$(kubectl get crd "${crds[@]/%/.$group}" -o name | wc -l | tr -d ' ')" 3
expect "Atelier" "$(kubectl get atelier -o name)" ""
quiet helm install sartor "$CHART" -n "$ns" -f "$here/values/prometheus.yaml"
expect "metrics source" "$(atelier '{.spec.prometheus.url}')" http://prometheus.monitoring:9090
reset

step "upgrade from $PREVIOUS without changing values"
quiet helm install sartor "$released" --version "$PREVIOUS" -n "$ns" \
  --set server.enabled=true --set ui.enabled=true --set controller.gitWriteback.enabled=true
quiet kubectl apply -f "$here/existing-resources.yaml"
before=$(deployments)
own_uid=$(atelier '{.metadata.uid}')
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values
expect "Deployments with --reuse-values" "$(deployments)" "$before"
quiet helm upgrade sartor "$CHART" -n "$ns" --reset-values \
  --set server.enabled=true --set ui.enabled=true --set controller.gitWriteback.enabled=true
expect "Deployments with the same values" "$(deployments)" "$before"
expect "own Atelier" "$(atelier '{.metadata.uid}')" "$own_uid"
expect "Tailoring" "$(kubectl get tailoring example-api -n apps -o jsonpath='{.spec.analysisWindow}')" 168h

step "the new CRDs keep the new status fields and reject 7d"
quiet kubectl patch tailoring example-api -n apps --subresource=status --type=merge -p "$(cat "$here/status.json")"
expect "status.changes" "$(kubectl get tailoring example-api -n apps -o jsonpath='{.status.changes[0].prNumber}')" 12
expect "status.recommendationHistory" "$(kubectl get tailoring example-api -n apps -o jsonpath='{.status.recommendationHistory[0].time}')" 2026-12-01T00:00:00Z
if error=$(kubectl patch tailoring example-api -n apps --type=merge -p '{"spec":{"analysisWindow":"7d"}}' 2>&1); then
  expect "analysisWindow: 7d" accepted rejected
fi
grep -q 'must be a duration' <<<"$error"
echo "ok   analysisWindow: 7d is rejected"

step "an Atelier the release doesn't own is never taken over"
if error=$(helm upgrade sartor "$CHART" -n "$ns" -f "$here/values/clickhouse.yaml" 2>&1); then
  expect "foreign Atelier" "taken over" refused
fi
grep -q 'invalid ownership metadata' <<<"$error"
expect "own Atelier" "$(atelier '{.metadata.uid}/{.spec.prometheus.url}')" "$own_uid/http://prometheus.monitoring:9090"
quiet kubectl delete atelier default

step "a new install updates CRDs that $PREVIOUS left behind"
reset
quiet helm install sartor "$released" --version "$PREVIOUS" -n "$ns"
quiet helm uninstall sartor -n "$ns"
quiet helm install sartor "$CHART" -n "$ns" -f "$here/values/clickhouse.yaml"
expect "metrics source" "$(atelier '{.spec.metricsSource.type}')" clickhouse

step "upgrade from $PREVIOUS straight to a ClickHouse Atelier"
reset
quiet helm install sartor "$released" --version "$PREVIOUS" -n "$ns"
quiet helm upgrade sartor "$CHART" -n "$ns" -f "$here/values/clickhouse.yaml"
expect "metrics source" "$(atelier '{.spec.metricsSource.type}')" clickhouse

step "discovery only in some namespaces"
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values \
  --set server.enabled=true --set server.autoDiscover.enabled=true --set 'server.autoDiscover.namespaces={apps}'
can() { kubectl auth can-i list deployments --as="system:serviceaccount:$ns:sartor-server" "$@" 2>/dev/null || true; }
expect "list in apps" "$(can -n apps)" yes
expect "list in default" "$(can -n default)" no
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set-json 'server.autoDiscover.namespaces=[]'
expect "list everywhere without namespaces" "$(can -A)" yes

reset
echo
echo "All checks passed."
