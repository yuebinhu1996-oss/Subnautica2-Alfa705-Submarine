"""Run without SN2. Uses Lua 5.4 via the Python package lupa."""
from pathlib import Path
from lupa.lua54 import LuaRuntime
from tempfile import TemporaryDirectory
import os
root=Path(__file__).resolve().parents[1]
files=sorted((root/"Runtime").glob("*.lua"))
assert files
for f in files:LuaRuntime().compile(f.read_bytes(),name=f.name)
print("Parsed",len(files),"Lua files")
for f in sorted((root/"Tests").glob("test_*.lua")):
    lua=LuaRuntime()
    cwd=Path.cwd()
    with TemporaryDirectory() as d:
        try:
            os.chdir(d)
            Path("workshop_mock/Saved").mkdir(parents=True)
            for m in files:
                lua.globals().package.preload[m.stem]=lua.compile(m.read_bytes(),name=m.name)
            lua.execute(f.read_bytes(),name=f.name)
        finally:os.chdir(cwd)
