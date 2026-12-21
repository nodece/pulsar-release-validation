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

# Docker image to use
imageName=${PULSAR_RELEASE_VALIDATION_IMAGE:-"lhotari/pulsar-release-validation-base:v1"}

# Use the validation script from the same directory as this script
scriptDir=$(cd "$(dirname "$0")" && pwd)
validationScript="$scriptDir/validate_pulsar_release.sh"
if [[ ! -f "$validationScript" ]]; then
    echo "Validation script not found: $validationScript" >&2
    exit 1
fi

docker pull $imageName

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
  --rm --network $DOCKER_NETWORK -e DOCKER_NETWORK=$DOCKER_NETWORK \
  -v "$validationScript:/tmp/validate_pulsar_release.sh:ro" $imageName \
  bash -c 'set -e
source "${SDKMAN_DIR}/bin/sdkman-init.sh"
echo "Using Java 21"
sdk u java 21
pulsarVersion=$1
releaseCandidateNumber=$2
if [[ -n "$pulsarVersion" && -n "$releaseCandidateNumber" ]]; then
    echo "Running validation for Pulsar ${pulsarVersion}-candidate-${releaseCandidateNumber}"
fi
echo "Running validation script with arguments: $@"
# Pulsar build requires a lot of memory due to unefficient NAR file creation https://github.com/apache/nifi-maven/pull/35#issuecomment-2116764510
export MAVEN_OPTS="-Xss1500k -XX:MaxRAMPercentage=70.0 -XX:+UnlockDiagnosticVMOptions -XX:GCLockerRetryAllocationCount=100"
set +e
bash /tmp/validate_pulsar_release.sh "$@"
retval=$?
exit $retval
' bash "$@"

# Check exit code
if [ $? -ne 0 ]; then
    echo "Docker container exited with error" >&2
    exit 1
fi