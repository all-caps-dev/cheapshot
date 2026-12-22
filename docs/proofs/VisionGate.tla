---- MODULE VisionGate ----
\* TLA+. Sources/CheapshotCore/OCR/VisionGate.swift: the caller's and the worker's locked sections, one
\* step each. A request may answer in time, stop when cancelled, or be abandoned and return late or never.
EXTENDS Integers, FiniteSets
CONSTANTS Req, WedgeRun, StuckCap, Serial   \* Serial: one read at a time, as in every caller today
VARIABLES pc,      \* caller: idle, wait, grace, done (answered/late/abandoned), refused
          w,       \* worker: none, run, stored (result written, not yet signalled), out (signalled)
          res, ab, ep, sawAb, stuck, row, runOut, epoch, order
v == <<pc, w, res, ab, ep, sawAb, stuck, row, runOut, epoch, order>>
Init == /\ pc = [r \in Req |-> "idle"] /\ w = [r \in Req |-> "none"] /\ res = [r \in Req |-> FALSE]
        /\ ab = [r \in Req |-> FALSE] /\ ep = [r \in Req |-> 0] /\ sawAb = [r \in Req |-> FALSE]
        /\ stuck = 0 /\ row = 0 /\ runOut = 0 /\ epoch = 0 /\ order = {}
Refuses == stuck >= StuckCap \/ row >= WedgeRun
InFlight == {r \in Req : pc[r] \in {"wait", "grace"}}
\* Requests differ only in name, so they start in number order: every other order is the same run renamed.
Start(r) == /\ pc[r] = "idle" /\ (Serial => InFlight = {}) /\ \A q \in Req : q < r => pc[q] # "idle"
            /\ IF Refuses THEN pc' = [pc EXCEPT ![r] = "refused"] /\ w' = w
                          ELSE pc' = [pc EXCEPT ![r] = "wait"] /\ w' = [w EXCEPT ![r] = "run"]
            /\ UNCHANGED <<res, ab, ep, sawAb, stuck, row, runOut, epoch, order>>
Store(r) == /\ w[r] = "run" /\ res' = [res EXCEPT ![r] = TRUE] /\ sawAb' = [sawAb EXCEPT ![r] = ab[r]]
            /\ w' = [w EXCEPT ![r] = "stored"] /\ UNCHANGED <<pc, ab, ep, stuck, row, runOut, epoch, order>>
Return(r) == /\ w[r] = "stored" /\ w' = [w EXCEPT ![r] = "out"]
             /\ IF ~sawAb[r] THEN UNCHANGED <<stuck, row, runOut, epoch>>
                ELSE /\ stuck' = stuck - 1
                     /\ IF ep[r] = epoch
                          THEN IF runOut = 1 THEN row' = 0 /\ runOut' = 0 /\ epoch' = epoch + 1
                                             ELSE runOut' = runOut - 1 /\ UNCHANGED <<row, epoch>>
                          ELSE UNCHANGED <<row, runOut, epoch>>
             /\ UNCHANGED <<pc, res, ab, ep, sawAb, order>>
InTime(r) == /\ pc[r] = "wait" /\ w[r] = "out" /\ pc' = [pc EXCEPT ![r] = "answered"]
             /\ row' = 0 /\ runOut' = 0 /\ epoch' = epoch + 1 /\ UNCHANGED <<w, res, ab, ep, sawAb, stuck, order>>
Deadline(r) == pc[r] = "wait" /\ pc' = [pc EXCEPT ![r] = "grace"] /\ UNCHANGED <<w, res, ab, ep, sawAb, stuck, row, runOut, epoch, order>>
Late(r) == /\ pc[r] = "grace" /\ (w[r] = "out" \/ res[r]) /\ pc' = [pc EXCEPT ![r] = "late"]
           /\ UNCHANGED <<w, res, ab, ep, sawAb, stuck, row, runOut, epoch, order>>
Abandon(r) == /\ pc[r] = "grace" /\ ~res[r] /\ pc' = [pc EXCEPT ![r] = "abandoned"]
              /\ ab' = [ab EXCEPT ![r] = TRUE] /\ ep' = [ep EXCEPT ![r] = epoch]
              /\ stuck' = stuck + 1 /\ row' = row + 1 /\ runOut' = runOut + 1 /\ UNCHANGED <<w, res, sawAb, epoch, order>>
Next == \E r \in Req : Start(r) \/ Store(r) \/ Return(r) \/ InTime(r) \/ Deadline(r) \/ Late(r) \/ Abandon(r)
Spec == Init /\ [][Next]_v
Out == {r \in Req : ab[r] /\ w[r] # "out"}
NeverNegative == stuck >= 0 /\ runOut >= 0 /\ row >= 0
StuckIsExact == stuck = Cardinality(Out)
RunOutIsExact == runOut = Cardinality({r \in Out : ep[r] = epoch})
RefusalHasOneOut == Refuses => stuck > 0          \* the gate never refuses once every request is back
NoValueAfterDeadline == \A r \in Req : pc[r] = "answered" => ~ab[r]
Cap == stuck <= StuckCap + (IF Serial THEN 0 ELSE Cardinality(Req) - 1)
CapSerial == stuck <= StuckCap
AtMostFour == stuck <= 4                        \* for the run with the cap taken away, which must break it
====
