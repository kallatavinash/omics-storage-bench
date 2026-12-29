# omics-storage-bench

**How much does the storage layer cost a real genomics pipeline, in hours and in dollars?**

This repo benchmarks [nf-core/sarek](https://nf-co.re/sarek) (germline variant calling) on AWS across storage designs for the Nextflow work directory and task scratch:

| Config | Work dir and scratch | What it represents | Status |
|---|---|---|---|
| `s3` | Amazon S3, staged by the AWS CLI to an EBS volume | The default cloud baseline: copy in and copy out per task | Measured |
| `s3nvme` | Amazon S3, staged by the AWS CLI to instance-local NVMe | Same copy step as `s3`, faster scratch disk | Measured |
| `fusion` | Seqera Fusion over S3, cached on instance-local NVMe | Tasks read and write S3 in place, with no copy step | Measured |
| `fsx` | FSx for Lustre (scratch, linked to S3) | Parallel file system for HPC-style I/O | Planned |
| `efs` | Amazon EFS (NFS) | Managed shared POSIX file system | Planned |

The three measured configs run on AWS Batch. Nextflow's AWS Batch executor needs an S3 work directory, so `fsx` and `efs` are planned on a Slurm cluster instead.

Data: GIAB HG002 (NA24385). Results so far use a ~3x whole-genome subset (first ~31M read pairs of the GIAB 30x PCR-free HiSeq data), with one clean run per config. Replicates and a full 30x genome are planned.

> Status: **v1 in progress** (CPU-only). v2 adds a GPU stage (ESMFold via nf-core/proteinfold).

## Results

> v1 status (Dec 28): one clean run each of `s3`, `s3nvme` and `fusion` on the 3x subset. A concurrency study (several genomes in flight) is under way. Next: replicates, FSx for Lustre and a full 30x genome.

### Comparison across storage designs, 3x subset

**Moving task scratch from EBS to local NVMe cut data-path time by 30%. Fusion with its cache on local NVMe matched that but did not beat it.** (One run per config.)

| Config (run) | Data path (tool + staging) | vs. `s3` | Tool running | S3 staging | Queue wait | CPU-hours | Wall time |
|---|---|---|---|---|---|---|---|
| `s3` (r2) | 10.37 h | baseline | 6.07 h | 4.30 h | 3.80 h | 37.8 | 1 h 43 m |
| `s3nvme` (r4) | 7.25 h | -30% | 5.96 h | 1.30 h | 4.56 h | 37.8 | 1 h 38 m |
| `fusion` (r3) | 7.19 h | -31% | 6.52 h | 0.66 h | 3.25 h | 38.6 | 1 h 24 m |
| `fsx` | planned | | | | | | |
| `efs` | planned | | | | | | |

Tool, staging, queue and data-path hours are summed over the 116 completed tasks, which overlap, so they are larger than wall time.

- **The gain points to the scratch disk, not to Fusion.** `s3nvme` keeps the same S3 copy step as `s3`, and staging still fell from 4.30 h to 1.30 h.
- **Fusion moves the work rather than removing it.** It has the least staging, but the tools run about 0.5 h longer because they now read from S3 while they run. The net result is a tie with plain NVMe.
- **Compute barely changed.** CPU-hours are within about 2% across the three runs.
- **Compare data-path time, not wall time.** With one run per config, wall time also reflects how quickly Spot workers arrived (see the queue column). The 0.06 h gap between `s3nvme` and `fusion` is too small to rank them.

Setup difference to know about: `s3` ran on c6i/m6i/r6i instances with a gp3 EBS volume (6,000 IOPS, 500 MB/s), while `s3nvme` and `fusion` ran on c6id/m6id/r6id, the same families with local NVMe. Cost per run is not reported yet.

Runs left out of the table: `fusion` r1 (its cache was not on the NVMe disk) and `s3nvme` r3 (mixed scratch placement, and resumed partway). Their traces are kept in `results/`.

### S3 baseline, 3x subset (run `s3_wgs3x_r2`, sarek 3.5.1, Spot workers)

| Metric | Value |
|---|---|
| Wall time | 1 h 43 m |
| CPU reserved | 37.8 CPU-hours allocated (39.2 including retried attempts) |
| Task time, submit to finish vs. tool running | 14.2 h vs. 6.1 h |
| Where task time went | 43% tool running, **30% S3 staging**, 27% queue wait |
| Hours: tool / staging / queue | 6.1 / 4.3 / 3.8 |
| Tasks | 116 completed; 3 Spot reclaims, retried successfully |
| Bytes requested by tools (`rchar` / `wchar`) | 269.5 GiB read / 61.1 GiB written |
| Bytes that reached the disk (`read_bytes` / `write_bytes`) | 67.0 GiB read / 33.6 GiB written |
| Bytes read that never touched the disk (page cache and pipes) | ~75% |
| Largest step | HaplotypeCaller: 189 of 364 tool-minutes (52%) |

**What this shows.** Of 14.2 hours of summed task time (tasks overlap, so this is not wall time), only 43% was the tools running. 30% (4.3 h) went to staging, mostly copying each task's inputs from S3 to local disk and its outputs back: about 42 minutes of data movement for every hour of compute. About 90% of that staging was in the two BQSR steps (BaseRecalibrator and ApplyBQSR), which are split into 21 tasks each. Another 27% (3.8 h) was queue wait: Batch launching Spot workers and pulling container images. Inside the tools the work is CPU-bound (HaplotypeCaller dominates, and about 75% of the bytes read came from the page cache or pipes, not the disk). So in the S3 baseline, storage cost shows up in the staging around the tools, not inside them. The comparison above shows how much of it a faster scratch disk removes.

Hours, CPU-hours and wall time come from `results/summary.csv`, generated by `scripts/parse_trace.py`. The I/O and per-step figures come from `results/s3_wgs3x_r2/trace.txt`.

### Accuracy check

Calls from `s3_wgs3x_r2` were compared with the GIAB HG002 truth set, inside its high-confidence regions, using hap.py.

| Type | Recall | Precision | F1 |
|---|---|---|---|
| SNP (PASS) | 0.450 | 0.877 | 0.595 |
| INDEL (PASS) | 0.364 | 0.828 | 0.506 |

Low recall is expected at about 3x mean coverage, where many true variants have too few reads to call. Precision near 88% confirms the pipeline (alignment, BQSR, HaplotypeCaller) produces valid calls. This subset is sized for storage benchmarking, not clinical accuracy.

## What is measured

- **Wall time** of the whole run (first task submitted to last task completed, from the trace).
- **Per-task `realtime` vs `duration`**: `duration` includes scheduling and staging, `realtime` is the process itself. The gap is the cost of staging data in and out.
- **I/O volume** from `rchar`, `wchar`, `read_bytes` and `write_bytes` in the Nextflow trace.
- **Cost** (not reported yet) from AWS Cost Explorer, filtered by the `project=omics-storage-bench` and `config=<name>` tags.

Limits: Nextflow traces do not directly measure time a task spends blocked on I/O. The analysis reports what the trace can support and says where it infers.

## Reproduce

1. Set up AWS (see [infra/README.md](infra/README.md)): budget alerts, S3 bucket, Batch compute environments and job queues.
2. Copy `conf/site.config.example` to `conf/site.config` and fill in your bucket, queues and file system paths.
3. Run one config: `scripts/run.sh s3 wgs3x 1`
4. Summarize: `python3 scripts/parse_trace.py results/ > results/summary.csv`

## Repo layout

```
conf/
  base.config            trace, report and timeline settings shared by all runs
  storage/<config>.config  work dir and mounts for each storage design
  site.config.example    your account-specific values (copy to site.config)
infra/                   AWS setup notes and scripts
samplesheets/            sarek input sheets (3x subset, full 30x genome)
scripts/                 run wrapper and trace parser
results/                 trace/report output per run (large files are gitignored)
docs/                    methodology notes
```
