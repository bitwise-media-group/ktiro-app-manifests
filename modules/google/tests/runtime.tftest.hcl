# Copyright 2026 BitWise Media Group Ltd
# SPDX-License-Identifier: MIT

# Contract tests for the agent runtime's plumbing, with mocked google and helm
# providers: nothing by default, the published keys, the snapshot bucket, the
# transfer account and every grant, and the input guards. The enabled runs
# apply, because the account's email is only known then.

mock_provider "google" {
  mock_resource "google_service_account" {
    defaults = {
      email  = "ktiro-snapshots@ci-test-project.iam.gserviceaccount.com"
      member = "serviceAccount:ktiro-snapshots@ci-test-project.iam.gserviceaccount.com"
      name   = "projects/ci-test-project/serviceAccounts/ktiro-snapshots@ci-test-project.iam.gserviceaccount.com"
    }
  }
}

mock_provider "helm" {}

variables {
  # terraform-google-gke-flux's application_target, as a cluster root exports it
  cluster = {
    name              = "ci-test"
    namespace         = "flux-system"
    platform_registry = "us-central1-docker.pkg.dev/registry-project/platform"
    tree              = "google"
    issuer            = "^https://token\\.actions\\.githubusercontent\\.com$"
    keyed             = false
    project           = "ci-test-project"
    project_number    = "111111111111"
    workload_pool     = "ci-test-project.svc.id.goog"
    secret_prefix     = "ci-test-"
    location          = "us-central1"
  }
  database = { provider = "cnpg" }
}

run "off_by_default" {
  command = plan

  assert {
    condition     = length([for key in keys(output.vars) : key if startswith(key, "KTIRO_RUNTIME_") || key == "KTIRO_AGENT_RUNTIME"]) == 0
    error_message = "without agent_runtime no runtime key is published"
  }

  assert {
    condition     = length(google_storage_bucket.snapshots) == 0 && length(google_service_account.snapshots) == 0 && length(google_artifact_registry_repository_iam_member.atelet) == 0
    error_message = "without agent_runtime nothing is created"
  }

  assert {
    condition     = output.snapshots == null && length(output.workload_members) == 0
    error_message = "without agent_runtime the outputs are empty"
  }
}

run "enabled" {
  variables {
    agent_runtime = { snapshots = { location = "us-central1" } }
  }

  assert {
    condition = (
      output.vars.KTIRO_AGENT_RUNTIME == "enabled" &&
      output.vars.KTIRO_RUNTIME_SUBJECT == var.signed_identity_subject &&
      output.vars.KTIRO_RUNTIME_SNAPSHOT_BUCKET == "ci-test-project-ci-test-ktiro-snapshots" &&
      output.vars.KTIRO_RUNTIME_SNAPSHOT_SERVICE_ACCOUNT == "ktiro-snapshots@ci-test-project.iam.gserviceaccount.com" &&
      output.vars.KTIRO_RUNTIME_TOKEN_ISSUER == "https://container.googleapis.com/v1/projects/ci-test-project/locations/us-central1/clusters/ci-test"
    )
    error_message = "every key the agent-runtime component requires is published"
  }

  assert {
    condition     = google_storage_bucket.snapshots["true"].public_access_prevention == "enforced" && google_storage_bucket.snapshots["true"].uniform_bucket_level_access && !google_storage_bucket.snapshots["true"].force_destroy
    error_message = "the snapshot bucket is private and never force-destroyed"
  }

  assert {
    condition     = alltrue([for rule in google_storage_bucket.snapshots["true"].lifecycle_rule : one(rule.action).type == "AbortIncompleteMultipartUpload"])
    error_message = "no lifecycle rule deletes a live snapshot"
  }

  assert {
    condition = toset([for grant in google_storage_bucket_iam_member.snapshots : grant.member]) == toset([
      "principal://iam.googleapis.com/projects/111111111111/locations/global/workloadIdentityPools/ci-test-project.svc.id.goog/subject/ns/ate-system/sa/ate-api-server",
      "serviceAccount:ktiro-snapshots@ci-test-project.iam.gserviceaccount.com",
    ])
    error_message = "only the API server and the transfer account write snapshots: atelet must not"
  }

  assert {
    condition     = google_service_account_iam_member.snapshots_token_creator["true"].role == "roles/iam.serviceAccountTokenCreator" && endswith(google_service_account_iam_member.snapshots_token_creator["true"].member, "/ns/ate-system/sa/ate-api-server")
    error_message = "only the API server impersonates the transfer account"
  }

  assert {
    condition = (
      google_artifact_registry_repository_iam_member.atelet["true"].project == "registry-project" &&
      google_artifact_registry_repository_iam_member.atelet["true"].location == "us-central1" &&
      google_artifact_registry_repository_iam_member.atelet["true"].repository == "platform" &&
      endswith(google_artifact_registry_repository_iam_member.atelet["true"].member, "/ns/ate-system/sa/atelet")
    )
    error_message = "atelet reads the platform registry, in the registry's own project"
  }
}

run "registry_granted_elsewhere" {
  variables {
    agent_runtime = {
      snapshots           = { location = "EU", bucket = "named-bucket", service_account = "other-snapshots" }
      grant_registry_read = false
    }
  }

  assert {
    condition     = length(google_artifact_registry_repository_iam_member.atelet) == 0 && contains(keys(output.workload_members), "atelet")
    error_message = "with the grant off, the member to grant is still an output"
  }

  assert {
    condition     = output.snapshots.bucket == "named-bucket" && google_service_account.snapshots["true"].account_id == "other-snapshots"
    error_message = "the bucket and account can be named"
  }
}

run "needs_a_database" {
  command = plan

  variables {
    database      = { provider = "none" }
    agent_runtime = { snapshots = { location = "us-central1" } }
  }

  expect_failures = [var.agent_runtime]
}

run "needs_the_cluster_location" {
  command = plan

  variables {
    cluster = {
      name              = "ci-test"
      namespace         = "flux-system"
      platform_registry = "us-central1-docker.pkg.dev/registry-project/platform"
      tree              = "google"
      issuer            = "^https://token\\.actions\\.githubusercontent\\.com$"
      keyed             = false
      project           = "ci-test-project"
      project_number    = "111111111111"
      workload_pool     = "ci-test-project.svc.id.goog"
      secret_prefix     = "ci-test-"
    }
    agent_runtime = { snapshots = { location = "us-central1" } }
  }

  expect_failures = [var.agent_runtime]
}

run "rejects_a_bad_service_account" {
  command = plan

  variables {
    agent_runtime = { snapshots = { location = "us-central1", service_account = "No" } }
  }

  expect_failures = [var.agent_runtime]
}
