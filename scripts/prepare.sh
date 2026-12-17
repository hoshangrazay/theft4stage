#!/bin/bash
set -euo pipefail
mkdir -p Vendor
clone() { # url dir ref
  if [ ! -d "Vendor/$2/.git" ]; then
    git clone --depth 1 ${3:+--branch "$3"} "$1" "Vendor/$2"
  fi
}
# Theft4 v0.3.2 sources (GPL-3.0, KoreanSeats1/Theft4) — sparse, no game data
if [ ! -d Vendor/theft4/.git ]; then
  git clone --depth 1 --branch v0.3.2 --filter=blob:none --sparse \
    https://github.com/KoreanSeats1/Theft4.git Vendor/theft4
  git -C Vendor/theft4 sparse-checkout set glue/rexglue-sdk-main/src \
    glue/rexglue-sdk-main/include glue/rexglue-sdk-main/gta4-recomp/src/install \
    glue/rexglue-sdk-main/thirdparty/crypto
fi
clone https://github.com/fmtlib/fmt.git fmt 11.0.2
clone https://github.com/simd-everywhere/simde.git simde v0.8.2
clone https://github.com/Cyan4973/xxHash.git xxHash v0.8.3
clone https://github.com/madler/zlib.git zlib v1.3.1
clone https://github.com/marzer/tomlplusplus.git tomlplusplus v3.4.0
clone https://github.com/CLIUtils/CLI11.git CLI11 v2.4.2
clone https://github.com/nemtrif/utfcpp.git utfcpp v4.0.5
mkdir -p Vendor/thirdparty
if [ ! -d Vendor/thirdparty/picosha2/.git ]; then git clone --depth 1 https://github.com/okdshin/PicoSHA2.git Vendor/thirdparty/picosha2; fi
# iOS bundle: aes_key.bin sits in .app root, add that candidate
python3 - <<'PY'
import pathlib
p = pathlib.Path("Vendor/theft4/glue/rexglue-sdk-main/gta4-recomp/src/install/gta4_installer.cpp")
s = p.read_text()
old = 'rex::filesystem::GetExecutableFolder().parent_path() / "Resources" / "aes_key.bin",'
new = old + '\n      rex::filesystem::GetExecutableFolder() / "aes_key.bin",'
if new not in s:
    assert old in s, "aes key candidate anchor not found"
    p.write_text(s.replace(old, new))
print("patched aes_key lookup for iOS bundle")
PY
echo "prepare OK"
