# KyvernoPolicyHighViolationRate

**Severity:** Warning
**Alert:** `KyvernoPolicyHighViolationRate`
**Dashboard:** [Kyverno](https://REDACTED/d/kyverno)

## What this means

A policy in `Audit` mode (named in `$labels.policy_name`) has logged more than 50% of the requests it validated as violations over the last 5 minutes, with at least 5 requests evaluated in that window. Nothing is being blocked — Audit mode only logs — but this is exactly the signal to watch before flipping a policy to `Deny`, or may indicate unexpected drift in whatever the policy matches.

## Common causes

| Cause | Fix |
|---|---|
| The policy is new/recently added and most matched resources haven't been migrated to comply yet | Expected during a migration - see `apps/kro/templates/rgd-tailscale-gateway.yaml`'s own migration history for the pattern of using Audit mode while cutting apps over, then flipping to Deny once clean |
| A recent change broke compliance for resources that were previously fine | Check recent commits touching the matched app(s) |
| The policy itself is too broad or has a bug making it flag things it shouldn't | Review the policy's `matchConstraints`/`validations` CEL expressions |

## Remediation

1. Open the [Kyverno dashboard](https://REDACTED/d/kyverno)'s Policy Pass/Fail Breakdown table, filtered to the alerting policy.
2. `kubectl get events -A --field-selector reason=PolicyViolation | grep <policy_name>` to find which specific resources are triggering it.
3. If this is a known in-progress migration (policy intentionally in Audit mode while apps get fixed one by one), no action needed beyond tracking progress - this alert is doing its job.
4. If it's unexpected, fix the non-compliant resource(s) or the policy, whichever is actually wrong.
5. Do not flip this policy to `Deny` while it's still showing a high violation rate for resources that haven't been fixed yet - that would start actively rejecting them.
