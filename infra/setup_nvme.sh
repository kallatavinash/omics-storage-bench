#!/usr/bin/env bash
# Create the local-NVMe control config: the S3 lane (copy in, compute, copy out) on the same NVMe
# instance families as Fusion, with task scratch on the instance-store NVMe instead of the EBS root.
# osb-nvme launch template (AWS CLI via Miniforge, as osb-s3; NVMe at /scratch/nvme), compute
# environment and job queue. Run in AWS CloudShell in us-east-2. Nothing bills while idle.
# Usage: infra/setup_nvme.sh
set -euo pipefail
export AWS_DEFAULT_REGION=${AWS_DEFAULT_REGION:-us-east-2}

VPC=$(aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text)
SUBNETS=$(aws ec2 describe-subnets --filters Name=vpc-id,Values=$VPC --query 'Subnets[].SubnetId' --output text | tr '\t' ',')
SG=$(aws ec2 describe-security-groups --filters Name=vpc-id,Values=$VPC Name=group-name,Values=default --query 'SecurityGroups[0].GroupId' --output text)

# ---------- launch template: osb-s3 settings + AWS CLI; local NVMe -> /scratch/nvme ----------
cat > /tmp/osb-nvme-userdata.txt <<'UD'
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
mkdir -p /scratch/nvme
N=$(echo "$DISKS" | grep -c . || true)
if [ "$N" = "1" ]; then
  mkfs -t xfs "$DISKS" && mount "$DISKS" /scratch/nvme
elif [ "$N" -gt 1 ]; then
  pvcreate $DISKS && vgcreate scratch_nvme $DISKS && lvcreate -l 100%VG -n volume scratch_nvme
  mkfs -t xfs /dev/scratch_nvme/volume && mount /dev/scratch_nvme/volume /scratch/nvme
fi
chmod a+w /scratch/nvme
# AWS CLI for Nextflow's S3 staging, same as the osb-s3 launch template.
cd /home/ec2-user
curl -sSLo mf.sh https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-x86_64.sh
bash mf.sh -b -f -p /home/ec2-user/miniconda
/home/ec2-user/miniconda/bin/conda install -y awscli
rm -f mf.sh
chown -R ec2-user:ec2-user /home/ec2-user/miniconda

--==BOUNDARY==--
UD
UD64=$(base64 -w0 /tmp/osb-nvme-userdata.txt)
LT_DATA="{\"BlockDeviceMappings\":[{\"DeviceName\":\"/dev/xvda\",\"Ebs\":{\"VolumeSize\":100,\"VolumeType\":\"gp3\",\"DeleteOnTermination\":true}}],
 \"UserData\":\"$UD64\",
 \"TagSpecifications\":[{\"ResourceType\":\"instance\",\"Tags\":[{\"Key\":\"project\",\"Value\":\"omics-storage-bench\"},{\"Key\":\"config\",\"Value\":\"nvme\"}]},
                       {\"ResourceType\":\"volume\",\"Tags\":[{\"Key\":\"project\",\"Value\":\"omics-storage-bench\"},{\"Key\":\"config\",\"Value\":\"nvme\"}]}]}"
if aws ec2 describe-launch-templates --launch-template-names osb-nvme >/dev/null 2>&1; then
  V=$(aws ec2 create-launch-template-version --launch-template-name osb-nvme --launch-template-data "$LT_DATA" \
        --query 'LaunchTemplateVersion.VersionNumber' --output text)
  aws ec2 modify-launch-template --launch-template-name osb-nvme --default-version "$V" >/dev/null
else
  aws ec2 create-launch-template --launch-template-name osb-nvme --launch-template-data "$LT_DATA" >/dev/null
fi

# ---------- compute environment + job queue: same NVMe families as osb-fusion ----------
IP_ARN=$(aws iam get-instance-profile --instance-profile-name osb-batch-instance --query 'InstanceProfile.Arn' --output text)
if [ "$(aws batch describe-compute-environments --compute-environments osb-nvme --query 'length(computeEnvironments)')" = "0" ]; then
  SUBNET_JSON=$(echo "$SUBNETS" | sed 's/,/","/g')
  aws batch create-compute-environment --compute-environment-name osb-nvme --type MANAGED \
    --tags project=omics-storage-bench,config=nvme \
    --compute-resources "{\"type\":\"SPOT\",\"allocationStrategy\":\"SPOT_PRICE_CAPACITY_OPTIMIZED\",\"minvCpus\":0,\"maxvCpus\":256,
      \"instanceTypes\":[\"c6id\",\"m6id\",\"r6id\"],\"subnets\":[\"$SUBNET_JSON\"],\"securityGroupIds\":[\"$SG\"],
      \"instanceRole\":\"$IP_ARN\",\"launchTemplate\":{\"launchTemplateName\":\"osb-nvme\",\"version\":\"\$Latest\"},
      \"tags\":{\"project\":\"omics-storage-bench\",\"config\":\"nvme\"}}" >/dev/null
fi
echo "Waiting for compute environment to be VALID..."
for i in $(seq 1 30); do
  ST=$(aws batch describe-compute-environments --compute-environments osb-nvme --query 'computeEnvironments[0].status' --output text)
  [ "$ST" = "VALID" ] && break
  [ "$ST" = "INVALID" ] && { aws batch describe-compute-environments --compute-environments osb-nvme --query 'computeEnvironments[0].statusReason' --output text; exit 1; }
  sleep 10
done
if [ "$(aws batch describe-job-queues --job-queues osb-nvme --query 'length(jobQueues)')" = "0" ]; then
  aws batch create-job-queue --job-queue-name osb-nvme --priority 1 \
    --compute-environment-order order=1,computeEnvironment=osb-nvme --tags project=omics-storage-bench,config=nvme >/dev/null
fi
aws batch describe-job-queues --job-queues osb-nvme --query 'jobQueues[0].[status,state]' --output text
