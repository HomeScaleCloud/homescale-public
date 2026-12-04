{{- if get .Data "vip" }}
apiVersion: v1alpha1
kind: KubeAPIServerConfig
extraArgs:
    service-account-jwks-uri: "https://{{ .Data.vip }}:6443/openid/v1/jwks"
{{- end }}
