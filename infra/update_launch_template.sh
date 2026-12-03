#!/usr/bin/env bash
# Push the current worker user data and volume settings from setup_batch.sh as a new launch
# template version, then point the osb-s3 compute environment at it. Run in CloudShell when
# no Batch jobs are running (instances pick up the new version as they are replaced).
set -euo pipefail
export AWS_DEFAULT_REGION=${AWS_DEFAULT_REGION:-us-east-2}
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
LT_DATA="{\"BlockDeviceMappings\":[{\"DeviceName\":\"/dev/xvda\",\"Ebs\":{\"VolumeSize\":500,\"VolumeType\":\"gp3\",\"Iops\":6000,\"Throughput\":500,\"DeleteOnTermination\":true}}],\"UserData\":\"$UD64\"}"
V=$(aws ec2 create-launch-template-version --launch-template-name osb-s3 --source-version '$Latest' \
      --launch-template-data "$LT_DATA" --query 'LaunchTemplateVersion.VersionNumber' --output text)
aws ec2 modify-launch-template --launch-template-name osb-s3 --default-version "$V" >/dev/null
aws batch update-compute-environment --compute-environment osb-s3 \
  --compute-resources "{\"launchTemplate\":{\"launchTemplateName\":\"osb-s3\",\"version\":\"$V\"}}" >/dev/null
echo "Launch template osb-s3 is now version $V; compute environment updated."
for i in $(seq 1 30); do
  ST=$(aws batch describe-compute-environments --compute-environments osb-s3 --query 'computeEnvironments[0].status' --output text)
  [ "$ST" = "VALID" ] && { echo "Compute environment VALID."; exit 0; }
  sleep 10
done
echo "Compute environment status: $ST"
