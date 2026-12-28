import sys; sys.path.insert(0,'ios/tools/kid')
import numpy as np, build
from PIL import Image
def rabbit(t=1,path='../rabbit.npz'):
    d=np.load(path); keep=(d['mat']!='ink')
    M=d['f%d'%t]; P=np.c_[d['points'],np.ones(len(d['points']))]
    pts=np.einsum('ij,ijk->ik',d['weights'],np.einsum('nj,kjl->nkl',P,M)[...,:3])
    return d,keep,pts
class O: pass
def mesh(pts,faces,owner,line):
    m=build.Mesh.__new__(build.Mesh); m.points=pts;m.faces=faces;m.owner=owner;m.region=np.full(len(faces),2);m.line=line;m.normals=build.normals(pts,faces);return m
def shot(sets,eye,size=(420,560),span=1.75,middle=(0,0,.75),pal=None):
    P,F,Ow,L,C=[],[],[],[],[];b=0
    for pts,faces,cols,line in sets:
        P.append(pts);F.append(faces+b);b+=len(pts);C+=list(cols);L.append(np.full(len(pts),line))
    F=np.vstack(F); m=mesh(np.vstack(P),F,np.arange(len(F)),np.concatenate(L))
    u,inv=np.unique(np.array(C),axis=0,return_inverse=True); inv=inv.ravel()
    paper=np.full((1200,1600,3),255,np.uint8)
    for i,c in enumerate(u): paper[0:8,i*8:i*8+8]=c
    uv=np.stack([inv*8+4.,np.full(len(inv),4.)],1)[:,None].repeat(4,1)
    return build.picture(m,uv,paper,m.points,size=size,eye=eye,span=span,middle=middle,ink=.008)
if __name__=='__main__':
    page=Image.new('RGB',(420*5,560),(226,238,214))
    for i,(t,e) in enumerate([(1,(1,0,.1)),(1,(.3,1,.1)),(1,(-1,.4,.2)),(77,(.8,.6,.1)),(131,(1,.5,.3))]):
        d,k,p=rabbit(t); f=d['faces'][k]; dark=np.zeros(len(f),bool)
        page.paste(shot([(p,f,[(214,190,160)]*len(f),.0)],e),(i*420,0))
    page.save('../rab.png')
