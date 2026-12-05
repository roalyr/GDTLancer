"""
Generate LOD meshes for .glb models with Blender: each level applies a Decimate (collapse)
modifier at --ratio to the previous level, so LOD1 has ratio, LOD2 ratio^2 and so on of the
original triangles. Object names and hierarchy are kept, so a LOD can stand in for the original
node by node.

Output: <model folder>/lod/<model>_LOD<n>.glb. Import the project afterwards
(tools/dev.py import) so the new files get imported.

Never for nebulas: their look depends on the exact cloud geometry. Paths under a "nebulas"
folder are refused.

Ratio: 0.5 suits dense meshes (rocks); already low-poly hard-surface models (ships) fall apart
that fast, so use a gentler ratio for them (0.7).

--start N builds only levels N..--levels, from the existing LOD(N-1) file (the levels before stay
as they are): e.g. --start 4 --levels 4 --ratio 0.5 adds a LOD4 to a rock (4.6k triangles for a 73k one; at 0.25 and 0.125
the rocks tore: holes and loose facets that showed even 11 px tall).

Usage ($BLENDER: Blender 3.6, as the dev tool finds it: BLENDER, else tools/blender, else blender):
    $BLENDER -b -P tools/generate_lods.py -- [--levels 3] [--ratio 0.5] [--start 1] model.glb [model2.glb ...]
"""

import argparse
import math
import os
import sys

import bmesh
import bpy
import numpy

# Older Blender glTF add-ons (3.4) use numpy aliases removed in numpy 1.24, which bites when a
# system Blender runs against the system numpy. Restore them for this process only; harmless otherwise.
for _alias, _type in (("bool", bool), ("int", int), ("float", float), ("object", object)):
    if _alias not in numpy.__dict__:
        setattr(numpy, _alias, _type)


AUTO_SMOOTH_DEGREES = 30.0  # Edges sharper than this shade hard on decimated levels


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    parser = argparse.ArgumentParser(description="Generate decimated LOD .glb files.")
    parser.add_argument("--levels", type=int, default=3)
    parser.add_argument("--ratio", type=float, default=0.5, help="Decimate ratio applied per level")
    parser.add_argument("--start", type=int, default=1, help="First level to build, from the existing level before it")
    parser.add_argument("models", nargs="+")
    return parser.parse_args(argv)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def mesh_objects():
    return [obj for obj in bpy.context.scene.objects if obj.type == "MESH"]


def triangle_count():
    total = 0
    for obj in mesh_objects():
        for polygon in obj.data.polygons:
            total += len(polygon.vertices) - 2
    return total


def decimate_all(ratio):
    for obj in mesh_objects():
        if obj.data.users > 1:
            obj.data = obj.data.copy()  # Shared mesh data cannot take an applied modifier
        bpy.context.view_layer.objects.active = obj
        modifier = obj.modifiers.new(name="LOD_Decimate", type="DECIMATE")
        modifier.decimate_type = "COLLAPSE"
        modifier.ratio = ratio
        bpy.ops.object.modifier_apply(modifier=modifier.name)
        delete_loose(obj)
        restore_hard_edges(obj)


# The imported custom normals no longer match the decimated faces, and without them everything
# shades smooth: hard-surface hulls go dark and blobby. Drop them and shade by angle instead.
def restore_hard_edges(obj):
    mesh = obj.data
    if mesh.has_custom_normals:
        bpy.ops.mesh.customdata_custom_splitnormals_clear()
    mesh.use_auto_smooth = True
    mesh.auto_smooth_angle = math.radians(AUTO_SMOOTH_DEGREES)


# Decimating can leave vertices and edges no face uses (thin parts of a hull collapse to lines);
# they are invisible, and Blender 3.4's glTF exporter fails on them.
def delete_loose(obj):
    mesh = bmesh.new()
    mesh.from_mesh(obj.data)
    bmesh.ops.delete(mesh, geom=[edge for edge in mesh.edges if not edge.link_faces], context="EDGES")
    bmesh.ops.delete(mesh, geom=[vert for vert in mesh.verts if not vert.link_faces], context="VERTS")
    mesh.to_mesh(obj.data)
    mesh.free()
    obj.data.update()


def strip_marker_empties():
    for obj in list(bpy.data.objects):
        if obj.type == "EMPTY" and (
            obj.name.startswith(("Engine", "Weapon", "Module"))
            or not any(c.type == "MESH" for c in obj.children_recursive)
        ):
            bpy.data.objects.remove(obj, do_unlink=True)


def generate(model_path, levels, ratio, start=1):
    model_path = os.path.abspath(model_path)
    if "nebulas" in model_path.replace("\\", "/").split("/"):
        print("SKIP (never LOD nebulas): " + model_path)
        return
    base = os.path.splitext(os.path.basename(model_path))[0]
    out_dir = os.path.join(os.path.dirname(model_path), "lod")
    os.makedirs(out_dir, exist_ok=True)
    report = []
    source = model_path if start <= 1 else os.path.join(out_dir, "%s_LOD%d.glb" % (base, start - 1))
    if not os.path.exists(source):
        sys.exit("No %s to build LOD%d from" % (source, start))
    for level in range(max(start, 1), levels + 1):
        # Each level starts from the previous level's exported file, so every level is built and
        # checked like the first.
        clear_scene()
        bpy.ops.import_scene.gltf(filepath=source)
        if level == max(start, 1):
            report.append("%s: LOD%d %d tris" % (base, level - 1, triangle_count()))
        decimate_all(ratio)
        strip_marker_empties()
        out_path = os.path.join(out_dir, "%s_LOD%d.glb" % (base, level))
        # Materials go along, so each material slot stays its own surface on every level.
        bpy.ops.export_scene.gltf(filepath=out_path, export_format="GLB", export_apply=True, export_materials="EXPORT")
        report.append("LOD%d %d tris" % (level, triangle_count()))
        source = out_path
    print("LODS " + ", ".join(report))


def main():
    args = parse_args()
    for model in args.models:
        generate(model, args.levels, args.ratio, args.start)


main()
