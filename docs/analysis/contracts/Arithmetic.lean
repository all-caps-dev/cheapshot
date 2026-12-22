import Std

-- Pure arithmetic lemmas for the 88f65a3 implementations, not a Swift compiler proof.
namespace Cheapshot
-- Tokens.patches and the overflow-safe test in resizedSize.fits agree.
theorem patch_count (w : Nat) (positive : 0 < w) :
    (w - 1) / 28 + 1 = (w + 27) / 28 := by omega

theorem padded_edge (w e : Nat) (positive : 0 < w) :
    ((w - 1) / 28 + 1 ≤ e / 28) ↔ (((w + 27) / 28) * 28 ≤ e) := by omega

-- The search never multiplies patch counts larger than 92.
theorem patch_product (x y : Nat) (hx : x ≤ 2576 / 28) (hy : y ≤ 2576 / 28) :
    x*y ≤ 8464 := by
  exact Nat.mul_le_mul hx hy

-- A monotone fits predicate and a fitting lower, failing upper bound.
-- One step preserves the bracket and strictly decreases its natural-number width.
theorem bisect (fits : Nat → Prop) (lo hi : Nat)
    (gap : lo + 1 < hi) (l : fits lo) (h : ¬ fits hi) :
    let m := (lo + hi) / 2
    (fits m → fits m ∧ ¬ fits hi ∧ hi - m < hi - lo) ∧
    (¬ fits m → fits lo ∧ ¬ fits m ∧ m - lo < hi - lo) := by
  dsimp
  exact ⟨fun yes => ⟨yes, h, by omega⟩, fun no => ⟨l, no, by omega⟩⟩

theorem largest (fits : Nat → Prop) (mono : ∀ a b, a ≤ b → fits b → fits a)
    (lo hi : Nat) (done : hi = lo + 1) (l : fits lo) (h : ¬ fits hi) :
    fits lo ∧ ∀ n, fits n → n ≤ lo := by
  refine ⟨l, ?_⟩
  intro n hn
  apply Classical.byContradiction
  intro bigger
  exact h (mono hi n (by omega) hn)

-- BlankCheck.isBlank. The count guard implies a complete last pixel.
theorem pixel_bounds (pixels i : Nat) (atPixel : i % 4 = 0) (inside : i < pixels * 4) :
    i + 3 < pixels * 4 := by omega

-- A bound on any two values of a channel, given the first-pixel tests.
theorem channel_spread (x y first t : Int)
    (hx : -(min t 2) ≤ x - first ∧ x - first ≤ min t 2)
    (hy : -(min t 2) ≤ y - first ∧ y - first ≤ min t 2) :
    -4 ≤ x - y ∧ x - y ≤ 4 := by omega

theorem spread_two_is_false :
    ∃ x y first : Nat, x ≤ 255 ∧ y ≤ 255 ∧ x + 2 = first ∧ first + 2 = y ∧ y - x > 2 :=
  ⟨98,102,100,by decide⟩

-- CI: stride 2 from lane 0 or 1 visits every slot exactly once.
theorem worker_index (i : Nat) :
    i % 2 < 2 ∧ i % 2 + 2 * (i / 2) = i := by omega

theorem worker_unique (i j a b : Nat) (ha : a < 2) (hb : b < 2)
    (same : a + 2*i = b + 2*j) : a = b ∧ i = j := by omega
end Cheapshot
