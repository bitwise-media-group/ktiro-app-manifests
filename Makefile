# Copyright 2026 BitWise Media Group Ltd
# SPDX-License-Identifier: MIT
#
# ktiro-app-manifests - ktiro as an application image for the
# platform clusters: the manifests are packaged as a cosign-signed OCI
# artifact (oci://<registry>/manifests/ktiro) whose builds the seed picks on
# every terraform apply and flux deploys; the out-of-cluster halves (secret containers, IAM
# grants, the seed itself) are the modules/google terraform module (aws later),
# which installs ktiro onto a cluster through the cluster module's
# modules/application.
#
# Everything lives in mise tasks: the shared toolchain submodule at .mise/
# provides the pinned tools, the common lint contract and the containers
# archetype's build and publish tasks (selected in the root mise.toml), and
# tasks.toml carries the validation surface. This Makefile is only the thin
# forwarding shim - `make <task>` == `mise run <task>`.
include .mise/archetypes/containers/include.mk
