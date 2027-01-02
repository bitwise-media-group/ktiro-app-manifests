# ktiro-app-manifests

[ktiro] as an **application image** for the platform clusters. This repo publishes `oci://<registry>/manifests/ktiro`: a
cosign-signed OCI artifact holding everything ktiro deploys on a cluster (the server, its route and image policy, and
the optional CloudNativePG database). The terraform module under `modules/google` installs it onto a cluster as a
self-contained application: it seeds the image, picks which builds it follows on every apply, and creates everything
ktiro needs outside the cluster - KMS keys, secret containers, the backup bucket, Workload Identity grants and the
`ktiro-vars` ConfigMap - through the cluster module's generic `modules/application`. The cluster module itself has no
knowledge of ktiro.

Until [ktiro ADR 0010] this content lived in the ktiro repository as `manifests/` and `modules/google`. Splitting it out
means a deployment change and a code release are no longer the same release, and the ktiro repository keeps the code and
its image.

| repo                           | role                                                                                |
| ------------------------------ | ----------------------------------------------------------------------------------- |
| **ktiro-app-manifests** (this) | the application image, and the terraform module that installs it onto a cluster     |
| [ktiro]                        | the code and the server image (`images/ktiro`), signed by its own `release.yaml`    |
| [flux-manifests]               | the platform: the entrypoint the FluxInstance syncs, and the CloudNativePG operator |
| [terraform-google-gke-flux]    | the GKE cluster module; `modules/google` installs through its `modules/application` |

## The seed contract

The cluster module's `modules/application` creates the seed objects in `flux-system` through the `application-ktiro`
helm release, and keeps them under terraform on every apply; this image ships no copy of them. The names are a fixed
contract between the repos:

| object                     | name              | namespace     | owner                         |
| -------------------------- | ----------------- | ------------- | ----------------------------- |
| `ResourceSetInputProvider` | `ktiro-manifests` | `flux-system` | terraform (`modules/google`)  |
| `ResourceSet`              | `ktiro-manifests` | `flux-system` | terraform (`modules/google`)  |
| `OCIRepository`            | `ktiro-manifests` | `flux-system` | `ResourceSet/ktiro-manifests` |
| `Kustomization`            | `ktiro`           | `flux-system` | `ResourceSet/ktiro-manifests` |
| `ConfigMap` (substitution) | `cluster-vars`    | `flux-system` | terraform (the cluster root)  |
| `ConfigMap` (substitution) | `ktiro-vars`      | `flux-system` | terraform (`modules/google`)  |

- The provider follows the module's `image` (`semver`, `channel`, passed straight through): by default the newest edge
  build in `<1.0.0-0 >=0.0.0-0`. The ResourceSet turns the newest match into a digest-pinned, signature-verified
  `OCIRepository` and the `Kustomization` that applies `./google` from it, substituting from `cluster-vars` and
  `ktiro-vars`.
- The range moves with the infrastructure: a release that needs new roles, grants or secret containers is a breaking
  release, and the module version that adds them moves the range in the same apply. Within a range, a release must never
  need new infrastructure.
- Destroying the module uninstalls the seed: the ResourceSet finalizer garbage-collects the Kustomization, whose
  finalizer prunes ktiro.

Two signing identities are in play and must not be confused:

| identity                        | default                                                    | verifies                                                    |
| ------------------------------- | ---------------------------------------------------------- | ----------------------------------------------------------- |
| `signed_identity_subject`       | this repo's `release.yaml` on `main`                       | this image, `manifests/ktiro` (the seed's `OCIRepository`)  |
| `image_signed_identity_subject` | [ktiro]'s `release.yaml` on `main` (`KTIRO_IMAGE_SUBJECT`) | the server image, `images/ktiro` (`verify-ktiro-signature`) |

Versions start at `0.3.0`, above every `manifests/ktiro` tag the ktiro repository published before the move, so the
seed's newest-tag pick only ever lands on a build of this repository.

## Layout

```text
manifests/                     <- the image root (patchy build packages it)
  common/                      cloud-neutral: the namespace, the server, its route, the image policy
  google/                      + ../common and the GKE health check
  components/database-cnpg/    the optional CloudNativePG cluster, inert unless KTIRO_DATABASE_PROVIDER=cnpg
  components/agent-runtime/    agentgateway (Substrate and kagent next), inert unless KTIRO_AGENT_RUNTIME=enabled
modules/google                 the installer: one module call against a cluster's application_target
charts/<entry>/                the agent runtime mirror (patchy mirror): kagent, Substrate, agentgateway
images/runtime-bootstrap/      the agent runtime's bootstrap script, built with Dockerfile.runtime-bootstrap
scripts/validate.sh, tests/    the render + schema harness (make test)
patchy.yaml, .github/workflows the release pipeline (patchy build: edge builds, promoted releases; patchy
                               mirror: the charts and their images, signed on every push to main)
```

## The agent runtime mirror

ktiro runs its agents on kagent and Agent Substrate behind its own agentgateway. `charts/` mirrors all three into the
platform registry at the usual `charts/<entry>` and `images/<source>` paths, vendored, digest-locked,
provenance-verified and scanned by `patchy mirror`, as flux-containers does for the platform's charts. The difference is
the signer: the release workflow's `mirror` job signs every chart and image as this repository's `release.yaml` on
`main`, and the namespaces ktiro installs them into verify that identity rather than the platform's. The
[chart pages](docs/charts/index.md) on the docs site list each pin, image and accepted finding.

One image is built here rather than mirrored: `images/ktiro-runtime-bootstrap` (`Dockerfile.runtime-bootstrap`), the
agent runtime's bootstrap Job. It carries Substrate's own `kubectl-ate`, built from the tagged source because Substrate
publishes no image of it, to create the signing pools Substrate's charts expect, and it keeps the database trust kagent
and Substrate log in with current (`images/runtime-bootstrap/bootstrap.sh`). `patchy build` publishes it with the
manifests artifact, signed as the same `release.yaml` identity.

Renovate opens a pull request when an upstream chart moves, one per lockstep group, and `patchy mirror upgrade`
regenerates everything derived from the pin in it. `PR Validate` re-derives each changed entry and demands byte-identity
before anything merges.

## Installing ktiro

```hcl
module "ktiro" {
  source = "git::https://github.com/bitwise-media-group/ktiro-app-manifests.git//modules/google?ref=vX.Y.Z"

  cluster = data.terraform_remote_state.cluster.outputs.application_target
}
```

[modules/google](modules/google/README.md) documents the optional `encryption`, `tenants` and `database` inputs, and
[database-cnpg](manifests/components/database-cnpg/README.md) the in-cluster database.

## Working here

`make test` renders and validates the manifests (`scripts/validate.sh`: kustomize, strict Flux substitution, the
ResourceSets with sample inputs, kubeconform) and runs the module's terraform tests with mocked providers. `make ci`
adds lint, the artifact build (`patchy build --all --dry-run`) and the docs site. `make mirror-validate` runs the whole
mirror pipeline (regenerate, verify, scan, lint) over every entry, and `make pr` includes it;
`make mirror-upgrade ENTRY=<name>` moves an entry's pin by hand.

[flux-manifests]: https://github.com/bitwise-media-group/flux-manifests
[ktiro]: https://github.com/bitwise-media-group/ktiro
[ktiro ADR 0010]:
  https://github.com/bitwise-media-group/ktiro/blob/main/docs/adr/0010-ktiro-ships-as-an-application-image.md
[terraform-google-gke-flux]: https://github.com/bitwise-media-group/terraform-google-gke-flux
