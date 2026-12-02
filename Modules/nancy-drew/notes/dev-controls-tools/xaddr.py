import struct,sys
d=open(sys.argv[1],'rb').read()
pe=struct.unpack_from('<I',d,0x3c)[0]
nsec=struct.unpack_from('<H',d,pe+6)[0]; opt=struct.unpack_from('<H',d,pe+20)[0]
o=pe+24; base=struct.unpack_from('<I',d,o+28)[0]
secs=[]
for i in range(nsec):
    name,vs,va,rs,rp=struct.unpack_from('<8sIIII',d,o+opt+i*40)[:5]; secs.append((name.rstrip(b'\0').decode(),va,vs,rp,rs))
t=[s for s in secs if s[0]=='.text'][0]; tb=d[t[3]:t[3]+t[4]]; tva=base+t[1]
for a in sys.argv[2:]:
    v=int(a,16); res=[]
    j=tb.find(struct.pack('<I',v))
    while j>=0: res.append('abs@'+hex(tva+j)); j=tb.find(struct.pack('<I',v),j+1)
    for j in range(len(tb)-5):
        if tb[j]==0xE8 or tb[j]==0xE9:
            r=struct.unpack_from('<i',tb,j+1)[0]
            if tva+j+5+r==v: res.append(('call' if tb[j]==0xE8 else 'jmp')+'@'+hex(tva+j))
    print(a,res[:30])
