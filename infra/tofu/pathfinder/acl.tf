locals {
  tailscale_yaml_files = fileset("${path.module}/../../../apps", "*/tailscale.yaml")

  tailscale_yamls = {
    for f in local.tailscale_yaml_files :
    split("/", f)[0] => yamldecode(file("${path.module}/../../../apps/${f}"))
  }

  cluster_values_files = fileset("${path.module}/../../../clusters", "*/topf.yaml")

  cluster_values_yamls = {
    for f in local.cluster_values_files :
    split("/", f)[0] => yamldecode(file("${path.module}/../../../clusters/${f}"))
  }

  cluster_advertise_routes = sort(distinct(flatten([
    for name, y in local.cluster_values_yamls : try([y.data.nodeSubnet], [])
  ])))

  cluster_pod_service_routes = sort(distinct(flatten([
    for name, y in local.cluster_values_yamls : concat(try(y.data.podSubnets, []), try(y.data.serviceSubnets, []))
  ])))

  app_policies = {
    for name, y in local.tailscale_yamls :
    name => y.policy
    if try(y.policy, null) != null
  }

  app_policy_rules = merge([
    for app_name, policy in local.app_policies : {
      for idx, rule in policy.rules :
      length(policy.rules) == 1 ? app_name : "${app_name}-${idx}" => merge(rule, { app = app_name })
    }
  ]...)

  tag_owners = merge(
    {
      "tag:k8s"            = ["autogroup:admin", "tag:k8s"]
      "tag:k8s-api"        = ["tag:k8s"]
      "tag:talos-api"      = ["tag:k8s"]
      "tag:github-actions" = ["autogroup:admin"]
      "tag:tv"             = ["autogroup:admin"]
    },
    { for k in local.app_names : "tag:app-${k}" => ["tag:k8s"] },
    { for k in local.cluster_names : "tag:env-${k}" => ["tag:k8s"] },
  )

  app_grants = [
    for key, rule in local.app_policy_rules : {
      src = rule.sources
      dst = ["tag:app-${rule.app}"]
      ip  = [for p in try(rule.ports, []) : "${rule.protocol}:${p}"]
    }
  ]

  # tag:app-headlamp is deliberately NOT a source here: each Headlamp
  # instance now talks only to its own in-cluster apiserver (default
  # in-cluster serviceaccount, no Tailscale egress) instead of proxying to
  # every cluster's kube-apiserver-proxy, so it no longer needs this grant.
  k8s_grant = {
    src = ["group:team-infra-plat@REDACTED", "group:team-sec-plat@REDACTED", "group:sg-k8s-admin@REDACTED"]
    dst = ["tag:k8s-api"]
    ip  = ["tcp:443"]
  }

  # Talos's own in-cluster RBAC (allowedRoles/allowedKubernetesNamespaces, plus
  # Kubernetes RBAC on the talos.dev ServiceAccount CRD and its resulting Secrets
  # — see apps/rbac/templates/talos-api-access/) decides which Talos role each
  # caller actually ends up with. This grant only gets them to the apid port at
  # all; it is deliberately as broad as k8s_grant since the role gating happens
  # one layer down, not here. tag:github-actions is included so update-cluster's
  # talosctl calls can reach the Tailscale endpoint (talos.api.<shortname>...)
  # instead of relying solely on the node subnet route from lan_grants below.
  talos_api_grant = {
    src = ["group:team-infra-plat@REDACTED", "group:team-sec-plat@REDACTED", "group:sg-k8s-admin@REDACTED", "tag:github-actions"]
    dst = ["tag:talos-api"]
    ip  = ["tcp:50000"]
  }

  self_grant = {
    src = ["autogroup:member"]
    dst = ["autogroup:self"]
    ip  = ["*"]
  }

  remote_control_grant = {
    src = ["group:team-infra-plat@REDACTED"]
    dst = ["*"]
    ip  = ["tcp:5252"]
    app = {
      "tailscale.com/cap/webui" = [
        {
          canEdit = ["*"]
        }
      ]
    }
  }

  lan_grants = local.cluster_advertise_routes == [] ? [] : [
    {
      src = ["group:sg-k8s-admin@REDACTED", "tag:github-actions"]
      dst = local.cluster_advertise_routes
      ip  = ["*"]
    }
  ]

  pod_service_grants = local.cluster_pod_service_routes == [] ? [] : [
    {
      src = ["group:sg-k8s-admin@REDACTED"]
      dst = local.cluster_pod_service_routes
      ip  = ["*"]
    }
  ]

  grants = concat(local.app_grants, [local.k8s_grant, local.talos_api_grant, local.self_grant, local.remote_control_grant], local.lan_grants, local.pod_service_grants)

  node_attrs = [
    {
      target = ["autogroup:member"]
      attr   = ["mullvad"]
    },
    {
      target = ["tag:tv"]
      attr   = ["mullvad"]
    },
  ]
}

resource "tailscale_acl" "this" {
  acl = jsonencode({
    tagOwners = local.tag_owners
    grants    = local.grants
    nodeAttrs = local.node_attrs
    autoApprovers = {
      services = {
        "tag:k8s" = ["tag:k8s"]
      }
      routes = { for cidr in concat(local.cluster_advertise_routes, local.cluster_pod_service_routes) : cidr => ["tag:k8s"] }
    }
  })

  # Without this, apply 412s once the ACL has been touched outside Terraform.
  overwrite_existing_content = true
}
