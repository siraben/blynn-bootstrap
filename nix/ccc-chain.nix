{ lib, stdenv, minimalBootstrap, hostSeeds ? false }:

let
  stage0 = minimalBootstrap.stage0-posix;
in
stdenv.mkDerivation {
  pname = if hostSeeds then "ccc-chain" else "ccc-as-hcc";
  version = "unstable";
  dontUnpack = true;
  nativeBuildInputs = if hostSeeds then [ ] else [ stage0.mescc-tools ];
  M2_ARCH = stage0.m2libcArch;
  M2_OS = stage0.m2libcOS;
  M2LIBC_PATH = "${stage0.src}/M2libc";
  CCC_SEEDS = if hostSeeds then "host" else "m2";
  CCC_SHELL = stdenv.shell;
  CCC_SRC = lib.fileset.toSource {
    root = ../ccc;
    fileset = lib.fileset.unions [
      ../ccc/seed
      ../ccc/vm
      ../ccc/mlc
      (lib.fileset.fileFilter (f: f.hasExt "ml") ../ccc/stages)
      (lib.fileset.fileFilter (f: f.hasExt "ml" || lib.hasPrefix "PARTS-" f.name) ../ccc/cc)
    ];
  };
  HCC_SRC = lib.fileset.toSource {
    root = ../hcc;
    fileset = lib.fileset.fileFilter (f: lib.hasPrefix "hcc_m1" f.name) ../hcc/cbits;
  };
  BOOTSTRAP_LIB = ../scripts/lib/bootstrap.sh;

  buildPhase = ''
    runHook preBuild
    WORK_DIR="$PWD" OUT_DIR="$out" sh ${../scripts/ccc-chain.sh}
    runHook postBuild
  '';
  dontInstall = true;
}
