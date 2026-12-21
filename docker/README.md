# pulsar-release-validation-base docker image source

This directory is for the scripts for building the `pulsar-release-validation-base` docker image used by the validation scripts.

* Users of the script won't need to build the image. Please check the repository [README](../README.adoc) for using the validation scripts.
* You can find a prebuilt image on Docker Hub, [`lhotari/pulsar-release-validation-base`](https://hub.docker.com/r/lhotari/pulsar-release-validation-base/tags).
  * The [validate_pulsar_release_in_docker.sh](../scripts/validate_pulsar_release_in_docker.sh) and [validate_pulsar_release_in_docker.ps1](../scripts/validate_pulsar_release_in_docker.ps1) scripts will automatically download the image from Docker Hub.
