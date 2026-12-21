#!/bin/bash
#
# This script validates a Pulsar release in a Docker container.
# Usage:
# ./validate_pulsar_release_in_docker.sh [release-version] [candidate-number]
#
# Prerequisites:
# - Docker with docker-in-docker support

# Enable strict mode
set -e

# default lhotari/pulsar-release-validation version for images and scripts
# this is bumped when there's a backwards incompatible change in the script or images
scriptVersion=${PULSAR_RELEASE_VALIDATION_SCRIPT_VERSION:-"v2"}

# Docker image to use
imageName=${PULSAR_RELEASE_VALIDATION_IMAGE:-"lhotari/pulsar-release-validation-base:v1"}

docker pull $imageName

# Url for the validate_pulsar_release.sh script
scriptUrl=${PULSAR_RELEASE_VALIDATION_SCRIPT:-"https://raw.githubusercontent.com/lhotari/pulsar-release-validation/refs/tags/$scriptVersion/scripts/validate_pulsar_release.sh"}
echo "Using validation script: $scriptUrl"

# Create unique docker network
DOCKER_NETWORK="pulsar_network_$$"
echo "Creating Docker network: $DOCKER_NETWORK"
docker network create $DOCKER_NETWORK || { echo "Error: Failed to create network $DOCKER_NETWORK" >&2; exit 1; }

cleanup_resources() {
    # Clean up the container
    if [[ -n "$containerName" ]]; then
        docker rm -f $containerName && echo "Deleted container $containerName"
    fi
    # Clean up the network
    if [[ -n "$DOCKER_NETWORK" ]]; then
        docker network rm $DOCKER_NETWORK && echo "Deleted $DOCKER_NETWORK"
    fi
}

# Set trap to clean up resources
trap cleanup_resources EXIT

# Generate a unique name for the Docker container
containerName="pulsar_validation_$(date +%s)"

# Add more verbose output
echo "Running validation script in container..."

# Run the container and capture its ID
docker run -it --name $containerName --privileged -v /var/run/docker.sock:/var/run/docker.sock \
  --rm --network $DOCKER_NETWORK -e DOCKER_NETWORK=$DOCKER_NETWORK $imageName \
  bash -c 'set -e
scriptUrl="$1"
shift
echo "Downloading validation script $scriptUrl..."
mkdir -p /pulsar_validation
curl -s -f -o /pulsar_validation/validate_pulsar_release.sh "$scriptUrl" || { echo "Failed to download script"; exit 1; }
echo "Making script executable..."
chmod +x /pulsar_validation/validate_pulsar_release.sh
echo "Running validation script with arguments: $@"
source "${SDKMAN_DIR}/bin/sdkman-init.sh"
pulsarVersion=$1
releaseCandidateNumber=$2
if [[ -n "$pulsarVersion" && -n "$releaseCandidateNumber" ]]; then
    echo "Running validation for Pulsar ${pulsarVersion}-candidate-${releaseCandidateNumber}"
    echo "Using Java 21"
    sdk u java 21
fi
# Pulsar build requires a lot of memory due to unefficient NAR file creation https://github.com/apache/nifi-maven/pull/35#issuecomment-2116764510
export MAVEN_OPTS="-Xss1500k -XX:MaxRAMPercentage=70.0 -XX:+UnlockDiagnosticVMOptions -XX:GCLockerRetryAllocationCount=100"
set +e
/pulsar_validation/validate_pulsar_release.sh "$@"
retval=$?
exit $retval
' bash "$scriptUrl" "$@"

# Check exit code
if [ $? -ne 0 ]; then
    echo "Docker container exited with error" >&2
    exit 1
fi