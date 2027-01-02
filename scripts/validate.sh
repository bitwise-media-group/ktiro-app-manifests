#!/usr/bin/env bash
# Copyright 2026 BitWise Media Group Ltd
# SPDX-License-Identifier: MIT

# Render and validate everything a cluster would apply from this image, once
# per signing mode and database mode ({keyless,keyed} x {none,cnpg,runtime})
# of the google tree, where runtime is cnpg with the agent runtime on:
#   1. kustomize-build manifests/google (common + the google overlay + the
#      database-cnpg component)
#   2. substitute cluster-vars AND ktiro-vars the way the seeded
#      Kustomization does (postBuild.substituteFrom), faithfully to the
#      controller's roundtrip - so an empty var that would become null on a
#      cluster becomes null (and fails) here, and a var neither ConfigMap
#      publishes fails strict substitution (the toolchain's
#      flux-substitute.sh)
#   3. render every ResourceSet with sample inputs (flux-operator CLI)
#   4. kubeconform the results against Flux + flux-operator + CRD schemas
#      (the toolchain's kubeconform.sh)
#   5. render every HelmRelease's chart from this repository's mirror
#      (charts/<entry>/vendor) with the release's values and post-renderers,
#      kubeconform the output, and check that every image it names is one the
#      mirror publishes
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$ROOT/.build"
# The containers archetype's Flux helpers: postBuild substitution with the
# strict check and null guard, and kubeconform with the house schema catalog.
HELPERS="$ROOT/.mise/archetypes/containers/scripts"
rm -rf "$BUILD" && mkdir -p "$BUILD"

command -v kustomize >/dev/null || { echo "kustomize not found" >&2; exit 1; }
command -v kubeconform >/dev/null || { echo "kubeconform not found" >&2; exit 1; }
command -v flux-operator >/dev/null || { echo "flux-operator CLI not found" >&2; exit 1; }
command -v yq >/dev/null || { echo "yq not found" >&2; exit 1; }

# Substitute vars the way kustomize-controller's postBuild does on a real
# cluster: strict (a bare ${VAR} that neither ConfigMap publishes fails, as it
# would fail the Kustomization), through the controller's
# parse/re-serialize/substitute/re-parse round trip, then the null guard (no
# ${VAR}-bearing scalar may substitute to null -- gate the key absent, use
# << "${VAR:=}" | quote >>, or move it into a resourcesTemplate block). Each
# pass runs under only the google env plus ktiro-vars.
substitute() { # substitute <in-file> <out-file>
  "$HELPERS/flux-substitute.sh" "$1" "$2"
}

# Every ResourceSet-bearing source file needs a fixture at
# tests/inputs/<common|tree|component>/<file>[.<variant>].yaml; each variant
# renders the same ResourceSet with a different input set.
render_resourcesets() { # render_resourcesets <tree> <out-dir>
  local tree="$1" out="$2" src scope file inputs variant vbase
  for src in "$ROOT/manifests/common"/*.yaml "$ROOT/manifests/$tree"/*.yaml "$ROOT/manifests/components"/*/*.yaml; do
    grep -q '^kind: ResourceSet$' "$src" || continue
    scope="$(basename "$(dirname "$src")")"
    file="$(basename "$src" .yaml)"
    substitute "$src" "$out/src-$scope-$file.yaml"
    yq 'select(.kind == "ResourceSet")' "$out/src-$scope-$file.yaml" > "$out/rs-$scope-$file.yaml"
    [[ -f "$ROOT/tests/inputs/$scope/$file.yaml" ]] || { echo "missing test inputs tests/inputs/$scope/$file.yaml for $src" >&2; exit 1; }
    for inputs in "$ROOT/tests/inputs/$scope/$file"*.yaml; do
      vbase="$(basename "$inputs" .yaml)"
      [[ "$vbase" =~ ^${file}(\.[A-Za-z0-9-]+)?$ ]] || continue
      variant="$vbase"
      if ! flux-operator build resourceset -f "$out/rs-$scope-$file.yaml" --inputs-from "$inputs" \
        > "$out/rendered-$scope-$variant.yaml" 2> "$out/rendered-$scope-$variant.err"; then
        grep -q "no objects were generated" "$out/rendered-$scope-$variant.err" \
          || { cat "$out/rendered-$scope-$variant.err" >&2; exit 1; }
        : > "$out/rendered-$scope-$variant.yaml"
      fi
      rm -f "$out/rendered-$scope-$variant.err"
    done
  done
}

run_pass() { # run_pass <tree> <pass>
  local tree="$1" pass="$2" out
  out="$BUILD/$tree-$pass"
  mkdir -p "$out"
  echo ">> [$tree/$pass] building manifests/$tree"
  kustomize build "$ROOT/manifests/$tree" > "$out/raw.yaml"
  substitute "$out/raw.yaml" "$out/deploy.yaml"
  echo ">> [$tree/$pass] rendering resourcesets with sample inputs"
  render_resourcesets "$tree" "$out"
}

# The null guard is the regression fence for a bug class local rendering
# used to hide; prove it still fires before trusting a green run.
echo ">> null-guard self-test"
"$HELPERS/flux-substitute.sh" --self-test

tree=google
for mode in keyless keyed; do
  for database in none cnpg runtime; do
    # Each pass runs in a subshell so one pass's env can never leak into
    # another's render.
    (
      set -a
      # shellcheck disable=SC1090
      source "$ROOT/tests/$tree.env"
      # shellcheck disable=SC1091
      source "$ROOT/tests/ktiro-vars.env"
      if [[ "$database" != "none" ]]; then
        # shellcheck disable=SC1091
        source "$ROOT/tests/ktiro-vars.cnpg.env"
      fi
      if [[ "$database" == "runtime" ]]; then
        # shellcheck disable=SC1091
        source "$ROOT/tests/ktiro-vars.runtime.env"
      fi
      if [[ "$mode" == "keyed" ]]; then
        # shellcheck disable=SC1090
        source "$ROOT/tests/$tree.keyed.env"
      fi
      set +a
      run_pass "$tree" "$mode-$database"
    )
  done
done

echo ">> kubeconform"
# CRD schemas are vendored under tests/schemas (converted from upstream CRDs);
# refresh with: curl <crd-yaml> | yq -o=json '.spec.versions[0].schema.openAPIV3Schema'
# Nothing is skipped (KUBECONFORM_SKIP empty): this image ships no CRDs.
KUBECONFORM_SCHEMAS="$ROOT/tests/schemas" KUBECONFORM_SKIP="" "$HELPERS/kubeconform.sh" \
  "$BUILD"/*/deploy.yaml "$BUILD"/*/rendered-*.yaml

# kubeconform only sees the HelmRelease object; whether the chart accepts its
# values, and what it then renders, is the chart's to say. The charts are
# vendored in this repository's mirror, at the version each release installs,
# so every release renders offline here: the chart's own values schema
# decides the values, kubeconform checks the output (the CRD charts' CRDs
# too), and every image it names must be one the mirror has locked, at that
# tag or digest, never upstream's.
echo ">> chart renders"

# Every reference the mirror publishes, below <registry>/images/, in the forms
# a chart may name it: by tag, by digest, or by both.
LOCKED="$BUILD/locked-images"
for lock in "$ROOT"/charts/*/images.lock.yaml; do
  yq '.images[] | [.targets.google, .digest] | join(" ")' "$lock"
done | while read -r target digest; do
  ref="${target#*/images/}"
  printf '%s\n' "$ref" "$ref@$digest" "${ref%:*}@$digest"
done | sort -u > "$LOCKED"

# The images a rendered chart runs: its containers', a WorkerPool's worker,
# and the agent harnesses kagent's controller reads from its configuration
# (release, beside them, is a version).
chart_images() { # chart_images <rendered-file>
  {
    yq -N '.. | select(tag == "!!map") | (.image, .workerImage) | select(tag == "!!str")' "$1"
    yq -N 'select(.kind == "ConfigMap") | .data["controller.yaml"] | select(tag == "!!str") | from_yaml | .harnessImages // {} | del(.release) | .[]' "$1"
  } | grep -v '^$' | sort -u
}

# Apply a HelmRelease's post-renderers the way helm-controller does: each
# kustomize block is a kustomization over the chart's output, so a patch whose
# target the chart no longer renders, or renders differently, fails here.
post_render() { # post_render <hr-file> <ns> <name> <rendered-file>
  local work count i
  count="$(NS="$2" NAME="$3" yq -N 'select(.kind == "HelmRelease" and .metadata.namespace == strenv(NS) and .metadata.name == strenv(NAME)) | .spec.postRenderers // [] | length' "$1")"
  for ((i = 0; i < count; i++)); do
    work="$(mktemp -d "$BUILD/post-render.XXXXXX")"
    cp "$4" "$work/chart.yaml"
    NS="$2" NAME="$3" I="$i" yq -N 'select(.kind == "HelmRelease" and .metadata.namespace == strenv(NS) and .metadata.name == strenv(NAME)) | .spec.postRenderers[env(I)].kustomize | .resources = ["chart.yaml"]' "$1" \
      > "$work/kustomization.yaml"
    while read -r kind target; do
      [[ -n "$kind" ]] || continue
      KIND="$kind" TARGET="$target" yq -e -N 'select(.kind == strenv(KIND) and .metadata.name == strenv(TARGET)) | .kind' "$4" >/dev/null 2>&1 \
        || { echo "$2/$3: post-renderer patches $kind/$target, which the chart does not render" >&2; return 1; }
    done < <(yq -N '.patches // [] | .[].target | [.kind, .name] | join(" ")' "$work/kustomization.yaml")
    kustomize build "$work" > "$4"
    rm -r "$work"
  done
}

check_charts() { # check_charts <pass-dir>
  local dir="$1" file ns name ref entry chart out image
  for file in "$dir"/deploy.yaml "$dir"/rendered-*.yaml; do
    while read -r ns name ref; do
      [[ -n "$name" ]] || continue
      entry="$ref"
      [[ -f "$ROOT/charts/$entry/manifest.yaml" ]] \
        || { echo "$file: HelmRelease $ns/$name: no mirror entry charts/$entry" >&2; return 1; }
      chart="$(yq '.chart.name' "$ROOT/charts/$entry/manifest.yaml")"
      out="$dir/helm-$name.yaml"
      NS="$ns" NAME="$name" yq 'select(.kind == "HelmRelease" and .metadata.namespace == strenv(NS) and .metadata.name == strenv(NAME)) | .spec.values // {}' "$file" \
        > "$dir/values-$name.yaml"
      echo ">> [$(basename "$dir")] $ns/$name: charts/$entry"
      helm template "$name" "$ROOT/charts/$entry/vendor/$chart" --namespace "$ns" --include-crds \
        -f "$dir/values-$name.yaml" > "$out" \
        || { echo "$file: HelmRelease $ns/$name: values rejected by charts/$entry" >&2; return 1; }
      post_render "$file" "$ns" "$name" "$out" || return 1
      while read -r image; do
        [[ -n "$image" ]] || continue
        if [[ "$image" != "$CONTAINER_REGISTRY/images/"* ]] || ! grep -qxF "${image#"$CONTAINER_REGISTRY/images/"}" "$LOCKED"; then
          echo "$ns/$name runs an image the mirror does not publish: $image" >&2
          return 1
        fi
      done < <(chart_images "$out")
    done < <(yq -N 'select(.kind == "HelmRelease") | [.metadata.namespace, .metadata.name, .spec.chartRef.name] | join(" ")' "$file")
  done
}
command -v helm >/dev/null || { echo "helm not found" >&2; exit 1; }
(
  set -a
  # shellcheck disable=SC1091
  source "$ROOT/tests/google.env"
  set +a
  for dir in "$BUILD"/*/; do
    check_charts "${dir%/}"
  done
)
shopt -s nullglob
helm_out=("$BUILD"/*/helm-*.yaml)
shopt -u nullglob
[[ ${#helm_out[@]} -gt 0 ]] || { echo "no HelmRelease rendered in any pass" >&2; exit 1; }
# The charts' own custom resources (kagent's, Substrate's) are checked against
# the CRDs their sibling charts just rendered, so a schema here is always the
# mirrored version's. The CustomResourceDefinitions themselves have no schema to
# check against (the toolchain's default skip); everything else is checked.
SCHEMAS="$BUILD/schemas"
mkdir -p "$SCHEMAS"
cp "$ROOT"/tests/schemas/*.json "$SCHEMAS/"
for crds in "$BUILD"/google-keyless-runtime/helm-*-crds.yaml; do
  while read -r kind group version; do
    KIND="$kind" GROUP="$group" VERSION="$version" yq -N -o=json \
      'select(.kind == "CustomResourceDefinition" and .spec.names.kind == strenv(KIND) and .spec.group == strenv(GROUP)) | .spec.versions[] | select(.name == strenv(VERSION)) | .schema.openAPIV3Schema' \
      "$crds" > "$SCHEMAS/$(tr '[:upper:]' '[:lower:]' <<< "$kind")-$group-$version.json"
  done < <(yq -N 'select(.kind == "CustomResourceDefinition") | .spec.names.kind as $kind | .spec.group as $group | .spec.versions[] | [$kind, $group, .name] | join(" ")' "$crds")
done
KUBECONFORM_SCHEMAS="$SCHEMAS" "$HELPERS/kubeconform.sh" "${helm_out[@]}"

echo ">> validation clean"
