#!/usr/bin/env pwsh
#
# This script validates a Pulsar release in a Docker container.
# Usage:
# ./validate_pulsar_release_in_docker.ps1 [release-version] [candidate-number]
#
# Prerequisites:
# - Docker with docker-in-docker support

# Check PowerShell version
$psVersion = $PSVersionTable.PSVersion
if ($psVersion.Major -lt 7) {
    Write-Error "Error: This script requires PowerShell 7.0 or later. Current version: $($psVersion.ToString())"
    Write-Error "Please install a newer version of PowerShell: https://docs.microsoft.com/en-us/powershell/scripting/install/installing-powershell"
    exit 1
}

# Enable strict mode
$ErrorActionPreference = 'Stop'

# default lhotari/pulsar-release-validation version for images and scripts
# this is bumped when there's a backwards incompatible change in the script or images
$scriptVersion = $env:PULSAR_RELEASE_VALIDATION_SCRIPT_VERSION ?? "v2"

# Docker image to use
$imageName = $env:PULSAR_RELEASE_VALIDATION_IMAGE ?? "lhotari/pulsar-release-validation-base:v1"

docker pull $imageName

# Url for the validate_pulsar_release.sh script
$scriptUrl = $env:PULSAR_RELEASE_VALIDATION_SCRIPT ?? "https://raw.githubusercontent.com/lhotari/pulsar-release-validation/refs/tags/$scriptVersion/scripts/validate_pulsar_release.sh"
Write-Host "Using validation script: $scriptUrl"

# Create unique docker network
$DockerNetwork = "pulsar_network_$(Get-Random)"
Write-Host "Creating Docker network: $DockerNetwork"
docker network create $DockerNetwork
if ($LASTEXITCODE -ne 0) {
    Write-Error "Failed to create network $DockerNetwork"
    exit 1
}

# Generate a unique name for the Docker container
$containerName = "pulsar_validation_$(Get-Random)"

try {
    # Add more verbose output
    Write-Host "Running validation script in container..."
    
    # Run with error checking and more verbose output
    $dockerCmd = @'
set -e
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
'@
    # Convert Windows line endings (CRLF) to Unix line endings (LF)
    $dockerCmd = $dockerCmd -replace "`r`n", "`n"

    # Run the container and capture its ID
    docker run -it --init --name $containerName --privileged -v /var/run/docker.sock:/var/run/docker.sock `
      --network $DockerNetwork -e DOCKER_NETWORK=$DockerNetwork $imageName `
      bash -c $dockerCmd bash "$scriptUrl" @args
    
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Docker container exited with error code $LASTEXITCODE"
        exit $LASTEXITCODE
    }
}
finally {
    # Clean up resources
    # Clean up the container
    if ($containerName) {
        docker rm -f $containerName | Out-Null
        Write-Host "Deleted container $containerName"
    }
    # Clean up the network
    if ($DockerNetwork) {
        docker network rm $DockerNetwork | Out-Null
        Write-Host "Deleted $DockerNetwork"
    }
}