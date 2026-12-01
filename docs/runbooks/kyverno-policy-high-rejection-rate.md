# KyvernoPolicyHighRejectionRate

**Severity:** Critical
**Alert:** `KyvernoPolicyHighRejectionRate`
**Dashboard:** [Kyverno](https://REDACTED/d/kyverno)

## What this means

A policy in `Deny` mode (named in `$labels.policy_name`) has rejected more than 50% of the requests it validated over the last 5 minutes, with at least 5 requests evaluated in that window (to avoid alerting on a single rejection out of two attempts). Deny mode means these rejections are real — whatever tried to create/update the matched resource(s) failed outright.

## Common causes

| Cause | Fix |
|---|---|
| A recent change to the policy itself made it stricter / introduced a bug | Check recent commits touching that policy's `apps/kyverno/templates/` or `apps/kro/templates/` file |
| A recent change to the app(s) the policy matches made them non-compliant | Check what changed in the matched app(s) around when the alert started firing |
| An app was migrated/renamed and its new form doesn't match an intentional exception in the policy | Check the policy's `matchConditions` for exceptions that may need updating |
| A new app/resource was added that was never meant to comply with this policy | Needs either a fix to the new resource, or an explicit, narrowly-scoped exception added to the policy (see existing exceptions in `apps/kyverno/templates/policy-tailscale-*.yaml` for the pattern) |

## Remediation

1. Open the [Kyverno dashboard](https://REDACTED/d/kyverno)'s Policy Pass/Fail Breakdown table, filtered to the alerting policy, to see the current fail count/percentage.
2. `kubectl get events -A --field-selector reason=PolicyViolation | grep <policy_name>` to find which specific resource(s) are being rejected.
3. Determine whether the rejection is correct (the resource genuinely violates policy and needs to be fixed) or the policy itself needs adjusting (too strict, missing an exception, stale after a migration).
4. If this is actively blocking a real deploy/sync (e.g. ArgoCD stuck `OutOfSync`), prioritize unblocking that over a thorough root-cause first.
