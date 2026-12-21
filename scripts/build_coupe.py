"""Build the original two-door demonstrator, in metres. Run with Blender 4.5 LTS."""
import math
import os
import bpy
import bmesh
from mathutils import Vector

bpy.ops.wm.read_factory_settings(use_empty=True)
pi, sin, cos = math.pi, math.sin, math.cos
materials = {}
for name, rgb, metal, rough in [
    ("Paint", "2684d5", .68, .19), ("Glass", "152739", .56, .115),
    ("Tyre", "15171c", .02, .57), ("Trim", "0f151c", .2, .29),
    ("Rim", "c5d4e2", .74, .23), ("Steel", "556374", .65, .34),
    ("Leather", "5b392f", 0, .52), ("Red", "ec2823", .1, .2),
    ("Lamp", "bcefff", .04, .1), ("Signal", "f99b26", .12, .22)]:
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    color = tuple((int(rgb[i:i+2], 16) / 255) ** 2.2 for i in (0, 2, 4)) + (1,)
    m.diffuse_color = color
    node = m.node_tree.nodes.get("Principled BSDF")
    node.inputs["Base Color"].default_value = color
    node.inputs["Metallic"].default_value = metal
    node.inputs["Roughness"].default_value = rough
    if name in ("Lamp", "Signal", "Red"):
        node.inputs["Emission Color"].default_value = color
        node.inputs["Emission Strength"].default_value = 2
    if name == "Paint":
        node.inputs["Coat Weight"].default_value = .72
        node.inputs["Coat Roughness"].default_value = .1
    if name == "Glass":
        node.inputs["Transmission Weight"].default_value = .22
    materials[name] = m

group = "Shell"
def finish(obj, mat, bevel=0, smooth=False):
    obj.name = group + "_" + mat
    obj.data.materials.append(materials[mat])
    if bevel:
        mod = obj.modifiers.new("Edge", 'BEVEL')
        mod.width = bevel
        mod.segments = 2 if mat in {"Rim", "Trim", "Tyre"} else 3
        mod.limit_method = 'ANGLE'
        mod.angle_limit = .32
        mod.harden_normals = True
    for face in obj.data.polygons:
        face.use_smooth = smooth
    if bevel or smooth:
        obj.modifiers.new("Normals", 'WEIGHTED_NORMAL')
    return obj

def loft(stations, mat="Paint", bevel=.016, smooth=False):
    count = len(stations[0])
    vertices = [v for ring in stations for v in ring]
    faces = [list(range(count)), list(range(len(vertices)-count, len(vertices)))]
    for k in range(len(stations)-1):
        for i in range(count):
            a = k*count+i
            b = k*count+(i+1)%count
            faces.append([a, b, b+count, a+count])
    mesh = bpy.data.meshes.new("Panel")
    mesh.from_pydata(vertices, [], faces)
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(mat, mesh)
    bpy.context.collection.objects.link(obj)
    return finish(obj, mat, bevel, smooth)

def box(pos, dims, mat, bevel=.008, rot=(0, 0, 0)):
    bpy.ops.mesh.primitive_cube_add(size=1, location=pos)
    obj = bpy.context.object
    obj.dimensions = dims
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    obj.rotation_euler = rot
    return finish(obj, mat, bevel)

def bar(a, b, width, mat):
    v = Vector(b) - Vector(a)
    obj = box((Vector(a)+Vector(b))*.5, (width, width, v.length + .003), mat, width*.3)
    obj.rotation_euler = v.to_track_quat("Z", "Y").to_euler()

def disc(x, y, z, radius, width, mat, rounding=.003, sides=48):
    bpy.ops.mesh.primitive_cylinder_add(vertices=sides, radius=radius, depth=width,
        location=(x, y, z), rotation=(pi/2, 0, 0))
    return finish(bpy.context.object, mat, rounding, True)

def panel(points, thickness, mat, bevel=.008):
    return loft([points, [tuple(Vector(p)+Vector(thickness)) for p in points]], mat, bevel)

# Longitudinal x, lateral y, vertical z. Split the sides for a real door aperture.
profile = [(-2.28,.72,.83),(-2.22,.84,.94),(-2.05,.90,.96),(-1.74,.945,.955),
           (-1.39,.964,.951),(-1.0,.935,.925),(-.69,.907,.918),(.12,.895,.895),
           (.92,.919,.865),(1.40,.957,.846),(1.75,.935,.81),(2.04,.878,.735),
           (2.245,.78,.693),(2.29,.71,.625)]
def cross(x):
    for a,b in zip(profile,profile[1:]):
        if a[0] <= x <= b[0]:
            t=(x-a[0])/(b[0]-a[0])
            return tuple(a[k]*(1-t)+b[k]*t for k in (1,2))
    raise ValueError(x)

def arch(x):
    d=abs(abs(x)-1.4)
    return .358 + math.sqrt(max(0, .393**2 - d*d)) if d < .393 else .174

def shell(x):
    w,h=cross(x)
    y=min(w-.058,.705)
    side=[(x,0,h+.026),(x,y*.62,h+.022),(x,y,h-.008),(x,y,.17),(x,0,.148)]
    return side + [(x,-v,z) for x,v,z in side[-2:0:-1]]
loft([shell(x) for x,w,h in profile], bevel=.033, smooth=True)
box((0,0,.146),(3.87,1.37,.075),"Trim",.022)

# Greenhouse and sloping front and rear glass.
for front,back,z1,z2,width1,width2 in [(.215,1.025,1.342,.88,.67,.813),(-.815,-1.81,1.347,.948,.69,.786)]:
    loft([[(front,-width1,z1),(front,0,z1+.02),(front,width1,z1),
           (front,width1,z1-.042),(front,0,z1-.021),(front,-width1,z1-.042)],
          [(back,-width2,z2),(back,0,z2+.038),(back,width2,z2),
           (back,width2,z2-.045),(back,0,z2-.006),(back,-width2,z2-.045)]],"Glass",.012)
def roof(x,w,h):
    return [(x,-w,h-.052),(x,-w*.9,h-.016),(x,0,h),(x,w*.9,h-.016),
            (x,w,h-.052),(x,w-.022,h-.087),(x,0,h-.05),(x,-w+.022,h-.087)]
loft([roof(-.91,.695,1.38),roof(-.68,.721,1.414),roof(-.12,.718,1.421),
      roof(.21,.697,1.387),roof(.28,.679,1.357)],bevel=.016,smooth=True)
def sunroof(x,h):
    return [(x,-.55,h-.018),(x,0,h+.005),(x,.55,h-.018),
            (x,.55,h-.034),(x,0,h-.011),(x,-.55,h-.034)]
loft([sunroof(-.694,1.421),sunroof(-.12,1.427),sunroof(.106,1.405)],"Glass",.006,True)

for s in [-1,1]:
    group = "Shell"
    def side(x):
        w,h=cross(x)
        bottom=arch(x)
        rise = max(0, min(.052, (bottom-.18)*.2))
        high = h+.012+rise
        return [(x,s*min(.659,w-.07),h-.009),(x,s*w*.87,high),(x,s*w*.956,high-.013),
                (x,s*w*.993,high-.049),(x,s*(w+.004),max(high-.123,bottom+.032)),
                (x,s*(w-.023),bottom+(high-bottom)*.31),(x,s*(w-.037),bottom),
                (x,s*.651,bottom),(x,s*.648,h-.075)]
    xs = [r[0] for r in profile]
    for center in (-1.4,1.4):
        xs += [center+.3929*cos(i*pi/20) for i in range(21)]
        xs += [center-.395,center+.395]
    for start,end in [(-2.28,-.863),(.875,2.29)]:
        loft([side(x) for x in [start]+sorted(set(x for x in xs if start < x < end))+[end]],bevel=.008,smooth=True)
    box((0,s*.857,.157),(1.975,.121,.074),"Trim",.02)
    bar((-.964,s*.92,.19),(.953,s*.92,.19),.027,"Paint")
    panel([(-1.86,s*.819,.957),(-.91,s*.679,1.333),(-.852,s*.683,1.325),(-.868,s*.84,.914)],(0,-s*.068,0),"Paint")
    panel([(-1.614,s*.819,.965),(-.946,s*.711,1.263),(-.882,s*.71,1.274),(-.889,s*.845,.93)],(0,-s*.025,0),"Glass")
    bar((.24,s*.683,1.32),(1.01,s*.823,.869),.055,"Paint")
    box((-.79,s*.541,1.094),(.096,.051,.409),"Trim",.02)
    box((-.25,s*.379,.674),(.574,.46,.146),"Leather",.062)
    box((-.525,s*.379,.882),(.159,.473,.516),"Leather",.072,(0,-.15,0))
    box((-.583,s*.379,1.176),(.145,.248,.177),"Trim",.056)
    box((.685,0,.874),(.354,1.404,.119),"Trim",.043) if s==1 else None
    for x in [-1.4,1.4]:
        disc(x,s*.816,.358,.357,.236,"Tyre",.031,56)
        disc(x,s*.936,.358,.275,.012,"Steel")
        disc(x,s*.945,.358,.251,.012,"Trim")
        disc(x,s*.952,.358,.19,.01,"Steel")
        box((x-.16,s*.963,.358),(.058,.024,.176),"Red",.009)
        for i in range(10):
            a=i*pi/5
            box((x+.156*sin(a),s*.97,.358+.156*cos(a)),(.032,.023,.217),"Rim",.005,(0,a+.12,0))
        disc(x,s*.977,.358,.061,.023,"Trim",.002,24)
        disc(x,s*.992,.358,.032,.009,"Rim",.001,24)
    group="DoorL" if s<0 else "DoorR"
    loft([side(x) for x in [-.85,-.69,.12,.86]],bevel=.017,smooth=True)
    panel([(-.83,s*.842,.909),(-.818,s*.69,1.323),(.203,s*.68,1.316),(.928,s*.821,.879)],(0,-s*.03,0),"Glass",.01)
    bar((-.83,s*.849,.918),(-.808,s*.7,1.32),.044,"Trim")
    bar((-.85,s*.851,.924),(.899,s*.837,.884),.024,"Steel")
    box((-.59,s*.918,.792),(.213,.021,.031),"Trim",.01)
    bar((.705,s*.848,.906),(.766,s*.99,.949),.044,"Trim")
    box((.773,s*1.007,.956),(.16,.196,.086),"Paint",.039)
    box((.693,s*1.015,.96),(.012,.161,.052),"Glass",.005)
    group="Shell"
    # Light guides and split air intakes.
    box((2.19,s*.55,.608),(.18,.50,.13),"Trim",.033,(0,.07,-s*.224))
    box((2.277,s*.543,.634),(.035,.454,.027),"Lamp",.011,(0,.07,-s*.224))
    box((2.28,s*.587,.595),(.024,.301,.012),"Lamp",.005,(0,.07,-s*.224))
    box((2.238,s*.735,.582),(.031,.113,.02),"Signal",.006,(0,.07,-s*.224))
    box((2.21,s*.637,.34),(.166,.224,.214),"Trim",.042,(0,.08,-s*.18))
    box((-2.257,s*.563,.761),(.11,.52,.124),"Trim",.033,(0,0,s*.16))
    box((-2.299,s*.56,.78),(.022,.504,.032),"Red",.008,(0,0,s*.16))
    box((-2.298,s*.66,.741),(.019,.268,.019),"Signal",.007,(0,0,s*.16))
    bar((1.074,s*.58,.91),(2.046,s*.433,.756),.013,"Paint")
group="Shell"
box((2.268,0,.35),(.161,.939,.267),"Trim",.054)
for i in range(-2,3):
    box((2.351,0,.35+i*.035),(.014,.825,.009),"Steel",.003)
box((2.193,0,.159),(.248,1.641,.056),"Trim",.02)
box((-2.25,0,.244),(.185,1.613,.145),"Trim",.041)
box((-2.248,0,.856),(.14,1.62,.045),"Paint",.014)
box((-2.284,0,.78),(.02,.772,.02),"Red")
for i in range(-3,4):
    box((-2.33,i*.166,.186),(.15,.023,.127),"Trim",.008)

# Bake and merge by articulated part and finish to keep draw calls low.
bpy.ops.object.select_all(action="SELECT")
bpy.ops.object.convert(target="MESH")
for part in ["Shell","DoorL","DoorR"]:
    for mat in materials:
        key=part+"_"+mat
        pieces=[o for o in bpy.context.scene.objects if o.name.startswith(key)]
        if not pieces:
            continue
        bpy.ops.object.select_all(action="DESELECT")
        for o in pieces:
            o.select_set(True)
        bpy.context.view_layer.objects.active=pieces[0]
        if len(pieces)>1:
            bpy.ops.object.join()
        o=bpy.context.active_object
        bm=bmesh.new()
        bm.from_mesh(o.data)
        bmesh.ops.dissolve_degenerate(bm,dist=.00009,edges=list(bm.edges))
        bm.to_mesh(o.data)
        bm.free()
        o.name=key
        o.data.name=key+"Mesh"
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        if part!="Shell":
            bpy.context.scene.cursor.location=(.86, -.85 if part=="DoorL" else .85, .5)
            bpy.ops.object.origin_set(type='ORIGIN_CURSOR')
bpy.context.view_layer.update()
if os.environ.get("COUPE_USDZ"):
    bpy.ops.wm.usd_export(filepath=os.environ["COUPE_USDZ"], convert_orientation=True,
                          export_custom_properties=False, export_lights=False, export_cameras=False,
                          convert_world_material=False, export_textures=False, triangulate_meshes=True)
