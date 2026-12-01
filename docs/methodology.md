# Methodology notes

- Same pipeline version, reference, parameters and instance families for every config; only the work-dir storage changes.
- Replicates: 3 per config on the 3x subset, 1 per config on the full 30x genome.
- Report median and range across replicates, not single runs.
- Spot interruptions are logged and the affected run is repeated, not averaged in.
- Fusion licensing: check Seqera's current terms for Fusion use outside Seqera Platform before running the `fusion` config, and state the terms used in the README.
- What the trace cannot show: time blocked on I/O inside a process. `duration - realtime` captures staging overhead only.
