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

# Docker image to use
$imageName = $env:PULSAR_RELEASE_VALIDATION_IMAGE ?? "lhotari/pulsar-release-validation-base:v1"

# Use the validation script from the same directory as this script
$validationScript = Join-Path $PSScriptRoot "validate_pulsar_release.sh"
if (-not (Test-Path $validationScript)) {
    Write-Error "Validation script not found: $validationScript"
    exit 1
}

docker pull $imageName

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
'@
    # Convert Windows line endings (CRLF) to Unix line endings (LF)
    $dockerCmd = $dockerCmd -replace "`r`n", "`n"

    # Run the container and capture its ID
    docker run -it --init --name $containerName --privileged -v /var/run/docker.sock:/var/run/docker.sock `
      --network $DockerNetwork -e DOCKER_NETWORK=$DockerNetwork `
      -v "${validationScript}:/tmp/validate_pulsar_release.sh:ro" $imageName `
      bash -c $dockerCmd bash @args
    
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