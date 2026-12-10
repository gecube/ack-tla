#!/usr/bin/env bash
# Sets up what scenarios.sh runs against, or tears it down (./setup.sh down).
#   IAM=~/src/aws-controllers-k8s/iam-controller  RUNTIME=~/src/aws-controllers-k8s/runtime
# The scenarios start and stop the controller themselves.
set -eu
cd "$(dirname "$0")"
IAM=${IAM:-$HOME/src/aws-controllers-k8s/iam-controller}
RUNTIME=${RUNTIME:-$HOME/src/aws-controllers-k8s/runtime}
mkdir -p out bin

if [ "${1:-}" = down ]; then
  kind delete cluster --name ack-tla
  pkill -f 'proxy.py 15001' || true
  pkill -f 'moto_server -H 127.0.0.1 -p 5000' || true
  exit
fi

# iam-controller as released, and with runtime replaced by the local clone.
(cd "$IAM" && go build -o "$OLDPWD/bin/iam-controller-$(git describe --tags)" ./cmd/controller)
M=$PWD/out/rt.mod
cp "$IAM/go.mod" "$M"; cp "$IAM/go.sum" "${M%.mod}.sum"
go mod edit -modfile="$M" -replace github.com/aws-controllers-k8s/runtime="$RUNTIME"
(cd "$IAM" && go build -modfile="$M" -mod=mod \
  -o "$OLDPWD/bin/iam-controller-rt-$(git -C "$RUNTIME" rev-parse --short HEAD)" ./cmd/controller)

kind get clusters | grep -qx ack-tla ||
  kind create cluster --name ack-tla --kubeconfig out/kubeconfig --wait 90s
KUBECONFIG=out/kubeconfig kubectl apply -k "$IAM/config/crd"

nohup uvx --from 'moto[server]==5.2.6' moto_server -H 127.0.0.1 -p 5000 > out/moto.log 2>&1 &
echo '{}' > out/rules.json
# 15001, not 5001: OrbStack listens there on macOS.
nohup python3 proxy.py 15001 http://127.0.0.1:5000 out/rules.json > out/proxy.log 2>&1 &
ls bin
