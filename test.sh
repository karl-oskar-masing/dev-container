#!/bin/bash
# Runs all tests against the Dockerfile, config files, and built image.
# All tools run via Docker — no local installs required beyond Docker itself.
set -euo pipefail

IMAGE="karloskarmasing/ai-dev-container"
VERSION="2026-05-09"
TAG="$IMAGE:$VERSION"
REPO_ROOT="$(cd "$(dirname "$0")" && pwd)"

# Pinned test tool versions — update intentionally alongside VERSION bumps
TRIVY_VERSION="0.62.1"
CST_VERSION="v1.16.0"

section() { echo; echo "=== $* ==="; echo; }

# ---------------------------------------------------------------------------
section "Dockerfile lint (hadolint)"
docker run --rm -i hadolint/hadolint < "$REPO_ROOT/Dockerfile"

# ---------------------------------------------------------------------------
section "Config & misconfiguration scan (trivy)"
docker run --rm \
    -v "$REPO_ROOT:/src:ro" \
    "aquasec/trivy:${TRIVY_VERSION}" \
    config --exit-code 1 --severity HIGH,CRITICAL \
    --ignorefile /src/.trivyignore \
    /src

# ---------------------------------------------------------------------------
section "Build image"
docker build \
    --build-arg VERSION="$VERSION" \
    -t "$TAG" \
    "$REPO_ROOT"

# ---------------------------------------------------------------------------
section "Image vulnerability scan (trivy)"
docker run --rm \
    -v /var/run/docker.sock:/var/run/docker.sock \
    "aquasec/trivy:${TRIVY_VERSION}" \
    image --exit-code 1 --severity HIGH,CRITICAL "$TAG"

# ---------------------------------------------------------------------------
section "Image structure tests (container-structure-test)"
docker run --rm \
    -v /var/run/docker.sock:/var/run/docker.sock \
    -v "$REPO_ROOT/tests:/tests:ro" \
    "gcr.io/gcp-runtimes/container-structure-test:${CST_VERSION}" \
    test --image "$TAG" --config /tests/structure-test.yml

# ---------------------------------------------------------------------------
echo
echo "All tests passed for $TAG"
