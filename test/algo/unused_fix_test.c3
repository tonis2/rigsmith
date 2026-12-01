// Unused-vertex repair, noise-floor skinning, and sibling-chain isolation.
// See rules/weights.md.
module crig_tests::unused_fix;

import crig;
import rig;
import gltf;
import std::core::test;
import std::math;
import std::math::vector;

<*
 Brush Add must not modify another joint whose weight on the vertex is at most
 UNUSED_TOTAL, or a single stroke in a hand silently holds every finger joint.
*>
fn void brush_add_leaves_noise_entries_untouched() @test
{
	// Joint 0 painted to 100% over joint 1 (0.8), while joint 2 has a 1e-12 crumb.
	float[3] row = { 0.2f, 0.8f, 1.0e-12f };
	test::eq(crig::brush_row(row[..], 0, true, 1.0f, 1.0f), crig::BrushRow.CHANGED);
	test::eq(row[0], 1.0f);
	test::eq(row[1], 0.0f);
	test::@check(row[2] == 1.0e-12f, "brush Add changed noise entry to %e", row[2]);

	// Half strength over joint 1 still leaves the noise entry untouched.
	float[3] half_row = { 0.0f, 1.0f, 5.0e-10f };
	test::eq(crig::brush_row(half_row[..], 0, true, 0.5f, 1.0f), crig::BrushRow.CHANGED);
	test::@check(math::abs(half_row[0] - 0.5f) < 1.0e-5f, "painted joint got %f", half_row[0]);
	test::@check(math::abs(half_row[1] - 0.5f) < 1.0e-5f, "other holder got %f", half_row[1]);
	test::@check(half_row[2] == 5.0e-10f, "brush Add changed noise entry to %e", half_row[2]);

	// Painting onto an unused vertex with a crumb does not zero (and hold) the crumb's joint.
	float[3] unused = { 0.0f, 0.0f, 7.5e-12f };
	test::eq(crig::brush_row(unused[..], 0, true, 1.0f, 1.0f), crig::BrushRow.CHANGED);
	test::eq(unused[0], 1.0f);
	test::@check(unused[2] == 7.5e-12f, "painting an unused vertex touched crumb joint %e", unused[2]);
}

<*
 share_row agrees with joint_share and unused_row: a row whose total is at most
 UNUSED_TOTAL reads as all zeros rather than normalising a 1e-12 crumb to 1.0.
*>
fn void share_row_treats_crumbs_as_unused() @test
{
	float[3] crumb = { 0.0f, 7.5e-12f, 0.0f };
	float[3] out = { 1.0f, 1.0f, 1.0f };
	crig::share_row(crumb[..], out[..]);
	test::eq(out[0], 0.0f);
	test::eq(out[1], 0.0f);
	test::eq(out[2], 0.0f);
}

<*
 isolate_chains zeroes sibling chains outright rather than leaving a residual
 crumb that later edits can amplify or silently hold.
*>
fn void isolate_chains_zeroes_sibling_branches() @test
{
	// 0: wrist, 1: index_1, 2: index_2, 3: middle_1, 4: middle_2
	int[5] parents = { -1, 0, 1, 0, 3 };
	float[5] dense = { 0.1f, 0.6f, 0.1f, 0.15f, 0.05f };
	rig::isolate_chains(mem, dense[..], parents[..]);
	test::eq(dense[3], 0.0f);
	test::eq(dense[4], 0.0f);
	test::@check(dense[0] > 0.0f && dense[1] > 0.0f && dense[2] > 0.0f,
		"the owner's own chain was cleared");
}

<*
 sparsify_skin treats rows summing to at most UNUSED_WEIGHT_FLOOR identically to
 empty rows (root at weight 1), so a 1e-12 residual crumb never normalises to
 100% weight on an unrelated finger.
*>
fn void sparsify_skin_treats_crumb_rows_as_unused() @test
{
	// 3 vertices x 3 bones: v0 normal, v1 zero, v2 crumb-only on bone 2.
	float[9] dense = {
		0.0f, 0.75f, 0.25f,
		0.0f, 0.0f,  0.0f,
		0.0f, 0.0f,  7.5e-12f,
	};
	gltf::SkinBinding bound = rig::sparsify_skin(mem, dense[..], 3, 3, 4)!!;
	defer bound.free(mem);

	// v0 keeps bones 1 & 2 normalised.
	test::eq(bound.joints[0], (ushort)1);
	test::@check(math::abs(bound.weights[0] - 0.75f) < 1.0e-5f, "v0 slot 0 got %f", bound.weights[0]);
	test::eq(bound.joints[1], (ushort)2);
	test::@check(math::abs(bound.weights[1] - 0.25f) < 1.0e-5f, "v0 slot 1 got %f", bound.weights[1]);

	// v1 (zero) and v2 (crumb-only) both fall back cleanly to joint 0 (root) at weight 1.
	for (usz v = 1; v <= 2; v++)
	{
		usz base = v * bound.slots;
		test::eq(bound.joints[base], (ushort)0);
		test::eq(bound.weights[base], 1.0f);
		for (usz s = 1; s < bound.slots; s++)
		{
			test::eq(bound.weights[base + s], 0.0f);
		}
	}
}

<*
 fill_unused_weights repairs unused and crumb-only vertices from their used
 welded neighbours in a wavefront, keeps seam copies identical, isolates sibling
 finger chains so webbing never blends two fingers, and falls back to automatic
 weights for a completely unused disconnected piece.
*>
fn void fill_unused_weights_floods_neighbors_and_isolates_sibling_chains() @test
{
	// Skeleton: 0 wrist, 1 index_1, 2 middle_1, 3 middle_2
	int[4] parents = { -1, 0, 0, 2 };

	// Mesh:
	// - v0, v1: middle finger vertices (bone 2 / 3)
	// - v2: index finger vertex (bone 1)
	// - v3, v4: seam copies of ONE webbing point between middle & index (unused: 0 and crumb)
	// - v5, v6: second-hop unused triangle connected only to v4 (tests multi-wave flood)
	// - v7, v8, v9: disconnected triangle with NO used vertices (tests automatic fallback)
	Vec3[10] positions = {
		{ 0.0f, 0.0f, 0.0f },  // v0: middle
		{ 0.0f, 1.0f, 0.0f },  // v1: middle
		{ 2.0f, 0.0f, 0.0f },  // v2: index
		{ 1.0f, 0.0f, 0.0f },  // v3: webbing seam copy A
		{ 1.0f, 0.0f, 0.0f },  // v4: webbing seam copy B (same position as v3)
		{ 1.0f, -1.0f, 0.0f }, // v5: 2nd-hop unused behind webbing
		{ 1.5f, -1.0f, 0.0f }, // v6: 2nd-hop unused behind webbing
		{ 5.0f, 0.0f, 0.0f },  // v7: disconnected shell
		{ 6.0f, 0.0f, 0.0f },  // v8: disconnected shell
		{ 5.0f, 1.0f, 0.0f },  // v9: disconnected shell
	};
	uint[12] indices = {
		0, 1, 3, // middle (v0, v1) -> webbing copy A (v3)
		2, 1, 4, // index (v2) + middle (v1) -> webbing copy B (v4)
		4, 5, 6, // 2nd-hop unused triangle (v5, v6) attached only to webbing (v4)
		7, 8, 9, // disconnected completely-unused shell
	};
	rig::MeshAdjacency around = rig::build_adjacency(mem, { .positions = positions[..], .indices = indices[..] });
	defer around.free(mem);

	const usz VERTS = 10;
	const usz BONES = 4;
	float[VERTS * BONES] weights;
	// v0: middle_1 (1.0), v1: middle_1 (0.5) + middle_2 (0.5), v2: index_1 (1.0)
	weights[0 * BONES + 2] = 1.0f;
	weights[1 * BONES + 2] = 0.5f;
	weights[1 * BONES + 3] = 0.5f;
	weights[2 * BONES + 1] = 1.0f;
	// v3 is exact 0.0, v4 has a 1e-12 crumb on index_1 (still unused)
	weights[4 * BONES + 1] = 1.0e-12f;
	// v5, v6, v7, v8, v9 are exact 0.0

	// Automatic fallback gives the disconnected shell to wrist (bone 0).
	float[VERTS * BONES] automatic;
	for (usz v = 0; v < VERTS; v++) automatic[v * BONES + 0] = 1.0f;

	usz filled = crig::fill_unused_weights(&around, parents[..], weights[..], automatic[..]);
	test::eq(filled, (usz)7); // v3, v4, v5, v6, v7, v8, v9

	// Seam copies v3 and v4 get identical weights, on the winning middle chain only (zero index_1).
	for (usz b = 0; b < BONES; b++)
	{
		test::eq(weights[3 * BONES + b], weights[4 * BONES + b]);
	}
	test::@check(weights[3 * BONES + 2] > 0.5f, "webbing did not go to middle_1: %f", weights[3 * BONES + 2]);
	test::eq(weights[3 * BONES + 1], 0.0f); // sibling finger isolated!

	// Second-hop unused vertices (v5, v6) flooded from webbing.
	test::@check(!crig::unused_row(weights[5 * BONES:BONES]), "2nd-hop v5 stayed unused");
	test::@check(!crig::unused_row(weights[6 * BONES:BONES]), "2nd-hop v6 stayed unused");
	test::eq(weights[5 * BONES + 1], 0.0f);

	// Disconnected completely-unused shell (v7, v8, v9) fell back to automatic (wrist = 1.0).
	for (usz v = 7; v <= 9; v++)
	{
		test::eq(weights[v * BONES + 0], 1.0f);
		test::eq(weights[v * BONES + 1], 0.0f);
		test::eq(weights[v * BONES + 2], 0.0f);
		test::eq(weights[v * BONES + 3], 0.0f);
	}
}
