# CCC frontend

`PARTS-ccpp` and `PARTS-cc1` give the concatenation order for each program.
The driver in `dev/` comes last. Both programs must type-check under `mltc`
and run on the VM. To run one under OCaml, prepend `ccc/tests/prelude-ocaml.ml`.

## Boundaries

- `include.ml` walks logical lines. Files share a macro environment, but each
  file owns its conditional stack. Expand pending text before a directive,
  not at every newline: a macro invocation may span lines.
- `preproc.ml` owns directive transitions, substitution and rescan. The
  lexer sees ordinary tokens, not directives. `--from-hcpp` tells `ccc1`
  that comment removal and line splicing are already complete.
- `parser.ml` builds the types in `ast.ml`. `ir.ml` owns lowering state,
  including scoped bindings, labels and layout caches. The four `lower-*`
  segments from `lower-a.ml` through `lower-d.ml` form one mutually recursive
  group. Helpers independent of the group live in `lower-help.ml`.
- `emitir.ml` writes HCCIR 1 with a canonical `T <target>` record. `hcc-m1`
  checks the record against its command line. Compare executable behavior,
  not temporary numbers or block order, with HCC.

## Writing ML2

Use `let` to order effects. The VM evaluates arguments left to right and
host OCaml may evaluate them right to left. For example, allocate two fresh
blocks in separate bindings before constructing a branch. Mutual recursion
with `and` is available at the top level only. Use explicit matches rather
than guards, exceptions or polymorphic equality on structured values.

Strings are immutable; use the growable byte buffers from `util.ml` for
construction. Use `bytes_eq` for identifiers and `bytes_eq_str` for literal
comparisons. Use `list_map`, `list_iter` and folds for structural walks.
Keep byte-copy loops first-order: each closure call dispatches an `APPLY`
on the VM even if native OCaml inlines it. Measure on the M2-built path.

## Checks

`nix build .#tests.ccc.check` assembles, links and runs the full HCC smoke
suite and checks four target layouts. `nix build .#ccc.tinycc` tests the
complete compiler and final libraries. For independent bytecode and
negative type-checker checks, run `sh ccc/tests/crosscheck.sh` with
Nix and OCaml 5.1 or newer on PATH.
