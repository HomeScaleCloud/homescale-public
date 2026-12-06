{{- $cluster := get .Data "cluster" | default dict }}
{{- if not (get $cluster "shortName") }}{{ fail "declare data.cluster.shortName for this cluster" }}{{ end }}
apiVersion: v1alpha1
kind: KubeTalosAPIAccessConfig
allowedRoles:
  - os:reader
  - os:operator
  - os:admin
allowedKubernetesNamespaces:
  - talos-api
---
machine:
  certSANs:
    - {{ printf "api.talos.%REDACTED" $cluster.shortName | quote }}
