# Clusters

TOPF manages Talos machine configuration. Ansible orders initial bootstrap and installs Infisical credentials, Cilium and ArgoCD. Each cluster self-hosts ArgoCD. Terraform manages external services; Talos credentials never enter Terraform state.

## Inventory and shared policy

| Path | Purpose |
|------|---------|
| `clusters/<cluster>/topf.yaml` | Version pins, SecureBoot schematic, endpoint, CIDRs and permanent node inventory |
| `infra/topf/all/` | Shared installation, network, identity, kubelet and optional storage patches |
| `infra/topf/control-plane/` | etcd, OIDC, Cilium prerequisites, scheduling and optional VIP patches |
| `infra/topf/secrets-provider.sh` | Native TOPF provider backed by Infisical and a private local cache |
| `clusters/<cluster>/apps.yaml` | ArgoCD app-of-apps; recursively syncs the cluster directory, excluding `topf.yaml` |

Cluster-wide settings live under `data`: networking (subnets, management interface, gateway, DNS), installation disk and optional platform features. Node entries contain an inventory alias (`host`), permanent IP, role and any node label. Talos generates stable `talos-…` hostnames; the aliases select TOPF nodes and name rendered files. Kubernetes inventory checks use permanent IPs instead of assuming aliases equal hostnames. A node can override the installation disk in its own data when necessary.

Networking settings live under `data.networking`: `subnets.node`/`subnets.pod`/`subnets.service` at the top. The management interface is `data.networking.mgmt`, which also holds `gateway`, `nameservers` and an optional `vip`: `bond.enabled: true` uses `bond.links` (NIC names) in the shared bond1/LACP patch, creating bond1 addresses from each node's IP and the node subnet prefix, plus VLANs 241 (storage) and 271 (media); `bond.enabled: false` uses the single interface named in `mgmt.link` directly via a native `LinkConfig`, with no bonding and no VLANs — for a management network that can't do LACP (e.g. a hypervisor's virtual switch). There is no separate `vipLink` field — the VIP's link is derived the same way: `bond1` when bonded, `mgmt.link` otherwise. There are no repeated network documents or YAML anchors in node inventory. Edit the shared patch when changing network policy.

`data.networking.subnets.node` is the node LAN CIDR. Kubelet and etcd use it to select node addresses; Terraform reads the same value for Tailscale LAN access and route auto-approval. Actual Tailscale advertisement remains in apps.yaml.

Ordinary TOPF render/apply commands automatically select every applicable patch. There is no hardware discovery, Helm dependency, vendored library, modeline or generated config to commit.

Legacy Talm `nodes/` configs, cluster `Chart.lock` files and Helm archives are obsolete. Remove them when updating an existing checkout. Keep `secrets.yaml`: TOPF reuses that CA bundle. Old generated `talosconfig` files can be regenerated with `hsctl run topf --cluster <name> talosconfig`.

`production` and `development` use bond1 (`mgmt.bond.enabled: true`, to avoid the kernel-created bond0) with LACP, storage VLAN 241 and media VLAN 271. Production retains its four-NIC bonds, API VIP, role labels, Longhorn volume and Spegel containerd setting. Development uses two NICs. A cluster whose network can't do LACP (e.g. `laplab`, a hypervisor's virtual switch) sets `mgmt.bond.enabled: false` and a single `mgmt.link` instead — no bonding, no VLANs. `data.spegelEnabled` must exactly match whether the cluster has at least three control-plane nodes (CI fails otherwise) — TOPF's per-node template render has no visibility into the rest of the cluster's inventory, so this can't be computed automatically inside the patch itself. Installer schematic and version pins retain the existing SecureBoot image.

Production uses `/dev/nvme0n1` for installation on all three control-plane nodes. The old boa1-prod configuration selected NVMe disks, and the disk path was confirmed during this migration. Its gateway and DNS still need confirmation and remain omitted. Rendering that inventory fails; validation substitutes clearly identified temporary fixtures only for missing settings. CI applies default to disabled until data.bootstrapComplete is explicitly true.

ArgoCD recursively syncs arbitrary Kubernetes YAML/JSON manifests under `clusters/<cluster>/`, excluding only `topf.yaml`. Generated Talos configs and credentials stay gitignored. If an existing Application still points to the old `apps/` directory, reapply the moved `apps.yaml` once to update its source path.

## Credentials and execution

Infisical stores the existing SECRETS_YAML CA bundle at /k8s/talos/prod and /k8s/talos/dev, both in environment prod. Folders remain manually managed. TOPF consumes the same Talos bundle directly; this migration does not rotate CAs or change the bundle format.

`hsctl run topf --cluster <name> ...` invokes native TOPF in the cluster directory. The provider restores a missing local secrets.yaml; ordinary operations then use that private, gitignored cache without repeated remote reads. Prefix --refresh-secrets before the TOPF subcommand to fetch the current backup deliberately.

First use requires explicit initialization:

```bash
hsctl run topf --cluster development --init-secrets --confirm=false secrets >/dev/null
```

This restores the remote bundle first. If none exists, it backs up an existing local bundle or creates and backs up a new one. Credentials without a recoverable bundle cause failure. Never delete a bundle to fix authentication. A failed backup leaves secrets.pending.yaml; repeat initialization to upload that same bundle before proceeding. Export/authentication failures stop the operation; they never trigger CA generation. The provider uses the existing Infisical CLI session/token without triggering login or project setup. Local bundles are mode 0600; symlinks, competing local writes and mismatches with the remote bundle are refused. Resolve differing bundles manually after verifying the correct CA. Run first initialization from one machine at a time.

CI supplies a read-only private bundle via HSCTL_TOPF_SECRETS_FILE. It cannot generate or upload cluster secrets. Client credentials are disposable: topf talosconfig and topf kubeconfig generate them from the bundle. Bootstrap creates a fresh 12-hour admin kubeconfig for each run, then deletes it and rendered machine configs on success or failure. Full renders contain secrets and must remain private and uncommitted. Existing remote TALOSCONFIG/KUBECONFIG values can remain for recovery; TOPF does not depend on them.

Local operations use HSCTL_REPO_ROOT, including uncommitted changes. Invoke the checked-out branch's ./hsctl; --git-ref selects remote workflow revisions only.

## Talos API access via Kubernetes RBAC

Each cluster's control-plane-only `KubeTalosAPIAccessConfig` document (`infra/topf/control-plane/60-talos-api-access.yaml.tpl`) turns on Talos's own "Talos API access from Kubernetes" feature: `allowedRoles: [os:reader, os:operator, os:admin]` caps which Talos roles can ever be issued this way, and `allowedKubernetesNamespaces: [talos-api]` is the only namespace allowed to request them. This is a capability cap, not per-caller authorization — the actual gate is standard Kubernetes RBAC on objects in the dedicated `talos-api` namespace, all rendered by `apps/rbac` (which also creates the namespace itself, since it isn't an app of its own):

The same patch file also merges a `machine.certSANs` entry (`talos.api.<data.cluster.shortName>REDACTED`, built from each cluster's `data.cluster.shortName` in `topf.yaml`) onto apid's own certificate — without it, apid's cert only covers in-cluster names (`talos`, `talos.default`, the node's own hostname) and TLS verification fails for anyone connecting via the Tailscale hostname below.

- `talos.dev/v1alpha1` `ServiceAccount` custom resources named `talos-admin` (`spec.roles: [os:admin]`), `talos-operator` (`spec.roles: [os:operator]`) and `talos-reader` (`spec.roles: [os:reader]`) — these are requests, not credentials. Talos's own in-cluster controller reconciles each into a same-named core `Secret` holding a `talosconfig` with a short-lived (6h, auto-renewed) client certificate for that role set. Only standard Kubernetes RBAC on the `talos.dev`/`serviceaccounts` resource (`talos-admin`/`talos-viewer` ClusterRoles) governs who can create or edit these requests — `sg-k8s-admin` gets `talos-admin` (full control); `team-infra-plat`/`team-sec-plat` get `talos-viewer` (read-only visibility into the request objects, not the credential itself).
- The resulting credential objects are deliberately **not** covered by the repo's usual `secrets-viewer` ClusterRole (which excludes core `Secret`s entirely). A namespaced `Role`+`RoleBinding` per credential, scoped by `resourceNames` to that one object only, controls who can actually read it out: `sg-k8s-admin` can read `talos-admin`; `team-infra-plat` can additionally read `talos-operator`; `team-infra-plat` and `team-sec-plat` can both read `talos-reader`. <!-- pragma: allowlist secret -->`sg-k8s-admin` also already holds `cluster-admin` cluster-wide, so its explicit grants here exist for the same documentation-over-implicit-coverage reason every other `sg-k8s-admin:*` binding in `apps/rbac` does, not because they're load-bearing — `os:admin` also already satisfies every gRPC method `os:operator`/`os:reader` can call, so there's no `talos-operator` grant for `sg-k8s-admin` either.
- `os:operator` is `os:reader` plus non-secret-exposing operational methods (reboot, shutdown, service restart, image pull, etcd defragment/alarm-disarm). It can **not** call `ApplyConfiguration` — that RPC's own authorizer rule only accepts `os:admin` (or `os:reader`, but only against a node still in maintenance mode, not a live cluster) — so `os:operator` cannot patch machine config; only `talos-admin` can.

`apps/tailscale` patches Talos's own `talos` Service (namespace `default` — Talos creates it on first use but never reconciles an existing one, so our `type: LoadBalancer`/`loadBalancerClass: tailscale` take effect regardless of which of us creates it first) onto the tailnet, tagged `tag:talos-api` and gated in `infra/tofu/pathfinder/acl.tf` to the same three groups, on `tcp:50000` only — same shape as the existing `k8s_grant` for `kube-apiserver-proxy`. It's reachable at `talos.api.<prod|dev>REDACTED:50000` for anyone in `sg-k8s-admin`/`team-infra-plat`/`team-sec-plat`; which Talos role you actually get still depends entirely on which Secret's talosconfig you pull per the RBAC above.

This patch-over of a Talos-owned resource is safe, not a tug-of-war: confirmed from Talos's own source (`internal/app/machined/pkg/controllers/kubeaccess/endpoint.go`'s `ensureTalosService`), machined only ever calls `Create` on this Service, guarded by "if it already exists, nothing to do" — it never calls `Update` and never reconciles drift against it. So whichever of Talos or ArgoCD creates the Service first, the other leaves it alone permanently afterward; there's no controller on either side fighting to revert the other's change, and no risk of a sync loop.

To use it:

```bash
hsctl get talosconfig production                 # os:reader by default
hsctl get talosconfig production --role operator  # team-infra-plat only
hsctl get talosconfig production --role admin      # sg-k8s-admin only
talosctl --context production-reader version
```

`hsctl get talosconfig` pulls the role's Secret, rewrites its baked-in endpoint (the in-cluster `talos.default` DNS name, which won't resolve off-cluster) to the Tailscale one above plus the cluster's control-plane node IPs as fallback endpoints, and merges it into `~/.talos/config` as context `<cluster>-<role>` (contexts for different clusters/roles would otherwise collide — every Secret's talosconfig uses the same literal context name, `default`). No port-forward needed; `talosctl`'s own multi-endpoint failover tries the Tailscale endpoint first and falls back to a node's direct address if it's unreachable. `hsctl get nodes` follows the same preference. `infra/ansible/playbooks/update-cluster.yml` does not: it (and TOPF's own `nodes`/`upgrade`/`apply` subcommands, which have no endpoint-override option at all) always dials each node's address directly, so running it already requires direct LAN reachability regardless of the Tailscale endpoint.

**These are short-lived, same as the break-glass admin kubeconfig.** Talos issues each client certificate with a 6-hour TTL and auto-renews the Secret's content once under an hour remains — but that rotation only updates the Secret in-cluster; a copy you've already merged into `~/.talos/config` keeps the certificate it was issued with and will simply stop authenticating once that expires. Re-run `hsctl get talosconfig` (at least every ~5 hours for continuous access) to pick up a fresh one.

This is a separate access path from the break-glass admin kubeconfig in Infisical (see "Credentials and execution" above) — that grants Kubernetes API access; this grants the Talos machine API itself, scoped to `os:reader`/`os:admin` by the same OIDC-backed groups used everywhere else in `apps/rbac`.

## Bootstrap: adding a new cluster

The first bootstrap runs from the LAN. Tailscale subnet routing is an ArgoCD workload and cannot provide initial connectivity.

1. Complete topf.yaml, including the real install disk, node subnet, management interface (`mgmt.bond.links` if LACP-capable, otherwise `mgmt.bond.enabled: false` and a single `mgmt.link`), gateway and DNS. Keep pod/service CIDRs unique across clusters.
2. Boot matching Image Factory SecureBoot media. Confirm maintenance-mode access and SecureBoot with `talosctl --nodes <dhcp-ip> get securitystate --insecure`.
3. Write an uncommitted nodes.yaml listing every control-plane node:

   ```yaml
   - name: development-1
     dhcp_ip: 10.1.247.219
     static_ip: 10.1.247.21
   ```

4. Run `./hsctl run bootstrap-cluster --cluster development -e local --nodes nodes.yaml`.
5. Confirm bootstrap, ArgoCD sync and Tailscale connectivity. Set `data.bootstrapComplete: true` in topf.yaml once those checks succeed to enable declarative CI updates.

The bootstrap names and permanent addresses must match the aliases and IPs in topf.yaml. Bootstrap backs up the CA, renders offline from permanent configuration, applies through each DHCP address with native talosctl --insecure, waits for permanent Talos addresses, and then uses authenticated TOPF bootstrap at the first permanent address. It waits for the Kubernetes API, generates fresh credentials and installs cluster services. Existing etcd membership is detected by TOPF's bootstrap operation.

Bootstrap is only for the initial setup of a cluster. If that setup is interrupted after Talos bootstrap succeeds, finish it without --nodes to avoid replaying the maintenance-mode apply. Once `data.bootstrapComplete: true` is set, the bootstrap playbook skips the cluster; use `update-cluster` for all subsequent reconciliation.

Bootstrap creates the initial service namespaces, ArgoCD deploy key and Infisical operator credentials before installing Cilium and ArgoCD. Ongoing application updates are managed by ArgoCD.

## Later applies and additional nodes

```bash
hsctl run topf --cluster development render
hsctl run topf --cluster development apply --dry-run
hsctl run topf --cluster development apply
```

Native dry-run exit code 2 means changes were detected; CI treats it as a successful preview. Source inventory and shared patches determine the entire configuration. Generated output is private and gitignored.

For a new node, add its inventory alias, permanent IP and role to the inventory, render to a private directory, then apply that node's file to its maintenance-mode DHCP address using talosctl --insecure. Once it answers at its permanent IP, use TOPF's --nodes-filter '^alias$' for later operations. Do not initialize new cluster secrets or bootstrap etcd for an additional node. See [Registering new machines](../operations/registering-machines.md).

CI performs read-only previews on PRs and applies on merge only after bootstrapComplete. It never auto-bootstraps. The required check display names scan / Talm and deploy / Talm Gate remain for compatibility with the existing GitHub ruleset; both execute TOPF checks now.

## Updates

Renovate tracks `talosVersion` and `kubernetesVersion` in each topf.yaml, plus the TOPF CLI pin in the installer. These dependencies get separate PRs and never auto-merge. Review release notes, the supported Talos/Kubernetes combination, etcd snapshots and application backups before merging a version bump. Development has one node, so upgrades cause downtime.

`infra/ansible/playbooks/update-cluster.yml` reconciles the versions declared in Git:

1. On a PR that changes an inventory, shared patches or upgrade code, CI reads live state and posts native Talos/Kubernetes upgrade plans plus a redacted config preview. It never upgrades, drains or applies in preview mode.
2. On every main deployment, CI reconciles all bootstrapped clusters, even when the commit did not change topf.yaml. When both clusters are selected, development runs before production; any failure stops the run.
3. TOPF upgrades Talos to the desired SecureBoot installer/schematic, drains one node at a time and waits for recovery. PodDisruptionBudgets remain enforced.
4. If Kubernetes versions differ, `talosctl upgrade-k8s --to <desired version>` orchestrates control-plane components and kubelets. One control-plane API entry addresses the whole cluster. Every replica is inspected so an interrupted rollout can resume even when the API already reports the target version.
5. Every running version must match Git before `topf apply` reconciles the remaining configuration. Live state is refreshed only if an upgrade ran. This prevents a normal config apply from bypassing Kubernetes upgrade orchestration. TOPF performs its own preflight health checks and waits for changed nodes to stabilize after applying; Ansible does not repeat the full version inventory afterward.

Every update also reconciles the ArgoCD deploy key and Infisical operator credentials from Infisical, even when Talos/Kubernetes versions already match. CI reuses the cluster's fresh Infisical login; local updates read these values through the authenticated Infisical CLI. PR previews use Kubernetes check mode and suppress secret values and diffs.

The playbook refuses downgrades and skips across minor releases, keeps native compatibility checks enabled, and stops if anything fails. If a Kubernetes preview is rejected because the installed Talos is too old, merge a Talos-only bump first, then rerun the Kubernetes PR. Use separate PRs to maintain a supported intermediate combination; CI does not bypass those checks.

Nothing upgrades when a pin already matches the running version (unless the Talos schematic changed); ordinary configuration and service credentials are still reconciled. Retries discover live state and finish outstanding work. CI reads the existing Infisical CA bundle and service credentials, generates private short-lived client configs and removes its workspace on success or failure. It never initializes a cluster CA or bootstraps etcd. Cluster inventories opt into reconciliation with `data.bootstrapComplete: true` after their first bootstrap is confirmed.

To run the same procedure explicitly:

```bash
# GitHub Actions, desired pins from the selected branch (main by default):
hsctl run update-cluster --cluster development --dry-run
hsctl run update-cluster --cluster development

# From the LAN using the current checkout and existing local CA cache/session:
./hsctl run update-cluster --cluster development -e local --dry-run
./hsctl run update-cluster --cluster development -e local
```

App chart/image updates continue through Renovate and ArgoCD. Direct TOPF commands remain available for inspecting nodes and specialized maintenance; use update-cluster for version changes.

## Operational limits

Schedule etcd snapshots separately from VolSync application backups.

Regression tests in `tests/` cover native Talos schemas, shared network policy, installation, platform patches, worker roles, CIDR uniqueness, secret recovery and bootstrap ordering/cleanup. Production hardware validation uses temporary fixtures until its missing values are confirmed. Offline tests cannot establish successful disk installation, LACP convergence or live cluster health.
