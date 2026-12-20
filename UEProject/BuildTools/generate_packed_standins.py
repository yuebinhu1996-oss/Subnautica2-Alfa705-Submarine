"""Rebuild all texture replacements only from the included original procedural maps.
No original-game files are required or read. Uses only Python standard library.
"""
from pathlib import Path
import json, math, struct, zlib, shutil
ROOT=Path(__file__).resolve().parent.parent
SRC=ROOT/'SourceInputs/ProceduralTextures';OUT=ROOT/'SourceInputs/TextureImports';OUT.mkdir(exist_ok=True)
replacements=json.loads((ROOT/'SourceInputs/asset-lineage.json').read_text(encoding='utf-8'))['procedural_replacements']
def read_rgb(p):
 data=p.read_bytes();assert data[:8]==b'\x89PNG\r\n\x1a\n';pos=8;chunks=[];size=None
 while pos<len(data):
  n=struct.unpack_from('>I',data,pos)[0];tag=data[pos+4:pos+8];raw=data[pos+8:pos+8+n];pos+=n+12
  if tag==b'IHDR':
   w,h,bits,color,_,_,interlace=struct.unpack('>IIBBBBB',raw);assert bits==8 and color==2 and interlace==0;size=w,h
  elif tag==b'IDAT':chunks.append(raw)
  elif tag==b'IEND':break
 w,h=size;data=zlib.decompress(b''.join(chunks));stride=w*3+1;assert len(data)==h*stride
 assert all(data[i*stride]==0 for i in range(h)), 'only the provided procedural filter-0 PNGs are supported'
 pixels=b''.join(data[i*stride+1:(i+1)*stride] for i in range(h));return w,h,pixels

def chunk(tag,data):return struct.pack('>I',len(data))+tag+data+struct.pack('>I',zlib.crc32(tag+data)&0xffffffff)
def write_rgba(p,w,h,pixels):
 raw=b''.join(b'\0'+pixels[y*w*4:(y+1)*w*4] for y in range(h))
 p.write_bytes(b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',w,h,8,6,0,0,0))+chunk(b'IDAT',zlib.compress(raw,9))+chunk(b'IEND',b''))
def clamp(x):return min(1,max(0,x))
def byt(x):return round(clamp(x)*255)
def linear(x):return x/12.92 if x<=.04045 else ((x+.055)/1.055)**2.4
def srgb(x):return 12.92*x if x<=.0031308 else 1.055*x**(1/2.4)-.055

def pack(family):
 floor=family=='FloorHex'
 base='F1_Alterra_FloorHex_01_' if floor else 'W1_Alterra_BasePlastic_01_'
 normal=base+'Normal_GL' if floor else 'W3_Alterra_Trimsheet_01_Base_Normal_GL'
 rough=base+'Roughness' if floor else 'W3_Alterra_Trimsheet_01_Roughness'
 paths=[base+'BaseColor',base+'AO',base+'Metallic',normal,rough]
 maps=[read_rgb(SRC/(name+'.png')) for name in paths];w,h=maps[0][:2];assert all(m[:2]==(w,h) for m in maps)
 bc,ao,metal,normal,rough=[m[2] for m in maps]
 bcm,nrh,oaes=bytearray(),bytearray(),bytearray()
 for k in range(0,w*h*3,3):
  a=ao[k]/255; metallic=metal[k]
  # The packed format uses straight base color RGBA with metal in alpha.
  rgb=[byt(srgb(linear(bc[k+j]/255)*(1-.75*(1-a)))) for j in range(3)]
  bcm.extend((*rgb,metallic))
  nx,ny,nz=[normal[k+j]/127.5-1 for j in range(3)];strength=.95 if floor else .65
  nx*=strength;ny*=strength;nz=1+strength*(nz-1)
  length=max(.001,math.sqrt(nx*nx+ny*ny+nz*nz));nx/=length;ny/=length
  nrh.extend((byt((1+nx)/2),byt((1-ny)/2),byt(rough[k]/255*(1 if floor else 1.6)),0))
  oaes.extend((255,255,0,0))
 return w,h,{'BCM':bytes(bcm),'PackedNRH':bytes(nrh),'PackedOAES':bytes(oaes)}
cache={}
for rel in replacements:
 name=Path(rel).stem
 if name.startswith(('F1_Alterra_','W1_Alterra_','W3_Alterra_')):
  shutil.copyfile(SRC/(name+'.png'),OUT/(name+'.png'));continue
 core=name.removeprefix('T_Alfa_Original_').removesuffix('_VT');family,channel=core.rsplit('_',1)
 assert family in ('FloorHex','MainWall','BulkheadCeramic','CurvedPanelCeramic')
 if family not in cache:cache[family]=pack(family)
 w,h,channels=cache[family];write_rgba(OUT/(name+'.png'),w,h,channels[channel])
assert len(list(OUT.glob('*.png')))==len(replacements)
print('generated',len(replacements),'authored texture imports')
