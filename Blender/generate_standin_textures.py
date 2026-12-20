"""Generate the ten ALFA stand-in texture maps with only Python's stdlib.

This script has no source images. The patterns are original procedural plate
and ceramic designs, deliberately different from Subnautica 2 game artwork.
The original-game-style filenames are solely compatibility slot names.
Run from any directory; outputs live beside this script.
"""
from pathlib import Path
import math
import random
import struct
import zlib

ROOT = Path(__file__).resolve().parent / "external_game_textures"
N = 512
TAU = math.tau
rng = random.Random(705)
NOISE = [[rng.uniform(-1, 1) for _ in range(16)] for _ in range(16)]

def clamp(value, lo=0, hi=1):
    return min(hi, max(lo, value))

def smooth(a, b, value):
    t = clamp((value-a)/(b-a))
    return t*t*(3-2*t)

def period_distance(x, count):
    return abs((x*count + .5) % 1.0 - .5) / count

def sample_noise(u, v):
    x, y = u*16, v*16
    i,j = math.floor(x), math.floor(y)
    sx,sy = smooth(0,1,x-i),smooth(0,1,y-j)
    a = NOISE[j%16][i%16]*(1-sx)+NOISE[j%16][(i+1)%16]*sx
    b = NOISE[(j+1)%16][i%16]*(1-sx)+NOISE[(j+1)%16][(i+1)%16]*sx
    return a*(1-sy)+b*sy

def uint8(x):
    return round(clamp(x)*255)

def chunk(name, data):
    return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name+data)&0xffffffff)

def write_png(path, pixels):
    path.parent.mkdir(parents=True, exist_ok=True)
    raw = bytearray()
    for row in pixels:
        raw.append(0)
        for pixel in row:
            if isinstance(pixel, (float,int)):
                v=uint8(pixel);raw.extend((v,v,v))
            else:
                raw.extend(uint8(c) for c in pixel)
    payload=b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",N,N,8,2,0,0,0))
    payload+=chunk(b"IDAT",zlib.compress(bytes(raw),9))+chunk(b"IEND",b"")
    path.write_bytes(payload)

def floor(u,v):
    # Offset rectangular composite plates, with own fine grooved tread.
    stagger = 0.25 if int(v*4)%2 else 0.0
    seam=min(period_distance(u+stagger,2),period_distance(v,4))
    plate=smooth(.0018,.0065,seam)
    tread=0.5+0.5*math.cos(TAU*(22*u+10*v))
    wear=sample_noise(u,v)
    h=0.22*plate+0.014*tread*plate+0.006*wear
    color=tuple(clamp((a+(b-a)*plate+wear*0.013+tread*0.008*plate)) for a,b in zip((.115,.18,.205),(.255,.40,.43)))
    ao=.67+.30*plate
    metal=.10+.08*plate
    rough=.76-.09*plate+.035*wear
    return color,ao,metal,rough,h

def wall(u,v):
    # Large rectangular satin ceramic plates with abstract low-contrast texture.
    seam=min(period_distance(u,2),period_distance(v,2))
    plate=smooth(.0015,.008,seam)
    n=sample_noise(u,v)
    color=tuple(clamp(a+(b-a)*plate+n*.008) for a,b in zip((.49,.54,.55),(.78,.81,.82)))
    return color,.74+.24*plate,.025+.025*plate

def trim(u,v):
    # Independent horizontal strip pattern, no original trim sheet is sampled.
    d=period_distance(v,3)
    rib=smooth(.003,.019,d)
    brushed=0.4*math.cos(TAU*38*u)+0.6*sample_noise(u,v)
    h=.075*rib+.007*brushed
    return .62+.19*rib+.025*brushed,h

def normal(h, i, j, strength):
    dx=(h[j][(i+1)%N]-h[j][(i-1)%N])*strength
    dy=(h[(j-1)%N][i]-h[(j+1)%N][i])*strength
    norm=math.sqrt(dx*dx+dy*dy+1)
    return (.5-.5*dx/norm,.5-.5*dy/norm,.5+.5/norm)

def write_set(folder,prefix,functions):
    path=ROOT/folder
    for suffix,data in functions.items():
        write_png(path/(prefix+"_"+suffix+".png"),data)

floor_fields=[[] for _ in range(5)]
wall_fields=[[] for _ in range(3)]
trim_roughness=[];trim_height=[]
for j in range(N):
    fr=[[] for _ in range(5)];wr=[[] for _ in range(3)];tr=[];th=[]
    for i in range(N):
        u,v=(i+.5)/N,(j+.5)/N
        for row,x in zip(fr,floor(u,v)):row.append(x)
        for row,x in zip(wr,wall(u,v)):row.append(x)
        x,h=trim(u,v);tr.append(x);th.append(h)
    for target,row in zip(floor_fields,fr):target.append(row)
    for target,row in zip(wall_fields,wr):target.append(row)
    trim_roughness.append(tr);trim_height.append(th)

floor_normal=[[normal(floor_fields[4],i,j,7) for i in range(N)] for j in range(N)]
trim_normal=[[normal(trim_height,i,j,5) for i in range(N)] for j in range(N)]
write_set(Path("floors/F1_Alterra_FloorHex_01"),"F1_Alterra_FloorHex_01",{
    "BaseColor":floor_fields[0],"AO":floor_fields[1],"Metallic":floor_fields[2],
    "Roughness":floor_fields[3],"Normal_GL":floor_normal})
write_set(Path("walls/W1_Alterra_BasePlastic_01"),"W1_Alterra_BasePlastic_01",{
    "BaseColor":wall_fields[0],"AO":wall_fields[1],"Metallic":wall_fields[2]})
write_png(ROOT/"walls/W3_Alterra_Trimsheet_01_Base/W3_Alterra_Trimsheet_01_Base_Normal_GL.png",trim_normal)
write_png(ROOT/"walls/W3_Alterra_Trimsheet_01/W3_Alterra_Trimsheet_01_Roughness.png",trim_roughness)
print("Generated ten original stand-in maps.")
