---------------------------- MODULE AckReferences ----------------------------
(* Deleting a CR whose ReadOne needs a field that a reference fills: an EKS
   Nodegroup with clusterRef (aws-controllers-k8s/runtime 24a9ee0).

   reconcile() resolves references before deleteResource and ignores the
   error (reconciler.go:606). The generated reference resolver fails while
   the referenced CR is not synced or is terminal, and when it is gone
   (references.go: getReferencedResourceState_<Kind>). The field stays unset, the
   generated ReadOne returns NotFound without calling AWS (sdk.go:
   requiredFieldsMissingFromReadOneInput), and deleteResource removes the
   finalizer (reconciler.go:1693-1700).

   DeleteResolve, how the delete path gets the referenced field:
   "main"     as above;
   "fix"      wait while
              the referenced CR exists but cannot be resolved; a referenced
              CR that is gone is ignored as before;
   "fix-spec" "fix", and on delete the generated resolver takes the field
              from the referenced CR whatever its conditions (a
              code-generator change);
   "saved"    the delete path uses the value the last successful Sync
              resolved, kept on the child CR (gecube/runtime branch
              fix-delete-unresolved-references).

   P is the parent (Cluster), C the child (Nodegroup). The parent's own
   delete either waits while it has children (InUse: EKS DeleteCluster
   refuses, the cluster hook requeues; the CR stays synced, as observed in
   repro/transcripts/run-eks-ref-cluster-first.txt) or deletes them with it
   (Cascade: API Gateway, Lambda). *)
EXTENDS Naturals

CONSTANTS
    DeleteResolve,       \* "main", "fix", "fix-spec", "saved"
    Cascade,             \* deleting the parent in AWS deletes the child
    ParentRetain,        \* the parent CR has deletion policy retain
    UnsyncedWhileInUse,  \* the parent marks itself not synced while its delete waits for children
    AsyncDelete,         \* runtime#229: after an accepted Delete, keep the finalizer, Synced=False
    MaxUpdates           \* parent updates (UPDATING) the environment may start

VARIABLES
    pcr,     \* parent CR: "live", "deleting", "gone"
    psynced, \* parent CR ACK.ResourceSynced = True
    paws,    \* parent in AWS: "active", "updating", "deleting", "gone"
    ccr,     \* child CR: "live", "deleting", "gone"
    caws,    \* child in AWS: "active", "deleting", "gone"
    updates

vars == <<pcr, psynced, paws, ccr, caws, updates>>

Init ==
    /\ pcr = "live" /\ psynced = TRUE /\ paws = "active"
    /\ ccr = "live" /\ caws = "active" /\ updates = 0

\* Whether the child's delete has the referenced field (the cluster name).
ChildResolves ==
    CASE DeleteResolve = "saved"    -> TRUE
      [] pcr = "gone"               -> FALSE
      [] DeleteResolve = "fix-spec" -> TRUE
      [] OTHER                      -> psynced

\* The fixes wait while the referenced CR exists but does not resolve.
ChildWaits == DeleteResolve # "main" /\ pcr # "gone" /\ ~ChildResolves

(* --- controller --- *)

ParentSync ==
    /\ pcr = "live"
    /\ psynced' = (paws = "active")
    /\ UNCHANGED <<pcr, paws, ccr, caws, updates>>

ParentDelete ==
    /\ pcr = "deleting"
    /\ IF ParentRetain THEN
          pcr' = "gone" /\ UNCHANGED <<psynced, paws, ccr, caws>>
       ELSE IF paws = "gone" THEN
          pcr' = "gone" /\ UNCHANGED <<psynced, paws, ccr, caws>>
       ELSE IF paws = "deleting" THEN
          \* waits for AWS (AsyncDelete) - nothing to do this round
          UNCHANGED <<pcr, psynced, paws, ccr, caws>>
       ELSE IF paws = "updating" THEN
          \* cannot delete while updating; requeue
          UNCHANGED <<pcr, psynced, paws, ccr, caws>>
       ELSE IF ~Cascade /\ caws # "gone" THEN
          \* in use: requeue
          /\ psynced' = IF UnsyncedWhileInUse THEN FALSE ELSE psynced
          /\ UNCHANGED <<pcr, paws, ccr, caws>>
       ELSE
          /\ paws' = "deleting"
          /\ caws' = IF Cascade /\ caws # "gone" THEN "deleting" ELSE caws
          /\ IF AsyncDelete
             THEN psynced' = FALSE /\ UNCHANGED pcr
             ELSE pcr' = "gone" /\ UNCHANGED psynced
          /\ UNCHANGED ccr
    /\ UNCHANGED updates

ChildDelete ==
    /\ ccr = "deleting"
    /\ ~ChildWaits                    \* else keeps the finalizer, requeue
    /\ IF ChildResolves /\ caws # "gone" THEN
          \* ReadOne finds it, Delete is accepted, finalizer removed
          /\ caws' = IF caws = "active" THEN "deleting" ELSE caws
          /\ ccr' = "gone"
       ELSE
          \* ReadOne: NotFound (gone in AWS, or the field is unset)
          ccr' = "gone" /\ UNCHANGED caws
    /\ UNCHANGED <<pcr, psynced, paws, updates>>

(* --- AWS --- *)

UpdateDone == paws = "updating" /\ paws' = "active"
              /\ UNCHANGED <<pcr, psynced, ccr, caws, updates>>
ParentGone == paws = "deleting" /\ caws \in {"gone"} \cup (IF Cascade THEN {"deleting"} ELSE {})
              /\ paws' = "gone" /\ caws' = "gone"
              /\ UNCHANGED <<pcr, psynced, ccr, updates>>
ChildGone  == caws = "deleting" /\ caws' = "gone"
              /\ UNCHANGED <<pcr, psynced, paws, ccr, updates>>

(* --- environment --- *)

StartUpdate == pcr = "live" /\ paws = "active" /\ updates < MaxUpdates
               /\ paws' = "updating" /\ updates' = updates + 1
               /\ UNCHANGED <<pcr, psynced, ccr, caws>>
DeleteParentCR == pcr = "live" /\ pcr' = "deleting"
                  /\ UNCHANGED <<psynced, paws, ccr, caws, updates>>
DeleteChildCR == ccr = "live" /\ ccr' = "deleting"
                 /\ UNCHANGED <<pcr, psynced, paws, caws, updates>>

Next ==
    \/ ParentSync \/ ParentDelete \/ ChildDelete
    \/ UpdateDone \/ ParentGone \/ ChildGone
    \/ StartUpdate \/ DeleteParentCR \/ DeleteChildCR

Fairness ==
    /\ WF_vars(ParentSync) /\ WF_vars(ParentDelete) /\ WF_vars(ChildDelete)
    /\ WF_vars(UpdateDone) /\ WF_vars(ParentGone) /\ WF_vars(ChildGone)

Spec == Init /\ [][Next]_vars /\ Fairness

(* --- properties --- *)

\* A child CR deleted with deletion policy delete leaves nothing in AWS.
NoOrphanChild == ccr = "gone" => caws # "active"

\* Every requested delete finishes.
ChildDeleted  == [](ccr = "deleting" => <>(ccr = "gone"))
\* The parent's delete has to finish only when its child goes too (InUse:
\* EKS does not delete a cluster that still has a nodegroup).
ParentDeleted == [](pcr = "deleting" /\ (Cascade \/ ccr # "live") => <>(pcr = "gone"))

\* Sanity: these states are reachable (the checks are not vacuous).
NotReachedChildGoneWhileUpdating == ~(ccr = "gone" /\ paws = "updating")
NotReachedBothGone == ~(ccr = "gone" /\ pcr = "gone")
=============================================================================
