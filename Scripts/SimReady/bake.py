#!/usr/bin/env python3
"""Bake the CC BY 4.0 NVIDIA SimReady visual meshes into Y-up, metre-scale USDZ.
Run from repo root with uv run Scripts/SimReady/bake.py [optional asset names].
"""
# /// script
# requires-python = ">=3.12,<3.13"
# dependencies = ["usd-core==26.11", "numpy==2.5.5", "fast-simplification==0.2.0"]
# ///
from pathlib import Path
import sys, subprocess, tempfile
import numpy as np
from pxr import Usd, UsdGeom, UsdUtils, Sdf, Gf
import fast_simplification as simplify

REV = 'c87614185fef57102b9c9dc1d44b5fa7a2a5d844'
REPO = 'https://huggingface.co/datasets/nvidia/simready-assets'
CACHE = Path('build/assets-work/source')
DEST = Path('iPhoneSensors/iPhoneSensors/SceneAssets/Models')

# Maximum desired triangle count, before retaining small material islands.
ASSETS = {
    'touring': ('steeringSystem_steering_wheel_d01', 11500),
    'sport': ('steeringSystem_steering_wheel_b01', 10800),
    'utility': ('steeringSystem_steering_wheel_e01', 8500),
    'yoke': ('steeringSystem_steering_wheel_f01', 8500),
    'bicycle': ('vehicle_bicycle_green_a01', 11200),
    'scooter': ('vehicle_scooter_white_a01', 5500),
    'cluster': ('interiorPart_dashboard_a01', 7000),
    'console': ('interiorPart_dashboard_panel_assembly_b01', 11500),
    'rearview': ('bodyPart_car_view_mirror_a01', 1300),
    'mirror': ('bodyPart_car_side_mirror_a01', 1400),
    'hood': ('bodyPart_hood_a01', 3300),
    'tire': ('wheelAssembly_tire_a01', 2800),
    'rim': ('wheelAssembly_wheel_rim_a01', 2500),
    'wiper': ('bodyPart_wiper_blades_b01', 650),
    'cone': ('construction_trafficCone_doubleBand_b01', 340),
    'post': ('construction_delineatorPost_chainHook_a01', 320),
    'barricade': ('environment_barricade_a01', 640),
}

def get_source(asset):
    folder = CACHE / asset
    # Only the visual stage. No GPU-specific simulation libraries or MDL required.
    for name in ('base.usda', 'geometries.usd', 'instances.usda', 'materials.usda', 'Physics/physics.usda'):
        path = folder / name
        path.parent.mkdir(parents=True, exist_ok=True)
        if not path.is_file():
            tmp = path.with_suffix('.part')
            subprocess.run(['curl','-fsSL','--retry','3',f'{REPO}/resolve/{REV}/{asset}/simready_usd/payloads/{name}',
                            '-o',str(tmp)],check=True)
            tmp.replace(path)
    return str(folder/'base.usda')

def surface(key, prim, token):
    # The app supplies its own PBR palette. Keep original material boundaries.
    s = token.lower()
    if key in ('cone', 'post'):
        return 'ivory' if 'vinyl' in s else 'rubber' if 'rubber' in s else 'orange'
    if key == 'barricade': return 'orange'
    if key == 'wiper': return 'rubber'
    if key == 'tire': return 'rubber'
    if key == 'rim': return 'alloy'
    if key == 'cluster' and prim.startswith('arrow_'): return None
    if 'glass' in s or prim.startswith('glass'):
        return 'mirror' if key in ('mirror','rearview') else None
    if 'painted' in s or key=='hood' and 'metal' in s: return 'paint'
    if 'carbon' in s: return 'carbon'
    if 'leather' in s: return 'leather'
    if 'metal' in s: return 'alloy'
    if 'fabric' in s: return 'fabric'
    if 'rubber' in s: return 'rubber'
    if 'red' in s: return 'red'
    if 'yellow' in s: return 'amber'
    if 'green' in s: return 'teal'
    if 'white' in s: return 'ivory'
    if 'blue' in s: return 'blue'
    if 'gray' in s: return 'gray'
    if 'black_b01' in s: return 'slate'
    return 'graphite'

def meshes(name, asset):
    stage = Usd.Stage.Open(get_source(asset))
    assert UsdGeom.GetStageUpAxis(stage)=='Z' and UsdGeom.GetStageMetersPerUnit(stage)==1
    cache = UsdGeom.XformCache()
    groups = {}
    for p in Usd.PrimRange.Stage(stage,Usd.TraverseInstanceProxies()):
        if not p.IsA(UsdGeom.Mesh) or not str(p.GetPath()).startswith('/RootNode/Geometry/'): continue
        m = UsdGeom.Mesh(p)
        transform = np.array(cache.GetLocalToWorldTransform(p))
        xyz = np.asarray(m.GetPointsAttr().Get()) @ transform[:3,:3] + transform[3,:3]
        # Forward on vehicle assemblies is +X. Panels present their +X face to driver.
        if name in ('sport','touring','yoke','utility'): xyz=xyz[:,[1,0,2]]*[1,-1,1]
        elif name in ('bicycle','scooter','hood'): xyz=xyz[:,[1,2,0]]*[-1,1,-1]
        elif name=='tire': xyz=xyz[:,[1,2,0]]*[1,1,1]
        elif name=='rim': xyz=xyz[:,[0,2,1]]*[1,1,-1]
        else: xyz=xyz[:,[1,2,0]]
        counts=np.asarray(m.GetFaceVertexCountsAttr().Get())
        assert np.isin(counts,[3,4]).all()
        indices=np.asarray(m.GetFaceVertexIndicesAttr().Get())
        start=np.cumsum(counts,dtype=np.int64)-counts
        subsets=[UsdGeom.Subset(k) for k in p.GetChildren() if k.IsA(UsdGeom.Subset)]
        for sub in subsets or [None]:
            mat=surface(name,p.GetName(),sub.GetPrim().GetName() if sub else p.GetName())
            if not mat: continue
            ids=np.asarray(sub.GetIndicesAttr().Get()) if sub else np.arange(len(counts))
            f=start[ids]
            faces=np.vstack([indices[f[:,None]+[0,1,2]],indices[f[counts[ids]==4,None]+[0,2,3]]])
            if (m.GetOrientationAttr().Get()=='leftHanded') != (np.linalg.det(transform[:3,:3])<0):
                faces=faces[:,::-1]
            unique,fs=np.unique(faces.ravel(), return_inverse=True)
            groups.setdefault(mat,[]).append((xyz[unique],fs.reshape(-1,3)))
    assert groups
    # Wheels are pivoted at their rims, the bicycle at the centre of its grip bar.
    all_points = np.vstack([v for parts in groups.values() for v,_ in parts])
    centre=(all_points.max(0)+all_points.min(0))/2
    if name in ('sport','touring','utility'): centre[2]=all_points[:,2].max()-0.026
    if name=='bicycle': centre=np.array([.027,.904,-.397])
    if name in ('cone','post','barricade','scooter'): centre[1]=all_points[:,1].min()
    for key,parts in groups.items():
        offset=np.cumsum([0]+[len(v) for v,_ in parts])
        vertices=np.vstack([v for v,_ in parts])-centre
        faces=np.vstack([f+i for i,(_,f) in zip(offset,parts)])
        if name == 'bicycle':
            # Rider's POV. The saddle and rear triangle are behind the rider
            # and would otherwise cross the camera near plane on wide screens.
            faces=faces[vertices[faces,2].max(axis=1)<.35]
            if not len(faces): continue
            used,ids=np.unique(faces.ravel(), return_inverse=True)
            vertices,faces=vertices[used],ids.reshape((-1,3))
        yield key,vertices,faces

def bake(name):
    asset, budget=ASSETS[name]
    parts=list(meshes(name,asset))
    weight=sum(len(f)**.73 for _,_,f in parts)
    with tempfile.TemporaryDirectory() as temp:
        path=str(Path(temp)/(name+'.usdc'))
        stage=Usd.Stage.CreateNew(path)
        UsdGeom.SetStageUpAxis(stage,UsdGeom.Tokens.y)
        UsdGeom.SetStageMetersPerUnit(stage,1)
        root=UsdGeom.Xform.Define(stage,'/Model')
        stage.SetDefaultPrim(root.GetPrim())
        original=final=0
        for key,v,f in parts:
            original+=len(f)
            target=max(48,round(budget*len(f)**.73/weight))
            # Weld the original UV and normal splits before error-based reduction.
            if len(f)>target:
                v,ids=np.unique(v.round(6), axis=0,return_inverse=True)
                f=ids[f]
                f=f[(f[:,0]!=f[:,1]) & (f[:,0]!=f[:,2]) & (f[:,1]!=f[:,2])]
            if len(f)>target:
                v,f=simplify.simplify(v,f.astype(np.int32),target_count=target)
            # Some industrial parts contain thousands of isolated fasteners and
            # coincident shells. Collapse details below the model's pixel budget
            # before a second decimation, keeping the original surface samples.
            for grid in (512,256,128,80,48):
                if len(f)<target*1.2: break
                size=np.ptp(v,axis=0).max()/grid
                _,idx,ids=np.unique(np.rint(v/size),axis=0,return_index=True,return_inverse=True)
                v=v[idx]
                f=ids[f]
                f=f[(f[:,0]!=f[:,1]) & (f[:,0]!=f[:,2]) & (f[:,1]!=f[:,2])]
                _,idx=np.unique(np.sort(f,axis=1),axis=0,return_index=True)
                f=f[idx]
                if len(f)>target: v,f=simplify.simplify(v,f.astype(np.int32),target_count=target)
            # Rebuild normals in model space and split UVs at dominant-axis
            # boundaries so retained surfaces have a consistent material scale.
            a,b,c=v[f].transpose(1,0,2)
            normal=np.cross(b-a,c-a)
            valid=np.linalg.norm(normal,axis=1)>1e-11
            normal=normal[valid]
            f=f[valid]
            if not len(f): continue
            n=np.zeros_like(v)
            normal/=np.linalg.norm(normal,axis=1,keepdims=True)
            for col in f.T: np.add.at(n,col,normal)
            n/=np.maximum(1e-12,np.linalg.norm(n,axis=1,keepdims=True))
            axis=np.argmax(np.abs(normal),axis=1)
            keys,faces=np.unique((f*3+axis[:,None]).ravel(),return_inverse=True)
            pos=v[keys//3].astype(np.float32)
            norm=n[keys//3].astype(np.float32)
            uv=np.take_along_axis(pos,np.array([[2,1],[0,2],[0,1]])[keys%3],axis=1)
            uv=uv*(3 if name in ('scooter','cone','post','barricade','hood') else 6)
            assert np.isfinite(pos).all() and np.isfinite(norm).all()
            mesh=UsdGeom.Mesh.Define(stage,'/Model/'+key)
            mesh.CreatePointsAttr(pos)
            mesh.CreateFaceVertexCountsAttr(np.full(len(f),3,np.int32))
            mesh.CreateFaceVertexIndicesAttr(faces.astype(np.int32))
            mesh.CreateSubdivisionSchemeAttr(UsdGeom.Tokens.none)
            mesh.CreateNormalsAttr(norm)
            mesh.SetNormalsInterpolation(UsdGeom.Tokens.vertex)
            mesh.CreateExtentAttr([Gf.Vec3f(*map(float,v)) for v in [pos.min(0),pos.max(0)]])
            UsdGeom.PrimvarsAPI(mesh).CreatePrimvar('st', Sdf.ValueTypeNames.TexCoord2fArray,UsdGeom.Tokens.vertex).Set(uv)
            final+=len(f)
        stage.GetRootLayer().Save()
        assert final and final < budget*1.6,(name,final)
        dest=DEST/(name+'.usdz')
        assert UsdUtils.CreateNewUsdzPackage(path,str(dest))
        print(name,original,'->',final,'triangles',dest.stat().st_size,flush=True)

if __name__=='__main__':
    DEST.mkdir(exist_ok=True,parents=True)
    for model in sys.argv[1:] or ASSETS: bake(model)
    (DEST/'Credits.txt').write_text('NVIDIA SimReady Assets © NVIDIA. CC BY 4.0\nhttps://creativecommons.org/licenses/by/4.0/\n'+REPO+
        '\nRevision '+REV+'\n\nVisual meshes extracted, reoriented, simplified, re-mapped and re-materialized for All Sensors. Simulation payloads omitted.\n\n'+
        ''.join(f'{key} — {value[0]}\n' for key,value in ASSETS.items()))
