# ack-tla

An experiment in finding defects in the AWS Controllers for Kubernetes
(ACK) with TLA+, the same way as [gecube/flux-tla](https://github.com/gecube/flux-tla).
Whether the approach pays off is still to be decided.

Every ACK controller runs the same reconcile loop from
aws-controllers-k8s/runtime, around a resource manager that
aws-controllers-k8s/code-generator generates for each resource. So the loop
is modelled once, and what differs between controllers is reduced to a few
traits of the generated code:

- **how ReadOne finds the resource**: by a name in the spec, or by an id
  that AWS assigns and that reaches the status only from the Create
  response;
- **whether the service refuses a second resource with the same name**;
- **the idempotency token Create sends**: none, a new one per call (which
  covers only the SDK's own retries), or the CR UID;
- **whether reads are eventually consistent** after a Create.

`set/classify.py` reads these traits from the generated code of every
controller and puts every resource into a class. TLC checks every class
against the faults below, on runtime main and with the fixes proposed in
aws-controllers-k8s/community#3139.

The model follows aws-controllers-k8s/runtime `24a9ee0` and
aws-controllers-k8s/code-generator `75f0e9e`. The header of
`AckReconcile.tla` maps each step to a line in the code.

A bare issue number (#3139) is an issue in aws-controllers-k8s/community;
`runtime#292` is aws-controllers-k8s/runtime#292.

## Run

```sh
python3 matrix.py gen    # cfg/m/*.cfg, one per (class, reads, fault, fixes, invariant)
./run-matrix.sh          # TLC on all of them in one container, ~15 min
python3 matrix.py table  # results.md
./run.sh cfg/m/NAME.cfg  # one config, with the counterexample trace
```

On a cluster (`repro/`, see below):

```sh
repro/setup.sh           # kind, moto, proxy.py, iam-controller built twice
repro/scenarios.sh control takeover-foreign takeover-cr lost
LAG=15 repro/scenarios.sh user-lag
repro/setup.sh down
```

TLC is `tla2tools.jar` v1.7.4 from `~/.cache/tla-tools`. If there is no
local Java, it runs in the `eclipse-temurin:21-jre` image.

`set/classify.py` needs the sparse clones and `tokens.json` that the
scripts of aws-controllers-k8s/community#3177 produce (the first comment
there): `1_fetch_controllers.sh WORKDIR`, `2_find_tokens.py WORKDIR`, then
`python3 set/classify.py WORKDIR verdicts.py > set/classes.md`.

## Faults

Each run may also delete the CR once, at any step.

| Fault | What happens |
|---|---|
| lost | Create succeeds at AWS, the response is lost (timeout, connection reset). Not an AWS API error, so the finalizer stays. |
| sdk-retry | The same, and the SDK sends Create again. |
| crash | The controller process stops at any step (OOM, eviction, spot). |
| patch-fail | One CR patch fails. |
| 2-pods | Two controller Pods reconcile at the same time (#3138: rolling update with leader election off). |
| 2-crs+crash | Two CRs with the same name (two namespaces), and one crash. |
| foreign+crash | A resource with the CR's name is created outside ACK, and one crash. |
| rename | The user changes the name field of the spec. |

Reads: `consistent`; `lag-short`: a new resource is not visible at first,
but the ReadOne retry after Create (10 s) sees it; `lag-long`: it may take
longer, or a shutdown cuts the retry short.

## Properties

- `NoOrphan`: every AWS resource ACK created is still found by a CR (or by
  a reconcile in flight). A resource no CR finds is never updated or deleted
  again: a lost id, a duplicate, a CR deleted without its resource.
- `NoDuplicate`: at most one live AWS resource per CR.
- `NoLostFinalizer`: between reconciles, a CR without the finalizer has no
  AWS resource of its own. Otherwise it is `ACK.Terminal` "not managed" for
  good, and deleting it leaves the resource (#3118).
- `NoForeignWrite` / `NoForeignDelete`: a reconcile never updates or
  deletes a resource that another CR or nobody in ACK created.

## Fixes

| Column | Change |
|---|---|
| pre-#292 | runtime before aws-controllers-k8s/runtime#292 |
| main | runtime main: the status is patched right after Create (#292) |
| +no-recreate | no Create when the status already has an id (#3147) |
| +tags | owner tags with the CR UID (#3143): refuse a resource without them, find a lost id by tag in Sync and on delete, keep the finalizer on AlreadyExists |
| +grace | while the CR has the finalizer but no id, or an id that reads do not find yet, do not trust NotFound until the lag has passed: on delete, and before a Create in Sync |
| +tags+grace | both |
| +all | +tags, +grace and +no-recreate |

The CR UID as the Create token (#3177) is a class, `gen/uid`, not a
column.

## Classes of the controllers

`set/classes.md`, from the controllers at main on 2026-12-10: 298 resources
with a generated `sdkCreate` in 74 controllers.

| Class | Resources | ReadOne finds it by | Create token |
|---|---|---|---|
| name | 129 | a name in the spec | any |
| always | 41 | custom code (ReadOne always calls AWS); read by hand in `set/manual_lookup.md` | any |
| named-id | 44 | an id from the status; the service refuses a second resource with the same name (STUCK) | none or per call |
| gen/call | 21 | an id from the status; nothing unique (DUPLICATE) | new per call |
| gen/none | 20 | same | none |
| gen/uid | 4 | same | the CR UID |
| id/idempotent | 4 | an id from the status; AWS documents Create as idempotent on its input | none |
| id?/none | 22 | an id from the status; the AWS documentation does not say whether the name is unique | none |
| id?/call | 13 | same | new per call |

The verdicts (STUCK, DUPLICATE, ...) come from the #3177 audit
(`verdicts.py` in its first comment) and, for the 79 resources it did not
cover because their Create has no token member, from `set/verdicts_id.py`,
in the same format: each verdict quotes the AWS API Reference or a user
guide, fetched on 2026-12-10. Where both have a row, the #3177 one is used.
`gen/none` means one connection reset is enough for a duplicate: the Go SDK
sends Create again after a reset (`lost` row below).

14 resources run hook code in `sdkFind` before the required-fields check
(marked `(hook)`). `set/manual_lookup.md` reads them and the 41 `always`
ones by hand: 28 find the resource by spec fields, 18 by an id from the
status, 5 by both, 2 otherwise. Among the status ones, 5 still get the
resource back (a UID token, or a Create that AWS documents as idempotent),
and 13 lose it after a lost Create response. iam `Policy` derives the ARN
from the name (aws-controllers-k8s/iam-controller#210) only for a CR
without the finalizer, so after a lost response it ends in
`EntityAlreadyExists`, which is terminal.

## Results

`results.md` has every cell: class × reads × fault × fixes, with the
invariants each one breaks. Every cell without a violation also reaches
the state after all of its faults and a finalized CR (`NotReachedFullBudget`,
`NotReachedFinalized`), so none of them passes for lack of states.

On runtime main (the `main` column):

| Class | Breaks with consistent reads | Breaks when reads lag |
|---|---|---|
| name | SDK retry of a lost Create: `AlreadyExists` removes the finalizer (#3118). Two CRs with one name, or a resource made outside ACK, plus a crash before Create: the CR updates and deletes a resource it did not create. A rename: a second resource (#3147). | A crash or lost response before the resource is visible: `AlreadyExists` removes the finalizer. With a lag longer than the 10 s ReadOne retry, the same without any fault; for the `(requeue)` resources, with any lag. |
| named-id | A lost response or a crash before the status patch: the id is lost for good (#3135, #3177 STUCK). | The same, and without a fault when the lag is longer than 10 s. |
| gen/none, gen/call | The same: a second resource (#3122, #3177). | The same. |
| gen/uid | No duplicate, but a CR deleted before the next Sync leaks the resource: the token helps only the Create that Sync sends again; the delete path has no id and removes the finalizer. | The same. |
| all | Two controller Pods at once (#3138): every class, and no fix below helps. | |

runtime#292 (patch the status right after Create) closes the failed
status patch for every class, and nothing else: a lost response or a crash
between Create and that patch still loses the id.

## Reproduced on a cluster

`repro/`: a kind cluster, moto 5.2.6, and iam-controller run on the host
against both, with `repro/proxy.py` between the controller and moto. The
proxy resets the connection before a call reaches moto (the call did not
happen) or after (it happened, the response is lost), and can answer a
read with NoSuchEntity for N seconds after a Create. Two builds:
iam-controller v1.13.1 as released (runtime v0.68.0), and the same with
runtime `24a9ee0`. The transcripts are in `repro/transcripts/`.

| Scenario | Model | iam-controller |
|---|---|---|
| `control`: the role exists before the CR (#3149) | `ACK.Terminal`, no finalizer | The same. The role is not touched, and deleting the CR leaves it. |
| `takeover-foreign`: every CreateRole of the CR is reset, then the role is created outside ACK | the CR updates it and deletes it | The same, on both builds. The CR is managed with no role (the SDK tried 3 times, a connection error is not an AWS API error). Then UpdateRole, UpdateAssumeRolePolicy and TagRole put the CR's description, session duration, trust policy and tags on the other role, the CR is `Synced`, and deleting the CR deletes the role. |
| `takeover-cr`: the same, but a CR in another namespace creates the role | the same | Both CRs are `Synced` with the same ARN; the role has the first CR's spec. Deleting the first CR deletes the role the second one created, which still shows `Synced`. |
| `user-lag`, 5 s: GetUser does not see a new User for 5 s | `lag-short`: nothing breaks | The ReadOne retry after Create sees it. |
| `user-lag`, 15 s | `lag-long`: `AlreadyExists` removes the finalizer | The retry gives up after 8 s, CreateUser gets 409, the CR is `ACK.Terminal` without the finalizer, and deleting it leaves the user. |
| `lag`, 2 s, Role | not in the model (below) | The same as 15 s: `ACK.Terminal` after 2 s of lag, the role is left behind. |
| `lost`: the response to the first CreateRole is lost | `lost` | The Go SDK sends CreateRole again (a reset after the request was sent is retried), it gets 409, and the finalizer is removed (#3118). So a lost response is the model's `sdk-retry` unless the retries run out. |

References (eks-controller, `Cluster` and a `Nodegroup` with `clusterRef`;
the proxy adds the cluster fields moto 5.2.6 does not return, and can report
the cluster as `UPDATING`):

| Scenario | main | wait only | saved values (the branch) |
|---|---|---|---|
| `eks-ref-control`: delete the Nodegroup CR | DeleteNodegroup | the same | the same |
| `eks-ref-updating`: delete it while the cluster is `UPDATING` | no AWS call, the CR is gone, the nodegroup stays; still there after the update ends | the CR waits with `ACK.ReferencesResolved=Unknown`; deleted once the cluster is `ACTIVE` | DeleteNodegroup at once |
| `eks-ref-retain`: delete the Cluster CR with policy `retain`, then the Nodegroup CR | the nodegroup stays | the same | DeleteNodegroup |
| `eks-ref-together`, `eks-ref-cluster-first`: delete both | both deleted (the Cluster CR stays `Synced=True` while it waits for the nodegroup) | the same | the same |
| `eks-ref-teardown-updating`: delete both while the cluster is `UPDATING` | the nodegroup stays, the Cluster CR waits for it for good | both CRs wait for each other | both deleted |

What the model missed: the Create hook of iam Role returns a requeue on
success (`templates/hooks/role/sdk_create_post_set_output.go.tpl`), so
`createResource` returns before the ReadOne retry after Create, and the
next reconcile reads at once. Any read lag is then the long one. Four
resources return a requeue from `sdkCreate`, in some cases or always: iam
Role, elbv2 TargetGroup (with targets or attributes), route53 HostedZone
(more than one VPC), dms ReplicationTask (when a start is requested).
`set/classes.md` marks them `(requeue)`.

The lag runs show what the controller does if reads lag. IAM did not lag
on a real AWS account: `repro/read_lag.py` created 50 roles and 50 users,
and the GetRole or GetUser sent right after each Create found every one of
them (`repro/transcripts/read-lag-*.txt`). Nor did the reads of two other
`(requeue)` resources: DescribeTargetGroups by name found each of 30 new
target groups, and GetHostedZone each of 20 new private hosted zones, on the
first read (`repro/transcripts/read-lag-*.txt`). So the `(requeue)` gap does
not show for these three; dms ReplicationTask was not measured (it needs a
replication instance and two endpoints).

## Findings

1. **A CR without adoption annotations can take over a resource with the
   same name.** #3149 uses such a CR as its control: it gets
   `ACK.Terminal`, no finalizer. That holds only if the other resource
   exists before the CR's first reconcile. `createResource` adds the
   finalizer before it calls Create (`reconciler.go:929-958`), so a CR whose
   Create did not happen, after a crash or an error that is not an AWS API
   error (a timeout, a connection error, the SDK's retry quota), is managed
   with nothing behind it. When another CR, or someone outside ACK, then
   creates a resource with that name, the next reconcile finds it by name,
   updates it with this CR's spec (`failOnResourceUnmanaged` checks only
   the finalizer), and deleting the CR deletes it. Configs:
   `name_consistent_2-crs-crash_main_*`, `name_consistent_foreign-crash_main_*`.
   Owner tags (#3143) close it. Reproduced with iam Role (below), and
   reported in #3149:
   https://github.com/aws-controllers-k8s/community/issues/3149#issuecomment-7600314128
2. **Owner tags alone do not stop duplicates when reads lag.** #3143
   measured that the Resource Groups Tagging API returns a new IAM policy
   only 4-13 s after it is created. Until then the lookup by tag after a
   lost response finds nothing, and Sync calls Create again: every `gen`
   class without the UID token gets a duplicate, and in every class a CR
   deleted in that window leaks its resource (`+tags` column, `lag-short`
   rows).
3. **What closes almost everything, in the model.** Owner tags
   (#3143, with the lookup on delete from its item 7) plus a grace period:
   while a CR has the finalizer but no id, or an id that reads do not find
   yet, NotFound is not trusted, on delete and before a Create in Sync,
   until the lag has passed (`+tags+grace`). With these, even the per-call
   tokens (`gen/call`) do not duplicate. The model waits exactly as long as
   the lag lasts; a real grace period is a guess about the lag, which the
   CR UID as the token (#3177) makes unnecessary for Sync, though not for
   delete. With no-recreate as well (`+all`), two cells are left: an SDK
   retry with no token at all (`gen/none`), and two Pods.
4. **No-recreate (#3147)** is what stops the second resource after a
   rename; tags do not (`rename` rows). It does not help the other faults.

5. **Deleting a CR whose ReadOne needs a field that a reference fills
   leaves its AWS resource behind when the referenced CR is not synced or
   is gone.** `reconcile` resolves references before `deleteResource` and
   ignores the error (`reconciler.go:606`). The generated resolver fails
   while the referenced CR is not `Synced` or is `Terminal`, the field stays
   unset, the generated ReadOne returns NotFound without calling AWS, and
   the finalizer is removed. 42 resources in 16 controllers read such a
   field (`set/refs.md`), 7 of them in eks-controller: a Nodegroup with
   `clusterRef` deleted while its cluster is being upgraded (the Cluster CR
   is `Synced=False` while EKS reports `UPDATING`) is gone from Kubernetes
   and keeps running in AWS. Reproduced with eks-controller v1.28.1 and on
   runtime `24a9ee0` (below). `AckReferences.tla` models the parent and the
   child and compares fixes (`./check-refs.sh`):

   | Delete path gets the field | Nodegroup (cluster waits for it) | Parent CR deleted, retain | Cascade, runtime#229 |
   |---|---|---|---|
   | main | leak | leak | leak |
   | wait while the referenced CR exists but does not resolve | deadlock: the cluster and its nodegroup deleted during an upgrade wait for each other | leak | ok |
   | and, on delete, take the field from the referenced CR's spec whatever its conditions (code-generator) | ok | leak | ok |
   | the value the last successful Sync resolved, kept on the child CR (gecube/runtime branch `fix-delete-unresolved-references`) | ok | ok | ok |

   The deadlock is not only in the model: the runtime sets conditions only
   in `Sync` (`reconciler.go:642`), so a Cluster CR deleted while it is
   `Synced=False` stays so. On main the same teardown leaks the nodegroup,
   and the cluster's delete then waits for it for good.

   The branch keeps the fields a successful resolution filled in a
   `services.k8s.aws/resolved-references` annotation (a JSON merge patch of
   the spec) and merges them in on delete when the references do not
   resolve. A CR that has no annotation yet, because it has not been synced
   since the upgrade, waits while the referenced CR exists.
   Reported in https://github.com/aws-controllers-k8s/community/issues/3237.

6. **A CR applied again while AWS still deletes the old resource gets
   stuck.** The controller removes the finalizer once AWS accepts the
   delete; EKS keeps a deleted nodegroup `DELETING` for minutes (RDS, too,
   does not wait). A CR with the same AWS name applied in that window (the
   same CR again, or a rename in git, which Argo CD applies before it
   prunes the old one) finds the old resource:
   - without adoption annotations it gets `ACK.Terminal` "Resource already
     exists", which is not requeued (`reconciler.go:1965`): no nodegroup
     until the resync, 10 h by default, though the old one is gone in
     minutes;
   - with `adopt-or-create` it adopts the resource, and once it is gone
     every reconcile says "adopted resource not found" and creates nothing
     (`reconciler.go:735`);
   - a rename with `adopt-or-create` adopts the old CR's resource while it
     is still active (#3149), stays `Synced=True` after the old CR deletes
     it, and is not requeued, since it is synced.

   `AckRecreate.tla` (`./check-recreate.sh`) compares fixes; the kind run of
   the last case corrected the model, which first had a synced CR
   reconciled again:

   | Fix | same name | same name, adopt-or-create | rename | rename, adopt-or-create |
   |---|---|---|---|---|
   | main | stuck | stuck | stuck | stuck |
   | requeue "Resource already exists" after a minute | ok | stuck | ok | stuck |
   | adopt-or-create creates when its adopted resource is gone | stuck | ok | stuck | stuck |
   | both (runtime branch `fix-recreate-after-async-delete`) | ok | ok | ok | stuck |
   | both, and no adoption of a resource another CR manages (#3149) | ok | ok | ok | ok |
   | the controller reports a deleting resource as not found | ok | ok | stuck | stuck |
   | runtime#229 (the old CR waits for the delete) | ok | ok | stuck | stuck |

   On kind with eks-controller (`eks-recreate-*`, the proxy keeps the
   deleted nodegroup `DELETING` for 60 s): on main no nodegroup exists at
   the end of any of the four scenarios; with the branch, the first three
   create it once the old one is gone, and the fourth ends as on main.
   Reported in https://github.com/aws-controllers-k8s/community/issues/3238,
   test PR aws-controllers-k8s/runtime#299.
7. **A FieldExport exports another controller's resource with the same Kind
   and name.** When a source resource changes, `GetFieldExportsForResource`
   (`field_export_reconciler.go:413-446`) picks the FieldExports in its
   namespace by Kind and name, not by API group. 27 Kinds exist in more
   than one controller (`Cluster` in eks, ecs, kafka, memorydb, redshift
   and dsql; `Stage` in apigateway and apigatewayv2; `DBInstance` in rds
   and documentdb). On kind, a FieldExport of an eks `Cluster`'s ARN got
   the ecs `Cluster`'s ARN once an ecs `Cluster` with the same name existed,
   and the ConfigMap flipped on every event of either
   (`fieldexport-cross`). Runtime branch `fix-fieldexport-group` compares
   the group; with it the ecs controller wrote nothing. Reported in
   https://github.com/aws-controllers-k8s/community/issues/3239, test PR
   aws-controllers-k8s/runtime#300.
8. **lambda `Version`: a lost PublishVersion response ends in a terminal
   error and an orphaned version.** The read needs `status.version`
   (lambda-controller `pkg/resource/version/sdk.go:65-67`); the next Create
   lists the versions, PublishVersion returns the one already published,
   and the controller reports "No changes were made to $LATEST" as terminal
   (`sdk.go:436-476`). On kind with lambda-controller at main (9d16eda,
   `lambda-version-lost`): the proxy loses the response to all three SDK
   attempts of PublishVersion, version 1 is published; the next reconcile
   ends `ACK.Terminal` with no `status.version`, and deleting the CR
   removes the finalizer without a delete, so version 1 stays. One lost
   attempt is not enough: the SDK's retry gets version 1 back within the
   same Create, before the comparison. The proxy answers the two Lambda
   calls moto 5.2.6 does not implement (provisioned concurrency and event
   invoke config) with Lambda's not-found errors.
   Reported in https://github.com/aws-controllers-k8s/community/issues/3240.

Checked and found nothing:

- The CR is read with the APIReader (`reconciler.go:1892`), so the stale
  cache read that broke kustomize-controller does not happen here.
- Adoption interrupted by a crash, and CARM or an IAMRoleSelector on
  delete: the same mechanisms as #3136 and #3146.
- `--lazy-bind-reconcilers` (aws-controllers-k8s/runtime#240): with
  controller-runtime v0.23.0, `RESTMapping` reloads `/apis/<group>/<version>`
  on every NoMatch, so a CRD installed later is found, also in a group that
  already had other kinds; `ErrResourceDiscoveryFailed` unwraps to a NoMatch
  error, so a missing group does not fail the startup check.

## Limits

- Bounded runs: up to 2 CRs, 2 Pods, 4 AWS resources, one fault of each
  kind, one deletion.
- Delete is synchronous; adoption, read-only, references, FieldExport and
  deletion policy "retain" are not modelled. Update only records whose
  resource it touches.
- Reads catch up and never go back (no stale read after a fresh one).
- The classes come from the generated code; custom `sdkFind` code and
  hooks beyond the required-fields check are read only where marked.
- Finding 1 and the `name` rows for lag and a lost response were run on
  kind with moto (above), with one controller (iam) and one Pod. Findings
  2-4 are about fixes that are not written yet; only the model has them.
