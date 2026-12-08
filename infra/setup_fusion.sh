#!/usr/bin/env bash
# Create the Fusion config: osb-fusion launch template (formats the local NVMe at /scratch/fusion),
# compute environment on NVMe instance families, and job queue. Run in AWS CloudShell in us-east-2.
# Nothing here bills while idle (min vCPUs 0). Usage: infra/setup_fusion.sh <bucket-name>
set -euo pipefail
BUCKET=${1:?bucket name}
export AWS_DEFAULT_REGION=${AWS_DEFAULT_REGION:-us-east-2}

# A cancelled Fusion task can leave incomplete multipart uploads, which S3 keeps billing.
# Add a lifecycle rule that aborts them after 1 day, only if the bucket has no lifecycle rules yet
# (put-bucket-lifecycle-configuration replaces all existing rules).
if ! aws s3api get-bucket-lifecycle-configuration --bucket "$BUCKET" >/dev/null 2>&1; then
  aws s3api put-bucket-lifecycle-configuration --bucket "$BUCKET" --lifecycle-configuration \
    '{"Rules":[{"ID":"abort-incomplete-mpu","Status":"Enabled","Filter":{},"AbortIncompleteMultipartUpload":{"DaysAfterInitiation":1}}]}'
  echo "Lifecycle rule added: abort incomplete multipart uploads after 1 day."
else
  echo "Bucket already has lifecycle rules; check that one aborts incomplete multipart uploads."
fi

VPC=$(aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text)
SUBNETS=$(aws ec2 describe-subnets --filters Name=vpc-id,Values=$VPC --query 'Subnets[].SubnetId' --output text | tr '\t' ',')
SG=$(aws ec2 describe-security-groups --filters Name=vpc-id,Values=$VPC Name=group-name,Values=default --query 'SecurityGroups[0].GroupId' --output text)

# ---------- launch template: same ECS settings as osb-s3; local NVMe -> /scratch/fusion ----------
cat > /tmp/osb-fusion-userdata.txt <<'UD'
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary="==BOUNDARY=="

--==BOUNDARY==
Content-Type: text/x-shellscript; charset="us-ascii"

#!/bin/bash
cat >> /etc/ecs/ecs.config <<'ECS'
ECS_CONTAINER_CREATE_TIMEOUT=10m
ECS_CONTAINER_START_TIMEOUT=10m
ECS_IMAGE_PULL_BEHAVIOR=prefer-cached
ECS
# Instance-store NVMe disks are the ones not holding the root file system.
ROOT=$(lsblk -no PKNAME "$(findmnt -no SOURCE /)")
DISKS=$(lsblk -dno NAME,MODEL | awk '/Instance Storage/ {print "/dev/"$1}' | grep -v "/dev/$ROOT" || true)
mkdir -p /scratch/fusion
N=$(echo "$DISKS" | grep -c . || true)
if [ "$N" = "1" ]; then
  mkfs -t xfs "$DISKS" && mount "$DISKS" /scratch/fusion
elif [ "$N" -gt 1 ]; then
  pvcreate $DISKS && vgcreate scratch_fusion $DISKS && lvcreate -l 100%VG -n volume scratch_fusion
  mkfs -t xfs /dev/scratch_fusion/volume && mount /dev/scratch_fusion/volume /scratch/fusion
fi
chmod a+w /scratch/fusion

--==BOUNDARY==--
UD
UD64=$(base64 -w0 /tmp/osb-fusion-userdata.txt)
LT_DATA="{\"BlockDeviceMappings\":[{\"DeviceName\":\"/dev/xvda\",\"Ebs\":{\"VolumeSize\":100,\"VolumeType\":\"gp3\",\"DeleteOnTermination\":true}}],
 \"UserData\":\"$UD64\",
 \"TagSpecifications\":[{\"ResourceType\":\"instance\",\"Tags\":[{\"Key\":\"project\",\"Value\":\"omics-storage-bench\"},{\"Key\":\"config\",\"Value\":\"fusion\"}]},
                       {\"ResourceType\":\"volume\",\"Tags\":[{\"Key\":\"project\",\"Value\":\"omics-storage-bench\"},{\"Key\":\"config\",\"Value\":\"fusion\"}]}]}"
if aws ec2 describe-launch-templates --launch-template-names osb-fusion >/dev/null 2>&1; then
  V=$(aws ec2 create-launch-template-version --launch-template-name osb-fusion --launch-template-data "$LT_DATA" \
        --query 'LaunchTemplateVersion.VersionNumber' --output text)
  aws ec2 modify-launch-template --launch-template-name osb-fusion --default-version "$V" >/dev/null
else
  aws ec2 create-launch-template --launch-template-name osb-fusion --launch-template-data "$LT_DATA" >/dev/null
fi

# ---------- compute environment + job queue: NVMe variants of the osb-s3 families ----------
IP_ARN=$(aws iam get-instance-profile --instance-profile-name osb-batch-instance --query 'InstanceProfile.Arn' --output text)
if [ "$(aws batch describe-compute-environments --compute-environments osb-fusion --query 'length(computeEnvironments)')" = "0" ]; then
  SUBNET_JSON=$(echo "$SUBNETS" | sed 's/,/","/g')
  aws batch create-compute-environment --compute-environment-name osb-fusion --type MANAGED \
    --tags project=omics-storage-bench,config=fusion \
    --compute-resources "{\"type\":\"SPOT\",\"allocationStrategy\":\"SPOT_PRICE_CAPACITY_OPTIMIZED\",\"minvCpus\":0,\"maxvCpus\":256,
      \"instanceTypes\":[\"c6id\",\"m6id\",\"r6id\"],\"subnets\":[\"$SUBNET_JSON\"],\"securityGroupIds\":[\"$SG\"],
      \"instanceRole\":\"$IP_ARN\",\"launchTemplate\":{\"launchTemplateName\":\"osb-fusion\",\"version\":\"\$Latest\"},
      \"tags\":{\"project\":\"omics-storage-bench\",\"config\":\"fusion\"}}" >/dev/null
fi
echo "Waiting for compute environment to be VALID..."
for i in $(seq 1 30); do
  ST=$(aws batch describe-compute-environments --compute-environments osb-fusion --query 'computeEnvironments[0].status' --output text)
  [ "$ST" = "VALID" ] && break
  [ "$ST" = "INVALID" ] && { aws batch describe-compute-environments --compute-environments osb-fusion --query 'computeEnvironments[0].statusReason' --output text; exit 1; }
  sleep 10
done
if [ "$(aws batch describe-job-queues --job-queues osb-fusion --query 'length(jobQueues)')" = "0" ]; then
  aws batch create-job-queue --job-queue-name osb-fusion --priority 1 \
    --compute-environment-order order=1,computeEnvironment=osb-fusion --tags project=omics-storage-bench,config=fusion >/dev/null
fi
aws batch describe-job-queues --job-queues osb-fusion --query 'jobQueues[0].[status,state]' --output text
