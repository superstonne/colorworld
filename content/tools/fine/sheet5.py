import os,random
from PIL import Image
random.seed(); os.makedirs('review7',exist_ok=True); key=[]; n=0
for sets in (('ua','ub'),('ra','rb'),('ba','bb')):
    fs=sorted(os.listdir(f'shots/{sets[0]}-old'))
    for i,f in enumerate(fs):
        n+=1; s=random.random()<.5; ims=[Image.open(f'shots/{d}-{v}/'+sorted(os.listdir(f'shots/{d}-old'))[i]).convert('RGB') for d in sets for v in(('new','old') if s else('old','new'))]
        w,h=ims[0].size; W=Image.new('RGB',(2*w+12,len(sets)*(h+12)),'white'); [W.paste(x,((k%2)*(w+12),(k//2)*(h+12))) for k,x in enumerate(ims)]; W.thumbnail((2200,1600)); W.save(f'review7/{n:02d}.jpg',quality=92); key.append((n,sets[0],f,'左新' if s else '右新'))
open('review7_key.txt','w',encoding='utf8').write('\n'.join(map(str,key)))
