{{/*
Name of the ConfigMap holding appConfig.files.
*/}}
{{- define "catalyst.configFilesName" -}}
catalyst-config-files
{{- end }}

{{/*
Extra projected-volume source for /etc/catalyst when appConfig.files is set.
Renders nothing otherwise, so the volume is the same as before.
*/}}
{{- define "catalyst.configFilesSource" -}}
{{- if .Values.appConfig.files -}}
- configMap:
    name: {{ include "catalyst.configFilesName" . }}
{{- end }}
{{- end }}

{{/*
Pod annotation that rolls pods when appConfig.files changes. Catalyst reads
its config only at boot.
*/}}
{{- define "catalyst.configFilesChecksum" -}}
{{- if .Values.appConfig.files -}}
checksum/config-files: {{ toJson .Values.appConfig.files | sha256sum }}
{{- end }}
{{- end }}
