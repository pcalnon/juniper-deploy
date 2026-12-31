{{/*
Juniper Helm chart — shared template helpers.
*/}}

{{/*
Chart name, truncated to 63 chars.
*/}}
{{- define "juniper.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Release-qualified fullname: <release>-juniper, truncated to 63 chars.
*/}}
{{- define "juniper.fullname" -}}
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
Chart label value: <name>-<version>.
*/}}
{{- define "juniper.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels applied to every resource.
*/}}
{{- define "juniper.labels" -}}
helm.sh/chart: {{ include "juniper.chart" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: juniper
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Selector labels (subset used in matchLabels).
Usage: include "juniper.selectorLabels" (dict "ctx" . "component" "data")
*/}}
{{- define "juniper.selectorLabels" -}}
app.kubernetes.io/name: {{ include "juniper.name" .ctx }}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end }}

{{/* ── Per-service fullnames ────────────────────────────────────────── */}}

{{- define "juniper.data.fullname" -}}
{{- printf "%s-data" (include "juniper.fullname" .) }}
{{- end }}

{{- define "juniper.cascor.fullname" -}}
{{- printf "%s-cascor" (include "juniper.fullname" .) }}
{{- end }}

{{- define "juniper.canopy.fullname" -}}
{{- printf "%s-canopy" (include "juniper.fullname" .) }}
{{- end }}

{{- define "juniper.worker.fullname" -}}
{{- printf "%s-worker" (include "juniper.fullname" .) }}
{{- end }}

{{- define "juniper.redis.fullname" -}}
{{- printf "%s-redis" (include "juniper.fullname" .) }}
{{- end }}

{{/* ── Secret name ──────────────────────────────────────────────────── */}}

{{/*
Resolves to the user-provided existingSecret or the chart-created secret name.
*/}}
{{- define "juniper.secretName" -}}
{{- if .Values.secrets.existingSecret }}
{{- .Values.secrets.existingSecret }}
{{- else }}
{{- include "juniper.fullname" . }}
{{- end }}
{{- end }}

{{/*
The Secret with Redis's ca.crt, tls.crt and tls.key: yours, or the one the chart makes.
*/}}
{{- define "juniper.redis.tlsSecretName" -}}
{{- .Values.redis.tls.existingSecret | default (printf "%s-tls" (include "juniper.redis.fullname" .)) }}
{{- end }}

{{/*
The Secret with the key that signs juniper-canopy's session cookies: yours, or the one the chart makes.
*/}}
{{- define "juniper.canopy.sessionSecretName" -}}
{{- (.Values.canopy.session).existingSecret | default (printf "%s-session" (include "juniper.canopy.fullname" .)) }}
{{- end }}

{{/* ── Computed service URLs ─────────────────────────────────────────── */}}

{{- define "juniper.data.serviceUrl" -}}
http://{{ include "juniper.data.fullname" . }}:{{ .Values.data.service.port }}
{{- end }}

{{- define "juniper.cascor.serviceUrl" -}}
http://{{ include "juniper.cascor.fullname" . }}:{{ .Values.cascor.service.port }}
{{- end }}

{{- define "juniper.cascor.wsUrl" -}}
ws://{{ include "juniper.cascor.fullname" . }}:{{ .Values.cascor.service.port }}/ws/v1/workers
{{- end }}

{{- define "juniper.redis.url" -}}
rediss://{{ include "juniper.redis.fullname" . }}:6379/0
{{- end }}

{{/* ── Pod security context ──────────────────────────────────────────── */}}

{{- define "juniper.podSecurityContext" -}}
runAsNonRoot: {{ .Values.securityContext.runAsNonRoot }}
runAsUser: {{ .Values.securityContext.runAsUser }}
runAsGroup: {{ .Values.securityContext.runAsGroup }}
fsGroup: {{ .Values.securityContext.fsGroup }}
{{- end }}

{{- define "juniper.containerSecurityContext" -}}
readOnlyRootFilesystem: {{ .Values.securityContext.readOnlyRootFilesystem }}
allowPrivilegeEscalation: {{ .Values.securityContext.allowPrivilegeEscalation }}
capabilities:
  drop:
    {{- toYaml .Values.securityContext.capabilities.drop | nindent 4 }}
{{- end }}

{{/* ── Image reference ───────────────────────────────────────────────── */}}

{{/*
Builds a fully-qualified image reference.
Usage: include "juniper.image" (dict "image" .Values.data.image "global" .Values.global)
*/}}
{{- define "juniper.image" -}}
{{- $registry := .image.registry | default .global.imageRegistry | default "" -}}
{{- if $registry }}
{{- printf "%s/%s:%s" $registry .image.repository (.image.tag | default "latest") }}
{{- else }}
{{- printf "%s:%s" .image.repository (.image.tag | default "latest") }}
{{- end }}
{{- end }}

{{/* ── Reachability (SEC-F22) ────────────────────────────────────────── */}}

{{/*
"true" when the chart publishes the service nowhere outside the cluster: a ClusterIP Service and
no Ingress. Empty otherwise.
Usage: include "juniper.private" .Values.canopy
*/}}
{{- define "juniper.private" -}}
{{- if and (eq .service.type "ClusterIP") (not .ingress.enabled) -}}true{{- end -}}
{{- end }}

{{/*
The JUNIPER_<SVC>_LOOPBACK_PUBLISH_ATTESTED entry of a container's env. juniper-cascor and
juniper-canopy refuse to bind 0.0.0.0 without an attestation of what protects the port. The chart
makes it only when its own settings do: the service is private, and a NetworkPolicy closes its
port to other pods, so the way in is `kubectl port-forward`, which listens on loopback. Otherwise
it says nothing, and the service refuses to start until the operator attests. A value in the
service's own `env` wins.

The chart cannot see whether the cluster's network plugin enforces NetworkPolicy.
Usage: include "juniper.loopbackAttestedEnv" (dict "ctx" . "svc" .Values.canopy "name" "JUNIPER_CANOPY_LOOPBACK_PUBLISH_ATTESTED")
*/}}
{{- define "juniper.loopbackAttestedEnv" -}}
{{- if and .ctx.Values.networkPolicies.enabled (include "juniper.private" .svc) (not (hasKey (.svc.env | default dict) .name)) -}}
# The chart publishes this port nowhere, and its NetworkPolicy closes it to other pods (SEC-F22).
- name: {{ .name }}
  value: "true"
{{- end -}}
{{- end }}

{{/* ── Authentication posture ────────────────────────────────────────── */}}

{{/*
Fails the render when auth.requireAuth is true and the chart-created Secret would
carry an empty key that the enabled services need. Three are server keys: a service
started with JUNIPER_<SVC>_REQUIRE_AUTH=true and no key refuses to start, so the
install could only crash-loop. Two are the keys the services present to each other:
without them the pods start and every call to the next service is refused, which
no probe reports. Failing here names the key instead.

It checks that a key is set, not that the keys agree: juniper_data_api_key must be
one of juniper_data_api_keys, and cascor_auth_token one of juniper_cascor_api_keys.

With secrets.create=false the keys live in a Secret the chart cannot read, and the
services' own startup check is the only guard.
*/}}
{{- define "juniper.validateAuth" -}}
{{- if and .Values.auth.requireAuth .Values.secrets.create }}
{{- $data := .Values.secrets.data | default dict }}
{{- $needed := list }}
{{- if .Values.data.enabled }}{{- $needed = append $needed (list "juniper_data_api_keys" "juniper-data would refuse to start") }}{{- end }}
{{- if .Values.cascor.enabled }}{{- $needed = append $needed (list "juniper_cascor_api_keys" "juniper-cascor would refuse to start") }}{{- end }}
{{- if .Values.canopy.enabled }}{{- $needed = append $needed (list "canopy_api_key" "juniper-canopy would refuse to start") }}{{- end }}
{{- if and .Values.data.enabled (or .Values.cascor.enabled .Values.canopy.enabled) }}{{- $needed = append $needed (list "juniper_data_api_key" "juniper-data would refuse every request from juniper-cascor and juniper-canopy (set it to one of the keys in juniper_data_api_keys)") }}{{- end }}
{{- if and .Values.cascor.enabled .Values.worker.enabled }}{{- $needed = append $needed (list "cascor_auth_token" "juniper-cascor would refuse every worker connection (set it to one of the keys in juniper_cascor_api_keys)") }}{{- end }}
{{- if .Values.redis.enabled }}{{- $needed = append $needed (list "redis_password" "Redis would accept every client without a password") }}{{- end }}
{{- range $needed }}
{{- $key := index . 0 }}
{{- if not (trim (toString (get $data $key | default ""))) }}
{{- fail (printf "auth.requireAuth is true but secrets.data.%s is empty, so %s. Set the key (--set-file secrets.data.%s=<file>, or a values file), or keep the keys in your own Secret (--set secrets.create=false --set secrets.existingSecret=<name>), or set auth.requireAuth=false to run WITHOUT authentication." $key (index . 1) $key) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/* ── Logging mode ──────────────────────────────────────────────────── */}}

{{/*
The JUNIPER_<APP>_LOG_MODE entry of a container's env: 12factor (records go to stdout,
where the container runtime keeps them) unless the Deployment mounts a logs volume.
A mode set in the service's own `env` values wins, except `custom` without a volume:
the root filesystem is read-only, so that service could not write its file.
Usage: include "juniper.logModeEnv" (dict "env" .Values.data.env "name" "JUNIPER_DATA_LOG_MODE" "logsVolume" false)
*/}}
{{- define "juniper.logModeEnv" -}}
{{- $mode := get (.env | default dict) .name | default (ternary "custom" "12factor" .logsVolume) -}}
{{- if and (eq (lower (toString $mode)) "custom") (not .logsVolume) -}}
{{- fail (printf "%s=custom writes a log file, and this Deployment mounts no logs volume. Leave it unset for 12factor. Only juniper-cascor has a volume to enable (cascor.persistence.logs.enabled=true)." .name) -}}
{{- end -}}
- name: {{ .name }}
  value: {{ $mode | quote }}
{{- end }}
