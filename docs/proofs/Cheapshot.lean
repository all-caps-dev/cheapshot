/-!
Lean 4 (core only, no Mathlib). Proofs about three pure pieces of cheapshot. Each definition is a
hand translation of the Swift named above it; the proofs hold for the translation.
-/
namespace Cheapshot

/-! ## `Bands.plan` (Sources/CheapshotPortable/OCR/Bands.swift)
`H` image height, `B` band height, `O` overlap, `e` edge, all in pixels, for every size. -/
section Bands
variable (H B O : Nat)

/-- The `while` loop from top `t`, then the band anchored to the bottom. -/
def tops (h : O < B) (t : Nat) : List Nat :=
  if t + B < H then t :: tops h (t + (B - O)) else [H - B]
termination_by H - t
decreasing_by omega

def plan (h : O < B) : List Nat := if B < H then tops H B O h 0 else []

/-- Every band lies inside the image. -/
theorem tops_inside (h : O < B) (hH : B ≤ H) (t : Nat) : ∀ x ∈ tops H B O h t, x + B ≤ H := by
  fun_induction tops H B O h t with
  | case1 t ht ih => intro x hx; rcases List.mem_cons.mp hx with rfl | hx; omega; exact ih x hx
  | case2 t ht => intro x hx; simp at hx; omega

theorem plan_inside (h : O < B) : ∀ x ∈ plan H B O h, x + B ≤ H := by
  unfold plan; split
  · exact tops_inside H B O h (by omega) 0
  · simp

/-- Every row from the first top on is in some band. -/
theorem tops_cover (h : O < B) (hH : B ≤ H) (t : Nat) (ht : t ≤ H - B + (B - O)) (y : Nat)
    (hy : y < H) (hty : t ≤ y ∨ H - B ≤ y) : ∃ x ∈ tops H B O h t, x ≤ y ∧ y < x + B := by
  fun_induction tops H B O h t with
  | case1 t hlt ih =>
    by_cases hb : t ≤ y ∧ y < t + B
    · exact ⟨t, by simp, hb⟩
    · obtain ⟨x, hx, hxy⟩ := ih (by omega) (by omega)
      exact ⟨x, by simp [hx], hxy⟩
  | case2 t hge => exact ⟨H - B, by simp, by omega, by omega⟩

/-- No row of a banded image is left out. -/
theorem plan_covers (h : O < B) (hH : B < H) (y : Nat) (hy : y < H) :
    ∃ x ∈ plan H B O h, x ≤ y ∧ y < x + B := by
  unfold plan; simp only [hH, ite_true]
  exact tops_cover H B O h (by omega) 0 (by omega) y hy (by omega)

/-- `isCut` is false: the line `[a, b]` keeps `e` pixels from every band edge that is not the image's own. -/
def uncut (e x a b : Nat) : Prop := (x = 0 ∨ x + e ≤ a) ∧ (x + B = H ∨ b + e ≤ x + B)

theorem tops_seam (h : O < B) (hH : B ≤ H) (e a b t : Nat) (hab : a ≤ b) (_hb : b ≤ H)
    (hline : b - a + 2 * e ≤ O) (ha : t = 0 ∨ t + e ≤ a) (ht : t ≤ H - B + (B - O)) :
    ∃ x ∈ tops H B O h t, uncut H B e x a b := by
  fun_induction tops H B O h t with
  | case1 t hlt ih =>
    by_cases hfit : b + e ≤ t + B
    · exact ⟨t, by simp, ha, Or.inr hfit⟩
    · obtain ⟨x, hx, hu⟩ := ih (by omega) (by omega)
      exact ⟨x, by simp [hx], hu⟩
  | case2 t hge => exact ⟨H - B, by simp, by omega, by omega⟩

/-- The seam property: a line up to `overlap - 2 * edge` tall is whole, clear of the cut margin, in some band. -/
theorem plan_seam (h : O < B) (hH : B < H) (e a b : Nat) (hab : a ≤ b) (hb : b ≤ H)
    (hline : b - a + 2 * e ≤ O) : ∃ x ∈ plan H B O h, uncut H B e x a b := by
  unfold plan; simp only [hH, ite_true]
  exact tops_seam H B O h (by omega) e a b 0 hab hb hline (Or.inl rfl) (by omega)

/-- Multiplying every length by `k` multiplies every top by `k`. So `plan_seam` at `k * H, k * B, k * O,
k * e` is the seam property for line edges at any multiple of `1/k` pixel, not only whole pixels. -/
theorem tops_scale (h : O < B) (k : Nat) (hk : 0 < k) (_hH : B ≤ H) (t : Nat) :
    tops (k * H) (k * B) (k * O) (Nat.mul_lt_mul_of_pos_left h hk) (k * t) = (tops H B O h t).map (k * ·) := by
  fun_induction tops H B O h t with
  | case1 t hlt ih =>
    rw [tops]
    have hl : k * t + k * B < k * H := by rw [← Nat.mul_add]; exact Nat.mul_lt_mul_of_pos_left hlt hk
    have hs : k * t + (k * B - k * O) = k * (t + (B - O)) := by rw [← Nat.mul_sub, ← Nat.mul_add]
    simp only [hl, ite_true, hs, List.map_cons]; rw [ih]
  | case2 t hge =>
    rw [tops]
    have hl : ¬ k * t + k * B < k * H := by
      rw [← Nat.mul_add]; exact Nat.not_lt.mpr (Nat.mul_le_mul_left k (Nat.not_lt.mp hge))
    simp [hl, Nat.mul_sub]

end Bands

theorem tops_length (H t : Nat) : (tops H 512 192 (by decide) t).length = (H - 512 - t + 319) / 320 + 1 := by
  fun_induction tops H 512 192 (by decide) t with
  | case1 t hlt ih => simp only [List.length_cons, ih]; omega
  | case2 t hge => simp; omega

/-- With cheapshot's 512, 192 and 40: the plan is refused (more than 40 bands) exactly above 12,992 pixels. -/
theorem plan_length (H : Nat) : (plan H 512 192 (by decide)).length ≤ 40 ↔ H ≤ 12992 := by
  unfold plan; split
  · rw [tops_length]; omega
  · simp; omega

/-- The shipped constants: any line up to 186 px tall is uncut in some band. -/
theorem shipped_seam (H a b : Nat) (hH : 512 < H) (hab : a ≤ b) (hb : b ≤ H) (hl : b - a ≤ 186) :
    ∃ x ∈ plan H 512 192 (by decide), uncut H 512 3 x a b :=
  plan_seam H 512 192 (by decide) hH 3 a b hab hb (by omega)

/-- 186 is the most, also for fractions of a pixel. In units of `1/k` pixel, the line from just above row 323 to
just below row 509 (186 + 2/k px tall) on a 2,000 px image is cut in every band, for every `k`. -/
theorem seam_is_tight (k : Nat) (hk : 0 < k) :
    ¬ ∃ x ∈ plan (k * 2000) (k * 512) (k * 192) (Nat.mul_lt_mul_of_pos_left (by decide) hk),
      uncut (k * 2000) (k * 512) (k * 3) x (323 * k - 1) (509 * k + 1) := by
  have hp : plan (k * 2000) (k * 512) (k * 192) (Nat.mul_lt_mul_of_pos_left (by decide) hk)
      = [0, 320, 640, 960, 1280, 1488].map (k * ·) := by
    unfold plan
    rw [ite_eq_left (Nat.mul_lt_mul_of_pos_left (by decide) hk)]
    have := tops_scale 2000 512 192 (by decide) k hk (by decide) 0
    rw [Nat.mul_zero] at this; rw [this]; simp [tops]
  rw [hp]
  simp only [List.map_cons, List.map_nil, List.mem_cons, List.not_mem_nil, or_false, uncut]
  rintro ⟨x, rfl | rfl | rfl | rfl | rfl | rfl, h1, h2⟩ <;> omega

/-! ## `Redactor.correctedCounts` (Sources/CheapshotPortable/Redaction/Redactor.swift)
A dictionary is a function to `Option Int`. -/
section Counts
variable {N : Type}

def lowered (counts owed : N → Option Int) (n : N) : Option Int :=
  match counts n with
  | none => none
  | some c => if c > 0 then (match owed n with
      | none => some c
      | some k => if c > k then some (c - k) else none) else none

def shown (counts : N → Option Int) (n : N) : Option Int :=
  match counts n with | none => none | some c => if c > 0 then some c else none

def Empty' (f : N → Option Int) : Prop := ∀ n, f n = none

open Classical in
noncomputable def corrected (counts owed : N → Option Int) : N → Option Int :=
  if ¬ Empty' (lowered counts owed) ∨ Empty' counts then lowered counts owed
  else if Empty' (shown counts) then fun n => (counts n).map (max · 1) else shown counts

/-- A report that names something is never turned into an empty one, and an empty one stays empty. -/
theorem corrected_empty_iff (counts owed : N → Option Int) :
    Empty' (corrected counts owed) ↔ Empty' counts := by
  unfold corrected
  have hl : Empty' counts → Empty' (lowered counts owed) := fun h n => by simp [lowered, h n]
  split
  · rename_i h; constructor
    · intro he; rcases h with h | h; exact absurd he h; exact h
    · exact hl
  · rename_i h; simp only [not_or, Classical.not_not] at h
    split
    · constructor
      · intro he n; have := he n; simpa using this
      · intro he; exact absurd he h.2
    · rename_i hs; exact ⟨fun he => absurd he hs, fun he => absurd he h.2⟩

/-- No count is left below one. -/
theorem corrected_pos (counts owed : N → Option Int) (n : N) (v : Int)
    (h : corrected counts owed n = some v) : 1 ≤ v := by
  unfold corrected at h; split at h
  · unfold lowered at h; repeat' split at h
    all_goals first | (simp at h; done) | (simp at h; omega)
  · split at h
    · simp at h; obtain ⟨c, _, rfl⟩ := h; omega
    · unfold shown at h; repeat' split at h
      all_goals first | (simp at h; done) | (simp at h; omega)

/-- No name is added, and with nothing negative owed no count goes up, but for the lift to one. -/
theorem corrected_le (counts owed : N → Option Int) (howed : ∀ n k, owed n = some k → 0 ≤ k) (n : N) (v : Int)
    (h : corrected counts owed n = some v) : ∃ c, counts n = some c ∧ v ≤ max c 1 := by
  unfold corrected at h; split at h
  · unfold lowered at h
    cases hc : counts n with
    | none => simp [hc] at h
    | some c =>
      cases ho : owed n with
      | none => simp [hc, ho] at h; exact ⟨c, rfl, by omega⟩
      | some k => have := howed n k ho; simp [hc, ho] at h; exact ⟨c, rfl, by omega⟩
  · split at h
    · simp at h; obtain ⟨c, hc, rfl⟩ := h; exact ⟨c, hc, by omega⟩
    · unfold shown at h
      cases hc : counts n with
      | none => simp [hc] at h
      | some c => simp [hc] at h; exact ⟨c, rfl, by omega⟩
end Counts

/-! ## `Tokens.resizedSize` (Sources/CheapshotPortable/Tokens.swift)
`short` is the rounded short edge as any function of the long one, so rounding does not matter here. -/
section Tokens
def patches (w h : Nat) : Nat := ((w + 27) / 28) * ((h + 27) / 28)
def fits (E T w h : Nat) : Prop := (w - 1) / 28 + 1 ≤ E / 28 ∧ (h - 1) / 28 + 1 ≤ E / 28 ∧ ((w - 1) / 28 + 1) * ((h - 1) / 28 + 1) ≤ T
instance (E T w h : Nat) : Decidable (fits E T w h) := by unfold fits; infer_instance

def search (E T : Nat) (short : Nat → Nat) (lo hi : Nat) : Nat :=
  if lo + 1 < hi then
    let mid := (lo + hi) / 2
    if fits E T mid (short mid) then search E T short mid hi else search E T short lo mid
  else lo
termination_by hi - lo
decreasing_by all_goals omega

/-- The search returns a size that fits, and one pixel longer does not. -/
theorem search_spec (E T : Nat) (short : Nat → Nat) (lo hi : Nat) (hlt : lo < hi)
    (hlo : fits E T lo (short lo)) (hhi : ¬ fits E T hi (short hi)) :
    fits E T (search E T short lo hi) (short (search E T short lo hi)) ∧
    ¬ fits E T (search E T short lo hi + 1) (short (search E T short lo hi + 1)) := by
  fun_induction search E T short lo hi with
  | case1 lo hi h mid hm ih => exact ih (by omega) hm hhi
  | case2 lo hi h mid hm ih => exact ih (by omega) hlo hm
  | case3 lo hi h => have : hi = lo + 1 := by omega
                     subst this; exact ⟨hlo, hhi⟩

/-- A size that fits never costs more than the tier's cap. -/
theorem fits_cap (E T w h : Nat) (hw : 0 < w) (hh : 0 < h) (hf : fits E T w h) : patches w h ≤ T := by
  have e1 : (w + 27) / 28 = (w - 1) / 28 + 1 := by omega
  have e2 : (h + 27) / 28 = (h - 1) / 28 + 1 := by omega
  unfold patches; rw [e1, e2]; exact hf.2.2
/-- `resizedSize` for a wide image that does not fit as it is: the search from `lo = 1` and `hi = min(width, maxEdge + 1)`.
The two facts it needs about rounding: a long edge of 1 has a short edge of 1, and the full width has the full height. -/
theorem resized_spec (E T : Nat) (short : Nat → Nat) (w h : Nat) (hE : 28 ≤ E) (hT : 1 ≤ T) (hw : 0 < w)
    (h1 : short 1 = 1) (hfull : short w = h) (hn : ¬ fits E T w h) :
    let s := search E T short 1 (min w (E + 1))
    fits E T s (short s) ∧ ¬ fits E T (s + 1) (short (s + 1)) := by
  have hone : fits E T 1 1 := by unfold fits; omega
  have hw2 : w ≠ 1 := by rintro rfl; rw [← hfull, h1] at hn; exact hn hone
  apply search_spec
  · omega
  · rw [h1]; exact hone
  · by_cases hc : w ≤ E + 1
    · rw [Nat.min_eq_left hc, hfull]; exact hn
    · rw [Nat.min_eq_right (by omega)]; unfold fits; omega
end Tokens
end Cheapshot
