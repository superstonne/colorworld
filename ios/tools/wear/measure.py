import numpy as np
d=np.load('../rabbit.npz'); k=d['mat']!='ink'; J=[j.split('/')[-1] for j in d['joints']]; P=d['points']; W=d['weights']
used=np.unique(d['faces'][k]); w=W[used]; p=P[used]; print(J, len(used))
top=w.argmax(1)
for i,j in enumerate(J):
    q=p[top==i]
    if len(q): print(j,len(q),q.min(0).round(3),q.max(0).round(3))
b=p[(w[:,J.index('body')]+w[:,J.index('cr')])>.55]
print('body')
for z in np.arange(.14,.62,.04):
    s=b[abs(b[:,2]-z)<.022]
    if len(s): print(round(z,2),len(s),'x',s[:,0].min().round(3),s[:,0].max().round(3),'y',s[:,1].min().round(3),s[:,1].max().round(3))
for side,sg in (('L',1),('R',-1)):
    a=p[w[:,J.index('arm'+side)]>.5]; o=np.array([0,.137*sg,.485]); u=a.mean(0)-o; u/=np.linalg.norm(u); t=(a-o)@u; r=np.linalg.norm((a-o)-t[:,None]*u,axis=1); print('arm',side,u.round(3),t.min().round(3),t.max().round(3))
    for x in np.arange(-.05,.3,.03):
        s=abs(t-x)<.016
        if s.any(): print('  ',round(x,2),s.sum(),r[s].max().round(3), ((a-o)-t[:,None]*u)[s].mean(0).round(3))
    l=p[w[:,J.index('leg'+side)]>.5]; print('leg')
    for z in np.arange(.08,.32,.03):
        s=l[abs(l[:,2]-z)<.016]
        if len(s): print('  ',round(z,2),len(s),s.min(0).round(3),s.max(0).round(3))
    f=p[w[:,J.index('foot'+side)]>.5]; print('foot',f.min(0).round(3),f.max(0).round(3))
h=p[w[:,J.index('head')]>.6]; print('head')
for z in np.arange(.5,1.1,.05):
    s=h[abs(h[:,2]-z)<.026]
    if len(s): print('  ',round(z,2),s.min(0).round(3)[:2],s.max(0).round(3)[:2])
