#!/usr/bin/env bash
# Queue for the full 30x run: a copy of osb-nvme limited to sizes with 950 GB or more of local NVMe.
# Uses the osb-nvme launch template's default version. Run in CloudShell. Nothing bills while idle.
set -euo pipefail
export AWS_DEFAULT_REGION=us-east-2
NAME=osb-nvme30
V=$(aws ec2 describe-launch-templates --launch-template-names osb-nvme --query 'LaunchTemplates[0].DefaultVersionNumber' --output text)
if [ "$(aws batch describe-compute-environments --compute-environments $NAME --query 'length(computeEnvironments)')" = 0 ]; then
  aws batch describe-compute-environments --compute-environments osb-nvme --query 'computeEnvironments[0].computeResources' \
  | jq --arg v "$V" '{type, allocationStrategy, minvCpus: 0, maxvCpus: 256, subnets, securityGroupIds, instanceRole, tags,
      instanceTypes: [("c6id","m6id","r6id") + "." + ("4xlarge","8xlarge","12xlarge")],
      launchTemplate: {launchTemplateName: "osb-nvme", version: $v}}' > /tmp/$NAME.json
  aws batch create-compute-environment --compute-environment-name $NAME --type MANAGED \
    --tags project=omics-storage-bench,config=nvme30 --compute-resources file:///tmp/$NAME.json >/dev/null
fi
for i in $(seq 1 30); do
  ST=$(aws batch describe-compute-environments --compute-environments $NAME --query 'computeEnvironments[0].status' --output text)
  [ "$ST" = VALID ] && break; [ "$ST" = INVALID ] && break; sleep 10
done
[ "$ST" = VALID ] || { aws batch describe-compute-environments --compute-environments $NAME --query 'computeEnvironments[0].statusReason'; exit 1; }
[ "$(aws batch describe-job-queues --job-queues $NAME --query 'length(jobQueues)')" != 0 ] || \
  aws batch create-job-queue --job-queue-name $NAME --priority 1 --compute-environment-order order=1,computeEnvironment=$NAME \
    --tags project=omics-storage-bench,config=nvme30 >/dev/null
sleep 5; aws batch describe-job-queues --job-queues $NAME --query 'jobQueues[0].[status,state]' --output text
