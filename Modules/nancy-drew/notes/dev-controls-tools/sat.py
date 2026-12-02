import struct,sys
d=open(sys.argv[1],'rb').read()
pe=struct.unpack_from('<I',d,0x3c)[0]; nsec=struct.unpack_from('<H',d,pe+6)[0]; opt=struct.unpack_from('<H',d,pe+20)[0]; o=pe+24; base=struct.unpack_from('<I',d,o+28)[0]
secs=[struct.unpack_from('<8sIIII',d,o+opt+i*40)[:5] for i in range(nsec)]
for a in sys.argv[2:]:
    r=int(a,16)-base
    for n,vs,va,rs,rp in secs:
        if va<=r<va+rs:
            f=rp+r-va; print(a, repr(d[f:d.index(b'\0',f)].decode('latin1')))
