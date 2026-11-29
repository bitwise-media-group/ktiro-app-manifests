---
title: ktiro-app-manifests
description:
  "ktiro as an application image for the platform clusters: a cosign-signed OCI artifact whose builds terraform picks on
  every apply and flux deploys, plus the module that installs it."
---

[ktiro](https://github.com/bitwise-media-group/ktiro) as an application image for the platform clusters. This repository
publishes `oci://<registry>/manifests/ktiro`, a cosign-signed OCI artifact holding everything ktiro deploys on a
cluster, and `modules/google`, the terraform module that installs it onto a
[terraform-google-gke-flux](https://github.com/bitwise-media-group/terraform-google-gke-flux) cluster through that
repository's `modules/application`. The cluster module itself has no knowledge of ktiro.

[ktiro ADR 0010](https://github.com/bitwise-media-group/ktiro/blob/main/docs/adr/0010-ktiro-ships-as-an-application-image.md)
moved this content out of the ktiro repository, so a deployment change and a code release are no longer the same
release. The ktiro repository keeps the code and builds and signs the server image, `images/ktiro`; this repository
deploys it.

- [modules/google](reference/modules/google.md): the installer, its inputs, and the optional encryption and database.
- [database-cnpg](reference/database-cnpg.md): the in-cluster CloudNativePG database, inert unless the seed selects it.
- [Tasks & validation](reference/tasks.md): how the manifests and the module are tested.
