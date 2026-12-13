#!/bin/sh
# Use the real compiler inputs to compare host OCaml, host C and M2 seeds.
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
host=$(nix build --no-link --print-out-paths .#ccc.chain)
m2=$(nix build --no-link --print-out-paths .#ccc.asHcc)
diff -r "$host/lib/ccc" "$m2/lib/ccc"

for stage in pattern-compiler parenthetical; do
  cat ccc/tests/prelude-ocaml.ml "ccc/stages/$stage.ml" > "$work/$stage.ml"
done
compile() {
  ocaml "$work/pattern-compiler.ml" "$1" "$work/out.mzs" --uncurry
  ocaml "$work/parenthetical.ml" "$work/out.mzs" "$work/$2.mzbc"
}
frontend() {
  (cd ccc/cc && xargs cat < "PARTS-$1" && cat "dev/${2}main.ml") > "$work/input.ml"
  compile "$work/input.ml" "$3"
  cmp "$work/$3.mzbc" "$m2/lib/ccc/$3.mzbc"
}
frontend cc1 cc1 ccc-cc1
frontend ccpp cpp ccpp

# Successful bootstraps alone cannot detect a checker that accepts everything.
compile ccc/mlc/mltc.ml mltc
reject() {
  printf '%s\n' "$@" > "$work/bad.ml"
  status=0
  "$m2/bin/mzvm" "$work/mltc.mzbc" "$work/bad.ml" || status=$?
  test "$status" = 1
}
reject 'let rec f x = f'
reject 'let cell = ref []' 'let () = cell := [1]' 'let () = cell := ["a"]'
