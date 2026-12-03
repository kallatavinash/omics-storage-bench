#!/usr/bin/env bash
# Create the AWS Batch setup for the S3 baseline plus a small "head node" that runs Nextflow.
# Run in AWS CloudShell in us-east-2. Safe to re-run: existing pieces are skipped.
# Usage: infra/setup_batch.sh
set -eu
REGION=us-east-2
export AWS_DEFAULT_REGION=$REGION
TAGS='Key=project,Value=omics-storage-bench'
ACCT=$(aws sts get-caller-identity --query Account --output text)

# ---------- network: default VPC ----------
VPC=$(aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text)
SUBNETS=$(aws ec2 describe-subnets --filters Name=vpc-id,Values=$VPC --query 'Subnets[].SubnetId' --output text | tr '\t' ',')
SG=$(aws ec2 describe-security-groups --filters Name=vpc-id,Values=$VPC Name=group-name,Values=default --query 'SecurityGroups[0].GroupId' --output text)
echo "VPC $VPC  subnets $SUBNETS  sg $SG"

# ---------- IAM ----------
# Service-linked roles for Batch and Spot (already exist on most accounts; errors are ignored).
aws iam create-service-linked-role --aws-service-name batch.amazonaws.com >/dev/null 2>&1 || true
aws iam create-service-linked-role --aws-service-name spot.amazonaws.com >/dev/null 2>&1 || true
EC2_TRUST='{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"ec2.amazonaws.com"},"Action":"sts:AssumeRole"}]}'
make_role () {  # name, policies...
  local NAME=$1; shift
  aws iam get-role --role-name "$NAME" >/dev/null 2>&1 || \
    aws iam create-role --role-name "$NAME" --assume-role-policy-document "$EC2_TRUST" --tags $TAGS >/dev/null
  for P in "$@"; do aws iam attach-role-policy --role-name "$NAME" --policy-arn "arn:aws:iam::aws:policy/$P"; done
  aws iam get-instance-profile --instance-profile-name "$NAME" >/dev/null 2>&1 || {
    aws iam create-instance-profile --instance-profile-name "$NAME" >/dev/null
    aws iam add-role-to-instance-profile --instance-profile-name "$NAME" --role-name "$NAME"; }
}
# Batch worker instances: run containers, read/write the bench bucket.
make_role osb-batch-instance service-role/AmazonEC2ContainerServiceforEC2Role AmazonS3FullAccess
# Head node: submit Batch jobs, read/write S3, connect through Session Manager (no SSH keys).
make_role osb-head AWSBatchFullAccess AmazonS3FullAccess AmazonSSMManagedInstanceCore AmazonEC2ReadOnlyAccess CloudWatchLogsReadOnlyAccess
sleep 15   # let IAM changes propagate

# ---------- launch template for the S3 baseline workers ----------
# Installs the AWS CLI at /home/ec2-user/miniconda/bin/aws (Nextflow mounts it into task containers)
# and gives each worker a 500 GB gp3 root volume for task scratch.
cat > /tmp/osb-userdata.txt <<'UD'
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary="==BOUNDARY=="

--==BOUNDARY==
Content-Type: text/x-shellscript; charset="us-ascii"

#!/bin/bash
# Give the ECS agent more time to create/start containers. Many short tasks landing on one
# large instance at once can exceed the 4m default (DockerTimeoutError: Could not transition to created).
cat >> /etc/ecs/ecs.config <<'ECS'
ECS_CONTAINER_CREATE_TIMEOUT=10m
ECS_CONTAINER_START_TIMEOUT=10m
ECS_IMAGE_PULL_BEHAVIOR=prefer-cached
ECS
cd /home/ec2-user
curl -sSLo mf.sh https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-x86_64.sh
bash mf.sh -b -f -p /home/ec2-user/miniconda
/home/ec2-user/miniconda/bin/conda install -y awscli
rm -f mf.sh
chown -R ec2-user:ec2-user /home/ec2-user/miniconda

--==BOUNDARY==--
UD
UD64=$(base64 -w0 /tmp/osb-userdata.txt)
LT_DATA=$(cat <<JSON
{"BlockDeviceMappings":[{"DeviceName":"/dev/xvda","Ebs":{"VolumeSize":500,"VolumeType":"gp3","Iops":6000,"Throughput":500,"DeleteOnTermination":true}}],
 "UserData":"$UD64",
 "TagSpecifications":[{"ResourceType":"instance","Tags":[{"Key":"project","Value":"omics-storage-bench"},{"Key":"config","Value":"s3"}]},
                      {"ResourceType":"volume","Tags":[{"Key":"project","Value":"omics-storage-bench"},{"Key":"config","Value":"s3"}]}]}
JSON
)
aws ec2 describe-launch-templates --launch-template-names osb-s3 >/dev/null 2>&1 || \
  aws ec2 create-launch-template --launch-template-name osb-s3 --launch-template-data "$LT_DATA" >/dev/null

# ---------- compute environment + job queue ----------
IP_ARN=$(aws iam get-instance-profile --instance-profile-name osb-batch-instance --query 'InstanceProfile.Arn' --output text)
if [ "$(aws batch describe-compute-environments --compute-environments osb-s3 --query 'length(computeEnvironments)')" = "0" ]; then
  SUBNET_JSON=$(echo "$SUBNETS" | sed 's/,/","/g')
  aws batch create-compute-environment --compute-environment-name osb-s3 --type MANAGED \
    --tags project=omics-storage-bench,config=s3 \
    --compute-resources "{\"type\":\"SPOT\",\"allocationStrategy\":\"SPOT_PRICE_CAPACITY_OPTIMIZED\",\"minvCpus\":0,\"maxvCpus\":256,
      \"instanceTypes\":[\"c6i\",\"m6i\",\"r6i\"],\"subnets\":[\"$SUBNET_JSON\"],\"securityGroupIds\":[\"$SG\"],
      \"instanceRole\":\"$IP_ARN\",\"launchTemplate\":{\"launchTemplateName\":\"osb-s3\",\"version\":\"\$Latest\"},
      \"tags\":{\"project\":\"omics-storage-bench\",\"config\":\"s3\"}}" >/dev/null
fi
echo "Waiting for compute environment to be VALID..."
for i in $(seq 1 30); do
  ST=$(aws batch describe-compute-environments --compute-environments osb-s3 --query 'computeEnvironments[0].status' --output text)
  [ "$ST" = "VALID" ] && break
  [ "$ST" = "INVALID" ] && { aws batch describe-compute-environments --compute-environments osb-s3 --query 'computeEnvironments[0].statusReason' --output text; exit 1; }
  sleep 10
done
if [ "$(aws batch describe-job-queues --job-queues osb-s3 --query 'length(jobQueues)')" = "0" ]; then
  aws batch create-job-queue --job-queue-name osb-s3 --priority 1 \
    --compute-environment-order order=1,computeEnvironment=osb-s3 --tags project=omics-storage-bench >/dev/null
fi

# ---------- head node (t3.small, on-demand, ~$0.02/hour) ----------
if [ "$(aws ec2 describe-instances --filters Name=tag:Name,Values=osb-head Name=instance-state-name,Values=pending,running,stopped --query 'length(Reservations)')" = "0" ]; then
  AMI=$(aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 --query Parameter.Value --output text)
  cat > /tmp/osb-head.sh <<'HD'
#!/bin/bash
export HOME=/root
dnf install -y java-17-amazon-corretto-headless git tmux
cd /usr/local/bin && curl -s https://get.nextflow.io | bash && chmod 755 nextflow
HD
  aws ec2 run-instances --image-id "$AMI" --instance-type t3.small \
    --subnet-id "${SUBNETS%%,*}" --security-group-ids "$SG" \
    --iam-instance-profile Name=osb-head \
    --block-device-mappings 'DeviceName=/dev/xvda,Ebs={VolumeSize=30,VolumeType=gp3}' \
    --user-data file:///tmp/osb-head.sh \
    --tag-specifications 'ResourceType=instance,Tags=[{Key=Name,Value=osb-head},{Key=project,Value=omics-storage-bench}]' \
    --query 'Instances[0].InstanceId' --output text
fi

aws batch describe-compute-environments --compute-environments osb-s3 --query 'computeEnvironments[0].[status,state]' --output text
aws batch describe-job-queues --job-queues osb-s3 --query 'jobQueues[0].[status,state]' --output text
echo "Done. Connect to the head node: EC2 console -> Instances -> osb-head -> Connect -> Session Manager."
