# KyvernoPolicyExecutionHighLatency

**Severity:** Warning
**Alert:** `KyvernoPolicyExecutionHighLatency`
**Dashboard:** [Kyverno](https://REDACTED/d/kyverno)

## What this means

A specific policy's own p99 CEL evaluation time (not the whole admission review round trip — just this one policy's own rule evaluation) has been above 0.5 seconds for 5 minutes. The `$labels.policy_name` on the alert names which policy. Unlike `KyvernoAdmissionHighLatency` (which covers the whole webhook call and may include several policies), this one points directly at the slow policy.

## Common causes

| Cause | Fix |
|---|---|
| An expensive CEL expression (large list iteration, complex string matching, deeply nested field access) | Review that policy's `validations`/`readyWhen` CEL expressions in `apps/kro/templates/` or `apps/kyverno/templates/` for anything that scales with input size |
| The policy matches a very large or very frequently-updated resource (e.g. a big ConfigMap, or a resource type with high churn) | Check the resource kind(s) this policy's `matchConstraints` targets and how often they change |
| A `context.apiCall` or external lookup inside the policy is slow | Check whether the policy makes any external calls and whether that target is slow/unreachable |

## Remediation

1. Open the [Kyverno dashboard](https://REDACTED/d/kyverno)'s Policy Execution Duration (by policy) panel to confirm which policy and how long it's taking.
2. Find that policy's definition (search `apps/kyverno/templates/` and `apps/kro/templates/rgd-tailscale-gateway.yaml` for its `metadata.name`) and review its CEL expressions for anything expensive.
3. If the policy matches a resource kind with unexpectedly high churn, consider narrowing its `matchConstraints`/`matchConditions` to reduce how often it's evaluated.
4. This is a warning-level alert on a single policy, not the whole admission path — it won't by itself cause request timeouts unless it escalates into overall admission latency (see `KyvernoAdmissionHighLatency`).
