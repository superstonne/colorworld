import numpy as np,json,sys
from PIL import Image,ImageDraw
from scipy.ndimage import maximum_filter,minimum_filter,distance_transform_edt
from pathlib import Path
base=Path(__file__).parent
for name,(parts,colors) in json.load(open(base/'mesh.json')).items():
 d=base/'export'/'paint'/name; d.mkdir(parents=True,exist_ok=True)
 W,H=1600,1200
 ids=np.zeros((H,W),np.uint8); depth=np.full((H,W),np.inf)
 for k,v,f in parts:
  v=np.array(v);v[:,0]=v[:,0]*W-.5;v[:,1]=(1-v[:,1])*H-.5
  for ((a,b,c),(e,g,h),(i,j,l)) in v[f]:
   x=max(0,int(np.ceil(min(a,e,i))));X=min(W,int(max(a,e,i))+1)
   y=max(0,int(np.ceil(min(b,g,j))));Y=min(H,int(max(b,g,j))+1)
   if x>=X or y>=Y:continue
   det=(e-a)*(j-b)-(g-b)*(i-a)
   if abs(det)<1e-8:continue
   u=np.arange(x,X)-a;t=np.arange(y,Y)[:,None]-b
   m=(u*(j-b)-t*(i-a))/det;n=(t*(e-a)-u*(g-b))/det
   z=c+m*(h-c)+n*(l-c)
   r=depth[y:Y,x:X];ok=(m>=-1e-7)&(n>=-1e-7)&(m+n<1.0000001)&(z<r)
   r[ok]=z[ok];ids[y:Y,x:X][ok]=k
 print(name,np.unique(ids,return_counts=True))
 palette=np.array([[0,0,0]]+[[i*67%256,i*139%256,i*203%256] for i in range(1,256)],np.uint8)
 Image.fromarray(palette[ids]).save(d/'regions.png')
 edge=(maximum_filter(ids,2)!=minimum_filter(ids,2))
 alpha=np.clip(3-distance_transform_edt(~edge),0,1)
 ink=Image.new('RGBA',(W,H),(28,28,30));ink.putalpha(Image.fromarray((alpha*255).astype('uint8')))
 cols=np.array([[255]*3]+[list(bytes.fromhex(c)) for c in colors],np.uint8)
 bw=Image.new('RGB',(W,H),'white');pic=Image.fromarray(cols[ids])
 if name=='rabbit':
  # 0.8 m canvas centred at (0,.28)
  layer=Image.new('RGBA',(W*3,H*3));p=ImageDraw.Draw(layer)
  def xy(x,z):return (round(2400+x*6000),round(3480-z*6000))
  def dot(x,z,r,col):
   X,Y=xy(x,z);R=round(r*6000);p.ellipse((X-R,Y-R,X+R,Y+R),fill=col)
  black='#1c1c1e'
  dot(.117,.333,.014,black);dot(.113,.338,.004,'white')
  dot(.202,.311,.007,black)
  def curve(points,w,col):
   pts=[xy(*q) for q in points];p.line(pts,fill=col,width=w*3,joint='curve')
   for q in points[::len(points)-1]:dot(*q,w/4000,col)
  curve([(.17+t*.032,.301-.010*np.sin(t*np.pi)) for t in np.linspace(0,1,50)],6,black)
  ink=Image.alpha_composite(ink,layer.resize((W,H),Image.Resampling.LANCZOS))
  layer=Image.new('RGBA',(W*3,H*3));p=ImageDraw.Draw(layer)
  for z,col in [(.147,'#7637dc'),(.121,'#ffdf2b')]:
   curve([(-.156+.122*t,z+.009*np.sin(11*t)+.007*t) for t in np.linspace(0,1,100)],19,col)
  for x,z,r in [(.079,.295,.012),(.054,.303,.006),(.098,.281,.005)]:dot(x,z,r,'#ff4767')
  pic.paste((L:=layer.resize((W,H),Image.Resampling.LANCZOS)),mask=L)
 ink.save(d/'lines.png')
 for im in [bw,pic]:im.paste(ink,mask=ink)
 bw.save(base/('paint_'+name+'.png'));pic.save(base/(name+'_painted.png'))
