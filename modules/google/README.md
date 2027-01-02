# ktiro on GKE

Installs the ktiro prototype onto a [terraform-google-gke-flux] cluster as a self-contained application, through that
repo's `modules/application`: the seed (`application-ktiro`), the `ktiro-vars` ConfigMap and the pre-created `ktiro`
namespace. By default ktiro holds no cloud identity and no state, so there is nothing else to create. Three optional
inputs add it: `encryption` (a Cloud KMS key per tenant), `database` (the in-cluster database's seed keys and an
optional backup bucket) and `agent_runtime` (the snapshot bucket and the runtime's seed keys). Workloads are granted
roles as their own [Workload Identity Federation] principals, each on the one resource it needs, with no
`iam.gke.io/gcp-service-account` annotation. The only Google service account is the one `agent_runtime` creates for
snapshot transfers, which has no key.

```hcl
module "ktiro" {
  source = "git::https://github.com/bitwise-media-group/ktiro-app-manifests.git//modules/google?ref=<sha>"

  cluster = module.cluster.application_target
}
```

The prototype is served publicly, with no sign-in, at `https://<host>.<PLATFORM_DOMAIN>` (`ktiro` by default). It runs
on demo data only.

| Input                     | Default                                               | What                                                     |
| ------------------------- | ----------------------------------------------------- | -------------------------------------------------------- |
| `cluster`                 | required                                              | the cluster root's `application_target`, verbatim        |
| `host`                    | `ktiro`                                               | the host label (`KTIRO_HOST`)                            |
| `image`                   | `{ channel = "edge", semver = "<1.0.0-0 >=0.0.0-0" }` | which manifests builds the seed follows                  |
| `signed_identity_subject` | this repo's `release.yaml` on `main`                  | the keyless identity the manifests image is verified by |
| `image_signed_identity_subject` | ktiro's `release.yaml` on `main`                | the keyless identity the server image is verified by (`KTIRO_IMAGE_SUBJECT`) |
| `extra_vars`              | `{}`                                                  | further `ktiro-vars` keys (not `KTIRO_*`)                |
| `encryption`              | `null` (off)                                          | the KMS key ring for the tenant keys                     |
| `tenants`                 | `{}`                                                  | one KMS key per tenant slug (needs `encryption`)         |
| `database`                | `{ provider = "none" }`                               | the database: provider, CNPG instances, backup bucket    |
| `agent_runtime`           | `null` (off)                                          | kagent, Substrate and agentgateway, and their snapshots  |

Outputs: `release`, `vars`, `host`, `seed_depends_on`, `key_uris`, `workload_members`, `backup_bucket` and `snapshots`.

## Encryption

ktiro encrypts personal data and tenant secrets in the application ([ADR 0006]): each tenant's KEK is a Cloud KMS key
that wraps the per-subject DEKs. Setting `encryption` creates:

- the key ring `ktiro` in `encryption.location` (in `encryption.project`, or the cluster's project);
- a key `tenant-<slug>` per entry of `tenants`, rotating every `rotation_period` (90 days by default). Keys carry
  `prevent_destroy`: destroying a KEK shreds the whole tenant;
- on each tenant key and nowhere else, `roles/cloudkms.cryptoKeyEncrypterDecrypter` (wrap and unwrap DEKs) and
  `roles/cloudkms.viewer` (read the key's primary version, so the rewrap job sees rotations) for the ktiro server's
  Kubernetes service account `ktiro/ktiro`, as its Workload Identity principal. Nothing is granted on the key ring or
  the project.

```hcl
module "ktiro" {
  source = "git::https://github.com/bitwise-media-group/ktiro-app-manifests.git//modules/google?ref=<sha>"

  cluster    = module.cluster.application_target
  encryption = { location = "europe-west2" }
  tenants    = { "bitwise-media-group" = {} }
}
```

The project needs the Cloud KMS API (`cloudkms.googleapis.com`) enabled. `key_uris` maps each slug to its key's
`gcpkms://projects/…/cryptoKeys/tenant-<slug>` URI, the value of that `Tenant`'s `spec.kms.keyURI`.

## Database

`database` drives the manifests' database wiring ([ADR 0004]; `manifests/components/database-cnpg`). The default,
`provider = "none"`, creates and publishes nothing. `extra_vars` cannot set `KTIRO_*` keys, so the module publishes the
database keys itself, and only when they differ from the defaults the manifests carry:

| Input                     | `ktiro-vars` key               | When published                                    |
| ------------------------- | ------------------------------ | ------------------------------------------------- |
| `database.provider`       | `KTIRO_DATABASE_PROVIDER`      | not `none`; `cnpg` is the only other value so far |
| `database.instances`      | `KTIRO_DATABASE_INSTANCES`     | set (the manifests default to 3; 1 suits dev)     |
| `database.backups.bucket` | `KTIRO_DATABASE_BACKUP_BUCKET` | `database.backups` set                            |

Every other `KTIRO_DATABASE_*` key keeps its manifest default. With `cnpg`, the seed also waits for the `cloudnative-pg`
and `cert-manager` platform components (`seed_depends_on`), which the cluster must elect in its `PLATFORM_COMPONENTS`.

Nothing else is needed for the logins, and nothing is added out of band: every database login is a TLS client
certificate that cert-manager issues and renews in the cluster ([ADR 0004], amended), so there is no password and no
Secret Manager container.

`database.backups = { location = "EU" }` (cnpg only) adds the bucket CloudNativePG archives WAL and daily base backups
to, named `<project>-<cluster name>-ktiro-db-backups` unless `bucket` names it. It has uniform access, public access
prevention and versioning, and terraform never force-destroys it. Barman deletes backups that fall out of the 30-day
recovery window (`KTIRO_DATABASE_BACKUP_RETENTION`'s default); versioning keeps each deleted object for 30 more days,
after which a lifecycle rule removes it. No rule deletes live objects by age. The CNPG cluster's own service account,
`ktiro/ktiro-db`, gets `roles/storage.objectUser` and `roles/storage.legacyBucketReader` (the bucket-exists check) on
the bucket alone.

## Agent runtime

`agent_runtime` turns on the manifests' [agent-runtime component]: agentgateway, Agent Substrate and kagent.

```hcl
module "ktiro" {
  source = "git::https://github.com/bitwise-media-group/ktiro-app-manifests.git//modules/google?ref=<sha>"

  cluster       = module.cluster.application_target
  database      = { provider = "cnpg" }
  agent_runtime = { snapshots = { location = "europe-west2" } }
}
```

It needs a `database`, Kubernetes 1.37 or later, and an `application_target` that carries `location`. It publishes
`KTIRO_AGENT_RUNTIME` and every `KTIRO_RUNTIME_*` key the component requires, and creates what Substrate keeps sandbox
snapshots with:

- a private bucket, `<project>-<cluster name>-ktiro-snapshots` unless `snapshots.bucket` names it. Terraform never
  force-destroys it, and no rule expires a live object, because that would strand a suspended session;
- the service account `ktiro-snapshots`, which has no key. Substrate's API server, `ate-system/ate-api-server`,
  impersonates it for each transfer on a token narrowed to one actor's objects. Name it with
  `snapshots.service_account` when two clusters share a project;
- `roles/storage.objectAdmin` and `roles/storage.bucketViewer` on that bucket for those two, and for nothing else;
- `roles/artifactregistry.reader` on the platform registry's repository for `ate-system/atelet`, which pulls the agents'
  images itself. Where this configuration may not change that repository's IAM, set `grant_registry_read = false` and
  have its owner grant the role to `workload_members.atelet`: no agent starts without it.

[agent-runtime component]: ../../manifests/components/agent-runtime/README.md
[ADR 0004]: https://github.com/bitwise-media-group/ktiro/blob/main/docs/adr/0004-postgresql-runtime-state-minimal-crds.md
[ADR 0006]: https://github.com/bitwise-media-group/ktiro/blob/main/docs/adr/0006-application-level-envelope-encryption.md
[Workload Identity Federation]: https://cloud.google.com/kubernetes-engine/docs/concepts/workload-identity
[terraform-google-gke-flux]: https://github.com/bitwise-media-group/terraform-google-gke-flux

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.11, < 2 |
| google | >= 7.46, < 9 |
| helm | >= 3.0, < 4 |

## Providers

| Name | Version |
| ---- | ------- |
| google | >= 7.46, < 9 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| application | bitwise-media-group/gke-flux/google//modules/application | 0.1.1 |

## Resources

| Name | Type |
| ---- | ---- |
| [google_artifact_registry_repository_iam_member.atelet](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/artifact_registry_repository_iam_member) | resource |
| [google_kms_crypto_key.tenant](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/kms_crypto_key) | resource |
| [google_kms_crypto_key_iam_member.encrypter_decrypter](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/kms_crypto_key_iam_member) | resource |
| [google_kms_crypto_key_iam_member.version_reader](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/kms_crypto_key_iam_member) | resource |
| [google_kms_key_ring.main](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/kms_key_ring) | resource |
| [google_service_account.snapshots](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/service_account) | resource |
| [google_service_account_iam_member.snapshots_token_creator](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/service_account_iam_member) | resource |
| [google_storage_bucket.backups](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/storage_bucket) | resource |
| [google_storage_bucket.snapshots](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/storage_bucket) | resource |
| [google_storage_bucket_iam_member.backups](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/storage_bucket_iam_member) | resource |
| [google_storage_bucket_iam_member.backups_bucket_reader](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/storage_bucket_iam_member) | resource |
| [google_storage_bucket_iam_member.snapshots](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/storage_bucket_iam_member) | resource |
| [google_storage_bucket_iam_member.snapshots_bucket_viewer](https://registry.terraform.io/providers/hashicorp/google/latest/docs/resources/storage_bucket_iam_member) | resource |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| cluster | The cluster to install ktiro onto: pass terraform-google-gke-flux's application\_target output verbatim (through<br/>terraform\_remote\_state or any other channel). It is handed to that repo's modules/application unchanged, and<br/>supplies the platform registry the image is published beneath (oci://<platform\_registry>/manifests/ktiro) and the<br/>signing mode (keyless clusters verify the image against signed\_identity\_subject, KMS-keyed clusters against the<br/>cosign-pub Secret). | <pre>object({<br/>    name              = string<br/>    namespace         = string<br/>    platform_registry = string<br/>    tree              = string<br/>    issuer            = optional(string)<br/>    keyed             = bool<br/>    project           = string<br/>    project_number    = string<br/>    workload_pool     = string<br/>    secret_prefix     = string<br/><br/>    location             = optional(string)<br/>    node_locations       = optional(set(string), [])<br/>    node_service_account = optional(string)<br/>  })</pre> | n/a | yes |
| agent\_runtime | Turns on the agent runtime (ktiro ADR 0010; the manifests' agent-runtime component): agentgateway, Agent Substrate<br/>and kagent, published to the manifests as KTIRO\_AGENT\_RUNTIME and the KTIRO\_RUNTIME\_* keys. Null, the default,<br/>creates and publishes nothing. It needs a database, cluster.location (the issuer of the cluster's service account<br/>tokens names it) and Kubernetes 1.37 or later.<br/>  - snapshots: the bucket Substrate keeps sandbox snapshots in. location is the bucket's location; bucket its name,<br/>    null meaning <cluster.project>-<cluster.name>-ktiro-snapshots; service\_account the account ID of the Google<br/>    service account transfers run as, which must differ between clusters that share a project.<br/>  - grant\_registry\_read: grants atelet, which pulls the agents' images, roles/artifactregistry.reader on the<br/>    platform registry's repository. Set it to false where this configuration may not change that repository's IAM,<br/>    and have its owner grant the role to workload\_members.atelet instead: no agent starts without it. | <pre>object({<br/>    snapshots = object({<br/>      location        = string<br/>      bucket          = optional(string)<br/>      service_account = optional(string, "ktiro-snapshots")<br/>    })<br/>    grant_registry_read = optional(bool, true)<br/>  })</pre> | `null` | no |
| database | ktiro's database (docs/adr/0004), published to the manifests as KTIRO\_DATABASE\_* keys in ktiro-vars (extra\_vars<br/>cannot set KTIRO\_* keys). The default, provider none, creates and publishes nothing, so callers without a database<br/>plan no change; every other KTIRO\_DATABASE\_* key keeps the default the manifests carry.<br/>  - provider: none (no database) or cnpg (the in-cluster CloudNativePG cluster of the manifests' database-cnpg<br/>    component; the cluster must elect the cloudnative-pg and cert-manager platform components, which the seed<br/>    then depends on). Anything but none publishes KTIRO\_DATABASE\_PROVIDER. Its logins are client certificates<br/>    issued in-cluster, so nothing is created in Secret Manager.<br/>  - instances: CNPG instances (KTIRO\_DATABASE\_INSTANCES); null keeps the manifests' 3. 1 suits a dev cluster.<br/>  - backups: a backup bucket (KTIRO\_DATABASE\_BACKUP\_BUCKET) the CNPG cluster's ktiro/ktiro-db writes; null, no<br/>    backups. location is the bucket's location; bucket its name, null meaning<br/>    <cluster.project>-<cluster.name>-ktiro-db-backups. | <pre>object({<br/>    provider  = optional(string, "none")<br/>    instances = optional(number)<br/>    backups = optional(object({<br/>      location = string<br/>      bucket   = optional(string)<br/>    }))<br/>  })</pre> | `{}` | no |
| encryption | Turns on ktiro's application-level encryption (docs/adr/0006): a Cloud KMS key ring holding one key per tenant<br/>(var.tenants), each usable by the ktiro server's Kubernetes service account ktiro/ktiro through a direct Workload<br/>Identity Federation grant on that key, and by nothing else. Null, the default, creates none of it, so callers that<br/>predate encryption plan no change. The project needs the Cloud KMS API enabled.<br/>  - location: the key ring's Cloud KMS location, a region (europe-west2) or multi-region (europe).<br/>  - project: the project the key ring lives in; null means cluster.project.<br/>  - key\_ring: the key ring's name. Cloud KMS never deletes a key ring, so the name is taken for good.<br/>  - rotation\_period: each key's automatic rotation period, whole seconds with an s suffix, at least a day<br/>    (86400s); 90 days by default. ktiro's rewrap job follows the rotation (internal/crypto).<br/>  - protection\_level: SOFTWARE or HSM. | <pre>object({<br/>    location         = string<br/>    project          = optional(string)<br/>    key_ring         = optional(string, "ktiro")<br/>    rotation_period  = optional(string, "7776000s")<br/>    protection_level = optional(string, "SOFTWARE")<br/>  })</pre> | `null` | no |
| extra\_vars | Further ktiro-vars keys merged beside the ones this module owns. Keys must be SCREAMING\_SNAKE\_CASE and must not be<br/>one of this module's own keys (KTIRO\_*): set those through their own inputs. | `map(string)` | `{}` | no |
| host | The label ktiro is served under, published as KTIRO\_HOST: the prototype is https://<host>.<PLATFORM\_DOMAIN>, on the<br/>platform gateway's wildcard listener and certificate, and public (no sign-in). An RFC-1035 label. | `string` | `"ktiro"` | no |
| image | Which builds of the manifests image (oci://<cluster.platform\_registry>/manifests/ktiro) the seed follows, passed<br/>straight through to the cluster module's modules/application image (semver and channel only). The default follows<br/>the edge channel below 1.0.0, so every push to main reaches the cluster.<br/>  - semver: the tag range; with channel edge it needs a pre-release bound (^0.1.0-0). A range matching no tag<br/>    prunes the application.<br/>  - channel: edge or stable. edge follows the newest <version>-edge.<yyyymmddhhmmss>.g<commit> build; stable<br/>    follows the newest vX.Y.Z and takes no semver. | <pre>object({<br/>    semver  = optional(string)<br/>    channel = optional(string)<br/>  })</pre> | <pre>{<br/>  "channel": "edge",<br/>  "semver": "<1.0.0-0 >=0.0.0-0"<br/>}</pre> | no |
| image\_signed\_identity\_subject | Fulcio certificate-subject regexp (keyless cosign) of the workflow that signs the ktiro server image, published as<br/>KTIRO\_IMAGE\_SUBJECT for the image's own verify-ktiro-signature policy. bitwise-media-group/ktiro's release.yaml on<br/>main by default: the image is built there, and this repo only deploys it. Ignored on KMS-keyed clusters, which<br/>verify against the signing key instead. | `string` | `"^https://github.com/bitwise-media-group/ktiro/.github/workflows/release.yaml@refs/heads/main$"` | no |
| signed\_identity\_subject | Fulcio certificate-subject regexp (keyless cosign) of the workflow that signs the manifests image: the seed's verify<br/>subject. This repo's release.yaml on main by default, which signs edge builds and (by promotion) every release.<br/>Ignored on KMS-keyed clusters (cluster.keyed), which verify against the signing key instead. | `string` | `"^https://github.com/bitwise-media-group/ktiro-app-manifests/.github/workflows/release.yaml@refs/heads/main$"` | no |
| tenants | ktiro's tenants, keyed by slug (the Tenant resource's spec.slug): each gets a Cloud KMS key tenant-<slug> in the<br/>key ring, its KEK, whose gcpkms:// URI (output key\_uris) goes in the Tenant's spec.kms.keyURI. Needs encryption.<br/>A tenant's key cannot be destroyed by dropping it here (prevent\_destroy): destroying a KEK shreds the tenant.<br/>  - rotation\_period: overrides encryption.rotation\_period for this tenant's key. | <pre>map(object({<br/>    rotation_period = optional(string)<br/>  }))</pre> | `{}` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| backup\_bucket | The CNPG backup bucket's name (KTIRO\_DATABASE\_BACKUP\_BUCKET), or null without backups. |
| host | The host label: ktiro is served at https://<host>.<PLATFORM\_DOMAIN>. The domain is a cluster var terraform does not<br/>see here, so the full URL is the caller's to compose. |
| key\_uris | Each tenant's KEK as the gocloud.dev URI the Tenant resource's spec.kms.keyURI takes, keyed by slug:<br/>gcpkms://projects/<project>/locations/<location>/keyRings/<key\_ring>/cryptoKeys/tenant-<slug>. Empty without<br/>encryption. |
| release | The seed release (application-ktiro) in the cluster's flux namespace, reconciled by every apply. |
| seed\_depends\_on | The platform components the seed's Kustomization waits for: kyverno-policies, plus cloudnative-pg with database.provider cnpg. |
| snapshots | Where Agent Substrate keeps sandbox snapshots: the bucket and the email of the service account transfers run as. Null without agent\_runtime. |
| vars | The ktiro-vars ConfigMap contents: the host label, the image signing subject, any KTIRO\_DATABASE\_* keys database sets and KTIRO\_RUNTIME\_* keys agent\_runtime sets, plus extra\_vars. |
| workload\_members | The direct Workload Identity Federation principal of each Kubernetes service account this module grants to, keyed<br/>by service account: in namespace ktiro, ktiro (the tenant keys) with encryption and ktiro-db (the backup bucket)<br/>with backups; in ate-system, ate-api-server (the snapshot bucket, and impersonating its transfer account) and<br/>atelet (the platform registry) with agent\_runtime. None needs an iam.gke.io/gcp-service-account annotation. |
<!-- END_TF_DOCS -->