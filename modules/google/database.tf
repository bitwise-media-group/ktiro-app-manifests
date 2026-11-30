# Copyright 2026 BitWise Media Group Ltd
# SPDX-License-Identifier: MIT

# ktiro's database plumbing on Google Cloud (docs/adr/0004), for the
# manifests' database-cnpg component (manifests/components/database-cnpg).
# Nothing here exists while var.database.provider is none, the default.
#
# There are no passwords to hold: every database login is a client
# certificate cert-manager issues and renews in the cluster, so nothing lives
# in Secret Manager and nothing is added out of band. What this file creates:
#
#   - With database.backups set: the bucket the CNPG cluster archives WAL and
#     base backups to, written by the cluster's own ktiro/ktiro-db
#     (roles/storage.objectUser, plus roles/storage.legacyBucketReader for
#     the bucket check, both on the bucket). Barman deletes what falls out
#     of its 30-day recovery window (KTIRO_DATABASE_BACKUP_RETENTION's
#     default); versioning keeps each deleted object recoverable for another
#     30 days before the lifecycle rule removes it.

locals {
  database = var.database.provider != "none"
  cnpg     = var.database.provider == "cnpg"

  backups = toset(var.database.backups != null ? ["true"] : [])
  backup_bucket = var.database.backups == null ? null : coalesce(
    var.database.backups.bucket,
    "${var.cluster.project}-${var.cluster.name}-ktiro-db-backups",
  )

  # matches the manifests' KTIRO_DATABASE_BACKUP_RETENTION default (30d)
  backup_retention_days = 30

  database_vars = merge(
    local.database ? { KTIRO_DATABASE_PROVIDER = var.database.provider } : {},
    var.database.instances != null ? { KTIRO_DATABASE_INSTANCES = tostring(var.database.instances) } : {},
    local.backup_bucket != null ? { KTIRO_DATABASE_BACKUP_BUCKET = local.backup_bucket } : {},
  )
}

resource "google_storage_bucket" "backups" {
  for_each = local.backups

  project  = var.cluster.project
  name     = local.backup_bucket
  location = var.database.backups.location

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  # a bucket still holding backups is never destroyed by terraform
  force_destroy = false

  versioning {
    enabled = true
  }

  # Barman deletes backups that leave its recovery window; versioning keeps
  # each for another retention period, then it goes.
  lifecycle_rule {
    condition {
      days_since_noncurrent_time = local.backup_retention_days
    }
    action {
      type = "Delete"
    }
  }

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
      condition     = can(regex("^[a-z0-9][a-z0-9._-]{1,61}[a-z0-9]$", local.backup_bucket))
      error_message = "the backup bucket name (database.backups.bucket, or <project>-<cluster name>-ktiro-db-backups) must be 3 to 63 lowercase letters, digits, dots, underscores or hyphens: set database.backups.bucket."
    }
  }
}

resource "google_storage_bucket_iam_member" "backups" {
  for_each = google_storage_bucket.backups

  bucket = each.value.name
  role   = "roles/storage.objectUser"
  member = local.members.ktiro-db
}

# barman-cloud checks the bucket exists before it writes (storage.buckets.get),
# which objectUser does not carry; legacyBucketReader adds that read on this
# bucket alone.
resource "google_storage_bucket_iam_member" "backups_bucket_reader" {
  for_each = google_storage_bucket.backups

  bucket = each.value.name
  role   = "roles/storage.legacyBucketReader"
  member = local.members.ktiro-db
}
