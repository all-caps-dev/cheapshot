/-! `Layout.readingOrder` (Sources/CheapshotPortable/OCR/Layout.swift): is its comparison a strict weak order?

A line's sort key is its row, its left edge and its top. Rows are integers, and every non-finite top gets
the same last row. The left edge has NaN and both infinities sent to +∞ already. The top is compared raw. -/
namespace Order

/-- A CGFloat as the comparison sees it. Finite values are any integers: only their order matters. -/
inductive Val | nan | ninf | fin (n : Int) | pinf
  deriving DecidableEq, Repr

/-- IEEE `<`: false whenever either side is NaN. -/
def Val.lt : Val → Val → Bool
  | .nan, _ | _, .nan => false
  | .ninf, .ninf => false
  | .ninf, _ => true
  | .fin _, .ninf => false
  | .fin a, .fin b => a < b
  | .fin _, .pinf => true
  | .pinf, _ => false

/-- Two lines the comparison calls equal: neither is before the other. -/
def tied (lt : α → α → Bool) (a b : α) : Prop := lt a b = false ∧ lt b a = false

/-- As the source has it: lines with the same row and left edge fall to the raw tops. "Tied" is not transitive:
-∞ ties with NaN, NaN ties with +∞, and -∞ is before +∞. So the result can depend on the input order. -/
theorem raw_tops_are_not_an_order :
    tied Val.lt .ninf .nan ∧ tied Val.lt .nan .pinf ∧ Val.lt .ninf .pinf = true := by
  simp [tied, Val.lt]

/-- Sends NaN and both infinities to one last value, as `left` does. `none` is that value. -/
def Val.key : Val → Option Int
  | .fin n => some n
  | _ => none

/-- A comparison that is an order: row, left edge, then `left(p.top) < left(q.top)`, every non-finite top last.
The source does not use it: see the README. -/
structure Line where
  row : Int
  left : Option Int
  top : Val

def before : Option Int → Option Int → Prop
  | some a, some b => a < b
  | some _, none => True
  | none, _ => False

def lt (p q : Line) : Prop :=
  p.row < q.row ∨ (p.row = q.row ∧
    (before p.left q.left ∨ (p.left = q.left ∧ before p.top.key q.top.key)))

theorem before_irrefl (a) : ¬ before a a := by cases a <;> simp [before]
theorem before_trans {a b c} : before a b → before b c → before a c := by
  cases a <;> cases b <;> cases c <;> simp [before]; omega
theorem before_total (a b) : before a b ∨ a = b ∨ before b a := by
  cases a <;> cases b <;> simp [before]; omega

/-- No line is before itself. -/
theorem lt_irrefl (p : Line) : ¬ lt p p := by
  simp [lt, before_irrefl]

/-- That comparison is transitive. -/
theorem lt_trans {p q r : Line} (h1 : lt p q) (h2 : lt q r) : lt p r := by
  unfold lt at *
  rcases h1 with h1 | ⟨e1, h1 | ⟨f1, h1⟩⟩ <;> rcases h2 with h2 | ⟨e2, h2 | ⟨f2, h2⟩⟩
  all_goals first
    | (left; omega)
    | (right; refine ⟨by omega, ?_⟩)
  all_goals first
    | (left; exact before_trans h1 h2)
    | (left; rw [f1]; exact h2)
    | (left; rw [← f2]; exact h1)
    | (right; exact ⟨by rw [f1, f2], before_trans h1 h2⟩)

/-- Two lines tie exactly when row, left edge and cleaned-up top are all the same. -/
theorem tied_iff (p q : Line) :
    (¬ lt p q ∧ ¬ lt q p) ↔ p.row = q.row ∧ p.left = q.left ∧ p.top.key = q.top.key := by
  constructor
  · intro ⟨h1, h2⟩
    unfold lt at h1 h2
    have hr : p.row = q.row := by
      rcases Int.lt_trichotomy p.row q.row with h | h | h
      · exact absurd (.inl h) h1
      · exact h
      · exact absurd (.inl h) h2
    have hl : p.left = q.left := by
      rcases before_total p.left q.left with h | h | h
      · exact absurd (.inr ⟨hr, .inl h⟩) h1
      · exact h
      · exact absurd (.inr ⟨hr.symm, .inl h⟩) h2
    refine ⟨hr, hl, ?_⟩
    rcases before_total p.top.key q.top.key with h | h | h
    · exact absurd (.inr ⟨hr, .inr ⟨hl, h⟩⟩) h1
    · exact h
    · exact absurd (.inr ⟨hr.symm, .inr ⟨hl.symm, h⟩⟩) h2
  · rintro ⟨hr, hl, ht⟩
    simp [lt, hr, hl, ht, before_irrefl]

/-- So "tied" is transitive too: with `lt_irrefl` and `lt_trans`, a strict weak order, which is what
Swift's `sorted(by:)` asks for. -/
theorem tied_trans {p q r : Line} (h1 : ¬ lt p q ∧ ¬ lt q p) (h2 : ¬ lt q r ∧ ¬ lt r q) :
    ¬ lt p r ∧ ¬ lt r p := by
  rw [tied_iff] at *
  exact ⟨h1.1.trans h2.1, h1.2.1.trans h2.2.1, h1.2.2.trans h2.2.2⟩

end Order
