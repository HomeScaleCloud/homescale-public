{{- $networking := get .Data "networking" | default dict }}
{{- $mgmt := get $networking "mgmt" | default dict }}
{{- $gateway := get $mgmt "gateway" }}
{{- if not $gateway }}{{ fail "declare the default gateway in data.networking.mgmt.gateway" }}{{ end }}
{{- $nodeMgmt := get (get .Node.Data "networking" | default dict) "mgmt" | default dict }}
{{- $nameservers := get $nodeMgmt "nameservers" | default (get $mgmt "nameservers") }}
{{- if not $nameservers }}{{ fail "declare DNS servers explicitly in data.networking.mgmt.nameservers" }}{{ end }}
{{- $subnets := get $networking "subnets" | default dict }}
{{- $nodeSubnet := get $subnets "node" }}
{{- if not (hasKey $mgmt "bond") }}{{ fail "declare data.networking.mgmt.bond.enabled for this cluster" }}{{ end }}
{{- $bond := get $mgmt "bond" }}
{{- if not (hasKey $bond "enabled") }}{{ fail "declare data.networking.mgmt.bond.enabled for this cluster" }}{{ end }}
{{- if get $bond "enabled" }}
{{- if not (get $bond "links") }}{{ fail "declare NIC names in data.networking.mgmt.bond.links" }}{{ end }}
apiVersion: v1alpha1
kind: BondConfig
name: bond1
links: {{ toPrettyJson (get $bond "links") }}
bondMode: 802.3ad
xmitHashPolicy: layer3+4
lacpRate: fast
miimon: 100
addresses:
  - address: {{ .Node.IP }}/{{ last (splitList "/" $nodeSubnet) }}
routes:
  - gateway: {{ $gateway }}
---
apiVersion: v1alpha1
kind: VLANConfig
name: bond1.241
vlanID: 241
parent: bond1
---
apiVersion: v1alpha1
kind: VLANConfig
name: bond1.271
vlanID: 271
parent: bond1
{{- else }}
{{- if not (get $mgmt "link") }}{{ fail "declare the interface name in data.networking.mgmt.link" }}{{ end }}
apiVersion: v1alpha1
kind: LinkConfig
name: {{ get $mgmt "link" }}
up: true
addresses:
  - address: {{ .Node.IP }}/{{ last (splitList "/" $nodeSubnet) }}
routes:
  - gateway: {{ $gateway }}
{{- end }}
---
apiVersion: v1alpha1
kind: ResolverConfig
nameservers:
  {{- range $nameservers }}
  - address: {{ . | quote }}
  {{- end }}
