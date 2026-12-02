import struct,sys
d=open(sys.argv[1],'rb').read()
pe=struct.unpack_from('<I',d,0x3c)[0]
nsec=struct.unpack_from('<H',d,pe+6)[0]; opt=struct.unpack_from('<H',d,pe+20)[0]
o=pe+24; base=struct.unpack_from('<I',d,o+28)[0]
rsrc_rva=struct.unpack_from('<I',d,o+96+2*8)[0]
secs=[]
so=o+opt
for i in range(nsec):
    name,vs,va,rs,rp=struct.unpack_from('<8sIIII',d,so+i*40)[:5]
    secs.append((name.rstrip(b'\0'),va,vs,rp,rs))
def off(rva):
    for n,va,vs,rp,rs in secs:
        if va<=rva<va+max(vs,rs): return rva-va+rp
r0=off(rsrc_rva)
def walk(o,depth,path,out):
    nn,ni=struct.unpack_from('<HH',d,r0+o+12)
    for i in range(nn+ni):
        nid,ent=struct.unpack_from('<II',d,r0+o+16+i*8)
        if nid&0x80000000:
            so_=r0+(nid&0x7fffffff); l=struct.unpack_from('<H',d,so_)[0]; key=d[so_+2:so_+2+2*l].decode('utf-16le')
        else: key=nid
        if ent&0x80000000: walk(ent&0x7fffffff,depth+1,path+[key],out)
        else:
            rva,sz=struct.unpack_from('<II',d,r0+ent)
            out.append((path+[key],off(rva),sz))
out=[];walk(0,0,[],out)
want=sys.argv[2] if len(sys.argv)>2 else None
for p,fo,sz in out:
    if want is None: print(p,sz); continue
    if str(p[0])==want:
        print('##',p,sz)
        blob=d[fo:fo+sz]
        if want=='9':
            for j in range(0,sz,8):
                f,k,cmd,_=struct.unpack_from('<HHHH',blob,j); print(f'  flags={f:#x} key={k:#x}({chr(k) if 32<k<127 else ""}) cmd={cmd}')
        else:
            print(blob.decode('utf-16le','replace').replace('\0','|'))
