#!/bin/bash
set -euo pipefail

DOCKER_USER="${DOCKER_USER:-lhotari}"

VERSION_TAG=${VERSION_TAG:-"v2"}
BASE_IMAGE_TAG=${BASE_IMAGE_TAG:-"v1"}

TAGS=(
  "${DOCKER_USER}/pulsar-release-validation:${VERSION_TAG}"
  "${DOCKER_USER}/pulsar-release-validation:latest"
)
PLATFORMS="linux/amd64,linux/arm64"

# Settings for orbstack and local registry
LOCAL_REGISTRY="local-registry:5000"
REPO_CACHE_IMAGE="${LOCAL_REGISTRY}/repo-cache:latest"

# Build the repo-cache-builder stage, caching the maven and gradle dependencies so that
# downloaded dependencies can be shared across platforms which are built in isolation.
docker buildx build \
  --builder pulsar-release-validation \
  --build-arg BASE_IMAGE_TAG=${BASE_IMAGE_TAG} \
  --platform ${PLATFORMS} \
  --no-cache \
  --progress=plain \
  --target repo-cache-builder \
  --cache-from type=local,src=.buildcache \
  --cache-to type=local,dest=.buildcache \
  -t ${REPO_CACHE_IMAGE} \
  --push \
  .

# Build and push the multi-platform image
docker buildx build \
  --builder pulsar-release-validation \
  --build-arg BASE_IMAGE_TAG=${BASE_IMAGE_TAG} \
  --platform ${PLATFORMS} \
  --no-cache \
  --progress=plain \
  --build-context repo-cache=docker-image://${REPO_CACHE_IMAGE} \
  $(printf -- '--tag %s ' "${TAGS[@]}") \
  --push \
  .
