#!/usr/bin/env bash
# Runs as root on every cluster node after ParallelCluster has configured it.
# Args: <bucket-name> <head|compute>
set -euo pipefail
BUCKET=$1; ROLE=$2
export DEBIAN_FRONTEND=noninteractive
APT="apt-get -o DPkg::Lock::Timeout=300"
aws s3 cp --only-show-errors "s3://$BUCKET/pcluster/apptainer.deb" /tmp/apptainer.deb
$APT update -q
$APT install -y -q /tmp/apptainer.deb fio sysstat jq
if [ "$ROLE" = head ]; then
  $APT install -y -q openjdk-17-jre-headless git tmux
  curl -fsSL https://get.nextflow.io -o /tmp/nxf && install -m 755 /tmp/nxf /usr/local/bin/nextflow
  snap list amazon-ssm-agent >/dev/null 2>&1 || snap install amazon-ssm-agent --classic
  snap start --enable amazon-ssm-agent
  install -d -o ubuntu -g ubuntu /fsx/work /fsx/outputs /fsx/containers /fsx/tmp /fsx/fio
fi
