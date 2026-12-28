# 把动物模型读成 npz：点、面、权重、骨头、贴图坐标，和每段动作的骨头矩阵
import sys
from pxr import Usd,UsdGeom,UsdSkel
import numpy as np
f,out=sys.argv[1:3]
s=Usd.Stage.Open(f); cache=UsdSkel.Cache()
root=[p for p in s.Traverse() if p.IsA(UsdSkel.Root)][0]; cache.Populate(UsdSkel.Root(root),Usd.PrimDefaultPredicate)
sk=[p for p in s.Traverse() if p.IsA(UsdSkel.Skeleton)][0]; q=cache.GetSkelQuery(UsdSkel.Skeleton(sk))
P,F,Wt,U,M=[],[],[],[],[];b=0;n=len(q.GetJointOrder())
for p in s.Traverse():
    if not p.IsA(UsdGeom.Mesh) or 'shadow' in str(p.GetPath()): continue
    m=UsdGeom.Mesh(p); pts=np.array(m.GetPointsAttr().Get()); c=np.array(m.GetFaceVertexCountsAttr().Get()); ix=np.array(m.GetFaceVertexIndicesAttr().Get())
    sq=cache.GetSkinningQuery(p); ji,jw=sq.ComputeJointInfluences(); k=sq.GetNumInfluencesPerComponent(); ji=np.array(ji).reshape(-1,k);jw=np.array(jw).reshape(-1,k)
    w=np.zeros((len(pts),n)); np.add.at(w,(np.arange(len(pts))[:,None],ji),jw)
    uv=np.array(UsdGeom.PrimvarsAPI(m).GetPrimvar('paint').ComputeFlattened())
    subs={x.GetPrim().GetName():set(x.GetIndicesAttr().Get()) for x in UsdGeom.Subset.GetAllGeomSubsets(m)}
    print(p.GetPath(),pts.shape,len(c),{a:len(v) for a,v in subs.items()}, uv.shape)
    at=0
    for i,cc in enumerate(c):
        v=ix[at:at+cc]; F.append([*(v+b)]+([v[-1]+b] if cc==3 else [])); U.append([*uv[at:at+cc]]+([uv[at+cc-1]] if cc==3 else [])); 
        M.append(next((a for a,z in subs.items() if i in z),'?')); at+=cc
    P.append(pts);Wt.append(w);b+=len(pts)
bind=np.array([np.array(x) for x in q.GetJointWorldBindTransforms()]) if hasattr(q,'GetJointWorldBindTransforms') else np.array(UsdSkel.Skeleton(sk).GetBindTransformsAttr().Get())
frames={}
for t in (1,30,70,77,85,100,110,115,131,200,269,338,360):
    frames[str(t)]=np.array([np.array(x) for x in q.ComputeSkinningTransforms(t)])
np.savez(out,points=np.vstack(P),faces=np.array(F),weights=np.vstack(Wt),uv=np.array(U),mat=np.array(M),bind=bind,joints=np.array([str(j) for j in q.GetJointOrder()]),**{'f'+k:v for k,v in frames.items()})
