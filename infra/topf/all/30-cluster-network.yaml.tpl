apiVersion: v1alpha1
kind: KubeNetworkConfig
podSubnets:
  {{- toPrettyJson .Data.networking.subnets.pod | nindent 2 }}
serviceSubnets:
  {{- toPrettyJson .Data.networking.subnets.service | nindent 2 }}
