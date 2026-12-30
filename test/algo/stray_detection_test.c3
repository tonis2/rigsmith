// Bone-scaled stray detection on a real biped rig (assets/animations/humanoid.glb).
// See rules/weights.md.
module crig_tests::stray_detection;

import crig;
import gltf;
import rig;
import std::core::test;

const String HUMANOID_MESH = "assets/animations/humanoid.glb";

struct LoadedHumanoid @local
{
	rig::TriMesh mesh;
	rig::MeshAdjacency around;
	rig::JoinedLayers layers;
	rig::Skeleton skeleton;
	String[] names;
	uint[] dot_ids;
	float[] weights;
	float height;
}

fn void LoadedHumanoid.free(&self)
{
	self.mesh.free(mem);
	self.around.free(mem);
	self.layers.free(mem);
	self.skeleton.free(mem);
	foreach (name : self.names)
	{
		if (name.len > 0) alloc::free(mem, name.ptr);
	}
	if (self.names.len > 0) alloc::free(mem, self.names);
	if (self.dot_ids.len > 0) alloc::free(mem, self.dot_ids);
	if (self.weights.len > 0) alloc::free(mem, self.weights);
	*self = {};
}

fn LoadedHumanoid load_humanoid() @local
{
	gltf::GltfStream stream = gltf::open(HUMANOID_MESH, mem)!!;
	defer stream.close();
	stream.load_all_buffers()!!;

	rig::TriMesh mesh = rig::from_gltf(mem, &stream)!!;
	String[] names;
	usz[] joint_nodes;
	rig::Skeleton skeleton = crig::read_rest_skeleton(
		mem, &stream, &names,
		options: { .keep_unmatched = true },
		joint_nodes: &joint_nodes)!!;
	defer if (joint_nodes.len > 0) alloc::free(mem, joint_nodes);

	rig::SourceSkin source = rig::skin_from_gltf(mem, &stream)!!;
	defer source.free(mem);

	usz count = mesh.positions.len;
	usz bones = skeleton.len();
	float[] weights = alloc::new_array(mem, float, (sz)(count * bones));
	for (usz c = 0; c < source.columns; c++)
	{
		sz dst = -1;
		for (usz j = 0; j < bones; j++)
		{
			if (joint_nodes[j] == (usz)source.nodes[c])
			{
				dst = (sz)j;
				break;
			}
		}
		if (dst < 0) continue;
		for (usz v = 0; v < count; v++)
		{
			weights[v * bones + (usz)dst] = source.weights[v * source.columns + c];
		}
	}

	uint[] dot_ids = alloc::new_array(mem, uint, (sz)bones);
	for (usz j = 0; j < bones; j++) dot_ids[j] = (uint)(j + 1);

	float height = skeleton.height();
	rig::MeshAdjacency around = rig::build_adjacency(mem, mesh);
	rig::JoinedLayers layers = rig::build_joined(mem, mesh, &around, crig::JOIN_GAP * height, crig::JOIN_DETOUR);
	return {
		.mesh = mesh,
		.around = around,
		.layers = layers,
		.skeleton = skeleton,
		.names = names,
		.dot_ids = dot_ids,
		.weights = weights,
		.height = height,
	};
}

fn sz find_joint(LoadedHumanoid* h, String wanted) @local
{
	foreach (i, name : h.names) if (name == wanted) return (sz)i;
	return -1;
}

fn crig::RigView view_of(LoadedHumanoid* h) @local => {
	.skeleton = h.skeleton,
	.dot_ids = h.dot_ids,
	.names = h.names,
};

fn bool contains_vertex(crig::StrayIsland stray, uint vertex) @local
{
	foreach (v : stray.vertices) if (v == vertex) return true;
	return false;
}

fn sz find_isolated_joint_vertex(LoadedHumanoid* h, usz owner, usz stray_joint) @local
{
	usz bones = h.skeleton.len();
	usz classes = h.around.classes();
	for (usz c = 0; c < classes; c++)
	{
		usz v = (usz)h.around.first[c];
		float[] row = h.weights[v * bones:bones];
		float sum = 0.0f;
		foreach (w : row) sum += w;
		if (sum <= crig::UNUSED_TOTAL) continue;
		if (row[owner] / sum < 0.9f || row[stray_joint] > 0.0f) continue;

		bool clean = true;
		foreach (n : h.around.around(c))
		{
			usz nv = (usz)h.around.first[n];
			float[] nrow = h.weights[nv * bones:bones];
			float nsum = 0.0f;
			foreach (w : nrow) nsum += w;
			if (nsum <= crig::UNUSED_TOTAL || nrow[stray_joint] / nsum >= crig::AREA_LEAK_FLOOR)
			{
				clean = false;
				break;
			}
		}
		if (clean) return (sz)v;
	}
	return -1;
}

fn void finger_stray_is_detected_on_humanoid() @test
{
	LoadedHumanoid h = load_humanoid();
	defer h.free();
	crig::RigView view = view_of(&h);

	crig::StrayIsland[] clean = crig::find_stray_islands(mem, &h.mesh, &h.around, &h.layers, &view, h.weights, h.height);
	defer crig::free_strays(mem, clean);
	test::eq((usz)clean.len, (usz)0);

	sz wrist = find_joint(&h, "wrist_L");
	sz index_2 = find_joint(&h, "index_2_L");
	test::@check(wrist >= 0 && index_2 >= 0, "humanoid has wrist_L and index_2_L");

	sz picked = find_isolated_joint_vertex(&h, (usz)index_2, (usz)wrist);
	test::@check(picked >= 0, "found an index_2_L vertex isolated from wrist_L");
	uint target_cls = h.around.class_of[(usz)picked];
	usz bones = h.skeleton.len();

	// Case A: sole holder (100% wrist_L on an index_2_L vertex).
	for (usz v = 0; v < h.mesh.positions.len; v++)
	{
		if (h.around.class_of[v] != target_cls) continue;
		h.weights[v * bones:bones] = 0.0f;
		h.weights[v * bones + (usz)wrist] = 1.0f;
	}
	crig::StrayIsland[] sole = crig::find_stray_islands(mem, &h.mesh, &h.around, &h.layers, &view, h.weights, h.height);
	defer crig::free_strays(mem, sole);
	test::eq((usz)sole.len, (usz)1);
	if (sole.len == 1)
	{
		test::eq(sole[0].dot, h.dot_ids[(usz)wrist]);
		test::@check(sole[0].around_count > 0, "stray has surrounding joint");
		test::@check(contains_vertex(sole[0], (uint)picked), "stray lists vertex %d", picked);
	}

	// Case B: co-held 50/50 (wrist_L and index_2_L).
	for (usz v = 0; v < h.mesh.positions.len; v++)
	{
		if (h.around.class_of[v] != target_cls) continue;
		h.weights[v * bones:bones] = 0.0f;
		h.weights[v * bones + (usz)wrist] = 0.5f;
		h.weights[v * bones + (usz)index_2] = 0.5f;
	}
	crig::StrayIsland[] shared = crig::find_stray_islands(mem, &h.mesh, &h.around, &h.layers, &view, h.weights, h.height);
	defer crig::free_strays(mem, shared);
	test::eq((usz)shared.len, (usz)1);
	if (shared.len == 1)
	{
		test::eq(shared[0].dot, h.dot_ids[(usz)wrist]);
		test::@check(contains_vertex(shared[0], (uint)picked), "shared stray lists vertex %d", picked);
	}
}

fn void knuckle_blend_on_finger_is_not_flagged_as_stray() @test
{
	LoadedHumanoid h = load_humanoid();
	defer h.free();
	crig::RigView view = view_of(&h);

	sz index_1 = find_joint(&h, "index_1_L");
	sz index_2 = find_joint(&h, "index_2_L");
	test::@check(index_1 >= 0 && index_2 >= 0, "humanoid has index_1_L and index_2_L");

	usz bones = h.skeleton.len();
	usz classes = h.around.classes();
	sz picked = -1;
	for (usz c = 0; c < classes && picked < 0; c++)
	{
		usz v = (usz)h.around.first[c];
		float[] row = h.weights[v * bones:bones];
		float sum = 0.0f;
		foreach (w : row) sum += w;
		if (sum <= crig::UNUSED_TOTAL || row[(usz)index_2] / sum < 0.7f) continue;

		foreach (n : h.around.around(c))
		{
			usz nv = (usz)h.around.first[n];
			float[] nrow = h.weights[nv * bones:bones];
			float nsum = 0.0f;
			foreach (w : nrow) nsum += w;
			if (nsum > crig::UNUSED_TOTAL && nrow[(usz)index_1] / nsum >= 0.5f)
			{
				picked = (sz)v;
				break;
			}
		}
	}
	test::@check(picked >= 0, "found an index_2_L vertex beside index_1_L");
	uint target_cls = h.around.class_of[(usz)picked];
	for (usz v = 0; v < h.mesh.positions.len; v++)
	{
		if (h.around.class_of[v] != target_cls) continue;
		h.weights[v * bones:bones] = 0.0f;
		h.weights[v * bones + (usz)index_1] = 0.28f;
		h.weights[v * bones + (usz)index_2] = 0.72f;
	}

	crig::StrayIsland[] strays = crig::find_stray_islands(mem, &h.mesh, &h.around, &h.layers, &view, h.weights, h.height);
	defer crig::free_strays(mem, strays);
	test::eq((usz)strays.len, (usz)0);
}
