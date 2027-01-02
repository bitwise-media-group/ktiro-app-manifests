# Copyright 2026 BitWise Media Group Ltd
# SPDX-License-Identifier: MIT

# The agent runtime's plumbing on Google Cloud (ktiro ADR 0010), for the
# manifests' agent-runtime component (manifests/components/agent-runtime).
# Nothing here exists while var.agent_runtime is null, the default.
#
# Agent Substrate keeps its sandboxes' snapshots in a bucket:
#
#   - its API server, ate-system/ate-api-server, copies and deletes them as
#     its own Workload Identity principal;
#   - every transfer to or from a node runs as a Google service account the
#     API server impersonates, on a token it narrows to one actor's objects.
#     Impersonation needs a service account, so this is the one the module
#     creates. It has no key;
#   - atelet, the agent on every node, gets no storage role at all. It pulls
#     the agents' images itself, so it reads the platform registry.
#
# The grants are the ones Substrate's own GKE setup makes.

locals {
  runtime = toset(var.agent_runtime != null ? ["true"] : [])

  snapshot_bucket = var.agent_runtime == null ? null : coalesce(
    var.agent_runtime.snapshots.bucket,
    "${var.cluster.project}-${var.cluster.name}-ktiro-snapshots",
  )

  # <location>-docker.pkg.dev/<project>/<repository> (var.cluster validates it)
  registry = regex("^(?P<location>[a-z0-9-]+)-docker\\.pkg\\.dev/(?P<project>[^/]+)/(?P<repository>[^/]+)$", var.cluster.platform_registry)

  runtime_vars = var.agent_runtime == null ? {} : {
    KTIRO_AGENT_RUNTIME = "enabled"
    # the mirror and the manifests image are signed by one workflow
    KTIRO_RUNTIME_SUBJECT                  = var.signed_identity_subject
    KTIRO_RUNTIME_SNAPSHOT_BUCKET          = local.snapshot_bucket
    KTIRO_RUNTIME_SNAPSHOT_SERVICE_ACCOUNT = google_service_account.snapshots["true"].email
    # the iss claim of the cluster's service account tokens
    KTIRO_RUNTIME_TOKEN_ISSUER = "https://container.googleapis.com/v1/projects/${var.cluster.project}/locations/${coalesce(var.cluster.location, "unset")}/clusters/${var.cluster.name}"
  }

  # who may read and write snapshots
  snapshot_members = var.agent_runtime == null ? {} : {
    ate-api-server = local.members.ate-api-server
    transfer       = google_service_account.snapshots["true"].member
  }
}

resource "google_storage_bucket" "snapshots" {
  for_each = local.runtime

  project  = var.cluster.project
  name     = local.snapshot_bucket
  location = var.agent_runtime.snapshots.location

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  # a bucket still holding snapshots is never destroyed by terraform
  force_destroy = false

  # Substrate deletes the snapshots nothing refers to, so no rule expires a
  # live object by age: that would strand a suspended session.
  lifecycle_rule {
    condition {
      age = 1
    }
    action {
      type = "AbortIncompleteMultipartUpload"
    }
  }

  labels = {
    "app-kubernetes-io-name" = "ktiro"
  }

  lifecycle {
    precondition {
      condition     = can(regex("^[a-z0-9][a-z0-9_-]{1,61}[a-z0-9]$", local.snapshot_bucket))
      error_message = "the snapshot bucket name (agent_runtime.snapshots.bucket, or <project>-<cluster name>-ktiro-snapshots) must be 3 to 63 lowercase letters, digits, underscores or hyphens: set agent_runtime.snapshots.bucket."
    }
  }
}

resource "google_service_account" "snapshots" {
  for_each = local.runtime

  project      = var.cluster.project
  account_id   = var.agent_runtime.snapshots.service_account
  display_name = "ktiro agent snapshot transfers (${var.cluster.name})"
  description  = "Impersonated by ate-system/ate-api-server on ${var.cluster.name} for snapshot transfers. Has no key."
}

resource "google_service_account_iam_member" "snapshots_token_creator" {
  for_each = google_service_account.snapshots

  service_account_id = each.value.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = local.members.ate-api-server
}

resource "google_storage_bucket_iam_member" "snapshots" {
  for_each = local.snapshot_members

  bucket = google_storage_bucket.snapshots["true"].name
  role   = "roles/storage.objectAdmin"
  member = each.value
}

# storage.buckets.get, which objectAdmin does not carry
resource "google_storage_bucket_iam_member" "snapshots_bucket_viewer" {
  for_each = local.snapshot_members

  bucket = google_storage_bucket.snapshots["true"].name
  role   = "roles/storage.bucketViewer"
  member = each.value
}

resource "google_artifact_registry_repository_iam_member" "atelet" {
  for_each = toset(try(var.agent_runtime.grant_registry_read, false) ? ["true"] : [])

  project    = local.registry.project
  location   = local.registry.location
  repository = local.registry.repository
  role       = "roles/artifactregistry.reader"
  member     = local.members.atelet
}
