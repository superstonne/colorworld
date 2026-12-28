"""把玩具房里要出现在岛上的几样东西的网格和颜色存成 npz。"""
import sys, json, numpy as np
sys.path.insert(0,'.'); sys.dont_write_bytecode=True
import world, actors, colorize
E={e.id:e for e in world.build()}
E['teddy_bear']=actors.make('teddy_bear')
out={}
def hexof(id,r): 
    h=colorize.PAL[id].get(r,'#ffffff'); return colorize.C.get(h,h)
meta=[]
n=0
for id in ('treehouse','teddy_bear','blocks','ball'):
    e=E[id]
    for s in e.solids:
        if getattr(s,'hide',False): continue
        rs=s.region if isinstance(s.region,(list,tuple)) else [s.region]
        f=s.f; c=np.stack([s.v[np.where(q>=0,q,q[0])].mean(0) for q in f]) if len(rs)>1 else None
        g=s.reg(c) if len(rs)>1 and s.reg else np.zeros(len(f),int)
        out[f'v{n}'],out[f'f{n}'],out[f'g{n}']=s.v,f,g
        meta.append(dict(k='mesh',id=id,n=n,c=[hexof(id,r) for r in rs],r=rs)); n+=1
    for m in e.marks:
        p=np.asarray(m['p'],float); p=p-(0 if e.kind!='actor' else 0)
        out[f'v{n}']=p; meta.append(dict(k='fill' if m.get('fill') else 'line',id=id,n=n,c=[ '#%02x%02x%02x'%tuple(m.get('c',(40,30,40)))],w=float(m.get('w',1)))); n+=1
out['meta']=json.dumps(meta)
np.savez(sys.argv[1],**out); print(n,{i:(np.concatenate([s.v for s in E[i].solids]).min(0).round(2).tolist(),np.concatenate([s.v for s in E[i].solids]).max(0).round(2).tolist()) for i in ('treehouse','teddy_bear','blocks','ball')})
