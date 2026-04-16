#!/bin/bash
# edk2 docker wrapper for NVIDIA UEFI builds
# Usage: ./edk2_docker.sh <command>
# Example: ./edk2_docker.sh echo hello
# Example: ./edk2_docker.sh edkrepo clone nvidia-uefi NVIDIA-Platforms r36.5

EDK2_DEV_IMAGE="ghcr.io/tianocore/containers/ubuntu-22-dev:latest"
EDK2_BUILD_ROOT="/build"

sg docker -c "docker run -it --rm \
  -w \"$(pwd)\" \
  -v \"${HOME}\":\"${HOME}\" \
  -e EDK2_DOCKER_USER_HOME=\"${HOME}\" \
  -v \"${EDK2_BUILD_ROOT}\":\"${EDK2_BUILD_ROOT}\" \
  \"${EDK2_DEV_IMAGE}\" \
  $*"
