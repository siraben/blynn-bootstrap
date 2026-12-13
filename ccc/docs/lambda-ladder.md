# The lambda compiler and the C seed

The seed interprets two programs: [data-lambda](../stages/data-lambda.ml)
and [the assembler](../stages/parenthetical.ml). Neither requires a C
implementation of algebraic data types, pattern matching or inference.

## The source language (Λ0)

Data-lambda uses strict unary functions, local `let` and `let rec`, integers,
conditionals, sequencing and primitive I/O. It expresses a function of two
arguments as `let add = fun x -> fun y -> x + y`. Lists and pairs are the
only compound data it needs. `cons` and `pair` both create a two-field
block; `hd`/`fst` and `tl`/`snd` project the two fields. The integer zero
represents `nil`.

The C interpreter resolves names before evaluating each top-level binding.
A global reference points to a permanent cell. A local reference counts
frames from the lexical environment, so applying a closure never scans a
list of names. In `let rec`, the cell is visible while resolving the right
side, but reading it before initialization is an error.

For `f x y`, the interpreter walks arguments in source order, evaluating
them in the caller's environment while extending the callee's captured
environment. Adjacent lambdas consume arguments without allocating an
intermediate closure. If the arguments run out first, evaluation produces a
closure; if the lambdas run out first, the remaining arguments apply to the
result. This matters because the seed uses an arena with no garbage collector.

## The input language (Λ1)

Data-lambda can compile more than it uses: first-class string literals,
mutable byte buffers and arrays, multi-parameter bindings and top-level
`and` groups. These support the token cursor, symbol tables and mutually
recursive parser of the [ADT compiler](../stages/adt-compiler.ml). The
assembler uses buffers and arrays too, so the seed implements their
primitive operations, but not top-level binding groups.

Data-lambda threads immutable compiler state through two passes. The first
computes sizes and labels, and the second writes the [MZBC image](mzbc.md)
without an assembler. Its global name table is a linear list, suited to
these small inputs. The [later compilers](../stages/README.md) use mutable
tables and emit assembly instead.
