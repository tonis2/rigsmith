<*
 Skeleton-only .gltf/.glb files open as a rig with their driving clips bound,
 while truly empty files (no triangles and no skin) are still refused with NO_TRIANGLES.

     `c3c test --test-noleak --test-filter crig_tests::skeleton_only`
*>
module crig_tests::skeleton_only;

import crig;
import rig;
import std::core::test;
import std::io::file;
import std::io::path;
import std::math;

const String FOLDER @local = "build/skeleton-only-test";
const String RIG_ONLY @local = "build/skeleton-only-test/rig_only.gltf";
const String EMPTY_FILE @local = "build/skeleton-only-test/empty.gltf";

// Tiny 2-joint skeleton (root at (0,0,0), head at (0,1.7,0)), 1 skin, 1 animation
// "walk" with 2 keyframes (t=0.0, t=1.0) rotating root and head.
// Buffer layout (64 bytes, base64-encoded inline):
//   [0..8)   times: float[2] = {0.0, 1.0}
//   [8..40)  rots:  float[8] = {0,0,0,1,  0,0.70710678,0,0.70710678}
fn String write_rig_only_gltf() @local
{
	(void)path::mkdir(FOLDER, true);
	// Pack buffer bytes and base64-encode directly in JSON (exact 40 bytes -> 56 b64 chars).
	// float32 LE: 0.0=00000000, 1.0=0000803f, 0.70710678=f304353f
	String gltf = `{
  "asset": { "version": "2.0" },
  "scene": 0,
  "scenes": [{ "nodes": [0] }],
  "nodes": [
    { "name": "root", "translation": [0.0, 0.0, 0.0], "children": [1] },
    { "name": "head", "translation": [0.0, 1.7, 0.0] }
  ],
  "skins": [{ "name": "rig", "joints": [0, 1], "skeleton": 0 }],
  "buffers": [{
    "uri": "data:application/octet-stream;base64,AAAAAAAAgD8AAAAAAAAAAAAAAAAAAIA/AAAAAPMENT8AAAAA8wQ1Pw==",
    "byteLength": 40
  }],
  "bufferViews": [
    { "buffer": 0, "byteOffset": 0, "byteLength": 8 },
    { "buffer": 0, "byteOffset": 8, "byteLength": 32 }
  ],
  "accessors": [
    { "bufferView": 0, "componentType": 5126, "count": 2, "type": "SCALAR", "min": [0.0], "max": [1.0] },
    { "bufferView": 1, "componentType": 5126, "count": 2, "type": "VEC4" }
  ],
  "animations": [{
    "name": "walk",
    "samplers": [{ "input": 0, "output": 1, "interpolation": "LINEAR" }],
    "channels": [
      { "sampler": 0, "target": { "node": 0, "path": "rotation" } },
      { "sampler": 0, "target": { "node": 1, "path": "rotation" } }
    ]
  }]
}`;
	file::save(RIG_ONLY, gltf)!!;
	return RIG_ONLY;
}

fn String write_empty_gltf() @local
{
	(void)path::mkdir(FOLDER, true);
	String gltf = `{
  "asset": { "version": "2.0" },
  "scene": 0,
  "scenes": [{ "nodes": [0] }],
  "nodes": [{ "name": "nothing" }]
}`;
	file::save(EMPTY_FILE, gltf)!!;
	return EMPTY_FILE;
}

fn void load_gltf_or_rig_accepts_skeleton_only_and_refuses_empty() @test
{
	String rig_path = write_rig_only_gltf();
	String empty_path = write_empty_gltf();

	test::@check(crig::file_carries_rig(rig_path), "rig_only.gltf carries a skin");
	test::@check(!crig::file_carries_rig(empty_path), "empty.gltf carries no skin");

	rig::TriMesh loaded = crig::load_gltf_or_rig(mem, rig_path)!!;
	defer loaded.free(mem);
	test::@check(loaded.positions.len == 0 && loaded.indices.len == 0, "skeleton-only loads with empty mesh");

	test::@check(@catch(crig::load_gltf_or_rig(mem, empty_path)) == rig::NO_TRIANGLES,
		"a file with neither triangles nor skin is still refused with NO_TRIANGLES");
}

fn void opening_skeleton_only_imports_rig_clip_and_bounds() @test
{
	String rig_path = write_rig_only_gltf();
	String empty_path = write_empty_gltf();

	AppState app = crig::new_app({}, "");
	defer app.free();

	test::@check(app.open_model_file(rig_path), "open_model_file accepts skeleton-only file");
	test::@check(!app.has_mesh(), "open skeleton-only character has no mesh");
	test::@check(app.doc.dots.len() == 2, "expected 2 joints, got %d", app.doc.dots.len());
	test::@check(app.doc.edges.len() == 1, "expected 1 bone, got %d", app.doc.edges.len());
	test::@check(app.doc.animations.len() == 1, "expected 1 bound clip, got %d", app.doc.animations.len());

	rig::Bounds box = app.world_bounds();
	test::@check(box.max.y - box.min.y > 1.5f, "world_bounds frames the skeleton height (got %f)", box.max.y - box.min.y);

	// A truly empty file must be refused and leave the open skeleton untouched.
	test::@check(!app.open_model_file(empty_path), "empty.gltf is refused");
	test::@check(app.doc.dots.len() == 2, "failed open keeps the existing character");
}

fn void importing_second_character_keeps_open_skeleton() @test
{
	String rig_path = write_rig_only_gltf();

	AppState app = crig::new_app({}, "");
	defer app.free();

	app.request_add_character(rig_path);
	app.service_pending_add();
	test::@check(app.character_count() == 1 && app.doc.dots.len() == 2, "first import loads skeleton into empty slot");

	// Importing a mesh character beside it must add, not replace the skeleton.
	app.request_add_character("assets/animations/humanoid.glb");
	app.service_pending_add();
	test::@check(app.character_count() == 2, "importing a second character adds beside the skeleton-only one (got %d)", app.character_count());
}
