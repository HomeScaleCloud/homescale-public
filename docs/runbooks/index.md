# Runbooks

Runbooks for alerts fired by Prometheus. Each alert links back to this page via its `runbook_url` annotation.

## ArgoCD

| Alert | Severity |
|-------|----------|
| [ArgoAppStuck](argo-app-stuck.md) | warning |

## Kyverno

| Alert | Severity |
|-------|----------|
| [KyvernoAdmissionCriticalLatency](kyverno-admission-critical-latency.md) | critical |
| [KyvernoPolicyHighRejectionRate](kyverno-policy-high-rejection-rate.md) | critical |
| [KyvernoAdmissionHighLatency](kyverno-admission-high-latency.md) | warning |
| [KyvernoPolicyExecutionHighLatency](kyverno-policy-execution-high-latency.md) | warning |
| [KyvernoPolicyHighViolationRate](kyverno-policy-high-violation-rate.md) | warning |

## Metrics Aggregator

| Alert | Severity |
|-------|----------|
| [MetricsAggregatorIngestionStopped](metrics-aggregator-ingestion-stopped.md) | critical |
| [ClusterMetricsMissing](cluster-metrics-missing.md) | critical |

## PDU

| Alert | Severity |
|-------|----------|
| [ApcPduOffline](apc-pdu-offline.md) | critical |
| [ApcPduVoltageCritical](apc-pdu-voltage-critical.md) | critical |
| [ApcPduBankNearOverload](apc-pdu-bank-near-overload.md) | critical |
| [ApcPduBankLoadHigh](apc-pdu-bank-load-high.md) | critical |
| [ApcPduVoltageWarning](apc-pdu-voltage-warning.md) | warning |

## VolSync

| Alert | Severity |
|-------|----------|
| [VolSyncMissedBackupInterval](volsync-missed-backup-interval.md) | critical |
| [VolSyncMoverJobFailed](volsync-mover-job-failed.md) | critical |
| [VolSyncControllerDown](volsync-controller-down.md) | critical |

## Tailscale

| Alert | Severity |
|-------|----------|
| [TailscaleOperatorDown](tailscale-operator-down.md) | critical |
| [TailscaleProxyGroupNotReady](tailscale-proxygroup-not-ready.md) | critical |
| [TailscaleProxyClassNotReady](tailscale-proxyclass-not-ready.md) | warning |

## Longhorn

| Alert | Severity |
|-------|----------|
| [LonghornVolumeFaulted](longhorn-volume-faulted.md) | critical |
| [LonghornVolumeDegraded](longhorn-volume-degraded.md) | warning |
| [LonghornVolumeSpaceFilling](longhorn-volume-space-filling.md) | warning |
| [LonghornDiskFailed](longhorn-disk-failed.md) | critical |
| [LonghornDiskNotReady](longhorn-disk-not-ready.md) | critical |
| [LonghornDiskStorageWarning](longhorn-disk-storage-warning.md) | warning |
| [LonghornDiskStorageCritical](longhorn-disk-storage-critical.md) | critical |
| [LonghornNodeDown](longhorn-node-down.md) | critical |
| [LonghornNodeNotReady](longhorn-node-not-ready.md) | critical |
| [LonghornNodeStorageWarning](longhorn-node-storage-warning.md) | warning |
