# gRFC G3 final run on the Linux VM

Not part of any repository, so it does not move the frozen SHAs.

## Frozen revisions

| | transport | bench (checked out on the VM) |
|---|---|---|
| Go, `sunqm10/grpc-go-shmem`, base gRPC-Go v1.86.0 | `feat/shm-v1.86` cb84bd77c | `bench/shm-v1.86-grfc-g3` 35a5c361c |
| .NET, `sunqm10/grpc-dotnet-shm`, base PR #22 08954dc1 | `fix/shm-flow-control` 7aa88eb2 | `bench/grfc-g3` 81ecf964 |

Both forks are public: the VM needs no GitHub credentials. Toolchains: Go
1.27.4 (tarball), .NET SDK 10.0.405 = runtime 10.0.16 (dotnet-install.sh).

## VM

A dedicated Azure Standard_D16as_v5 (AMD EPYC 7763, 8 cores / 16 threads, 64
GiB), Ubuntu 24.04 LTS x86-64, 64-128 GB OS disk. Nothing else runs on it: no
IDE remote session, no agents; plain ssh and tmux. The scripts refuse WSL.

## Steps

Copy this directory to `~/g3-linux-run` on the VM, then:

| # | Command | Time |
|---|---|---|
| 1 | `bash ~/g3-linux-run/01-prepare-vm.sh`, then log out and back in | ~15 min |
| 2 | `bash ~/g3-linux-run/02-preflight.sh` must print `PREFLIGHT OK` | 1 min |
| 3 | `tmux new -s gate 'bash ~/g3-linux-run/03-gate.sh 2>&1 \| tee -a ~/g3-out/gate.log'` | ~1.5-2.5 h |
| 4 | `tmux new -s g3 'bash ~/g3-linux-run/04-run-all.sh 2>&1 \| tee -a ~/g3-out/run-all.log'` | ~97 h |

Step 3 clones both repositories at the frozen SHAs, pre-restores the .NET
test and benchmark projects (`-p:NuGetAudit=false`), runs both test suites
(Go `-race` and heavy; .NET 493 tests) and every preset's `--smoke`, and
verifies every smoke `results.json` (`wake.observed == configured`, `0 skipped`,
`ring_lag_bytes == 0`).

Step 4 runs, one at a time, in this order (hours are Windows-preview
estimates; the pre-flight timings on the VM are better), and verifies every
preset's `results.json` (`complete == true`, frozen `commit`, non-empty runs;
64 rows / 0 errors for `udsctl`) before writing `.done-<name>`:

| Preset | Hours | |
|---|---|---|
| Go stock-v1.86.0 UDS control (`go-udsctl.sh`) | ~0.8 | decision D1 |
| Go default | ~20.4 | minimal citable set |
| .NET default (eventfd) | ~23 | minimal citable set |
| Go frame16k / .NET frame16k | ~9.8 / ~11 | |
| Go spin / .NET spin | ~12 / ~13 | |
| .NET futex (c1-c100) | ~7 | |

It is resumable: after any interruption, re-run the same command. Never commit
on the VM. Copy the results off after each preset if you want a safety copy:
`~/g3-out`, `/srv/g3/udsctl.jsonl`,
`/srv/g3/grpc-go/benchmark/shmsccmp/out/g3/linux/`,
`/srv/g3/grpc-dotnet-shm/benchmark-shm/out/g3/linux/`.

If a run stops on leftover segment files, check nothing is running and use
`bash ~/g3-linux-run/clean-shm.sh`.
