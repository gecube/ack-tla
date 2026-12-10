# Sourced by the scenario scripts. kind cluster "ack-tla" (out/kubeconfig),
# moto on :5000, proxy.py on :15001, the controller run locally against both.
R=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export KUBECONFIG=$R/out/kubeconfig
export AWS_ACCESS_KEY_ID=testing AWS_SECRET_ACCESS_KEY=testing AWS_REGION=us-east-1 AWS_PAGER=
MOTO=http://127.0.0.1:5000
PROXY=http://127.0.0.1:15001
RULES=$R/out/rules.json
BIN=${BIN:-$R/bin/iam-controller-rt-24a9ee0}

say() { printf '\n== %s %s\n' "$(date +%T)" "$*"; }
rules() { printf '%s\n' "$1" > "$RULES"; }

# AWS state, straight from moto (not through the proxy).
role() {
  aws --endpoint-url $MOTO iam get-role --role-name "$1" \
    --query 'Role.{Arn:Arn,Description:Description,MaxSessionDuration:MaxSessionDuration,Tags:Tags}' \
    --output json 2>&1 | tr -s ' \n' ' '
  echo
}
roles() { aws --endpoint-url $MOTO iam list-roles --query 'Roles[].RoleName' --output text; }

cr() { # NS NAME: finalizers, ARN, conditions
  kubectl -n "$1" get role.iam.services.k8s.aws "$2" -o json 2>/dev/null | python3 -c '
import json,sys
o=json.load(sys.stdin)
print("finalizers=%s arn=%s" % (o["metadata"].get("finalizers"), o.get("status",{}).get("ackResourceMetadata",{}).get("arn")))
for c in o.get("status",{}).get("conditions",[]):
    print("  %s=%s %s" % (c["type"], c["status"], (c.get("message") or "")[:160]))
' || echo "  (no CR)"
}

role_cr() { # NS NAME DESCRIPTION MAXSESSION
  kubectl create ns "$1" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  kubectl apply -f - <<EOF
apiVersion: iam.services.k8s.aws/v1alpha1
kind: Role
metadata: {name: $2, namespace: $1}
spec:
  name: $2
  description: "$3"
  maxSessionDuration: $4
  assumeRolePolicyDocument: '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"ec2.amazonaws.com"},"Action":"sts:AssumeRole"}]}'
  tags: [{key: owner, value: "$1"}]
EOF
}

# Wait up to $2 seconds for a shell condition $1.
until_ok() {
  local t=0
  until eval "$1" >/dev/null 2>&1; do
    sleep 1; t=$((t+1))
    [ $t -ge "${2:-60}" ] && { echo "  timeout: $1"; return 1; }
  done
}

start_controller() { # LOG
  "$BIN" --aws-region us-east-1 --aws-endpoint-url $PROXY --aws-identity-endpoint-url $PROXY \
    --allow-unsafe-aws-endpoint-urls --reconcile-resources ${RECONCILE:-Role,User} ${FEATURE_GATES:+--feature-gates=$FEATURE_GATES} --log-level debug \
    --enable-development-logging \
    --metrics-addr 127.0.0.1:${PORT_BASE:-18080} --healthz-addr 127.0.0.1:$((${PORT_BASE:-18080} + 1)) \
    --webhook-server-addr 127.0.0.1:$((${PORT_BASE:-18080} + 2)) > "$1" 2>&1 &
  echo $! > ${PIDFILE:-$R/out/controller.pid}
  until_ok "grep -q 'Starting workers' '$1'" 60 && echo "  controller up: $(basename $BIN)"
}
stop_controller() { kill "$(cat $R/out/controller.pid)" 2>/dev/null; sleep 2; }
