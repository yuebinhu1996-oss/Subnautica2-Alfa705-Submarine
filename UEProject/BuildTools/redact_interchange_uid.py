"""Redact the final editor-only Interchange Factory UID FString.
Run ONLY after scrub_interchange.py cleared the cached node graph and pipeline.
The editor exposes the UID read-only in this version. This same-width metadata
replacement changes no offsets, texture pixels, mesh data, or UObject indices.
The resulting source must be reopened by UE Editor afterward.
"""
from pathlib import Path
import hashlib,json,re,struct
root=Path(__file__).resolve().parent.parent
textures=root/'Content/Mods/AlfaSubMod/Textures'
logs=[]
for f in textures.glob('*.uasset'):
 original=f.read_bytes();data=bytearray(original);changes=[]
 for enc,wide in [('ascii',False),('utf-16le',True)]:
  prefix='Factory_'.encode(enc);order=0
  while True:
   i=original.find(prefix,order)
   if i<0:break
   order=i+len(prefix)
   if i<4:continue
   count=struct.unpack_from('<i',original,i-4)[0]
   if (count>=0)==wide:continue
   width=2 if wide else 1;units=abs(count)
   if units<16 or units>4096:continue
   j=i+units*width
   if j>len(original):continue
   raw=original[i:j]
   if raw[-width:]!=b'\0'*width:continue
   try:old=raw[:-width].decode(enc)
   except UnicodeDecodeError:continue
   if not re.match(r'^Factory_[A-Za-z]:[\\/]',old):continue
   # Must be a source import path, not a random FString or material identifier.
   if not old.lower().endswith(('.png','.tga','.jpg','.jpeg','.psd','.bmp','.exr')):continue
   replacement='Factory_ALFA_PUBLIC_'+re.sub(r'[^A-Za-z0-9_]','_',f.stem)
   if len(replacement)>units-1:replacement='Factory_ALFA_PUBLIC'
   assert len(replacement)<=units-1
   replacement=replacement.ljust(units-1,'_')+'\0';encoded=replacement.encode(enc)
   assert len(encoded)==len(raw)
   data[i:j]=encoded;changes.append([i,j,enc])
 if not changes:continue
 # Check the exact number and locations of changed bytes and no shift.
 assert len(data)==len(original)
 for i,(a,b) in enumerate(zip(original,data)):
  if a!=b and not any(lo<=i<hi for lo,hi,_ in changes):raise ValueError('unexpected file modification')
 f.write_bytes(data)
 logs.append({'asset':f.name,'metadata_strings':len(changes),'size':len(data),'sha256':hashlib.sha256(data).hexdigest()})
(root/'SourceInputs/texture-uid-redaction.json').write_text(json.dumps(logs,indent=2),encoding='utf8')
print('redacted editor-only Factory UIDs in',len(logs),'textures; UE reopen required')
