"""Shared host paths for reFrozen's tests (macOS or Linux).

Imported explicitly after inserting the tests directory into sys.path, since
the test entry points are run with python3 -I.
"""
import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def _llvm_root():
    for key in ("LLVM_ROOT", "REFROZEN_LLVM_ROOT"):
        if os.environ.get(key):
            return os.environ[key]
    for name in ("llvm-config", "llvm-config-22", "llvm-config-21", "llvm-config-20",
                 "llvm-config-19", "llvm-config-18", "llvm-config-17", "llvm-config-16",
                 "llvm-config-15", "llvm-config-14"):
        exe = shutil.which(name)
        if exe:
            try:
                return subprocess.check_output([exe, "--prefix"], text=True).strip()
            except (OSError, subprocess.CalledProcessError):
                pass
    for p in ("/opt/homebrew/opt/llvm", "/usr/local/opt/llvm",
              "/usr/lib/llvm-22", "/usr/lib/llvm-21", "/usr/lib/llvm-20",
              "/usr/lib/llvm-19", "/usr/lib/llvm-18", "/usr/lib/llvm-17",
              "/usr/lib/llvm-16", "/usr/lib/llvm-15", "/usr"):
        if os.path.isdir(p):
            return p
    return "/usr"


LLVM_ROOT = _llvm_root()
LLVM_BIN = os.path.join(LLVM_ROOT, "bin")
_cxx = os.path.join(LLVM_BIN, "clang++")
if not os.path.exists(_cxx):
    _cxx = shutil.which("clang++") or "clang++"
CXX = os.environ.get("REFROZEN_CXX", _cxx)
PY = sys.executable
LIB_EXT = "dylib" if sys.platform == "darwin" else "so"
