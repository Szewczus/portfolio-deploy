{{/*
Etykiety do wybierania podów (selector).
Po utworzeniu Deploymentu NIE DA SIĘ ich zmienić, dlatego są tylko te, które nigdy się nie zmieniają.
Użycie: include "portfolio.selectorLabels" (dict "root" . "component" "backend")
*/}}
{{- define "portfolio.selectorLabels" -}}
app.kubernetes.io/name: {{ .root.Chart.Name }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end }}

{{/*
Pełne etykiety na każdym obiekcie: selector + informacje dodatkowe.
*/}}
{{- define "portfolio.labels" -}}
{{ include "portfolio.selectorLabels" . }}
app.kubernetes.io/version: {{ .root.Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .root.Release.Service }}
helm.sh/chart: {{ .root.Chart.Name }}-{{ .root.Chart.Version }}
{{- end }}

{{/*
Nazwa Secretu z hasłami: gotowy (existingSecret) albo ten tworzony przez chart.
*/}}
{{- define "portfolio.secretName" -}}
{{- .Values.existingSecret | default (printf "%s-secrets" .Release.Name) -}}
{{- end }}