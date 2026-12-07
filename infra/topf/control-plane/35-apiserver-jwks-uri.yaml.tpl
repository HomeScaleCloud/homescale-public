{{- $mgmt := get (get .Data "networking" | default dict) "mgmt" | default dict }}
{{- if get $mgmt "vip" }}
apiVersion: v1alpha1
kind: KubeAPIServerConfig
extraArgs:
    service-account-jwks-uri: "https://{{ get $mgmt "vip" }}:6443/openid/v1/jwks"
{{- end }}
