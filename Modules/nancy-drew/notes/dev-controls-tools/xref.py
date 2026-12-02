import struct,sys
d=open(sys.argv[1],'rb').read()
pe=struct.unpack_from('<I',d,0x3c)[0]
nsec=struct.unpack_from('<H',d,pe+6)[0]; opt=struct.unpack_from('<H',d,pe+20)[0]
o=pe+24; base=struct.unpack_from('<I',d,o+28)[0]
secs=[]
for i in range(nsec):
    name,vs,va,rs,rp=struct.unpack_from('<8sIIII',d,o+opt+i*40)[:5]; secs.append((name.rstrip(b'\0').decode(),va,vs,rp,rs))
def va_of(fo):
    for n,va,vs,rp,rs in secs:
        if rp<=fo<rp+rs: return base+va+fo-rp
def fo_of(v):
    r=v-base
    for n,va,vs,rp,rs in secs:
        if va<=r<va+rs: return rp+r-va
text=[s for s in secs if s[0]=='.text'][0]
tb=d[text[3]:text[3]+text[4]]
for s in sys.argv[2:]:
    i=d.find(s.encode()+b'\0')
    while i>0 and d[i-1]!=0: i-=1
    v=va_of(i)
    refs=[]; j=tb.find(struct.pack('<I',v))
    while j>=0:
        refs.append(hex(base+text[1]+j)); j=tb.find(struct.pack('<I',v),j+1)
    print(s[:50], hex(v), refs)
