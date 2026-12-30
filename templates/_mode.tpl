{{/*
"true" when a mode with a database is on, else empty. It also stops when the
default values are missing, because every template with a database asks this
first. An upgrade from an older chart with --reuse-values leaves them out.
*/}}
{{- define "sartor.withDatabase" -}}
{{- if eq (.Values.mode | default "controller") "all-in-one" }}
{{- if not (and .Values.postgresql .Values.externalDatabase .Values.cluster) }}
{{- fail (printf "mode=%s needs the default values of this chart, which --reuse-values leaves out. Use --reset-then-reuse-values instead (Helm 3.14 or later), or pass your values with -f" .Values.mode) }}
{{- end -}}
true
{{- end }}
{{- end }}

{{- define "sartor.serverEnabled" -}}
{{- if or .Values.server.enabled (include "sartor.withDatabase" .) }}true{{ end }}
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

{{/*
Password for the Secret of the chart, in base64: the one the cluster has, or a
new one for a new database. It fails when a new one could lock Sartor out of its
database: when the chart is rendered without a cluster, which gives a new
password every time, and when there is a volume already.
*/}}
{{- define "sartor.postgresql.password" -}}
{{- $ns := include "sartor.namespace" . }}
{{- $name := include "sartor.postgresql.fullname" . }}
{{- $live := (lookup "v1" "Secret" $ns $name).data | default dict }}
{{- if $live.password }}
{{- $live.password }}
{{- else if not (lookup "v1" "Namespace" "" "kube-system") }}
{{- fail "mode=all-in-one needs postgresql.auth.existingSecret when the chart is rendered without access to the cluster, as Argo CD, helm template and helm lint do: the chart can't read the password it generated before. Create a Secret with a password and set its name" }}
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

{{/*
Validate mode and what belongs to it. mode=controller accepts the settings of
the other modes, so that going back only needs that one value.
*/}}
{{- define "sartor.validateMode" -}}
{{- $external := .Values.externalDatabase | default dict }}
{{- $postgresql := .Values.postgresql | default dict }}
{{- if include "sartor.withDatabase" . }}
{{- $mode := printf "mode=%s" .Values.mode }}
{{- if not .Values.controller.enabled }}
{{- fail (printf "%s requires controller.enabled=true, because the controller calculates the recommendations" $mode) }}
{{- end }}
{{- if or .Values.controller.gitWriteback.enabled .Values.controller.oomPatching.enabled }}
{{- fail (printf "%s is a preview that only recommends. Set controller.gitWriteback.enabled and controller.oomPatching.enabled to false, or stay with mode=controller" $mode) }}
{{- end }}
{{- range .Values.server.extraArgs }}
{{- $flagName := include "sartor.flagName" . }}
{{- if eq $flagName "mcp-allow-writes" }}
{{- fail (printf "%s is a preview that only recommends. Remove --mcp-allow-writes from server.extraArgs, or stay with mode=controller" $mode) }}
{{- end }}
{{- if eq $flagName "cluster-name" }}
{{- fail (printf "server.extraArgs must not set --cluster-name with %s; use cluster.name instead" $mode) }}
{{- end }}
{{- end }}
{{- range .Values.server.extraEnv }}
{{- if has .name (list "SARTOR_DATABASE_URL" "PGPASSWORD" "PGSSLROOTCERT") }}
{{- fail (printf "server.extraEnv must not set %s with %s; use postgresql or externalDatabase instead" .name $mode) }}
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
{{- range $component, $config := dict "controller" .Values.controller "server" .Values.server }}
{{- include "sartor.requireNewerImage" (dict "image" $config.image "ctx" $ "component" $component "effect" "has no support for a database" "feature" $mode) }}
{{- end }}
{{- else if not .Values.mode }}
{{- if $external.existingSecret }}
{{- fail "externalDatabase.existingSecret has no effect without mode=all-in-one. Set the mode, or mode=controller to keep the setting without using it" }}
{{- end }}
{{- if ne ((.Values.cluster).name | default "local") "local" }}
{{- fail "cluster.name has no effect without mode=all-in-one. Set the mode, or mode=controller to keep the setting without using it" }}
{{- end }}
{{- end }}
{{- end }}
