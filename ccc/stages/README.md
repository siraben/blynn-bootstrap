# Staged ML bootstrap

Each compiler is written in a language the preceding stage can already
handle. The *source dialect* and the *language accepted by the compiler*
are different. For example, the ADT compiler understands constructors but
uses none in its own implementation.

| Program | Source dialect | What it provides |
|---|---|---|
| [data-lambda](data-lambda.ml) | Λ0: unary functions, lists and pairs | Λ1: strings, buffers, arrays, curried functions and top-level binding groups |
| [adt-compiler](adt-compiler.ml) | Λ1 | ML1: algebraic data types, constructors and shallow matching |
| [pattern-compiler](pattern-compiler.ml) | ML1 | ML2: nested patterns, lists, records and references |
| [mltc](../mlc/mltc.ml) | ML2 | Hindley–Milner type inference with the value restriction |
| [ccpp and ccc1](../cc/PORTING.md) | ML2 | C preprocessing and lowering to HCCIR |

## How the first images are built

1. The [C seed](../seed/mlc-interp-seed.c) interprets `data-lambda.ml` on
   its own source. It writes binary bytecode directly. Running that image
   on `mzvm` must reproduce it byte for byte. It then builds `adt.mzbc`.
2. The ADT compiler emits text assembly. It compiles the source of the
   [assembler](parenthetical.ml), which the seed interprets once to assemble
   itself. All subsequent assemblies run on the garbage-collected VM.
3. The ADT compiler recompiles itself. Its assembled output must match the
   binary emitted by data-lambda. It then builds the pattern compiler, which
   also checks its own bytecode fixpoint.
4. The pattern compiler compiles itself with `--uncurry`. Saturated calls to
   known functions use one frame; partial applications retain curried
   semantics. The optimized compiler must reproduce the same assembly.
   It also recompiles the assembler for the large frontend programs.
5. `mltc` checks itself, all stage sources and both frontend programs.
   The same [build script](../../scripts/ccc-chain.sh) runs with M2 or host
   C seeds. The [OCaml cross-check](../tests/crosscheck.sh) compares images
   from both paths with frontends built using the host OCaml runtime.

## Why keep an explicit pattern tree?

The ADT and pattern compilers usually emit code as they parse. Patterns
need a different order: after parsing `h` in `h :: t`, the parser discovers
that `h` belongs under field zero of a list cell. ML1 lets the compiler
represent that structure as `pat` and field paths as `ppath`.
`emit_pat_tests` checks the entire pattern before `emit_pat_binds` pushes
any variables. If a test fails, the next arm starts at the same stack depth.
