#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOK="$ROOT/realtexref.tex"
FILTER="$ROOT/realtexref.lua"
TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT

assert_grep() {
  local pattern="$1"
  local haystack="$2"
  local msg="$3"
  if ! grep -Eq "$pattern" <<< "$haystack"; then
    echo "ASSERTION FAILED: $msg" >&2
    echo "  expected pattern: $pattern" >&2
    echo "  in output:" >&2
    echo "$haystack" >&2
    exit 1
  fi
}

assert_not_grep() {
  local pattern="$1"
  local haystack="$2"
  local msg="$3"
  if grep -Eq "$pattern" <<< "$haystack"; then
    echo "ASSERTION FAILED: $msg" >&2
    echo "  unexpected pattern matched: $pattern" >&2
    exit 1
  fi
}

run_tex() {
  local dir="$1"
  local eng="$2"
  shift 2
  local log="$TMPDIR/tex_last.log"
  if ! (cd "$dir" && "$eng" -interaction=nonstopmode "$@" >"$log" 2>&1); then
    echo "TEX FAILED ($eng $*):" >&2
    grep -n -A 5 -B 2 "^!" "$log" >&2 || tail -n 45 "$log" >&2
    exit 1
  fi
}

# ============================================================================
# Suite 1: Article (pdflatex / lualatex / xelatex parity + full feature matrix)
# ============================================================================
echo "[1/5] Article suite (pdflatex, lualatex, xelatex, theorems, equations, cref, proof, include)..."
ART="$TMPDIR/article"
cp -a "$ROOT/tests/cases/article" "$ART"

for eng in pdflatex lualatex xelatex; do
  run_tex "$ART" "$eng" -jobname="paper_$eng" "\input{$HOOK}\input{paper.tex}"
done
diff -u "$ART/paper_pdflatex.realtexref" "$ART/paper_lualatex.realtexref"
diff -u "$ART/paper_pdflatex.realtexref" "$ART/paper_xelatex.realtexref"

# Also verify custom \realtexreffile override
run_tex "$ART" pdflatex "\def\realtexreffile{custom.sidecar}\input{$HOOK}\input{paper.tex}"
diff -u "$ART/paper_pdflatex.realtexref" "$ART/custom.sidecar"

OUT="$(cd "$ART" && pandoc -f latex --wrap=none \
  -L "$FILTER" \
  -M realtexref="$ART/paper_pdflatex.realtexref" \
  -M realtexref-strict=true \
  paper.tex -t markdown)"

# Theorems (labeled, unlabeled, and auto-detected \newtheorem*)
assert_grep '\*\*Theorem 1\.1\*\* \(Main Result\)\.' "$OUT" "Theorem 1.1 header"
assert_grep '\*\*Lemma 1\.2\*\*\.' "$OUT" "Unlabeled Lemma 1.2 header"
assert_grep '\*\*Lemma 1\.3\*\*\.' "$OUT" "Labeled Lemma 1.3 header"
assert_grep '\*Remark\*\.' "$OUT" "Unnumbered Remark header"
assert_not_grep '\*Remark 1\*' "$OUT" "No spurious number on \\newtheorem*"
assert_grep '\*\*Theorem 2\.1\*\*\.' "$OUT" "Theorem 2.1 header"
assert_grep '\*\*Theorem A\.1\*\*\.' "$OUT" "Appendix Theorem A.1 via \\include"
assert_grep '\*\*Lemma A\.2\*\*\.' "$OUT" "Unlabeled Appendix Lemma A.2 via \\include"

# Proof optional title with \ref inside
assert_grep '\*Proof of Theorem.*\[1\.1\]\(#thm:main\)' "$OUT" "Proof optional title ref"

# Cross-references
assert_grep '\[1\]\(#sec:intro\)' "$OUT" "Section ref"
assert_grep '\[\(1\.1\)\]\(#eq:one\)' "$OUT" "Equation eqref"
assert_grep '\[theorem.*1\.1\]\(#thm:main\).*and.*\[lemma.*1\.3\]\(#lem:aux\)' "$OUT" "Mixed cref"
assert_grep '\[Equation.*\(1\.3a\)\]\(#eq:sub:a\)' "$OUT" "Capitalized Cref equation"
assert_grep 'Theorems \[1\.1\]\(#thm:main\).*and \[2\.1\]\(#thm:second\)' "$OUT" "Grouped plural Cref"
assert_grep '\[A\.1\]\(#thm:app\)' "$OUT" "Appendix ref"
assert_grep '\[\(\$\\star\$\)\]\(#eq:star\)' "$OUT" "Custom math tag eqref"

# Equations (labeled, unlabeled, equation*, \tag{$\star$}, subequations+align+\nonumber+unlabeled, split)
assert_grep '\\tag\{1\.1\}' "$OUT" "Labeled equation 1.1 tag"
assert_grep '\\tag\{1\.2\}' "$OUT" "Unlabeled equation 1.2 tag"
assert_grep '\\tag\{1\.3a\}' "$OUT" "Align row 1.3a tag"
assert_grep '\\tag\{1\.3b\}' "$OUT" "Unlabeled align row 1.3b tag"
assert_grep '\\tag\{1\.3c\}' "$OUT" "Align row 1.3c tag"
assert_grep '\\tag\{1\.4\}' "$OUT" "Split equation 1.4 tag"
assert_grep '#eq:one' "$OUT" "Anchor eq:one"
assert_grep '#eq:star' "$OUT" "Anchor eq:star"
assert_grep '#eq:sub' "$OUT" "Anchor eq:sub"
assert_grep '#eq:sub:a' "$OUT" "Anchor eq:sub:a"
assert_grep '#eq:sub:c' "$OUT" "Anchor eq:sub:c"
assert_grep '#eq:split' "$OUT" "Anchor eq:split"

# Native AST header number attributes
NATIVE="$(cd "$ART" && pandoc -f latex \
  -L "$FILTER" \
  -M realtexref="$ART/paper_pdflatex.realtexref" \
  paper.tex -t native)"
assert_grep '\( "preface" , \[ "unnumbered" \] , \[\] \)' "$NATIVE" "Starred section has no number"
assert_grep '\( "sec:intro" , \[\] , \[ \( "number" , "1" \) \] \)' "$NATIVE" "Section 1 number"
assert_grep '\( "unlabeled-second-section" , \[\] , \[ \( "number" , "2" \) \] \)' "$NATIVE" "Unlabeled section 2 number"
assert_grep '\( "sec:sub" , \[\] , \[ \( "number" , "2\.1" \) \] \)' "$NATIVE" "Subsection 2.1 number"
assert_grep '\( "sec:app" , \[\] , \[ \( "number" , "A" \) \] \)' "$NATIVE" "Appendix A number"

# +raw_tex \nameref
RAW_OUT="$(cd "$ART" && pandoc -f latex+raw_tex --wrap=none \
  -L "$FILTER" \
  -M realtexref="$ART/paper_pdflatex.realtexref" \
  paper.tex -t markdown)"
assert_grep '\[Intro\]\(#sec:intro\)' "$RAW_OUT" "+raw_tex \\nameref resolution"

# -M realtexref-tag-equations=false
NOTAG_OUT="$(cd "$ART" && pandoc -f latex --wrap=none \
  -L "$FILTER" \
  -M realtexref="$ART/paper_pdflatex.realtexref" \
  -M realtexref-tag-equations=false \
  paper.tex -t markdown)"
assert_not_grep '\\tag\{1\.1\}' "$NOTAG_OUT" "tag-equations=false suppresses injected \\tag{1.1}"
assert_grep '#eq:one' "$NOTAG_OUT" "tag-equations=false still emits anchor #eq:one"
echo "  PASS"

# ============================================================================
# Suite 2: Book class (\chapter*, \chapter, \appendix, figure, table, enumerate)
# ============================================================================
echo "[2/5] Book suite (chapters, appendix, figure, table, enumerate)..."
BOOK="$TMPDIR/book"
cp -a "$ROOT/tests/cases/book" "$BOOK"
run_tex "$BOOK" pdflatex -jobname=book "\input{$HOOK}\input{book.tex}"
BOOK_OUT="$(cd "$BOOK" && pandoc -f latex --wrap=none \
  -L "$FILTER" \
  -M realtexref="$BOOK/book.realtexref" \
  -M realtexref-strict=true \
  book.tex -t markdown)"
assert_grep '\*\*Theorem 1\.1\*\*\.' "$BOOK_OUT" "Book Theorem 1.1"
assert_grep '\*\*Theorem A\.1\*\*\.' "$BOOK_OUT" "Book unlabeled Appendix Theorem A.1"
assert_grep 'Chapter.*\[1\]\(#ch:found\)' "$BOOK_OUT" "Book Chapter 1 ref"
assert_grep 'Section.*\[1\.1\]\(#sec:basics\)' "$BOOK_OUT" "Book Section 1.1 ref"
assert_grep 'Item.*\[2\]\(#it:two\)' "$BOOK_OUT" "Book Item 2 ref"
assert_grep 'Figure.*\[1\.1\]\(#fig:diag\)' "$BOOK_OUT" "Book Figure 1.1 ref"
assert_grep 'Table.*\[1\.1\]\(#tab:sum\)' "$BOOK_OUT" "Book Table 1.1 ref"
assert_grep 'Appendix.*\[A\]\(#ch:app\)' "$BOOK_OUT" "Book Appendix A ref"
BOOK_NATIVE="$(cd "$BOOK" && pandoc -f latex \
  -L "$FILTER" \
  -M realtexref="$BOOK/book.realtexref" \
  book.tex -t native)"
assert_grep '\( "unlabeled-chapter" , \[\] , \[ \( "number" , "2" \) \] \)' "$BOOK_NATIVE" "Book unlabeled chapter 2 number"
assert_grep '\( "unlabeled-section" , \[\] , \[ \( "number" , "2\.1" \) \] \)' "$BOOK_NATIVE" "Book unlabeled section 2.1 number"
echo "  PASS"

# ============================================================================
# Suite 3: thmtools (\declaretheorem numbered + numbered=no)
# ============================================================================
echo "[3/5] thmtools suite (\\declaretheorem + synthesized headers)..."
THM="$TMPDIR/thmtools"
cp -a "$ROOT/tests/cases/thmtools" "$THM"
run_tex "$THM" pdflatex -jobname=thmtools "\input{$HOOK}\input{thmtools.tex}"
SIDECAR="$(cat "$THM/thmtools.realtexref")"
assert_grep '^T<\|>theorem<\|>1\.1<\|>Theorem<\|>$' "$SIDECAR" "thmtools Theorem 1.1 sidecar"
assert_grep '^T<\|>proposition<\|>1\.1<\|>Proposition<\|>Via Thmtools$' "$SIDECAR" "thmtools Proposition 1.1 sidecar"
assert_grep '^L<\|>p1<\|>1\.1<\|>proposition<\|>Via Thmtools$' "$SIDECAR" "thmtools p1 label kind"
assert_grep '^T<\|>claim<\|><\|>Claim<\|>$' "$SIDECAR" "thmtools unnumbered Claim sidecar"

THM_OUT="$(cd "$THM" && pandoc -f latex --wrap=none \
  -L "$FILTER" \
  -M realtexref="$THM/thmtools.realtexref" \
  -M realtexref-strict=true \
  thmtools.tex -t markdown)"
assert_grep '\*\*Theorem 1\.1\*\*\.' "$THM_OUT" "thmtools synthesized Theorem 1.1 header"
assert_grep '\*\*Proposition 1\.1\*\* \(Via Thmtools\)\.' "$THM_OUT" "thmtools synthesized Proposition header"
assert_grep '\*\*Claim\*\*\.' "$THM_OUT" "thmtools synthesized unnumbered Claim header"
assert_grep 'Theorem.*\[1\.1\]\(#t1\)' "$THM_OUT" "thmtools cross-ref to Theorem 1.1"
echo "  PASS"

# ============================================================================
# Suite 4: Plain LaTeX (zero packages: no amsmath, amsthm, hyperref, cleveref)
# ============================================================================
echo "[4/5] Plain LaTeX suite (zero packages)..."
PLAIN="$TMPDIR/plain"
cp -a "$ROOT/tests/cases/plain" "$PLAIN"
run_tex "$PLAIN" pdflatex -jobname=plain "\input{$HOOK}\input{plain.tex}"
PLAIN_OUT="$(cd "$PLAIN" && pandoc -f latex --wrap=none \
  -L "$FILTER" \
  -M realtexref="$PLAIN/plain.realtexref" \
  -M realtexref-strict=true \
  plain.tex -t markdown)"
assert_grep '\*\*Theorem 1\.1\*\* \(No Packages\)\.' "$PLAIN_OUT" "Plain Theorem 1.1"
assert_grep '\*\*Lemma 1\.2\*\*\.' "$PLAIN_OUT" "Plain unlabeled Lemma 1.2"
assert_grep '\\tag\{1\}' "$PLAIN_OUT" "Plain labeled equation (1)"
assert_grep '\\tag\{2\}' "$PLAIN_OUT" "Plain unlabeled equation (2)"
assert_grep 'Theorem.*\[1\.1\]\(#thm:plain\)' "$PLAIN_OUT" "Plain ref to Theorem 1.1"
assert_grep 'Equation.*\(\[1\]\(#eq:plain\)' "$PLAIN_OUT" "Plain ref to Equation (1)"
echo "  PASS"

# ============================================================================
# Suite 5: Strict mode fails on missing label
# ============================================================================
echo "[5/5] Strict mode failure check..."
cat > "$TMPDIR/bad.tex" <<'EOF'
\documentclass{article}
\begin{document}
See \ref{does:not:exist}.
\end{document}
EOF
if pandoc -f latex -L "$FILTER" \
    -M realtexref="$ART/paper_pdflatex.realtexref" \
    -M realtexref-strict=true \
    "$TMPDIR/bad.tex" -t markdown >/dev/null 2>&1; then
  echo "ASSERTION FAILED: realtexref-strict=true should have failed on missing label" >&2
  exit 1
fi
echo "  PASS"

echo ""
echo "ALL 5 PANDOC-REALTEXREF TEST SUITES PASSED!"
