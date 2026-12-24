#!/usr/bin/env bash
# Upload the node scripts to the bucket and write cluster.yaml for AWS ParallelCluster.
# Run in CloudShell (us-east-2) from the repo root. Creates nothing that bills.
# Usage: infra/pcluster/make_config.sh <bucket-name> [az]
set -euo pipefail
BUCKET=${1:?bucket name}; AZ=${2:-us-east-2a}
export AWS_DEFAULT_REGION=us-east-2
APPTAINER=1.6.1
HERE=$(cd "$(dirname "$0")" && pwd)

SUBNET=$(aws ec2 describe-subnets --filters Name=default-for-az,Values=true Name=availability-zone,Values="$AZ" \
  --query 'Subnets[0].SubnetId' --output text)
[ "$SUBNET" = None ] && { echo "no default subnet in $AZ"; exit 1; }

curl -fsSL -o /tmp/apptainer.deb \
  "https://github.com/apptainer/apptainer/releases/download/v${APPTAINER}/apptainer_${APPTAINER}_amd64.deb"
aws s3 cp --only-show-errors /tmp/apptainer.deb "s3://$BUCKET/pcluster/apptainer.deb"
aws s3 cp --only-show-errors "$HERE/node_setup.sh" "s3://$BUCKET/pcluster/node_setup.sh"

# On-Demand on purpose: the account's organization policy denies Spot launches to ordinary roles, and
# ParallelCluster launches nodes with the head node's role. (Batch is unaffected: service-linked role.)
cat > cluster.yaml <<YAML
Region: us-east-2
Image:
  Os: ubuntu2404
Tags:
  - {Key: project, Value: omics-storage-bench}
  - {Key: config, Value: fsx}
HeadNode:
  InstanceType: m6i.xlarge
  Networking: {SubnetId: $SUBNET}
  LocalStorage: {RootVolume: {Size: 60}}
  CustomActions:
    OnNodeConfigured:
      Script: s3://$BUCKET/pcluster/node_setup.sh
      Args: [$BUCKET, head]
  Iam:
    S3Access: [{BucketName: $BUCKET, EnableWriteAccess: true}]
    AdditionalIamPolicies:
      - Policy: arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore
      - Policy: arn:aws:iam::aws:policy/CloudWatchReadOnlyAccess
Scheduling:
  Scheduler: slurm
  SlurmSettings:
    ScaledownIdletime: 5
  SlurmQueues:
    - Name: bench
      CapacityType: ONDEMAND
      ComputeResources:
        - Name: m6i8xl
          InstanceType: m6i.8xlarge   # 32 vCPU; 4 nodes = 128 vCPU, the same ceiling as the Batch lane
          MinCount: 0
          MaxCount: 4
      ComputeSettings: {LocalStorage: {RootVolume: {Size: 60}}}
      Networking:
        SubnetIds: [$SUBNET]
        AssignPublicIp: true
      CustomActions:
        OnNodeConfigured:
          Script: s3://$BUCKET/pcluster/node_setup.sh
          Args: [$BUCKET, compute]
      Iam:
        S3Access: [{BucketName: $BUCKET}]
SharedStorage:
  - Name: osb-fsx
    StorageType: FsxLustre
    MountDir: /fsx
    FsxLustreSettings:
      DeploymentType: SCRATCH_2
      StorageCapacity: 2400           # GiB; 2 object storage targets, so striping can be tested
      ImportPath: s3://$BUCKET        # bucket objects appear as files; data loads on first read
      DeletionPolicy: Delete          # deleting the cluster deletes the file system
YAML
echo "Wrote cluster.yaml (subnet $SUBNET). Next: pcluster create-cluster --dryrun true ..."
