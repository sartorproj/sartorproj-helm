#!/usr/bin/env bash
# Install and upgrade the chart on the cluster of the current kubeconfig. It
# deletes the Sartor CRDs and everything of kind Atelier, so only use a
# throwaway cluster. It must run pods, for example a kind cluster.
#
#   tests/install.sh
#
# CHART is the chart to test. PREVIOUS and LAST are the released versions to
# upgrade from: the last one with the old CRDs, and the last one. WITHOUT_MODES
# is the last one that has only the controller. RELEASED is
# the chart they are pulled from. NETWORK_POLICIES=false skips the check that needs
# a network plugin with network policies. AGENT_IMAGE is the tag of server and agent
# images that support mode=all-in-one, server and agent (defaults to SARTOR_COMMIT).
# UI_IMAGE is the tag of the UI image for them, with the same default. CHECK_IMAGES=false
# skips the check that the registry has these images, for images that you loaded into the cluster.
#
# PARTS are the parts to run, all by default: smoke is the short check of every pull request, and the
# others run every night. Needs jq and GNU timeout, and docker for the check of the images.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
CHART=${CHART:-$here/..}
PREVIOUS=${PREVIOUS:-0.2.1}
LAST=${LAST:-0.3.9}
WITHOUT_MODES=${WITHOUT_MODES:-0.3.6}
RELEASED=${RELEASED:-oci://ghcr.io/sartorproj/charts/sartor}
# The new settings need images newer than the last release: those of the commit the CRDs come from, which are the default.
image=$(cut -c1-7 "$here/../files/crds/SARTOR_COMMIT")
new_images=(--set-string "controller.image.tag=$image" --set-string "server.image.tag=$image")
NETWORK_POLICIES=${NETWORK_POLICIES:-true}
AGENT_IMAGE=${AGENT_IMAGE:-$image}
UI_IMAGE=${UI_IMAGE:-$image}
PARTS=${PARTS:-smoke controller all-in-one ui sign-in sign-in-failures}
CHECK_IMAGES=${CHECK_IMAGES:-true}
ns=sartor-system
group=autoscaling.sartorproj.io
crds=(ateliers fitprofiles tailorings appliedresources)

# Commands that never end would hide which check hangs, so each gets a limit that it doesn't reach
# otherwise. Reaching it ends the test, also where a failure of the command is fine.
limited() { # <seconds> <command>
  local code=0
  timeout --foreground "$@" || code=$?
  [ "$code" != 124 ] || { echo "FAIL no end after $1 s: ${*:2}" | cut -c1-300 >&9; kill -TERM $$; exit 124; }
  return "$code"
}
kubectl() {
  case $1 in
    delete | rollout | run | wait) limited 300 kubectl "$@" ;;
    *) limited 60 kubectl "$@" ;;
  esac
}
helm() { limited 900 helm "$@"; } # more than one --timeout: each hook has its own
curl() { command curl --max-time 10 --retry-max-time 60 "$@"; }
port_forward() { exec timeout --foreground 300 kubectl port-forward -n "$ns" "$@" >/dev/null 2>&1; } # for the background
exec 9>&2

section=
step() {
  [ -z "$section" ] || echo "     took $((SECONDS - section)) s"
  section=$SECONDS
  printf '\n== %s %s\n' "$(date -u +%T)" "$*"
}
expect() { # <what> <actual> <expected>
  if [ "$2" != "$3" ]; then
    printf 'FAIL %s\n  got:  %s\n  want: %s\n' "$1" "$2" "$3" >&2
    exit 1
  fi
  echo "ok   $1"
}
atelier() { kubectl get atelier default -o "jsonpath=$1"; }
deployments() { kubectl get deploy -n "$ns" -o json | jq -cS '[.items[] | {(.metadata.name): .spec}]'; }
with_new_images() { jq -cS --arg tag "$image" '.[][].template.spec.containers[].image |= sub(":[^:]*$"; ":" + $tag)' <<<"$1"; } # <Deployments>
quiet() { "$@" >/dev/null; }
# Whether a component may do something, by group. Also answers for kinds that aren't installed, unlike kubectl auth can-i.
allowed() { # <component> <verb> <resource.group> [namespace]
  jq -n --arg user "system:serviceaccount:$ns:sartor-$1" --arg verb "$2" --arg resource "${3%%.*}" --arg group "${3#*.}" --arg ns "${4:-}" \
    '{apiVersion: "authorization.k8s.io/v1", kind: "SubjectAccessReview",
      spec: {user: $user, resourceAttributes: ({verb: $verb, group: $group, namespace: $ns} +
        ($resource | split("/") | {resource: .[0], subresource: (.[1] // "")}))}}' |
    kubectl create -f - -o 'jsonpath={.status.allowed}'
}
# Waits, because the API server needs a moment to serve new CRDs.
install_released() { quiet helm install sartor "$RELEASED" --version "$1" -n "$ns" --wait "${@:2}"; }
reset() {
  helm uninstall sartor -n "$ns" --ignore-not-found >/dev/null 2>&1 || true
  # The API server starts to serve a CRD with its first request, and can't delete it cleanly before that.
  kubectl get ateliers,fitprofiles,tailorings -A >/dev/null 2>&1 || true
  kubectl get appliedresources -A >/dev/null 2>&1 || true
  sleep 2
  kubectl delete crd "${crds[@]/%/.$group}" --ignore-not-found --timeout=120s >/dev/null
}
# Everything the release may do, and who.
permissions() {
  kubectl get clusterroles,clusterrolebindings,roles,rolebindings -A -l app.kubernetes.io/part-of=sartor -o json |
    jq -cS '[.items[] | {kind, name: .metadata.name, rules, roleRef, subjects}]'
}

# What the cluster looks like when a check fails.
state() {
  local look=(timeout --foreground 20 kubectl) namespace pod
  set +e
  for namespace in "$ns" sartor-other apps; do
    "${look[@]}" get namespace "$namespace" >/dev/null 2>&1 || continue
    printf '\n-- %s: pods and Jobs\n' "$namespace"
    "${look[@]}" get pods,jobs -n "$namespace" -o wide
    printf '\n-- %s: last events\n' "$namespace"
    "${look[@]}" get events -n "$namespace" --sort-by=.lastTimestamp | tail -n 25
    for pod in $("${look[@]}" get pods -n "$namespace" -o name); do
      printf '\n-- %s: log of %s\n' "$namespace" "$pod"
      "${look[@]}" logs -n "$namespace" "$pod" --all-containers --prefix --tail=15
    done
  done
  printf '\n-- releases\n'
  timeout --foreground 20 helm list -a -A
}
failed() {
  local line=${BASH_LINENO[-2]} # where the script called the function that failed
  [ "$BASH_SUBSHELL" != 0 ] || echo "FAIL line $line: $(sed -n "${line}p" "$0" | cut -c1-300)" >&9
}
finish() {
  local code=$?
  trap - EXIT ERR
  trap '' TERM
  [ -z "${forward:-}" ] || kill "$forward" 2>/dev/null || true
  rm -rf "$tmp"
  [ "$code" = 0 ] || { printf '\nFAIL after %s s, at %s\n' "$((SECONDS - ${section:-0}))" "$(date -u +%T)"; state; } >&9 2>&1
  exit "$code"
}
tmp=$(mktemp -d)
trap finish EXIT
trap 'exit 143' TERM
set -E
trap failed ERR

if [ "$CHECK_IMAGES" = true ]; then
  # Without it, Helm waits for pods that can't start, and then doesn't say why.
  step "the registry has the images"
  has_image() {
    for _ in 1 2 3; do
      if error=$(limited 60 docker manifest inspect "$1" 2>&1); then return; fi
      sleep 2
    done
    return 1
  }
  for name in $(printf '%s\n' "sartor:$image" "sartor-server:$image" "sartor-server:$AGENT_IMAGE" "sartor-agent:$AGENT_IMAGE" "sartor-ui:$UI_IMAGE" | sort -u); do
    has_image "ghcr.io/sartorproj/$name" || expect "ghcr.io/sartorproj/$name" "$error" "an image"
    echo "ok   ghcr.io/sartorproj/$name"
  done
fi
kubectl create namespace apps --dry-run=client -o yaml | quiet kubectl apply -f -

revision() { helm list -n "$ns" -o json | jq -r '.[0].revision'; }
invalid() { # <what> <message> <helm arguments>
  if error=$(helm upgrade sartor "$CHART" -n "$ns" --reuse-values "${@:3}" 2>&1); then expect "$1" accepted refused; fi
  grep -qF "$2" <<<"$error" || expect "$1" "$error" "$2"
  echo "ok   $1 is refused"
}
fluxes=(helmreleases.helm.toolkit.fluxcd.io kustomizations.kustomize.toolkit.fluxcd.io)
agent_images=(--set-string "server.image.tag=$AGENT_IMAGE" --set-string "agent.image.tag=$AGENT_IMAGE")
secret() { kubectl get secret "$1" -n "$ns" -o "jsonpath={.data.$2}"; }
sql() { kubectl exec -n "$ns" sartor-postgresql-0 -- psql -U sartor -d sartor -Atc "$1"; }
server() { kubectl exec -n "$ns" deploy/sartor-server -- /server "$@"; }
cluster_is() { # <state> [cluster]
  for _ in $(seq 120); do
    clusters=$(server clusters list 2>&1 || true)
    if awk -v name="${2:-local}" -v state="$1" '$1 == name && $2 == state {found = 1} END {exit !found}' <<<"$clusters"; then
      echo "ok   the cluster ${2:-local} is $1"
      return
    fi
    sleep 2
  done
  kubectl logs -n "$ns" -l app.kubernetes.io/name=sartor-agent --tail=5 >&2 || true
  expect "state of the cluster ${2:-local}" "$clusters" "$1"
}
running() { kubectl get pods -n "$ns" -l app.kubernetes.io/part-of=sartor -o name; kubectl get deploy -n "$ns" -o json | jq -r '.items[].spec.template.spec.containers[0].image'; }
start=(--set mode=all-in-one --set metrics.url=http://metrics.apps.svc:9090 --set integrations.existingSecret=integrations "${agent_images[@]}")
ui=(--set ui.enabled=true --set-string "ui.image.tag=$UI_IMAGE")
usable() { sql "SELECT count(*) FROM api_keys WHERE name = 'ui' AND revoked_at IS NULL AND expires_at > now()"; }
ui_answers() {
  quiet kubectl rollout status deploy/sartor-ui -n "$ns" --timeout=60s
  kubectl exec -n "$ns" deploy/sartor-ui -c ui -- wget -q -O- http://127.0.0.1:5173/api/v2/clusters | jq -r '[.. | .name? | strings] | index("local") != null'
}
cookie=$(openssl rand -hex 32)
recovery=$(openssl rand -hex 32)
# Nothing answers there, which doesn't stop an upgrade. The recovery key begins a session without a provider.
sign_in=("${ui[@]}" --set server.auth.enabled=true --set server.auth.publicURL=https://sartor.example.com --set server.auth.existingSecret=sign-in
  --set server.auth.adminGroup.provider=main --set server.auth.adminGroup.id=admins
  --set 'server.auth.providers[0].id=main' --set 'server.auth.providers[0].name=Example'
  --set 'server.auth.providers[0].issuer=https://idp.invalid' --set 'server.auth.providers[0].clientID=sartor')
sign_in_with() { quiet helm upgrade --install sartor "$CHART" -n "$ns" "${start[@]}" "$@" --wait --timeout 4m; }
browser() { # <path> [wget arguments], through the UI as a browser on its page does
  kubectl exec -n "$ns" deploy/sartor-ui -c ui -- wget -q -S -O- --header 'Sec-Fetch-Site: same-origin' --header 'Sec-Fetch-Mode: cors' \
    --header 'Origin: https://sartor.example.com' "${@:2}" "http://127.0.0.1:5173/api/v2$1" 2>&1 || true
}
signed_out() {
  quiet kubectl rollout status deploy/sartor-ui -n "$ns" --timeout=60s
  expect "$1: people can sign in" "$(browser /auth/session | grep -c '"enabled": *true')" 1
  expect "$1: nobody gets in without it" "$(browser /clusters | grep -c '^ .* 401 ')" 1
  expect "$1: usable keys of the UI" "$(usable)" 0
  expect "$1: rights of the CronJob" "$(kubectl get cronjob/sartor-ui-key -n "$ns" -o 'jsonpath={.spec.jobTemplate.spec.template.spec.serviceAccountName} {.spec.jobTemplate.spec.template.spec.automountServiceAccountToken}')" "default false"
}
no_rights_left() { expect "$1: rights for the key" "$(kubectl get role,rolebinding,serviceaccount -n "$ns" -o name | grep sartor-ui-key || true)" ""; }
# As a client without a session, a key, and the headers of a browser.
without_credentials() { kubectl exec -n "$ns" deploy/sartor-ui -c ui -- wget -q -S -O- http://127.0.0.1:5173/api/v2/clusters 2>&1 | grep -c '^ .* 401 ' || true; }
fails() { # <what> <helm arguments>: the new server doesn't start
  if helm upgrade sartor "$CHART" -n "$ns" "${start[@]}" "${@:2}" --set 'server.extraArgs={--no-such-flag}' --wait --timeout 60s >/dev/null 2>&1; then
    expect "$1" worked failed
  fi
  echo "ok   $1 fails"
}
# Without anything that another part left behind.
new_namespace() {
  reset
  quiet kubectl delete namespace "$ns" --ignore-not-found --timeout=180s
  quiet kubectl create namespace "$ns"
  # Any Service will do: this is about the values, not about metrics.
  kubectl create service clusterip metrics -n apps --tcp=9090:9090 --dry-run=client -o yaml | quiet kubectl apply -f -
  quiet kubectl create secret generic integrations -n "$ns" --from-literal=SARTOR_EXAMPLE_TOKEN=x
}

# The parts don't need each other. Within one, each section needs those before it.
part() { [[ " $PARTS " == *" $1 "* ]]; }

if part smoke; then
step "smoke: the controller with an Atelier"
new_namespace
quiet helm install sartor "$CHART" -n "$ns" -f "$here/values/clickhouse.yaml" "${new_images[@]}" --wait --timeout 3m
expect "metrics source" "$(atelier '{.spec.metricsSource.type}/{.spec.metricsSource.clickhouse.preset}')" clickhouse/otel
quiet kubectl wait atelier default --for=condition=SecretRefsValid --timeout=60s
echo "ok   the controller reads the Atelier"

step "smoke: the default images"
reset
quiet helm install sartor "$CHART" -n "$ns" --set server.enabled=true --set ui.enabled=true --wait --timeout 3m
echo "ok   controller, server and UI are ready"

step "smoke: all-in-one with the UI"
new_namespace
sign_in_with "${ui[@]}"
cluster_is connected
expect "the API answers the UI" "$(ui_answers)" true
expect "the UI has a key" "$(usable)" 1
fi

if part controller; then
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
expect "CRDs" "$(kubectl get crd "${crds[@]/%/.$group}" -o name | wc -l | tr -d ' ')" ${#crds[@]}
expect "Atelier" "$(kubectl get atelier -o name)" ""
quiet helm install sartor "$CHART" -n "$ns" -f "$here/values/prometheus.yaml" "${new_images[@]}"
expect "metrics source" "$(atelier '{.spec.prometheus.url}')" http://prometheus.monitoring:9090
reset

step "upgrade from $PREVIOUS without changing values"
# Without the UI: images of the UI from before it moved to the sartor repository may be gone.
install_released "$PREVIOUS" --set server.enabled=true --set controller.gitWriteback.enabled=true
quiet kubectl apply -f "$here/existing-resources.yaml"
# Only the images change, to the new default.
before=$(with_new_images "$(deployments)")
own_uid=$(atelier '{.metadata.uid}')
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values
expect "Deployments with --reuse-values" "$(deployments)" "$before"
quiet helm upgrade sartor "$CHART" -n "$ns" --reset-values \
  --set server.enabled=true --set ui.enabled=true --set controller.gitWriteback.enabled=true
expect "Deployments with the UI too" "$(deployments | jq -cS 'map(select(has("sartor-ui") | not))')" "$before"
expect "own Atelier" "$(atelier '{.metadata.uid}')" "$own_uid"
expect "Tailoring" "$(kubectl get tailoring example-api -n apps -o jsonpath='{.spec.analysisWindow}')" 168h

step "the default images start with the new chart, and the UI reaches the server"
for component in controller server ui; do quiet kubectl rollout status "deploy/sartor-$component" -n "$ns" --timeout=120s; done
expect "controller may list Rollouts" "$(allowed controller list rollouts.argoproj.io)" true
expect "the page of the UI" "$(kubectl exec -n "$ns" deploy/sartor-ui -c ui -- wget -q -O- http://127.0.0.1:5173/ | grep -c '<div id="root">')" 1
expect "the API v2 answers the UI" "$(kubectl exec -n "$ns" deploy/sartor-ui -c ui -- wget -q -O- http://127.0.0.1:5173/api/v2/clusters | jq -r type)" object
expect "ConfigMap for target kinds" "$(kubectl get configmap -n "$ns" -o name | grep -c target-kinds || true)" 0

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

step "install with the default values, and upgrade from $LAST with its image, then without changing values"
reset
quiet helm install sartor "$CHART" -n "$ns" --wait
expect "new install may list Rollouts" "$(allowed controller list rollouts.argoproj.io)" true
reset
install_released "$LAST"
quiet kubectl apply -f "$here/existing-resources.yaml"
before=$(deployments)
permissions_before=$(permissions)
pod() { kubectl get pods -n "$ns" -o 'jsonpath={.items[*].metadata.uid}/{.items[*].status.containerStatuses[0].restartCount}'; }
pod_before=$(pod)
quiet helm upgrade sartor "$CHART" -n "$ns" --set-string controller.image.tag=0.2.0 --wait
expect "Deployments with the image of $LAST" "$(deployments)" "$before"
expect "permissions with the image of $LAST" "$(permissions)" "$permissions_before"
expect "the pod keeps running" "$(pod)" "$pod_before"
quiet helm upgrade sartor "$CHART" -n "$ns" --reset-values --wait
expect "Deployments" "$(deployments)" "$(with_new_images "$before")"
quiet helm rollback sartor 1 -n "$ns" --wait
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --wait
expect "Deployments with --reuse-values" "$(deployments)" "$(with_new_images "$before")"
quiet kubectl delete atelier default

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

step "target kinds: access to the kinds of the presets, none of them installed"
expect "CRDs of the presets" "$(kubectl get crd -o name | grep -cvF "$group" || true)" 0
for verb in get list; do
  expect "controller may $verb Rollouts" "$(allowed controller "$verb" rollouts.argoproj.io)" true
  expect "controller may $verb StrimziPodSets" "$(allowed controller "$verb" strimzipodsets.core.strimzi.io)" true
done
for verb in watch update patch delete; do
  expect "controller may not $verb Rollouts" "$(allowed controller "$verb" rollouts.argoproj.io)" false
done
expect "server may list Rollouts" "$(allowed server list rollouts.argoproj.io)" true
expect "server may not get Rollouts" "$(allowed server get rollouts.argoproj.io)" false
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set 'server.autoDiscover.namespaces={apps}' --wait
expect "server may list Rollouts in apps" "$(allowed server list rollouts.argoproj.io apps)" true
expect "server may not list Rollouts in default" "$(allowed server list rollouts.argoproj.io default)" false

step "target kinds: the controller reports what it may read"
kind_is() { # <kind> <state>
  quiet kubectl wait atelier default --for=jsonpath="{.status.targetKinds[?(@.kind==\"$1\")].state}=$2" --timeout=120s
  echo "ok   $1 is $2"
}
forbidden() { kubectl get atelier default -o json | jq -r '[.status.targetKinds[] | select(.state == "Forbidden") | .kind] | join(" ")'; }
# The controller checks the metrics first. This address refuses at once, instead of after a timeout.
own_atelier() { sed 's#http://prometheus.monitoring:9090#http://127.0.0.1:9090#' "$here/existing-resources.yaml" | quiet kubectl apply -f -; }
own_atelier
kind_is CronJob Active
kind_is RabbitmqCluster NotInstalled
expect "kinds without permission" "$(forbidden)" ""

step "target kinds: a preset that is off, own definitions, and back"
defaults=$(deployments)
config() { kubectl get configmap sartor-target-kinds -n "$ns" -o json 2>/dev/null | jq -r '.data["config.yaml"]'; }
before=$(revision)
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values -f "$here/values/target-kinds.yaml" "${new_images[@]}" --wait
echo "ok   controller and server start with the file"
kind_is RabbitmqCluster Disabled
kind_is App NotInstalled
expect "kinds without permission" "$(forbidden)" ""
expect "RabbitmqClusters, off" "$(allowed controller list rabbitmqclusters.rabbitmq.com)" false
expect "Kafkas, own definition" "$(allowed controller list kafkas.kafka.strimzi.io)" true
expect "KafkaNodePools, still from the preset" "$(allowed controller list kafkanodepools.kafka.strimzi.io)" true
expect "own kind" "$(allowed controller get apps.example.com)" true
expect "own intermediate" "$(allowed controller get appsets.example.com)" true
expect "discovery, own kind in apps" "$(allowed server list apps.example.com apps)" true
expect "presets in the file" "$(config | grep -A9 '^presets:' | tr -d '\n')" "presets:  opstree-redis:    enabled: false  rabbitmq:    enabled: false"
expect "components with the file" \
  "$(deployments | grep -o '"--target-kinds-config=/etc/sartor/target-kinds/config.yaml"' | wc -l | tr -d ' ')" 2

now=$(revision)
invalid "an unknown preset" "there is no such preset" --set targetKinds.presets.kafka.enabled=false
invalid "an unknown field" "podspec" --set 'targetKinds.definitions[0].kinds[0].components[0].podspec=spec'
invalid "a definition for Secrets" "Secrets can't be a target kind" --set-json \
  'targetKinds.definitions=[{"name":"mine","kinds":[{"kind":"Secret","resource":"secrets","versions":["v1"],"components":[{"name":"a","podSpec":"spec"}]}]}]'
invalid "an image without target kinds" "needs an image newer than" --set-string controller.image.tag=0.3.0
expect "revision after the refused upgrades" "$(revision)" "$now"

# The chart can't check paths: the new pods stop, and the old ones stay.
sed 's/when: spec.zookeeper$/when: "spec.zookeeper[0]"/' "$here/values/target-kinds.yaml" >"$tmp/wrong-path.yaml"
if helm upgrade sartor "$CHART" -n "$ns" --reuse-values -f "$tmp/wrong-path.yaml" "${new_images[@]}" --wait --timeout 45s >/dev/null 2>&1; then
  expect "a wrong path" accepted refused
fi
for component in controller server; do
  selector=app.kubernetes.io/name=sartor-$component
  # A pod that is just restarting has no log.
  for _ in $(seq 30); do
    log=$(kubectl logs -n "$ns" -l "$selector" --tail=-1 2>/dev/null || true)
    ! grep -qF 'definitions[0].kinds[0].components[0].when: invalid path' <<<"$log" || break
    log=
    sleep 1
  done
  [ -n "$log" ] || expect "message of the $component about a wrong path" "" "invalid path"
  expect "$component with a wrong path in an upgrade" \
    "$(kubectl get deploy "sartor-$component" -n "$ns" -o 'jsonpath={.status.availableReplicas}')" 1
done

quiet helm rollback sartor "$before" -n "$ns" --wait
kind_is RabbitmqCluster NotInstalled
quiet kubectl delete atelier default
expect "Deployments after the rollback" "$(deployments)" "$defaults"
expect "ConfigMap after the rollback" "$(config)" ""
expect "RabbitmqClusters after the rollback" "$(allowed controller list rabbitmqclusters.rabbitmq.com)" true
expect "own kind after the rollback" "$(allowed controller get apps.example.com)" false

step "target kinds: a release without them gets no access"
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set-string controller.image.tag=0.3.0 \
  --set-json 'controller.gitWriteback={"enabled":false,"trackPullRequests":"","prCheckInterval":""}'
expect "controller 0.3.0" "$(allowed controller list rollouts.argoproj.io)" false
expect "newer server" "$(allowed server list rollouts.argoproj.io apps)" true

step "GPUs: prices, with the release before the setting to read nodes"
reset
quiet kubectl delete deployments,tailorings --all -n apps 2>/dev/null || true
gpus() { atelier '{range .spec.pricing.gpus[*]}{.model}={.perHour} {end}'; }
pricing_is() { # <what> <status>
  quiet kubectl wait atelier default --for=jsonpath='{.status.conditions[?(@.type=="PricingValid")].status}'="$2" --timeout=90s
  echo "ok   $1"
}
install_released "$LAST" -f "$here/values/gpu.yaml" "${new_images[@]}"
expect "prices" "$(gpus)" "a100-80gb=1.80 l4=0.50 "
pricing_is "the controller accepts the prices" True
before=$(deployments)
permissions_before=$(permissions)
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --wait
expect "upgrade: Deployments" "$(deployments)" "$before"
expect "upgrade: permissions" "$(permissions)" "$permissions_before"
expect "upgrade: prices" "$(gpus)" "a100-80gb=1.80 l4=0.50 "
expect "off: server may not list nodes" "$(allowed server list nodes.)" false

step "GPUs: read nodes, also with namespaces"
reads_nodes() { deployments | grep -c -- '--auto-discover-read-nodes=true' || true; }
for namespaces in '[]' '["apps"]'; do
  quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set server.autoDiscover.readNodes=true \
    --set-json "server.autoDiscover.namespaces=$namespaces" --wait
  expect "$namespaces: the server starts with the flag" "$(reads_nodes)" 1
  expect "$namespaces: server may list nodes" "$(allowed server list nodes.)" true
  for verb in get watch create update patch delete; do
    expect "$namespaces: server may not $verb nodes" "$(allowed server "$verb" nodes.)" false
  done
  expect "$namespaces: controller may not list nodes" "$(allowed controller list nodes.)" false
done
expect "server may not list Deployments in default" "$(allowed server list deployments.apps default)" false

step "GPUs: refused values"
now=$(revision)
invalid "a price that is a number" "atelier.spec.pricing.gpus.0.perHour" --set-json 'atelier.spec.pricing.gpus=[{"model":"l4","perHour":0.5}]'
invalid "a model in capitals" "atelier.spec.pricing.gpus.0.model" --set-json 'atelier.spec.pricing.gpus=[{"model":"L4","perHour":"0.5"}]'
invalid "a region without a provider" "atelier.spec.pricing" \
  --reset-values -f "$here/values/gpu.yaml" "${new_images[@]}" --set atelier.spec.pricing.provider=null
invalid "nodes without discovery" "readNodes=true requires" --set server.autoDiscover.enabled=false
invalid "a server without discovery" "server.autoDiscover needs an image newer than" --set-string server.image.tag=0.3.0
expect "revision after the refused upgrades" "$(revision)" "$now"
# Only the CRD can tell these. Helm has a failed revision then, and the Atelier stays as it was.
invalid "a price of zero" "perHour must be above zero" --set-json 'atelier.spec.pricing.gpus=[{"model":"l4","perHour":"0"}]'
invalid "two prices for a model" "Duplicate value" --set-json 'atelier.spec.pricing.gpus=[{"model":"l4","perHour":"1"},{"model":"l4","perHour":"2"}]'
expect "prices after the refused upgrades" "$(gpus)" "a100-80gb=1.80 l4=0.50 "

step "GPUs: prices without CPU and memory prices, and a rollback"
# With --reuse-values, Helm would ignore null.
quiet helm upgrade sartor "$CHART" -n "$ns" --reset-values -f "$here/values/gpu.yaml" "${new_images[@]}" \
  --set atelier.spec.pricing.provider=null --set atelier.spec.pricing.region=null --wait
expect "the Atelier has only the GPU prices" "$(atelier '{.spec.pricing.provider}/{.spec.pricing.region}/')$(gpus)" "//a100-80gb=1.80 l4=0.50 "
pricing_is "the controller reports what is missing" False
quiet helm rollback sartor 1 -n "$ns" --wait
expect "rollback: Deployments" "$(deployments)" "$before"
expect "rollback: permissions" "$(permissions)" "$permissions_before"
expect "rollback: prices" "$(gpus)" "a100-80gb=1.80 l4=0.50 "
pricing_is "rollback: the controller accepts the prices" True

step "GitLab: the controller uses the address and both keys of the Secret"
reset
quiet kubectl delete deployments,tailorings --all -n apps 2>/dev/null || true
git_says() { # <what> <part of the message>
  for _ in $(seq 60); do
    message=$(atelier '{.status.conditions[?(@.type=="GitProviderConnected")].message}')
    if grep -qF "$2" <<<"$message"; then echo "ok   $1"; return; fi
    sleep 1
  done
  expect "$1" "$message" "$2"
}
quiet kubectl create secret generic gitlab-token -n "$ns" --from-literal=token=example --from-literal=ca.crt=example
install_released "$LAST" -f "$here/values/gitlab.yaml" "${new_images[@]}" --set controller.analysisInterval=20s
git_says "a wrong ca.crt is reported" "ca.crt holds no PEM certificate"
quiet kubectl delete secret gitlab-token -n "$ns"
quiet kubectl create secret generic gitlab-token -n "$ns" --from-literal=token=example
permissions_before=$(permissions)
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set atelier.spec.gitProvider.baseURL=https://127.0.0.1:9443/gitlab --wait
git_says "the new address is used" "https://127.0.0.1:9443/gitlab/api/v4"
expect "permissions with GitLab" "$(permissions)" "$permissions_before"
expect "Flux in the Atelier" "$(atelier '{.spec.flux}')" ""

step "Flux: off, then on without the CRDs of Flux, and with them"
gitops() { # <what> <jq filter> <expected>, after a new analysis
  quiet kubectl delete tailoring example-web -n apps --ignore-not-found
  quiet kubectl apply -f "$here/flux-workload.yaml"
  quiet kubectl wait tailoring example-web -n apps --for=jsonpath='{.status.gitOps.owners[0].name}'=web --timeout=90s
  expect "$1" "$(kubectl get tailoring example-web -n apps -o json | jq -r ".status.gitOps | $2")" "$3"
}
expect "CRDs of Flux" "$(kubectl get crd "${fluxes[@]}" --ignore-not-found -o name)" ""
for resource in "${fluxes[@]}"; do expect "off: controller may not get $resource" "$(allowed controller get "$resource")" false; done
gitops "off: the owner is known, and nothing is read" '[.owners[0].tool, .note, .warnings] | tostring' '["flux",null,null]'
before=$(deployments)
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set flux.enabled=true --wait
expect "on: the Atelier has it" "$(atelier '{.spec.flux.enabled}')" true
expect "on: Deployments" "$(deployments)" "$before"
for resource in "${fluxes[@]}"; do
  expect "on: controller may get $resource" "$(allowed controller get "$resource")" true
  for verb in list watch create update patch delete; do
    expect "on: controller may not $verb $resource" "$(allowed controller "$verb" "$resource")" false
  done
  expect "on: server may not get $resource" "$(allowed server get "$resource")" false
done
gitops "on without the CRDs: a note" '.note | startswith("This cluster has no kind HelmRelease of Flux")' true
quiet kubectl apply -f "$here/flux-crds.yaml"
quiet kubectl wait --for=condition=Established crd "${fluxes[@]}" --timeout=60s
quiet kubectl apply -f - <<'EOF'
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata: {name: web, namespace: apps}
spec: {suspend: true}
EOF
gitops "on with the CRDs: suspended" '[.owners[0].suspended, .warnings[].reason] | tostring' '[true,"Suspended"]'

step "Flux: refused values, off again, and an Atelier of your own"
now=$(revision)
invalid "Flux only in the Atelier" "Set only flux.enabled" --set flux.enabled=false --set atelier.spec.flux.enabled=true
invalid "an image without Flux" "flux.enabled needs an image newer than" --set-string controller.image.tag=0.3.0
invalid "an image without GitLab" "doesn't support GitLab" --set flux.enabled=false --set-string controller.image.tag=0.3.0
invalid "an address without TLS" "must be the https address" --set atelier.spec.gitProvider.baseURL=http://gitlab.example.com
invalid "an unknown provider" "gitProvider.type" --set atelier.spec.gitProvider.type=gitlap
expect "revision after the refused upgrades" "$(revision)" "$now"
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set flux.enabled=false --wait
expect "off again: Flux in the Atelier" "$(atelier '{.spec.flux}')" ""
expect "off again: permissions" "$(permissions)" "$permissions_before"
gitops "off again: nothing is read" '[.owners[0].suspended, .warnings] | tostring' '[null,null]'
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set flux.enabled=true --set atelier.create=false --wait
expect "no Atelier" "$(kubectl get atelier -o name)" ""
expect "the permission without an Atelier" "$(allowed controller get "${fluxes[0]}")" true
own_atelier
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --wait
expect "your own Atelier stays as it is" "$(atelier '{.spec.gitProvider.type}/{.spec.flux}')" github/
quiet kubectl patch atelier default --type=merge -p '{"spec":{"flux":{"enabled":true}}}'
gitops "your own Atelier uses the permission" '.owners[0].suspended' true
quiet kubectl delete atelier default

quiet kubectl delete crd "${fluxes[@]}"
quiet kubectl delete deployments,tailorings --all -n apps
fi

if part all-in-one; then
step "all-in-one: upgrade from $WITHOUT_MODES, in a namespace with strict pod security"
reset
kubectl create namespace "$ns" --dry-run=client -o yaml | quiet kubectl apply -f -
quiet kubectl label namespace "$ns" pod-security.kubernetes.io/enforce=restricted --overwrite
install_released "$WITHOUT_MODES" --set server.enabled=true
modes() { quiet helm upgrade --install sartor "$CHART" -n "$ns" --set mode=all-in-one "${agent_images[@]}" --wait --timeout 3m "$@"; }
keys() { sql "SELECT string_agg(name, ' ') FROM api_keys WHERE role = 'viewer'"; }
status_of() { # <path> [key]
  curl -s -o /dev/null -w '%{http_code}' ${2:+-H "X-API-Key: $2"} "http://127.0.0.1:18080$1" || true
}
invalid "--reuse-values without the new defaults" "Use --reset-then-reuse-values instead" --set mode=all-in-one "${agent_images[@]}"
invalid "a release without the agent" "mode=all-in-one needs an image newer than" --reset-values --set mode=all-in-one --set-string agent.image.tag=0.3.0
modes
expect "Deployments" "$(kubectl get deploy -n "$ns" -o name | tr '\n' ' ')" "deployment.apps/sartor-agent deployment.apps/sartor-server "
generated=$(secret sartor-postgresql password)
expect "length of the password" "$(base64 -d <<<"$generated" | wc -c | tr -d ' ')" 32
expect "the database is prepared" "$(sql 'SELECT count(*) > 0 FROM goose_db_version')" t
expect "Sartor isn't a superuser" "$(sql "SELECT rolsuper OR rolcreaterole OR rolcreatedb FROM pg_roles WHERE rolname = current_user")" f
connects() { kubectl exec -n "$ns" sartor-postgresql-0 -- sh -c "PGPASSWORD=\$POSTGRES_PASSWORD psql -h \$(hostname -i) -U $1 -d sartor -Atc 'SELECT 1'" 2>/dev/null || true; }
expect "sartor can connect" "$(connects sartor)" 1
expect "the superuser can't connect" "$(connects postgres)" ""

step "all-in-one: the agent registers without manual steps, and only reads"
cluster_is connected
authority=$(secret sartor-agent-ca 'tls\.crt')
encryption=$(secret sartor-encryption-key key)
expect "length of the encryption key" "$(base64 -d <<<"$encryption" | base64 -d | wc -c | tr -d ' ')" 32
expect "no certificate authority in the release" "$(helm get manifest sartor -n "$ns" | grep -c 'tls.key' || true)" 0
expect "Jobs and their permissions are gone" "$(kubectl get jobs,sa,roles,rolebindings -n "$ns" -o name | grep -cE 'sartor-(prepare|setup)' || true)" 0
for resource in deployments.apps rollouts.argoproj.io tailorings.autoscaling.sartorproj.io; do
  expect "agent may list $resource" "$(allowed agent list "$resource")" true
  for verb in create update patch delete; do expect "agent may not $verb $resource" "$(allowed agent "$verb" "$resource")" false; done
done
for verb in get list watch update delete; do expect "agent may not $verb Secrets" "$(allowed agent "$verb" secrets. "$ns")" false; done
for verb in get list watch; do expect "agent may $verb namespaces" "$(allowed agent "$verb" namespaces.)" true; done
lease=(leases.coordination.k8s.io -A --as="system:serviceaccount:$ns:sartor-agent")
expect "agent may list the Lease of a controller" "$(kubectl auth can-i list "${lease[0]}/fd3f361c.sartorproj.io" "${lease[@]:1}" 2>/dev/null || true)" yes
expect "agent may not list other Leases" "$(kubectl auth can-i list "${lease[@]}" 2>/dev/null || true)" no
expect "agent may not get HelmReleases" "$(allowed agent list "${fluxes[0]}")" false
if kubectl logs -n "$ns" deploy/sartor-agent | grep -i forbidden; then expect "permissions of the agent" "too few" enough; fi

step "all-in-one: the API needs a key"
key=$(server keys create --name first --role viewer 2>/dev/null)
port_forward svc/sartor-server 18080:8080 &
forward=$!
for _ in $(seq 30); do [ "$(status_of /healthz)" != 200 ] || break; sleep 1; done
expect "without a key" "$(status_of /api/v2/clusters)" 401
expect "with a key" "$(status_of /api/v2/clusters "$key")" 200
kill "$forward"

quiet kubectl create secret generic ui-key -n "$ns" --from-literal=api-key=$'x\n'
invalid "a key of the UI with a line break" "must not have a line break" --set ui.enabled=true --set ui.apiKey.existingSecret=ui-key
quiet kubectl delete secret ui-key -n "$ns"

step "all-in-one: a stored webhook"
admin=$(server keys create --name webhooks --role admin 2>/dev/null)
webhook() { # <method> <path> [curl arguments]
  port_forward svc/sartor-server 18081:8080 &
  local forward=$!
  curl -s --retry 30 --retry-delay 1 --retry-connrefused -X "$1" -H "X-API-Key: $admin" "${@:3}" "http://127.0.0.1:18081/api/v2/webhooks/$2" || true
  kill "$forward"
  wait "$forward" 2>/dev/null || true
}
# It can't reach its private address, but the server says so only after it has decrypted the URL and the secret.
webhook_says() { # <message>
  local id problem=
  id=$(webhook POST test/test | jq .id)
  for _ in $(seq 60); do
    problem=$(webhook GET test/deliveries | jq -r --argjson id "$id" '.items[] | select(.id == $id) | .lastError // empty')
    [ -z "$problem" ] || break
    sleep 1
  done
  grep -qF "$1" <<<"$problem" || expect "the stored webhook" "$problem" "$1"
  echo "ok   the stored webhook: $1"
}
readable="The address isn't allowed"
# Only test events: a webhook that fails gets one attempt every 5 to 15 seconds, so other events would delay them.
webhook PUT test --data "{\"actions\": [\"webhook.test\"], \"url\": \"https://sartor-server.$ns.svc/\", \"secret\": \"whsec_$(openssl rand -base64 32)\"}" >/dev/null
webhook_says "$readable"

step "all-in-one: password, authority and data stay"
modes --set server.replicaCount=2 --set agent.replicaCount=2
expect "password after an upgrade" "$(secret sartor-postgresql password)" "$generated"
expect "authority after an upgrade" "$(secret sartor-agent-ca 'tls\.crt')" "$authority"
expect "encryption key after an upgrade" "$(secret sartor-encryption-key key)" "$encryption"
webhook_says "$readable"
quiet kubectl delete pod sartor-postgresql-0 -n "$ns"
quiet kubectl rollout status statefulset/sartor-postgresql -n "$ns" --timeout=120s
expect "data after a restart" "$(keys)" first
cluster_is connected
if [ "$NETWORK_POLICIES" = true ]; then
  image=$(kubectl get statefulset sartor-postgresql -n "$ns" -o 'jsonpath={.spec.template.spec.containers[0].image}')
  reaches() { # <name label> <expected phase>
    jq -n --arg name "$1" --arg image "$image" \
      '{apiVersion: "v1", kind: "Pod",
        metadata: {name: "reaches", labels: {"app.kubernetes.io/name": $name, "app.kubernetes.io/instance": "sartor"}},
        spec: {restartPolicy: "Never", securityContext: {runAsUser: 999, runAsNonRoot: true, seccompProfile: {type: "RuntimeDefault"}},
          containers: [{name: "test", image: $image,
            command: ["sh", "-c", "for i in 1 2 3 4 5; do pg_isready -t 3 -h sartor-postgresql && exit 0; sleep 1; done; exit 1"],
            securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: ["ALL"]}}}]}}' |
      quiet kubectl create -n "$ns" -f -
    quiet kubectl wait pod/reaches -n "$ns" --for=jsonpath='{.status.phase}'="$2" --timeout=90s
    echo "ok   the restarted database for a pod with the name $1: $2"
    quiet kubectl delete pod reaches -n "$ns"
  }
  reaches sartor-server Succeeded
  reaches sartor-setup Succeeded
  reaches sartor-agent Failed
fi
before=$(running)
# This server has a database, but no agents.
invalid "an image without agents" "pre-upgrade hooks failed" --set-string server.image.tag=4c7b08e --timeout 90s
grep -q 'not defined: -agent-addr' <<<"$(kubectl logs -n "$ns" job/sartor-prepare -c check-image)"
expect "Deployments after the refused image" "$(running)" "$before"

step "all-in-one: backup and restore"
backup=(--set postgresql.backup.enabled=true --set postgresql.backup.keep=2)
modes "${backup[@]}"
quiet kubectl wait job -n "$ns" -l app.kubernetes.io/name=sartor-postgresql-backup --for=condition=Complete --timeout=180s
saved=$(kubectl logs -n "$ns" -l app.kubernetes.io/name=sartor-postgresql-backup --tail=-1 | grep -oE 'sartor-[0-9TZ]+\.dump' | sort | tail -1)
server keys create --name later --role viewer >/dev/null 2>&1
sql "CREATE TABLE later (id int)" >/dev/null
restore() { # <message>
  local log=
  kubectl create job restore -n "$ns" --from=cronjob/sartor-postgresql-backup --dry-run=client -o yaml |
    kubectl set env --local -f - "RESTORE=$saved" -o yaml | quiet kubectl create -f -
  for _ in $(seq 60); do
    log=$(kubectl logs -n "$ns" job/restore 2>/dev/null || true)
    ! grep -qF "$1" <<<"$log" || break
    sleep 2
  done
  quiet kubectl delete job restore -n "$ns"
  grep -qF "$1" <<<"$log" || expect "the restore" "$log" "$1"
  echo "ok   the restore: $1"
}
restore "Something is connected to the database"
expect "data after the refused restore" "$(keys)" "first later"
quiet kubectl scale deploy/sartor-server -n "$ns" --replicas=0
quiet kubectl wait pod -n "$ns" -l app.kubernetes.io/name=sartor-server --for=delete --timeout=120s
restore "Restored $saved"
quiet kubectl scale deploy/sartor-server -n "$ns" --replicas=1
quiet kubectl rollout status deploy/sartor-server -n "$ns" --timeout=120s
expect "data after the restore" "$(keys)" first
expect "a table that is newer than the backup" "$(sql "SELECT to_regclass('later') IS NULL")" t
cluster_is connected
webhook_says "$readable"

step "all-in-one: write-back, OOM patching and nodes"
modes --set server.gitWriteback.enabled=true --set agent.oomPatching.enabled=true --set agent.collectNodes.enabled=true --set agent.drainNodes.enabled=true
cluster_is connected
expect "agent may patch Deployments" "$(allowed agent patch deployments.apps)" true
expect "agent may list nodes" "$(allowed agent list nodes.)" true
expect "agent may cordon nodes" "$(allowed agent patch nodes.)" true
expect "agent may not delete nodes" "$(allowed agent delete nodes.)" false
expect "the backups stay" "$(kubectl get pvc,cronjob -n "$ns" -o name | grep backup)" persistentvolumeclaim/sartor-postgresql-backup
modes
expect "agent may not patch Deployments" "$(allowed agent patch deployments.apps)" false
expect "agent may not list nodes" "$(allowed agent list nodes.)" false
expect "agent may not cordon nodes" "$(allowed agent patch nodes.)" false

step "all-in-one: back to the controller, to $WITHOUT_MODES, and forward again"
quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set mode=controller --wait
expect "Deployments" "$(kubectl get deploy,statefulset -n "$ns" -o name)" deployment.apps/sartor-controller
expect "volume" "$(kubectl get pvc -n "$ns" -o name | tr '\n' ' ')" "persistentvolumeclaim/sartor-postgresql persistentvolumeclaim/sartor-postgresql-backup "
modes
expect "password" "$(secret sartor-postgresql password)" "$generated"
expect "data" "$(keys)" first
cluster_is connected
quiet helm rollback sartor 1 -n "$ns" --wait
expect "StatefulSets of $WITHOUT_MODES" "$(kubectl get statefulset -n "$ns" -o name)" ""
modes
expect "password after the rollback" "$(secret sartor-postgresql password)" "$generated"
expect "encryption key after the rollback" "$(secret sartor-encryption-key key)" "$encryption"
expect "data after the rollback" "$(keys)" first
cluster_is connected
# A failed change of the mode leaves parts of it in the Deployment of the UI. This comes after the
# rollback to revision 1, because Helm only keeps the last ten.
quiet kubectl create secret generic own-ui-key -n "$ns" --from-literal=api-key="$(openssl rand -hex 32)"
with_ui=(--set ui.enabled=true --set-string "ui.image.tag=$UI_IMAGE" --set ui.apiKey.existingSecret=own-ui-key)
controller=(--set mode=controller --set server.enabled=true "${new_images[@]}" "${with_ui[@]}")
quiet helm upgrade sartor "$CHART" -n "$ns" "${controller[@]}" --wait --timeout 3m
if helm upgrade sartor "$CHART" -n "$ns" --set mode=all-in-one "${agent_images[@]}" "${with_ui[@]}" \
  --set 'server.extraArgs={--no-such-flag}' --wait --timeout 60s >/dev/null 2>&1; then
  expect "the change with a wrong argument" worked failed
fi
quiet helm upgrade sartor "$CHART" -n "$ns" "${controller[@]}" --wait --timeout 3m
quiet kubectl rollout status deploy/sartor-ui -n "$ns" --timeout=60s
expect "the UI after a failed change of the mode" \
  "$(kubectl get deploy sartor-ui -n "$ns" -o 'jsonpath={.status.updatedReplicas}/{.status.availableReplicas}')" 1/1
# As the README says: Helm 3 leaves what the failed upgrade added.
quiet kubectl delete -n "$ns" --ignore-not-found deploy/sartor-agent deploy/sartor-server statefulset/sartor-postgresql
quiet helm upgrade sartor "$CHART" -n "$ns" "${controller[@]}" --wait --timeout 3m
expect "Deployments after it" "$(kubectl get deploy,statefulset -n "$ns" -o name | tr '\n' ' ')" \
  "deployment.apps/sartor-controller deployment.apps/sartor-server deployment.apps/sartor-ui "
quiet kubectl delete secret own-ui-key -n "$ns"
modes
expect "data after going back from a failed change" "$(keys)" first
cluster_is connected

step "all-in-one: uninstall, a new install of $LAST, and an upgrade"
quiet helm uninstall sartor -n "$ns" --wait
# The namespace also has Secrets of the steps before.
expect "what stays" "$(kubectl get pvc,secret -n "$ns" -o name | grep /sartor | tr '\n' ' ')" \
  "persistentvolumeclaim/sartor-postgresql persistentvolumeclaim/sartor-postgresql-backup secret/sartor-agent-ca secret/sartor-agent-identity secret/sartor-encryption-key secret/sartor-postgresql "
install_released "$LAST" --set mode=all-in-one "${agent_images[@]}" --timeout 3m
expect "password with $LAST" "$(secret sartor-postgresql password)" "$generated"
cluster_is connected
modes
expect "password" "$(secret sartor-postgresql password)" "$generated"
expect "data" "$(keys)" first
cluster_is connected
webhook_says "$readable"

step "all-in-one: a revoked and a removed cluster"
server clusters revoke local 2>/dev/null
cluster_is certificateRevoked
modes
cluster_is certificateRevoked
server clusters remove local 2>/dev/null
modes
cluster_is connected

step "all-in-one: a wrong and a lost password"
quiet kubectl patch secret sartor-postgresql -n "$ns" -p '{"stringData":{"password":"wrong"}}'
quiet kubectl rollout restart deploy/sartor-server -n "$ns"
for _ in $(seq 60); do
  log=$(kubectl logs -n "$ns" -l app.kubernetes.io/name=sartor-server --tail=-1 2>/dev/null || true)
  ! grep -qF 'password authentication failed' <<<"$log" || break
  sleep 1
done
grep -qF 'password authentication failed' <<<"$log" || expect "message about the password" "$log" "password authentication failed"
expect "the old server pod stays" "$(kubectl get deploy sartor-server -n "$ns" -o 'jsonpath={.status.availableReplicas}')" 1
quiet kubectl exec -n "$ns" sartor-postgresql-0 -- psql -U postgres -c "ALTER ROLE sartor PASSWORD 'wrong'"
quiet kubectl rollout status deploy/sartor-server -n "$ns" --timeout=120s
echo "ok   the server connects after the password was changed in the database"
quiet kubectl delete secret sartor-postgresql -n "$ns"
invalid "a new password for the old volume" "the Secret sartor-postgresql with its password is gone"
quiet kubectl create secret generic own -n "$ns" --from-literal=password=wrong
modes --set postgresql.auth.existingSecret=own
expect "data with an existing Secret" "$(keys)" first

step "all-in-one: a lost encryption key"
own=(--set postgresql.auth.existingSecret=own)
quiet kubectl delete secret sartor-encryption-key -n "$ns"
lost="with the encryption key of the webhooks is gone"
invalid "a new encryption key" "$lost" "${own[@]}"
quiet kubectl create secret generic webhook-key -n "$ns" --from-literal=key="$(openssl rand -base64 32)"
own_key=(--set server.webhooks.encryptionKey.existingSecret=webhook-key)
modes "${own[@]}" "${own_key[@]}"
webhook_says "encrypted with another SARTOR_ENCRYPTION_KEY"
quiet kubectl patch secret webhook-key -n "$ns" -p "{\"data\":{\"key\":\"$encryption\"}}"
quiet kubectl rollout restart deploy/sartor-server -n "$ns"
quiet kubectl rollout status deploy/sartor-server -n "$ns" --timeout=120s
webhook_says "$readable"

step "all-in-one: another database, so the agent registers again"
quiet kubectl create secret generic external -n "$ns" --from-literal=url="postgres://sartor:p%40ss%2F1@external.$ns.svc:5432/sartor?sslmode=disable"
quiet kubectl apply -n "$ns" -f "$here/external-database.yaml"
quiet kubectl wait pod/external -n "$ns" --for=condition=Ready --timeout=120s
external=(--set postgresql.enabled=false --set externalDatabase.existingSecret=external "${own_key[@]}")
modes "${external[@]}"
expect "StatefulSets" "$(kubectl get statefulset -n "$ns" -o name)" ""
expect "tables" "$(kubectl exec -n "$ns" external -- psql -U sartor -d sartor -Atc 'SELECT count(*) > 0 FROM goose_db_version')" t
cluster_is connected
if [[ $(helm version --template '{{.Version}}') == v3.* ]]; then # Helm 4 has no --force that replaces.
  forced=("${external[@]}" --set ui.enabled=true --set-string "ui.image.tag=$UI_IMAGE")
  modes "${forced[@]}"
  modes "${forced[@]}" --force
  quiet kubectl rollout status deploy/sartor-ui -n "$ns" --timeout=120s
  expect "the key of the UI after --force" "$([ -z "$(secret sartor-ui-api-key api-key)" ] || echo there)" there
fi

step "server and agent: two releases, directly and over WebSocket"
modes "${external[@]}" --set mode=server
expect "Deployments" "$(kubectl get deploy -n "$ns" -o name)" deployment.apps/sartor-server
server clusters remove local 2>/dev/null
server clusters create remote 2>/dev/null
server clusters token remote 2>/dev/null >"$tmp/token"
server agent-ca hash --dir /etc/sartor/agent-ca >"$tmp/ca-hash"
other=sartor-other
kubectl create namespace "$other" --dry-run=client -o yaml | quiet kubectl apply -f -
quiet kubectl create secret generic registration -n "$other" --from-file="$tmp/token" --from-file="$tmp/ca-hash"
agent_release() { # <address>
  quiet helm upgrade --install other "$CHART" -n "$other" --set mode=agent --set crds.install=false --set agent.tokenSecret=registration \
    --set-string "agent.image.tag=$AGENT_IMAGE" --set "agent.server.addresses={$1}" --wait
}
agent_release "grpcs://sartor-server-agents.$ns.svc:8443"
cluster_is connected remote
quiet kubectl delete secret registration -n "$other"
agent_release "ws://sartor-server.$ns.svc:8080"
for _ in $(seq 60); do
  log=$(kubectl logs -n "$other" -l app.kubernetes.io/name=sartor-agent --tail=-1 2>/dev/null || true)
  ! grep -q 'Connected to the server.*ws://' <<<"$log" || break
  sleep 1
done
grep -q 'Connected to the server.*ws://' <<<"$log" || expect "connection over WebSocket" "$log" "Connected"
echo "ok   the agent connects over WebSocket, without the token"

step "one command: a cluster with the token as a value"
quiet helm uninstall other -n "$other" --wait
quiet kubectl delete secret other-sartor-agent-identity -n "$other"
server clusters remove remote 2>/dev/null
server clusters create remote 2>/dev/null
join=(--set mode=agent --set crds.install=false --set-string "agent.image.tag=$AGENT_IMAGE" --set 'agent.server.addresses={'"grpcs://sartor-server-agents.$ns.svc:8443"'}')
quiet helm install other "$CHART" -n "$other" "${join[@]}" --set "metrics.url=http://sartor-server.$ns.svc:8080" \
  --set agent.token="$(server clusters token remote 2>/dev/null)" --set agent.server.caHash="$(cat "$tmp/ca-hash")" --wait
cluster_is connected remote
quiet helm upgrade other "$CHART" -n "$other" "${join[@]}" --wait
expect "the Secret is gone without the token" "$(kubectl get secret -n "$other" -o name | grep -c agent-token || true)" 0
cluster_is connected remote
quiet helm uninstall other -n "$other" --wait
quiet kubectl delete namespace "$other"

step "all-in-one: forecasts for KEDA"
# Fails while files/crds is older than the setting, which the check of the CRDs in CI can't notice.
if error=$(kubectl apply -f - 2>&1 <<<'{"apiVersion": "autoscaling.sartorproj.io/v1alpha1", "kind": "Tailoring",
  "metadata": {"name": "forecast", "namespace": "apps"}, "spec": {"target": {"kind": "Deployment", "name": "forecast"},
  "fitProfileRef": {"name": "balanced"}, "autoscaling": {"forecast": "write"},
  "writeBack": {"repository": "example/platform", "path": "apps/forecast.yaml", "type": "raw"}}}'); then error=accepted; fi
expect "a Tailoring with forecast: write" "$error" accepted
expect "its forecast" "$(kubectl get tailoring forecast -n apps -o 'jsonpath={.spec.autoscaling.forecast}')" write
quiet kubectl delete tailoring forecast -n apps
forecast=("${external[@]}" --set agent.forecast.enabled=true --set 'agent.extraArgs={--metrics-bind-address=:9095,--metrics-secure=false}')
modes "${forecast[@]}" --set agent.forecast.measurePodStarts=true
expect "agent may list pods" "$(allowed agent list pods.)" true
expect "agent may create ConfigMaps" "$(allowed agent create configmaps. "$ns")" true
expect "agent may not get ConfigMaps" "$(allowed agent get configmaps. "$ns")" false
forecasts=(-n "$ns" --as="system:serviceaccount:$ns:sartor-agent")
expect "agent may update its forecasts" "$(kubectl auth can-i update configmaps/sartor-agent-forecasts-7 "${forecasts[@]}" 2>/dev/null || true)" yes
if second=$(helm install other "$CHART" -n "$ns" --set mode=agent --set crds.install=false --set-string "agent.image.tag=$AGENT_IMAGE" \
  --set 'agent.server.addresses={wss://sartor.example.com}' 2>&1); then expect "a second agent" installed refused; fi
grep -q "already has the Service sartor-forecast of another install" <<<"$second" || expect "a second agent" "$second" refused
echo "ok   a second agent is refused"
if [ "$NETWORK_POLICIES" = true ]; then
  image=$(helm get values sartor -n "$ns" --all -o json | jq -r '.postgresql.image | "\(.repository):\(.tag)"')
  answer() { # <namespace> <app> <host> <port> <path>, prints what the agent answers a pod with this label
    # The image has no HTTP client, and a network plugin can need a moment to know a new pod.
    kubectl run asks -n "$1" --image="$image" --labels="app=$2" --restart=Never --command -- bash -c '
      for _ in 1 2 3 4 5 6; do
        timeout 3 bash -c "exec 3<>/dev/tcp/$0/$1; printf \"GET $2 HTTP/1.0\r\n\r\n\" >&3; tail -n 1 <&3" 2>/dev/null && exit
        sleep 3
      done
      echo nothing' "$3" "$4" "$5" >/dev/null
    kubectl wait pod/asks -n "$1" --for=jsonpath='{.status.phase}'=Succeeded --timeout=120s >/dev/null || true
    kubectl logs -n "$1" asks 2>/dev/null | tail -1
    kubectl delete pod asks -n "$1" --wait >/dev/null
  }
  forecast_of=("sartor-forecast.$ns.svc" 8082 /v1/shop/web)
  kubectl create namespace keda --dry-run=client -o yaml | quiet kubectl apply -f -
  expect "KEDA's answer" "$(answer keda keda-operator "${forecast_of[@]}" | jq -c '[.pods, .reason]')" '[1,"NotReceived"]'
  expect "another pod in the namespace of KEDA" "$(answer keda other "${forecast_of[@]}")" nothing
  expect "a pod with the label of KEDA elsewhere" "$(answer default keda-operator "${forecast_of[@]}")" nothing
  agent=$(kubectl get pod -n "$ns" -l app.kubernetes.io/name=sartor-agent -o 'jsonpath={.items[0].status.podIP}')
  expect "the health port of the agent" "$(answer default other "$agent" 8081 /healthz)" ok
  port_forward deploy/sartor-agent 19095:9095 &
  forward=$!
  expect "the agent has a port for metrics" "$(curl -s -o /dev/null -w '%{http_code}' --retry 30 --retry-delay 1 --retry-connrefused http://127.0.0.1:19095/metrics || true)" 200
  kill "$forward"
  expect "the port for metrics from another pod" "$(answer default other "$agent" 9095 /metrics)" nothing
  quiet kubectl delete namespace keda
fi
modes "${external[@]}"
expect "the Service after turning it off" "$(kubectl get service,networkpolicy,role -n "$ns" -o name | grep -c forecast || true)" 0
expect "agent may not list pods" "$(allowed agent list pods.)" false

quiet kubectl delete -n "$ns" -f "$here/external-database.yaml"
quiet helm uninstall sartor -n "$ns" --wait
quiet kubectl delete pvc/sartor-postgresql pvc/sartor-postgresql-backup secret/own secret/external secret/webhook-key secret/sartor-agent-ca secret/sartor-agent-identity -n "$ns"
quiet kubectl label namespace "$ns" pod-security.kubernetes.io/enforce-
fi

if part ui; then
step "quick start: one command with the address of the metrics, and an integration"
new_namespace
refused() { # <what> <message> <helm arguments>
  if error=$(helm install sartor "$CHART" -n "$ns" "${start[@]}" "${@:3}" 2>&1); then expect "$1" accepted refused; fi
  grep -qF "$2" <<<"$error" || expect "$1" "$error" "$2"
  echo "ok   $1 is refused"
}
refused "a wrong Service" "there is no Service metric in the namespace apps, which has metrics" --set metrics.url=http://metric.apps.svc:9090
refused "a wrong port" "has no port 80. It has 9090" --set metrics.url=http://metrics.apps
refused "a missing Secret" "there is no Secret missing" --set metrics.credentialsSecret=missing
refused "a missing Secret with integrations" "there is no Secret missing" --set integrations.existingSecret=missing
refused "pull requests without a token" "kubectl create secret generic sartor-git" --set server.gitWriteback.enabled=true
expect "nothing was installed" "$(helm list -a -n "$ns" -q)$(kubectl get deploy -n "$ns" -o name)" ""
quiet helm install sartor "$CHART" -n "$ns" "${start[@]}" --wait --timeout 3m
expect "Atelier" "$(atelier '{.spec.prometheus.url} {.spec.gitProvider.type}/{.spec.gitProvider.secretRef.name}')" "http://metrics.apps.svc:9090 github/sartor-git"
expect "integrations" "$(kubectl get deploy sartor-server -n "$ns" -o 'jsonpath={.spec.template.spec.containers[0].envFrom[*].secretRef.name}')" integrations
cluster_is connected

step "quick start: the UI gets a key, which is renewed and revoked"
quiet helm upgrade sartor "$CHART" -n "$ns" "${start[@]}" "${ui[@]}" --wait --timeout 3m
expect "the API answers the UI" "$(ui_answers)" true
expect "the key can only read" "$(sql "SELECT role FROM api_keys WHERE name = 'ui'")" viewer
first=$(secret sartor-ui-api-key api-key)
quiet helm upgrade sartor "$CHART" -n "$ns" "${start[@]}" "${ui[@]}" --wait --timeout 3m
expect "the key after an upgrade" "$(secret sartor-ui-api-key api-key)" "$first"
sql "DELETE FROM api_keys WHERE name = 'ui'" >/dev/null # as after a restore of an older backup
quiet helm upgrade sartor "$CHART" -n "$ns" "${start[@]}" "${ui[@]}" --wait --timeout 3m
replaced() { # <key before>
  for _ in $(seq 60); do
    now=$(secret sartor-ui-api-key api-key)
    if [ -n "$now" ] && [ "$now" != "$1" ]; then echo new; return; fi
    sleep 2
  done
}
expect "an upgrade replaces a key that the database doesn't know" "$(replaced "$first")" new
first=$(secret sartor-ui-api-key api-key)
quiet kubectl delete secret sartor-ui-api-key -n "$ns"
quiet helm upgrade sartor "$CHART" -n "$ns" "${start[@]}" "${ui[@]}" --wait --timeout 3m
expect "an upgrade replaces a lost key" "$(replaced "$first")" new
if error=$(helm upgrade sartor "$CHART" -n "$ns" "${start[@]}" "${ui[@]}" --set ui.apiKey.existingSecret=sartor-ui-api-key 2>&1); then expect "the Secret of the chart as your own" accepted refused; fi
grep -q "belongs to this release" <<<"$error" || expect "the Secret of the chart as your own" "$error" refused
first=$(secret sartor-ui-api-key api-key)
expect "the refused upgrade keeps the key" "$([ -z "$first" ] || echo kept)" kept
sql "UPDATE api_keys SET expires_at = now() + interval '1 day' WHERE name = 'ui' AND expires_at > now()" >/dev/null
quiet kubectl create job renew -n "$ns" --from=cronjob/sartor-ui-key
quiet kubectl wait job/renew -n "$ns" --for=condition=Complete --timeout=120s
expect "a new key before the old one expires" "$([ "$(secret sartor-ui-api-key api-key)" = "$first" ] || echo new)" new
expect "both keys work until the UI has the new one" "$([ "$(usable)" -ge 2 ] && echo both)" both
for _ in $(seq 60); do
  [ "$(kubectl exec -n "$ns" deploy/sartor-ui -c ui -- printenv SARTOR_API_KEY 2>/dev/null)" != "$(secret sartor-ui-api-key api-key | base64 -d)" ] || break
  sleep 5
done
expect "the UI with the new key" "$(ui_answers)" true
quiet helm upgrade sartor "$CHART" -n "$ns" "${start[@]}" --set ui.apiKey.generate=false --wait --timeout 3m
expect "keys after it is turned off" "$(usable)" 0
quiet kubectl create secret generic sartor-ui-api-key -n "$ns" --from-literal=api-key=mine
if error=$(helm upgrade sartor "$CHART" -n "$ns" "${start[@]}" "${ui[@]}" 2>&1); then expect "a key of your own" replaced refused; fi
grep -q "there is already one that isn't from this release" <<<"$error" || expect "a key of your own" "$error" refused
expect "a key of your own stays" "$(secret sartor-ui-api-key api-key | base64 -d)" mine
quiet kubectl delete secret sartor-ui-api-key -n "$ns"
expect "what is left of the key" "$(kubectl get secret,job,cronjob,role,rolebinding,serviceaccount -n "$ns" -o name | grep -E 'sartor-ui-(key|api-key)' || true)" ""
quiet helm upgrade sartor "$CHART" -n "$ns" "${start[@]}" "${ui[@]}" --wait --timeout 3m
expect "keys after it is turned on again" "$(usable)" 1
quiet helm uninstall sartor -n "$ns" --wait
quiet helm install sartor "$CHART" -n "$ns" "${start[@]}" --set ui.apiKey.generate=false --wait --timeout 4m
expect "keys after a new install with the old database" "$(usable)" 0

step "integrations: half a Secret, an alert with its logs, and what the agent may read"
token=$(printf 'x%.0s' {1..32})
quiet kubectl create secret generic half -n "$ns" --from-literal=SARTOR_SLACK_CHANNEL=C0123456789
quiet kubectl create secret generic alerts -n "$ns" --from-literal=SARTOR_ALERTMANAGER_TOKEN="$token" --from-literal=SARTOR_ALERTMANAGER_CLUSTER=local
collecting=(--set integrations.existingSecret=alerts --set server.publicUrl=https://sartor.example.com
  --set agent.record.changes=true --set agent.logs.enabled=true --set 'agent.logs.namespaces={apps}' --set agent.collectKargo.enabled=true)
refuses() { # <what> <message> <helm arguments>
  if error=$(helm upgrade sartor "$CHART" -n "$ns" "${start[@]}" "${@:3}" 2>&1); then expect "$1" accepted refused; fi
  grep -qF "$2" <<<"$error" || expect "$1" "$error" "$2"
  echo "ok   $1 is refused"
}
refuses "half a Secret" "SARTOR_SLACK_BOT_TOKEN is missing or empty" --set integrations.existingSecret=half
older=(--set-string server.image.tag=169b3ff --set server.publicUrl=https://sartor.example.com) # doesn't know --public-url
server_now() { kubectl get deploy sartor-server -n "$ns" -o 'jsonpath={.metadata.generation}/{.spec.template.spec.containers[0].image}'; }
before=$(server_now)
refuses "an older server with server.publicUrl" "pre-upgrade hooks failed" "${older[@]}" --timeout 2m
grep -q "not defined: -public-url" <<<"$(kubectl logs -n "$ns" job/sartor-prepare -c check-image 2>/dev/null)" || expect "the log of the Job" "" "not defined: -public-url"
expect "the server after the refused upgrade" "$(server_now)" "$before"
refuses "a missing namespace for logs" "there is no namespace shpo" "${collecting[@]}" --set 'agent.logs.namespaces={shpo}'
agent_reads() { # <logs in apps> <logs in default> <changes> <Kargo>
  local user="system:serviceaccount:$ns:sartor-agent" log=(get pods --subresource=log)
  expect "the agent reads logs in apps: $1" "$(kubectl auth can-i "${log[@]}" -n apps --as="$user" 2>/dev/null || true)" "$1"
  expect "the agent reads logs in default: $2" "$(kubectl auth can-i "${log[@]}" -n default --as="$user" 2>/dev/null || true)" "$2"
  expect "the agent watches events: $3" "$(allowed agent watch events.)" "$3"
  expect "the agent watches stages of Kargo: $4" "$(allowed agent watch stages.kargo.akuity.io)" "$4"
  expect "the agent reads no ConfigMaps" "$(allowed agent list configmaps.)" false
}
agent_reads no no false false
quiet helm upgrade sartor "$CHART" -n "$ns" "${start[@]}" "${collecting[@]}" --wait --timeout 3m
agent_reads yes no true true
cluster_is connected
for namespace in apps default; do
  quiet kubectl create deployment talker -n "$namespace" --image="$(kubectl get statefulset sartor-postgresql -n "$ns" -o 'jsonpath={.spec.template.spec.containers[0].image}')" \
    -- sh -c 'while true; do echo "talking password=hunter2"; sleep 1; done'
  quiet kubectl rollout status deploy/talker -n "$namespace" --timeout=120s
done
sleep 5
operator=$(server keys create --name alerts --role operator 2>/dev/null)
port_forward svc/sartor-server 18082:8080 &
forward=$!
receive() { # <token> <namespace>
  jq -n --arg ns "$2" --arg pod "$(kubectl get pod -n "$2" -l app=talker -o 'jsonpath={.items[0].metadata.name}')" --arg now "$(date -u +%FT%TZ)" \
    '{version: "4", groupKey: $ns, status: "firing", receiver: "sartor", alerts: [{status: "firing", fingerprint: $ns, startsAt: $now,
      endsAt: "0001-01-01T00:00:00Z", labels: {alertname: "Talks in \($ns)", namespace: $ns, pod: $pod}, annotations: {}}]}' |
    curl -s -o /dev/null -w '%{http_code}' --retry 30 --retry-delay 1 --retry-connrefused -H "Authorization: Bearer $1" -H 'Content-Type: application/json' \
      -d @- http://127.0.0.1:18082/api/v2/alert-receivers/alertmanager || true
}
api() { curl -s -H "X-API-Key: $operator" "http://127.0.0.1:18082/api/v2/$1"; }
logs_of() { # <namespace>, once they were asked for
  for _ in $(seq 30); do
    alert=$(api alerts | jq -r --arg title "Talks in $1" '[.items[] | select(.title == $title)][0].id // empty')
    [ -z "$alert" ] || logs=$(api "alerts/$alert/logs")
    [ "$(jq -r '.status // empty' <<<"${logs:-}")" != off ] && [ "$(jq '.items | length' <<<"${logs:-{\}}")" = 0 ] || break
    sleep 2
  done
  jq -r '.status, (.items[0].lines[0].text // "")' <<<"$logs" | tr '\n' ' '
}
expect "an alert with a wrong token" "$(receive wrong apps)" 401
expect "an alert in apps" "$(receive "$token" apps)" 202
expect "an alert in default" "$(receive "$token" default)" 202
expect "the logs in apps are read, without the password" "$(logs_of apps | grep -o 'talking password=REDACTED')" "talking password=REDACTED"
expect "the logs in default are not" "$(logs_of default)" "off  "
expect "the start of a workload is recorded" "$(api cluster-changes | jq '[.items[] | select(.object.name == "talker")] | length > 0')" true
kill "$forward"
quiet helm upgrade sartor "$CHART" -n "$ns" "${start[@]}" --wait --timeout 3m
agent_reads no no false false
for namespace in apps default; do quiet kubectl delete deploy/talker -n "$namespace"; done
quiet kubectl delete secret/half secret/alerts -n "$ns"
fi

if part sign-in; then
step "sign-in: refused values, and settings that the Job refuses before anything changes"
new_namespace
sign_in_with "${ui[@]}"
expect "the UI has a key" "$(usable)" 1
now=$(revision)
before=$(running)
invalid "a missing Secret" "there is no Secret sign-in" "${sign_in[@]}"
quiet kubectl create secret generic sign-in -n "$ns" --from-literal=main-client-secret=x
invalid "a Secret without cookie-key" "needs the key cookie-key" "${sign_in[@]}"
quiet kubectl patch secret sign-in -n "$ns" -p "{\"stringData\":{\"cookie-key\":\"$cookie\",\"recovery-key\":\"$recovery\"}}"
invalid "a key of the UI with sign-in" "must not send an API key" "${sign_in[@]}" --set ui.apiKey.existingSecret=sign-in
expect "revision after the refused upgrades" "$(revision)" "$now"
invalid "a session that is too long" "pre-upgrade hooks failed" "${sign_in[@]}" --set server.auth.session.maxAge=90d --timeout 90s
grep -q '^Error: ' <<<"$(kubectl logs -n "$ns" job/sartor-prepare -c check-sign-in)"
expect "pods after the refused settings" "$(running)" "$before"
expect "the key of the UI after them" "$(usable)/$(ui_answers)" 1/true

step "sign-in: on, off, and back with a rollback"
sign_in_with "${sign_in[@]}"
signed_out "on"
no_rights_left "on"
session=$(browser /auth/recovery --header 'Content-Type: application/json' --post-data "{\"key\":\"$recovery\"}" |
  sed -n 's/^ *[Ss]et-[Cc]ookie: \([^;]*\).*/\1/p' | paste -sd';' -)
expect "a session with the recovery key" "$(browser /clusters --header "Cookie: $session" | grep -c '"name": *"local"')" 1
sign_in_with "${sign_in[@]}" --set server.auth.session.maxAge=10h
expect "the session after changed settings" "$(browser /clusters --header "Cookie: $session" | grep -c '"name": *"local"')" 1
now=$(revision)
cluster_is connected
sign_in_with "${ui[@]}"
expect "off: the UI has a new key" "$(usable)/$(ui_answers)" 1/true
quiet helm rollback sartor "$now" -n "$ns" --wait --timeout 4m
signed_out "back"
no_rights_left "back"

step "changes without Git"
policies() { kubectl get mutatingadmissionpolicies,mutatingadmissionpolicybindings -l app.kubernetes.io/part-of=sartor -o name | wc -l | tr -d ' '; }
apply=("${sign_in[@]}" --set server.gitWriteback.enabled=true --set agent.apply.enabled=true --set 'agent.apply.namespaces={shop,checkout}'
  --set 'agent.extraArgs={--metrics-bind-address=:8080,--metrics-secure=false}')
if [ "$(kubectl version -o json | jq '.serverVersion.minor | gsub("[^0-9]"; "") | tonumber')" -lt 36 ]; then
  for namespace in shop checkout; do quiet kubectl create namespace "$namespace"; done
  sign_in_with "${apply[@]}"
  expect "an older Kubernetes: no admission policy" "$(policies 2>/dev/null)" 0
  expect "an older Kubernetes: agent may resize pods only where it is on" \
    "$(allowed agent patch pods/resize. shop)/$(allowed agent patch pods/resize. apps)" true/false
  cluster_is connected
  quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set agent.apply.enabled=false --set server.gitWriteback.enabled=false --wait --timeout 4m
  expect "an older Kubernetes, off again: agent may not resize pods in shop" "$(allowed agent patch pods/resize. shop)" false
  quiet kubectl delete namespace shop checkout
else
  invalid "a server where nobody can sign in" "agent.apply.enabled needs server.auth.enabled=true" "${apply[@]}" --set server.auth.enabled=false
  for namespace in shop checkout; do quiet kubectl create namespace "$namespace"; done
  expect "off: agent may not resize pods in shop" "$(allowed agent patch pods/resize. shop)" false
  sign_in_with "${apply[@]}"
  expect "on: the admission policy and its binding" "$(policies)" 2
  for namespace in shop checkout; do expect "on: agent may resize pods in $namespace" "$(allowed agent patch pods/resize. "$namespace")" true; done
  expect "on: agent may not resize pods in apps" "$(allowed agent patch pods/resize. apps)" false
  expect "on: agent may not patch pods in shop" "$(allowed agent patch pods. shop)" false
  expect "on: agent may not patch Deployments in shop" "$(allowed agent patch deployments.apps shop)" false
  expect "on: agent may not list nodes" "$(allowed agent list nodes.)" false
  expect "on: agent may not change the policy" "$(allowed agent update mutatingadmissionpolicies.admissionregistration.k8s.io)" false
  accepted() { # <0 or 1>, whether the agent finds the policy as its own version needs it
    for _ in $(seq 60); do
      pod=$(kubectl get pods -n "$ns" -l app.kubernetes.io/name=sartor-agent --field-selector status.phase=Running -o 'jsonpath={.items[0].metadata.name}')
      found=$(kubectl get --raw "/api/v1/namespaces/$ns/pods/$pod:8080/proxy/metrics" 2>/dev/null | sed -n 's/^sartor_agent_apply_policy_installed //p' || true)
      [ "$found" != "$1" ] || break
      sleep 2
    done
    echo "$found"
  }
  expect "on: the agent accepts the policy" "$(accepted 1)" 1
  sign_in_with "${apply[@]}" --set 'agent.apply.namespaces={shop}' --set agent.apply.readNodes=true
  expect "one namespace: the agent accepts the policy" "$(accepted 1)" 1
  expect "one namespace: agent may not resize pods in checkout" "$(allowed agent patch pods/resize. checkout)" false
  expect "one namespace: agent may list nodes" "$(allowed agent list nodes.)" true
  # An upgrade doesn't have to repair an edited object, but it creates a deleted one again.
  quiet kubectl patch mutatingadmissionpolicybinding sartor-applied-resources --type json \
    -p '[{"op": "add", "path": "/spec/matchResources/namespaceSelector/matchExpressions/0/values/-", "value": "apps"}]'
  expect "an edited binding: the agent refuses it" "$(accepted 0)" 0
  quiet kubectl delete mutatingadmissionpolicy,mutatingadmissionpolicybinding sartor-applied-resources
  quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --wait --timeout 4m
  expect "after deleting both and an upgrade: the agent accepts the policy" "$(accepted 1)" 1
  # As in "Turning changes without Git off" in the README. There is no token of a Git provider here.
  invalid "turning it off and leaving server.gitWriteback on" "set server.gitWriteback.enabled=false too" --set agent.apply.enabled=false
  expect "refused: the admission policy and its binding" "$(policies)" 2
  expect "refused: agent may still resize pods in shop" "$(allowed agent patch pods/resize. shop)" true
  quiet helm upgrade sartor "$CHART" -n "$ns" --reuse-values --set agent.apply.enabled=false --set server.gitWriteback.enabled=false --wait --timeout 4m
  expect "off again: no admission policy" "$(policies)" 0
  expect "off again: agent may not resize pods in shop" "$(allowed agent patch pods/resize. shop)" false
  expect "off again: agent may not list nodes" "$(allowed agent list nodes.)" false
  cluster_is connected
  quiet kubectl delete namespace shop checkout
fi

step "without access to the cluster, as with Argo CD: a Job creates the Secrets"
quiet helm uninstall sartor -n "$ns" --wait
secrets=(sartor-postgresql sartor-encryption-key sartor-agent-ca)
apply_prepare() {
  quiet kubectl delete job/sartor-prepare job/sartor-prepare-ui -n "$ns" --ignore-not-found
  KUBECONFIG=/dev/null helm template sartor "$CHART" -n "$ns" "${start[@]}" -s templates/server/prepare.yaml 2>/dev/null | quiet kubectl apply -n "$ns" -f -
}
prepare() { # <state of the Job>
  apply_prepare
  quiet kubectl wait job/sartor-prepare -n "$ns" --for="condition=$1" --timeout=120s
}
values() { kubectl get secret "${secrets[@]}" -n "$ns" -o json | jq -cS '[.items[] | {(.metadata.name): .data}]' | sha256sum; }
quiet kubectl delete pvc/sartor-postgresql "${secrets[@]/#/secret/}" -n "$ns"
prepare Complete
before=$(values)
prepare Complete
expect "the Secrets after another run" "$(values)" "$before"
with_images=("${start[@]}")
start+=("${sign_in[@]}" --set server.auth.existingSecret=missing)
prepare Failed
grep -q '^Error: ' <<<"$(kubectl logs -n "$ns" job/sartor-prepare -c check-sign-in)"
echo "ok   a missing Secret for sign-in stops the Job with a reason"
# The other Job has a lower weight, so sartor-prepare only starts after it. Here nothing waits for that.
start+=(--set server.auth.caSecret=missing)
apply_prepare
quiet kubectl wait job/sartor-prepare-ui -n "$ns" --for=condition=Failed --timeout=120s
grep -q "there is no Secret missing with the key ca.crt" <<<"$(kubectl logs -n "$ns" job/sartor-prepare-ui)"
expect "a missing caSecret stops the other Job, which has no token" "$(kubectl get job sartor-prepare-ui -n "$ns" -o 'jsonpath={.spec.template.spec.automountServiceAccountToken}')" false
start=("${with_images[@]}")
quiet kubectl delete secret/sartor-encryption-key -n "$ns"
prepare Failed
grep -q "with the encryption key is gone" <<<"$(kubectl logs -n "$ns" job/sartor-prepare -c secrets 2>/dev/null)"
expect "no new key for a lost one" "$(kubectl get secret sartor-encryption-key -n "$ns" --ignore-not-found -o name)" ""
KUBECONFIG=/dev/null helm template sartor "$CHART" -n "$ns" "${start[@]}" -s templates/server/prepare.yaml 2>/dev/null | quiet kubectl delete -n "$ns" --ignore-not-found -f -
quiet kubectl create secret generic sartor-encryption-key -n "$ns" --from-literal=key=x
fi

if part sign-in-failures; then
step "sign-in: turning it off or on fails, and the values from before work again"
new_namespace
quiet kubectl create secret generic sign-in -n "$ns" --from-literal=main-client-secret=x --from-literal=cookie-key="$cookie" --from-literal=recovery-key="$recovery"
sign_in_with "${ui[@]}"
sign_in_with "${sign_in[@]}"
fails "turning it off" "${ui[@]}"
expect "people can still sign in" "$(browser /auth/session | grep -c '"enabled": *true')/$(usable)" 1/0
fails "turning it off again" "${ui[@]}"
sign_in_with "${sign_in[@]}"
# Helm leaves the Role and the ServiceAccount of the failed upgrade behind, but no Job uses them.
signed_out "on again"
expect "on again: a client without a key" "$(without_credentials)" 1
quiet kubectl create job late -n "$ns" --from=cronjob/sartor-ui-key
quiet kubectl wait job/late -n "$ns" --for=condition=Complete --timeout=120s
quiet kubectl delete job/late -n "$ns"
expect "usable keys after the CronJob" "$(usable)" 0
sign_in_with "${ui[@]}"
expect "off: the UI has a key" "$(usable)/$(ui_answers)" 1/true
fails "turning it on" "${sign_in[@]}"
old=$(kubectl get pods -n "$ns" -l app.kubernetes.io/name=sartor-ui -o json |
  jq -r '.items[] | select(any(.status.conditions[]; .type == "Ready" and .status == "True")) | .metadata.name')
quiet kubectl delete "pod/$old" -n "$ns"
quiet kubectl wait deploy/sartor-ui -n "$ns" --for=condition=Available --timeout=60s
expect "the UI from before restarts with its key" "$(usable)" 1
sign_in_with "${ui[@]}"
expect "off again: the UI has a key" "$(usable)/$(ui_answers)" 1/true
fails "turning it on again" "${sign_in[@]}"
quiet helm rollback sartor "$(($(revision) - 1))" -n "$ns" --wait --timeout 4m
expect "a rollback: the UI has a key" "$(usable)/$(ui_answers)" 1/true
sign_in_with "${sign_in[@]}"
signed_out "on after all"
no_rights_left "on after all"
sign_in_with "${ui[@]}"
quiet helm uninstall sartor -n "$ns" --wait
sign_in_with "${sign_in[@]}"
signed_out "a new install with the old database"
fi

quiet kubectl delete service/metrics -n apps --ignore-not-found
quiet kubectl delete secret/integrations secret/sign-in secret/sartor-postgresql secret/sartor-encryption-key secret/sartor-agent-ca secret/sartor-agent-identity -n "$ns" --ignore-not-found
reset
echo "     took $((SECONDS - section)) s"
echo
echo "All checks passed."
