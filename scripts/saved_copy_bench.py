"""Runs saved_copy_bench.lua in stock Lua 5.1, from addons/. See that file."""

import sys

import lupa.lua51 as lua51

runtime = lua51.LuaRuntime()
runtime.globals().BENCH_PART = sys.argv[1] if len(sys.argv) > 1 else "own"
runtime.globals().arg = None
runtime.execute('dofile("../scripts/saved_copy_bench.lua")')
