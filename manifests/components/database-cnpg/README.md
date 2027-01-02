# database-cnpg

The in-cluster database provisioner
([ADR 0004](https://github.com/bitwise-media-group/ktiro/blob/main/docs/adr/0004-postgresql-runtime-state-minimal-crds.md)):
one [CloudNativePG](https://cloudnative-pg.io) cluster holding three databases, one each for ktiro, kagent and
Substrate, each with its own owner role, with backups to an object store through the Barman Cloud plugin. **No login has
a password**: each presents a TLS client certificate that cert-manager issues and renews in the cluster.

It's a kustomize `Component`, included by `manifests/google`, and **inert by default**. Its ResourceSet renders nothing
unless the seed sets `KTIRO_DATABASE_PROVIDER=cnpg`, so the same tree serves the demo prototype (no database), a CNPG
install, and a later managed install (Cloud SQL or RDS), and the seed alone decides which.

## What it creates

With `KTIRO_DATABASE_PROVIDER=cnpg`, in the `ktiro` namespace:

| Object                           | Name                                             | Notes                                                                                                                                                                                |
| -------------------------------- | ------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `Issuer`, `Certificate` (CA)     | `ktiro-database-selfsigned`, `ktiro-database-ca` | the database's self-signed root (ECDSA P-256, ten years); its key never leaves this Secret                                                                                           |
| `Issuer`                         | `ktiro-database`                                 | the namespaced CA Issuer every other certificate here is signed by; only objects in `ktiro` can reference it                                                                         |
| `Certificate`                    | `ktiro-db-server`                                | the server's, for `ktiro-db-rw`, `-ro` and `-r` in every short and qualified form; CloudNativePG's `serverTLSSecret` and `serverCASecret` (its `ca.crt`)                             |
| `Certificate`                    | `ktiro-db-replication`                           | `streaming_replica`'s client certificate; CloudNativePG's `replicationTLSSecret` and `clientCASecret` (its `ca.crt`)                                                                 |
| `Certificate`                    | `ktiro-database-<role>`                          | one per login, common name the role: `ktiro_migrator`, `ktiro_app`, `kagent`, `substrate`. The Secret holds the login's `tls.key` and `tls.crt` and the CA's `ca.crt`                |
| `Cluster`                        | `ktiro-db`                                       | PostgreSQL 17 from the platform catalog `ClusterImageCatalog/postgresql`; `KTIRO_DATABASE_INSTANCES` instances; TLS required; `cert` authentication only; no superuser; never pruned |
| `DatabaseRole`                   | `ktiro-db-<role>`                                | `LOGIN`, no `SUPERUSER`, `CREATEDB` or `CREATEROLE`, and no password (`disablePassword`); reclaim policy `retain`                                                                    |
| `Database`                       | `ktiro-db-ktiro`, `-kagent`, `-substrate`        | owners `ktiro_migrator`, `kagent`, `substrate`; reclaim policy `retain`                                                                                                              |
| `ObjectStore`, `ScheduledBackup` | `ktiro-db-backups`, `ktiro-db-daily`             | only with `KTIRO_DATABASE_BACKUP_BUCKET` set: WAL archiving plus a daily base backup at 03:00 UTC (and one at once); retention `KTIRO_DATABASE_BACKUP_RETENTION`; never pruned       |

`<role>` is the role name with `_` turned into `-` (`ktiro-migrator`, `ktiro-app`, `kagent`, `substrate`).

`pg_hba` rejects every plaintext connection and accepts `cert` for every TLS one, ahead of CloudNativePG's password
fallback, so no role can log in with a password even if it had one. The `cert` method maps the certificate's common name
to the role. CloudNativePG still creates `Secret/ktiro-db-app` for the bootstrap owner, but `ktiro_migrator`'s
`DatabaseRole` clears that password, and `pg_hba` would never accept it anyway. It also creates `Service/ktiro-db-rw`
(the primary), `ktiro-db-ro` and `ktiro-db-r`, and the `ServiceAccount/ktiro-db` the instance pods and the backup
sidecar run as.

Every certificate is renewed by cert-manager before it expires. Each Secret carries `cnpg.io/reload`, so CloudNativePG
applies a new server or replication certificate at once, and clients re-read their files at every TLS handshake, so a
renewal needs no restart anywhere.

Nothing here is bootstrap SQL. `initdb` only names the first database and its owner, so the `ktiro` database exists
before the migrator connects. The schema, the grants to `ktiro_app` and row-level security are ktiro's own migrations,
which run the same on Cloud SQL and RDS.

## Enabling it

1. **Elect the operators on the cluster.** Add `cloudnative-pg` and `cert-manager` to the cluster module's
   `PLATFORM_COMPONENTS` election (flux-manifests'
   [cloudnative-pg](https://oss.bitwisemedia.uk/flux-manifests/components/cloudnative-pg/) component brings the
   operator, the Barman Cloud plugin and the `postgresql` image catalog).
2. **Optionally, the backup bucket.** `modules/google` creates the bucket and grants the `ktiro/ktiro-db` principal
   `roles/storage.objectUser` on it (a direct Workload Identity grant; with a Google service account instead, set
   `KTIRO_DATABASE_BACKUP_SERVICE_ACCOUNT` and the annotation follows).
3. **Turn it on in the seed.** `modules/google` publishes `KTIRO_DATABASE_PROVIDER=cnpg` (plus any of the variables
   below) in `ktiro-vars`, and adds `cloudnative-pg` and `cert-manager` to the seed Kustomization's `depends_on`, so
   their CRDs exist before the first apply.

There is nothing to create out of band: no password, no secret manager entry. cert-manager issues the certificates as
soon as the set renders, and CloudNativePG bootstraps once its four Secrets exist.

## Seed variables

All are optional `ktiro-vars` keys with the defaults shown. The connection keys are the same in every provider mode; a
managed mode sets `HOST`, `AUTH` and `ROOT_CA_SECRET` to its own and leaves this component off.

| Key                                     | Default                         | Read by                                                                                          |
| --------------------------------------- | ------------------------------- | ------------------------------------------------------------------------------------------------ |
| `KTIRO_DATABASE_PROVIDER`               | `none`                          | `none`, `cnpg` (later `cloudsql`, `rds`): gates this component and the server wiring             |
| `KTIRO_DATABASE_HOST`                   | `ktiro-db-rw.ktiro.svc`         | the server's `KTIRO_DATABASE_HOST`                                                               |
| `KTIRO_DATABASE_PORT`                   | `5432`                          | the server's `KTIRO_DATABASE_PORT`                                                               |
| `KTIRO_DATABASE_NAME`                   | `ktiro`                         | the server's `KTIRO_DATABASE_NAME`                                                               |
| `KTIRO_DATABASE_SSLMODE`                | `verify-full`                   | the server's `KTIRO_DATABASE_SSLMODE`                                                            |
| `KTIRO_DATABASE_AUTH`                   | `cert`                          | the server's `KTIRO_DATABASE_AUTH`; anything but `cert` mounts no client certificates            |
| `KTIRO_DATABASE_USER`                   | `ktiro_app`                     | the server's `KTIRO_DATABASE_USER`                                                               |
| `KTIRO_DATABASE_MIGRATOR_USER`          | `ktiro_migrator`                | the server's `KTIRO_DATABASE_MIGRATOR_USER`                                                      |
| `KTIRO_DATABASE_CERT_SECRET`            | `ktiro-database-ktiro-app`      | cert auth: the app's certificate Secret, mounted at `/etc/ktiro/database/app`                    |
| `KTIRO_DATABASE_MIGRATOR_CERT_SECRET`   | `ktiro-database-ktiro-migrator` | cert auth: the migrator's certificate Secret, mounted at `/etc/ktiro/database/migrator`          |
| `KTIRO_DATABASE_ROOT_CA_SECRET`         | `none`                          | IAM modes only: a Secret whose `ca.crt` verifies a managed server; `none` uses the image's roots |
| `KTIRO_DATABASE_INSTANCES`              | `3`                             | CNPG: instances; set `1` on a dev cluster (its PDB is then off, so drains aren't blocked)        |
| `KTIRO_DATABASE_STORAGE_SIZE`           | `10Gi`                          | CNPG: each instance's volume                                                                     |
| `KTIRO_DATABASE_STORAGE_CLASS`          | (cluster default)               | CNPG: the volumes' StorageClass                                                                  |
| `KTIRO_DATABASE_BACKUP_BUCKET`          | (empty: no backups)             | CNPG: the bucket name, `gs://<bucket>/` (or `s3://` on aws)                                      |
| `KTIRO_DATABASE_BACKUP_RETENTION`       | `30d`                           | CNPG: the recovery window                                                                        |
| `KTIRO_DATABASE_BACKUP_SERVICE_ACCOUNT` | (empty: direct grant)           | CNPG on google: a Google service account to annotate `ktiro-db` with                             |

`OCI_PROVIDER` (from `cluster-vars`) picks the object-store dialect, as it does for the image policy.

Empty is never "off" for a key with a default: `${VAR:=default}` substitutes the default for an empty value too. That's
why `KTIRO_DATABASE_ROOT_CA_SECRET` takes `none`.

## What each component reads

Every component gets the same shape of reference, `{host, port, name, sslmode, rootCA, auth}` plus a user and its client
certificate, and never a CNPG type.

**ktiro** reads environment variables (`store.ConfigFromEnv`), which `manifests/common/resourceset.yaml` fills from the
seed variables of the same names:

| Variable                            | CNPG value                             |
| ----------------------------------- | -------------------------------------- |
| `KTIRO_DATABASE_HOST`               | `ktiro-db-rw.ktiro.svc`                |
| `KTIRO_DATABASE_PORT`               | `5432`                                 |
| `KTIRO_DATABASE_NAME`               | `ktiro`                                |
| `KTIRO_DATABASE_SSLMODE`            | `verify-full`                          |
| `KTIRO_DATABASE_ROOT_CA_FILE`       | `/etc/ktiro/database/app/ca.crt`       |
| `KTIRO_DATABASE_AUTH`               | `cert`                                 |
| `KTIRO_DATABASE_USER`               | `ktiro_app`                            |
| `KTIRO_DATABASE_CERT_FILE`          | `/etc/ktiro/database/app/tls.crt`      |
| `KTIRO_DATABASE_KEY_FILE`           | `/etc/ktiro/database/app/tls.key`      |
| `KTIRO_DATABASE_MIGRATOR_USER`      | `ktiro_migrator`                       |
| `KTIRO_DATABASE_MIGRATOR_CERT_FILE` | `/etc/ktiro/database/migrator/tls.crt` |
| `KTIRO_DATABASE_MIGRATOR_KEY_FILE`  | `/etc/ktiro/database/migrator/tls.key` |

**kagent and Substrate** log in the same way, as `kagent` and `substrate`, with the certificate Secrets
`ktiro-database-kagent` and `ktiro-database-substrate`. They run in their own namespaces, so the agent runtime copies
each Secret whole into its client's namespace: the client's own key and certificate, and the CA's certificate, never the
CA's key. That copy is the agent runtime's (`../agent-runtime`). Each login owns its database and serves as both of the
roles its component asks for, so there are no group roles and no grants.

## Operating it

- **Instances.** Three by default, spread across nodes. A dev cluster sets `KTIRO_DATABASE_INSTANCES=1`.
- **Upgrades.** The platform's catalog decides the PostgreSQL 17 minor. A catalog bump is a rolling switchover; a major
  upgrade is a change to `major` here.
- **Never pruned.** The `Cluster` and the `ObjectStore` carry `fluxcd.controlplane.io/prune: disabled`: switching the
  provider off, or uninstalling ktiro, leaves the database and its archive in place. Retire them by hand.
- **Restores** are a new `Cluster` bootstrapped with `recovery` from the `ktiro-db-backups` store, through the plugin.
- **Pod Security.** The `ktiro` namespace enforces `restricted`; CloudNativePG's instance pods and the Barman sidecar
  run as non-root with every capability dropped, which it admits.
- **Images.** The instance pods run the platform-mirrored PostgreSQL, operator and Barman sidecar images, which
  `verify-ktiro-signature` holds to the platform identity like any other image in the namespace.
