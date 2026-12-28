"""渲染玩具房的小岛图：blender -b --python render.py -- parts.npz out.png [采样数]"""
import bpy, sys, json, random
import numpy as np
from math import *
from mathutils import Vector, Matrix
A=sys.argv[sys.argv.index('--')+1:]
Z=np.load(A[0]); META=json.loads(str(Z['meta'])); N=int(A[2]) if len(A)>2 else 64
bpy.ops.wm.read_factory_settings(use_empty=True); S=bpy.context.scene
rnd=random.Random(4)
lin=lambda h:[(c/12.92 if c<=.04045 else ((c+.055)/1.055)**2.4) for c in (int(h.lstrip('#')[i:i+2],16)/255 for i in (0,2,4))]
MATS={}
def mat(h,rough=.45,glow=0,sss=.12,grad=None,noise=0):
    key=(h,rough,glow,sss,grad,noise)
    if key in MATS: return MATS[key]
    m=bpy.data.materials.new(h); m.use_nodes=True; nt=m.node_tree; b=next(n for n in nt.nodes if n.type=='BSDF_PRINCIPLED'); c=lin(h)
    b.inputs['Base Color'].default_value=(*c,1); b.inputs['Roughness'].default_value=rough
    b.inputs['Subsurface Weight'].default_value=sss; b.inputs['Subsurface Radius'].default_value=(.25,.12,.08); b.inputs['Subsurface Scale'].default_value=.25
    if glow: b.inputs['Emission Color'].default_value=(*c,1); b.inputs['Emission Strength'].default_value=glow
    if grad:      # 上面一个颜色、下面一个颜色
        g=nt.nodes.new('ShaderNodeNewGeometry'); sx=nt.nodes.new('ShaderNodeSeparateXYZ'); mr=nt.nodes.new('ShaderNodeMapRange'); r=nt.nodes.new('ShaderNodeValToRGB')
        nt.links.new(g.outputs['Position'],sx.inputs[0]); nt.links.new(sx.outputs['Z'],mr.inputs['Value']); mr.inputs['From Min'].default_value=grad[1]; mr.inputs['From Max'].default_value=grad[2]
        r.color_ramp.elements[0].color=(*lin(grad[0]),1); r.color_ramp.elements[1].color=(*c,1); nt.links.new(mr.outputs[0],r.inputs[0]); nt.links.new(r.outputs[0],b.inputs['Base Color'])
    MATS[key]=m; return m
def mesh(name,v,f,mats,mi=None,smooth=True):
    me=bpy.data.meshes.new(name); me.from_pydata([tuple(map(float,p)) for p in v],[],[[int(i) for i in q if i>=0] for q in f]); 
    for m in mats: me.materials.append(m)
    if mi is not None: me.polygons.foreach_set('material_index',np.asarray(mi,int))
    me.validate(); 
    if smooth: me.shade_smooth()
    o=bpy.data.objects.new(name,me); S.collection.objects.link(o); return o
def ico(c,r,m,sub=4,sq=(1,1,1)):
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=sub,radius=1,location=c); o=bpy.context.object; o.scale=[r*q for q in sq]; bpy.ops.object.shade_smooth(); o.data.materials.append(m); return o
def blob(name,balls,m,vox=.05,smooth=6):
    """一堆圆球融成一整团。"""
    L=[ico(c,r,m,4 if name=='cloud' else 3,sq) for c,r,sq in balls]
    for o in bpy.data.objects: o.select_set(o in L)
    bpy.context.view_layer.objects.active=L[0]; bpy.ops.object.join(); o=bpy.context.object; o.name=name
    q=o.modifiers.new('r','REMESH'); q.mode='VOXEL'; q.voxel_size=vox; q.use_smooth_shade=True
    q=o.modifiers.new('s','SMOOTH'); q.iterations=smooth; q.factor=.5
    return o
KID={'treehouse':{'wall':'#ffe3b0','window':'#ffae2e','door':'#f0503c','roof':'#ff7fa8','star':'#ffd23c','deck':'#e09a4e','post':'#b87440','rail':'#f0b060','ladder':'#b87440','step':'#e09a4e'},
     'teddy_bear':{}}
WARM={'#c98f5e':'#d99a5c'}
PLACE={'treehouse':((-.25,-2.45,0),1.06,(.0,.35,.10),0),'teddy_bear':((0,0,0),1.62,(1.98,-1.40,.07),-104),'blocks':((1.15,4.72,0),1.15,(-1.80,-1.25,.14),14),'ball':((5.44,.08,-.14),1.05,(-.72,-1.90,.10),0)}
for q in META:
    t,k,p,a=PLACE[q['id']]; v=(Z[f"v{q['n']}"]+t)*k; v[:,2]=np.where(v[:,2]<1.2,v[:,2]*.62,v[:,2]-.456) if q['id']=='treehouse' else v[:,2]; R=np.array(Matrix.Rotation(radians(a),3,'Z')); v=v@R.T+p
    if q['k']=='mesh':
        ms=[]
        G=Z[f"g{q['n']}"]; F=Z[f"f{q['n']}"]
        for r,h in zip(q['r'],q['c']):
            h=KID.get(q['id'],{}).get(r,WARM.get(h,h)); ms.append(mat(h,.5,0))
        if q['id']=='treehouse' and len(q['r'])>1:
            print('多色',q['r'],[int((G==i).sum()) for i in range(len(q['r']))])
            for i,nm in enumerate(q['r']):
                if nm not in('window','door') or not (G==i).any(): continue
                P=v[np.unique(F[G==i][F[G==i]>=0])]; front=P[:,1].min()
                P=P[P[:,1]<front+.12]
                groups=[P] if nm=='door' else [P[P[:,0]<P[:,0].mean()],P[P[:,0]>=P[:,0].mean()]]
                for U in groups:
                    a,b=U.min(0),U.max(0); cx=(a[0]+b[0])/2; w=(b[0]-a[0])/2
                    if nm=='door': ring=[(cx-w,a[2])]+[(cx+w*cos(t),b[2]-w+w*sin(t)) for t in np.linspace(pi,0,40)]+[(cx+w,a[2])]
                    else: cz=(a[2]+b[2])/2; ring=[(cx+w*cos(t),cz+w*sin(t)) for t in np.linspace(0,2*pi,60,endpoint=False)]
                    y=front-.012; mesh(nm,[(x,y,z) for x,z in ring]+[(x,y+.05,z) for x,z in ring],[tuple(range(len(ring)))]+[(j,(j+1)%len(ring),len(ring)+(j+1)%len(ring),len(ring)+j) for j in range(len(ring))],[mat(ms[i].name[:7] if 0 else KID['treehouse'][nm],.5,.75 if nm=='window' else 0)],None,False)
                    cu=bpy.data.curves.new('fr','CURVE'); cu.dimensions='3D'; cu.bevel_depth=.028; sp=cu.splines.new('POLY'); sp.points.add(len(ring)-1); sp.use_cyclic_u=nm=='window'
                    for j,(x,z) in enumerate(ring): sp.points[j].co=(x,y-.005,z,1)
                    cu.materials.append(mat('#ffffff',.5)); bpy.context.scene.collection.objects.link(bpy.data.objects.new('fr',cu))
            wall=q['r'].index('wall') if 'wall' in q['r'] else 0
            G=np.array([wall if q['r'][i] in('window','door') else i for i in G])
        o=mesh(q['id'],v,F,ms,G)
        if q['id']!='teddy_bear' or True:
            d=o.modifiers.new('e','EDGE_SPLIT') if False else None
    elif q['id'] in('teddy_bear',):
        c=v.mean(0); d=np.array([sin(radians(14)),-cos(radians(14)),.05])*.006
        if q['k']=='fill': mesh('m',np.vstack([v,c[None]])+d*(1 if q['c'][0]=='#281e28' else 2.4),[(i,(i+1)%len(v),len(v)) for i in range(len(v))],[mat(q['c'][0],.3,0,0)],None,False)
        else:
            cu=bpy.data.curves.new('l','CURVE'); cu.dimensions='3D'; cu.bevel_depth=.0085*q['w']; s=cu.splines.new('POLY'); s.points.add(len(v)-1)
            for i,x in enumerate(v): s.points[i].co=(*map(float,x),1)
            cu.materials.append(mat(q['c'][0],.4,0,0)); S.collection.objects.link(bpy.data.objects.new('l',cu))
# ---- 岛：草顶、石头、云
RX,RY=3.05,2.35
edge=lambda a:1+.045*sin(3*a+.6)+.03*sin(5*a+2)
def disc(name,rs,m,n=120):
    v=[];f=[]
    for r,z in rs:
        for i in range(n):
            a=2*pi*i/n; v.append((RX*r*edge(a)*cos(a),RY*r*edge(a)*sin(a),z+.02*sin(7*a)*r))
    for j in range(len(rs)-1):
        for i in range(n): f.append((j*n+i,j*n+(i+1)%n,(j+1)*n+(i+1)%n,(j+1)*n+i))
    f.append(tuple(range(n))[::-1]); f.append(tuple((len(rs)-1)*n+i for i in range(n)))
    return mesh(name,v,f,[m])
disc('grass',[(.86,-.34),(1.0,-.24),(1.03,-.08),(1.0,.04),(.9,.10),(.6,.13),(.3,.14),(.02,.14)],mat('#b8dc34',.8,0,.2,('#5fae2c',-.35,.1)))
G=mat('#c2e436',.8,0,.25); G2=mat('#94cc30',.8,0,.25); G3=mat('#e0ea4c',.8,0,.25)
def tuft(x,y,z,h,lean,m):      # 一根草：三角的小尖
    w=.030+.018*rnd.random(); a=rnd.random()*pi; dx,dy=cos(a)*w,sin(a)*w
    return [(x-dx,y-dy,z),(x+dx,y+dy,z),(x+lean[0]*.5+dx*.6,y+lean[1]*.5+dy*.6,z+h*.6),(x+lean[0]*.5-dx*.6,y+lean[1]*.5-dy*.6,z+h*.6),(x+lean[0],y+lean[1],z+h)]
for m in (G,G2,G3):
    v=[];f=[]
    for i in range(4200):
        a=rnd.random()*2*pi; r=sqrt(rnd.random())*1.0 if i%3 else 1.0+.035*rnd.random()
        x,y=RX*r*edge(a)*cos(a),RY*r*edge(a)*sin(a); out=max(0,(r-.93)/.1); z=.12-.10*max(0,(r-.6)/.4)**2-(.12*rnd.random() if r>1 else 0)
        l=(cos(a)*.10*out+rnd.uniform(-.03,.03),sin(a)*.10*out+rnd.uniform(-.03,.03)); b=len(v); v+=tuft(x,y,z-.02,(.07+.07*rnd.random())*(1+.5*out)*(1-1.5*min(out,1)),l,m); f+=[(b,b+1,b+2,b+3),(b+3,b+2,b+4)]
    mesh('blades',v,f,[m])
def rocks():
    L=[]
    for i in range(46):
        a=2*pi*i/46+rnd.uniform(-.05,.05); r=.84; z=-.56-.14*rnd.random(); L.append(((RX*r*cos(a),RY*r*sin(a),z),.34+.12*rnd.random(),(1,1,1.05)))
    for i in range(30):
        a=2*pi*rnd.random(); r=.62*rnd.random()+.1; L.append(((RX*r*cos(a),RY*r*sin(a),-.75-.35*(1-r)),.42+.18*rnd.random(),(1,1,1.1)))
    o=blob('rock',L,mat('#c09478',.85,0,.05,('#7f6a94',-1.4,-.2)),.07,1); d=o.modifiers.new('d','DECIMATE'); d.ratio=.06; return o
o=rocks()
lav=mat('#ecc9ee',.8,0,.4,('#b592ee',-2.0,-.45))
L=[((x,y,z),q,(1.15,1,.88)) for x,y,z,q in (
 (-3.15,-.35,-.62,.50),(-2.75,-1.00,-.82,.72),(-2.05,-1.45,-1.08,.60),(-1.45,-1.75,-1.30,.70),(-.75,-1.85,-1.42,.56),
 (.35,-2.05,-1.38,.86),(1.25,-1.95,-1.22,.66),(1.95,-1.60,-1.02,.78),(2.70,-1.05,-.86,.58),(3.15,-.45,-.62,.52),
 (-2.6,.5,-.75,.6),(2.6,.5,-.75,.6),(-1,-.8,-1.45,.7),(.9,-.9,-1.45,.75),(0,-1.3,-1.6,.6),(-3.35,.15,-.40,.34),(3.38,.05,-.42,.36),(-.15,-2.25,-1.05,.42),(2.35,-1.75,-.75,.40),(-2.25,-1.75,-.80,.42))]
blob('cloud',L,lav,.032,14)
# ---- 大树：树干在树屋后面，树冠是一团团叶子
bark=mat('#c98348',.7,0,.05,('#9a5c34',0,2.0))
blob('trunk',[((.0+.10*sin(z*1.4),1.35,z),.62-.10*min(z,1.6)+(.32*max(0,.5-z)),(1,1,1)) for z in np.linspace(0,3.2,16)]+[((s*(.5+.35*t),1.15-.1*t,.32-.22*t),.24-.08*t,(1,1,1)) for s in(-1,1) for t in(0,.5,1)]+[((s*(.30+1.45*t),1.05,1.05+1.35*t**1.25),.27-.09*t,(1,1,1)) for s in(-1,1) for t in np.linspace(0,1,12)]+[((s*(1.0+.75*t),1.05,1.62+.22*t),.15-.04*t,(1,1,1)) for s in(-1,1) for t in np.linspace(0,1,7)],bark,.045,4)
leafs=[mat('#8fd63a',.6,0,.3,('#4d9e2e',2.0,4.2)),mat('#a6e046',.6,0,.3,('#5fae30',2.0,4.2)),mat('#74c234',.6,0,.3,('#459428',1.9,4.1))]
g=random.Random(3)
big=[((0,1.25,3.30),1.02),((-1.35,1.20,2.80),.86),((1.35,1.20,2.80),.86),((-.78,1.1,3.35),.78),((.82,1.1,3.32),.78),((-2.10,1.15,2.45),.58),((2.10,1.15,2.45),.58)]
def leafy(name,big,k,m,vox):
    L=[]
    for c,r in big:
        L.append((c,r*.86,(1,1,1))); n=int(26+10*r)
        for i in range(n):
            z=1-1.75*(i+.5)/n; a=i*2.39996+g.random()*.6; q=sqrt(max(0,1-z*z))
            L.append(((c[0]+r*.80*q*cos(a),c[1]+r*.80*q*sin(a),c[2]+r*.80*z),r*(k+.09*g.random()),(1.12,1.12,.86)))
    return blob(name,L,m,vox,2)
for n,(c,r) in enumerate(big): leafy('leaf%d'%n,[(c,r)],.27,mat(('#b4e23c','#a6dc38','#bfe848')[n%3],.55,0,.3,('#4f9a2c',c[2]-r*.95,c[2]+r*.75)),.028)
# 小灌木和小花
for n,(x,y,r) in enumerate(((-2.55,.30,.44),(-2.10,.75,.54),(2.55,.40,.46),(2.10,.85,.56))): leafy('bush%d'%n,[((x,y,.26),r)],.30,mat('#a6dc38',.55,0,.3,('#4f9a2c',-.1,.62)),.02)
for x,y,h in ((-2.62,-.42,'#ffffff'),(-2.42,-.70,'#ffb0cc'),(2.62,-.46,'#ffb0cc'),(.62,-1.86,'#ffffff'),(.82,-2.0,'#ffd0e0'),(2.45,-.16,'#ffffff'),(-2.72,-.10,'#ffd0e0')):
    for i in range(5):
        a=2*pi*i/5+x; ico((x+.085*cos(a),y-.03,.30+.085*sin(a)),.062,mat(h,.6,0,.3),3,(1,.5,1))
    ico((x,y-.07,.30),.045,mat('#ffcf3c',.6),3); 
    ico((x,y,.18),.016,G2,2,(1,1,8))
sh=ico((1.96,-1.44,.135),.40,mat('#5f8f1e',.9,0,0),4,(1,.62,.05))
# ---- 光和镜头
def sun(rot,e,c,ang): 
    l=bpy.data.lights.new('s','SUN'); l.energy=e; l.color=c; l.angle=radians(ang); o=bpy.data.objects.new('s',l); o.rotation_euler=[radians(x) for x in rot]; S.collection.objects.link(o)
sun((46,0,-34),3.9,(1,.86,.60),10); sun((62,0,48),.9,(.82,.78,1),40); sun((-60,0,10),1.1,(.95,.75,1),30)
w=bpy.data.worlds.new('w'); S.world=w; w.use_nodes=True; b=next(n for n in w.node_tree.nodes if n.type=='BACKGROUND'); b.inputs[0].default_value=(.86,.80,1,1); b.inputs[1].default_value=.62
for p,e,c in (((0,-1.3,.7),26,(1,.72,.25)),): 
    l=bpy.data.lights.new('p','POINT'); l.energy=e; l.color=c; l.shadow_soft_size=.3; o=bpy.data.objects.new('p',l); o.location=p; S.collection.objects.link(o)
ca=bpy.data.cameras.new('c'); co=bpy.data.objects.new('c',ca); S.collection.objects.link(co); S.camera=co; ca.lens=70
d=Vector((0,-cos(radians(18)),sin(radians(18)))); look=Vector((0,0,1.28)); co.location=look+d*17.2; co.rotation_euler=(-d).to_track_quat('-Z','Y').to_euler()
S.render.engine='CYCLES'; S.cycles.samples=N; S.cycles.use_denoising=True; S.render.film_transparent=True
try:
    p=bpy.context.preferences.addons['cycles'].preferences; p.compute_device_type='OPTIX'; p.get_devices(); [setattr(x,'use',True) for x in p.devices]; S.cycles.device='GPU'
except Exception as e: print('CPU',e)
S.view_settings.view_transform='Standard'; S.view_settings.exposure=.0
S.render.resolution_x=S.render.resolution_y=1400 if N>40 else 900; S.render.image_settings.color_mode='RGBA'; S.render.filepath=A[1]; bpy.ops.render.render(write_still=True)
