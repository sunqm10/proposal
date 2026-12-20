#!/usr/bin/env bash
# Decision D1: the UDS control. Stock gRPC-Go v1.86.0 (module proxy, checksummed)
# vs the measured tree, equal arm, ABAB, full timing. About 45 minutes.
# Run from /srv/g3/grpc-go (04-run-all.sh does this). Output: /srv/g3/udsctl.jsonl
set -euo pipefail
. "$HOME/g3-env.sh"
cd benchmark/shmsccmp/udsctl
GOTOOLCHAIN=go1.27.4 go build -o /srv/g3/udsctl-stock .
GOTOOLCHAIN=go1.27.4 go build -modfile=go.tree.mod -o /srv/g3/udsctl-tree .
: > /srv/g3/udsctl.jsonl
for w in unary streaming; do for p in 1 65536 262144 1048576; do for c in 1 10; do
  for b in stock tree stock tree; do
    /srv/g3/udsctl-$b -role=run -arm=equal -workload=$w -payload=$p -concurrency=$c \
      -warmup=10 -duration=30 >> /srv/g3/udsctl.jsonl
  done
done; done; done
