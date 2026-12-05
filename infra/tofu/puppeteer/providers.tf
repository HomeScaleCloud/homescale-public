terraform {
  required_providers {
    terrakube = {
      source  = "registry.terraform.io/terrakube-io/terrakube"
      version = "0.35.1"
    }
  }
}

provider "terrakube" {
  endpoint = "https://REDACTED"
  token    = try(file("/var/run/secrets/kubernetes.io/serviceaccount/token"), null)
}
