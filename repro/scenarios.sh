#!/usr/bin/env bash
# Runs the model's counterexamples against iam-controller (Role, class
# "name") on kind + moto, with proxy.py injecting the faults.
#
#   ./scenarios.sh SCENARIO...  (control takeover-foreign takeover-cr lag user-lag lost
#                                eks-ref-control eks-ref-updating eks-ref-retain eks-ref-together
#                                eks-ref-cluster-first eks-ref-teardown-updating
#                                eks-recreate-plain eks-recreate-adopt
#                                eks-recreate-rename eks-recreate-rename-adopt
#                                fieldexport-cross lambda-version-control lambda-version-lost)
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


# eks: a Nodegroup that names its cluster through clusterRef. On delete the
# runtime ignores a reference it cannot resolve (reconciler.go:606), and
# Nodegroup's ReadOne needs the cluster name.
EKS_BIN=${EKS_BIN:-$R/bin/eks-controller-rt-24a9ee0}

# Fields EKS returns and moto 5.2.6 does not. Without them the Cluster's
# late initialization never completes and the CR never becomes Synced.
EKS_FIELDS='{"action":"GET /clusters/tla-cluster","merge":{"cluster":{"deletionProtection":false,"controlPlaneScalingConfig":{"tier":"standard"},"resourcesVpcConfig":{"controlPlaneEgressMode":"AWS_MANAGED"}}}}'

eks_apply() { # CLUSTER_ANNOTATIONS
  kubectl create ns tla-a --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  kubectl apply -f - <<EOF2
apiVersion: eks.services.k8s.aws/v1alpha1
kind: Cluster
metadata: {name: tla-cluster, namespace: tla-a, annotations: {$1}}
spec:
  name: tla-cluster
  roleARN: arn:aws:iam::123456789012:role/tla-eks
  resourcesVPCConfig: {subnetIDs: [subnet-0a, subnet-0b]}
---
apiVersion: eks.services.k8s.aws/v1alpha1
kind: Nodegroup
metadata: {name: tla-ng, namespace: tla-a}
spec:
  name: tla-ng
  clusterRef: {from: {name: tla-cluster}}
  nodeRole: arn:aws:iam::123456789012:role/tla-node
  subnets: [subnet-0a]
  scalingConfig: {minSize: 1, maxSize: 3, desiredSize: 2}
EOF2
}

eks_state() {
  kubectl -n tla-a get clusters.eks.services.k8s.aws,nodegroups.eks.services.k8s.aws \
    -o custom-columns='KIND:.kind,NAME:.metadata.name,FINALIZERS:.metadata.finalizers,SYNCED:.status.conditions[?(@.type=="ACK.ResourceSynced")].status,REFS:.status.conditions[?(@.type=="ACK.ReferencesResolved")].status,AWS_STATUS:.status.status,SAVED_REFS:.metadata.annotations.services\.k8s\.aws/resolved-references' 2>&1
  echo "  AWS nodegroups of tla-cluster: $(aws --endpoint-url $MOTO eks list-nodegroups --cluster-name tla-cluster --query nodegroups --output text 2>&1 | head -1)"
}

eks_clean() {
  for k in nodegroups clusters; do
    for o in $(kubectl -n tla-a get $k.eks.services.k8s.aws -o name 2>/dev/null); do
      kubectl -n tla-a patch $o --type=merge -p '{"metadata":{"finalizers":null}}' >/dev/null 2>&1
    done
  done
  kubectl delete ns tla-a --ignore-not-found --wait=true >/dev/null 2>&1
  aws --endpoint-url $MOTO eks delete-nodegroup --cluster-name tla-cluster --nodegroup-name tla-ng >/dev/null 2>&1
  aws --endpoint-url $MOTO eks delete-cluster --name tla-cluster >/dev/null 2>&1
  rules '{}'
}

eks_ref() { # MODE: control | updating | retain | together | cluster-first | teardown-updating
  local BIN=$EKS_BIN RECONCILE=Cluster,Nodegroup mode=$1
  eks_clean
  begin eks-ref-$mode
  rules "{\"rewrite\":[$EKS_FIELDS]}"
  say "Cluster tla-cluster, and Nodegroup tla-ng with clusterRef to it"
  if [ $mode = retain ]; then eks_apply 'services.k8s.aws/deletion-policy: retain'; else eks_apply ''; fi
  until_ok "kubectl -n tla-a get nodegroups.eks.services.k8s.aws tla-ng -o jsonpath='{.status.conditions[?(@.type==\"ACK.ResourceSynced\")].status}' | grep -q True" 120
  eks_state
  case $mode in
  updating)
    say "DescribeCluster reports UPDATING, as during a version upgrade; a spec change starts a reconcile"
    rules "{\"rewrite\":[$EKS_FIELDS,{\"action\":\"GET /clusters/tla-cluster\",\"merge\":{\"cluster\":{\"status\":\"UPDATING\"}}}]}"
    kubectl -n tla-a patch clusters.eks.services.k8s.aws tla-cluster --type=merge -p '{"spec":{"tags":{"tla":"1"}}}' >/dev/null
    until_ok "kubectl -n tla-a get clusters.eks.services.k8s.aws tla-cluster -o jsonpath='{.status.conditions[?(@.type==\"ACK.ResourceSynced\")].status}' | grep -q False" 60
    eks_state
    say "delete the Nodegroup CR while the cluster is UPDATING"
    kubectl -n tla-a delete nodegroups.eks.services.k8s.aws tla-ng --wait=false
    sleep 10
    eks_state
    kubectl -n tla-a get nodegroups.eks.services.k8s.aws tla-ng -o jsonpath='{range .status.conditions[*]}  {.type}={.status} {.message} {.reason}{"\n"}{end}' 2>/dev/null
    say "the update ends: DescribeCluster reports ACTIVE again"
    rules "{\"rewrite\":[$EKS_FIELDS]}"
    until_ok "! kubectl -n tla-a get nodegroups.eks.services.k8s.aws tla-ng" 180
    eks_state
    say "AWS calls for the nodegroup (proxy log)"
    tail -n +$((MARK+1)) $R/out/proxy.log | grep -E 'tla-ng' | uniq -c | tail -12
    stop_controller
    eks_clean
    return ;;
  teardown-updating)
    say "DescribeCluster reports UPDATING; a spec change starts a reconcile"
    rules "{\"rewrite\":[$EKS_FIELDS,{\"action\":\"GET /clusters/tla-cluster\",\"merge\":{\"cluster\":{\"status\":\"UPDATING\"}}}]}"
    kubectl -n tla-a patch clusters.eks.services.k8s.aws tla-cluster --type=merge -p '{"spec":{"tags":{"tla":"1"}}}' >/dev/null
    until_ok "kubectl -n tla-a get clusters.eks.services.k8s.aws tla-cluster -o jsonpath='{.status.conditions[?(@.type==\"ACK.ResourceSynced\")].status}' | grep -q False" 60
    say "delete both CRs during the update (a teardown); then the update ends"
    kubectl -n tla-a delete nodegroups.eks.services.k8s.aws,clusters.eks.services.k8s.aws --all --wait=false
    sleep 5
    rules "{\"rewrite\":[$EKS_FIELDS]}"
    sleep 60
    eks_state
    for k in clusters nodegroups; do kubectl -n tla-a get $k.eks.services.k8s.aws -o jsonpath='{range .items[*]}{.kind}:{range .status.conditions[*]} {.type}={.status} {.message} {.reason};{end}{"\n"}{end}' 2>/dev/null; done
    echo "  AWS cluster: $(aws --endpoint-url $MOTO eks describe-cluster --name tla-cluster --query cluster.status --output text 2>&1 | head -1)"
    say "AWS calls (proxy log, GET of the cluster left out)"
    tail -n +$((MARK+1)) $R/out/proxy.log | grep -E 'tla-ng|clusters/tla-cluster( |$)' | grep -v 'GET /clusters/tla-cluster  200$' | uniq -c | tail -12
    stop_controller
    eks_clean
    return ;;
  cluster-first)
    say "delete the Cluster CR first; its delete waits while the cluster has nodegroups"
    kubectl -n tla-a delete clusters.eks.services.k8s.aws tla-cluster --wait=false
    sleep 8
    eks_state
    kubectl -n tla-a get clusters.eks.services.k8s.aws tla-cluster -o jsonpath='{range .status.conditions[*]}  {.type}={.status} {.message}{"\n"}{end}'
    ;;
  together)
    say "delete both CRs at once, as a namespace deletion or a GitOps prune does"
    kubectl -n tla-a delete nodegroups.eks.services.k8s.aws,clusters.eks.services.k8s.aws --all --wait=false
    sleep 30
    eks_state
    echo "  AWS cluster: $(aws --endpoint-url $MOTO eks describe-cluster --name tla-cluster --query cluster.status --output text 2>&1 | head -1)"
    say "AWS calls (proxy log)"
    tail -n +$((MARK+1)) $R/out/proxy.log | grep -E 'tla-ng|clusters/tla-cluster( |$)' | uniq -c | tail -25
    stop_controller
    eks_clean
    return ;;
  retain)
    say "delete the Cluster CR (deletion policy retain: the cluster stays in AWS)"
    kubectl -n tla-a delete clusters.eks.services.k8s.aws tla-cluster --wait=true --timeout=60s
    eks_state ;;
  esac
  say "delete the Nodegroup CR"
  kubectl -n tla-a delete nodegroups.eks.services.k8s.aws tla-ng --wait=true --timeout=60s
  sleep 3
  eks_state
  say "AWS calls for the nodegroup and the cluster (proxy log)"
  tail -n +$((MARK+1)) $R/out/proxy.log | grep -E 'tla-ng|clusters/tla-cluster( |$)' | grep -v '^.* GET /clusters/tla-cluster 200$' | uniq -c | tail -25
  stop_controller
  eks_clean
}
eks_ref_control() { eks_ref control; }
eks_ref_updating() { eks_ref updating; }
eks_ref_retain() { eks_ref retain; }
eks_ref_together() { eks_ref together; }
eks_ref_cluster_first() { eks_ref cluster-first; }
eks_ref_teardown_updating() { eks_ref teardown-updating; }


# An asynchronous delete: EKS keeps a deleted nodegroup in DELETING for
# minutes, and the controller removes the finalizer as soon as AWS accepts
# DeleteNodegroup. The proxy keeps the nodegroup readable as DELETING, and
# refuses CreateNodegroup with ResourceInUseException, for GHOST seconds.
GHOST=${GHOST:-60}
ghost_rules() {
  rules "{\"rewrite\":[$EKS_FIELDS],\"ghost\":{\"delete\":\"DELETE /clusters/tla-cluster/node-groups/tla-ng\",\"read\":\"GET /clusters/tla-cluster/node-groups/tla-ng\",\"create\":\"POST /clusters/tla-cluster/node-groups\",\"match\":\"\\\"tla-ng\\\"\",\"seconds\":$GHOST,\"merge\":{\"nodegroup\":{\"status\":\"DELETING\"}},\"create_status\":409,\"create_body\":{\"__type\":\"ResourceInUseException\",\"message\":\"NodeGroup already exists with name tla-ng and cluster name tla-cluster\"}}}"
}

ng_apply() { # ANNOTATIONS [CR_NAME]
  kubectl apply -f - <<EOF2
apiVersion: eks.services.k8s.aws/v1alpha1
kind: Nodegroup
metadata: {name: ${2:-tla-ng}, namespace: tla-a, annotations: {$1}}
spec:
  name: tla-ng
  clusterRef: {from: {name: tla-cluster}}
  nodeRole: arn:aws:iam::123456789012:role/tla-node
  subnets: [subnet-0a]
  scalingConfig: {minSize: 1, maxSize: 3, desiredSize: 2}
EOF2
}

ng_conditions() { # [CR_NAME]
  kubectl -n tla-a get nodegroups.eks.services.k8s.aws ${1:-tla-ng} -o jsonpath='  finalizers={.metadata.finalizers} adopted={.metadata.annotations.services\.k8s\.aws/adopted}{"\n"}{range .status.conditions[*]}  {.type}={.status} {.message}{"\n"}{end}' 2>&1
}

eks_recreate() { # MODE: plain | adopt | rename | rename-adopt
  local BIN=$EKS_BIN RECONCILE=Cluster,Nodegroup FEATURE_GATES=ResourceAdoption=true mode=$1
  local ann='' cr=tla-ng
  case $mode in *adopt) ann='services.k8s.aws/adoption-policy: adopt-or-create' ;; esac
  case $mode in rename*) cr=tla-ng-renamed ;; esac
  eks_clean
  begin eks-recreate-$mode
  ghost_rules
  say "Cluster tla-cluster and Nodegroup tla-ng"
  eks_apply ''
  until_ok "kubectl -n tla-a get nodegroups.eks.services.k8s.aws tla-ng -o jsonpath='{.status.conditions[?(@.type==\"ACK.ResourceSynced\")].status}' | grep -q True" 120
  eks_state
  case $mode in
  rename*)
    say "rename: apply CR $cr with the same nodegroup name ($ann), then delete CR tla-ng"
    ng_apply "$ann" $cr
    sleep 5
    ng_conditions $cr
    kubectl -n tla-a delete nodegroups.eks.services.k8s.aws tla-ng --wait=true --timeout=60s ;;
  *)
    say "delete the Nodegroup CR; EKS keeps the nodegroup DELETING for $GHOST s"
    kubectl -n tla-a delete nodegroups.eks.services.k8s.aws tla-ng --wait=true --timeout=60s
    say "apply it again right away ($mode)"
    ng_apply "$ann" ;;
  esac
  sleep 15
  ng_conditions $cr
  say "EKS deletes the old nodegroup $GHOST s after DeleteNodegroup; wait $((GHOST + 90)) s"
  sleep $((GHOST + 90))
  ng_conditions $cr
  eks_state
  say "AWS calls for the nodegroup (proxy log)"
  tail -n +$((MARK+1)) $R/out/proxy.log | grep -E 'tla-ng|POST /clusters/tla-cluster/node-groups' | uniq -c | tail -20
  stop_controller
  eks_clean
}
eks_recreate_plain() { eks_recreate plain; }
eks_recreate_adopt() { eks_recreate adopt; }
eks_recreate_rename() { eks_recreate rename; }
eks_recreate_rename_adopt() { eks_recreate rename-adopt; }


# FieldExport: a source CR's event re-exports every FieldExport in its
# namespace whose source has the same Kind and name, whatever the API group
# (field_export_reconciler.go GetFieldExportsForResource). eks and ecs both
# have a Kind Cluster.
ECS_BIN=${ECS_BIN:-$(ls $R/bin/ecs-controller-* 2>/dev/null | head -1)}

cm_value() { kubectl -n tla-a get configmap tla-cm -o jsonpath='{.data.cluster-arn}'; echo; }

fieldexport_cross() {
  local BIN=$EKS_BIN RECONCILE=Cluster
  eks_clean
  aws --endpoint-url $MOTO ecs delete-cluster --cluster tla-cluster >/dev/null 2>&1
  begin fieldexport-cross
  PIDFILE=$R/out/ecs.pid PORT_BASE=18090 BIN=$ECS_BIN start_controller $R/out/fieldexport-cross-ecs.log
  rules "{\"rewrite\":[$EKS_FIELDS]}"
  kubectl create ns tla-a --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  kubectl -n tla-a create configmap tla-cm >/dev/null
  say "eks Cluster tla-cluster, and a FieldExport of its ARN to ConfigMap tla-cm"
  kubectl apply -f - <<EOF2
apiVersion: eks.services.k8s.aws/v1alpha1
kind: Cluster
metadata: {name: tla-cluster, namespace: tla-a}
spec:
  name: tla-cluster
  roleARN: arn:aws:iam::123456789012:role/tla-eks
  resourcesVPCConfig: {subnetIDs: [subnet-0a, subnet-0b]}
---
apiVersion: services.k8s.aws/v1alpha1
kind: FieldExport
metadata: {name: tla-fe, namespace: tla-a}
spec:
  from:
    resource: {group: eks.services.k8s.aws, kind: Cluster, name: tla-cluster}
    path: .status.ackResourceMetadata.arn
  to: {kind: configmap, name: tla-cm, key: cluster-arn}
EOF2
  until_ok "kubectl -n tla-a get configmap tla-cm -o jsonpath='{.data.cluster-arn}' | grep -q arn:aws:eks" 120
  echo "  tla-cm cluster-arn: $(cm_value)"
  say "an ecs Cluster with the same name in the same namespace"
  kubectl apply -f - <<EOF2
apiVersion: ecs.services.k8s.aws/v1alpha1
kind: Cluster
metadata: {name: tla-cluster, namespace: tla-a}
spec: {name: tla-cluster}
EOF2
  until_ok "kubectl -n tla-a get configmap tla-cm -o jsonpath='{.data.cluster-arn}' | grep -q arn:aws:ecs" 90
  echo "  tla-cm cluster-arn: $(cm_value)"
  kubectl -n tla-a get fieldexports.services.k8s.aws tla-fe -o jsonpath='{range .status.conditions[*]}  {.type}={.status} {.message}{"\n"}{end}'
  say "a tag change on the eks Cluster (an eks event)"
  kubectl -n tla-a patch clusters.eks.services.k8s.aws tla-cluster --type=merge -p '{"spec":{"tags":{"tla":"1"}}}' >/dev/null
  until_ok "kubectl -n tla-a get configmap tla-cm -o jsonpath='{.data.cluster-arn}' | grep -q arn:aws:eks" 90
  echo "  tla-cm cluster-arn: $(cm_value)"
  say "a tag change on the ecs Cluster (an ecs event)"
  kubectl -n tla-a patch clusters.ecs.services.k8s.aws tla-cluster --type=merge -p '{"spec":{"tags":[{"key":"tla","value":"1"}]}}' >/dev/null
  until_ok "kubectl -n tla-a get configmap tla-cm -o jsonpath='{.data.cluster-arn}' | grep -q arn:aws:ecs" 90
  echo "  tla-cm cluster-arn: $(cm_value)"
  echo "  writes to tla-cm: eks controller $(grep -c 'patched target config map' $LOG), ecs controller $(grep -c 'patched target config map' $R/out/fieldexport-cross-ecs.log)"
  stop_controller
  kill $(cat $R/out/ecs.pid) 2>/dev/null
  for o in clusters.ecs.services.k8s.aws/tla-cluster fieldexports.services.k8s.aws/tla-fe; do
    kubectl -n tla-a patch $o --type=merge -p '{"metadata":{"finalizers":null}}' >/dev/null 2>&1
  done
  eks_clean
  aws --endpoint-url $MOTO ecs delete-cluster --cluster tla-cluster >/dev/null 2>&1
}


# lambda Version: the response to PublishVersion is lost on all three SDK
# attempts (the version is published). The read needs status.version
# (version/sdk.go sdkFind), so the next reconcile calls Create again.
LAMBDA_BIN=${LAMBDA_BIN:-$(ls $R/bin/lambda-controller-* 2>/dev/null | head -1)}
# Lambda calls moto 5.2.6 does not implement, answered as Lambda does when the
# version has no such configuration.
LAMBDA_ANSWERS='{"action":"GET /2019-09-30/functions/tla-fn/provisioned-concurrency","status":404,"body":{"__type":"ProvisionedConcurrencyConfigNotFoundException","message":"No Provisioned Concurrency Config found for this function"}},{"action":"GET /2019-09-25/functions/tla-fn/event-invoke-config","status":404,"body":{"__type":"ResourceNotFoundException","message":"The function does not have an event invoke config."}}'

lambda_version() { # MODE: control | lost
  local BIN=$LAMBDA_BIN RECONCILE=Function,Version mode=$1 n=tla-fn
  for o in $(kubectl -n tla-a get versions.lambda.services.k8s.aws,functions.lambda.services.k8s.aws -o name 2>/dev/null); do
    kubectl -n tla-a patch $o --type=merge -p '{"metadata":{"finalizers":null}}' >/dev/null 2>&1
  done
  kubectl delete ns tla-a --ignore-not-found --wait=true >/dev/null 2>&1
  aws --endpoint-url $MOTO lambda delete-function --function-name $n >/dev/null 2>&1
  aws --endpoint-url $MOTO iam create-role --role-name tla-lambda --assume-role-policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"lambda.amazonaws.com"},"Action":"sts:AssumeRole"}]}' >/dev/null 2>&1
  rules "{\"answer\":[$LAMBDA_ANSWERS]}"
  begin lambda-version-$mode
  kubectl create ns tla-a --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  local zip=$(python3 -c 'import io,zipfile,base64;b=io.BytesIO();z=zipfile.ZipFile(b,"w");z.writestr("index.py","def handler(e,c):\n    return 1\n");z.close();print(base64.b64encode(b.getvalue()).decode())')
  say "Function $n"
  kubectl apply -f - <<EOF2
apiVersion: lambda.services.k8s.aws/v1alpha1
kind: Function
metadata: {name: $n, namespace: tla-a}
spec:
  name: $n
  role: arn:aws:iam::123456789012:role/tla-lambda
  runtime: python3.12
  handler: index.handler
  packageType: Zip
  code: {zipFile: $zip}
EOF2
  until_ok "kubectl -n tla-a get functions.lambda.services.k8s.aws $n -o jsonpath='{.status.conditions[?(@.type==\"ACK.ResourceSynced\")].status}' | grep -q True" 120
  if [ $mode = lost ]; then
    say "the response to PublishVersion is lost, on all three SDK attempts"
    rules "{\"answer\":[$LAMBDA_ANSWERS],\"lose\":[{\"action\":\"POST /2015-03-31/functions/$n/versions\",\"times\":3}]}"
  fi
  say "Version tla-v1 of $n"
  kubectl apply -f - <<EOF2
apiVersion: lambda.services.k8s.aws/v1alpha1
kind: Version
metadata: {name: tla-v1, namespace: tla-a}
spec: {functionName: $n, description: v1}
EOF2
  sleep 30
  kubectl -n tla-a get versions.lambda.services.k8s.aws tla-v1 -o jsonpath='  finalizers={.metadata.finalizers} status.version={.status.version}{"\n"}{range .status.conditions[*]}  {.type}={.status} {.message}{"\n"}{end}'
  echo "  AWS versions of $n: $(aws --endpoint-url $MOTO lambda list-versions-by-function --function-name $n --query 'Versions[].Version' --output text)"
  say "delete the Version CR"
  kubectl -n tla-a delete versions.lambda.services.k8s.aws tla-v1 --wait=true --timeout=60s
  echo "  AWS versions of $n: $(aws --endpoint-url $MOTO lambda list-versions-by-function --function-name $n --query 'Versions[].Version' --output text)"
  say "AWS calls for the versions (proxy log)"
  tail -n +$((MARK+1)) $R/out/proxy.log | grep -E "functions/$n/versions|functions/$n/configuration|functions/$n " | uniq -c | tail -20
  stop_controller
}
lambda_version_control() { lambda_version control; }
lambda_version_lost() { lambda_version lost; }

for s in "$@"; do "${s//-/_}"; done
