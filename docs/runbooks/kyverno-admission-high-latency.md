# KyvernoAdmissionHighLatency

**Severity:** Warning
**Alert:** `KyvernoAdmissionHighLatency`
**Dashboard:** [Kyverno](https://REDACTED/d/kyverno)

## What this means

The p99 admission review latency (how long Kyverno's admission controller takes to evaluate and respond to a webhook call) has been above 1 second for 5 minutes. Kubernetes hard-times out admission webhooks at 10s, so this is an early warning before requests start actually failing — every `kubectl apply`/ArgoCD sync that touches a resource Kyverno's webhook matches is slower than normal.

## Common causes

| Cause | Fix |
|---|---|
| Too many policies, or policies with expensive CEL expressions, matching the same resource | Check the Kyverno dashboard's Policy Pass/Fail Breakdown and Policy Execution Duration panels for which policy is slow |
| Admission controller under-resourced or CPU-throttled | `kubectl -n kyverno top pod -l app.kubernetes.io/component=admission-controller` |
| A large batch of resources being created/updated at once (e.g. a big ArgoCD sync) | Check `kubectl -n kyverno get events` and the Admission Requests panel for a spike in request volume around the alert time |
| A slow external call inside a policy (e.g. an API call or image registry lookup) | Check which policies use `context.apiCall`/image verification and whether their target is slow/unreachable |

## Remediation

1. Open the [Kyverno dashboard](https://REDACTED/d/kyverno) and check the Performance row for which policy's execution duration is elevated.
2. `kubectl -n kyverno top pod -l app.kubernetes.io/component=admission-controller` — check for CPU throttling or memory pressure.
3. If one specific policy is the culprit, review its CEL expression for anything that scales poorly (e.g. iterating large lists, expensive string operations).
4. If it's broad/every policy is slower, consider scaling up `kyverno-admission-controller`'s replica count or resource requests.
5. This is a warning-level alert — no immediate action is required unless it escalates to `KyvernoAdmissionCriticalLatency`.
