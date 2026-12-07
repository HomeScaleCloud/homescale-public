# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What This Repo Is

A GitOps monorepo for **HomeScale** — private Kubernetes clusters for personal/family use. ArgoCD watches this repo and reconciles all cluster state automatically on merge to `main`.

## Documentation

The `docs/` directory is published to GitHub Pages via MkDocs Material to https://REDACTED. **Update the docs whenever you make a change that affects user-facing behavior**, including:

- Adding, removing, or changing any field in an app's `Chart.yaml` annotations, `values.yaml`, `tailscale.yaml`, or `cloudflare.yaml` (reference lives in `docs/architecture/apps.md`)
- Adding a new app or cluster
- Changing networking, secrets, or backup behavior
- Adding new `hsctl` commands or subcommands

### Alert runbooks

Every `PrometheusRule` alert must have a corresponding runbook in `docs/runbooks/<alert-name-kebab-case>.md` and an entry in the `mkdocs.yml` nav under the appropriate group. The alert must include a `runbook_url` annotation pointing to `https://REDACTED/runbooks/<alert-name-kebab-case>/`.

- **New alert** → create the runbook page, add it to `mkdocs.yml`, add `runbook_url` to the alert annotation.
- **Changed alert** (severity, thresholds, description, rename) → update the runbook to match.
- **Deleted alert** → remove the runbook page and `mkdocs.yml` entry.

This is enforced by `tests/test_runbooks.sh` (a `runbook-coverage` pre-commit hook, also run in CI): every repo-defined alert needs a `runbook_url` of the form above with a matching `docs/runbooks/<slug>.md` and `mkdocs.yml` nav entry, and every `docs/runbooks/*.md` must be claimed by an alert. The `<slug>` is taken from the `runbook_url` itself, so it doesn't have to be a mechanical kebab-case of the alert name.

Runbooks live under `docs/runbooks/` grouped by system (e.g. Longhorn alerts → `longhorn-*.md`, PDU alerts → `apc-pdu-*.md`). See existing runbooks for the expected format: header with severity/alert/dashboard, "What this means" section, "Common causes" table, remediation steps. No "Diagnosis" section — the alert firing is the diagnosis.

## Key Commands

```bash
# Lint YAML (excludes apps/**/templates/** per .yamllint.yaml)
yamllint -c .yamllint.yaml .

# Format Terraform
terraform -chdir=infra/tofu fmt

# Run all pre-commit checks
pre-commit run --all-files

# Helm template render (validate a specific app chart)
helm template <app-name> apps/<app-name>/

# Render the top-level app catalog (requires env.name)
helm template apps -f apps/values.yaml --set env.name=production

# Render every catalog + per-app chart the way ArgoCD would, for every cluster,
# then kubeconform the output against Kubernetes + datreeio CRD schemas. A CR
# whose kind has no schema fails the run unless allowlisted in the script.
# Needs helm, yq, kubeconform 0.7.x. Runs in CI on PRs.
tests/test_manifests.sh

# Run the hsctl/TOPF/bootstrap/update-cluster test suites (needs: pip install pytest ansible-core PyYAML;
# talosctl/ansible-playbook/openssl on PATH). Each suite is also its own CI matrix job.
pytest tests/test_hsctl.py tests/test_talos.py tests/test_bootstrap_cluster.py tests/test_update_cluster.py -v
```

Pre-commit runs automatically on commit (includes yamllint and detect-secrets among its hooks). CI runs pre-commit, a Trivy config scan, and a Helm render + kubeconform pass (`test_manifests.sh`) on every PR.

## Commit Convention

Conventional Commits are enforced by gitlint and CI:
```
type(scope): description
```
Types: `feat fix chore refactor docs style test perf ci build revert`

## Architecture

### GitOps Flow

ArgoCD on each cluster watches this repo. Each cluster has a bootstrap `apps.yaml` in `clusters/<cluster>/` that is an ArgoCD **app-of-apps**. That app-of-apps has two sources:
1. `clusters/<cluster>/` — recursively sync raw Kubernetes manifests, excluding only `topf.yaml`
2. `apps/` — the Helm chart that generates per-cluster ArgoCD Application objects

### App Catalog (`apps/`)

`apps/` is a Helm chart. `apps/templates/applications.yaml` loops over every `apps/*/Chart.yaml`, combines it with that app's sibling `values.yaml` (and `cloudflare.yaml`, for its `fqdn` list only), and generates an ArgoCD `Application` for each app that is enabled for the current cluster. There is no single `app.yaml` any more — each app's config is split across single-purpose files:
- `Chart.yaml` `annotations:` — catalog/ArgoCD wiring, all as string values: `REDACTED/namespace` (required), `REDACTED/default-deploy` (`"true"`/`"false"`, default `"false"`), `REDACTED/sync-wave` (bootstrap order: infisical (-35) → cert-manager/argocd/rbac (-30) → tailscale (-20) → external-dns (-10) → apps (0)), `REDACTED/pod-security`, `REDACTED/sync-options` (comma-separated), and — for the rare app that needs either — `REDACTED/ignore-differences`/`REDACTED/extra-sources`, each a YAML block-scalar string (`|`) holding the actual list, parsed back out with `fromYamlArray` since annotation values must be strings but their content doesn't have to be flat
- `values.yaml` — Helm values passed through; may use `{{ .Values.env.name }}` and `{{ .Values.env.region }}` templating
- `tailscale.yaml` — Tailscale ACL policy, read only by Terraform (see "Tailscale access policies for apps" below)
- `cloudflare.yaml` — public exposure, read only by Terraform (see "External service exposure" below)

Deployment overrides live in `clusters/<cluster>/apps.yaml` (see below), which carries an `apps:` map, keyed by app directory name, in its `apps` source's inline `helm.values` block:
- `apps.<app-name>.deploy: true|false` — per-cluster override of that app's `default-deploy` annotation
- `apps.<app-name>.*` — any other field deep-merges over that app's assembled base config (`Chart.yaml` annotations + `values.yaml`), for this cluster only — it does not reach `tailscale.yaml`/`cloudflare.yaml`, which are Terraform-only and outside this merge entirely

```yaml
# clusters/production/apps.yaml, spec.sources[1].helm.values
env:
  name: production
  region: boa1
apps:
  homepage:
    deploy: true
  longhorn:
    deploy: true
    values:
      replicaCount: 3
```

Apps that contain a `Chart.yaml` and `Dockerfile` under `apps/<name>/` are built and pushed to `ghcr.io/homescalecloud/<name>` by CI.

### Clusters (`clusters/`)

One directory per cluster. The fleet is currently two clusters, named for their role rather than a region code: `production` (formerly `boa1-prod`) and `development` (formerly `boa1-lab`). There is no `core`/management cluster any more — each cluster self-hosts its own ArgoCD and is fully independent; no third-party-cloud-hosted central cluster exists or is needed.

- `clusters/<cluster>/apps.yaml` — the bootstrap ArgoCD app-of-apps (applied manually once); its directory source recursively syncs `clusters/<cluster>/` and excludes only `topf.yaml`. Generated Talos configs and credentials are gitignored
- `clusters/<cluster>/topf.yaml` is that cluster's TOPF inventory — see "Talos cluster provisioning" below

#### Talos cluster provisioning (TOPF, no Terraform)

Talos is managed by TOPF. Each clusters/<cluster>/topf.yaml holds version pins, SecureBoot schematic, endpoint, CIDRs and permanent node inventory. Shared native patches live in infra/topf/all and infra/topf/control-plane; TOPF automatically selects patches by role. Cluster-wide networking settings live under `data.networking`: `subnets.node`/`subnets.pod`/`subnets.service` (CIDRs) at the top, everything about the management interface under `data.networking.mgmt` — `gateway`, `nameservers`, optional `vip`, and `bond.enabled` (required, no default), which picks the strategy: `true` uses `mgmt.bond.links` (NIC names) in the shared bond1/LACP patch, with VLANs 241/271, same as always; `false` uses the single interface named in `mgmt.link` directly (a native `LinkConfig`, no bonding, no VLANs) — for clusters whose virtual/physical switch can't do LACP, e.g. a hypervisor's virtual network. There's no separate `vipLink` field — the VIP's link is derived the same way, `bond1` when bonded or `mgmt.link` when not. `data.installDiskMatch` stays outside `networking` (disk selection, not networking). Node entries only need host, IP, role and optional labels or a disk override. host is a TOPF inventory alias; Talos HostnameConfig uses auto: stable without a static hostname, producing talos-… machine/Kubernetes names. Match Kubernetes nodes to inventory by InternalIP, not alias. There are no Helm libraries or generated machine configs to commit. Full rendered configs contain secrets and stay gitignored.

Use `hsctl run topf --cluster <name> <native TOPF arguments>`. Ordinary commands use a private cached secrets.yaml, restored from Infisical SECRETS_YAML at /k8s/talos/<prod|dev> in environment prod. Prefix --refresh-secrets to refresh, --init-secrets for explicit first initialization. Existing bundles are reused. New bundles must be backed up before use; failed uploads retain secrets.pending.yaml for retry. Never delete a bundle to repair authentication. --init-secrets also idempotently creates the cluster's Infisical folder (`/k8s/talos/<shortName>`) if it doesn't exist yet. CI uses a read-only bundle and never initializes a CA.

Local playbooks and TOPF use HSCTL_REPO_ROOT, including local changes. --git-ref is remote-only. TOPF generates short-lived client credentials from the CA; bootstrap makes a fresh admin kubeconfig each run. Default human access remains OIDC; --break-glass uses TOPF. hsctl get clusters discovers online Tailscale cluster tags and verifies API proxy reachability; normal kubeconfig selection requires that discovery. hsctl get nodes reads only the active kubectl context. Ansible inventory independently reads declared topf.yaml files and never calls Omni, Tailscale or kubectl.

First bootstrap is local: `hsctl run bootstrap-cluster --cluster <name> -e local --nodes <file>`, with unique {name, dhcp_ip, static_ip} entries for every control-plane node. Declare permanent addresses, the cluster install disk, node subnet, bond NICs, gateway and DNS in topf.yaml first. Offline render uses permanent network config; maintenance-mode apply targets DHCP; once permanent addresses come up, machine config is re-applied authenticated to every control-plane node; authenticated etcd bootstrap then targets the first permanent address. Retry service installation without --nodes after Talos bootstrap succeeds. Private files are removed on success/failure.

Preserve bond1 (avoids the kernel bond0), LACP, VLANs 241/271, production's four NICs/VIP/role labels/Longhorn/Spegel, unique pod/service CIDRs, OIDC settings, Cilium prerequisites, schedulable control planes and kubelet cert rotation. Production's three control-plane install disks are /dev/nvme0n1, confirmed by the user after finding the NVMe selector in the historical boa1-prod config. Gateway and DNS still require confirmation; omitted values intentionally fail rendering. Do not invent hardware values. Production validation substitutes labeled temporary fixtures only for missing settings. CI applies default to disabled; set bootstrapComplete true only after local bootstrap, ArgoCD sync and Tailscale connectivity succeed.

Version bumps in topf.yaml are reconciled by infra/ansible/playbooks/update-cluster.yml: read-only native upgrade/config previews on affected PRs; every main deployment upgrades Talos with TOPF, Kubernetes with talosctl upgrade-k8s, verifies all running versions, then applies remaining config. Clusters run serially in sorted order, and any failure stops the run. Requires data.bootstrapComplete true after local bootstrap. Rejects downgrades/minor skips; native preflight stays enabled. If Kubernetes requires newer Talos, merge a Talos-only PR first. Ordinary TOPF apply can bypass Kubernetes orchestration; use update-cluster for version changes. Renovate tracks Talos/Kubernetes/TOPF separately with no automatic merges.

See docs/architecture/clusters.md and docs/operations/registering-machines.md for authoritative instructions. Use matching Image Factory SecureBoot media and verify securitystate in maintenance mode. Never commit credentials or full generated node configs.

### Infrastructure (`infra/`)

- `infra/tofu/` — Terraform/OpenTofu for cloud resources, split into independent per-concern root modules, each its own self-hosted Terrakube VCS-backed workspace (org `HomeScale`) that plans/applies on push: `tokenmaster` (Infisical project/identities), `tunneler` (Cloudflare Tunnel + public app exposure), `pathfinder` (Tailscale ACLs/tags/OAuth), `recorder` (generic/mail DNS records), and `puppeteer` (the module-of-modules — creates/manages the other four as Terrakube workspaces plus their webhook wiring, mirroring `apps/` app-of-apps). The `HomeScaleCloud/homescale` GitHub repo itself (settings, branch ruleset) is intentionally left unmanaged by Terraform. `tunneler`/`pathfinder`/`recorder` read `tokenmaster`'s Infisical project ID via `terraform_remote_state` rather than a Terraform `module` reference — each also needs that project ID merely to authenticate its own third-party provider (reading its own credential out of Infisical's `/ci` folder) before it does anything else, which is why none of them can hand their own minted tokens (the Tailscale OAuth client, the Cloudflare Tunnel secret) back to `tokenmaster` to store: `tokenmaster` would then need their output in return, a cycle. Minting a provider's token and writing it to Infisical is therefore each provider module's own job, not `tokenmaster`'s — `tokenmaster` itself stays scoped to Infisical-native resources (the project, and identities whose secrets Infisical itself issues). Every module including `puppeteer` itself has a `terrakube.yaml` (`iac.type`/`iac.version` — the engine (`terraform`/`tofu`) and version Terrakube runs the workspace with — a required `description` shown on the workspace in Terrakube, an optional `executor.ephemeral.enabled` — see "Executor isolation" below — and an optional `schedule`, a Quartz cron expression defaulting to hourly `Plan and apply` when omitted), read only by `puppeteer` — the same Terraform-only-input role `cloudflare.yaml`/`tailscale.yaml` play for `apps/*`. Every module workspace's description gets ` - Workspace managed by Puppeteer` appended by `puppeteer` itself, so workspaces it owns stay identifiable without a separate tagging mechanism. There is no CI- or `hsctl`-driven apply any more — Terrakube's own webhook-triggered runs are the only path to applying these.

  There are deliberately no cross-workspace run triggers (`terrakube_workspace_run_trigger`): every workspace's `PUSH` webhook is unscoped (any file, no path restriction — see below), so every module already plans+applies on every push regardless of which files changed, and each workspace also runs hourly on its own schedule by default. A run trigger's only extra value over that would be making e.g. `tunneler` react immediately when `tokenmaster` finishes applying, instead of waiting for its own webhook/schedule run — not worth modules running twice (and chained `dependsOn` edges three times) per push. The small risk this accepts: a push that changes both `tokenmaster` and a downstream module's inputs in the same commit can have the downstream module's webhook-triggered plan race `tokenmaster`'s and read slightly-stale `terraform_remote_state`, self-correcting on the next hourly run.

  Terrakube creates and owns the one real shared repo-level GitHub webhook itself (its `RepoWebhookSyncJob` auto-registers it, generating its own HMAC secret that only it ever knows) — but it registers that webhook's URL using its own internal-only hostname config (`io.terrakube.hostname`/`TerrakubeHostname`, same value also used for state/log/upload URLs, so it can't be pointed externally without exposing all of that too), which GitHub can't reach. That URL's hostname is hand-corrected to the public `REDACTED` once, directly on GitHub — intentionally **not** Terraform-managed: the GitHub provider always resends whatever `configuration.secret` holds (empty, since we don't know Terrakube's generated secret), so importing this webhook into Terraform would wipe its secret on the next unrelated apply. `puppeteer` only attaches each workspace to this shared webhook (`terrakube_workspace_webhook_v2` + `terrakube_workspace_webhook_event`) — it does not create or manage the GitHub-side webhook object at all. Each workspace gets two triggers: `PUSH` to `main` (any file, no path restriction) runs the `Plan and apply` template; `PULL_REQUEST` (any branch, any file) runs the `Plan` template with `pr_workflow_enabled = true` (posts the plan as a PR comment) and `pr_apply_enabled = false` (apply only happens by merging to main). Per-workspace state-sharing scope (which workspaces can read `tokenmaster`'s state) is **not** manageable via the Terrakube Terraform provider — it's a one-time manual step per producer workspace (Settings → State shared → uncheck org-wide, add only the real consumers).

  `puppeteer` also manages Terrakube teams (`teams.tf`): `team-infra-plat` (named by its Entra group GUID — Terrakube's SSO auto-membership matches group claims against a team's `name` literally, there's no separate mapping field) and a dedicated `puppeteer` team (`role = admin`) it authenticates as. `puppeteer` can never get real members via SSO (its name will never match a real Entra group claim), so instead of a stored token, `puppeteer` authenticates via Terrakube's Federated Credentials feature: it presents a Kubernetes-issued, custom-audience projected service-account token directly as a bearer token (no exchange endpoint), and a superuser-managed federated credential (`terrakube_federated_credential`/`terrakube_federated_credential_claim` — **not** Terraform-managed; configured once by hand in the UI/API) maps that token's claims to the `puppeteer` team's permissions. No stored secret, nothing to rotate.

  Terrakube team names are immutable once created — no edit field exists in the UI, and the Terraform provider marks `name` as force-new (any change destroys and recreates), with deleting a team requiring a different, more-privileged identity than the team itself (a team can't delete itself — confirmed live: puppeteer's own apply got `403 DeletePermission Denied` trying to destroy its own team as part of a rename). There is no way to rename a Terrakube team; create a new one and migrate instead.

  **Executor isolation**: a Kubernetes-issued token is only as scoped as whatever pod it's mounted on. Only `puppeteer` actually needs isolation — it's the only workspace carrying a federated-credential token — so ephemeral execution (`api.ephemeralExecution.enabled: true` on the API, which every workspace can use but doesn't by default) is opt-in per module via `executor.ephemeral.enabled` in that module's `terrakube.yaml` (`infra/tofu/puppeteer/ephemeral.tf`'s `ephemeral_enabled_modules` local filters to just the modules that set it). Only `puppeteer` sets it today. Every other workspace stays on the shared, long-lived `executor` Deployment (`executor.enabled: true`, a generic ServiceAccount, no sensitive token mount) — simpler, no cold-boot-per-job latency, nothing to isolate.

  For whichever modules do opt in, each job step runs as a fresh, one-shot Kubernetes Job pod. `TERRAKUBE_ENABLE_EPHEMERAL_EXECUTOR=1` and `EPHEMERAL_CONFIG_ENVFROM_CONFIG_MAP` are common, hardcoded in `ephemeral.tf` — every ephemeral workspace needs the same values regardless of which module it is. There is no shared Terraform provider plugin cache across ephemeral runs — a `TF_PLUGIN_CACHE_DIR` pointed at a shared ReadWriteMany PVC was tried and reverted: Terraform's provider installer does a post-install cache lookup that doesn't reliably detect providers written to network-backed (Longhorn Share Manager/NFS) storage, failing with "it is still not detected ... this is a bug in Terraform" on every run, not just under concurrency. The static executor pool re-downloads providers on every run too (no cache was ever configured for it either), so ephemeral execution isn't actually slower than static on this axis — don't assume otherwise without profiling. Resource requests/limits (`EPHEMERAL_CPU_REQUEST`/`_LIMIT`, `EPHEMERAL_MEMORY_REQUEST`/`_LIMIT`) are module-specific instead, read from that module's own `executor.ephemeral.resources` in `terrakube.yaml` (falling back to generic `250m`/`1` CPU, `512Mi`/`1Gi` memory if a module opts into ephemeral execution without setting them) — omitting them entirely applies no limit at all, not a safe default, so every ephemeral workspace ends up with an explicit one either way. Which ServiceAccount a workspace's ephemeral pods get is set **per workspace** via an `EPHEMERAL_CONFIG_SERVICE_ACCOUNT` workspace (ENV-category) variable — confirmed from Terrakube's own source (`EphemeralExecutorService`/`ExecutorService.splitWorkspaceVariablesByCategory`), not assumed. Only `puppeteer` sets this, to a dedicated `terrakube-executor-puppeteer` ServiceAccount (`apps/terrakube/templates/serviceaccount-executor-puppeteer.yaml`) — any other module that opted into ephemeral execution without setting this would fall back to the namespace's plain `default` ServiceAccount (confirmed from source: an unset value is passed through as `null`, not an error), with no access to any federated-credential token at all.

  **Rollout ordering matters here**: the shared, long-lived `executor` Deployment stays enabled (`executor.enabled: true`) as a fallback until the ephemeral workspace variables above are confirmed live on every workspace — `apps/terrakube`'s ArgoCD Application has `selfHeal`/automated sync, so disabling the static pool in the same change as the workspace variables would race ArgoCD's sync against puppeteer's own apply (the thing that actually sets those variables): if the static pool disappears first, nothing has anywhere left to run, including puppeteer itself, with no path to recover except reverting by hand. Only flip `executor.enabled: false` in a follow-up change once that's verified.

  Ephemeral job pods don't automatically inherit the static executor's `terrakube-executor-config` ConfigMap (`TerraformStateType`, `TerrakubeApiUrl`, etc.) — they're built directly by the API's own Java code, not rendered from the Helm Deployment template the static executor uses, so none of that ConfigMap's env vars reach them unless told to. Every workspace's ephemeral variables therefore also set `EPHEMERAL_CONFIG_ENVFROM_CONFIG_MAP = "terrakube-executor-config"`, which the ephemeral job builder uses to attach that same ConfigMap via `envFrom` — confirmed from source (the property is read straight off the job's env vars and wired into `withEnvFrom(...)` on the generated container). Without it, every ephemeral job fails at startup on `Could not bind properties to 'TerraformStateProperties'` (an unresolved `${TerraformStateType}` placeholder), which looks like a stuck/slow queue from Terrakube's UI since Kubernetes' Job controller just keeps retrying a pod that crashes on boot.

  Ephemeral job pods can't carry a custom-audience projected token (confirmed from source — the job builder only supports ConfigMap/PVC/its own internal secret volumes, nothing else), so they rely on Kubernetes' plain default-audience ServiceAccount automount instead. This means the federated credential's `audience` had to be updated (by hand, superuser-only) to match the cluster's default token audience instead of a custom one, and its claim condition updated to match `sub = system:serviceaccount:terrakube:terrakube-executor-puppeteer` specifically — the isolation boundary is that claim match, not the audience, so this trade is a minor, understood one (a leaked token is marginally more replayable elsewhere) in exchange for genuine per-workspace isolation.
- `infra/ansible/` — Bootstrapping playbooks (e.g., workload cluster bootstrap), run by CI's `ansible` job or `hsctl run <playbook> -e local`
- `infra/topf/` — shared native Talos patches and Infisical secrets provider (TOPF pin lives in the tool installer). Cluster inventory lives in clusters/<cluster>/topf.yaml.

### Secrets

Infisical is the secrets store. The Infisical k8s operator (deployed as an ArgoCD app with syncWave -35) syncs secrets from Infisical into cluster namespaces. No secrets belong in this repo — the `detect-secrets` pre-commit hook will catch them. The `# pragma: allowlist secret` comment suppresses false positives on non-secret strings like secret names.

### CI/CD Pipelines

Build, scan and test run in parallel; mirror requires all three to pass. The Python test suites share a matrix job in `test.yaml`, retaining their individual check names.

Workflows called from `ci.yaml`:
- **scan** — pre-commit, PR title lint (Conventional Commits), CodeQL, Trivy config scan
- **build** — builds only changed apps on PRs and on pushes to main (all apps on a published release), builds Docker images, runs Trivy image scan; Helm charts are linted but not published

`.github/workflows/deploy.yaml-disabled` (Ansible-orchestrated Talos/Kubernetes upgrades and config reconciliation via `update-cluster`, plus manually dispatched Ansible bootstrap services) is disabled: renamed out of `.yaml`/`.yml` so GitHub stops registering it, with no `uses:` reference left in `ci.yaml`. `deploy / Ansible` was removed from the GitHub branch ruleset's required status checks accordingly.

`bootstrap-cluster` is for initial setup and skips clusters marked bootstrapComplete. `update-cluster` handles ongoing reconciliation: versions, TOPF configuration, and ArgoCD/Infisical service credentials. Both playbooks reuse the cluster's Infisical login in CI; hsctl fetches local service credentials into a private extra-vars file. Update previews use Kubernetes check mode with secret values/diffs suppressed. Full version convergence is checked before config apply, which retains TOPF's native health/stabilization checks.

### Networking

Tailscale is the zero-trust mesh used for human and machine access to services — CI reaching internal infra, and service exposure to end users.
CI joins the tailnet as an ephemeral node (`tailscale/github-action`, tagged `tag:github-actions`, removed when the job completes) in the `ansible` job, to reach a cluster's apiserver for `bootstrap-cluster`. `terraform` (the general workspace) never joins — it only calls public APIs. `tag:github-actions` is also a valid `sources` identifier any app's own `tailscale.yaml` policy can grant access to (see below) — currently no app does.

**LAN reachability — per-cluster subnet routers.** There is no standalone/dedicated subnet-router device; each cluster runs its own, in-cluster, as part of the `tailscale` app — a `Connector` resource (`apps/tailscale/templates/connector-subnet-router.yaml`, rendered only when `.Values.subnetRouter.advertiseRoutes` is set) advertising the LAN its own nodes physically sit on, declared per cluster as `data.networking.subnets.node` in `clusters/<cluster>/topf.yaml` and mirrored into that cluster's `apps.yaml` override (`apps.tailscale.values.subnetRouter.advertiseRoutes` — the two can't share one source: Terraform reads `topf.yaml` data directly via `yamldecode`, but `apps.yaml` is what Helm/ArgoCD actually renders into the live `Connector`). Each cluster is on its own VLAN/subnet: `production` on `10.1.245.0/24`, `development` on `10.1.247.0/24`.

This is **not** available until a cluster has already bootstrapped and synced once (ArgoCD has to deploy the `tailscale` app before its `Connector` can advertise anything) — see "Bootstrap: adding a new cluster" in `docs/architecture/clusters.md` for what that means for a brand-new cluster's first apply. This is also why a brand-new cluster's first `bootstrap-cluster` run is always local — nothing is reachable over Tailscale until after that first sync.

Terraform's `tailscale` module reads every `clusters/*/topf.yaml` (`data.networking.subnets.node`, `data.networking.subnets.pod`, `data.networking.subnets.service`) to (a) auto-approve those routes (`autoApprovers.routes` in `acl.tf` — otherwise every advertised route needs manual approval in the Tailscale admin console) and (b) grant access to them: the node subnet (the LAN) is reachable by `group:sg-k8s-admin@REDACTED` and `tag:github-actions` (`local.lan_grants`); the pod/service subnets are reachable by `sg-k8s-admin` only (`local.pod_service_grants`) — nothing else gets either, by design. Pod/service subnets must be unique across clusters for this to mean anything (two clusters can't both claim the same destination CIDR on one tailnet) — `scan/Talm` CI fails if they ever collide.

**Internal service exposure** — the `tailscale` app also deploys the official Tailscale Kubernetes Operator plus a shared per-cluster ingress `ProxyGroup` to every cluster. A Service opts in with `type: LoadBalancer` / `loadBalancerClass: tailscale`, annotated `tailscale.com/tags`/`tailscale.com/hostname`/`tailscale.com/proxy-group: ingress` (routes through the shared ProxyGroup instead of a dedicated proxy pod) and `external-dns.kubernetes.io/hostname` for a friendly `<name>.<cluster>REDACTED` CNAME, published by `external-dns` running in every cluster. The admission policy (`require-tailscale-service-annotations` in `apps/kyverno`) enforces that `REDACTED` suffix with no exception — Headlamp's two consoles (`REDACTED`/`REDACTED`) just use a friendlier short name (`console.<prod|dev>`) within that same pattern, rather than `headlamp.<cluster>`, so they pass the policy as-is.

**External service exposure** — public internet exposure goes through Cloudflare Zero Trust Tunnels via the app's `cloudflare.yaml`, entirely independent of Tailscale.

### Tailscale access policies for apps

Each `apps/<name>/` may include a `tailscale.yaml`. This is **not a Helm value** — it is read directly by Terraform (`infra/tofu/pathfinder/acl.tf`) via `fileset` + `yamldecode` and flattened, along with every other app's rules, into a single `tailscale_acl` resource (Tailscale's ACL model is one policy document, not many discrete objects).

```yaml
policy:
  rules:
    - sources: ["group:team-infra-plat@REDACTED", "app:myapp"]
      protocol: tcp
      ports: ["443", "9090"]
```

- `destinations` is always the app's own tag (`tag:app-<app-name>`), auto-registered in `tagOwners` by Terraform for every app directory.
- `sources` are literal ACL identifiers spelled out in full — no short-alias remapping: `group:<name>@REDACTED` for an Entra ID group (SCIM-synced into Tailscale), `tag:github-actions`, `tag:app-<name>` for another app's tag, or `*` for everyone.
- If an app has no `tailscale.yaml`, no access is granted for it (access is denied by default).

**Do not remove or treat this file as dead config** — it has no effect on Helm rendering but drives real infrastructure via Terraform.

In addition to the per-app rules above, the ACL always includes these grants defined directly in `acl.tf`, not app-specific policy:
- `local.self_grant` — every member reaches their own other devices on every port/protocol (`src: autogroup:member`, `dst: autogroup:self`, `ip: ["*"]`); Tailscale's standard self-access pattern.
- `local.remote_control_grant` — Infrastructure Platforms (`group:team-infra-plat@REDACTED`) reaches every tailnet endpoint (`dst: ["*"]`) on `tcp:5252`, the Tailscale client remote control web UI, and carries a `tailscale.com/cap/webui` app capability with `canEdit: ["*"]` granting full management/admin access (SSH, subnet routes, exit nodes, account settings) through that web UI on tagged devices.
- `local.k8s_grant` — workload-cluster apiserver proxies (`dst: tag:k8s-api`, the `tailscale` app's `kube-apiserver-proxy` Service) on `tcp:443`, for Infrastructure Platforms, Security Platforms, and `sg-k8s-admin`. `tag:app-headlamp` is deliberately **not** a source here any more — each Headlamp instance now talks only to its own in-cluster apiserver (default in-cluster serviceaccount, no Tailscale egress), not to every cluster's `kube-apiserver-proxy`, so it no longer needs this grant. (`local.omni_k8s_grant`, Omni's break-glass Kubernetes proxy grant, no longer exists — removed along with Omni/`core` itself. Talos cluster break-glass access now uses the admin kubeconfig stored in Infisical at `/k8s/talos/<prod|dev>/KUBECONFIG` — see "Secrets" under "Talos cluster provisioning" above — instead of a Tailscale-exposed proxy.)
- `local.lan_grants` — each cluster's advertised LAN subnet(s) (`local.cluster_advertise_routes`, read from every `clusters/*/topf.yaml`'s `data.networking.subnets.node`, deduped), for `sg-k8s-admin` and `tag:github-actions` only (`ip: ["*"]`) — see Networking above. Empty (no grant at all) until at least one cluster declares a route.
- `local.pod_service_grants` — each cluster's `data.networking.subnets.pod`/`subnets.service` (`local.cluster_pod_service_routes`, read the same way), for `sg-k8s-admin` only (`ip: ["*"]`) — see Networking above. Also empty until a cluster declares one.

## VolSync Backups

VolSync (`apps/volsync/`, syncWave -5) provides PVC-level backup and restore via restic repositories.

### How backups work

Each app that needs backups has a `volsync.yaml` template with two halves gated by a Helm value. Under normal operation the `ReplicationSource` is active and runs on a schedule. When restore mode is enabled the `ReplicationSource` is suppressed and replaced by a one-shot `ReplicationDestination`.

To override the backup interval for a specific app, set `volsync.backupSchedule` in `values.yaml`:
```yaml
volsync:
  backupSchedule: "0 */2 * * *"  # every 2 hours
```

The restic credentials (`RESTIC_REPOSITORY`, `RESTIC_PASSWORD`, etc.) live in a secret named `<app>-volsync-repo` in the app's namespace, synced from a single shared Infisical path, `/k8s/volsync` (not per-cluster or per-app — there is no Terraform-managed per-app Infisical folder), via an `InfisicalSecret` CR in the app's `templates/secret.yaml`. That CR pulls the shared credentials with `includeAllSecrets: true` and computes the app's actual repository path client-side at Helm-template time by appending `/<env.name>/<app>/<pvc-name>` to the shared base `RESTIC_REPOSITORY` value — the `<app>` segment (`$.Chart.Name`) is mandatory even when an app only backs up one PVC named after itself, since nothing otherwise stops two different apps' PVCs sharing a generic name (`postgres`, `minio`, ...) and colliding in the shared bucket. Since that suffix is derived from the deploying cluster's own `.Values.env.name`, restoring into a cluster under a different name than the one the backup was written under (e.g. after a rename, or standing up a replacement cluster) needs an explicit `volsync.restore.sourceEnv` override — otherwise it resolves to a fresh, empty path under the new name instead of the old backup data. `apps/home-assistant/templates/secret.yaml` implements this (`{{ (((($.Values).volsync).restore).sourceEnv) | default $.Values.env.name }}`); other apps' `secret.yaml` would need the same pattern added before they could use it. It's a one-time bootstrap workaround, not a standing feature — remove the `sourceEnv` override (along with `restore.enabled`) once the restore is confirmed, so ongoing backups resume writing under the cluster's real name.

### Restore procedure

1. **Find the snapshot you want** (optional):
   ```bash
   hsctl get snapshot <app>
   ```

2. **Scale down and enable restore** in `clusters/<cluster>/apps.yaml`'s `apps` source values. For example, for home-assistant on `production`:
   ```yaml
   # clusters/production/apps.yaml, spec.sources[1].helm.values
   apps:
     home-assistant:
       values:
         replicaCount: 0
         volsync:
           restore:
             enabled: true
             # optional — omit to restore the latest snapshot
             restoreAsOf: "2024-01-15T00:00:00Z"  # latest snapshot at or before this RFC3339 time
             previous: 3                            # or: Nth-most-recent (1=latest, 2=second-latest, …)
   ```

4. **Wait for the restore to complete**:
   ```bash
   kubectl -n <namespace> get replicationdestination <app>-restore -w
   ```
   Done when `.status.lastSyncTime` is set and conditions show `Reconciled=True`.

5. **Scale back up and disable restore** — remove both the scale down and `volsync.restore` override from `clusters/<cluster>/apps.yaml` in one commit, push. ArgoCD syncs, deletes the `ReplicationDestination`, creates/recreates the `ReplicationSource`, and scales the deployment back up.
