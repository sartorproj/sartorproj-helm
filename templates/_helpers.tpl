{{/*
Expand the name of the chart.
*/}}
{{- define "sartor.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "sartor.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "sartor.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Namespace to deploy into.
*/}}
{{- define "sartor.namespace" -}}
{{- default .Release.Namespace .Values.namespaceOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Per-component resource names.
*/}}
{{- define "sartor.controller.fullname" -}}
{{- printf "%s-controller" (include "sartor.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "sartor.server.fullname" -}}
{{- printf "%s-server" (include "sartor.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "sartor.ui.fullname" -}}
{{- printf "%s-ui" (include "sartor.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "sartor.labels" -}}
helm.sh/chart: {{ include "sartor.chart" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: sartor
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
{{- end }}

{{/*
Component labels: include with (dict "ctx" $ "component" "controller")
*/}}
{{- define "sartor.componentLabels" -}}
{{ include "sartor.labels" .ctx }}
{{ include "sartor.selectorLabels" . }}
app.kubernetes.io/component: {{ .component }}
{{- end }}

{{- define "sartor.selectorLabels" -}}
app.kubernetes.io/name: sartor-{{ .component }}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
{{- end }}

{{- define "sartor.controller.labels" -}}
{{ include "sartor.componentLabels" (dict "ctx" . "component" "controller") }}
{{- end }}

{{- define "sartor.controller.selectorLabels" -}}
{{ include "sartor.selectorLabels" (dict "ctx" . "component" "controller") }}
{{- end }}

{{- define "sartor.server.labels" -}}
{{ include "sartor.componentLabels" (dict "ctx" . "component" "server") }}
{{- end }}

{{- define "sartor.server.selectorLabels" -}}
{{ include "sartor.selectorLabels" (dict "ctx" . "component" "server") }}
{{- end }}

{{- define "sartor.ui.labels" -}}
{{ include "sartor.componentLabels" (dict "ctx" . "component" "ui") }}
{{- end }}

{{- define "sartor.ui.selectorLabels" -}}
{{ include "sartor.selectorLabels" (dict "ctx" . "component" "ui") }}
{{- end }}

{{/*
Image reference: include with (dict "image" .Values.controller.image "ctx" $)
Renders repo:tag, repo@digest or repo:tag@digest.
*/}}
{{- define "sartor.image" -}}
{{- $tag := default .ctx.Chart.AppVersion .image.tag | toString }}
{{- if .image.digest }}
{{- if $tag }}
{{- printf "%s:%s@%s" .image.repository $tag .image.digest }}
{{- else }}
{{- printf "%s@%s" .image.repository .image.digest }}
{{- end }}
{{- else }}
{{- printf "%s:%s" .image.repository $tag }}
{{- end }}
{{- end }}

{{/*
Service account names
*/}}
{{- define "sartor.controller.serviceAccountName" -}}
{{- if .Values.controller.serviceAccount.create }}
{{- default (include "sartor.controller.fullname" .) .Values.controller.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.controller.serviceAccount.name }}
{{- end }}
{{- end }}

{{- define "sartor.server.serviceAccountName" -}}
{{- if .Values.server.serviceAccount.create }}
{{- default (include "sartor.server.fullname" .) .Values.server.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.server.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
UI upstream and API key Secret. nginx's runtime resolver skips search domains,
so the default upstream is the fully qualified server Service.
*/}}
{{- define "sartor.ui.apiUrl" -}}
{{- .Values.ui.apiUrl | default (printf "http://%s.%s.svc.%s:%d" (include "sartor.server.fullname" .) (include "sartor.namespace" .) .Values.clusterDomain (int .Values.server.service.port)) }}
{{- end }}

{{- define "sartor.ui.apiKeySecretName" -}}
{{- if .Values.ui.apiKey.existingSecret }}
{{- .Values.ui.apiKey.existingSecret }}
{{- else if .Values.ui.apiKey.value }}
{{- printf "%s-api-key" (include "sartor.ui.fullname" .) }}
{{- end }}
{{- end }}

{{- define "sartor.ui.apiKeySecretKey" -}}
{{- if .Values.ui.apiKey.existingSecret }}
{{- .Values.ui.apiKey.existingSecretKey }}
{{- else }}
{{- "api-key" }}
{{- end }}
{{- end }}

{{/*
Controller arguments. Safety flags are always passed explicitly so the
rendered manifest documents what the controller is allowed to do. Flags newer
than the default image are only passed when their value is set, because an
older controller exits on an unknown flag.
*/}}
{{- define "sartor.controller.args" -}}
{{- $c := .Values.controller -}}
- --leader-elect={{ $c.leaderElection.enabled }}
- --health-probe-bind-address=:{{ $c.health.port }}
{{- if $c.metrics.enabled }}
- --metrics-bind-address=:{{ $c.metrics.port }}
- --metrics-secure={{ $c.metrics.secure }}
{{- else }}
- --metrics-bind-address=0
{{- end }}
- --enable-oom-patching={{ $c.oomPatching.enabled }}
- --enable-git-writeback={{ $c.gitWriteback.enabled }}
{{- if kindIs "bool" $c.gitWriteback.trackPullRequests }}
- --track-pull-requests={{ $c.gitWriteback.trackPullRequests }}
{{- end }}
{{- with $c.gitWriteback.prCheckInterval }}
- --pr-check-interval={{ . }}
{{- end }}
- --analysis-interval={{ $c.analysisInterval }}
{{- include "sartor.targetKinds.args" . }}
{{- with $c.extraArgs }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/*
Server arguments. The discovery flags are only passed when discovery is on,
because an older server exits on an unknown flag.
*/}}
{{- define "sartor.server.args" -}}
{{- $s := .Values.server -}}
{{- $d := $s.autoDiscover | default dict -}}
- --addr=:8080
- --enable-cors={{ $s.cors }}
- --api-key-secret-name={{ $s.apiKeySecretName | default "" }}
- --api-key-secret-namespace={{ include "sartor.namespace" . }}
{{- if $d.enabled }}
- --auto-discover=true
{{- with $d.interval }}
- --auto-discover-interval={{ . }}
{{- end }}
{{- with $d.namespaces }}
- --auto-discover-namespaces={{ join "," . }}
{{- end }}
{{- with $d.cluster }}
- --auto-discover-cluster={{ . }}
{{- end }}
{{- end }}
{{- include "sartor.targetKinds.args" . }}
{{- with $s.extraArgs }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{- define "sartor.atelier.name" -}}
{{- .Values.atelier.name | default "default" }}
{{- end }}

{{/*
Atelier spec from the values. Sartor reads credential Secrets only from its own
namespace, so a secretRef gets that namespace and no other is accepted.
*/}}
{{- define "sartor.atelier.spec" -}}
{{- $ns := include "sartor.namespace" . }}
{{- $spec := deepCopy .Values.atelier.spec }}
{{- $credentials := dict "prometheus" $spec.prometheus "metricsSource.clickhouse" ($spec.metricsSource).clickhouse "gitProvider" $spec.gitProvider "argocd" $spec.argocd }}
{{- range $path, $config := $credentials }}
{{- with ($config).secretRef }}
{{- if ne (.namespace | default $ns) $ns }}
{{- fail (printf "atelier.spec.%s.secretRef.namespace must be empty or %q: Sartor reads Secrets only in its own namespace" $path $ns) }}
{{- end }}
{{- $_ := set . "namespace" $ns }}
{{- end }}
{{- end }}
{{- toYaml $spec }}
{{- end }}

{{/*
Name of a flag in extraArgs, without dashes and value.
*/}}
{{- define "sartor.flagName" -}}
{{- . | toString | trimPrefix "-" | trimPrefix "-" | splitList "=" | first }}
{{- end }}

{{/*
"true" when an image is a release up to version "last", else empty: include with
(dict "image" .Values.server.image "ctx" $ "last" "0.3.0").
Only release tags are compared. Other tags and digests may hold any version.
*/}}
{{- define "sartor.isOldImage" -}}
{{- $tag := default .ctx.Chart.AppVersion .image.tag | toString }}
{{- if and (not .image.digest) (regexMatch "^v?[0-9]+\\.[0-9]+\\.[0-9]+$" $tag) (semverCompare (printf "<=%s" .last) $tag) }}
{{- true }}
{{- end }}
{{- end }}

{{/*
Fail when an image is a release without the features that values ask for: include
with the values for sartor.isOldImage, and "feature" (what is set), "component"
and "effect" (what the image does). "last" defaults to 0.3.0.
*/}}
{{- define "sartor.requireNewerImage" -}}
{{- $last := .last | default "0.3.0" }}
{{- if include "sartor.isOldImage" (dict "image" .image "ctx" .ctx "last" $last) }}
{{- fail (printf "%s needs an image newer than %s, but %s:%s %s. Set %s.image.tag to a newer version or remove the setting" .feature $last .image.repository (default .ctx.Chart.AppVersion .image.tag | toString) .effect .component) }}
{{- end }}
{{- end }}

{{/*
The last sartor release that doesn't know target kinds.
*/}}
{{- define "sartor.targetKinds.lastWithout" -}}0.4.0{{- end }}

{{/*
What targetKinds means, as JSON:
  config     the file for --target-kinds-config; empty when nothing differs from the defaults
  resources  the resources to read, by API group
Like in sartor, a definition replaces that of a preset for the same kind.
Everything that can go wrong in the values and that the schema can't express fails here.
*/}}
{{- define "sartor.targetKinds" -}}
{{- $values := .Values.targetKinds | default dict }}
{{- $switches := $values.presets | default dict }}
{{- $definitions := $values.definitions | default list }}
{{- $config := dict }}
{{- $kinds := dict }}
{{- $names := list }}
{{- $disabled := dict }}
{{- range $path, $_ := .Files.Glob "files/target-kinds/*.yaml" }}
{{- $preset := $.Files.Get $path | fromYaml }}
{{- $names = append $names $preset.name }}
{{- if get (get $switches $preset.name | default dict) "enabled" | toString | eq "false" }}
{{- $_ := set $disabled $preset.name (dict "enabled" false) }}
{{- else }}
{{- range $preset.kinds }}
{{- $_ := set $kinds (printf "%s.%s" .kind .group) . }}
{{- end }}
{{- range $preset.intermediates }}
{{- $_ := set $kinds (printf "intermediate %s.%s" .kind .group) . }}
{{- end }}
{{- end }}
{{- end }}
{{- range $name, $_ := $switches }}
{{- if not (has $name $names) }}
{{- fail (printf "targetKinds.presets.%s: there is no such preset; the presets are %s" $name (join ", " $names)) }}
{{- end }}
{{- end }}
{{- $defined := dict }}
{{- range $i, $definition := $definitions }}
{{- $field := printf "targetKinds.definitions[%d]" $i }}
{{- $here := dict }}
{{- range concat $definition.kinds ($definition.intermediates | default list) }}
{{- $group := .group | default "" }}
{{- $kind := printf "%s.%s" .kind $group | trimSuffix "." }}
{{- if and (eq $group "apps") (has .kind (list "Deployment" "StatefulSet" "DaemonSet")) }}
{{- fail (printf "%s: %s is built in and can't be defined" $field $kind) }}
{{- end }}
{{- if and (not $group) (eq .resource "secrets") }}
{{- fail (printf "%s: Secrets can't be a target kind, because Sartor would get access to all of them" $field) }}
{{- end }}
{{- if hasKey $here $kind }}
{{- fail (printf "%s: %s is defined twice" $field $kind) }}
{{- end }}
{{- $_ := set $here $kind true }}
{{- end }}
{{- range $definition.intermediates }}
{{- $_ := set $kinds (printf "intermediate %s.%s" .kind (.group | default "")) . }}
{{- end }}
{{- range $definition.kinds }}
{{- $kind := printf "%s.%s" .kind (.group | default "") | trimSuffix "." }}
{{- $_ := set $kinds (printf "%s.%s" .kind (.group | default "")) . }}
{{- if hasKey $defined $kind }}
{{- fail (printf "%s: %s is already defined in targetKinds.definitions[%d]" $field $kind (get $defined $kind | int)) }}
{{- end }}
{{- $_ := set $defined $kind $i }}
{{- end }}
{{- end }}
{{- with $disabled }}
{{- $_ := set $config "presets" . }}
{{- end }}
{{- with $definitions }}
{{- $_ := set $config "definitions" . }}
{{- end }}
{{- $resources := dict }}
{{- range $kinds }}
{{- $group := .group | default "" }}
{{- $_ := set $resources $group (append (get $resources $group | default list) .resource | uniq | sortAlpha) }}
{{- end }}
{{- dict "config" $config "resources" $resources | toJson }}
{{- end }}

{{/*
RBAC rules to read the target kinds: include with
(dict "ctx" $ "image" .Values.controller.image "verbs" (list "get" "list")).
Empty for a release that doesn't know them.
*/}}
{{- define "sartor.targetKinds.rules" -}}
{{- if not (include "sartor.isOldImage" (dict "image" .image "ctx" .ctx "last" (include "sartor.targetKinds.lastWithout" .))) }}
{{- $verbs := .verbs }}
{{- range $group, $resources := (include "sartor.targetKinds" .ctx | fromJson).resources }}
- apiGroups: [{{ $group | quote }}]
  resources: {{ $resources | toJson }}
  verbs: {{ $verbs | toJson }}
{{- end }}
{{- end }}
{{- end }}

{{- define "sartor.targetKinds.configMapName" -}}
{{- printf "%s-target-kinds" (include "sartor.fullname" . | trunc 50 | trimSuffix "-") }}
{{- end }}

{{/*
Contents of the file for --target-kinds-config. Empty when it isn't needed, and
then the Deployments don't change at all.
*/}}
{{- define "sartor.targetKinds.config" -}}
{{- with (include "sartor.targetKinds" . | fromJson).config }}
{{- toYaml . }}
{{- end }}
{{- end }}

{{- define "sartor.targetKinds.args" -}}
{{- if include "sartor.targetKinds.config" . }}
- --target-kinds-config=/etc/sartor/target-kinds/config.yaml
{{- end }}
{{- end }}

{{/*
Validate value combinations that the schema cannot express.
*/}}
{{- define "sartor.validate" -}}
{{- if and (gt (int .Values.controller.replicaCount) 1) (not .Values.controller.leaderElection.enabled) }}
{{- fail "controller.replicaCount > 1 requires controller.leaderElection.enabled=true" }}
{{- end }}
{{- if and .Values.ui.enabled (not .Values.server.enabled) (not .Values.ui.apiUrl) }}
{{- fail "ui.enabled=true requires server.enabled=true (or an explicit ui.apiUrl)" }}
{{- end }}
{{- if and .Values.ui.apiKey.existingSecret .Values.ui.apiKey.value }}
{{- fail "set only one of ui.apiKey.existingSecret and ui.apiKey.value" }}
{{- end }}
{{- $managed := list "leader-elect" "health-probe-bind-address" "metrics-bind-address" "metrics-secure" "enable-oom-patching" "enable-git-writeback" "analysis-interval" "target-kinds-config" }}
{{- /* The values of these flags are newer than the flags, so extraArgs may set them as long as the value doesn't. */}}
{{- if kindIs "bool" .Values.controller.gitWriteback.trackPullRequests }}
{{- $managed = append $managed "track-pull-requests" }}
{{- end }}
{{- if .Values.controller.gitWriteback.prCheckInterval }}
{{- $managed = append $managed "pr-check-interval" }}
{{- end }}
{{- range .Values.controller.extraArgs }}
{{- $flagName := include "sartor.flagName" . }}
{{- if has $flagName $managed }}
{{- fail (printf "controller.extraArgs must not set --%s; use the dedicated chart value instead" $flagName) }}
{{- end }}
{{- end }}
{{- range .Values.server.extraArgs }}
{{- if eq (include "sartor.flagName" .) "target-kinds-config" }}
{{- fail "server.extraArgs must not set --target-kinds-config; use targetKinds instead" }}
{{- end }}
{{- end }}
{{- if include "sartor.targetKinds.config" . }}
{{- $last := include "sartor.targetKinds.lastWithout" . }}
{{- range $component, $config := dict "controller" .Values.controller "server" .Values.server }}
{{- if $config.enabled }}
{{- include "sartor.requireNewerImage" (dict "image" $config.image "ctx" $ "component" $component "last" $last "effect" "exits on the unknown flag" "feature" "targetKinds") }}
{{- end }}
{{- end }}
{{- end }}
{{- $discover := .Values.server.autoDiscover | default dict }}
{{- $atelier := .Values.atelier | default dict }}
{{- if and $atelier.create (not $atelier.spec) }}
{{- fail "atelier.create=true requires atelier.spec" }}
{{- end }}
{{- if $discover.enabled }}
{{- if not .Values.server.enabled }}
{{- fail "server.autoDiscover.enabled=true requires server.enabled=true" }}
{{- end }}
{{- range .Values.server.extraArgs }}
{{- $flagName := include "sartor.flagName" . }}
{{- if hasPrefix "auto-discover" $flagName }}
{{- fail (printf "server.extraArgs must not set --%s; use server.autoDiscover instead" $flagName) }}
{{- end }}
{{- end }}
{{- if $atelier.create }}
{{- $labelPath := "prometheus.clusterLabel" }}
{{- $label := ($atelier.spec.prometheus).clusterLabel }}
{{- if eq (($atelier.spec.metricsSource).type | default "prometheus") "clickhouse" }}
{{- $labelPath = "metricsSource.clickhouse.clusterAttribute" }}
{{- $label = (($atelier.spec.metricsSource).clickhouse).clusterAttribute }}
{{- end }}
{{- if and $label (not $discover.cluster) }}
{{- fail (printf "atelier.spec.%s is set, so server.autoDiscover needs server.autoDiscover.cluster, the value of %q for this cluster" $labelPath $label) }}
{{- end }}
{{- if and $discover.cluster (not $label) }}
{{- fail (printf "server.autoDiscover.cluster needs atelier.spec.%s, which names the label that holds it" $labelPath) }}
{{- end }}
{{- end }}
{{- end }}
{{- if .Values.controller.enabled }}
{{- $require := dict "image" .Values.controller.image "ctx" $ "component" "controller" "effect" "exits on the unknown flag" }}
{{- if kindIs "bool" .Values.controller.gitWriteback.trackPullRequests }}
{{- include "sartor.requireNewerImage" (merge (dict "feature" "controller.gitWriteback.trackPullRequests") $require) }}
{{- end }}
{{- if .Values.controller.gitWriteback.prCheckInterval }}
{{- include "sartor.requireNewerImage" (merge (dict "feature" "controller.gitWriteback.prCheckInterval") $require) }}
{{- end }}
{{- end }}
{{- if $discover.enabled }}
{{- include "sartor.requireNewerImage" (dict "image" .Values.server.image "ctx" $ "component" "server" "effect" "exits on the unknown flag" "feature" "server.autoDiscover") }}
{{- end }}
{{- if $atelier.create }}
{{- range $component, $config := dict "controller" .Values.controller "server" .Values.server }}
{{- if $config.enabled }}
{{- $require := dict "image" $config.image "ctx" $ "component" $component "effect" "ignores it" }}
{{- if eq (($atelier.spec.metricsSource).type | default "prometheus") "clickhouse" }}
{{- include "sartor.requireNewerImage" (merge (dict "feature" "atelier.spec.metricsSource") $require) }}
{{- end }}
{{- if $atelier.spec.pricing }}
{{- include "sartor.requireNewerImage" (merge (dict "feature" "atelier.spec.pricing") $require) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- $m := .Values.controller.metrics }}
{{- if and $m.serviceMonitor.enabled (not (and .Values.controller.enabled $m.enabled)) }}
{{- fail "controller.metrics.serviceMonitor requires controller.enabled=true and controller.metrics.enabled=true" }}
{{- end }}
{{- end }}
