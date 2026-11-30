# agent-runtime

The agent runtime ktiro runs its agents on: [agentgateway](https://agentgateway.dev/), Agent Substrate and
[kagent](https://kagent.dev/) ([ktiro ADR 0010], intent 0034). Every chart and image comes from this repository's own
mirror (`charts/`), signed by its release workflow, and is verified against that identity rather than the platform's.

It's a kustomize `Component`, included by `manifests/google`, and **inert by default**: every ResourceSet renders
nothing unless the seed sets `KTIRO_AGENT_RUNTIME=enabled`.

This first part installs agentgateway and lays down what every runtime release depends on: its namespaces and their
image policy. Substrate and kagent follow, with their in-cluster key material and their database logins.

## What it creates

With `KTIRO_AGENT_RUNTIME=enabled`:

| Object                           | Name                                | Notes                                                                                                                                  |
| -------------------------------- | ----------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- |
| `Namespace`                      | `agentgateway-system`               | Pod Security `restricted`                                                                                                              |
| `Namespace`                      | `podcertificate-controller-system`  | Pod Security `restricted`, for Substrate's pod certificate controller                                                                  |
| `Namespace`                      | `ate-system`                        | Pod Security `privileged`: atelet runs gVisor on every node, with host paths and privileges                                            |
| `Namespace`                      | `kagent`                            | Pod Security `privileged`: Substrate runs the WorkerPool's gVisor workers here as root with `SYS_ADMIN`; labelled `ate.dev/api-access` |
| `PolicyException` (in `kyverno`) | `ktiro-agent-runtime-images`        | exempts exactly those four namespaces from `verify-platform-signature`                                                                 |
| `ImageValidatingPolicy`          | `verify-ktiro-runtime-signature`    | every image in those namespaces must carry this repository's release workflow signature (`KTIRO_RUNTIME_SUBJECT`)                      |
| `OCIRepository`, `HelmRelease`   | `agentgateway-crds`, `agentgateway` | in `agentgateway-system`; charts verified against `KTIRO_RUNTIME_SUBJECT`; images from `images/cr.agentgateway.dev`                    |

The exception and the policy are built from one namespace list, so the exception can never cover a namespace the runtime
policy doesn't, and every image there is verified by exactly one policy. Verification is keyless whatever the cluster's
signing mode, because the mirror signs keylessly.

agentgateway's controller creates the `agentgateway` GatewayClass itself. No Gateway API CRDs are installed: GKE 1.37
provides bundle v1.6.2, inside agentgateway 1.7's supported range of 1.4 to 1.6. ktiro's own Gateways are intent 0035's.

## Versions

`input-provider.yaml` lists each lockstep group's controller chart, held to one minor: agentgateway 1.7, Substrate 1.0
and kagent 1.0. Every member of a group installs at the version its provider picks. Moving a minor is a reviewed release
of this repository, not a seed override.

## Seed variables

| Key                     | Default           | Read by                                                                                                                                                     |
| ----------------------- | ----------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `KTIRO_AGENT_RUNTIME`   | `none`            | `none` or `enabled`: gates every ResourceSet here                                                                                                           |
| `KTIRO_RUNTIME_SUBJECT` | (empty; required) | the signing identity charts and images are verified against: this repository's release workflow on `main`; enabling the runtime without it fails the render |

## Validation

`scripts/validate.sh` renders the component with the runtime on, in both signing modes, then renders every HelmRelease's
chart from the mirror's vendored copy with the release's values. It kubeconforms the output and fails if any image comes
from outside the mirror.

[ktiro ADR 0010]:
  https://github.com/bitwise-media-group/ktiro/blob/main/docs/adr/0010-ktiro-ships-as-an-application-image.md
