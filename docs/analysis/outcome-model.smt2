; Pure RedactOutcome decision over mathematical integers (no arithmetic in Swift).
(set-logic QF_LIA)
(declare-const checked Int)
(declare-const seen Int)
(declare-const boxes Int)
(declare-const shot Bool)
(declare-const retried Bool)
(declare-const blank Bool)
(declare-const settled Bool)
(declare-const verified Bool)
(declare-const clean Bool)
(declare-const allowPhoto Bool)
(declare-const allowBlank Bool)

; Mirror the source's early returns. Collapse all refusals to 0.
(define-fun malformed () Bool
  (or (< checked 0) (< seen 0) (< boxes 0) (< seen checked)))
(define-fun unread () Bool (and (or shot retried) (= checked 0) (= boxes 0)))
(define-fun exception () Bool (and blank (= seen 0) allowBlank))
(define-fun preflight () Bool
  (or malformed (and unread (not exception))
      (and (not shot) (= seen 0) (= boxes 0) (not allowPhoto))))
(define-fun decision () Int
  (ite preflight 0
  (ite (not settled) 0
  (ite (not verified) 0
  (ite (not clean) 0
  (ite (and unread exception) 4
  (ite (> boxes 0) 1
  (ite (and (not shot) (= seen 0)) 3 2))))))))

; Independent table in outcome-model.md, without priority between rows.
(define-fun eligible () Bool
  (and (<= 0 checked) (<= checked seen) (>= boxes 0) settled verified clean))
(define-fun readable () Bool (or (> checked 0) (not (or shot retried))))
(define-fun emptyOK () Bool (or shot allowPhoto))
(define-fun masked () Bool (and eligible (> boxes 0)))
(define-fun noMatches () Bool (and eligible (= boxes 0) readable (> seen 0)))
(define-fun noText () Bool (and eligible (= boxes 0) readable (= seen 0) emptyOK))
(define-fun wroteBlank () Bool
  (and eligible (= boxes 0) (not readable) (= seen 0) emptyOK blank allowBlank))

; Any discrepancy, including overlapping or missing reasons, is a witness.
(push 1)
(assert (not (and (= (= decision 1) masked)
                  (= (= decision 2) noMatches)
                  (= (= decision 3) noText)
                  (= (= decision 4) wroteBlank)
                  (= (= decision 0) (not (or masked noMatches noText wroteBlank))))))
(check-sat) ; unsat
(pop 1)

; Reachability check. The blank exception alone does not guarantee writing.
(assert (and eligible unread exception (= decision 0)))
(check-sat) ; sat
(get-value (checked seen boxes shot retried blank allowPhoto allowBlank))
