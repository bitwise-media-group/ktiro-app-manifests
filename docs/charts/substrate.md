---
description: "The Agent Substrate control plane: its API server, controllers, identity provider and actor network."
---

# substrate

[Agent Substrate](https://github.com/kagent-dev/substrate) runs agents as sandboxed, snapshotting actors, and kagent
runs every agent on it. This chart installs the control plane in `ate-system`: the API server, the controller, the
identity provider that issues actor JWTs, the credential provider, and the agentgateway-based router and egress proxy.
It's installed by ktiro's agent runtime components in this repository.

--8<-- ".build/chart-docs/substrate/facts.md"

## How it's mirrored

- **The control plane, without atelet.** ktiro installs atelet with [substrate-atelet](substrate-atelet.md), so
  discovery sets `atelet.enabled: false` as the runtime does.
- **One third-party image, pinned by digest.** The chart pins agentgateway (the actor router and egress proxy) by tag
  and digest. The component images are pinned to the chart's `appVersion`. There are no track rules.
- **The cloud's own snapshot store.** Snapshots go to GCS on Google and S3 on AWS, so the chart's bundled object store
  is off and its images aren't mirrored. These values select the store: `rustfs.enabled: false`; `atelet.storageBackend`
  (`gcs` or `s3`), which the API server's object-store plugin reads even with atelet off; `ateApi.snapshotLocation`, the
  bucket URI; and, for GCS, `objectStorePlugin.transferServiceAccount`, the Google service account the API server
  impersonates for transfers. Discovery uses placeholders for the bucket and service account, and an S3 backend renders
  the same images.
- **PostgreSQL is external.** The chart never deploys a database; it reads the connection Secrets it names.
- **Provenance.** The agentgateway image is keyless-signed. Substrate's charts and images are published unsigned, which
  is a documented gap.
- **Not mirrored: the gVisor runtime.** The chart's `gvisor-default` SandboxConfig has atelet fetch gVisor release
  tarballs from the public `gs://gvisor` bucket, pinned by sha256. They are not images, so the chart mirror doesn't
  carry them.

```yaml title="charts/substrate/values/discovery.yaml"
--8<-- "charts/substrate/values/discovery.yaml"
```

## Images

--8<-- ".build/chart-docs/substrate/images.md"

## Accepted findings

--8<-- ".build/chart-docs/substrate/allowlist.md"

## Manifest

??? example "charts/substrate/manifest.yaml"

    ```yaml
    --8<-- "charts/substrate/manifest.yaml"
    ```

## Values reference

--8<-- ".build/chart-docs/substrate/values.md"
