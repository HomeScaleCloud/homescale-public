# Networking

[Tailscale](https://tailscale.com/) is the zero-trust mesh that connects all humans, machines, and services in HomeScale. This page covers how services are exposed — internally to the tailnet and externally to the internet.

## Human and machine access

Tailscale is used for:

- **Developer access** — team members connect their devices to the tailnet and can reach internal services directly
- **CI connectivity** — GitHub Actions jobs that need to reach internal infrastructure (the Talos nodes themselves, via each cluster's own in-cluster subnet router onto their LAN — see [LAN reachability](#lan-reachability-per-cluster-subnet-routers) below — for the TOPF configuration job) join the tailnet as an ephemeral node via `tailscale/github-action`, tagged `tag:github-actions` and automatically removed when the job completes
- **Service exposure** — internal services are exposed to the tailnet via the Tailscale Kubernetes Operator and reachable at stable DNS names

Human/team access is granted via Entra ID groups, SCIM-synced into Tailscale — see [Access policies](#access-policies) below.

## LAN reachability — per-cluster subnet routers

There is no standalone subnet-router device anywhere in HomeScale. Instead, **each cluster runs its own**, as an in-cluster workload — a Tailscale Kubernetes Operator `Connector` resource (`apps/tailscale/templates/connector-subnet-router.yaml`), advertising the LAN its own Talos nodes physically sit on. This is what makes the Talos nodes' own IPs (and anything else on that LAN) reachable from CI and from `sg-k8s-admin` members — needed for TOPF's Talos configuration, among other things.

Each cluster declares which CIDR(s) to advertise in two places that have to agree, because they're read by two different systems:

- `clusters/<cluster>/topf.yaml`'s `data.networking.subnets.node` — inventory data, read by `infra/tofu/pathfinder/acl.tf` to build the ACL grant and auto-approver entries below.
- `clusters/<cluster>/apps.yaml`'s `apps.tailscale.values.subnetRouter.advertiseRoutes` — the actual Helm value that renders the `Connector` itself.

Production advertises 10.1.245.0/24; development advertises 10.1.247.0/24. Their pod/service CIDRs are also unique.

Access to these routes is deliberately narrow: only `group:sg-k8s-admin@REDACTED` and `tag:github-actions` can reach them at all (`local.lan_grants` in `acl.tf`), and the routes auto-approve for any `tag:k8s` device (`autoApprovers.routes` — otherwise every advertised route needs manual approval in the Tailscale admin console before anything can use it).

**This has a real bootstrap-ordering implication.** A `Connector` is an ArgoCD-managed resource — it doesn't exist, and so advertises nothing, until the cluster has already been bootstrapped and completed at least one ArgoCD sync. For a cluster's *first* bootstrap, there is therefore no Tailscale path to it at all: the first Talos and service bootstrap must run from a human's machine actually on that LAN (`hsctl run ... -e local`), not from CI. Once that first sync brings the `tailscale` app (and its `Connector`) up, the route goes live and CI/`sg-k8s-admin` access works from then on — see [Clusters: bootstrap a new cluster](clusters.md#bootstrap-adding-a-new-cluster) for the full sequence.

## Internal service exposure

The `tailscale` app deploys the official Tailscale Kubernetes Operator to every cluster, along with a shared per-cluster ingress `ProxyGroup`. A Service opts into tailnet exposure with:

```yaml
spec:
  type: LoadBalancer
  loadBalancerClass: tailscale
```

annotated:

```yaml
metadata:
  annotations:
    tailscale.com/tags: "tag:k8s,tag:app-myapp,tag:env-{{ .Values.env.name }}"
    tailscale.com/hostname: "myapp-{{ .Values.env.shortName }}"
    tailscale.com/proxy-group: ingress
    external-dns.kubernetes.io/hostname: "myapp.{{ .Values.env.shortName }}REDACTED"
```

`tailscale.com/proxy-group: ingress` routes the Service through the cluster's shared ingress `ProxyGroup` instead of provisioning a dedicated proxy pod per Service. `external-dns` (running in every cluster) publishes the `external-dns.kubernetes.io/hostname` value as a CNAME in Cloudflare, pointing at whatever `<hostname>.<tailnet>.ts.net` address the Operator assigns the proxy. For example, the ArgoCD server on `production` is reachable at:

```
REDACTED
```

Cluster-qualified internal URLs and DNS hostnames use `<name>.<short-name>REDACTED`, where `env.shortName` is `prod` or `dev`. Cluster identities and `tag:env-production`/`tag:env-development` remain unchanged. The kyverno admission policy (`require-tailscale-service-annotations`) enforces the `REDACTED` suffix. Headlamp uses `console.<prod|dev>REDACTED` (see `apps/headlamp/templates/service-tailscale.yaml`). The metrics stack follows the same convention: each cluster's own Grafana, Alertmanager and Loki live at `grafana.metrics.<prod|dev>REDACTED` etc., fully independent per cluster.

ArgoCD's canonical URL, certificate, notification links and Dex SAML callback/issuer use the same short hostname. Its Entra enterprise application must allow `https://argocd.<prod|dev>REDACTED/api/dex/callback` as the reply URL and identifier when switching to these names; that registration is managed outside this repository.

Pods that need *outbound* access to tailnet-only targets (rather than being reached) use an `ExternalName` Service annotated `tailscale.com/tailnet-fqdn` — pointing at the target's own tailnet hostname — instead of `loadBalancerClass`/`tailscale.com/proxy-group`:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: myapp-egress
  annotations:
    tailscale.com/tailnet-fqdn: "target-app-othercluster.{{ .Values.tailscale.tailnet }}"
    tailscale.com/tags: "tag:k8s,tag:app-myapp,tag:env-{{ .Values.env.name }}"
    tailscale.com/hostname: "myapp-{{ .Values.env.shortName }}-egress"
spec:
  type: ExternalName
  externalName: placeholder
  ports:
    - port: 443
```

With no `tailscale.com/proxy-group` annotation, the Operator provisions a dedicated proxy `StatefulSet` for this one Service instead of routing through the shared `ingress` `ProxyGroup`. That's what makes `tailscale.com/tags` meaningful here: a `ProxyGroup` registers its member proxies under its own fixed tags regardless of what a Service requests, but a dedicated per-Service proxy takes the Service's own `tailscale.com/tags` as its identity — so it's authorized by the same ACL rule as everything else that app owns, with no separate egress policy needed. `tailscale.com/hostname` is optional but keeps the device identifiable in the tailnet admin console instead of showing an auto-generated name.

### Direct cluster API access

Each cluster's kube-apiserver is reachable, via a small TLS-terminating reverse proxy, at:

```
k8s.api.<prod|dev>REDACTED
```

`tailscale` runs this proxy (`kube-apiserver-proxy`, an `nginx` Deployment in the `tailscale` namespace) instead of exposing the cluster's built-in `kubernetes` Service directly, since that Service is backed by `hostNetwork` apiserver pods rather than a normal selector-based ClusterIP. The proxy is a normal ClusterIP Service in front of it, forwarding to `kubernetes.default.svc.cluster.local` — the same in-cluster address every pod already uses, load-balanced by Kubernetes across every control-plane replica.

It terminates TLS with a real cert-manager/Let's Encrypt certificate (`apps/tailscale/templates/certificate-apiserver-proxy.yaml`, the same `letsencrypt` `ClusterIssuer` Headlamp's own cert uses) rather than the cluster's internal CA, so clients get standard, publicly-trusted TLS verification — no `insecure-skip-tls-verify`, no CA to distribute. Whatever auth the client presents (e.g. a forwarded per-user OIDC bearer token) passes straight through in the `Authorization` header; the real apiserver still does authn/authz.

`hsctl get kubeconfig`/`hsctl switch` default to this direct path (`kubectl-oidc_login` handles the OIDC login, PKCE, no client secret). Break-glass access uses `hsctl get kubeconfig <cluster> --break-glass` to generate fresh TOPF admin credentials from the existing Infisical CA bundle. It uses the cluster endpoint in topf.yaml and can work directly from the LAN if Tailscale or OIDC is unavailable.

Headlamp no longer aggregates multiple clusters into one picker. Each cluster (`production`, `development`) runs its own, fully independent Headlamp instance that talks only to its own in-cluster apiserver (the pod's default in-cluster serviceaccount/context — `config.inClusterContextName` in `apps/headlamp/app.yaml` — no kubeconfig Secret, no Tailscale sidecar, no cross-cluster proxying). Each instance is exposed directly at its own friendly tailnet hostname, `REDACTED` / `REDACTED`, via the same Tailscale-ingress mechanism described above.

## External service exposure

Public internet exposure goes through Cloudflare Zero Trust Tunnels — entirely independent of Tailscale. Add an `exposePublic:` block to the app's `app.yaml` — it's a list, so one app can expose multiple Services/ports/fqdns:

```yaml
exposePublic:
  - cluster: production  # which cluster's tunnel to route through
    fqdn: myapp.io        # public hostname (must be in a Cloudflare zone in the HomeScale account)
    port: 80              # backend service port
    service: myapp        # optional, defaults to releaseName
```

Terraform creates:
- A `cloudflare_zero_trust_tunnel_cloudflared` resource for each cluster that has public apps (one tunnel per cluster, shared across all apps on that cluster)
- A `cloudflare_zero_trust_tunnel_cloudflared_config` ingress entry for each entry, pointing at `<service>.<namespace>.svc.cluster.local:<port>` (`https://` instead of `http://` when `tls: true`)
- A proxied Cloudflare CNAME record for each entry's FQDN pointing to `<tunnel-id>.cfargotunnel.com`

The `cloudflared` app (deployed on the target cluster) maintains the outbound tunnel connection to Cloudflare. Traffic flows:

```
Internet → Cloudflare (proxied CNAME) → Cloudflare Tunnel → cloudflared pod → k8s Service
```

See the [App reference](apps.md#public-exposure-exposepublic) for the full `exposePublic:` field reference.

### Gating a public app behind Cloudflare Access

Add an `access:` block to an `exposePublic:` entry to require Entra ID (or whichever identity providers are configured in the Cloudflare Zero Trust account) login before traffic reaches the tunnel — enforced at Cloudflare's edge, in front of the proxied DNS record:

```yaml
exposePublic:
  - cluster: production
    fqdn: REDACTED
    port: 443
    tls: true
    access:
      allowedIdps: []       # optional — omit to allow any IdP configured in the account
      sessionDuration: "24h" # optional
```

Terraform (`infra/tofu/tunneler/access.tf`) creates a `cloudflare_zero_trust_access_application` for the FQDN with a single "allow everyone" policy: any user who authenticates via an allowed identity provider is granted access, with no group or email restriction. Restricting to specific groups isn't implemented — extend the module's `policies` block if that's ever needed. See the [App reference](apps.md#public-exposure-exposepublic) for the full `access:` field reference.

## Access policies

Each `apps/<name>/app.yaml` may include a top-level `tailscale:` block. This is **not a Helm value** — it is read directly by Terraform (`infra/tofu/pathfinder/acl.tf`) via `fileset`/`yamldecode` and flattened, along with every other app's rules, into a single [`tailscale_acl`](https://registry.terraform.io/providers/tailscale/tailscale/latest/docs/resources/acl) resource (Tailscale's ACL model is one policy document, not many discrete objects).

!!! warning "Never delete a `tailscale:` block thinking it's dead config"
    It has no visible effect on Helm rendering but drives real infrastructure. Removing it removes network access for that app.

```yaml
tailscale:
  policy:
    rules:
      - sources: ["group:team-infra-plat@REDACTED", "app:other-app"]
        protocol: tcp
        ports: ["443", "9090"]
      - sources: ["*"]
        protocol: udp
        ports: ["25565"]
```

The **destination** is always the app's own tag (`tag:app-<name>`), auto-registered in `tagOwners` by Terraform for every app directory. If no `tailscale:` block is present, **access is denied by default**. `sources` values are literal ACL identifiers, spelled out in full (`group:<name>@REDACTED` for Entra-synced groups, `tag:<name>` for tags, `*` for everyone) — there's no short-alias remapping.

Alongside these per-app rules, `acl.tf` also defines a handful of fixed grants not tied to any one app: `local.self_grant` (every member reaches their own devices), `local.remote_control_grant` (Infrastructure Platforms' Tailscale client remote-control web UI), `local.k8s_grant` (workload-cluster apiserver proxies), and `local.lan_grants` (each cluster's advertised LAN subnet — see [LAN reachability](#lan-reachability-per-cluster-subnet-routers) above).

See the [App reference](apps.md#tailscale-access-policy-tailscale) for the full field reference.
