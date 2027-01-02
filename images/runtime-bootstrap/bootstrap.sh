#!/bin/sh
# Copyright 2026 BitWise Media Group Ltd
# SPDX-License-Identifier: MIT
#
# ktiro-runtime-bootstrap: create the signing pools Agent Substrate's charts
# mount but never create. Substrate's own installer makes them with the same
# kubectl-ate calls, key types and names.
#
# It only ever creates. kubectl-ate sends a plain create, so a pool that
# exists is refused by the API server and kept as it is: replacing one would
# pull its root out from under every certificate already issued from it. That
# makes a re-run safe, and lets the Job's RBAC grant nothing but creating
# Secrets: it can read none, not even the ones it made.
#
# The roots last VALIDITY, ten years, not kubectl-ate's default of one:
# nothing renews them, so a shorter life would be an outage on its
# anniversary. Rotating one is a deliberate, manual operation (Substrate's
# pool format holds the old root and the new side by side).

set -eu

: "${PODCERT_NAMESPACE:=podcertificate-controller-system}"
: "${SUBSTRATE_NAMESPACE:=ate-system}"
: "${VALIDITY:=87600h}"

log() {
  printf 'ktiro-runtime-bootstrap: %s\n' "$*" >&2
}

# ensure <namespace> <name> <kubectl-ate admin arguments...>: create the pool,
# or keep the one that is there. Any other error fails the run.
ensure() {
  namespace=$1 name=$2
  shift 2
  if output=$(kubectl-ate admin "$@" --secret-namespace "$namespace" --name "$name" 2>&1); then
    log "created $namespace/$name"
    return
  fi
  case $output in
  *"secrets \"$name\" already exists"*) log "keeping $namespace/$name" ;;
  *)
    log "error: could not create $namespace/$name: $output"
    exit 1
    ;;
  esac
}

ca_pool() {
  ensure "$1" "$2" make-ca-pool --ca-id 1 --key-type ECDSAP384 --validity "$VALIDITY"
}

# What the certificate controller signs pod certificates from.
ca_pool "$PODCERT_NAMESPACE" service-dns-ca-pool
ca_pool "$PODCERT_NAMESPACE" pod-identity-ca-pool
ca_pool "$PODCERT_NAMESPACE" postgres-ca-pool
# What the control plane signs actor identities, and the egress proxy its
# intercepted connections, from.
ca_pool "$SUBSTRATE_NAMESPACE" actor-id-ca-pool
ca_pool "$SUBSTRATE_NAMESPACE" egress-mitm-ca-pool
ensure "$SUBSTRATE_NAMESPACE" actor-id-jwt-pool make-jwt-pool --alg ES384
log "done"
