--------------------------- MODULE AckReconcile ---------------------------
(***************************************************************************)
(* ACK runtime: the reconcile of one resource kind, against an AWS API     *)
(* described by the traits of the generated resource manager.  Every ACK   *)
(* controller runs this loop; the controllers differ in how ReadOne finds  *)
(* the resource, whether Create is idempotent, and how consistent the      *)
(* service's reads are (IdKind, Token, Eventual, TagOnCreate below).       *)
(*                                                                         *)
(* The model follows this code (line numbers at these commits):            *)
(*                                                                         *)
(*   aws-controllers-k8s/runtime 24a9ee0, pkg/runtime/reconciler.go        *)
(*     300, 1892  the CR is read with the APIReader, not from the cache   *)
(*     593-608    deletionTimestamp set, finalizer present: deleteResource *)
(*     722-747    Sync: ReadOne; NotFound -> createResource                *)
(*     781, 1300  found -> updateResource; ACK.Terminal "not managed" if   *)
(*                the CR has no finalizer (1861-1871)                      *)
(*     929-931    createResource: finalizer patch before Create            *)
(*     958        rm.Create                                                *)
(*     985-997    an AWS API error from Create: remove the finalizer       *)
(*     1002       patchStatusAfterCreate (runtime#292)                     *)
(*     1005-1023  ReadOne after Create, retried on NotFound for up to      *)
(*                backoffReadOneTimeout = 10 s (line 56)                   *)
(*     1956       HandleReconcileError: the status patch at the end        *)
(*     1693-1700  deleteResource: ReadOne NotFound -> remove finalizer     *)
(*     1717-1751  rm.Delete, then remove the finalizer                     *)
(*   pkg/runtime/util.go 253-356: patches are client.MergeFrom with no     *)
(*     optimistic lock (patchWithRetry refreshes the RV only after a 409,  *)
(*     which a merge patch without RV never gets)                          *)
(*   pkg/config/config.go 272-277: one reconcile at a time per kind        *)
(*   pkg/errors/error.go 72-77: "AWS API error" = smithy.APIError; a lost  *)
(*     response (timeout, reset) is not one                                *)
(*                                                                         *)
(*   aws-controllers-k8s/code-generator 75f0e9e                            *)
(*     templates/pkg/resource/sdk_find_read_one.go.tpl 17-20: ReadOne      *)
(*     returns NotFound when an identifier it needs is not set             *)
(*                                                                         *)
(* Faults: controller crashes, failed CR patches, lost Create responses,   *)
(* SDK retries of a Create whose response was lost, CR deletion, renames   *)
(* of the name field, resources created outside ACK, and (Eventual)        *)
(* reads that do not see a new resource yet.  Reps = 2 runs two            *)
(* controller Pods at once (#3138: rolling update, leader election off).   *)
(*                                                                         *)
(* Simplifications: deletion policy "delete"; no adoption, read-only or    *)
(* references; Delete is synchronous; Update is a no-op on the AWS side   *)
(* (only who it touches matters); one resource per Create.                 *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANTS
    CRs,          \* CRs of one kind; all start with spec name FirstName
    Names,        \* values a user can put in the name field
    FirstName,
    Reps,         \* controller Pods reconciling at the same time
    IdKind,       \* how the generated ReadOne finds the resource:
                  \*   "name"      by a name in the spec, unique in AWS
                  \*               (iam Role, s3 Bucket, sqs Queue)
                  \*   "named-id"  by an id AWS assigns, kept in the status;
                  \*               the name is unique on Create
                  \*               (ec2 SecurityGroup; iam Policy before
                  \*               iam-controller#210)
                  \*   "generated" by an id AWS assigns, nothing else unique
                  \*               (ec2 Vpc, RouteTable)
    Token,        \* idempotency token sent with Create:
                  \*   "none"
                  \*   "call"  new for each Create call, reused by the SDK's
                  \*           own retries (SDK-filled ClientToken)
                  \*   "uid"   the CR's UID (efs-controller#91, #3177)
    Eventual,     \* reads may not see a new resource yet
    TagOnCreate,  \* the Create call itself sets the tags
    ReadTimeout,  \* the ReadOne after Create may give up (10 s) before the
                  \* resource is visible
    MaxIds,       \* bound on AWS resources
    MaxCrashes, MaxPatchFails, MaxLost, MaxRetried,
    MaxDeletes, MaxRenames, MaxForeign,
    \* Fix flags.  FixStatusAfterCreate = TRUE, the rest FALSE is runtime
    \* main at 24a9ee0.
    FixStatusAfterCreate, \* runtime#292 (merged): status patch right after Create
    FixNoRecreate,        \* #3147: no Create when the status already has an id
    FixOwnerTags,         \* #3143: owner tags (the CR UID) on every resource;
                          \* refuse a resource without them, find a lost id
                          \* by tag, keep the finalizer on AlreadyExists
    FixGrace              \* do not trust a NotFound while a resource the CR
                          \* may own can still be invisible: an id in the
                          \* status, or a finalizer without an id (a Create
                          \* may have gone through).  Waits out the lag on
                          \* delete, and before a Create in Sync

None   == 0
Ext    == "ext"
NoName == "-"
Ids    == 1..MaxIds
Procs  == Reps \X CRs
Faults == {"crash", "pfail", "lost", "retried", "del", "ren", "foreign"}
Max == [f \in Faults |->
          CASE f = "crash"   -> MaxCrashes
            [] f = "pfail"   -> MaxPatchFails
            [] f = "lost"    -> MaxLost
            [] f = "retried" -> MaxRetried
            [] f = "del"     -> MaxDeletes
            [] f = "ren"     -> MaxRenames
            [] f = "foreign" -> MaxForeign]

VARIABLES
    cr,            \* the CRs as the API server has them
    aws,           \* AWS resources
    pc,            \* step of the reconcile each (Pod, CR) is in
    snap,          \* the CR as this reconcile read it (Sync's desired)
    got,           \* the AWS id this reconcile holds
    used,          \* faults used so far
    foreignWrite,  \* a reconcile updated a resource another CR or no CR made
    foreignDelete  \* a reconcile deleted a resource another CR or no CR made

vars == <<cr, aws, pc, snap, got, used, foreignWrite, foreignDelete>>

BlankCR == [exists |-> FALSE, deleting |-> FALSE, managed |-> FALSE,
            name |-> NoName, sid |-> None]
Blank   == [used |-> FALSE, alive |-> FALSE, vis |-> FALSE, tagged |-> FALSE,
            owner |-> Ext, name |-> NoName, tok |-> NoName]

Min(S)  == CHOOSE x \in S : \A y \in S : x <= y
Can(f)  == used[f] < Max[f]
Use(f)  == used' = [used EXCEPT ![f] = @ + 1]

Visible(i) == aws[i].alive /\ aws[i].vis
Own(i, c)  == aws[i].tagged /\ aws[i].owner = c
Free       == {i \in Ids : ~aws[i].used}
ByTag(c)   == {i \in Ids : Visible(i) /\ Own(i, c)}

\* What the generated ReadOne returns for a CR as read.
Found(s) ==
    IF IdKind = "name"
    THEN {i \in Ids : Visible(i) /\ aws[i].name = s.name}
    ELSE {i \in Ids : i = s.sid /\ Visible(i)}
\* ReadOne says NotFound only because the read is not consistent yet.
Hidden(s) ==
    IF IdKind = "name"
    THEN \E i \in Ids : aws[i].alive /\ ~aws[i].vis /\ aws[i].name = s.name
    ELSE s.sid \in Ids /\ aws[s.sid].alive /\ ~aws[s.sid].vis
\* FixGrace waits while this holds.  The controller cannot see it; waiting
\* "long enough" is modelled as waiting until it no longer holds.
Lagging(s, c) ==
    \/ Hidden(s)
    \/ /\ s.managed /\ s.sid = None
       /\ \E i \in Ids : aws[i].alive /\ ~aws[i].vis /\ aws[i].owner = c

NewRes(c, n) ==
    [used |-> TRUE, alive |-> TRUE, vis |-> ~Eventual, tagged |-> TagOnCreate,
     owner |-> c, name |-> IF IdKind = "generated" THEN NoName ELSE n,
     tok |-> IF Token = "uid" THEN c ELSE NoName]

Busy(r) == \E c \in CRs : pc[<<r, c>>] # "idle"

Go(p, l)  == pc' = [pc EXCEPT ![p] = l]
Finish(p) == /\ pc'   = [pc   EXCEPT ![p] = "idle"]
             /\ snap' = [snap EXCEPT ![p] = BlankCR]
             /\ got'  = [got  EXCEPT ![p] = None]
\* The reconcile ends without writing anything (requeue or ACK.Terminal).
Stop(p)   == Finish(p) /\ UNCHANGED <<cr, aws, used, foreignWrite, foreignDelete>>

Init ==
    /\ cr = [c \in CRs |-> [BlankCR EXCEPT !.exists = TRUE, !.name = FirstName]]
    /\ aws = [i \in Ids |-> Blank]
    /\ pc = [p \in Procs |-> "idle"]
    /\ snap = [p \in Procs |-> BlankCR]
    /\ got = [p \in Procs |-> None]
    /\ used = [f \in Faults |-> 0]
    /\ foreignWrite = FALSE
    /\ foreignDelete = FALSE

(***************************************************************************)
(* The reconcile                                                           *)
(***************************************************************************)

\* reconciler.go:300 getAWSResource (APIReader); 593-617.
Start(p) ==
    LET r == p[1]  c == p[2] IN
    /\ pc[p] = "idle" /\ ~Busy(r) /\ cr[c].exists
    /\ snap' = [snap EXCEPT ![p] = cr[c]]
    /\ Go(p, IF cr[c].deleting THEN "d_read" ELSE "s_read")
    /\ UNCHANGED <<cr, aws, got, used, foreignWrite, foreignDelete>>

\* Sync, reconciler.go:722-784.
SRead(p) ==
    LET c == p[2]  s == snap[p]  F == Found(s) IN
    /\ pc[p] = "s_read"
    /\ IF F # {} THEN
         LET i == Min(F) IN
         IF FixOwnerTags THEN
            IF ~Own(i, c) THEN Stop(p)
            ELSE /\ got' = [got EXCEPT ![p] = i]
                 /\ Go(p, IF s.managed THEN "end" ELSE "c_manage")
                 /\ UNCHANGED <<cr, aws, snap, used, foreignWrite, foreignDelete>>
         ELSE IF ~s.managed THEN Stop(p)          \* failOnResourceUnmanaged
         ELSE /\ got' = [got EXCEPT ![p] = i]       \* updateResource
              /\ foreignWrite' = (foreignWrite \/ aws[i].owner # c)
              /\ Go(p, "end")
              /\ UNCHANGED <<cr, aws, snap, used, foreignDelete>>
       ELSE IF FixNoRecreate /\ s.sid # None THEN Stop(p)
       ELSE IF FixGrace /\ Lagging(s, c) THEN FALSE    \* requeue, wait
       ELSE IF FixOwnerTags /\ IdKind # "name" /\ ByTag(c) # {} THEN
            /\ got' = [got EXCEPT ![p] = Min(ByTag(c))]
            /\ Go(p, IF s.managed THEN "end" ELSE "c_manage")
            /\ UNCHANGED <<cr, aws, snap, used, foreignWrite, foreignDelete>>
       ELSE /\ Go(p, "c_manage")
            /\ UNCHANGED <<cr, aws, snap, got, used, foreignWrite, foreignDelete>>

\* createResource, reconciler.go:929-931: add the finalizer.  The API
\* server refuses a new finalizer on a CR being deleted, and a CR being
\* deleted without one is already gone, so it needs cr[c].exists only.
CManage(p) ==
    LET c == p[2]  nxt == IF got[p] # None THEN "end" ELSE "c_create" IN
    /\ pc[p] = "c_manage"
    /\ IF snap[p].managed
       THEN /\ Go(p, nxt)
            /\ UNCHANGED <<cr, aws, snap, got, used, foreignWrite, foreignDelete>>
       ELSE \/ /\ Can("pfail") /\ Use("pfail") /\ Finish(p)
               /\ UNCHANGED <<cr, aws, foreignWrite, foreignDelete>>
            \/ /\ cr[c].exists
               /\ cr' = [cr EXCEPT ![c].managed = TRUE]
               /\ snap' = [snap EXCEPT ![p].managed = TRUE]
               /\ Go(p, nxt)
               /\ UNCHANGED <<aws, got, used, foreignWrite, foreignDelete>>
            \/ /\ ~cr[c].exists /\ Stop(p)

\* An AWS API error from Create (AlreadyExists): reconciler.go:985-997
\* removes the finalizer.  With owner tags it is kept and the reconcile
\* requeues, so that a later one finds its own resource by tag.
AlreadyExists(p) ==
    IF FixOwnerTags THEN Finish(p)
    ELSE Go(p, "c_unmanage") /\ UNCHANGED <<snap, got>>

Created(p, i) ==
    /\ got' = [got EXCEPT ![p] = i]
    /\ Go(p, IF TagOnCreate THEN "c_status" ELSE "c_tag")
    /\ UNCHANGED snap

\* rm.Create, reconciler.go:958.
CCreate(p) ==
    LET c == p[2]  n == snap[p].name
        idem  == {i \in Ids : Token = "uid" /\ aws[i].alive /\ aws[i].tok = c}
        clash == {i \in Ids : IdKind # "generated" /\ aws[i].alive /\ aws[i].name = n}
    IN
    /\ pc[p] = "c_create"
    /\ UNCHANGED <<cr, foreignWrite, foreignDelete>>
    /\ IF idem # {} THEN
          /\ UNCHANGED <<aws, used>>
          /\ Created(p, Min(idem))
       ELSE IF clash # {} THEN
          /\ UNCHANGED <<aws, used>>
          /\ AlreadyExists(p)
       ELSE
          /\ Free # {}
          /\ LET i == Min(Free) IN
             \/ /\ aws' = [aws EXCEPT ![i] = NewRes(c, n)]
                /\ UNCHANGED used
                /\ Created(p, i)
             \/ \* the response is lost: not an AWS API error, the
                \* finalizer stays, nothing reaches the status
                /\ Can("lost") /\ Use("lost")
                /\ aws' = [aws EXCEPT ![i] = NewRes(c, n)]
                /\ Finish(p)
             \/ \* the response is lost and the SDK sends Create again
                /\ Token = "none" /\ Can("retried") /\ Use("retried")
                /\ IF IdKind = "generated"
                   THEN /\ Cardinality(Free) >= 2
                        /\ LET j == Min(Free \ {i}) IN
                           /\ aws' = [aws EXCEPT ![i] = NewRes(c, n),
                                                 ![j] = NewRes(c, n)]
                           /\ Created(p, j)
                   ELSE /\ aws' = [aws EXCEPT ![i] = NewRes(c, n)]
                        /\ AlreadyExists(p)

\* Tags set by a separate call after Create (TagOnCreate = FALSE).
CTag(p) ==
    /\ pc[p] = "c_tag"
    /\ aws' = [aws EXCEPT ![got[p]].tagged = TRUE]
    /\ Go(p, "c_status")
    /\ UNCHANGED <<cr, snap, got, used, foreignWrite, foreignDelete>>

\* patchStatusAfterCreate, reconciler.go:1002, 1069-1139.
CStatus(p) ==
    LET c == p[2]  i == got[p] IN
    /\ pc[p] = "c_status"
    /\ UNCHANGED <<aws, got, foreignWrite, foreignDelete>>
    /\ IF ~FixStatusAfterCreate
       THEN Go(p, "c_read") /\ UNCHANGED <<cr, snap, used>>
       ELSE \/ /\ Can("pfail") /\ Use("pfail") /\ Go(p, "c_read")
               /\ UNCHANGED <<cr, snap>>
            \/ /\ cr' = IF cr[c].exists THEN [cr EXCEPT ![c].sid = i] ELSE cr
               /\ snap' = [snap EXCEPT ![p].sid = i]
               /\ Go(p, "c_read")
               /\ UNCHANGED used

\* ReadOne after Create, retried on NotFound (reconciler.go:1005-1023).
\* On a timeout createResource returns the created resource with the
\* error, and the status patch at the end still writes its id.
CRead(p) ==
    /\ pc[p] = "c_read"
    /\ Visible(got[p]) \/ ReadTimeout \/ ~aws[got[p]].alive
    /\ Go(p, "end")
    /\ UNCHANGED <<cr, aws, snap, got, used, foreignWrite, foreignDelete>>

\* HandleReconcileError, reconciler.go:1956: MergeFrom(desired) status
\* patch; it carries sid only when it differs from what this reconcile read.
End(p) ==
    LET c == p[2]  i == got[p] IN
    /\ pc[p] = "end"
    /\ UNCHANGED <<aws, foreignWrite, foreignDelete>>
    /\ IF snap[p].sid = i \/ ~cr[c].exists
       THEN Finish(p) /\ UNCHANGED <<cr, used>>
       ELSE \/ /\ Can("pfail") /\ Use("pfail") /\ Finish(p) /\ UNCHANGED cr
            \/ /\ cr' = [cr EXCEPT ![c].sid = i]
               /\ Finish(p) /\ UNCHANGED used

\* setResourceUnmanaged, reconciler.go:1832-1856.  On a CR being deleted
\* the last finalizer goes and the CR is gone.
Unmanage(p) ==
    LET c == p[2] IN
    /\ pc[p] \in {"c_unmanage", "d_unmanage"}
    /\ UNCHANGED <<aws, foreignWrite, foreignDelete>>
    /\ \/ /\ Can("pfail") /\ Use("pfail") /\ Finish(p) /\ UNCHANGED cr
       \/ /\ cr' = IF ~cr[c].exists THEN cr
                   ELSE IF cr[c].deleting THEN [cr EXCEPT ![c] = BlankCR]
                   ELSE [cr EXCEPT ![c].managed = FALSE]
          /\ Finish(p) /\ UNCHANGED used

\* deleteResource, reconciler.go:1693-1701.  With owner tags, a NotFound
\* for a CR whose status has no id searches by tag first (#3143, item 7).
DRead(p) ==
    LET c == p[2]  s == snap[p]  F == Found(s) IN
    /\ pc[p] = "d_read"
    /\ UNCHANGED <<cr, aws, snap, used, foreignWrite, foreignDelete>>
    /\ IF F = {} THEN
          /\ ~(FixGrace /\ Lagging(s, c))                 \* requeue, wait
          /\ IF FixOwnerTags /\ IdKind # "name" /\ s.sid = None /\ ByTag(c) # {}
             THEN /\ got' = [got EXCEPT ![p] = Min(ByTag(c))]
                  /\ Go(p, "d_delete")
             ELSE Go(p, "d_unmanage") /\ UNCHANGED got
       ELSE IF FixOwnerTags /\ ~Own(Min(F), c) THEN
          Go(p, "d_unmanage") /\ UNCHANGED got
       ELSE /\ got' = [got EXCEPT ![p] = Min(F)]
            /\ Go(p, "d_delete")

\* rm.Delete, reconciler.go:1717.
DDelete(p) ==
    LET c == p[2]  i == got[p] IN
    /\ pc[p] = "d_delete"
    /\ aws' = [aws EXCEPT ![i].alive = FALSE]
    /\ foreignDelete' = (foreignDelete \/ aws[i].owner # c)
    /\ Go(p, "d_unmanage")
    /\ UNCHANGED <<cr, snap, got, used, foreignWrite>>

(***************************************************************************)
(* Environment                                                             *)
(***************************************************************************)

Crash(r) ==
    /\ Can("crash") /\ Busy(r) /\ Use("crash")
    /\ pc'   = [p \in Procs |-> IF p[1] = r THEN "idle"  ELSE pc[p]]
    /\ snap' = [p \in Procs |-> IF p[1] = r THEN BlankCR ELSE snap[p]]
    /\ got'  = [p \in Procs |-> IF p[1] = r THEN None    ELSE got[p]]
    /\ UNCHANGED <<cr, aws, foreignWrite, foreignDelete>>

UserDelete(c) ==
    /\ Can("del") /\ cr[c].exists /\ ~cr[c].deleting /\ Use("del")
    /\ cr' = [cr EXCEPT ![c] = IF cr[c].managed THEN [@ EXCEPT !.deleting = TRUE]
                                                ELSE BlankCR]
    /\ UNCHANGED <<aws, pc, snap, got, foreignWrite, foreignDelete>>

Rename(c) ==
    /\ Can("ren") /\ IdKind # "generated" /\ cr[c].exists /\ ~cr[c].deleting
    /\ \E n \in Names \ {cr[c].name} : cr' = [cr EXCEPT ![c].name = n]
    /\ Use("ren")
    /\ UNCHANGED <<aws, pc, snap, got, foreignWrite, foreignDelete>>

\* Someone creates a resource with a name a CR uses, outside ACK.
ForeignCreate ==
    /\ Can("foreign") /\ IdKind # "generated" /\ Free # {}
    /\ \E n \in Names :
         /\ ~\E i \in Ids : aws[i].alive /\ aws[i].name = n
         /\ aws' = [aws EXCEPT ![Min(Free)] =
                      [Blank EXCEPT !.used = TRUE, !.alive = TRUE, !.vis = TRUE, !.name = n]]
    /\ Use("foreign")
    /\ UNCHANGED <<cr, pc, snap, got, foreignWrite, foreignDelete>>

Propagate(i) ==
    /\ aws[i].alive /\ ~aws[i].vis
    /\ aws' = [aws EXCEPT ![i].vis = TRUE]
    /\ UNCHANGED <<cr, pc, snap, got, used, foreignWrite, foreignDelete>>

Next ==
    \/ \E p \in Procs :
         \/ Start(p) \/ SRead(p) \/ CManage(p) \/ CCreate(p) \/ CTag(p)
         \/ CStatus(p) \/ CRead(p) \/ End(p) \/ Unmanage(p)
         \/ DRead(p) \/ DDelete(p)
    \/ \E r \in Reps : Crash(r)
    \/ \E c \in CRs : UserDelete(c) \/ Rename(c)
    \/ ForeignCreate
    \/ \E i \in Ids : Propagate(i)

Spec == Init /\ [][Next]_vars

(***************************************************************************)
(* Properties                                                              *)
(***************************************************************************)

AllIdle == \A p \in Procs : pc[p] = "idle"

\* Some CR, or a reconcile in flight, can still find the resource.
Reachable(i) ==
    \/ \E c \in CRs :
         /\ cr[c].exists
         /\ IF IdKind = "name" THEN aws[i].name = cr[c].name ELSE cr[c].sid = i
    \/ \E p \in Procs : pc[p] # "idle" /\ got[p] = i
    \/ /\ FixOwnerTags /\ IdKind # "name" /\ aws[i].tagged
       /\ aws[i].owner \in CRs /\ cr[aws[i].owner].exists

\* Every resource ACK created is still found by a CR.  A resource nothing
\* finds is never updated or deleted again (a lost id, a duplicate, a CR
\* deleted without its resource).
NoOrphan == \A i \in Ids : aws[i].alive /\ aws[i].owner \in CRs => Reachable(i)

NoDuplicate ==
    \A c \in CRs : Cardinality({i \in Ids : aws[i].alive /\ aws[i].owner = c}) <= 1

\* Between reconciles, a CR without the finalizer has no resource of its
\* own in AWS.  Otherwise it is ACK.Terminal "not managed" for good, and
\* deleting it leaves the resource (#3118).
NoLostFinalizer ==
    AllIdle => \A c \in CRs :
        cr[c].exists /\ ~cr[c].managed => ~\E i \in Ids : aws[i].alive /\ aws[i].owner = c

NoForeignWrite  == ~foreignWrite
NoForeignDelete == ~foreignDelete

\* Sanity: these must be violated in the configs that use the faults, to
\* show that the passing configs reach the states the properties are about.
NotReachedFullBudget == ~(AllIdle /\ \A f \in Faults : used[f] = Max[f])
NotReachedFinalized  == \A c \in CRs : cr[c].exists \/ used["del"] = 0
NotReachedCreated    == ~\E i \in Ids : aws[i].owner \in CRs
=============================================================================
