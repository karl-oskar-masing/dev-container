#!/bin/bash
set -euo pipefail

VERSION="2026-05-09"
IMAGE="karloskarmasing/ai-dev-container"

docker build \
    --build-arg VERSION="$VERSION" \
    -t "$IMAGE:$VERSION" \
    -t "$IMAGE:latest" \
    .

docker push "$IMAGE:$VERSION"
docker push "$IMAGE:latest"

echo "Published $IMAGE:$VERSION and $IMAGE:latest"
