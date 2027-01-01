{{/*
Signing in with an identity provider, from server.auth.
*/}}
{{- define "sartor.signIn" -}}
{{- if ((.Values.server).auth).enabled }}true{{ end }}
{{- end }}

{{- define "sartor.signIn.configMapName" -}}
{{- printf "%s-sign-in" (include "sartor.fullname" . | trunc 55 | trimSuffix "-") }}
{{- end }}

{{- define "sartor.signIn.clientSecretKey" -}}
{{- .clientSecretKey | default (printf "%s-client-secret" .id) }}
{{- end }}

{{/*
"true" for a provider that speaks SAML.
*/}}
{{- define "sartor.signIn.isSAML" -}}
{{- if eq (.type | default "oidc") "saml" }}true{{ end }}
{{- end }}

{{- define "sartor.signIn.metadataKey" -}}
{{- (.saml).metadataKey | default (printf "%s-saml-metadata.xml" .id) }}
{{- end }}

{{/*
As JSON, the keys of the Secret with the SCIM tokens of a provider.
*/}}
{{- define "sartor.signIn.scimTokenKeys" -}}
{{- (.scim).tokenKeys | default (list (printf "%s-scim-token" .id)) | toJson }}
{{- end }}

{{/*
"true" when an identity provider sends people and groups.
*/}}
{{- define "sartor.signIn.scim" -}}
{{- if include "sartor.signIn" . }}
{{- range .Values.server.auth.providers }}
{{- if (.scim).enabled }}true{{ end }}
{{- end }}
{{- end }}
{{- end }}

{{/*
"true" when clients of MCP can sign in with an identity provider.
*/}}
{{- define "sartor.signIn.mcp" -}}
{{- if include "sartor.signIn" . }}
{{- if (.Values.server.auth.mcp).provider }}true{{ end }}
{{- end }}
{{- end }}

{{/*
The file for --sign-in-config.
*/}}
{{- define "sartor.signIn.config" -}}
{{- $a := .Values.server.auth }}
{{- $config := dict "publicURL" $a.publicURL "adminGroup" $a.adminGroup }}
{{- with ($a.session).maxAge }}
{{- $_ := set $config "session" (dict "maxAge" .) }}
{{- end }}
{{- with ($a.personalTokens).maxAbsence }}
{{- $_ := set $config "personalTokens" (dict "maxAbsence" .) }}
{{- end }}
{{- $providers := list }}
{{- range $a.providers }}
{{- $provider := merge (dict "type" (.type | default "oidc")) (omit . "clientSecretKey" "scim" "saml") }}
{{- if include "sartor.signIn.isSAML" . }}
{{- $saml := dict "metadataFile" (include "sartor.signIn.metadataKey" .) }}
{{- with (.saml).subjectAttribute }}
{{- $_ := set $saml "subjectAttribute" . }}
{{- end }}
{{- $_ := set $provider "saml" $saml }}
{{- else }}
{{- $_ := set $provider "clientSecretFile" (include "sartor.signIn.clientSecretKey" .) }}
{{- end }}
{{- if (.scim).enabled }}
{{- $_ := set $provider "scim" (dict "enabled" true "tokenFiles" (include "sartor.signIn.scimTokenKeys" . | fromJsonArray)) }}
{{- end }}
{{- $providers = append $providers $provider }}
{{- end }}
{{- $_ := set $config "providers" $providers }}
{{- if include "sartor.signIn.mcp" . }}
{{- $mcp := dict }}
{{- range $name, $value := $a.mcp }}
{{- if $value }}
{{- $_ := set $mcp $name $value }}
{{- end }}
{{- end }}
{{- $_ := set $config "mcp" $mcp }}
{{- end }}
{{- toYaml $config }}
{{- end }}

{{/*
Flags of the server for signing in and for the audit log.
*/}}
{{- define "sartor.signIn.args" -}}
{{- if include "sartor.signIn" . }}
- --sign-in-config=/etc/sartor/sign-in/config.yaml
- --sign-in-secrets=/etc/sartor/sign-in-secrets
- --audit-log-stdout=true
{{- end }}
{{- with ((.Values.server).audit).retention }}
- --audit-retention={{ . }}
{{- end }}
{{- end }}

{{/*
Go reads this directory besides the authorities in the image.
*/}}
{{- define "sartor.signIn.env" -}}
{{- if and (include "sartor.signIn" .) .Values.server.auth.caSecret }}
- name: SSL_CERT_DIR
  value: /etc/sartor/sign-in-ca
{{- end }}
{{- end }}

{{- define "sartor.signIn.volumeMounts" -}}
{{- if include "sartor.signIn" . }}
- name: sign-in
  mountPath: /etc/sartor/sign-in
  readOnly: true
- name: sign-in-secrets
  mountPath: /etc/sartor/sign-in-secrets
  readOnly: true
{{- if .Values.server.auth.caSecret }}
- name: sign-in-ca
  mountPath: /etc/sartor/sign-in-ca
  readOnly: true
{{- end }}
{{- end }}
{{- end }}

{{/*
include with (dict "ctx" $ "configMap" "x"). A missing Secret is left to the server and to the check, which say so; the pod
would only wait. And when Helm 3 leaves these volumes behind after a failed upgrade, they can't keep the server from starting.
With "check", the pod does wait for caSecret, because the check would only warn that the provider can't be reached.
*/}}
{{- define "sartor.signIn.volumes" -}}
{{- if include "sartor.signIn" .ctx }}
- name: sign-in
  configMap:
    name: {{ .configMap }}
    optional: true
- name: sign-in-secrets
  secret:
    secretName: {{ .ctx.Values.server.auth.existingSecret }}
    optional: true
{{- $check := .check | default false }}
{{- with .ctx.Values.server.auth.caSecret }}
- name: sign-in-ca
  secret:
    secretName: {{ . }}
    optional: {{ not $check }}
    items:
      - {key: ca.crt, path: ca.crt}
{{- end }}
{{- end }}
{{- end }}

{{/*
Container with the image of the UI that ends when every server lets people sign in, or with sign-in off, when none does. A
server that lets people sign in refuses the UI that sends a key, and one that doesn't refuses the UI that sends none. So the UI
only changes after the server did, and no key is made while people sign in. While servers are replaced, both can answer, so it
asks several times. Include with (dict "ctx" $ "ui" true) in the pod of the UI, which also waits for its key.
*/}}
{{- define "sartor.signIn.wait" -}}
{{- $ctx := .ctx -}}
- name: wait-for-server
  command:
    - sh
    - -c
    - |
      {{- if $ctx.Values.ui.apiUrl }}
      echo "the server isn't part of this release"
      {{- else if not (include "sartor.withDatabase" $ctx) }}
      echo "nobody can sign in without a database"
      {{- else if include "sartor.signIn" $ctx }}
      echo "waiting until every server lets people sign in"
      n=0
      while [ $n -lt 10 ]; do
        n=$((n + 1))
        wget -q -T 3 -O - "$SARTOR_API_URL/api/v2/auth/session" 2>/dev/null | grep -q '"enabled": *true' || n=0
        sleep 1
      done
      {{- else }}
      echo "waiting until the server answers, and none lets people sign in"
      n=0
      while [ $n -lt 10 ]; do
        n=$((n + 1))
        answer=$(wget -q -S -T 3 -O - "$SARTOR_API_URL/api/v2/auth/session" 2>&1)
        # A server that doesn't know sign-in answers 401 or 404.
        if echo "$answer" | grep -q '"enabled": *true' || ! echo "$answer" | grep -Eq '^ *HTTP/[0-9.]+ (200|401|403|404)'; then
          n=0
          sleep 1
        fi
      done
      {{- if and .ui (include "sartor.ui.generatesKey" $ctx) }}
      # Signing in revoked the one from before.
      echo "waiting for a key that the server accepts"
      while :; do
        key=$(cat /etc/sartor/api-key/api-key 2>/dev/null)
        answer=$(wget -q -S -T 3 -O /dev/null --header "Authorization: Bearer $key" "$SARTOR_API_URL/api/v2/clusters" 2>&1)
        if [ -n "$key" ] && echo "$answer" | grep -q '^ *HTTP/' && ! echo "$answer" | grep -q '^ *HTTP/[0-9.]* 401'; then
          break
        fi
        sleep 2
      done
      {{- end }}
      {{- end }}
  env:
    # With a dot at the end of the name, because wget tries the search domains first, and one of them can answer everything.
    - name: SARTOR_API_URL
      value: {{ regexReplaceAll "(:[0-9]+)$" (include "sartor.ui.apiUrl" $ctx) ".${1}" | quote }}
  {{- include "sartor.signIn.uiContainer" $ctx | nindent 2 }}
  {{- if .ui }}
  volumeMounts:
    - name: api-key
      mountPath: /etc/sartor/api-key
      readOnly: true
  {{- end }}
{{- end }}

{{/*
An older image of the UI has no page for signing in, and hides that it needs one.
*/}}
{{- define "sartor.signIn.checkUI" -}}
- name: check-ui-image
  command:
    - sh
    - -c
    - |
      {{- with .Values.server.auth.caSecret }}
      if [ ! -s /etc/sartor/sign-in-ca/ca.crt ]; then
        echo "server.auth.caSecret: there is no Secret {{ . }} with the key ca.crt in this namespace"
        exit 1
      fi
      {{- end }}
      if ! grep -rqs SARTOR_SIGN_IN /docker-entrypoint.d /etc/nginx; then
        echo "this image of the UI is too old for signing in: set ui.image.tag to a newer version"
        exit 1
      fi
      {{- if include "sartor.signIn.scim" . }}
      if ! grep -rqs scim /etc/nginx; then
        echo "this image of the UI doesn't pass /scim/ on to the server: set ui.image.tag to a newer version"
        exit 1
      fi
      {{- end }}
      {{- if include "sartor.signIn.mcp" . }}
      if ! grep -rqs oauth-protected-resource /etc/nginx; then
        echo "this image of the UI doesn't pass /mcp on to the server: set ui.image.tag to a newer version"
        exit 1
      fi
      {{- end }}
  {{- include "sartor.signIn.uiContainer" . | nindent 2 }}
  {{- if .Values.server.auth.caSecret }}
  volumeMounts:
    - name: sign-in-ca
      mountPath: /etc/sartor/sign-in-ca
      readOnly: true
  {{- end }}
{{- end }}

{{- define "sartor.signIn.uiContainer" -}}
{{- $u := .Values.ui -}}
image: {{ include "sartor.image" (dict "image" $u.image "ctx" $) | quote }}
imagePullPolicy: {{ $u.image.pullPolicy }}
terminationMessagePolicy: FallbackToLogsOnError
{{- with $u.resources }}
resources:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $u.securityContext }}
securityContext:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Refuse what would stop the server, or keep everybody out.
*/}}
{{- define "sartor.validateSignIn" -}}
{{- range (.Values.ui).extraEnv }}
{{- if eq .name "SARTOR_SIGN_IN" }}
{{- fail "ui.extraEnv must not set SARTOR_SIGN_IN; use server.auth.enabled instead, which changes the server too" }}
{{- end }}
{{- end }}
{{- $retention := ((.Values.server).audit).retention }}
{{- if and $retention (not .Values.mode) }}
{{- fail "server.audit.retention has no effect without mode=all-in-one or mode=server. Set the mode, or mode=controller to keep the setting without using it" }}
{{- end }}
{{- range (.Values.server).extraArgs }}
{{- $flagName := include "sartor.flagName" . }}
{{- if has $flagName (list "sign-in-config" "sign-in-secrets") }}
{{- fail (printf "server.extraArgs must not set --%s; use server.auth instead, which changes the UI too" $flagName) }}
{{- end }}
{{- if and (regexMatch "^-+enable-mcp=(0|f|F|false|FALSE|False)$" .) (include "sartor.signIn.mcp" $) }}
{{- fail "server.auth.mcp has no effect with --enable-mcp=false in server.extraArgs: remove one of them" }}
{{- end }}
{{- if and (eq $flagName "audit-log-stdout") (include "sartor.signIn" $) }}
{{- fail "server.extraArgs must not set --audit-log-stdout with server.auth.enabled, which always sets it" }}
{{- end }}
{{- if and (eq $flagName "audit-retention") $retention }}
{{- fail "set the time that audit events are kept only once: remove server.audit.retention, or --audit-retention in server.extraArgs" }}
{{- end }}
{{- end }}
{{- if include "sartor.signIn" . }}
{{- $a := .Values.server.auth }}
{{- if not (include "sartor.withDatabase" .) }}
{{- fail "server.auth.enabled needs mode=all-in-one or mode=server, where the server has a database for who signed in. Without it, the API would be open" }}
{{- end }}
{{- $url := $a.publicURL | default "" }}
{{- if not (or (regexMatch "^https://[^/?#@\\s]+$" $url) (regexMatch "^http://(localhost|127\\.0\\.0\\.1|\\[::1\\])(:[0-9]+)?$" $url)) }}
{{- fail (printf "server.auth.publicURL is %q, but it has to be the address where people open Sartor, with https and without a path or a slash at the end, such as https://sartor.example.com. Only localhost works with http" $url) }}
{{- end }}
{{- if not $a.existingSecret }}
{{- fail "server.auth.existingSecret is missing: the name of a Secret with the client secret of each provider and cookie-key. See \"Sign-in\" in the README" }}
{{- end }}
{{- if not $a.providers }}
{{- fail "server.auth.providers needs at least one identity provider. See \"Sign-in\" in the README" }}
{{- end }}
{{- $ids := list }}
{{- $keys := list }}
{{- $metadata := list }}
{{- $tokens := list }}
{{- range $a.providers }}
{{- if has .id $ids }}
{{- fail (printf "server.auth.providers has two with the id %q" .id) }}
{{- end }}
{{- $ids = append $ids .id }}
{{- if include "sartor.signIn.isSAML" . }}
{{- $provider := . }}
{{- range list "clientID" "clientSecretKey" "scopes" "subjectClaim" }}
{{- if get $provider . }}
{{- fail (printf "server.auth.providers: %s has type saml, so it can't have %s, which is for oidc%s" $provider.id . (ternary ". Use saml.subjectAttribute" "" (eq . "subjectClaim"))) }}
{{- end }}
{{- end }}
{{- if has (.saml).metadataKey (list "cookie-key" "recovery-key") }}
{{- fail (printf "server.auth.providers: saml.metadataKey can't be %s, which has another purpose" .saml.metadataKey) }}
{{- end }}
{{- $metadata = append $metadata (include "sartor.signIn.metadataKey" .) }}
{{- else }}
{{- if or (.saml).metadataKey (.saml).subjectAttribute }}
{{- fail (printf "server.auth.providers: %s has settings for saml, but not type: saml" .id) }}
{{- end }}
{{- if not .clientID }}
{{- fail (printf "server.auth.providers: %s needs clientID" .id) }}
{{- end }}
{{- if not (regexMatch "^https?://[^?#\\s]+$" .issuer) }}
{{- fail (printf "server.auth.providers: the issuer of %s is %q, but it has to be an address such as https://idp.example.com" .id .issuer) }}
{{- end }}
{{- if has .clientSecretKey (list "cookie-key" "recovery-key") }}
{{- fail (printf "server.auth.providers: clientSecretKey can't be %s, which has another purpose" .clientSecretKey) }}
{{- end }}
{{- $keys = append $keys (include "sartor.signIn.clientSecretKey" .) }}
{{- end }}
{{- if (.scim).enabled }}
{{- $tokens = concat $tokens (include "sartor.signIn.scimTokenKeys" . | fromJsonArray) }}
{{- end }}
{{- end }}
{{- range $i, $token := $tokens }}
{{- if or (has $token (list "cookie-key" "recovery-key")) (has $token (concat $keys $metadata)) (has $token (slice $tokens 0 $i)) }}
{{- fail (printf "server.auth.providers: each SCIM token needs a key of its own in the Secret, but %s has another purpose too" $token) }}
{{- end }}
{{- end }}
{{- $admin := $a.adminGroup | default dict }}
{{- if not $admin.id }}
{{- fail "server.auth.adminGroup.id is missing: the group whose members are admins. Without it, nobody could give others rights" }}
{{- end }}
{{- if not (has ($admin.provider | default "") $ids) }}
{{- fail (printf "server.auth.adminGroup.provider is %q, but it has to be the id of one in server.auth.providers: %s" ($admin.provider | default "") (join ", " $ids)) }}
{{- end }}
{{- $mcp := $a.mcp | default dict }}
{{- if $mcp.provider }}
{{- if not (has $mcp.provider $ids) }}
{{- fail (printf "server.auth.mcp.provider is %q, but it has to be the id of one in server.auth.providers: %s" $mcp.provider (join ", " $ids)) }}
{{- end }}
{{- range $a.providers }}
{{- if and (eq .id $mcp.provider) (include "sartor.signIn.isSAML" .) }}
{{- fail (printf "server.auth.mcp.provider is %q, which has type saml, but MCP clients can only sign in with oidc" .id) }}
{{- end }}
{{- end }}
{{- if has ($mcp.scope | default "") (list "" "openid" "profile" "email" "offline_access") }}
{{- fail (printf "server.auth.mcp.scope is %q, but it has to be a scope that the identity provider only gives to tokens for Sartor" ($mcp.scope | default "")) }}
{{- end }}
{{- else if or $mcp.scope $mcp.resource $mcp.audience $mcp.authorizationServer }}
{{- fail "server.auth.mcp.provider is missing: the id of the identity provider where MCP clients sign in" }}
{{- end }}
{{- if .Values.ui.enabled }}
{{- $u := .Values.ui }}
{{- if or $u.apiKey.existingSecret $u.apiKey.value }}
{{- fail "with server.auth.enabled the UI must not send an API key, because everybody would be the same person: remove ui.apiKey.existingSecret and ui.apiKey.value" }}
{{- end }}
{{- if $u.apiUrl }}
{{- fail "with server.auth.enabled the UI needs the server of this release: remove ui.apiUrl" }}
{{- end }}
{{- range $u.extraEnv }}
{{- if has .name (list "SARTOR_API_KEY" "SARTOR_MAX_ROLE") }}
{{- fail (printf "ui.extraEnv must not set %s with server.auth.enabled, because everybody has their own rights" .name) }}
{{- end }}
{{- end }}
{{- if $u.ingress.enabled }}
{{- $host := regexReplaceAll "^https?://|:[0-9]+$" $url "" | lower }}
{{- $hosts := list }}
{{- $found := false }}
{{- range $u.ingress.hosts }}
{{- $hosts = append $hosts .host }}
{{- if or (not .host) (eq .host $host) (and (hasPrefix "*." .host) (eq (trimPrefix "*" .host) (regexReplaceAll "^[^.]+" $host ""))) }}
{{- $found = true }}
{{- end }}
{{- end }}
{{- if not $found }}
{{- fail (printf "server.auth.publicURL is %s, but ui.ingress.hosts has only %s. People would come back to an address without the UI" $url (join ", " $hosts)) }}
{{- end }}
{{- end }}
{{- end }}
{{- if $a.caSecret }}
{{- range .Values.server.extraEnv }}
{{- if eq .name "SSL_CERT_DIR" }}
{{- fail "server.extraEnv must not set SSL_CERT_DIR with server.auth.caSecret, which sets it" }}
{{- end }}
{{- end }}
{{- end }}
{{- if include "sartor.hasCluster" . }}
{{- $ns := include "sartor.namespace" . }}
{{- $secret := lookup "v1" "Secret" $ns $a.existingSecret }}
{{- if not $secret }}
{{- fail (printf "server.auth.existingSecret: there is no Secret %s in the namespace %s. Create it with the keys cookie-key and %s" $a.existingSecret $ns (join ", " (concat $keys $metadata))) }}
{{- end }}
{{- $data := $secret.data | default dict }}
{{- range $keys }}
{{- if not (get $data . | b64dec | trim) }}
{{- fail (printf "server.auth.existingSecret: the Secret %s needs the key %s with the client secret of the identity provider" $a.existingSecret .) }}
{{- end }}
{{- end }}
{{- range $metadata }}
{{- if not (get $data . | b64dec | trim) }}
{{- fail (printf "server.auth.existingSecret: the Secret %s needs the key %s with the SAML metadata of the identity provider, as XML" $a.existingSecret .) }}
{{- end }}
{{- end }}
{{- range $tokens }}
{{- if lt (get $data . | b64dec | trim | len) 32 }}
{{- fail (printf "server.auth.existingSecret: the Secret %s needs the key %s with the SCIM token, at least 32 random characters" $a.existingSecret .) }}
{{- end }}
{{- end }}
{{- if lt (get $data "cookie-key" | b64dec | trim | len) 32 }}
{{- fail (printf "server.auth.existingSecret: the Secret %s needs the key cookie-key with at least 32 random characters, such as the output of \"openssl rand -hex 32\"" $a.existingSecret) }}
{{- end }}
{{- if hasKey $data "recovery-key" }}
{{- if lt (get $data "recovery-key" | b64dec | trim | len) 32 }}
{{- fail (printf "server.auth.existingSecret: the key recovery-key of the Secret %s needs at least 32 random characters. Remove the key when you don't need it" $a.existingSecret) }}
{{- end }}
{{- end }}
{{- with $a.caSecret }}
{{- if not (get ((lookup "v1" "Secret" $ns .).data | default dict) "ca.crt") }}
{{- fail (printf "server.auth.caSecret: there is no Secret %s with the key ca.crt in the namespace %s" . $ns) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
