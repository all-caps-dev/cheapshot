import Std

namespace Boundaries

-- A host must check both the read exit status and the result shape.
-- Runner.runImages can emit a JSON payload before returning failure.
def exitCode (emitOK : Bool) (failures : Nat) : Nat :=
  if !emitOK then 1 else if failures > 0 then 1 else 0

theorem zeroExit (emitOK : Bool) (failures : Nat) :
    exitCode emitOK failures = 0 ↔ emitOK = true ∧ failures = 0 := by
  cases emitOK <;> simp [exitCode]

theorem payloadInsufficient : exitCode true 1 = 1 := by decide

-- Ordered, all-or-nothing replacement of a sequence of input items.
-- None stands for a failed conversion. Some stands for a ready text item.
def collect : List (Option String) → Option (List String)
  | [] => some []
  | none :: _ => none
  | some x :: xs => (collect xs).map (x :: ·)

theorem exactlyOnce (inputs : List (Option String)) (output : List String) :
    collect inputs = some output ↔ inputs = output.map some := by
  induction inputs generalizing output with
  | nil => cases output <;> simp [collect]
  | cons x xs ih =>
    cases x <;> cases output <;> simp [collect, ih] <;> exact and_comm

-- First pass only. Both parts see the complete compiled list for cue lookahead
-- and use global indices. Initialize before this fold and finalize after it.
theorem ruleSplit {State Rule : Type}
    (step : List Rule → State → Nat → State) (s : State) (custom builtin : List Rule) :
    let all := custom ++ builtin
    let run := step all
    (List.range all.length).foldl run s =
      ((List.range builtin.length).map (custom.length + ·)).foldl run
        ((List.range custom.length).foldl run s) := by
  simp only [List.length_append, List.range_add, List.foldl_append]

-- A successful append writes the entire supplied batch. The optional repair
-- newline belongs to the prefix, never to a JSON record in the batch.
def encode (rows : List (List Nat)) : List Nat :=
  rows.flatMap (fun row => row ++ [10])

theorem orderedBatch (a b : List (List Nat)) :
    encode (a ++ b) = encode a ++ encode b := by simp [encode]

theorem trailingNewline (rows : List (List Nat)) (last : List Nat) :
    encode (rows ++ [last]) = encode rows ++ last ++ [10] := by
  simp [encode]

end Boundaries

namespace Boundaries

-- Model Ledger.append(contentsOf:), with a known final byte and at least one row.
def repair (needsLF : Bool) : List Nat := if needsLF then [10] else []

-- Two writers sampled the same old tail, each then wrote a complete batch.
-- The byte sequence shows where a redundant LF can occur between batches.
theorem staleTail (prior : List Nat) (needsLF : Bool)
    (a b : List (List Nat)) (last : List Nat) :
    prior ++ repair needsLF ++ encode (a ++ [last]) ++ repair needsLF ++ encode b =
    prior ++ repair needsLF ++ encode a ++ last ++ [10] ++
      (if needsLF then [10] else []) ++ encode b := by
  rw [trailingNewline]
  simp [repair, List.append_assoc]

-- With a complete first write, the serial second batch never needs repair.
-- A writer using the stale sample inserts exactly one extra LF if it was needed.
theorem staleVsSerial (prior : List Nat) (needsLF : Bool)
    (a b : List (List Nat)) (last : List Nat) :
    let first := prior ++ repair needsLF ++ encode (a ++ [last])
    let second := encode b
    first ++ repair needsLF ++ second =
      if needsLF then first ++ [10] ++ second else first ++ second := by
  cases needsLF <;> simp [repair]

-- A short write can leave a complete line and a fragment despite reporting failure.
theorem shortWrite :
    let bytes := encode [[49], [50, 48]]
    3 < bytes.length ∧ bytes.take 3 = [49, 10, 50] := by decide

-- Only a completed read reaches the JSON shape check on the normal hook path.
inductive ReadStep where
  | hookTimeout | binaryTimeout | failed | checkShape
  deriving DecidableEq

def afterRead : Nat → ReadStep
  | 124 => .hookTimeout
  | 125 => .binaryTimeout
  | 0 => .checkShape
  | _ => .failed

theorem statusGate (code : Nat) :
    afterRead code = .checkShape ↔ code = 0 := by
  unfold afterRead
  split <;> simp_all

end Boundaries

namespace Boundaries

-- Layout.textParts models a fence with none, a line with its input index.
def slots (openFence : Bool) (i : Nat) : List Bool → List (Option Nat)
  | [] => if openFence then [none] else []
  | f :: fs => (if f != openFence then [none] else []) ++ some i :: slots f (i+1) fs

theorem orderedSlots (flags : List Bool) (openFence : Bool) (i : Nat) :
    (slots openFence i flags).filterMap id = List.range' i flags.length := by
  induction flags generalizing openFence i with
  | nil => cases openFence <;> rfl
  | cons f fs ih =>
    cases f <;> cases openFence <;> simp [slots, ih, List.range']

end Boundaries
