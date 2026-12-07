#!/usr/bin/env bash
# Builds the compiled parts of VPX VR Screenshot with llvm-mingw (clang, UCRT, statically linked):
#   runtime/vpx_xr_capture.dll, runtime/SelfTest.exe, Setup.exe, Capture.exe
# The releases are built with llvm-mingw 20241119 (ucrt). Its bin folder must be in PATH.
# Used by .github/workflows/release.yml; works the same on Linux and in Git Bash on Windows.
#
# Usage: release/build.sh [output folder]     (default: build)

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
OUT="${1:-build}"
mkdir -p "$OUT/runtime" "$OUT/obj" "$OUT/res"
OUT="$(cd "$OUT" && pwd)"
OBJ="$OUT/obj"
RES="$OUT/res"   # resources apart, so they never end up in the DLL

VERSION="$(tr -d ' \r\n' < dist/VERSION.txt)"
case "$VERSION" in ''|*[!0-9]*) echo "dist/VERSION.txt must contain a whole number, found '$VERSION'" >&2; exit 1;; esac

CC=x86_64-w64-mingw32-clang
CXX=x86_64-w64-mingw32-clang++
RC=x86_64-w64-mingw32-windres
"$CC" --version | head -n 1

echo "== libtheora + libogg (with x86 SIMD)"
for f in third_party/libtheora/lib/*.c third_party/libtheora/lib/x86/*.c; do
  case "$f" in *encoder_disabled.c) continue;; esac
  "$CC" -O2 -w -DOC_X86_ASM -DOC_X86_64_ASM -Ithird_party/libtheora/include -Ithird_party/libogg/include \
    -Ithird_party/libtheora/lib -c "$f" -o "$OBJ/$(basename "$(dirname "$f")")_$(basename "$f" .c).o"
done
for f in third_party/libogg/src/*.c; do
  "$CC" -O2 -w -Ithird_party/libogg/include -c "$f" -o "$OBJ/ogg_$(basename "$f" .c).o"
done

echo "== runtime/vpx_xr_capture.dll"
"$CXX" -std=c++20 -O2 -Wall -shared -static -Ithird_party -Ithird_party/libtheora/include -Ithird_party/libogg/include \
  src/vpx_xr_capture.cpp "$OBJ"/*.o -o "$OUT/runtime/vpx_xr_capture.dll" \
  -ld3d11 -ldxgi -lole32 -luuid -luser32 -lopengl32 -lwindowscodecs -lmfuuid -Wl,--kill-at

echo "== runtime/SelfTest.exe"
"$CXX" -std=c++20 -O2 -Wall -static -municode -Ithird_party src/selftest.cpp -o "$OUT/runtime/SelfTest.exe" \
  -ld3d11 -ldxgi -lole32 -luuid

echo "== Setup.exe, Capture.exe (icons, version $VERSION)"
(
  cd src/launcher
  "$RC" -DLAUNCHER_SETUP -DVPX_VERSION="$VERSION" launcher.rc -O coff -o "$RES/setup_res.o"
  "$RC" -DVPX_VERSION="$VERSION" launcher.rc -O coff -o "$RES/capture_res.o"
  "$CC" -O2 -Wall -static -municode -mwindows -DLAUNCHER_SETUP launcher.c "$RES/setup_res.o" -o "$OUT/Setup.exe" -lshell32
  "$CC" -O2 -Wall -static -municode launcher.c "$RES/capture_res.o" -o "$OUT/Capture.exe"
)

ls -l "$OUT/Setup.exe" "$OUT/Capture.exe" "$OUT/runtime/vpx_xr_capture.dll" "$OUT/runtime/SelfTest.exe"
echo "Build done: version $VERSION -> $OUT"
