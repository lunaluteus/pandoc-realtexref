# pandoc-realtexref

Synchronize Pandoc's LaTeX-reader numbering, anchors, and cross-references with the **exact ground-truth numbers compiled by LaTeX** — via a non-invasive LaTeX2e hook and a slim Lua filter (zero `.aux` parsing).

## Why?

Pandoc's built-in LaTeX reader re-implements counter tracking heuristically, which diverges from real LaTeX output on:

- Section-scoped counters (`\newtheorem{theorem}{Theorem}[section]`, `\numberwithin{equation}{section}`)
- Shared counters across environments (`\newtheorem{lemma}[theorem]{Lemma}`)
- Unnumbered theorems (`\newtheorem*`) on unpatched Pandoc versions
- Appendix numbering (`A`, `A.1`), starred sections (`\section*`), and `book` chapters
- Display equations (`equation`, `align`, `subequations`, `split`, `\tag{...}`, `\nonumber`), especially **unlabeled** numbered theorems and equations
- Semantic types for `\cref`/`\Cref`/`\autoref` and multi-key references (`\cref{thm:a,lem:b}`)

Instead of reverse-engineering `.aux` files (2-tuple vs `hyperref` 5-tuple vs `cleveref` `@cref` vs TOC), `pandoc-realtexref` captures the exact expanded numbers directly from LaTeX2e at compile time into a flat, engine-invariant sidecar file (`.realtexref`), which a slim Pandoc Lua filter consumes directly.

## Quick Start

1. **Compile your `.tex` with the non-invasive hook** (no edits to `paper.tex` required; works identically with `pdflatex`, `lualatex`, and `xelatex`):

```bash
pdflatex -jobname=paper '\input{realtexref.tex}\input{paper.tex}'
```

This writes `paper.realtexref` alongside your normal LaTeX output. (To choose a custom sidecar path, pass `\def\realtexreffile{path/to/out.realtexref}` before `\input{realtexref.tex}`.)

2. **Convert with Pandoc using `realtexref.lua`**:

```bash
pandoc -f latex -L realtexref.lua -M realtexref=paper.realtexref paper.tex -t html -o paper.html
```

### Metadata Options

| Option | Default | Description |
| --- | --- | --- |
| `-M realtexref=<file>` | *(required)* | Path to the `.realtexref` sidecar emitted by `realtexref.tex`. |
| `-M realtexref-tag-equations=true\|false` | `true` | Inject `\tag{num}` into numbered `DisplayMath` environments (`equation`, `align`, `subequations`, etc.). |
| `-M realtexref-strict=true\|false` | `false` | Fail with an error if any `\ref` / `\eqref` / `\cref` / `\Cref` / `\nameref` key is missing from `.realtexref`. |

## What It Handles

- **Sections & Chapters**: Labeled, unlabeled, starred (`\section*`, `\chapter*`), `book` chapters, `\appendix` (`A`, `A.1`), and multi-file `\include{...}`.
- **Theorems**: `amsthm`, standard LaTeX `\newtheorem`, and `thmtools` (`\declaretheorem`) — including shared counters, **unlabeled** numbered theorems, and automatic stripping of spurious numbers on `\newtheorem*` / `numbered=no`.
- **Proofs**: Cross-references inside `\begin{proof}[Proof of Theorem~\ref{...}]` are rewritten automatically.
- **Equations**: Labeled and **unlabeled** `equation`, `align`, `gather`, `multline`, `flalign`, `subequations`, `split`, `\nonumber`/`\notag`, and custom `\tag{$\star$}` (preserving inline math in `\eqref` links).
- **Cross-References**: `\ref`, `\eqref`, `\cref`, `\Cref`, `\autoref`, and `\nameref` (under `-f latex+raw_tex`), including comma-separated multi-key references and accurate semantic environment names (`lemma` vs `theorem`) even without `cleveref`.
- **Other Counters**: Figures, tables, and `enumerate` items via `\refstepcounter` tracking.

## Sidecar Format (`.realtexref`)

Each line is `<|>`-delimited 7-bit ASCII (byte-identical across `pdflatex`, `lualatex`, and `xelatex`), emitted in exact document execution order:

```text
S<|><level><|><num><|><kind><|><title>    # Heading (empty <num> if starred)
T<|><env><|><num><|><headname><|><note>   # Theorem environment (empty <num> if unnumbered)
E<|><env><|><num><|><label>               # Numbered display equation row (<label> may be empty)
L<|><key><|><num><|><kind><|><title>      # Every \label{key} with exact semantic <kind>
```

## Running Tests

```bash
bash tests/run.sh
```

Requires `pandoc`, `pdflatex`, `lualatex`, and `xelatex` (with `amsmath`, `amsthm`, `hyperref`, `cleveref`, `thmtools`).

## License

MIT — see [LICENSE](LICENSE).
