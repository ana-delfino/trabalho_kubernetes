{{/* Nome base dos objetos: o nome do release (ex.: guess-game) */}}
{{- define "gg.fullname" -}}
{{- .Release.Name | trunc 50 | trimSuffix "-" -}}
{{- end -}}

{{/* Labels comuns a todos os objetos */}}
{{- define "gg.labels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end -}}

{{/* Seletor de um componente. Uso: include "gg.selector" (dict "ctx" . "component" "backend") */}}
{{- define "gg.selector" -}}
app.kubernetes.io/name: {{ .ctx.Chart.Name }}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{/* Imagem do Docker Hub do aluno. Uso: include "gg.image" (dict "ctx" . "image" .Values.backend.image) */}}
{{- define "gg.image" -}}
{{ .ctx.Values.dockerhubUser }}/{{ .image.name }}:{{ .image.tag }}
{{- end -}}

{{/* securityContext comum aos containers: sem root, sem escalar privilégio, sem capabilities */}}
{{- define "gg.containerSecurity" -}}
allowPrivilegeEscalation: false
runAsNonRoot: true
capabilities:
  drop: ["ALL"]
seccompProfile:
  type: RuntimeDefault
{{- end -}}
