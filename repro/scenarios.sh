#!/usr/bin/env bash
# Runs the model's counterexamples against iam-controller (Role, class
# "name") on kind + moto, with proxy.py injecting the faults.
#
#   ./scenarios.sh SCENARIO...  (control takeover-foreign takeover-cr lag user-lag lost)
#   LAG=2 ./scenarios.sh lag    (seconds a new resource stays invisible)
#   BIN=bin/iam-controller-v1.13.1 ./scenarios.sh ...
set -u
source "$(dirname "$0")/env.sh"

TRUST_EC2='{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"ec2.amazonaws.com"},"Action":"sts:AssumeRole"}]}'
TRUST_LAMBDA='{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"lambda.amazonaws.com"},"Action":"sts:AssumeRole"}]}'

foreign_role() { # NAME: a role made outside ACK
  aws --endpoint-url $MOTO iam create-role --role-name "$1" --description "made outside ACK" \
    --max-session-duration 3600 --assume-role-policy-document "$TRUST_LAMBDA" \
    --tags Key=owner,Value=someone-else >/dev/null
}

trust() { aws --endpoint-url $MOTO iam get-role --role-name "$1" \
  --query 'Role.AssumeRolePolicyDocument.Statement[0].Principal.Service' --output text 2>&1; }

clean() { # NAME NS...
  local n=$1; shift
  for ns in "$@"; do
    kubectl -n "$ns" patch role.iam.services.k8s.aws "$n" --type=merge -p '{"metadata":{"finalizers":null}}' >/dev/null 2>&1
    kubectl delete ns "$ns" --ignore-not-found --wait=true >/dev/null 2>&1
  done
  aws --endpoint-url $MOTO iam delete-role --role-name "$n" >/dev/null 2>&1
  rules '{}'
}

begin() { # SCENARIO
  LOG=$R/out/$1-$(basename "$BIN").log
  MARK=$(wc -l < $R/out/proxy.log)
  start_controller "$LOG"
}

end() { # NAME
  say "AWS calls for $1 (proxy log)"
  tail -n +$((MARK+1)) $R/out/proxy.log | grep -E " $1 " | uniq -c
  stop_controller
}

control() {
  local n=tla-control
  clean $n tla-a
  begin control
  say "role $n exists before the CR (#3149 control case)"
  foreign_role $n; role $n
  say "CR tla-a/$n without adoption annotations"
  role_cr tla-a $n "from CR tla-a" 7200
  sleep 15
  cr tla-a $n; role $n
  say "delete the CR"
  kubectl -n tla-a delete role.iam.services.k8s.aws $n --wait=true --timeout=60s
  role $n
  end $n
  clean $n tla-a
}

takeover_foreign() {
  local n=tla-takeover
  clean $n tla-a
  begin takeover-foreign
  say "every CreateRole for $n fails with a connection reset (not an AWS API error)"
  rules "{\"drop\":[{\"action\":\"CreateRole\",\"match\":\"RoleName=$n\"}]}"
  role_cr tla-a $n "from CR tla-a" 7200
  sleep 10
  cr tla-a $n; role $n
  say "someone creates role $n outside ACK"
  foreign_role $n; role $n; echo "  trust: $(trust $n)"
  say "next reconciles of tla-a/$n"
  until_ok "role $n | grep -q 'from CR tla-a'" 180
  sleep 5
  cr tla-a $n; role $n; echo "  trust: $(trust $n)"
  say "delete CR tla-a/$n"
  kubectl -n tla-a delete role.iam.services.k8s.aws $n --wait=true --timeout=60s
  role $n
  end $n
  clean $n tla-a
}

takeover_cr() {
  local n=tla-twin
  clean $n tla-a tla-b
  begin takeover-cr
  say "CreateRole for $n from namespace tla-a fails with a connection reset"
  rules "{\"drop\":[{\"action\":\"CreateRole\",\"match\":\"Value=tla-a\"}]}"
  role_cr tla-a $n "from CR tla-a" 7200
  sleep 10
  cr tla-a $n; role $n
  say "CR tla-b/$n with the same role name"
  role_cr tla-b $n "from CR tla-b" 3600
  until_ok "role $n | grep -q Arn" 60
  sleep 20
  echo "tla-a:"; cr tla-a $n; echo "tla-b:"; cr tla-b $n; role $n
  say "delete CR tla-a/$n"
  kubectl -n tla-a delete role.iam.services.k8s.aws $n --wait=true --timeout=60s
  role $n
  sleep 10
  echo "tla-b:"; cr tla-b $n; role $n
  end $n
  clean $n tla-a tla-b
}

lag() {
  local n=tla-lag lag=${LAG:-30}
  clean $n tla-a
  begin lag-$lag
  say "GetRole does not see $n for $lag s after CreateRole; no other fault"
  rules "{\"hide\":{\"action\":\"CreateRole\",\"read\":\"GetRole\",\"key\":\"RoleName\",\"seconds\":$lag}}"
  role_cr tla-a $n "from CR tla-a" 7200
  sleep $((lag + 15))
  cr tla-a $n; role $n
  say "delete CR tla-a/$n"
  kubectl -n tla-a delete role.iam.services.k8s.aws $n --wait=true --timeout=60s
  role $n
  end $n
  clean $n tla-a
}

user_lag() { # LAG seconds (default 5): an iam User, whose Create has no requeue
  local n=tla-user-lag lag=${LAG:-5}
  kubectl -n tla-a patch user.iam.services.k8s.aws $n --type=merge -p '{"metadata":{"finalizers":null}}' >/dev/null 2>&1
  clean $n tla-a
  aws --endpoint-url $MOTO iam delete-user --user-name $n >/dev/null 2>&1
  begin user-lag-$lag
  say "GetUser does not see $n for $lag s after CreateUser; no other fault"
  rules "{\"hide\":{\"action\":\"CreateUser\",\"read\":\"GetUser\",\"key\":\"UserName\",\"seconds\":$lag}}"
  kubectl create ns tla-a --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  kubectl apply -f - <<EOF2
apiVersion: iam.services.k8s.aws/v1alpha1
kind: User
metadata: {name: $n, namespace: tla-a}
spec: {name: $n, tags: [{key: owner, value: tla-a}]}
EOF2
  sleep $((lag + 15))
  kubectl -n tla-a get user.iam.services.k8s.aws $n -o jsonpath='finalizers={.metadata.finalizers}{"\n"}{range .status.conditions[*]}  {.type}={.status} {.message}{"\n"}{end}'
  aws --endpoint-url $MOTO iam get-user --user-name $n --query User.Arn --output text 2>&1
  say "delete CR tla-a/$n"
  kubectl -n tla-a delete user.iam.services.k8s.aws $n --wait=true --timeout=60s
  aws --endpoint-url $MOTO iam get-user --user-name $n --query User.Arn --output text 2>&1
  end $n
  aws --endpoint-url $MOTO iam delete-user --user-name $n >/dev/null 2>&1
  clean $n tla-a
}

lost() {
  local n=tla-lost
  clean $n tla-a
  begin lost
  say "the response to the first CreateRole for $n is lost (the role is created)"
  rules "{\"lose\":[{\"action\":\"CreateRole\",\"match\":\"RoleName=$n\",\"times\":1}]}"
  role_cr tla-a $n "from CR tla-a" 7200
  sleep 20
  cr tla-a $n; role $n
  say "delete CR tla-a/$n"
  kubectl -n tla-a delete role.iam.services.k8s.aws $n --wait=true --timeout=60s
  role $n
  end $n
  clean $n tla-a
}

for s in "$@"; do "${s//-/_}"; done
