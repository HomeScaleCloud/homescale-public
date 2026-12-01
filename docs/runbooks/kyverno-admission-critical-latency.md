# KyvernoAdmissionCriticalLatency

**Severity:** Critical
**Alert:** `KyvernoAdmissionCriticalLatency`
**Dashboard:** [Kyverno](https://REDACTED/d/kyverno)

## What this means

The p99 admission review latency has been above 5 seconds for 5 minutes. Kubernetes hard-times out admission webhooks at 10s — at this latency, requests for resources Kyverno's webhook matches are at real risk of timing out and failing outright, cluster-wide. This is the same condition as `KyvernoAdmissionHighLatency` but severe enough to be actively breaking things, not just slow.

## Common causes

| Cause | Fix |
|---|---|
| Same causes as `KyvernoAdmissionHighLatency`, just worse | See that runbook's table first |
| Admission controller pod crash-looping or OOMKilled | `kubectl -n kyverno get pods -l app.kubernetes.io/component=admission-controller` |
| Kubernetes apiserver itself under load, slowing every webhook round trip | Check overall apiserver latency/health, not just Kyverno |
| A policy stuck in a retry loop against an unreachable external dependency | Check `context.apiCall`/image verification policies for ones pointing at something currently down |

## Remediation

1. `kubectl -n kyverno get pods -l app.kubernetes.io/component=admission-controller` — confirm pods are `Running`, not restarting or pending.
2. If requests are actively failing cluster-wide (ArgoCD syncs stuck, `kubectl apply` timing out), this takes priority over root-causing the slow policy — consider whether a specific policy's `failurePolicy` or scope should be temporarily narrowed to stop the bleeding.
3. Follow `KyvernoAdmissionHighLatency`'s remediation steps to find the actual slow policy/resource.
4. If the admission controller itself is unhealthy (crash-looping, OOMKilled), restarting it (`kubectl -n kyverno rollout restart deployment kyverno-admission-controller`) is safe — it's a stateless Deployment with multiple replicas, so a rolling restart doesn't create an admission-control gap.
