"""Build the ALFA runtime overlay. No game or network access is required."""
from pathlib import Path
import argparse, hashlib, zipfile, os, tempfile
ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = "Subnautica2/Binaries/Win64/ue4ss/Mods/AlfaSubMod/Scripts/"
def build():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bridge", type=Path, help="Add the x64 focus bridge compiled from Tools/alfa705_focus.c")
    parser.add_argument("--content", type=Path, help="Optional directory of the three cooked ALFA containers")
    args = parser.parse_args()
    entries = {SCRIPTS+p.name:p.read_bytes() for p in sorted((ROOT/"Runtime").glob("*.lua"))}
    if SCRIPTS+"main.lua" not in entries: raise RuntimeError("Missing mod entry point")
    if args.bridge:
        data=args.bridge.read_bytes()
        if data[:2]!=b"MZ": raise ValueError("Not a Windows library")
        entries[SCRIPTS+"alfa705_focus.dll"]=data
    if args.content:
        for ext in ["pak","ucas","utoc"]:
            leaf="AlfaSubMod_SN2_P."+ext
            f=args.content/leaf
            if not f.exists():f=args.content/("pakchunk100-Windows."+ext)
            if not f.is_file() or not f.stat().st_size:raise FileNotFoundError(f)
            entries["Subnautica2/Content/Paks/~mods/"+leaf]=f.read_bytes()
    for name in ["LICENSE","Notices/Upstream-MIT.txt","README.md"]:
        entries[name]=(ROOT/name).read_bytes()
    entries["SHA256SUMS"]=("".join(hashlib.sha256(data).hexdigest()+"  "+name+chr(10) for name,data in sorted(entries.items()))).encode()
    out=ROOT/"out"
    out.mkdir(exist_ok=True)
    name="ALFA705-R6-"+("Windows" if args.bridge and args.content else "Overlay")+".zip"
    with tempfile.NamedTemporaryFile(dir=out,delete=False) as file: tmp=Path(file.name)
    try:
        with zipfile.ZipFile(tmp,"w") as z:
            for path,data in sorted(entries.items()):
                entry=zipfile.ZipInfo(path,(2026,12,20,0,0,0))
                entry.create_system=3
                entry.external_attr=0o100644<<16
                z.writestr(entry,data,compress_type=zipfile.ZIP_DEFLATED,compresslevel=6)
        with zipfile.ZipFile(tmp) as z:
            for path,data in entries.items():
                if z.read(path)!=data:raise ValueError(path)
        os.replace(tmp,out/name)
    finally:
        tmp.unlink(missing_ok=True)
    print(name, len(entries),"files",hashlib.sha256((out/name).read_bytes()).hexdigest())
if __name__=="__main__":build()
