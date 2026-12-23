from pathlib import Path
import numpy as np,json
from PIL import Image
base=Path('Media')
data=(base/'room.bin').read_bytes()
offset=0;roles=set();tri=0
for b in json.loads((base/'room.json').read_text()):
 assert offset==b['offset']
 n=b['vertices'];k=b['indices'];roles.add(b['role'])
 v=np.frombuffer(data,'<f4',n*8,offset).reshape(-1,8)
 assert np.isfinite(v).all()
 offset+=32*n
 idx=np.frombuffer(data,'<u4',k,offset)
 assert k%3==0 and idx.max()<n
 offset+=4*k;tri+=k//3
 if b['tex']!=None:Image.open(base/('t%d.png'%b['tex'])).verify()
assert roles=={'fixed','sheer','drape','rotor'} and offset==len(data)
for x in ['white','sun']:Image.open(base/(x+'.png')).verify()
print('geometry & image checks passed',tri,offset)
