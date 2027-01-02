{{/*
"true" when the chart creates the Atelier: with atelier.create, or because
metrics.url says where the metrics are. An agent has none: the settings of all
clusters are in the Atelier next to the server.
*/}}
{{- define "sartor.atelier.enabled" -}}
{{- if or (.Values.atelier | default dict).create (and (.Values.metrics | default dict).url (ne (include "sartor.mode" .) "agent")) }}true{{ end }}
{{- end }}

{{- define "sartor.metrics.type" -}}
{{- (.Values.metrics | default dict).type | default "prometheus" }}
{{- end }}

{{/*
Secret for the Git provider, unless atelier.spec.gitProvider names another one.
*/}}
{{- define "sartor.git.secretName" -}}
{{- printf "%s-git" (include "sartor.fullname" . | trunc 59 | trimSuffix "-") }}
{{- end }}

{{/*
Spec of the Atelier from atelier.spec and metrics, as YAML. The CRD wants a Git
provider also when Sartor only recommends, so there is a default for that. The
Secret doesn't have to exist until something is written.
*/}}
{{- define "sartor.atelier.values" -}}
{{- $spec := deepCopy ((.Values.atelier | default dict).spec | default dict) }}
{{- $m := .Values.metrics | default dict }}
{{- if $m.url }}
{{- $backend := dict "url" $m.url }}
{{- with $m.credentialsSecret }}
{{- $_ := set $backend "secretRef" (dict "name" .) }}
{{- end }}
{{- if eq (include "sartor.metrics.type" .) "clickhouse" }}
{{- $clickhouse := merge $backend (($spec.metricsSource).clickhouse | default dict) }}
{{- $_ := set $spec "metricsSource" (merge (dict "type" "clickhouse" "clickhouse" $clickhouse) ($spec.metricsSource | default dict)) }}
{{- else }}
{{- $_ := set $spec "prometheus" (merge $backend ($spec.prometheus | default dict)) }}
{{- end }}
{{- $git := $spec.gitProvider | default dict }}
{{- if not $git.type }}
{{- $_ := set $git "type" "github" }}
{{- end }}
{{- if not ($git.secretRef).name }}
{{- $_ := set $git "secretRef" (merge (dict "name" (include "sartor.git.secretName" .)) ($git.secretRef | default dict)) }}
{{- end }}
{{- $_ := set $spec "gitProvider" $git }}
{{- end }}
{{- toYaml $spec }}
{{- end }}

{{/*
Metrics that the agent reads, as JSON: agent.prometheus, or metrics with mode=agent.
*/}}
{{- define "sartor.agent.prometheus" -}}
{{- $p := deepCopy (.Values.agent.prometheus | default dict) }}
{{- $m := .Values.metrics | default dict }}
{{- if and $m.url (eq (include "sartor.mode" .) "agent") (eq (include "sartor.metrics.type" .) "prometheus") }}
{{- $_ := set $p "url" $m.url }}
{{- with $m.credentialsSecret }}
{{- $_ := set $p "credentialsSecret" . }}
{{- end }}
{{- end }}
{{- toJson $p }}
{{- end }}

{{- define "sartor.agent.usesClickhouseMetrics" -}}
{{- if and (.Values.metrics | default dict).url (eq (include "sartor.mode" .) "agent") (eq (include "sartor.metrics.type" .) "clickhouse") }}true{{ end }}
{{- end }}

{{/*
Contents of the file for --clickhouse-config, or empty.
*/}}
{{- define "sartor.agent.clickhouseConfig" -}}
{{- $config := deepCopy ((.Values.agent.clickhouse).config | default dict) }}
{{- if include "sartor.agent.usesClickhouseMetrics" . }}
{{- $_ := set $config "url" .Values.metrics.url }}
{{- if not $config.preset }}
{{- $_ := set $config "preset" "otel" }}
{{- end }}
{{- end }}
{{- with $config }}
{{- toYaml . }}
{{- end }}
{{- end }}

{{- define "sartor.agent.clickhouseCredentials" -}}
{{- if include "sartor.agent.usesClickhouseMetrics" . }}
{{- .Values.metrics.credentialsSecret | default (.Values.agent.clickhouse).credentialsSecret }}
{{- else }}
{{- (.Values.agent.clickhouse).credentialsSecret }}
{{- end }}
{{- end }}

{{/*
"true" when the chart is rendered with access to the cluster. Argo CD, helm
template and helm lint have none, and then checks of what exists are left out.
*/}}
{{- define "sartor.hasCluster" -}}
{{- if lookup "v1" "Namespace" "" "kube-system" }}true{{ end }}
{{- end }}

{{/*
"true" when a Job creates the Secrets with the password of the database and the
encryption key. The chart can only keep those it generates itself when it can
read them again.
*/}}
{{- define "sartor.postgresql.passwordFromJob" -}}
{{- if and (include "sartor.postgresql.enabled" .) (not .Values.postgresql.auth.existingSecret) (not (include "sartor.hasCluster" .)) }}true{{ end }}
{{- end }}

{{- define "sartor.encryptionKey.fromJob" -}}
{{- if and (include "sartor.withDatabase" .) (not .Values.server.webhooks.encryptionKey.existingSecret) (not (include "sartor.hasCluster" .)) }}true{{ end }}
{{- end }}

{{/*
"true" when a Job creates and renews the key of the UI: with a database, unless
it is turned off, there is a key of your own or the UI belongs to a server
elsewhere.
*/}}
{{- define "sartor.ui.generatesKey" -}}
{{- $u := .Values.ui }}
{{- if and $u.enabled (include "sartor.withDatabase" .) (not (include "sartor.ui.keyOff" .)) (not (or $u.apiKey.existingSecret $u.apiKey.value $u.apiUrl)) }}true{{ end }}
{{- end }}

{{/*
"true" with ui.apiKey.generate=false, and when people sign in. The keys from before are revoked then.
*/}}
{{- define "sartor.ui.keyOff" -}}
{{- if and (include "sartor.withDatabase" .) (or (include "sartor.signIn" .) (eq (.Values.ui.apiKey.generate | toString) "false")) }}true{{ end }}
{{- end }}

{{- define "sartor.ui.keyJobName" -}}
{{- printf "%s-ui-key" (include "sartor.fullname" . | trunc 45 | trimSuffix "-") }}
{{- end }}

{{/*
Validate metrics, agent.token and integrations. Messages about metrics.url leave
the value out when it can hold a password.
*/}}
{{- define "sartor.validateSettings" -}}
{{- $m := .Values.metrics | default dict }}
{{- $mode := include "sartor.mode" . }}
{{- $ns := include "sartor.namespace" . }}
{{- $spec := (.Values.atelier | default dict).spec | default dict }}
{{- if include "sartor.agentEnabled" . }}
{{- $config := include "sartor.agent.clickhouseConfig" . | fromYaml }}
{{- if and $config (not $config.url) }}
{{- fail (printf "agent.clickhouse.config needs a url%s" (ternary ", or metrics.url with metrics.type=clickhouse" (printf ". With mode=%s, metrics.url is only for the server" $mode) (eq $mode "agent"))) }}
{{- end }}
{{- end }}
{{- include "sartor.validateUIKeySecret" . }}
{{- if not $m.url }}
{{- if or $m.credentialsSecret (ne (include "sartor.metrics.type" .) "prometheus") }}
{{- fail "metrics.type and metrics.credentialsSecret need metrics.url, the address of your metrics" }}
{{- end }}
{{- else }}
{{- include "sartor.validateMetricsUrl" . }}
{{- $clickhouse := eq (include "sartor.metrics.type" .) "clickhouse" }}
{{- if eq $mode "agent" }}
{{- $agent := .Values.agent }}
{{- if or $agent.prometheus.url (($agent.clickhouse).config).url }}
{{- fail "set the address of the metrics only once: remove metrics.url, or agent.prometheus.url and agent.clickhouse.config.url" }}
{{- end }}
{{- if and $clickhouse (or $agent.prometheus.credentialsSecret $agent.prometheus.insecureSkipVerify) }}
{{- fail "metrics.type is clickhouse, so agent.prometheus has no effect. Remove it" }}
{{- end }}
{{- if and (not $clickhouse) (or ($agent.clickhouse).config ($agent.clickhouse).credentialsSecret) }}
{{- fail "agent.clickhouse needs metrics.type=clickhouse, or its address in agent.clickhouse.config.url instead of metrics.url" }}
{{- end }}
{{- if and $m.credentialsSecret (or $agent.prometheus.credentialsSecret ($agent.clickhouse).credentialsSecret) }}
{{- fail "set the Secret of the metrics only once: remove metrics.credentialsSecret or the one in agent" }}
{{- end }}
{{- else }}
{{- $source := $spec.metricsSource | default dict }}
{{- if or ($spec.prometheus).url ($source.clickhouse).url }}
{{- fail "set the address of the metrics only once: remove metrics.url, or the url in atelier.spec.prometheus and atelier.spec.metricsSource.clickhouse" }}
{{- end }}
{{- if eq ($source.type | default "") "datadog" }}
{{- fail "metrics.url is the address of Prometheus or ClickHouse, but atelier.spec.metricsSource.type is datadog. For Datadog, remove metrics.url and set atelier.create=true" }}
{{- end }}
{{- if and $source.type (ne $source.type (include "sartor.metrics.type" .)) }}
{{- fail (printf "metrics.type is %s, but atelier.spec.metricsSource.type is %s. Set only metrics.type" (include "sartor.metrics.type" .) $source.type) }}
{{- end }}
{{- if and $m.credentialsSecret (or (($spec.prometheus).secretRef).name (($source.clickhouse).secretRef).name) }}
{{- fail "set the Secret of the metrics only once: remove metrics.credentialsSecret, or the secretRef in atelier.spec" }}
{{- end }}
{{- end }}
{{- if include "sartor.hasCluster" . }}
{{- include "sartor.validateMetricsService" . }}
{{- with $m.credentialsSecret }}
{{- $keys := ternary "username and password" "username and password, or token" $clickhouse }}
{{- $secret := lookup "v1" "Secret" $ns . }}
{{- if not $secret }}
{{- fail (printf "metrics.credentialsSecret: there is no Secret %s in the namespace %s. Create it with the keys %s" . $ns $keys) }}
{{- end }}
{{- $data := $secret.data | default dict }}
{{- if not (or (and $data.username (or $clickhouse $data.password)) (and $data.token (not $clickhouse))) }}
{{- fail (printf "metrics.credentialsSecret: the Secret %s needs the keys %s" . $keys) }}
{{- end }}
{{- end }}
{{- /* Changes without Git need the flag of the server too, but no token. */}}
{{- $applies := and (include "sartor.agentEnabled" .) (.Values.agent.apply).enabled }}
{{- $server := and (include "sartor.withDatabase" .) (.Values.server.gitWriteback).enabled (not $applies) }}
{{- if and (or $server (and (include "sartor.controllerEnabled" .) .Values.controller.gitWriteback.enabled)) (not (($spec.gitProvider).secretRef).name) }}
{{- $name := include "sartor.git.secretName" . }}
{{- if not ((lookup "v1" "Secret" $ns $name).data | default dict).token }}
{{- $orOff := "" }}
{{- if $server }}
{{- $orOff = ". If you have no Git provider, for example because you are turning agent.apply off, set server.gitWriteback.enabled=false too, once every undo has finished" }}
{{- end }}
{{- fail (printf "pull requests need a token of your Git provider, in the key \"token\" of the Secret %s: kubectl create secret generic %s -n %s --from-literal=token=TOKEN. Or name another Secret in atelier.spec.gitProvider.secretRef.name%s" $name $name $ns $orOff) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- $datadog := (($spec.metricsSource).datadog).secretRef | default dict }}
{{- if and $datadog.name (include "sartor.atelier.enabled" .) (include "sartor.hasCluster" .) }}
{{- $secret := lookup "v1" "Secret" $ns $datadog.name }}
{{- if not $secret }}
{{- fail (printf "atelier.spec.metricsSource.datadog.secretRef: there is no Secret %s in the namespace %s. Create it with the keys api-key and app-key" $datadog.name $ns) }}
{{- end }}
{{- $data := $secret.data | default dict }}
{{- range list "api-key" "app-key" }}
{{- if not (get $data .) }}
{{- fail (printf "atelier.spec.metricsSource.datadog.secretRef: the Secret %s has no key %s. It needs api-key and app-key" $datadog.name .) }}
{{- end }}
{{- end }}
{{- end }}
{{- with (.Values.server).publicUrl }}
{{- if eq $mode "agent" }}
{{- fail "server.publicUrl belongs to the install of the server" }}
{{- else if not $.Values.mode }}
{{- fail "server.publicUrl has no effect without mode=all-in-one or mode=server. Set the mode, or mode=controller to keep the setting without using it" }}
{{- else if not (regexMatch "^https?://([A-Za-z0-9._-]+|\\[[0-9A-Fa-f:.]+\\])(:[0-9]{1,5})?(/[^\\s?#@]*)?$" .) }}
{{- fail "server.publicUrl must be the address of the UI, such as https://sartor.example.com, without a user, a query or a fragment" }}
{{- end }}
{{- end }}
{{- if (.Values.agent).token }}
{{- if ne $mode "agent" }}
{{- if .Values.mode | default "" | ne "controller" }}
{{- fail "agent.token is only for mode=agent, where it registers the cluster with a server elsewhere" }}
{{- end }}
{{- else }}
{{- if .Values.agent.tokenSecret }}
{{- fail "set only one of agent.token and agent.tokenSecret" }}
{{- end }}
{{- if not .Values.agent.server.caHash }}
{{- fail "agent.token needs agent.server.caHash, the hash of the server's certificate authority: \"server agent-ca hash\" prints it" }}
{{- end }}
{{- end }}
{{- end }}
{{- with (.Values.integrations | default dict).existingSecret }}
{{- if include "sartor.withDatabase" $ }}
{{- if include "sartor.hasCluster" $ }}
{{- $secret := lookup "v1" "Secret" $ns . }}
{{- if not $secret }}
{{- fail (printf "integrations.existingSecret: there is no Secret %s in the namespace %s" . $ns) }}
{{- end }}
{{- range $key, $_ := $secret.data | default dict }}
{{- if has $key (list "SARTOR_DATABASE_URL" "SARTOR_ENCRYPTION_KEY") }}
{{- fail (printf "integrations.existingSecret: remove the key %s from the Secret. The chart sets it with postgresql, externalDatabase or server.webhooks.encryptionKey" $key) }}
{{- end }}
{{- if not (regexMatch "^SARTOR_[A-Z0-9_]+$" $key) }}
{{- fail (printf "integrations.existingSecret: the key %q isn't the name of a setting. Every key is an environment variable of the server and starts with SARTOR_" $key) }}
{{- end }}
{{- end }}
{{- include "sartor.validateIntegrations" (dict "ctx" $ "secret" . "data" ($secret.data | default dict)) }}
{{- end }}
{{- else if eq $mode "agent" }}
{{- fail "integrations.existingSecret belongs to the install of the server. An agent has no integrations" }}
{{- else if not $.Values.mode }}
{{- fail "integrations.existingSecret has no effect without mode=all-in-one or mode=server. Set the mode, or mode=controller to keep the setting without using it" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Finds integrations that are only half set. The server would leave them out and
only say so in its log. Names are compared, and values never shown. A value can
also be in a file, or in server.extraEnv. Of settings with a | between them, one
is enough. What sends alerts on is a tool of its own, although its names begin
like those of the one that reads.
*/}}
{{- define "sartor.validateIntegrations" -}}
{{- $required := dict
  "SLACK" (list "BOT_TOKEN")
  "TEAMS" (list "WEBHOOK_URL")
  "DATADOG" (list "SITE" "API_KEY" "APP_KEY")
  "ALERTMANAGER" (list "TOKEN")
  "INCIDENTIO" (list "API_KEY|SIGNING_SECRET")
  "INCIDENTIO_FORWARD" (list "SOURCE_ID" "TOKEN")
  "PAGERDUTY" (list "API_KEY|SIGNING_SECRET")
  "PAGERDUTY_FORWARD" (list "ROUTING_KEY") }}
{{- $names := list }}
{{- range $key, $value := .data }}
{{- if $value }}{{ $names = append $names (trimSuffix "_FILE" $key) }}{{ end }}
{{- end }}
{{- $all := $names }}
{{- range .ctx.Values.server.extraEnv }}
{{- $all = append $all (trimSuffix "_FILE" .name) }}
{{- end }}
{{- range $tool, $settings := $required }}
{{- $prefix := printf "SARTOR_%s_" $tool }}
{{- $used := "" }}
{{- range $names }}
{{- if and (hasPrefix $prefix .) (not (hasPrefix (print $prefix "FORWARD_") .)) }}{{ $used = . }}{{ end }}
{{- end }}
{{- if $used }}
{{- range $settings }}
{{- $found := false }}
{{- $any := list }}
{{- range splitList "|" . }}
{{- $any = append $any (print $prefix .) }}
{{- if has (print $prefix .) $all }}{{ $found = true }}{{ end }}
{{- end }}
{{- if not $found }}
{{- fail (printf "integrations.existingSecret: the Secret %s has %s, but %s is missing or empty. Add it, or remove the other keys that start with %s%s" $.secret $used (join " or " $any) $prefix (ternary (printf ", but not with %sFORWARD_" $prefix) "" (hasKey $required (print $tool "_FORWARD")))) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- range list "SARTOR_INCIDENTIO_SIGNING_SECRET" "SARTOR_PAGERDUTY_SIGNING_SECRET" }}
{{- if and (has (print . "_PREVIOUS") $names) (not (has . $all)) }}
{{- fail (printf "integrations.existingSecret: the Secret %s has %s_PREVIOUS, but %s is missing or empty. Add it, or remove the one before" $.secret . .) }}
{{- end }}
{{- end }}
{{- range list
  (dict "api" "SARTOR_INCIDENTIO_API_KEY" "sign" "SARTOR_INCIDENTIO_SIGNING_SECRET" "poll" "SARTOR_INCIDENTIO_POLL_INTERVAL" "name" "incident.io")
  (dict "api" "SARTOR_PAGERDUTY_API_KEY" "sign" "SARTOR_PAGERDUTY_SIGNING_SECRET" "poll" "SARTOR_PAGERDUTY_POLL_INTERVAL" "name" "PagerDuty") }}
{{- if and (has .api $all) (not (has .sign $all)) }}
{{- $pollKey := .poll }}
{{- $poll := "" }}
{{- if hasKey $.data $pollKey }}
{{- with index $.data $pollKey }}
{{- if . }}{{- $poll = . | b64dec | trim }}{{- end }}
{{- end }}
{{- end }}
{{- range $.ctx.Values.server.extraEnv }}
{{- if eq .name $pollKey }}{{- $poll = .value | trim }}{{- end }}
{{- end }}
{{- if eq $poll "0" }}
{{- fail (printf "integrations.existingSecret: the Secret %s has %s with %s set to 0, but %s is missing or empty. Add the signing secret, or change the interval" $.secret .api $pollKey .sign) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Protects the Secret with the name that the chart gives the key of the UI. Helm
deletes the one of the chart when it leaves the release, and doesn't take over
one that somebody else created.
*/}}
{{- define "sartor.validateUIKeySecret" -}}
{{- $ns := include "sartor.namespace" . }}
{{- $name := include "sartor.ui.generatedKeySecretName" . }}
{{- $live := lookup "v1" "Secret" $ns $name }}
{{- if and .Values.ui.enabled $live }}
{{- $meta := $live.metadata }}
{{- $release := get ($meta.annotations | default dict) "meta.helm.sh/release-name" }}
{{- $ours := and (eq (get ($meta.labels | default dict) "app.kubernetes.io/managed-by") "Helm") (eq $release .Release.Name) }}
{{- if and $ours (eq ((.Values.ui.apiKey).existingSecret | default "") $name) }}
{{- fail (printf "ui.apiKey.existingSecret: the Secret %s belongs to this release, and Helm would delete it with this change. Put your own key into a Secret with another name, or remove ui.apiKey.existingSecret to keep the key of the chart" $name) }}
{{- end }}
{{- if and (not $ours) (include "sartor.ui.generatesKey" .) }}
{{- fail (printf "the chart would create a key for the UI in the Secret %s, but there is already one that isn't from this release. To keep using it, set ui.apiKey.existingSecret=%s. For a key that the chart creates and renews, delete that Secret, and revoke its key after the upgrade: see \"The key of the UI\" in the README" $name $name) }}
{{- end }}
{{- end }}
{{- end }}

{{- define "sartor.validateMetricsUrl" -}}
{{- $url := .Values.metrics.url }}
{{- $example := ternary "http://clickhouse.monitoring.svc:8123" "http://prometheus.monitoring.svc:9090" (eq (include "sartor.metrics.type" .) "clickhouse") }}
{{- if contains "@" $url }}
{{- fail (printf "metrics.url must not have a user name or password, because values are stored in the release. Put them into a Secret and set metrics.credentialsSecret. An address looks like %s" $example) }}
{{- end }}
{{- if not (regexMatch "^https?://" $url) }}
{{- fail (printf "metrics.url must start with http:// or https://, such as %s" $example) }}
{{- end }}
{{- if not (regexMatch "^https?://([A-Za-z0-9._-]+|\\[[0-9A-Fa-f:.]+\\])(:[0-9]{1,5})?(/[^\\s?#]*)?$" $url) }}
{{- fail (printf "metrics.url must be an address without query and spaces, such as %s" $example) }}
{{- end }}
{{- if regexMatch "/api/v1(/.*)?$" $url }}
{{- fail "metrics.url must not have /api/v1 at its end, because Sartor adds it" }}
{{- end }}
{{- end }}

{{/*
Finds typos in the address of a Service: only names that can't be anything else
are checked, and a name such as prometheus.example only if that namespace exists.
*/}}
{{- define "sartor.validateMetricsService" -}}
{{- $url := urlParse .Values.metrics.url }}
{{- $labels := splitList "." (trimSuffix "." $url.hostname) }}
{{- $name := first $labels }}
{{- $ns := "" }}
{{- if contains ":" $url.hostname }}
{{- else if eq (len $labels) 1 }}
{{- $ns = include "sartor.namespace" . }}
{{- else if eq (len $labels) 2 }}
{{- if lookup "v1" "Namespace" "" (index $labels 1) }}
{{- $ns = index $labels 1 }}
{{- end }}
{{- else if and (eq (index $labels 2) "svc") (has (slice $labels 3 | join ".") (list "" .Values.clusterDomain)) }}
{{- $ns = index $labels 1 }}
{{- end }}
{{- if $ns }}
{{- $service := lookup "v1" "Service" $ns $name }}
{{- if not $service }}
{{- $names := list }}
{{- range (lookup "v1" "Service" $ns "").items }}
{{- $names = append $names .metadata.name }}
{{- end }}
{{- fail (printf "metrics.url: there is no Service %s in the namespace %s, which has %s. An address looks like http://SERVICE.NAMESPACE.svc:PORT" $name $ns ($names | sortAlpha | join ", " | default "none")) }}
{{- end }}
{{- $port := regexFind "[0-9]+$" (trimPrefix $url.hostname $url.host) | default (ternary "443" "80" (eq $url.scheme "https")) }}
{{- $ports := list }}
{{- range $service.spec.ports }}
{{- $ports = append $ports (.port | int | toString) }}
{{- end }}
{{- if and (ne $service.spec.type "ExternalName") (ne ($service.spec.clusterIP | default "") "None") (not (has $port $ports)) }}
{{- fail (printf "metrics.url: the Service %s in the namespace %s has no port %s. It has %s" $name $ns $port (join ", " $ports)) }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Pod that creates or renews the key of the UI, or revokes it when it is off.
*/}}
{{- define "sartor.ui.keyPod" -}}
{{- $off := include "sartor.ui.keyOff" . }}
metadata:
  labels:
    {{- include "sartor.selectorLabels" (dict "ctx" . "component" "ui-key") | nindent 4 }}
spec:
  {{- include "sartor.hook.podSpec" . | nindent 2 }}
  {{- /* Both are always there, so that the CronJob can change with sign-in, also after a failed upgrade. */}}
  automountServiceAccountToken: {{ ne $off "true" }}
  serviceAccountName: {{ if $off }}default{{ else }}{{ include "sartor.ui.keyJobName" . }}{{ end }}
  {{- if and .Values.ui.enabled (or (include "sartor.signIn" .) (include "sartor.ui.generatesKey" .)) }}
  initContainers:
    {{- include "sartor.signIn.wait" (dict "ctx" .) | nindent 4 }}
  {{- end }}
  containers:
    - name: ui-key
      {{- if $off }}
      args: [keys, setup, --revoke, --timeout=4m]
      {{- else }}
      args: [keys, setup, --secret, {{ include "sartor.namespace" . }}/{{ include "sartor.ui.apiKeySecretName" . }}]
      {{- end }}
      env:
        {{- include "sartor.database.env" . | trim | nindent 8 }}
      {{- include "sartor.hook.container" . | nindent 6 }}
      {{- if include "sartor.databaseCASecret" . }}
      volumeMounts:
        - name: database-ca
          mountPath: /etc/sartor/database
          readOnly: true
      {{- end }}
  {{- with include "sartor.databaseCASecret" . }}
  volumes:
    - name: database-ca
      secret:
        secretName: {{ . }}
        items:
          - {key: ca.crt, path: ca.crt}
  {{- end }}
{{- end }}
