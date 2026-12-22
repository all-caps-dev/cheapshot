# Python, Z3. Facts about Masker.covered, painted, dedupe and coveredByPaint in real arithmetic
# (Sources/CheapshotCore/Mask/Masker.swift). The Swift uses Doubles, so rounding is not covered.
from z3 import *
def ceil(x): return -ToInt(-x)
def pad(h): return If(ceil(h/5) > 4, ToReal(ceil(h/5)), RealVal(4))   # a fifth of the height, at least 4
def box(n): return Reals(f"{n}x0 {n}y0 {n}x1 {n}y1")
def ok(b): return And(b[0] < b[2], b[1] < b[3])
def inside(a, b, s=0): return And(a[0] >= b[0]-s, a[1] >= b[1]-s, a[2] <= b[2]+s, a[3] <= b[3]+s)
def painted(b):                                                      # integral grows outwards
    p = pad(b[3]-b[1]); return [ToReal(ToInt(b[0]-p)), ToReal(ToInt(b[1]-p)), ToReal(ceil(b[2]+p)), ToReal(ceil(b[3]+p))]
wrong = 0
def prove(name, hyp, goal, holds=True):
    """Checks one claim. `holds=False` is a claim known to be false: then a counterexample is what must come out."""
    global wrong
    s = Solver(); s.set("timeout", 50000); s.add(*hyp, Not(goal)); r = s.check()
    ok = r == (unsat if holds else sat); wrong += not ok
    print(f"{'ok  ' if ok else 'FAIL'}  {name}: {'proved' if r == unsat else 'counterexample' if r == sat else r}")
    if r == sat:
        m = s.model(); print("       ", ", ".join(f"{d}={m[d]}" for d in sorted(m.decls(), key=str)))
r, b = box("r"), box("b"); W, H = Ints("W H")
up = lambda n, h: And(n-1 < h/5, h/5 <= n)                           # n is h/5 rounded up
most = lambda n: ToReal(If(n > 4, n, IntVal(4)))
def grow(q, p): return [ToReal(ToInt(q[0]-p)), ToReal(ToInt(q[1]-p)), ToReal(ceil(q[2]+p)), ToReal(ceil(q[3]+p))]
def clip(q): return [If(q[0] < 0, RealVal(0), q[0]), If(q[1] < 0, RealVal(0), q[1]), If(q[2] > ToReal(W), ToReal(W), q[2]), If(q[3] > ToReal(H), ToReal(H), q[3])]
half = RealVal("0.5"); wide = [r[0]-3.5, r[1]-3.5, r[2]+3.5, r[3]+3.5]
prove("a box one dedupe drops is painted by the box that covers it, 3.5 px past every side, up to the image edge",
      [ok(r), ok(b), W > 0, H > 0, inside(r, b, half)], inside(clip(wide), clip(painted(b))))
prove("the padded inner box stays inside the padded outer one, with the half pixel of slack", [ok(r), ok(b), inside(r, b, half)],
      inside(painted(r), painted(b)), holds=False)
n1, n2 = Ints("n1 n2"); hr, hb = r[3]-r[1], b[3]-b[1]
prove("with that slack, step 1: the dropped box has at most 1 px more padding", [hr > 0, hb > 0, hr <= hb+1, up(n1, hr), up(n2, hb)], most(n1) <= most(n2)+1)
q1, q2 = Reals("q1 q2")
prove("with that slack, step 2: then at most 2 px of padding is lost on any side", [ok(r), ok(b), inside(r, b, half), q1 > 0, q2 > 0, q1 <= q2+1], inside(grow(r, q1), grow(b, q2), 2))
# split in two, since Z3 does not settle it whole: the padding grows with height, then containment for any two such paddings
h1, h2, p1, p2 = Reals("h1 h2 p1 p2")
prove("the same with no slack, step 1: a taller box never has less padding", [h1 > 0, h1 <= h2, up(n1, h1), up(n2, h2)], most(n1) <= most(n2))
prove("the same with no slack, step 2: then the padded inner box is inside", [ok(r), ok(b), inside(r, b), p1 <= p2, p1 > 0], inside(grow(r, p1), grow(b, p2)))
px, py = Ints("px py"); X, Y = ToReal(px), ToReal(py)
prove("every image pixel that a box touches is filled", [ok(b), W > 0, H > 0, px >= 0, py >= 0, px < W, py < H,
      X < b[2], X+1 > b[0], Y < b[3], Y+1 > b[1]], (lambda c: And(c[0] <= X, X+1 <= c[2], c[1] <= Y, Y+1 <= c[3]))(clip(painted(b))))
# minus(a, b): a point of a outside b is in one of the four parts
a = box("a"); x, y = Reals("x y")
i = [If(a[0] > b[0], a[0], b[0]), If(a[1] > b[1], a[1], b[1]), If(a[2] < b[2], a[2], b[2]), If(a[3] < b[3], a[3], b[3])]
inn = lambda q: And(q[0] <= x, x <= q[2], q[1] <= y, y <= q[3])
parts = [[a[0], a[1], a[2], i[1]], [a[0], i[3], a[2], a[3]], [a[0], i[1], i[0], i[3]], [i[2], i[1], a[2], i[3]]]
prove("where two boxes overlap, coveredByPaint's minus loses no point outside the paint", [ok(a), ok(b), i[0] < i[2], i[1] < i[3], inn(a), Not(inn(b))],
      Or([And(inn(q), q[0] < q[2], q[1] < q[3]) for q in parts]))
raise SystemExit(1 if wrong else 0)
