# Copyright 2026 BitWise Media Group Ltd
# SPDX-License-Identifier: MIT

output "release" {
  description = "The seed release (application-ktiro) in the cluster's flux namespace, reconciled by every apply."
  value       = module.application.release
}

output "vars" {
  description = "The ktiro-vars ConfigMap contents: the host label, the image signing subject, any KTIRO_DATABASE_* keys database sets and KTIRO_RUNTIME_* keys agent_runtime sets, plus extra_vars."
  value       = merge(var.extra_vars, local.vars)
}

output "seed_depends_on" {
  description = "The platform components the seed's Kustomization waits for: kyverno-policies, plus cloudnative-pg with database.provider cnpg."
  value       = local.seed_depends_on
}

output "host" {
  description = <<-EOT
    The host label: ktiro is served at https://<host>.<PLATFORM_DOMAIN>. The domain is a cluster var terraform does not
    see here, so the full URL is the caller's to compose.
  EOT
  value       = var.host
}

output "key_uris" {
  description = <<-EOT
    Each tenant's KEK as the gocloud.dev URI the Tenant resource's spec.kms.keyURI takes, keyed by slug:
    gcpkms://projects/<project>/locations/<location>/keyRings/<key_ring>/cryptoKeys/tenant-<slug>. Empty without
    encryption.
  EOT
  value = {
    for slug, key in google_kms_crypto_key.tenant :
    slug => "gcpkms://projects/${local.kms_project}/locations/${var.encryption.location}/keyRings/${google_kms_key_ring.main["true"].name}/cryptoKeys/${key.name}"
  }
}

output "workload_members" {
  description = <<-EOT
    The direct Workload Identity Federation principal of each Kubernetes service account this module grants to, keyed
    by service account: in namespace ktiro, ktiro (the tenant keys) with encryption and ktiro-db (the backup bucket)
    with backups; in ate-system, ate-api-server (the snapshot bucket, and impersonating its transfer account) and
    atelet (the platform registry) with agent_runtime. None needs an iam.gke.io/gcp-service-account annotation.
  EOT
  value = merge(
    var.encryption != null ? { ktiro = local.members.ktiro } : {},
    local.backup_bucket != null ? { ktiro-db = local.members.ktiro-db } : {},
    var.agent_runtime != null ? { ate-api-server = local.members.ate-api-server, atelet = local.members.atelet } : {},
  )
}

output "backup_bucket" {
  description = "The CNPG backup bucket's name (KTIRO_DATABASE_BACKUP_BUCKET), or null without backups."
  value       = local.backup_bucket
}

output "snapshots" {
  description = "Where Agent Substrate keeps sandbox snapshots: the bucket and the email of the service account transfers run as. Null without agent_runtime."
  value = var.agent_runtime == null ? null : {
    bucket          = local.snapshot_bucket
    service_account = google_service_account.snapshots["true"].email
  }
}
