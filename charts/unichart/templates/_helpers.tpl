{{/* Define the base name */}}
{{- define "app.name" -}}
{{- if .Values.nameOverride }}
{{- .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- else }}
{{- printf "%s-%s" .Release.Name .Chart.Name | trunc 63 | trimSuffix "-" -}}
{{- end }}
{{- end }}

{{/* Define the full name - Defined but not used */}}
{{- define "app.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" (include "app.name" .) .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end }}

{{/* Define common metadata labels */}}
{{- define "app.labels" -}}
app.kubernetes.io/name: "{{ include "app.name" . }}"
app.kubernetes.io/instance: "{{ .Release.Name }}"
{{- with .Chart.AppVersion }}
app.kubernetes.io/version: "{{ . }}"
{{- end }}
{{- end }}

{{/*
Define common selector labels with dynamic role.
Usage: include "app.selectorLabels" (dict "role" "app" "context" .)
*/}}
{{- define "app.selectorLabels" -}}
app.kubernetes.io/name: {{ include "app.name" .context }}
app.kubernetes.io/role: {{ .role }}
{{- end }}

{{/* Define db hostname, using the configured value if provided */}}
{{- define "app.database" -}}
{{- if .Values.database.host -}}
{{ .Values.database.host }}
{{- else -}}
{{ printf "%s-db" (include "app.name" .) }}
{{- end -}}
{{- end }}

{{/*
Opt-in hardening (app.security / database.security). Arguments for the helpers below:
(dict "role" "app"|"database" "context" .)

"app.validateSecurity" rejects ignored or unsupported settings.
*/}}
{{- define "app.validateSecurity" -}}
{{- $values := .context.Values -}}
{{- $sec := (index $values .role).security | default dict -}}
{{- if not $sec.enabled -}}
  {{- if or (kindIs "bool" $sec.hostUsers) $sec.podSecurityContext $sec.securityContext $sec.scratchDirs -}}
    {{- fail (printf "%s.security settings require %s.security.enabled=true" .role .role) -}}
  {{- end -}}
{{- else -}}
  {{- if and (eq .role "database") (($values.database.securityContext).enabled) -}}
    {{- fail "database.security and database.securityContext are mutually exclusive" -}}
  {{- end -}}
  {{- if and (eq .role "app") (kindIs "bool" $sec.hostUsers) (not $sec.hostUsers) -}}
    {{- $p := $values.persistence.app | default dict -}}
    {{- if and $p.enabled (not $p.existingClaim) (not $p.storageClassName) -}}
      {{- fail "app.security.hostUsers=false is not supported on NFS volumes (no idmapped mounts)" -}}
    {{- end -}}
  {{- end -}}
  {{- range $sec.scratchDirs -}}
    {{- if not (and .mountPath .sizeLimit) -}}
      {{- fail "security.scratchDirs entries require mountPath and sizeLimit" -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- end }}

{{/* Pod-level fields: baseline, with podSecurityContext merged on top */}}
{{- define "app.podSecurity" -}}
{{- $sec := (index .context.Values .role).security | default dict -}}
{{- if $sec.enabled -}}
automountServiceAccountToken: false
{{- if kindIs "bool" $sec.hostUsers }}
hostUsers: {{ $sec.hostUsers }}
{{- end }}
securityContext:
  {{- $baseline := dict "seccompProfile" (dict "type" "RuntimeDefault") }}
  {{- toYaml (mergeOverwrite $baseline (deepCopy ($sec.podSecurityContext | default dict))) | nindent 2 }}
{{- end -}}
{{- end }}

{{/* Container-level securityContext: baseline, with securityContext merged on top */}}
{{- define "app.containerSecurity" -}}
{{- $sec := (index .context.Values .role).security | default dict -}}
{{- if $sec.enabled -}}
securityContext:
  {{- $baseline := dict "allowPrivilegeEscalation" false "capabilities" (dict "drop" (list "ALL")) }}
  {{- toYaml (mergeOverwrite $baseline (deepCopy ($sec.securityContext | default dict))) | nindent 2 }}
{{- end -}}
{{- end }}

{{/* In-memory scratch directories */}}
{{- define "app.scratchVolumes" -}}
{{- $sec := (index .context.Values .role).security | default dict -}}
{{- if $sec.enabled -}}
{{- range $i, $dir := $sec.scratchDirs }}
- name: scratch-{{ $i }}
  emptyDir:
    medium: Memory
    sizeLimit: {{ $dir.sizeLimit }}
{{- end }}
{{- end -}}
{{- end }}

{{- define "app.scratchMounts" -}}
{{- $sec := (index .context.Values .role).security | default dict -}}
{{- if $sec.enabled -}}
{{- range $i, $dir := $sec.scratchDirs }}
- name: scratch-{{ $i }}
  mountPath: {{ $dir.mountPath }}
{{- end }}
{{- end -}}
{{- end }}

{{/* Returns the db headless service name */}}
{{- define "app.dbHeadlessServiceName" -}}
{{ include "app.name" . }}-db-headless
{{- end }}

{{/* Returns the db service name */}}
{{- define "app.dbServiceName" -}}
{{- if .Values.db.serviceName -}}
{{ .Values.db.serviceName | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{ include "app.name" . }}-db
{{- end -}}
{{- end }}

{{/*
Capacity of the database PV. Once the PV is bound, the CSI resizer owns its capacity:
raising it here before the PVC would make the resizer skip growing the disk.
*/}}
{{- define "app.dbVolumeCapacity" -}}
{{- $pv := lookup "v1" "PersistentVolume" "" (printf "%s-db" (include "app.name" .)) -}}
{{- if and $pv (eq ($pv.status.phase | default "") "Bound") -}}
{{- index $pv.spec.capacity "storage" -}}
{{- else -}}
{{- .Values.persistence.database.size -}}
{{- end -}}
{{- end }}

{{/*
Define the name used for the app's own PV/PVC (Deployment side only).
The StatefulSet no longer needs a name here: its DB volume is created
per-replica via volumeClaimTemplates and named automatically by Kubernetes
(db-storage-<statefulset-name>-<ordinal>).
*/}}
{{- define "app.appPersistenceName" -}}
{{- if .Values.persistence.app.name -}}
{{ .Values.persistence.app.name }}
{{- else -}}
{{ printf "%s-app-data" (include "app.name" .) }}
{{- end -}}
{{- end }}
