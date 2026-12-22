---------------------------- MODULE Claims ----------------------------
EXTENDS Naturals, FiniteSets

\* One generation of a single-path offer, a ticket or an output name.
\* Both clients may observe the same candidate before either acquires it.
Clients == {1, 2}
VARIABLES kind, state, observed, owner, verified, succeeded, approvals
vars == <<kind, state, observed, owner, verified, succeeded, approvals>>

Init ==
    /\ kind \in {"offer", "ticket", "output"}
    /\ state = IF kind = "offer" THEN "pending" ELSE "available"
    /\ observed = {}
    /\ owner = 0
    /\ verified = {}
    /\ succeeded = {}
    /\ approvals = 0

\* One serialized approval attempt. A wrong or expired offer is consumed too.
Approve(ok) ==
    /\ state = "pending"
    /\ state' = IF ok THEN "available" ELSE "spent"
    /\ approvals' = approvals + 1
    /\ UNCHANGED <<kind, observed, owner, verified, succeeded>>

Observe(c) ==
    /\ state = "available" /\ c \notin observed
    /\ observed' = observed \cup {c}
    /\ UNCHANGED <<kind, state, owner, verified, succeeded, approvals>>

\* For output, c has verified its temporary file. For the other two,
\* the candidate still needs validation as part of or after consumption.
CheckTemp(c) ==
    /\ kind = "output" /\ c \in observed
    /\ verified' = verified \cup {c}
    /\ UNCHANGED <<kind, state, observed, owner, succeeded, approvals>>

\* Serialized removal, rename to claim, or exclusive destination creation.
Acquire(c) ==
    /\ c \in observed /\ state = "available"
    /\ kind = "output" => c \in verified
    /\ owner' = c /\ state' = "held"
    /\ UNCHANGED <<kind, observed, verified, succeeded, approvals>>

Finish(c, ok) ==
    /\ state = "held" /\ owner = c
    /\ state' = "spent"
    /\ succeeded' = IF ok THEN succeeded \cup {c} ELSE succeeded
    /\ verified' = IF ok THEN verified \cup {c} ELSE verified
    /\ UNCHANGED <<kind, owner, observed, approvals>>

Next ==
    \/ \E ok \in BOOLEAN : Approve(ok)
    \/ \E c \in Clients :
         Observe(c) \/ CheckTemp(c) \/ Acquire(c) \/ (\E ok \in BOOLEAN : Finish(c, ok))
    \/ UNCHANGED vars

SingleWinner == Cardinality(succeeded) <= 1 /\ succeeded \subseteq {owner}
Ordered == succeeded \subseteq verified /\ verified \subseteq observed
OneAttempt == approvals <= 1 /\ (kind = "offer" /\ owner # 0 => approvals = 1)
VerifiedFirst == kind = "output" /\ owner # 0 => owner \in verified
Terminal == succeeded # {} => state = "spent"
========================================================================
