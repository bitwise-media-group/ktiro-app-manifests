#!/bin/sh
# Copyright 2026 BitWise Media Group Ltd
# SPDX-License-Identifier: MIT
#
# ktiro-runtime-bootstrap: the key material and trust Agent Substrate needs
# before its charts can run, and the database trust kagent and Substrate log
# in with. The agent runtime component runs it as a Job before the Substrate
# releases install, and as a CronJob after, so every step is idempotent and
# safe to repeat:
#
#   1. Substrate's signing pools, created only when missing and never
#      replaced: regenerating a pool would rotate its root out from under
#      every certificate already issued from it. kubectl-ate (Substrate's own
#      CLI, built into this image) generates them, the same calls ate-setup
#      makes:
#        podcertificate-controller-system  service-dns-ca-pool  ED25519
#                                          pod-identity-ca-pool ED25519
#                                          postgres-ca-pool     ED25519
#        ate-system                        actor-id-ca-pool     ECDSAP256
#                                          egress-mitm-ca-pool  ECDSAP256
#                                          actor-id-jwt-pool    ES256
#   2. actor-id-ca-certs: the actor-identity root alone, without the pool's
#      signing key, for the egress gateway.
#   3. ate-api-authentication: the API server's authentication config,
#      trusting the cluster's service account issuer, when missing.
#   4. With DATABASE_TRUST_SECRET set, the database's trust:
#      - the database CA's certificate, from the ca.crt of that Secret (a
#        certificate whose own key authenticates nothing), published where
#        kagent and the Substrate API server read it as sslrootcert: a
#        ktiro-database-ca ConfigMap in the kagent namespace, and a
#        ktiro-database-ca.crt key in ate-api-authentication, the only
#        ConfigMap the API server mounts that is not the chart's own;
#      - the client CA bundle the database verifies logins against
#        (CLIENT_CA_SECRET, ca.crt): the database CA, which signs ktiro's own
#        logins and streaming replication, plus the Substrate postgres
#        signer's live ClusterTrustBundles, which sign kagent's and
#        Substrate's PodCertificates. Re-derived on every run, so a pool
#        rotation reaches the database within one schedule.
#
# Writes go through server-side apply under one field manager, so a key this
# script derives never takes over a field someone else owns, and fields it
# does not write are left alone. Needs a writable HOME for kubectl's cache.
#
# DRY_RUN=server checks a cluster without changing it: every create and apply
# is sent as a server-side dry run, and a missing pool is reported, not
# generated (kubectl-ate has no dry run).

set -eu

: "${PODCERT_NAMESPACE:=podcertificate-controller-system}"
: "${SUBSTRATE_NAMESPACE:=ate-system}"
: "${KAGENT_NAMESPACE:=kagent}"
: "${DATABASE_NAMESPACE:=ktiro}"
# Empty skips step 4: a cluster whose database is not ktiro's own.
: "${DATABASE_TRUST_SECRET:=}"
: "${CLIENT_CA_SECRET:=ktiro-db-client-ca}"
: "${POSTGRES_SIGNER:=postgres.podcert.ate.dev/identity}"
: "${FIELD_MANAGER:=ktiro-runtime-bootstrap}"
: "${DRY_RUN:=}"
case "$DRY_RUN" in
"" | none) dry_run=none ;;
server) dry_run=server ;;
*) printf 'ktiro-runtime-bootstrap: error: DRY_RUN must be server or empty\n' >&2 && exit 1 ;;
esac

log() {
  printf 'ktiro-runtime-bootstrap: %s\n' "$*" >&2
}

fail() {
  log "error: $*"
  exit 1
}

# exists <kind> <namespace> <name>: true when the object exists. Any error
# other than NotFound (RBAC, the API server) fails the run instead of reading
# as "missing", which would mint a second pool.
exists() {
  [ -n "$(kubectl -n "$2" get "$1" "$3" --ignore-not-found -o name)" ]
}

# apply_server_side: server-side apply stdin under this script's manager.
# --force-conflicts takes over the fields this script derives (an earlier
# installer may own them); it never touches fields it does not send.
apply_server_side() {
  kubectl apply --server-side --field-manager="$FIELD_MANAGER" --force-conflicts --dry-run="$dry_run" -f -
}

# generating <description>: false, after saying so, under a dry run.
generating() {
  if [ "$dry_run" = server ]; then
    log "dry run: would create $1"
    return 1
  fi
}

# ensure_ca_pool <namespace> <name> <key type>
ensure_ca_pool() {
  if exists secret "$1" "$2"; then
    log "keeping CA pool $1/$2"
    return
  fi
  generating "CA pool $1/$2 ($3)" || return 0
  log "creating CA pool $1/$2 ($3)"
  # A concurrent run may create it first: that pool is as good as ours.
  kubectl-ate admin make-ca-pool --secret-namespace "$1" --name "$2" --ca-id 1 --key-type "$3" ||
    exists secret "$1" "$2" || fail "could not create CA pool $1/$2"
}

# ensure_jwt_pool <namespace> <name>
ensure_jwt_pool() {
  if exists secret "$1" "$2"; then
    log "keeping JWT pool $1/$2"
    return
  fi
  generating "JWT pool $1/$2" || return 0
  log "creating JWT pool $1/$2"
  kubectl-ate admin make-jwt-pool --secret-namespace "$1" --name "$2" --alg ES256 ||
    exists secret "$1" "$2" || fail "could not create JWT pool $1/$2"
}

# secret_key <namespace> <name> <key>: one key of a Secret, decoded.
secret_key() {
  kubectl -n "$1" get secret "$2" -o go-template="{{ index .data \"$3\" | base64decode }}"
}

# The PEM values below come through $(...), which strips trailing newlines;
# each is published with exactly one back.
nl='
'

# require_pem <description> <value>
require_pem() {
  case "$2" in
  *"-----BEGIN CERTIFICATE-----"*) ;;
  *) fail "$1 holds no PEM certificate" ;;
  esac
}

# The issuer the cluster's service account tokens carry, from its discovery
# document: on GKE the container.googleapis.com issuer ate-setup derives from
# the cluster's coordinates.
service_account_issuer() {
  kubectl get --raw /.well-known/openid-configuration |
    sed -n 's/.*"issuer"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'
}

# ate-api-server accepts a service account token only when its iss claim is
# exactly the issuer below and its audience is the API server's own. An
# in-cluster issuer is not publicly discoverable, so the server completes
# discovery with its own projected CA and token instead.
ensure_api_authentication() {
  name=ate-api-authentication
  if exists configmap "$SUBSTRATE_NAMESPACE" "$name"; then
    log "keeping $SUBSTRATE_NAMESPACE/$name"
    return
  fi
  issuer="$(service_account_issuer)"
  [ -n "$issuer" ] || fail "the cluster's OpenID discovery document names no issuer"
  config="jwtProviders:
- audiences:
  - api.$SUBSTRATE_NAMESPACE.svc
  issuer: $issuer
  name: kubernetes"
  case "$issuer" in
  https://kubernetes.default.svc | https://kubernetes.default.svc.cluster.local)
    config="$config
  certificateAuthorityFile: /var/run/secrets/kubernetes.io/serviceaccount/ca.crt
  discoveryTokenFile: /var/run/secrets/kubernetes.io/serviceaccount/token"
    ;;
  esac
  log "creating $SUBSTRATE_NAMESPACE/$name (issuer $issuer)"
  # Created, not applied: authentication.yaml stays out of this script's
  # field manager, so the later applies of the CA key never prune it.
  kubectl -n "$SUBSTRATE_NAMESPACE" create configmap "$name" --from-literal=authentication.yaml="$config" --dry-run="$dry_run" ||
    exists configmap "$SUBSTRATE_NAMESPACE" "$name" || fail "could not create $SUBSTRATE_NAMESPACE/$name"
}

publish_actor_id_ca_certs() {
  root="$(secret_key "$SUBSTRATE_NAMESPACE" actor-id-ca-pool tls.crt)"
  require_pem "$SUBSTRATE_NAMESPACE/actor-id-ca-pool tls.crt" "$root"
  log "publishing $SUBSTRATE_NAMESPACE/actor-id-ca-certs"
  kubectl -n "$SUBSTRATE_NAMESPACE" create secret generic actor-id-ca-certs \
    --from-literal=ca.crt="$root$nl" --dry-run=client -o yaml | apply_server_side >/dev/null
}

# The live trust bundles of the Substrate postgres signer, concatenated. A
# pool rotation publishes the new root beside the old one, so both are
# trusted until the old one is retired.
postgres_signer_bundle() {
  # Single quotes keep the template's "\n" a Go escape, not a shell one.
  kubectl get clustertrustbundles -l podcert.ate.dev/canarying=live -o go-template='{{ range .items }}{{ if eq .spec.signerName "'"$POSTGRES_SIGNER"'" }}{{ .spec.trustBundle }}{{ "\n" }}{{ end }}{{ end }}'
}

publish_database_trust() {
  ca="$(secret_key "$DATABASE_NAMESPACE" "$DATABASE_TRUST_SECRET" ca.crt)"
  require_pem "$DATABASE_NAMESPACE/$DATABASE_TRUST_SECRET ca.crt" "$ca"

  log "publishing the database CA to $KAGENT_NAMESPACE/ktiro-database-ca"
  kubectl -n "$KAGENT_NAMESPACE" create configmap ktiro-database-ca \
    --from-literal=ca.crt="$ca$nl" --dry-run=client -o yaml | apply_server_side >/dev/null

  log "publishing the database CA to $SUBSTRATE_NAMESPACE/ate-api-authentication"
  kubectl -n "$SUBSTRATE_NAMESPACE" create configmap ate-api-authentication \
    --from-literal=ktiro-database-ca.crt="$ca$nl" --dry-run=client -o yaml | apply_server_side >/dev/null

  signer="$(postgres_signer_bundle)"
  if [ -n "$signer" ]; then
    require_pem "the $POSTGRES_SIGNER trust bundles" "$signer"
    bundle="$ca$nl$signer"
  else
    # Before the certificate controller first publishes its bundle: the
    # database still starts, trusting only its own CA, and the next run adds
    # the signer's.
    log "no live trust bundle for $POSTGRES_SIGNER yet; publishing the database CA alone"
    bundle="$ca"
  fi
  log "publishing $DATABASE_NAMESPACE/$CLIENT_CA_SECRET ($(printf '%s\n' "$bundle" | grep -c -- '-----BEGIN CERTIFICATE-----') certificates)"
  # cnpg.io/reload: CloudNativePG reloads the instances when it changes.
  kubectl -n "$DATABASE_NAMESPACE" create secret generic "$CLIENT_CA_SECRET" \
    --from-literal=ca.crt="$bundle$nl" --dry-run=client -o yaml |
    kubectl label --local -f - cnpg.io/reload=true -o yaml | apply_server_side >/dev/null
}

ensure_ca_pool "$PODCERT_NAMESPACE" service-dns-ca-pool ED25519
ensure_ca_pool "$PODCERT_NAMESPACE" pod-identity-ca-pool ED25519
ensure_ca_pool "$PODCERT_NAMESPACE" postgres-ca-pool ED25519
ensure_ca_pool "$SUBSTRATE_NAMESPACE" actor-id-ca-pool ECDSAP256
ensure_ca_pool "$SUBSTRATE_NAMESPACE" egress-mitm-ca-pool ECDSAP256
ensure_jwt_pool "$SUBSTRATE_NAMESPACE" actor-id-jwt-pool
publish_actor_id_ca_certs
ensure_api_authentication
if [ -n "$DATABASE_TRUST_SECRET" ]; then
  publish_database_trust
fi
log "done"
