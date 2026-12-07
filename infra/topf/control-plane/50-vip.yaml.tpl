{{- $mgmt := get (get .Data "networking" | default dict) "mgmt" | default dict }}
{{- if get $mgmt "vip" }}
{{- $bond := get $mgmt "bond" | default dict }}
apiVersion: v1alpha1
kind: Layer2VIPConfig
name: {{ get $mgmt "vip" | quote }}
link: {{ if get $bond "enabled" }}bond1{{ else }}{{ get $mgmt "link" }}{{ end }}
{{- end }}
