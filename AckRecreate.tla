----------------------------- MODULE AckRecreate -----------------------------
(* A CR deleted and applied again while AWS still deletes the old resource
   (aws-controllers-k8s/runtime 24a9ee0, eks-controller Nodegroup).

   The controller removes the finalizer once AWS accepts the delete; EKS keeps
   the nodegroup DELETING for minutes, and refuses a Create with the same name
   until it is gone (ResourceInUseException). A new CR with the same AWS name,
   applied in that window, finds the old resource:
   - without adoption annotations: failOnResourceUnmanaged, ACK.Terminal
     "Resource already exists" (reconciler.go:1861-1871). A terminal error is
     not requeued (reconciler.go:1965); only a resync (10 h by default) or a
     spec change reconciles it again;
   - with adopt-or-create: adopted (setResourceManagedAndAdopted, annotation
     services.k8s.aws/adopted), and once the old resource is gone, every
     reconcile returns AdoptedResourceNotFound and creates nothing
     (reconciler.go:735).

   Fix:
   "main"
   "requeue"   ACK.Terminal "Resource already exists" is requeued after a
               delay instead of never;
   "recreate"  a CR with adopt-or-create creates the resource when the one it
               adopted is gone;
   "both"      requeue and recreate;
   "deleting"  ReadOne reports a resource in a deleting state as not found
               (per controller, in its ReadOne hook);
   "229"       aws-controllers-k8s/runtime#229: the old CR keeps its
               finalizer until ReadOne returns NotFound;
   "all"       "both", and adopt-or-create does not adopt a resource that
               another CR manages (the in-cluster check proposed in
               community#3149).

   A synced CR is not requeued: after a successful reconcile it is looked at
   again only at the resync, which the model leaves out. The kind run of the
   rename with adopt-or-create showed this (repro/transcripts/
   run-eks-recreate-rename-adopt-*.txt): the new CR adopts the old CR's
   resource while it is still active, stays Synced=True, and does not see it
   go away.

   SameName: the new CR has the old CR's metadata.name, so it can exist only
   once the old one is gone. Otherwise it is a rename (a new name in git, the
   same AWS name). *)
EXTENDS Naturals

CONSTANTS Fix, SameName, AdoptOrCreate

VARIABLES
    aws,      \* "old", "deleting", "gone", "new" (made by the new CR)
    oldcr,    \* "live", "deleting", "gone"
    newcr,    \* "absent", "present"
    managed,  \* the new CR has the finalizer
    adopted,  \* the new CR has the adopted annotation
    queued    \* a reconcile of the new CR is pending (a terminal error and a synced CR are not requeued)

vars == <<aws, oldcr, newcr, managed, adopted, queued>>

Init == aws = "old" /\ oldcr = "live" /\ newcr = "absent"
        /\ managed = FALSE /\ adopted = FALSE /\ queued = FALSE

DeleteOldCR == oldcr = "live" /\ oldcr' = "deleting"
               /\ UNCHANGED <<aws, newcr, managed, adopted, queued>>

OldDelete ==
    /\ oldcr = "deleting"
    /\ IF aws = "old" THEN
          /\ aws' = "deleting"
          /\ oldcr' = IF Fix = "229" THEN "deleting" ELSE "gone"
       ELSE IF Fix = "229" /\ aws = "deleting" THEN UNCHANGED <<aws, oldcr>>
       ELSE oldcr' = "gone" /\ UNCHANGED aws
    /\ UNCHANGED <<newcr, managed, adopted, queued>>

AWSDeleted == aws = "deleting" /\ aws' = "gone"
              /\ UNCHANGED <<oldcr, newcr, managed, adopted, queued>>

ApplyNewCR ==
    /\ newcr = "absent" /\ oldcr # "live"
    /\ SameName => oldcr = "gone"
    /\ newcr' = "present" /\ queued' = TRUE
    /\ UNCHANGED <<aws, oldcr, managed, adopted>>

\* The old CR still manages the old resource.
OtherCRManages == oldcr # "gone" /\ aws \in {"old", "deleting"}

\* What ReadOne of the new CR finds.
Found == IF Fix = "deleting" THEN aws \in {"old", "new"} ELSE aws \in {"old", "deleting", "new"}

NewReconcile ==
    /\ newcr = "present" /\ queued
    /\ IF ~Found THEN
          IF adopted /\ Fix \notin {"recreate", "both", "all"} THEN
             \* AdoptedResourceNotFound: requeued, creates nothing
             UNCHANGED <<aws, managed, adopted, queued>>
          ELSE IF aws \in {"old", "deleting"} THEN
             \* Create: AlreadyExists, an AWS API error: finalizer removed, requeued
             /\ managed' = FALSE /\ adopted' = FALSE
             /\ UNCHANGED <<aws, queued>>
          ELSE
             /\ aws' = "new" /\ managed' = TRUE /\ adopted' = FALSE
             /\ UNCHANGED queued
       ELSE IF managed THEN
          \* update; synced unless the resource is being deleted
          /\ queued' = (aws = "deleting")
          /\ UNCHANGED <<aws, managed, adopted>>
       ELSE IF AdoptOrCreate /\ ~(Fix = "all" /\ OtherCRManages) THEN
          /\ managed' = TRUE /\ adopted' = TRUE           \* adopts what it found, requeued
          /\ UNCHANGED <<aws, queued>>
       ELSE
          \* ACK.Terminal "Resource already exists"
          /\ queued' = (Fix \in {"requeue", "both", "all"})
          /\ UNCHANGED <<aws, managed, adopted>>
    /\ UNCHANGED <<oldcr, newcr>>

Next == DeleteOldCR \/ OldDelete \/ AWSDeleted \/ ApplyNewCR \/ NewReconcile

Spec == Init /\ [][Next]_vars
        /\ WF_vars(OldDelete) /\ WF_vars(AWSDeleted) /\ WF_vars(NewReconcile)
        /\ WF_vars(DeleteOldCR) /\ WF_vars(ApplyNewCR)

\* The new CR gets its own resource without waiting for a resync.
NewCRGetsResource == <>(aws = "new")

\* The new CR never manages the old resource (it is being deleted).
NoAdoptOfDying == ~(managed /\ aws = "deleting")

NotReachedNew == aws # "new"
=============================================================================
