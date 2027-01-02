# agent-runtime

The agent runtime ktiro runs its agents on: [agentgateway](https://agentgateway.dev/), Agent Substrate and
[kagent](https://kagent.dev/) ([ktiro ADR 0010], intent 0034). Every chart and image comes from this repository's own
mirror (`charts/`), signed by its release workflow, and is verified against that identity rather than the platform's.

It's a kustomize `Component`, included by `manifests/google`, and **inert by default**: every ResourceSet renders
nothing unless the seed sets `KTIRO_AGENT_RUNTIME=enabled`.

It needs Kubernetes 1.37 or later (Substrate uses `PodCertificateRequest` and `ClusterTrustBundle`) and a database.

## What it creates

With `KTIRO_AGENT_RUNTIME=enabled`:

| Object                           | Name                                                | Notes                                                                                                                                  |
| -------------------------------- | --------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| `Namespace`                      | `agentgateway-system`                               | Pod Security `restricted`                                                                                                              |
| `Namespace`                      | `podcertificate-controller-system`                  | Pod Security `restricted`, for Substrate's pod certificate controller                                                                  |
| `Namespace`                      | `ate-system`                                        | Pod Security `privileged`: atelet runs gVisor on every node, with host paths and privileges                                            |
| `Namespace`                      | `kagent`                                            | Pod Security `privileged`: Substrate runs the WorkerPool's gVisor workers here as root with `SYS_ADMIN`; labelled `ate.dev/api-access` |
| `PolicyException` (in `kyverno`) | `ktiro-agent-runtime-images`                        | exempts exactly those four namespaces from `verify-platform-signature`                                                                 |
| `ImageValidatingPolicy`          | `verify-ktiro-runtime-signature`                    | every image in those namespaces must carry this repository's release workflow signature (`KTIRO_RUNTIME_SUBJECT`)                      |
| `OCIRepository`, `HelmRelease`   | `agentgateway-crds`, `agentgateway`                 | in `agentgateway-system`; charts verified against `KTIRO_RUNTIME_SUBJECT`; images from `images/cr.agentgateway.dev`                    |
| `Job`                            | `ktiro-runtime-bootstrap`                           | in `podcertificate-controller-system`: creates Substrate's signing pools, once; may create Secrets and read none                       |
| `OCIRepository`, `HelmRelease`   | `substrate-podcert`                                 | in `podcertificate-controller-system`: signs every other runtime pod's certificates                                                    |
| `OCIRepository`, `HelmRelease`   | `substrate-crds`, `substrate-atelet`, `substrate`   | in `ate-system`: the CRDs, the node agent and the control plane                                                                        |
| `OCIRepository`, `HelmRelease`   | `kagent-crds`, `kagent`                             | in `kagent`: the CRDs, then the controller, UI, tool server and the gVisor `WorkerPool` `kagent-default`                               |
| `Secret`                         | `ktiro-database-substrate`, `ktiro-database-kagent` | copies of the client certificates `database-cnpg` issues, in `ate-system` and `kagent`                                                 |
| `Secret`                         | `substrate-postgres`, `kagent-postgres`             | the connection strings, which name those certificate files and hold no credential                                                      |
| `ConfigMap`                      | `ate-api-authentication`                            | in `ate-system`: the cluster's token issuer, whose service account tokens Substrate's API accepts                                      |

The exception and the policy are built from one namespace list, so the exception can never cover a namespace the runtime
policy doesn't, and every image there is verified by exactly one policy. Verification is keyless whatever the cluster's
signing mode, because the mirror signs keylessly.

agentgateway's controller creates the `agentgateway` GatewayClass itself. No Gateway API CRDs are installed: GKE 1.37
provides bundle v1.6.2, inside agentgateway 1.7's supported range of 1.4 to 1.6. ktiro's own Gateways are intent 0035's.

## Install order

Each ResourceSet waits for the one before it: `ktiro-agent-runtime` (namespaces, image policy), then
`ktiro-substrate-bootstrap` (the Job), `ktiro-substrate-podcert`, `ktiro-substrate` and `ktiro-kagent`.
`ktiro-agentgateway` needs only the first. kagent comes last because Substrate serves its `WorkerPool` kind and signs
its controller's certificates.

## Signing pools

Substrate's charts mount six Secrets that only its own installer creates: `service-dns-ca-pool`, `pod-identity-ca-pool`
and `postgres-ca-pool` in `podcertificate-controller-system`, and `actor-id-ca-pool`, `egress-mitm-ca-pool` and
`actor-id-jwt-pool` in `ate-system`. The bootstrap Job creates whichever are missing, in the cluster, so no key is in
git or in terraform state. It never replaces one: that would invalidate every certificate issued from it.

The roots last ten years and **nothing rotates them**. Deleting a pool by hand and letting the Job recreate it is an
outage for every pod that holds a certificate from it, until they all restart.

## Database logins

kagent and Substrate each log in to their own database with the client certificate cert-manager issues for them, and
re-read its files for each new connection, so a renewal needs no restart. Both assume an owner role to migrate and a
read/write role to serve; both roles are the login itself, which owns the database.

## Not protected yet

kagent's API and UI have no sign-in (the chart's `insecure` mode). They are ClusterIP Services with no route, so
anything inside the cluster that can reach them is trusted. Don't publish them.

## Versions

`input-provider.yaml` lists each lockstep group's controller chart, held to one minor: agentgateway 1.7, Substrate 1.1
and kagent 1.1. Every member of a group installs at the version its provider picks. Moving a minor is a reviewed release
of this repository, not a seed override.

## Seed variables

| Key                                      | Default           | Read by                                                                                                                                                     |
| ---------------------------------------- | ----------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `KTIRO_AGENT_RUNTIME`                    | `none`            | `none` or `enabled`: gates every ResourceSet here                                                                                                           |
| `KTIRO_RUNTIME_TOKEN_ISSUER`             | (empty; required) | the issuer of the cluster's service account tokens                                                                                                          |
| `KTIRO_RUNTIME_SNAPSHOT_BUCKET`          | (empty; required) | the bucket Substrate keeps snapshots in                                                                                                                     |
| `KTIRO_RUNTIME_SNAPSHOT_SERVICE_ACCOUNT` | (empty; required) | the service account snapshot transfers run as                                                                                                               |
| `KTIRO_RUNTIME_SUBJECT`                  | (empty; required) | the signing identity charts and images are verified against: this repository's release workflow on `main`; enabling the runtime without it fails the render |

`modules/google` publishes all of them from its `agent_runtime` input. The host, port and TLS mode of the database are
the `KTIRO_DATABASE_*` keys ktiro itself reads.

## Validation

`scripts/validate.sh` renders the component with the runtime on, in both signing modes, then renders every HelmRelease's
chart from the mirror's vendored copy with the release's values and post-renderers. It kubeconforms the output, custom
resources included, and fails if any image, the gVisor worker's and the agent harnesses' included, is not one the mirror
has locked.

[ktiro ADR 0010]:
  https://github.com/bitwise-media-group/ktiro/blob/main/docs/adr/0010-ktiro-ships-as-an-application-image.md
