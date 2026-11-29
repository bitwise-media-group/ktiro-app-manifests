# Tasks & validation

Every verb is a [mise](https://mise.jdx.dev) task. The shared [toolchain](https://oss.bitwisemedia.uk/toolchain/),
mounted at `.mise/`, provides the pinned tools, the common lint contract and the containers archetype, and the
repository's `tasks.toml` carries the validation surface. The `Makefile` only forwards: `make <task>` is
`mise run <task>`.

| Task                  | What it does                                                                               |
| --------------------- | ------------------------------------------------------------------------------------------ |
| `make test`           | `test-manifests`, then `test-modules`                                                      |
| `make test-manifests` | the render + schema harness, `scripts/validate.sh`                                         |
| `make test-modules`   | `terraform init` + `validate` + `test` (mocked providers) in `modules/google`              |
| `make lint`           | license headers, prose, actionlint + zizmor, shell, and kubescape over `manifests/google`  |
| `make build`          | `patchy build --all --dry-run`: packages the artifact `patchy.yaml` describes, unpublished |
| `make docs-build`     | builds this site (`zensical.toml` + `docs/`)                                               |
| `make ci`             | `lint`, `test`, `build` and `docs-build`, as the reusable CI workflow runs them            |

## The harness

`scripts/validate.sh` renders the google tree four times, keyless and KMS-keyed signing, each without a database and
with `KTIRO_DATABASE_PROVIDER=cnpg`:

1. `kustomize build manifests/google` (common, the google overlay and the database-cnpg component);
2. substitutes `cluster-vars` (`tests/google.env`, plus `tests/google.keyed.env`) and `ktiro-vars`
   (`tests/ktiro-vars.env`, plus `tests/ktiro-vars.cnpg.env`) the way the seeded Kustomization's `postBuild` does,
   strictly and through the controller's round trip, with the toolchain's null guard;
3. renders every ResourceSet with each of its fixtures under `tests/inputs/`;
4. validates the result with kubeconform against the Kubernetes, Flux and vendored CRD schemas in `tests/schemas/`.

A new ResourceSet needs a fixture at `tests/inputs/<common|google|component>/<file>[.<variant>].yaml`, and a new custom
resource kind needs its schema under `tests/schemas/`.
