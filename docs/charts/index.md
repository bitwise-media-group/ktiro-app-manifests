---
description: "The agent runtime charts this repository mirrors: kagent, Agent Substrate and agentgateway."
---

# Agent runtime mirror

ktiro runs its agents on [kagent](https://kagent.dev/) and Agent Substrate, behind a ktiro-owned
[agentgateway](https://agentgateway.dev/). This repository mirrors all three into the platform registry, so a cluster
installs them only from there (ktiro [ADR 0010]). Each chart directory under `charts/` holds a `manifest.yaml`, and
`patchy mirror` discovers the entries from the tree, so there's no central list. The table below is generated from the
same files, as pinned on `main` when this site was built.

--8<-- ".build/chart-docs/index.md"

**Chart provenance** is how the upstream chart archive itself is verified. Images carry their own rules, and each
chart's page lists the rule for every image. **Accepted findings** counts the entries in `security/allowlist.yaml`. Each
entry is an accepted risk with an expiry date.

## By lockstep group

Each group's charts move together: one Renovate pull request bumps every member, and `patchy mirror upgrade` refuses a
group caught half-bumped. Every group stays in one minor, because these projects ship breaking changes between minors.

| Group          | Charts                                                                                                                                                |
| -------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| `agentgateway` | [agentgateway-crds](agentgateway-crds.md) + [agentgateway](agentgateway.md)                                                                           |
| `substrate`    | [substrate-crds](substrate-crds.md) + [substrate-podcert](substrate-podcert.md) + [substrate-atelet](substrate-atelet.md) + [substrate](substrate.md) |
| `kagent`       | [kagent-crds](kagent-crds.md) + [kagent](kagent.md)                                                                                                   |

## How it's published

- **Signed as this repository.** The release workflow's `mirror` job runs `patchy mirror sync` on every push to `main`.
  It copies each entry's locked images by digest and pushes its chart, signing both keylessly as
  `.../ktiro-app-manifests/.github/workflows/release.yaml@refs/heads/main`. That is the identity the agent runtime
  namespaces' policies verify, not flux-containers' platform identity.
- **Its own paths.** Charts publish at `charts/<entry>` and images at `images/<source>` in the platform registry. No
  entry here overlaps a flux-containers entry.
- **Validated per pull request.** `PR Validate` regenerates every changed entry out of tree and demands byte-identity,
  then verifies upstream provenance, scans the locked images and lints the manifests and allowlists. A weekly rescan
  opens an issue for any entry whose published images gain a blocking finding.

## What each chart page shows

- **The pin**: upstream repository, pinned version and constraint, lockstep group, chart provenance and the published
  OCI reference.
- **How it's mirrored**: the intent behind the manifest. That covers extra images, provenance gaps, and why the
  discovery values look the way they do.
- **Images**: every locked image with its digest, platforms and the provenance rule it matched, plus the mirror target
  paths.
- **Accepted findings**: the current allowlist with expiry dates.
- **Values reference**: every key in the vendored chart's `values.yaml`, with its type, default and upstream
  description. Each row has an anchor, so you can link to a single value.

!!! info "Discovery values are not deployment values"

    `values/discovery.yaml` exists only so the discovery render sees every image a real deployment would. A cluster's
    actual configuration lives in the component that deploys the chart.

[ADR 0010]: https://github.com/bitwise-media-group/ktiro/blob/main/docs/adr/0010-ktiro-ships-as-an-application-image.md
