"""托盘小图的小样：和 Island/IslandIcon.swift 同一套算法，改样子先在这里看。
用法：在 ios/ColorWorld 里跑 python ../tools/island/icons.py 存到哪.png（要 numpy、scipy、Pillow）。"""
import sys

import numpy as np, json
from PIL import Image, ImageDraw
J=json.load(open('Resources/island.json',encoding='utf8'))
def paper(kind,cols=None,ink=(168,150,130)):
    P=next(p for p in J['pieces'] if p['kind']==kind); S=4
    im=Image.new('RGB',(1600//S*2,1200//S*2),(255,255,255));d=ImageDraw.Draw(im);k=2/S
    for i,s in enumerate(P['parts']):
        t=s.split(); c=(cols[i%len(cols)] if cols else (255,255,255))
        if t[0]=='E':
            x,y,a,b=[float(v)*k for v in t[1:5]];d.ellipse([x-a,y-b,x+a,y+b],fill=c,outline=ink,width=6)
        else:
            q=[float(v)*k for v in t if v not in'MLZ'];q=list(zip(q[::2],q[1::2]));d.polygon(q,fill=c);d.line(q+[q[0],q[1]],fill=ink,width=6)
    l,t,w=[v*k for v in J['square']];return np.asarray(im.crop((int(l),int(t),int(l+w),int(t+w))).resize((256,256),Image.LANCZOS)).astype(float)/255
W=[(0,0),(1,0),(1,1),(0,1)]
class M:
    def __init__(s):s.q=[]
    def quad(s,p,uv,out):s.q.append((np.array(p,float),np.array(uv,float),np.array(out,float)))
    def box(s,l,h):
        for a in range(3):
            for g in(1,-1):s.face(l,h,a,g)
    def face(s,l,h,a,g,uv=W):
        at=h[a] if g>0 else l[a]
        if a==0:
            z=(h[2],l[2]) if g>0 else (l[2],h[2]);p=[(at,l[1],z[0]),(at,l[1],z[1]),(at,h[1],z[1]),(at,h[1],z[0])]
        elif a==1:
            z=(h[2],l[2]) if g>0 else (l[2],h[2]);p=[(l[0],at,z[0]),(h[0],at,z[0]),(h[0],at,z[1]),(l[0],at,z[1])]
        else:
            x=(l[0],h[0]) if g>0 else (h[0],l[0]);p=[(x[0],l[1],at),(x[1],l[1],at),(x[1],h[1],at),(x[0],h[1],at)]
        o=[0,0,0];o[a]=g;s.quad(p,uv,o);return p
    def add(s,o,at,t):
        def T(p):
            x,z=p[0]-.5,p[2]-.5;return [(p[0],p[1],p[2]),(.5-z,p[1],.5+x),(.5-x,p[1],.5-z),(.5+z,p[1],.5-x)][t]
        z=np.array(T((0,0,0)))
        for p,u,n in o.q:s.q.append((np.array([T(v) for v in p])+at,u,np.array(T(n))-z))
def block(m,at=(0,0,0),hid=()):
    at=np.array(at,float)
    for a in range(3):
        for g in(1,-1):
            if (a,g) not in hid:m.face(at,at+1,a,g)
def window(m,at=(0,0,0),hid=()):
    at=np.array(at,float);m.face(at,at+1,1,1);r,d=.13,.07
    for a in(0,2):
        for g in(1,-1):
            if (a,g) in hid: continue
            t=M();f=[np.array(v) for v in t.face(at,at+1,a,g)];o=np.zeros(3);o[a]=g
            on=lambda s,v,b:f[0]+(f[1]-f[0])*s+(f[3]-f[0])*v-o*b
            H=[(r,r),(1-r,r),(1-r,1-r),(r,1-r)]
            for k in range(4):
                j=(k+1)%4;p=[W[k],W[j],H[j],H[k]];m.quad([on(*q,0) for q in p],p,o)
                e=[H[k],H[j]];mid=on(.5,.5,0)-(on(*e[0],0)+on(*e[1],0))/2
                m.quad([on(*e[0],0),on(*e[1],0),on(*e[1],d),on(*e[0],d)],[e[0],e[1],e[1],e[0]],mid)
            m.quad([on(*h,d) for h in H],H,o)
def door(m,at=(0,0,0),op=0):
    s=M();a,b,w=.14,.86,.1
    s.box((a,0,0),(b,1,w));s.box((a,0,1-w),(b,1,1));s.box((a,.9,w),(b,1,1-w))
    m.add(s,np.array(at,float),1)
    L=M();L.box((-.035,.01,0),(.035,.89,.79));c,s_=np.cos(-np.pi/2+op),np.sin(-np.pi/2+op)
    hinge=np.array([.5-1*(.105-.5),0,.5])+at
    R=lambda p:np.array([p[0]*c+p[2]*s_,p[1],-p[0]*s_+p[2]*c])
    for p,u,n in L.q:m.quad([R(v)+hinge for v in p],u,R(n))
def stairs(m,at=(0,0,0),t=2):
    s=M();n=4
    for i in range(n):
        a,b=i/n,(i+1)/n;v0,v1,v2=i/n,(i*2+1)/8,(i+1)/n
        s.quad([(a,a,0),(a,a,1),(a,b,1),(a,b,0)],[(0,v0),(1,v0),(1,v1),(0,v1)],(-1,0,0))
        s.quad([(a,b,0),(a,b,1),(b,b,1),(b,b,0)],[(0,v1),(1,v1),(1,v2),(0,v2)],(0,1,0))
        for z in(0,1):s.quad([(a,0,z),(b,0,z),(b,b,z),(a,b,z)],[(a,0),(b,0),(b,b),(a,b)],(0,0,1 if z else -1))
    s.quad([(1,0,0),(1,0,1),(1,1,1),(1,1,0)],W,(1,0,0));m.add(s,np.array(at,float),t)
def fence(m,at=(0,0,0),arms=(0,2)):
    for w in arms:
        s=M();u=(.5,1) if w<2 else (.5,0)
        for z in(.465,.535):s.quad([(.5,.02,z),(1,.02,z),(1,.56,z),(.5,.56,z)],[(u[0],0),(u[1],0),(u[1],1),(u[0],1)],(0,0,z-.5))
        s.quad([(.5,.56,.465),(1,.56,.465),(1,.56,.535),(.5,.56,.535)],[(u[0],.97),(u[1],.97),(u[1],1),(u[0],1)],(0,1,0))
        for i in(0,1):
            a,b=.5+i*.25+.02,.5+i*.25+.23;U=lambda x:.5+(x-.5)*(1 if w<2 else -1);q=(a+b)/2
            for z in(.465,.535):s.quad([(a,.56,z),(b,.56,z),(q,.70,z)],[(U(a),.94),(U(b),.94),(U(q),.99)],(0,0,z-.5))
            for x,o in((a,-1),(b,1)):s.quad([(x,.56,.465),(x,.56,.535),(q,.70,.535),(q,.70,.465)],[(U(x),.94)]*2+[(U(q),.99)]*2,(o,.7,0))
        s.quad([(1,.02,.465),(1,.02,.535),(1,.56,.535),(1,.56,.465)],[(u[1],0)]*2+[(u[1],1)]*2,(1,0,0));m.add(s,np.array(at,float),w)
    a=np.array(at,float);m.box(a+(.43,0,.43),a+(.57,.76,.57))
def roof(m,cells,y=0):
    def rise(x,z,c):
        near=1
        for a in range(c[0]-2,c[0]+3):
            for b in range(c[1]-2,c[1]+3):
                if (a,b) in cells:continue
                near=min(near,max(max(a-x,x-a-1,0),max(b-z,z-b-1,0)))
        return y+.1+near*.85
    for c in cells:
        for i in(0,1):
            for k in(0,1):
                pt=lambda i,k:((c[0]+i/2,rise(c[0]+i/2,c[1]+k/2,c),c[1]+k/2),(i/2,1-k/2))
                a,b,d,e=pt(i,k),pt(i+1,k),pt(i+1,k+1),pt(i,k+1)
                for t in([a,b,d],[a,d,e]) if abs(b[0][1]-e[0][1])<1e-4 else ([a,b,e],[b,d,e]):m.quad([q[0] for q in t],[q[1] for q in t],(0,1,0))
        for w,(dx,dz) in enumerate([(1,0),(0,1),(-1,0),(0,-1)]):
            if (c[0]+dx,c[1]+dz) not in cells:
                s=M();s.quad([(1,0,0),(1,0,1),(1,.1,1),(1,.1,0)],[(0,0),(1,0),(1,.1),(0,.1)],(1,0,0));m.add(s,np.array([c[0],y,c[1]],float),w)
def render(ms,side=168,yaw=.55,pitch=.45,ss=3):
    N=side*ss;c,s=np.cos(yaw),np.sin(yaw);cp,sp=np.cos(pitch),np.sin(pitch)
    R=np.array([[c,0,-s],[-s*sp,cp,-c*sp],[s*cp,sp,c*cp]])
    A=[(p@R.T,u,o,p,t) for m,t in ms for p,u,o in m.q];al=np.concatenate([a[0] for a in A]);lo,hi=al.min(0),al.max(0)
    k=N*.94/max(hi[0]-lo[0],hi[1]-lo[1]);mid=(lo+hi)/2
    Z=np.full((N,N),-1e9);C=np.zeros((N,N,4));L=np.array([-.62,.8,.42]);L/=np.linalg.norm(L)
    for q,u,o,p,tex in A:
        n=np.cross(p[1]-p[0],p[2]-p[0]);n/=np.linalg.norm(n)+1e-9
        if n@o<0:n=-n
        if (R@n)[2]<=0:continue
        x=(q[:,0]-mid[0])*k+N/2;y=N/2-(q[:,1]-mid[1])*k
        up=n[1]*.5+.5;t=np.clip((n@L+.15)/.9,0,1);sun=t*t*(3-2*t)
        sh=(np.array([.74,.70,.78])*(1-up)+np.array([.83,.835,.92])*up)*(1-sun)+np.array([1.045,1.02,.98])*sun
        for a in range(1,len(p)-1):
            I=[0,a,a+1];X,Y=x[I],y[I];d=(X[1]-X[0])*(Y[2]-Y[0])-(X[2]-X[0])*(Y[1]-Y[0])
            if abs(d)<1e-6:continue
            x0,x1,y0,y1=int(max(X.min(),0)),int(min(X.max()+1,N-1)),int(max(Y.min(),0)),int(min(Y.max()+1,N-1))
            gx,gy=np.meshgrid(np.arange(x0,x1+1)+.5,np.arange(y0,y1+1)+.5)
            b=((gx-X[0])*(Y[2]-Y[0])-(X[2]-X[0])*(gy-Y[0]))/d;g=((X[1]-X[0])*(gy-Y[0])-(gx-X[0])*(Y[1]-Y[0]))/d;w0=1-b-g
            z=w0*q[0,2]+b*q[a,2]+g*q[a+1,2];ok=(w0>=-1e-4)&(b>=-1e-4)&(g>=-1e-4)&(z>Z[y0:y1+1,x0:x1+1])
            U=w0*u[0,0]+b*u[a,0]+g*u[a+1,0];V=w0*u[0,1]+b*u[a,1]+g*u[a+1,1]
            col=tex[np.clip(((1-V)*256).astype(int),0,255),np.clip((U*256).astype(int),0,255)]*sh
            Z[y0:y1+1,x0:x1+1][ok]=z[ok];C[y0:y1+1,x0:x1+1][ok]=np.concatenate([np.clip(col,0,1),np.ones(col.shape[:2]+(1,))],2)[ok]
    return Z,C,ss
def outline(Z,C,ss,w=2.2,ink=(.45,.36,.38)):
    # 外轮廓描一圈线
    from scipy.ndimage import binary_dilation as D
    r=int(w*ss);yy,xx=np.mgrid[-r:r+1,-r:r+1];a=C[...,3]>0;e=D(a,(xx*xx+yy*yy)<=r*r)&~a
    C=C.copy();C[e]=(*ink,1);return C
def done(C,ss,side):
    C=C.copy();C[...,:3]*=C[...,3:];c=C.reshape(side,ss,side,ss,4).mean((1,3));c[...,:3]/=np.maximum(c[...,3:],1e-6);return Image.fromarray((np.clip(c,0,1)*255).astype('uint8'),'RGBA')
if __name__=='__main__':
    cols={'block':['#ff3b30'],'door':['#0a84ff','#ffd60a','#ffd60a','#ff3b30'],'roof':['#a259e6','#ff8fa3'],'window':['#ffd60a','#5ac8fa','#5ac8fa','#5ac8fa','#5ac8fa'],'fence':['#34c759','#ffd60a'],'stairs':['#ff9f0a','#8fd14f']}
    hx=lambda h:tuple(int(h[i:i+2],16) for i in(1,3,5))
    sheet=Image.new('RGB',(180*6,180*3),(236,244,226))
    for i,k in enumerate(['block','door','window','roof','stairs','fence']):
        for r in(0,1):
            t=paper(k,[hx(c) for c in cols[k]] if r else None);wt=paper('block');m=M();ex=[]
            if k=='block':block(m)
            if k=='door':door(m,op=1.0)
            if k=='window':window(m)
            if k=='roof':roof(m,{(a,b) for a in(0,1) for b in(0,1)},.6);e=M();e.box((.12,0,.12),(1.88,.6,1.88));ex=[(e,np.full((256,256,3),.93))]
            if k=='stairs':stairs(m)
            if k=='fence':fence(m)
            Z,C,ss=render([(m,t)]+ex,yaw={'door':.32,'fence':.3}.get(k,.55),pitch={'door':.22,'fence':.3,'roof':.3}.get(k,.45));im=done(outline(Z,C,ss),ss,168);sheet.paste(im,(i*180+6,r*180+6),im)
            if not r:
                s=im.resize((62,62),Image.LANCZOS);sheet.paste(s,(i*180+60,2*180+30),s)
    sheet.save(sys.argv[1])
