# How a run flows (S3 baseline)

```
You (browser) ──SSM──> head node (t3.small, osb-head)
                         │  runs Nextflow: reads the sarek pipeline, decides which tasks are ready
                         │  submits each task as an AWS Batch job ─────────────┐
                         ▼                                                     ▼
                   S3 bucket  <──────── stage in / stage out ──────── Batch workers (spot c6i/m6i/r6i)
                   inputs/      FASTQs                                  each task = one Docker container
                   igenomes/    reference                               scratch on 500 GB local EBS disk
                   work/s3/     per-task work dirs (intermediates)       scale 0 → 256 vCPUs → 0
                   outputs/     final VCFs, reports
```

1. **Head node** runs Nextflow only. It does no genomics work. It reads the sarek pipeline definition,
   works out which tasks can run now (FASTQC, alignment chunks, duplicate marking, BQSR, HaplotypeCaller
   per genome region...), and submits each one to the `osb-s3` Batch job queue.
2. **AWS Batch** sees jobs waiting and asks EC2 for spot instances from the `osb-s3` compute environment.
   It packs jobs onto instances by CPU and memory, and terminates instances when the queue empties.
3. **Each task** runs in its own container on a worker. In the S3 baseline, the task first copies its
   inputs from S3 to local disk (stage in), runs the tool, then copies outputs back to S3 (stage out).
   That copy-in/copy-out is exactly the storage cost this benchmark measures.
4. **Nextflow records** submit/start/complete times, CPU, memory and bytes read/written for every task in
   the trace file. `scripts/parse_trace.py` turns that into the results table.

The other storage configs change only step 3: EFS and FSx for Lustre give every task a shared POSIX
work directory (no copy), and Fusion presents S3 as a file system with a local NVMe cache.
