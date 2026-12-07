cluster:
  etcd:
    advertisedSubnets:
      - {{ .Data.networking.subnets.node }}
