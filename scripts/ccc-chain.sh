#!/bin/sh
# Run the same staged compiler and fixpoint checks with M2 or host-built seeds.
set -eu
ulimit -s unlimited 2>/dev/null || true
script_dir=$(CDPATH= cd "$(dirname "$0")" && pwd)
. "${BOOTSTRAP_LIB:-$script_dir/lib/bootstrap.sh}"
ccc=${CCC_SRC:-$script_dir/../ccc}
hcc=${HCC_SRC:-$script_dir/../hcc}
stages=$ccc/stages
out_dir=$(abspath "${OUT_DIR:-build/ccc-chain}")
work=$(abspath "${WORK_DIR:-$out_dir/work}")
mkdir -p "$work" "$out_dir/bin" "$out_dir/lib/ccc"
cd "$work"

build_c() {
  case ${CCC_SEEDS:-m2} in
    m2) compile_m2 "$1" "$2" ;;
    host) "${CC:-cc}" -O2 -o "$2" "$1" ;;
    *) die 'CCC_SEEDS must be m2 or host' ;;
  esac
}

start=$(date +%s)
mark() {
  now=$(date +%s)
  msg "$1: $((now - start))s"
  start=$now
}

build_c "$ccc/vm/mzvm.c" mzvm
build_c "$ccc/seed/mlc-interp-seed.c" mlc-interp
mark seeds

lambda=$stages/data-lambda.ml
ml1=$stages/adt-compiler.ml
ml2=$stages/pattern-compiler.ml
asm=$stages/parenthetical.ml

./mlc-interp "$lambda" "$lambda" data-lambda.mzbc
./mzvm data-lambda.mzbc "$lambda" lambda-self.mzbc
cmp data-lambda.mzbc lambda-self.mzbc
./mzvm data-lambda.mzbc "$ml1" adt.mzbc
mark 'data-lambda and ADT compiler'

# The ADT compiler emits text. Interpret the assembler only for its own image.
./mzvm adt.mzbc "$asm" asm.mzs
./mlc-interp "$asm" asm.mzs asm.mzbc
assembler=asm
compile() {
  ./mzvm "$1.mzbc" "$2" "$3.mzs" ${4:+"$4"}
  ./mzvm "$assembler.mzbc" "$3.mzs" "$3.mzbc"
}
compile adt "$ml1" adt-self
cmp adt.mzbc adt-self.mzbc
compile adt "$ml2" pattern
compile pattern "$ml2" pattern-self
cmp pattern.mzbc pattern-self.mzbc
mark 'assembler and pattern compiler'

compile pattern "$ml2" uncurry --uncurry
./mzvm uncurry.mzbc "$ml2" uncurry-self.mzs --uncurry
cmp uncurry.mzs uncurry-self.mzs
compile uncurry "$asm" asm-fast --uncurry
assembler=asm-fast
mark 'uncurrying'

compile uncurry "$ccc/mlc/mltc.ml" mltc --uncurry
for src in "$ccc/mlc/mltc.ml" "$stages"/*.ml; do
  ./mzvm mltc.mzbc "$src"
done
mark 'ML type checks'

frontend() {
  while IFS= read -r part; do
    cat "$ccc/cc/$part" || exit 1
  done < "$ccc/cc/PARTS-$1" > "$2.ml"
  cat "$ccc/cc/dev/$3main.ml" >> "$2.ml"
  ./mzvm mltc.mzbc "$2.ml"
  compile uncurry "$2.ml" "$2" --uncurry
  mark "$2"
}
frontend cc1 ccc-cc1 cc1
frontend ccpp ccpp cpp

mkdir -p cbits
cp "$hcc"/cbits/hcc_m1*.c cbits/
build_c cbits/hcc_m1.c hcc-m1
mark hcc-m1
cp mzvm mlc-interp hcc-m1 "$out_dir/bin/"
cp data-lambda.mzbc adt.mzbc pattern.mzbc uncurry.mzbc ccc-cc1.mzbc ccpp.mzbc "$out_dir/lib/ccc/"
wrapper() {
  cat > "$out_dir/bin/$1" <<EOF
#!${CCC_SHELL:-/bin/sh}
exec "$out_dir/bin/mzvm" "$out_dir/lib/ccc/$2.mzbc" "\$@"
EOF
  chmod +x "$out_dir/bin/$1"
}
wrapper hcpp ccpp
wrapper hcc1 ccc-cc1
ln -sf hcpp "$out_dir/bin/ccpp"
ln -sf hcc1 "$out_dir/bin/ccc1"
