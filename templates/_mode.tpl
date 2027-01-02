{{/*
The mode, with "controller" for an empty one. It also stops when the default
values are missing, because every template asks for the mode first. An upgrade
from an older chart with --reuse-values leaves them out.
*/}}
{{- define "sartor.mode" -}}
{{- $mode := .Values.mode | default "controller" }}
{{- if and (ne $mode "controller") (not (and .Values.postgresql .Values.externalDatabase .Values.cluster (.Values.agent).server .Values.server.agents .Values.server.webhooks .Values.server.analysisInterval)) }}
{{- fail (printf "mode=%s needs the default values of this chart, which --reuse-values leaves out. Use --reset-then-reuse-values instead (Helm 3.14 or later), or pass your values with -f" $mode) }}
{{- end }}
{{- $mode }}
{{- end }}

{{/*
What runs in this mode: "true" or empty.
*/}}
{{- define "sartor.withDatabase" -}}
{{- if has (include "sartor.mode" .) (list "all-in-one" "server") }}true{{ end }}
{{- end }}

{{- define "sartor.controllerEnabled" -}}
{{- if and .Values.controller.enabled (eq (include "sartor.mode" .) "controller") }}true{{ end }}
{{- end }}

{{- define "sartor.serverEnabled" -}}
{{- if or (include "sartor.withDatabase" .) (and .Values.server.enabled (eq (include "sartor.mode" .) "controller")) }}true{{ end }}
{{- end }}

{{- define "sartor.agentEnabled" -}}
{{- if has (include "sartor.mode" .) (list "all-in-one" "agent") }}true{{ end }}
{{- end }}

{{/*
The components of sartor that run and read targetKinds, as a JSON list.
*/}}
{{- define "sartor.running" -}}
{{- $running := list }}
{{- if include "sartor.agentEnabled" . }}{{ $running = append $running "agent" }}{{ end }}
{{- if include "sartor.controllerEnabled" . }}{{ $running = append $running "controller" }}{{ end }}
{{- if include "sartor.serverEnabled" . }}{{ $running = append $running "server" }}{{ end }}
{{- $running | toJson }}
{{- end }}

{{/*
"true" when the chart runs PostgreSQL itself, else empty.
*/}}
{{- define "sartor.postgresql.enabled" -}}
{{- if and (include "sartor.withDatabase" .) .Values.postgresql.enabled }}true{{ end }}
{{- end }}

{{- define "sartor.postgresql.fullname" -}}
{{- printf "%s-postgresql" (include "sartor.fullname" . | trunc 52 | trimSuffix "-") }}
{{- end }}

{{- define "sartor.postgresql.labels" -}}
{{ include "sartor.componentLabels" (dict "ctx" . "component" "postgresql") }}
{{- end }}

{{- define "sartor.postgresql.selectorLabels" -}}
{{ include "sartor.selectorLabels" (dict "ctx" . "component" "postgresql") }}
{{- end }}

{{- define "sartor.postgresql.secretName" -}}
{{- .Values.postgresql.auth.existingSecret | default (include "sartor.postgresql.fullname" .) }}
{{- end }}

{{- define "sartor.postgresql.secretKey" -}}
{{- if .Values.postgresql.auth.existingSecret }}{{ .Values.postgresql.auth.existingSecretKey }}{{ else }}password{{ end }}
{{- end }}

{{- define "sartor.postgresql.backupName" -}}
{{- printf "%s-backup" (include "sartor.postgresql.fullname" . | trunc 45 | trimSuffix "-") }}
{{- end }}

{{/*
Password for the Secret of the chart, in base64: the one the cluster has, or a
new one for a new database. It fails when there is a volume already, because a
new one would lock Sartor out of its database. Without access to the cluster, a
Job does the same instead.
*/}}
{{- define "sartor.postgresql.password" -}}
{{- $ns := include "sartor.namespace" . }}
{{- $name := include "sartor.postgresql.fullname" . }}
{{- $live := (lookup "v1" "Secret" $ns $name).data | default dict }}
{{- if $live.password }}
{{- $live.password }}
{{- else if lookup "v1" "PersistentVolumeClaim" $ns $name }}
{{- fail (printf "the volume %s/%s has a database, but the Secret %s with its password is gone. Create the Secret again with the old password in the key \"password\" and set postgresql.auth.existingSecret to its name. See \"A lost or changed password\" in the README" $ns $name $name) }}
{{- else }}
{{- randAlphaNum 32 | b64enc }}
{{- end }}
{{- end }}

{{/*
Environment of the server for its database. PGPASSWORD and not a password in
the URL, where special characters would have to be encoded.
*/}}
{{- define "sartor.database.env" -}}
{{- if include "sartor.postgresql.enabled" . }}
- name: SARTOR_DATABASE_URL
  value: postgres://sartor@{{ include "sartor.postgresql.fullname" . }}.{{ include "sartor.namespace" . }}.svc:5432/sartor?sslmode=disable
- name: PGPASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "sartor.postgresql.secretName" . }}
      key: {{ include "sartor.postgresql.secretKey" . }}
{{- else if include "sartor.withDatabase" . }}
- name: SARTOR_DATABASE_URL
  valueFrom:
    secretKeyRef:
      name: {{ .Values.externalDatabase.existingSecret }}
      key: {{ .Values.externalDatabase.existingSecretKey }}
{{- if .Values.externalDatabase.caSecret }}
- name: PGSSLROOTCERT
  value: /etc/sartor/database/ca.crt
{{- end }}
{{- end }}
{{- end }}

{{- define "sartor.agent.fullname" -}}
{{- printf "%s-agent" (include "sartor.fullname" . | trunc 54 | trimSuffix "-") }}
{{- end }}

{{- define "sartor.agent.labels" -}}
{{ include "sartor.componentLabels" (dict "ctx" . "component" "agent") }}
{{- end }}

{{- define "sartor.agent.selectorLabels" -}}
{{ include "sartor.selectorLabels" (dict "ctx" . "component" "agent") }}
{{- end }}

{{- define "sartor.agent.serviceAccountName" -}}
{{- if .Values.agent.serviceAccount.create }}
{{- default (include "sartor.agent.fullname" .) .Values.agent.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.agent.serviceAccount.name }}
{{- end }}
{{- end }}

{{- define "sartor.agent.tokenSecretName" -}}
{{- .Values.agent.tokenSecret | default (printf "%s-token" (include "sartor.agent.fullname" .)) }}
{{- end }}

{{- define "sartor.agent.clickhouseConfigMapName" -}}
{{- printf "%s-clickhouse" (include "sartor.agent.fullname" . | trunc 52 | trimSuffix "-") }}
{{- end }}

{{/*
Where agents connect directly, and the authority for their certificates.
*/}}
{{- define "sartor.agents.serviceName" -}}
{{- printf "%s-server-agents" (include "sartor.fullname" . | trunc 49 | trimSuffix "-") }}
{{- end }}

{{- define "sartor.agents.caSecretName" -}}
{{- .Values.server.agents.caSecret | default (printf "%s-agent-ca" (include "sartor.fullname" . | trunc 54 | trimSuffix "-")) }}
{{- end }}

{{- define "sartor.encryptionKey.secretName" -}}
{{- .Values.server.webhooks.encryptionKey.existingSecret | default (printf "%s-encryption-key" (include "sartor.fullname" . | trunc 48 | trimSuffix "-")) }}
{{- end }}

{{- define "sartor.encryptionKey.secretKey" -}}
{{- if .Values.server.webhooks.encryptionKey.existingSecret }}{{ .Values.server.webhooks.encryptionKey.existingSecretKey }}{{ else }}key{{ end }}
{{- end }}

{{/*
Encryption key for the Secret of the chart: the one the cluster has, or a new
one for a new install. SARTOR_ENCRYPTION_KEY is itself base64, so the data of the
Secret is encoded twice. It fails when there are signs of an earlier install,
because stored webhooks can't be read with a new key: the volume, the generated
authority, or a server that has a key.
*/}}
{{- define "sartor.encryptionKey.value" -}}
{{- $ns := include "sartor.namespace" . }}
{{- $name := include "sartor.encryptionKey.secretName" . }}
{{- $live := (lookup "v1" "Secret" $ns $name).data | default dict }}
{{- if $live.key }}
{{- $live.key }}
{{- else }}
{{- $used := false }}
{{- if include "sartor.postgresql.enabled" . }}
{{- $used = lookup "v1" "PersistentVolumeClaim" $ns (include "sartor.postgresql.fullname" .) }}
{{- end }}
{{- if not .Values.server.agents.caSecret }}
{{- $used = or $used (lookup "v1" "Secret" $ns (include "sartor.agents.caSecretName" .)) }}
{{- end }}
{{- $server := lookup "apps/v1" "Deployment" $ns (include "sartor.server.fullname" .) }}
{{- range ((($server.spec).template).spec).containers }}
{{- range .env }}
{{- if eq .name "SARTOR_ENCRYPTION_KEY" }}{{ $used = true }}{{ end }}
{{- end }}
{{- end }}
{{- if $used }}
{{- fail (printf "the Secret %s/%s with the encryption key of the webhooks is gone, and stored webhooks can't be read with a new one. Create a Secret with the old key in the key \"key\" and set server.webhooks.encryptionKey.existingSecret to its name. See \"The encryption key of webhooks\" in the README" $ns $name) }}
{{- end }}
{{- randBytes 32 | b64enc }}
{{- end }}
{{- end }}

{{- define "sartor.databaseCASecret" -}}
{{- if not .Values.postgresql.enabled }}{{ .Values.externalDatabase.caSecret }}{{ end }}
{{- end }}

{{/*
Jobs that run commands of the server around an install or upgrade, with the
settings of the server's pod. Their permissions only exist while they run.
*/}}
{{- define "sartor.prepare.name" -}}
{{- printf "%s-prepare" (include "sartor.fullname" . | trunc 54 | trimSuffix "-") }}
{{- end }}

{{- define "sartor.setup.name" -}}
{{- printf "%s-setup" (include "sartor.fullname" . | trunc 54 | trimSuffix "-") }}
{{- end }}

{{- define "sartor.hook.metadata" -}}
name: {{ .name }}
namespace: {{ include "sartor.namespace" .ctx }}
labels:
  {{- include "sartor.labels" .ctx | nindent 2 }}
annotations:
  helm.sh/hook: {{ .hook }}
  helm.sh/hook-delete-policy: before-hook-creation,hook-succeeded
  {{- with .weight }}
  helm.sh/hook-weight: {{ . | quote }}
  {{- end }}
{{- end }}

{{/*
include with (dict "ctx" $ "name" "x" "hook" "pre-install" "rules" (list ...))
*/}}
{{- define "sartor.hook.access" }}
{{- $metadata := include "sartor.hook.metadata" (merge (dict "weight" "-1") .) }}
---
apiVersion: v1
kind: ServiceAccount
metadata:
  {{- $metadata | nindent 2 }}
{{- if .ctx.Values.rbac.create }}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  {{- $metadata | nindent 2 }}
rules:
  {{- toYaml .rules | nindent 2 }}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  {{- $metadata | nindent 2 }}
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: {{ .name }}
subjects:
  - kind: ServiceAccount
    name: {{ .name }}
    namespace: {{ include "sartor.namespace" .ctx }}
{{- end }}
{{- end }}

{{- define "sartor.hook.podSpec" -}}
{{- $s := .Values.server -}}
restartPolicy: Never
{{- with .Values.global.imagePullSecrets }}
imagePullSecrets:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $s.podSecurityContext }}
securityContext:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $s.nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $s.affinity }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $s.tolerations }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "sartor.hook.container" -}}
{{- $s := .Values.server -}}
image: {{ include "sartor.image" (dict "image" $s.image "ctx" $) | quote }}
imagePullPolicy: {{ $s.image.pullPolicy }}
terminationMessagePolicy: FallbackToLogsOnError
{{- with $s.resources }}
resources:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $s.securityContext }}
securityContext:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
CPU and memory as in cpu=10m,memory=32Mi.
*/}}
{{- define "sartor.agent.amounts" -}}
{{- $amounts := list }}
{{- range $resource, $amount := . }}
{{- if not (kindIs "invalid" $amount) }}{{ $amounts = append $amounts (printf "%s=%v" $resource $amount) }}{{ end }}
{{- end }}
{{- join "," $amounts }}
{{- end }}

{{/*
What agent.apply needs. The agent and the server check it themselves too.
*/}}
{{- define "sartor.agent.validateApply" -}}
{{- $apply := .Values.agent.apply }}
{{- if not $apply.namespaces }}
{{- fail "agent.apply.enabled needs agent.apply.namespaces, the namespaces in which the agent may change pods. See \"Changes without Git\" in the README" }}
{{- end }}
{{- range $apply.namespaces }}
{{- if or (hasPrefix "kube-" .) (eq . (include "sartor.namespace" $)) }}
{{- fail (printf "agent.apply.namespaces must not have %s: the agent never changes pods in kube-* or in its own namespace" .) }}
{{- end }}
{{- end }}
{{- if include "sartor.withDatabase" . }}
{{- if not (include "sartor.signIn" .) }}
{{- fail "agent.apply.enabled needs server.auth.enabled=true: only people who sign in can approve, undo and stop changes. See \"Sign-in\" in the README" }}
{{- end }}
{{- if not (.Values.server.gitWriteback).enabled }}
{{- fail "agent.apply.enabled needs server.gitWriteback.enabled=true, which lets the server make changes at all, also those without Git" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Whether the cluster has MutatingAdmissionPolicy in v1. A cluster lists its kinds, so that counts. Without a cluster Helm
knows no kinds, and only the version is left: the API is on by default from 1.36.
*/}}
{{- define "sartor.agent.policyForNewPods" -}}
{{- if .Capabilities.APIVersions.Has "v1/Pod" }}
{{- if .Capabilities.APIVersions.Has "admissionregistration.k8s.io/v1/MutatingAdmissionPolicy" }}true{{ end }}
{{- else if semverCompare ">=1.36.0-0" .Capabilities.KubeVersion.Version }}true
{{- end }}
{{- end }}

{{- define "sartor.agent.args" -}}
{{- $a := .Values.agent -}}
{{- if eq (include "sartor.mode" .) "agent" }}
- --server={{ join "," $a.server.addresses }}
{{- else }}
- --server=grpcs://{{ include "sartor.agents.serviceName" . }}.{{ include "sartor.namespace" . }}.svc:{{ .Values.server.agents.service.port }}
{{- end }}
{{- with $a.server.caHash }}
- --server-ca-hash={{ . }}
{{- end }}
- --identity-secret={{ include "sartor.agent.fullname" . }}-identity
{{- if $a.server.tlsCASecret }}
- --server-ca-file=/etc/sartor/server-tls/ca.crt
{{- end }}
{{- $prometheus := include "sartor.agent.prometheus" . | fromJson }}
{{- with $prometheus.url }}
- --prometheus-url={{ . }}
{{- if $prometheus.credentialsSecret }}
- --prometheus-credentials-dir=/etc/sartor/prometheus
{{- end }}
{{- if $prometheus.insecureSkipVerify }}
- --prometheus-insecure-skip-verify=true
{{- end }}
{{- end }}
{{- if include "sartor.agent.clickhouseConfig" . }}
- --clickhouse-config=/etc/sartor/clickhouse/config.yaml
{{- if include "sartor.agent.clickhouseCredentials" . }}
- --clickhouse-credentials-dir=/etc/sartor/clickhouse-credentials
{{- end }}
{{- end }}
{{- if ($a.oomPatching).enabled }}
- --enable-oom-patching=true
{{- end }}
{{- if ($a.collectNodes).enabled }}
- --collect-nodes=true
{{- end }}
{{- if ($a.drainNodes).enabled }}
- --drain-nodes=true
{{- end }}
{{- if ($a.apply).enabled }}
- --apply-namespaces={{ join "," $a.apply.namespaces }}
{{- if hasKey $a.apply "maxDecreasePercent" }}
- --apply-max-decrease-percent={{ $a.apply.maxDecreasePercent }}
{{- end }}
{{- with include "sartor.agent.amounts" $a.apply.floor }}
- --apply-floor={{ . }}
{{- end }}
{{- with include "sartor.agent.amounts" $a.apply.ceiling }}
- --apply-ceiling={{ . }}
{{- end }}
{{- end }}
{{- if ($a.record).changes }}
- --record-changes=true
{{- if $a.record.config }}
- --record-config=true
{{- end }}
{{- end }}
{{- if ($a.logs).enabled }}
- --allow-pod-logs=true
{{- if not (has "*" $a.logs.namespaces) }}
- --pod-log-namespaces={{ join "," $a.logs.namespaces }}
{{- end }}
{{- end }}
{{- if ($a.collectKargo).enabled }}
- --collect-kargo=true
{{- end }}
{{- with $a.forecast }}
{{- if .measurePodStarts }}
- --measure-pod-starts=true
{{- end }}
{{- if .enabled }}
- --forecast-bind-address=:8082
{{- with .address }}
- --forecast-address={{ . }}
{{- end }}
{{- end }}
{{- end }}
{{- include "sartor.targetKinds.args" . }}
{{- with $a.extraArgs }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/*
A role of the agent for one setting, in a namespace or in the whole cluster:
include with (dict "ctx" $ "name" "logs" "for" "agent.logs" "rules" (list ...) "namespace" "shop").
*/}}
{{- define "sartor.agent.access" }}
{{- $kind := ternary "Role" "ClusterRole" (hasKey . "namespace") }}
{{- $name := printf "%s-%s" (include "sartor.agent.fullname" .ctx) .name }}
---
# What {{ .for }} reads, only while it is on. It changes nothing.
apiVersion: rbac.authorization.k8s.io/v1
kind: {{ $kind }}
metadata:
  name: {{ $name }}
  {{- with .namespace }}
  namespace: {{ . | quote }}
  {{- end }}
  labels:
    {{- include "sartor.agent.labels" .ctx | nindent 4 }}
rules:
  {{- toYaml .rules | nindent 2 }}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: {{ $kind }}Binding
metadata:
  name: {{ $name }}
  {{- with .namespace }}
  namespace: {{ . | quote }}
  {{- end }}
  labels:
    {{- include "sartor.agent.labels" .ctx | nindent 4 }}
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: {{ $kind }}
  name: {{ $name }}
subjects:
  - kind: ServiceAccount
    name: {{ include "sartor.agent.serviceAccountName" .ctx }}
    namespace: {{ include "sartor.namespace" .ctx }}
{{- end }}

{{/*
Resources of the agent: agent.resources, but with more memory for recording as
long as they are the default ones.
*/}}
{{- define "sartor.agent.resources" -}}
{{- $resources := deepCopy (.Values.agent.resources | default dict) }}
{{- $default := dict "requests" (dict "cpu" "10m" "memory" "64Mi") "limits" (dict "memory" "256Mi") }}
{{- if and (.Values.agent.record).changes (eq (toJson $resources) (toJson $default)) }}
{{- $_ := set $resources.limits "memory" "512Mi" }}
{{- end }}
{{- with $resources }}
{{- toYaml . }}
{{- end }}
{{- end }}

{{/*
The forecast Service has the same name for every release, so a namespace can
only have one agent when forecasts are on. Without access to the cluster, Helm
and Argo CD still notice when two releases have that Service.
*/}}
{{- define "sartor.validateForecast" -}}
{{- $ns := include "sartor.namespace" . }}
{{- $other := "" }}
{{- $service := lookup "v1" "Service" $ns "sartor-forecast" | default dict }}
{{- if and $service.metadata (ne (dig "labels" "app.kubernetes.io/instance" "" $service.metadata) .Release.Name) }}
{{- $other = "the Service sartor-forecast of another install" }}
{{- else if (.Values.agent.forecast).enabled }}
{{- range (lookup "apps/v1" "Deployment" $ns "").items }}
{{- $labels := .metadata.labels | default dict }}
{{- if and (eq (get $labels "app.kubernetes.io/name") "sartor-agent") (ne (get $labels "app.kubernetes.io/instance") $.Release.Name) }}
{{- $other = printf "another agent, the Deployment %s" .metadata.name }}
{{- end }}
{{- end }}
{{- end }}
{{- if $other }}
{{- fail (printf "the namespace %s already has %s. With agent.forecast.enabled, a namespace can only have one agent, because KEDA finds it under a fixed name. A cluster needs only one agent: remove the other one, or use another namespace" $ns $other) }}
{{- end }}
{{- end }}

{{/*
Validate mode and what belongs to it. mode=controller accepts the settings of
the other modes, so that going back only needs that one value.
*/}}
{{- define "sartor.validateMode" -}}
{{- $external := .Values.externalDatabase | default dict }}
{{- $kind := include "sartor.mode" . }}
{{- $mode := printf "mode=%s" $kind }}
{{- if ne $kind "controller" }}
{{- if .Values.controller.gitWriteback.enabled }}
{{- fail (printf "%s runs without the controller. Set controller.gitWriteback.enabled to false. The server opens pull requests with server.gitWriteback.enabled=true; look at its recommendations before you turn that on, see \"From the controller to the server\" in the README" $mode) }}
{{- end }}
{{- if .Values.controller.oomPatching.enabled }}
{{- fail (printf "%s runs without the controller. Set controller.oomPatching.enabled to false. The agent raises memory limits after OOM kills with agent.oomPatching.enabled=true" $mode) }}
{{- end }}
{{- if .Values.controller.metrics.serviceMonitor.enabled }}
{{- fail (printf "%s runs without the controller. Set controller.metrics.serviceMonitor.enabled to false" $mode) }}
{{- end }}
{{- range $component := include "sartor.running" . | fromJsonArray }}
{{- include "sartor.requireNewerImage" (dict "image" (index $.Values $component).image "ctx" $ "component" $component "effect" "doesn't support it" "feature" $mode) }}
{{- end }}
{{- end }}
{{- if include "sartor.agentEnabled" . }}
{{- if (.Values.agent.apply).enabled }}
{{- include "sartor.agent.validateApply" . }}
{{- end }}
{{- if and (.Values.agent.drainNodes).enabled (not (.Values.agent.collectNodes).enabled) }}
{{- fail "agent.drainNodes.enabled needs agent.collectNodes.enabled=true" }}
{{- end }}
{{- range .Values.agent.extraArgs }}
{{- $flagName := include "sartor.flagName" . }}
{{- if eq $flagName "enable-oom-patching" }}
{{- fail "agent.extraArgs must not set --enable-oom-patching; use agent.oomPatching.enabled instead, which also grants the permissions" }}
{{- end }}
{{- if eq $flagName "collect-nodes" }}
{{- fail "agent.extraArgs must not set --collect-nodes; use agent.collectNodes.enabled instead, which also grants the permissions" }}
{{- end }}
{{- if hasPrefix "apply-" $flagName }}
{{- fail (printf "agent.extraArgs must not set --%s; use agent.apply instead, which also grants the permissions" $flagName) }}
{{- end }}
{{- $granting := dict "drain-nodes" "agent.drainNodes.enabled" "record-changes" "agent.record.changes" "record-config" "agent.record.config" "allow-pod-logs" "agent.logs.enabled" "pod-log-namespaces" "agent.logs.namespaces" "collect-kargo" "agent.collectKargo.enabled" }}
{{- with get $granting $flagName }}
{{- fail (printf "agent.extraArgs must not set --%s; use %s instead, which also grants the permissions" $flagName .) }}
{{- end }}
{{- if has $flagName (list "forecast-bind-address" "forecast-address" "measure-pod-starts") }}
{{- fail (printf "agent.extraArgs must not set --%s; use agent.forecast instead, which also adds the Service and the permissions" $flagName) }}
{{- end }}
{{- if and ($.Values.agent.forecast).enabled (regexMatch ":8082$" .) }}
{{- fail "agent.forecast.enabled uses the port 8082 of the agent. Give the other address in agent.extraArgs another port" }}
{{- end }}
{{- if has $flagName (list "server" "server-ca-hash" "server-ca-hash-file" "server-ca-file" "token-file" "identity-secret" "prometheus-url" "prometheus-credentials-dir" "prometheus-insecure-skip-verify" "clickhouse-config" "clickhouse-credentials-dir" "target-kinds-config" "health-probe-bind-address") }}
{{- fail (printf "agent.extraArgs must not set --%s; use the dedicated chart value instead" $flagName) }}
{{- end }}
{{- end }}
{{- if and (.Values.agent.record).config (not .Values.agent.record.changes) }}
{{- fail "agent.record.config needs agent.record.changes=true" }}
{{- end }}
{{- if (.Values.agent.logs).enabled }}
{{- $namespaces := .Values.agent.logs.namespaces }}
{{- if not $namespaces }}
{{- fail "agent.logs.enabled needs agent.logs.namespaces, the namespaces whose logs may be read. [\"*\"] means every namespace, with the logs of every pod in the cluster" }}
{{- end }}
{{- if and (has "*" $namespaces) (gt (len $namespaces) 1) }}
{{- fail "agent.logs.namespaces has \"*\" together with names. Set only the names, or only [\"*\"] for every namespace" }}
{{- end }}
{{- if and .Values.rbac.create (not (has "*" $namespaces)) (include "sartor.hasCluster" .) }}
{{- range $namespaces }}
{{- if not (lookup "v1" "Namespace" "" .) }}
{{- fail (printf "agent.logs.namespaces: there is no namespace %s, so the permission to read its logs can't be granted" .) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- include "sartor.validateForecast" . }}
{{- $clickhouse := .Values.agent.clickhouse | default dict }}
{{- with $clickhouse.config }}
{{- if $.Values.agent.prometheus.url }}
{{- fail "set only one of agent.prometheus.url and agent.clickhouse.config: the metrics of a cluster come from one place" }}
{{- end }}
{{- if .secretRef }}
{{- fail "agent.clickhouse.config must not have secretRef, because the agent reads no Secrets: set agent.clickhouse.credentialsSecret" }}
{{- end }}
{{- if ne (empty .clusterAttribute) (empty .cluster) }}
{{- fail "agent.clickhouse.config needs both clusterAttribute and cluster, the value of that attribute for this cluster, or neither" }}
{{- end }}
{{- else }}
{{- if $clickhouse.credentialsSecret }}
{{- fail "agent.clickhouse.credentialsSecret needs agent.clickhouse.config, which says where ClickHouse is" }}
{{- end }}
{{- end }}
{{- end }}
{{- if eq $kind "agent" }}
{{- if or .Values.server.enabled .Values.ui.enabled .Values.atelier.create $external.existingSecret (ne .Values.cluster.name "local") }}
{{- fail "mode=agent only connects this cluster to a server elsewhere. Remove server.enabled, ui.enabled, atelier.create, externalDatabase.existingSecret and cluster.name: they belong to the install of the server, which also gives the cluster its name" }}
{{- end }}
{{- if not .Values.agent.server.addresses }}
{{- fail "mode=agent requires agent.server.addresses, where the server is" }}
{{- end }}
{{- else if ne $kind "controller" }}
{{- if or .Values.agent.server.addresses .Values.agent.server.caHash .Values.agent.tokenSecret }}
{{- fail (printf "agent.server.addresses, agent.server.caHash and agent.tokenSecret are only for mode=agent. With %s, the chart fills them in" $mode) }}
{{- end }}
{{- $keyless := not (or .Values.ui.apiKey.existingSecret .Values.ui.apiKey.value .Values.ui.apiUrl) }}
{{- if and .Values.ui.enabled $keyless (include "sartor.ui.keyOff" .) (not (include "sartor.signIn" .)) }}
{{- fail (printf "%s answers only requests with an API key, so the UI needs one: remove ui.apiKey.generate=false, or set ui.apiKey.existingSecret. See \"API keys\" in the README" $mode) }}
{{- end }}
{{- if and (include "sartor.ui.generatesKey" .) (ne (.Values.ui.maxRole | default "viewer") "viewer") }}
{{- fail (printf "ui.maxRole=%s needs a key with that role in ui.apiKey.existingSecret, because the chart only creates one with the role viewer. See \"API keys\" in the README" .Values.ui.maxRole) }}
{{- end }}
{{- end }}
{{- if include "sartor.withDatabase" . }}
{{- $postgresql := .Values.postgresql }}
{{- if .Values.ui.enabled }}
{{- $key := .Values.ui.apiKey.value | default "" }}
{{- $from := "ui.apiKey.value" }}
{{- with .Values.ui.apiKey.existingSecret }}
{{- $live := (lookup "v1" "Secret" (include "sartor.namespace" $) .).data | default dict }}
{{- $key = get $live (include "sartor.ui.apiKeySecretKey" $) | b64dec }}
{{- $from = printf "the key %q of the Secret %s" (include "sartor.ui.apiKeySecretKey" $) . }}
{{- end }}
{{- if regexMatch "[\\r\\n]" $key }}
{{- fail (printf "%s must not have a line break, also not at its end. Create the Secret with --from-literal, as the README shows under \"API keys\"" $from) }}
{{- end }}
{{- range .Values.ui.extraEnv }}
{{- if eq .name "SARTOR_MAX_ROLE" }}
{{- fail (printf "ui.extraEnv must not set SARTOR_MAX_ROLE with %s; use ui.maxRole instead" $mode) }}
{{- end }}
{{- end }}
{{- end }}
{{- range .Values.server.extraArgs }}
{{- $flagName := include "sartor.flagName" . }}
{{- if and (eq $flagName "mcp-allow-writes") (not ($.Values.server.gitWriteback).enabled) }}
{{- fail (printf "with %s, --mcp-allow-writes in server.extraArgs needs server.gitWriteback.enabled=true" $mode) }}
{{- end }}
{{- if eq $flagName "public-url" }}
{{- fail (printf "server.extraArgs must not set --public-url with %s; use server.publicUrl instead" $mode) }}
{{- end }}
{{- if eq $flagName "cluster-name" }}
{{- fail (printf "server.extraArgs must not set --cluster-name with %s; use cluster.name instead" $mode) }}
{{- end }}
{{- if eq $flagName "enable-analysis" }}
{{- fail (printf "server.extraArgs must not set --enable-analysis with %s, which always sets it" $mode) }}
{{- end }}
{{- if has $flagName (list "enable-git-writeback" "pr-check-interval") }}
{{- fail (printf "server.extraArgs must not set --%s with %s; use server.gitWriteback instead" $flagName $mode) }}
{{- end }}
{{- if eq $flagName "analysis-interval" }}
{{- fail (printf "server.extraArgs must not set --analysis-interval with %s; use server.analysisInterval instead" $mode) }}
{{- end }}
{{- if hasPrefix "agent-" $flagName }}
{{- fail (printf "server.extraArgs must not set --%s with %s; use server.agents instead" $flagName $mode) }}
{{- end }}
{{- if has $flagName (list "webhook-allowed-networks" "webhook-denied-networks") }}
{{- fail (printf "server.extraArgs must not set --%s with %s; use server.webhooks instead" $flagName $mode) }}
{{- end }}
{{- end }}
{{- range .Values.server.extraEnv }}
{{- if has .name (list "SARTOR_DATABASE_URL" "PGPASSWORD" "PGSSLROOTCERT") }}
{{- fail (printf "server.extraEnv must not set %s with %s; use postgresql or externalDatabase instead" .name $mode) }}
{{- end }}
{{- if eq .name "SARTOR_ENCRYPTION_KEY" }}
{{- fail (printf "server.extraEnv must not set SARTOR_ENCRYPTION_KEY with %s; use server.webhooks.encryptionKey instead" $mode) }}
{{- end }}
{{- end }}
{{- if and $postgresql.enabled $external.existingSecret }}
{{- fail "set only one database: postgresql.enabled=false for the one in externalDatabase.existingSecret, or remove externalDatabase.existingSecret" }}
{{- end }}
{{- if not (or $postgresql.enabled $external.existingSecret) }}
{{- fail "postgresql.enabled=false requires externalDatabase.existingSecret, a Secret with the URL of your PostgreSQL" }}
{{- end }}
{{- $major := regexFind "^[0-9]+" (toString $postgresql.image.tag) }}
{{- if and $postgresql.enabled $major (ne $major "18") }}
{{- fail (printf "postgresql.image.tag is %s, but this chart works with PostgreSQL 18. Another major version can't read its files" (toString $postgresql.image.tag)) }}
{{- end }}
{{- if and ($postgresql.backup).enabled (not $postgresql.enabled) }}
{{- fail "postgresql.backup only saves the bundled database. Set postgresql.backup.enabled to false, and back your own database up with its own tools" }}
{{- end }}
{{- else if not .Values.mode }}
{{- if $external.existingSecret }}
{{- fail "externalDatabase.existingSecret has no effect without mode=all-in-one or mode=server. Set the mode, or mode=controller to keep the setting without using it" }}
{{- end }}
{{- if ne ((.Values.cluster).name | default "local") "local" }}
{{- fail "cluster.name has no effect without mode=all-in-one or mode=server. Set the mode, or mode=controller to keep the setting without using it" }}
{{- end }}
{{- if ne ((.Values.ui).maxRole | default "viewer") "viewer" }}
{{- fail "ui.maxRole has no effect without mode=all-in-one or mode=server. Set the mode, or mode=controller to keep the setting without using it" }}
{{- end }}
{{- if ne ((.Values.server).analysisInterval | default "6h") "6h" }}
{{- fail "server.analysisInterval has no effect without mode=all-in-one or mode=server. Without a mode, the controller analyses: use controller.analysisInterval. Or set mode=controller to keep the setting without using it" }}
{{- end }}
{{- if or ((.Values.server).gitWriteback).enabled ((.Values.server).gitWriteback).prCheckInterval }}
{{- fail "server.gitWriteback has no effect without mode=all-in-one or mode=server. Without a mode, the controller opens pull requests: use controller.gitWriteback. Or set mode=controller to keep the setting without using it" }}
{{- end }}
{{- if ((.Values.server).agents).addresses }}
{{- fail "server.agents.addresses has no effect without mode=all-in-one or mode=server. Set the mode, or mode=controller to keep the setting without using it" }}
{{- end }}
{{- if ((.Values.postgresql).backup).enabled }}
{{- fail "postgresql.backup.enabled has no effect without mode=all-in-one or mode=server. Set the mode, or mode=controller to keep the setting without using it" }}
{{- end }}
{{- if ((.Values.agent).oomPatching).enabled }}
{{- fail "agent.oomPatching.enabled has no effect without mode=all-in-one or mode=agent. Without a mode, the controller raises memory limits: use controller.oomPatching.enabled. Or set mode=controller to keep the setting without using it" }}
{{- end }}
{{- if ((.Values.agent).collectNodes).enabled }}
{{- fail "agent.collectNodes.enabled has no effect without mode=all-in-one or mode=agent. Set the mode, or mode=controller to keep the setting without using it" }}
{{- end }}
{{- if ((.Values.agent).apply).enabled }}
{{- fail "agent.apply.enabled has no effect without mode=all-in-one or mode=agent. Set the mode, or mode=controller to keep the setting without using it" }}
{{- end }}
{{- range $path, $on := dict "agent.drainNodes.enabled" ((.Values.agent).drainNodes).enabled "agent.record.changes" ((.Values.agent).record).changes "agent.record.config" ((.Values.agent).record).config "agent.logs.enabled" ((.Values.agent).logs).enabled "agent.collectKargo.enabled" ((.Values.agent).collectKargo).enabled }}
{{- if $on }}
{{- fail (printf "%s has no effect without mode=all-in-one or mode=agent. Set the mode, or mode=controller to keep the setting without using it" $path) }}
{{- end }}
{{- end }}
{{- $forecast := (.Values.agent).forecast | default dict }}
{{- if or $forecast.enabled $forecast.measurePodStarts }}
{{- fail "agent.forecast has no effect without mode=all-in-one or mode=agent. Set the mode, or mode=controller to keep the setting without using it" }}
{{- end }}
{{- $wh := (.Values.server).webhooks | default dict }}
{{- if or (($wh.encryptionKey).existingSecret) $wh.allowedNetworks $wh.deniedNetworks }}
{{- fail "server.webhooks has no effect without mode=all-in-one or mode=server. Set the mode, or mode=controller to keep the setting without using it" }}
{{- end }}
{{- end }}
{{- end }}
