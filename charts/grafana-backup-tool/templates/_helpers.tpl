{{/*
Expand the name of the chart.
*/}}
{{- define "grafana-backup-tool.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a release-scoped fullname. Using the release name keeps separate
environments from overwriting each other's ConfigMap/Secret/CronJob.
*/}}
{{- define "grafana-backup-tool.fullname" -}}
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
{{- define "grafana-backup-tool.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Namespace for all resources. Defaults to the Helm release namespace.
*/}}
{{- define "grafana-backup-tool.namespace" -}}
{{- .Release.Namespace }}
{{- end }}

{{/*
Common labels.
*/}}
{{- define "grafana-backup-tool.labels" -}}
{{- $labels := include "grafana-backup-tool.selectorLabels" . | fromYaml }}
{{- $_ := set $labels "helm.sh/chart" (include "grafana-backup-tool.chart" .) }}
{{- if .Chart.AppVersion }}
{{- $_ := set $labels "app.kubernetes.io/version" .Chart.AppVersion }}
{{- end }}
{{- $_ := set $labels "app.kubernetes.io/managed-by" .Release.Service }}
{{- $labels = merge $labels (deepCopy (.Values.commonLabels | default dict)) }}
{{- toYaml $labels }}
{{- end }}

{{/*
Selector labels.
*/}}
{{- define "grafana-backup-tool.selectorLabels" -}}
app.kubernetes.io/name: {{ include "grafana-backup-tool.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Container image, honouring digest and defaulting the tag to appVersion.
*/}}
{{- define "grafana-backup-tool.image" -}}
{{- if .Values.image.digest }}
{{- printf "%s@%s" .Values.image.repository .Values.image.digest }}
{{- else }}
{{- printf "%s:%s" .Values.image.repository (.Values.image.tag | default .Chart.AppVersion) }}
{{- end }}
{{- end }}

{{/*
Name of the generated or existing Secret.
*/}}
{{- define "grafana-backup-tool.secretName" -}}
{{- if .Values.secret.useExisting }}
{{- required "secret.existingSecret is required when secret.useExisting=true" .Values.secret.existingSecret }}
{{- else }}
{{- .Values.secret.name | default (include "grafana-backup-tool.fullname" .) }}
{{- end }}
{{- end }}

{{/*
ServiceAccount name.
*/}}
{{- define "grafana-backup-tool.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- .Values.serviceAccount.name | default (include "grafana-backup-tool.fullname" .) }}
{{- else }}
{{- .Values.serviceAccount.name | default "default" }}
{{- end }}
{{- end }}

{{/*
Effective backup directory inside the container.
*/}}
{{- define "grafana-backup-tool.backupDir" -}}
{{- if .Values.backup.dir -}}
{{ .Values.backup.dir }}
{{- else if .Values.backup.persistence.enabled -}}
{{ .Values.backup.persistence.mountPath }}
{{- else -}}
_OUTPUT_
{{- end -}}
{{- end }}

{{/*
Environment sources shared by backup and restore pods.
*/}}
{{- define "grafana-backup-tool.envFrom" -}}
- configMapRef:
    name: {{ include "grafana-backup-tool.fullname" . }}
- secretRef:
    name: {{ include "grafana-backup-tool.secretName" . }}
{{- with .Values.extraEnvFrom }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/*
Volume mounts shared by backup and restore containers.
*/}}
{{- define "grafana-backup-tool.volumeMounts" -}}
{{- if or .Values.backup.persistence.enabled .Values.extraVolumeMounts }}
volumeMounts:
  {{- if .Values.backup.persistence.enabled }}
  - name: backup
    mountPath: {{ .Values.backup.persistence.mountPath }}
  {{- end }}
  {{- with .Values.extraVolumeMounts }}
  {{- toYaml . | nindent 2 }}
  {{- end }}
{{- end }}
{{- end }}

{{/*
Volumes shared by backup and restore pods.
*/}}
{{- define "grafana-backup-tool.volumes" -}}
{{- if or .Values.backup.persistence.enabled .Values.extraVolumes }}
volumes:
  {{- if .Values.backup.persistence.enabled }}
  - name: backup
    persistentVolumeClaim:
      claimName: {{ .Values.backup.persistence.existingClaim | default (include "grafana-backup-tool.fullname" .) }}
  {{- end }}
  {{- with .Values.extraVolumes }}
  {{- toYaml . | nindent 2 }}
  {{- end }}
{{- end }}
{{- end }}

{{/*
Pod template shared by the CronJob and the restore Job.

Usage:
  include "grafana-backup-tool.podTemplate" (dict
    "root" .
    "args" (list "save")
    "podLabels" .Values.cronjob.podLabels
    "podAnnotations" .Values.cronjob.podAnnotations
  )
*/}}
{{- define "grafana-backup-tool.podTemplate" -}}
{{- $root := .root -}}
{{- $podLabels := merge (include "grafana-backup-tool.selectorLabels" $root | fromYaml) (deepCopy ($root.Values.commonLabels | default dict)) (deepCopy (.podLabels | default dict)) -}}
{{- $podAnnotations := dict "checksum/config" (include (print $root.Template.BasePath "/configmap.yaml") $root | sha256sum) -}}
{{- if not $root.Values.secret.useExisting -}}
{{- $_ := set $podAnnotations "checksum/secret" (include (print $root.Template.BasePath "/secret.yaml") $root | sha256sum) -}}
{{- end -}}
{{- $podAnnotations = merge $podAnnotations (deepCopy (.podAnnotations | default dict)) -}}
metadata:
  labels:
    {{- toYaml $podLabels | nindent 4 }}
  annotations:
    {{- toYaml $podAnnotations | nindent 4 }}
spec:
  restartPolicy: {{ $root.Values.cronjob.restartPolicy }}
  serviceAccountName: {{ include "grafana-backup-tool.serviceAccountName" $root }}
  automountServiceAccountToken: {{ $root.Values.serviceAccount.automountServiceAccountToken }}
  {{- with $root.Values.imagePullSecrets }}
  imagePullSecrets:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  securityContext:
    {{- toYaml $root.Values.cronjob.podSecurityContext | nindent 4 }}
  containers:
    - name: {{ $root.Chart.Name }}
      image: {{ include "grafana-backup-tool.image" $root | quote }}
      imagePullPolicy: {{ $root.Values.image.pullPolicy }}
      command:
        {{- toYaml (list "grafana-backup") | nindent 8 }}
      args:
        {{- toYaml .args | nindent 8 }}
      envFrom:
        {{- include "grafana-backup-tool.envFrom" $root | nindent 8 }}
      {{- with $root.Values.extraEnv }}
      env:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- include "grafana-backup-tool.volumeMounts" $root | nindent 6 }}
      securityContext:
        {{- toYaml $root.Values.cronjob.securityContext | nindent 8 }}
      resources:
        {{- toYaml $root.Values.cronjob.resources | nindent 8 }}
  {{- include "grafana-backup-tool.volumes" $root | nindent 2 }}
  {{- with $root.Values.cronjob.nodeSelector }}
  nodeSelector:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with $root.Values.cronjob.tolerations }}
  tolerations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with $root.Values.cronjob.affinity }}
  affinity:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with $root.Values.cronjob.priorityClassName }}
  priorityClassName: {{ . | quote }}
  {{- end }}
  {{- with $root.Values.cronjob.topologySpreadConstraints }}
  topologySpreadConstraints:
    {{- toYaml . | nindent 4 }}
  {{- end }}
{{- end }}
