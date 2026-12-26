from pxr import Usd, UsdSkel, UsdGeom
import sys
for f in sys.argv[sys.argv.index('--')+1:]:
    s=Usd.Stage.Open(f); p=list(s.Traverse()); k=UsdSkel.Skeleton(next(q for q in p if q.IsA(UsdSkel.Skeleton))); m=UsdGeom.Mesh(next(q for q in p if q.IsA(UsdGeom.Mesh) and q.GetName().startswith('el_')))
    v=UsdGeom.PrimvarsAPI(m.GetPrim()); print(f[-40:], len(k.GetJointsAttr().Get()), k.GetJointsAttr().Get()[-1], s.GetEndTimeCode(), '点', len(m.GetPointsAttr().Get()), '面', len(m.GetFaceVertexCountsAttr().Get()), '每点骨头', v.GetPrimvar('skel:jointWeights').GetElementSize())
