#!/bin/sh
# Developer build, not a bootstrap input. Run from the repository root:
# nix shell --inputs-from . nixpkgs#ocaml nixpkgs#gcc -c sh scripts/ccc-native.sh
set -eu
out=${OUT_DIR:-ccc/build/native}
mkdir -p "$out/bin"

frontend() {
  src=$out/$1.ml
  cat ccc/tests/prelude-ocaml.ml > "$src"
  while IFS= read -r part; do
    printf '\n# 1 "ccc/cc/%s"\n' "$part" >> "$src"
    cat "ccc/cc/$part" >> "$src"
  done < "ccc/cc/PARTS-$2"
  printf '\n# 1 "ccc/cc/dev/%smain.ml"\n' "$3" >> "$src"
  cat "ccc/cc/dev/${3}main.ml" >> "$src"
  ocamlopt -g -O2 -o "$out/bin/$1" "$src"
}

frontend hcpp ccpp cpp
frontend hcc1 cc1 cc1
"${CC:-cc}" -O2 -g -o "$out/bin/hcc-m1" hcc/cbits/hcc_m1.c
