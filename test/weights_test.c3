// What `AppState.survey_weights` promises, asserted on the numbers rather than
// through the wire. The MCP checks in test/mcp_test.c3 cover the JSON these come
// out as; these cover the arithmetic underneath it, which is the half that can
// be wrong without any tool call looking odd.
module crig_tests::weights;
import crig;
import rig;
import crig_tests::shared_app;
import crig_tests::helpers;
import std::core::test;

import std::math;
import std::collections::list;
import std::math::matrix;
import std::math::quaternion;

// A cube of corners: every vertex is far from the chain below, which is what
// makes the middle dot own none of it — see `a_dot_can_own_nothing_and_still_reach`.
//
// The same cube `shared_app` measures once for the process. The chain fixtures
// below open that one; these arrays stay for the checks that count its vertices,
// frame it in a viewport, or build a two-cube mesh out of it.
Vec3[8] cube_positions = {
	{ -1, -1, -1 }, { 1, -1, -1 }, { 1, 1, -1 }, { -1, 1, -1 },
	{ -1, -1, 1 }, { 1, -1, 1 }, { 1, 1, 1 }, { -1, 1, 1 },
};

uint[36] cube_indices = {
	4, 5, 6, 4, 6, 7,
	1, 0, 3, 1, 3, 2,
	3, 7, 6, 3, 6, 2,
	0, 1, 5, 0, 5, 4,
	1, 2, 6, 1, 6, 5,
	0, 4, 7, 0, 7, 3,
};

<*
 A three-dot chain down the middle of the cube, plus one dot off to the side.

 The caller frees it with `AppState.free`. The mesh and its measurements are
 static and borrowed from `shared_app`, which is what `owns_geometry` being
 false means here — and why a bind in these checks costs milliseconds rather
 than the second a production-resolution grid over the cube took.
*>
fn crig::AppState chained()
{
	crig::AppState app = shared_app::open_cube();

	uint hips = app.doc.add_dot({ 0, 1, 0 }, "hips");
	uint knee = app.doc.add_dot({ 0, 0.5, 0 }, "knee");
	uint foot = app.doc.add_dot({ 0, 0, 0 }, "foot");
	app.doc.connect(hips, knee);
	app.doc.connect(knee, foot);
	app.doc.add_dot({ 0.5, 0.25, 0 }, "stray");

	return app;
}

// Takes a dot off every vertex of the cube, through the one hand edit.
fn void take_all_off(crig::AppState* app, uint dot)
{
	uint[8] all = { 0, 1, 2, 3, 4, 5, 6, 7 };
	app.paint_share(dot, all[..], 0.0f);
}

<*
 Ownership is exclusive and total: every vertex belongs to exactly one dot, and
 no dot owns mass it does not reach.

 The survey's strongest claim, and the one a loop that counted twice or skipped a
 row would break. Asserted as a sum, because no individual dot's share is a
 number this test could know without recomputing the bind it is checking. Reach
 is a threshold and ownership an argmax, so on a rig with enough joints the
 winner's share can fall under the floor; the survey counts the owner in
 regardless. And shared rows come worst first, so a caller reading only the head
 reads the boundary most likely to tear.
*>
fn void every_vertex_is_owned_once_within_its_reach() @test
{
	crig::AppState app = chained();
	defer app.free();

	crig::WeightSurvey survey = app.survey_weights(mem)!!;
	defer survey.free(mem);

	usz owned = 0;
	foreach (stake : survey.stakes) owned += stake.owns;

	test::eq(survey.vertices, (usz)cube_positions.len);
	test::eq(owned, survey.vertices);
	test::eq(survey.stakes.len, (sz)4);
	foreach (stake : survey.stakes) test::@check(stake.reaches >= stake.owns, "%s reaches less than it owns", stake.name);

	crig::WeightSurvey hips = app.survey_weights(mem, helpers::dot_named(&app, "hips"))!!;
	defer hips.free(mem);
	for (usz i = 1; i < hips.shared.len; i++)
	{
		test::@check(hips.shared[i - 1].vertices >= hips.shared[i].vertices, "shared rows are out of order at %d", i);
	}
}

<*
 A dot can own nothing and still pull hard on the mesh, and what it reaches is
 exactly what it owns plus what it shares.

 The reason `owns` and `reaches` are two numbers. Every vertex of this cube is a
 corner, so the middle of the chain is nearest to none of them — and it is still
 strong enough on its neighbours' vertices to move them. A joint in exactly that
 state smears a mesh without holding any of it, which is the thing the survey
 exists to make visible. The identity holds because a vertex it reaches is its own
 or someone else's, and the shared rows group the second kind by owner: a survey
 that double-counted, dropped a neighbour, or applied the floor differently in the
 two passes breaks it.
*>
fn void a_dot_can_own_nothing_and_still_reach() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint knee = helpers::dot_named(&app, "knee");
	crig::WeightSurvey survey = app.survey_weights(mem, knee)!!;
	defer survey.free(mem);

	crig::JointStake surveyed = {};
	foreach (stake : survey.stakes)
	{
		if (stake.dot == knee) surveyed = stake;
	}

	test::eq(surveyed.owns, (usz)0);
	test::@check(surveyed.reaches > 0, "the middle of the chain reaches nothing at all");
	test::@check(survey.shared.len > 0, "and takes from no neighbour");

	usz elsewhere = 0;
	foreach (share : survey.shared)
	{
		elsewhere += share.vertices;
		test::@check(share.dot != knee, "a dot is listed as its own neighbour");
		test::@check(share.peak >= share.mean, "a peak share below the mean");
	}
	test::eq(surveyed.reaches, surveyed.owns + elsewhere);
}

<*
 A dot that is not in the rig is refused rather than surveyed as joint zero.
*>
fn void an_absent_dot_is_refused() @test
{
	crig::AppState app = chained();
	defer app.free();

	crig::WeightSurvey? survey = app.survey_weights(mem, 9999);
	if (try survey)
	{
		survey.free(mem);
		test::@check(false, "a dot id no rig carries was surveyed anyway");
	}
}

// The cube above, plus a second box floating clear of it: two shells, so a pin
// on one of them has somewhere to be visible.
Vec3[16] two_piece_positions = {
	{ -1, -1, -1 }, { 1, -1, -1 }, { 1, 1, -1 }, { -1, 1, -1 },
	{ -1, -1, 1 },  { 1, -1, 1 },  { 1, 1, 1 },  { -1, 1, 1 },

	// Far enough out that nothing in the chain is anywhere near it — the pin has
	// to be what puts it on a joint, not proximity.
	{ 5, 5, -0.2 },   { 5.4, 5, -0.2 },   { 5.4, 5.4, -0.2 },   { 5, 5.4, -0.2 },
	{ 5, 5, 0.2 },    { 5.4, 5, 0.2 },    { 5.4, 5.4, 0.2 },    { 5, 5.4, 0.2 },
};

uint[72] two_piece_indices = {
	4, 5, 6, 4, 6, 7,     1, 0, 3, 1, 3, 2,
	3, 7, 6, 3, 6, 2,     0, 1, 5, 0, 5, 4,
	1, 2, 6, 1, 6, 5,     0, 4, 7, 0, 7, 3,

	12, 13, 14, 12, 14, 15,   9, 8, 11, 9, 11, 10,
	11, 15, 14, 11, 14, 10,   8, 9, 13, 8, 13, 12,
	9, 10, 14, 9, 14, 13,     8, 12, 15, 8, 15, 11,
};

<*
 A pinned shell rides the dot it was pinned to, all the way through the survey.

 The whole point of pinning: a piece the binder would otherwise hand to whichever
 bone happens to be least far away is nailed to a named one instead. The far box
 in the fixture is nearest the "stray" dot by a wide margin, so the check is that
 pinning moves it somewhere it would never have gone — onto "foot", at the other
 end of the chain and further from the box than every other dot.

 This is the only check that the document's attachments reach the binder at all.
 Everything else about pinning is asserted on the *document* — that a click sets
 it, that undo takes it back, that the session keeps it — which passes just as
 well if the binder is never told. `RigView` is the wire between the two, and
 `attachment_joints` is what fills it.
*>
fn void a_pinned_shell_rides_the_dot_it_was_pinned_to() @test
{
	crig::AppState app = crig::new_app(
		{ .positions = two_piece_positions[..], .indices = two_piece_indices[..] });
	defer app.free();

	uint hips = app.doc.add_dot({ 0, 1, 0 }, "hips");
	uint knee = app.doc.add_dot({ 0, 0.5, 0 }, "knee");
	uint foot = app.doc.add_dot({ 0, 0, 0 }, "foot");
	app.doc.connect(hips, knee);
	app.doc.connect(knee, foot);
	uint stray = app.doc.add_dot({ 4.0, 4.0, 0 }, "stray");

	if (app.shells.count != 2)
	{
		test::@check(false, "SKIPPED — the fixture is %d shells, not two", app.shells.count);
		return;
	}

	// Which shell the far box became. `build_shells` numbers by first vertex, so
	// this is asked rather than assumed.
	int far = app.shells.of[8];

	crig::WeightSurvey loose = app.survey_weights(mem)!!;
	usz stray_before = owned_by(loose, stray);
	usz foot_before = owned_by(loose, foot);
	loose.free(mem);

	test::@check(stray_before >= 8, "the near dot owns the far box unpinned (%d of 8)", stray_before);

	app.doc.attach_shell((uint)far, foot);

	crig::WeightSurvey pinned = app.survey_weights(mem)!!;
	usz stray_after = owned_by(pinned, stray);
	usz foot_after = owned_by(pinned, foot);
	pinned.free(mem);

	test::@check(foot_after == foot_before + 8,
		"the pinned dot gains all eight of the box's vertices (%d -> %d)", foot_before, foot_after);
	test::@check(stray_after == stray_before - 8,
		"and the dot that had them keeps none (%d -> %d)", stray_before, stray_after);
}

// How many vertices the survey says `dot` owns.
fn usz owned_by(crig::WeightSurvey survey, uint dot)
{
	foreach (stake : survey.stakes)
	{
		if (stake.dot == dot) return stake.owns;
	}
	return 0;
}

// ---------------------------------------------------------------------------
// The paint layer
//
// `final = base x paint`, with `base` whatever the binder currently produces.
// These assert the multiply itself and the one property that makes it worth
// being a multiplier: it means the same thing after the base underneath it has
// moved, so a dragged dot re-derives without a stroke having to be redone.

<*
 The territory view sees the paint.

 Same reason as the survey, one step further out: the three tint views each bind
 for themselves, so each is its own chance for the picture to stop agreeing with
 the file. This is the one the user actually looks at.
*>
fn void the_territory_view_shows_painted_weights() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");

	app.show_tint(crig::TintMode.TERRITORY);
	app.rebind_tints();
	test::@check(app.tints.len == cube_positions.len, "the view painted every vertex");

	uint[8] before;
	foreach (usz i, tint : app.tints) before[i] = tint;

	take_all_off(&app, hips);
	app.rebind_tints();

	usz moved = 0;
	foreach (usz i, tint : app.tints)
	{
		if (tint != before[i]) moved++;
	}
	test::@check(moved > 0, "painting a dot out of the rig recoloured the vertices it held");
}

// ---------------------------------------------------------------------------
// Strokes and the ledger
//
// The second payload type on the undo stack, and the first proof that the store
// built for clips is actually generic rather than clip-shaped. A stroke is one
// step over thousands of vertices — an edit per vertex would make Ctrl+Z useless
// exactly where it is most wanted.

<*
 A stroke is one undo step however many vertices it touched.
*>
fn void a_stroke_undoes_in_one_step() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");

	crig::VertexPin[4] stroke = {
		{ .vertex = 0, .dot_id = hips, .share = 0.25f },
		{ .vertex = 1, .dot_id = hips, .share = 0.25f },
		{ .vertex = 2, .dot_id = hips, .share = 0.5f },
		{ .vertex = 3, .dot_id = hips, .share = 0.5f },
	};

	test::eq(app.pin_dabs(stroke[..]), (usz)4);
	test::eq(app.doc.pins.len(), (sz)4);

	test::@check(app.undo(), "the stroke is one step on the ledger");
	test::eq(app.doc.pins.len(), (sz)0);

	test::@check(app.redo(), "and it redoes as one step");
	test::eq(app.doc.pins.len(), (sz)4);
	test::@check(app.doc.pin_of(2, hips) == 0.5f, "with every dab's own factor, not one of them repeated");
}

<*
 A stroke over already-painted mesh remembers what was underneath it.

 The reason a change carries both sides. The previous factor is not recoverable
 from the binder — that gives the base, not the correction that was there — so an
 undo that recomputed instead of remembering would silently clear the earlier
 stroke as well.
*>
fn void a_stroke_undoes_to_the_stroke_beneath_it() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");

	crig::VertexPin[1] first = {{ .vertex = 0, .dot_id = hips, .share = 0.25f }};
	crig::VertexPin[1] second = {{ .vertex = 0, .dot_id = hips, .share = 0.75f }};

	app.pin_dabs(first[..]);
	app.pin_dabs(second[..]);
	test::@check(app.doc.pin_of(0, hips) == 0.75f, "the second stroke is what stands");

	test::@check(app.undo(), "taking back the second");
	test::@check(app.doc.pin_of(0, hips) == 0.25f, "leaves the first, not bare mesh");

	test::@check(app.undo(), "taking back the first");
	test::@check(app.doc.pin_of(0, hips) == 0.0f, "leaves nothing");
}

<*
 A stroke that changes nothing records nothing.

 What makes it safe to call on every mouse move: a brush dragged back over mesh
 it has already painted to the same value must not fill the history with steps
 that undo to themselves.
*>
fn void a_stroke_that_changes_nothing_is_not_recorded() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	crig::VertexPin[1] dab = {{ .vertex = 0, .dot_id = hips, .share = 0.25f }};

	test::eq(app.pin_dabs(dab[..]), (usz)1);
	sz after_first = app.undo_stack.edits.len();

	test::eq(app.pin_dabs(dab[..]), (usz)0);
	test::eq(app.undo_stack.edits.len(), after_first);
}

<*
 Forking the timeline drops the abandoned stroke's range.

 The stroke store is a stack for the same reason the clip store is, and this is
 the path that proves it: a range dropped from anywhere but the top would leave
 the next stroke's indices pointing at somebody else's numbers. The precondition
 in `drop_last` fires if it ever does.
*>
fn void forking_the_timeline_drops_the_abandoned_stroke() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	crig::VertexPin[1] first = {{ .vertex = 0, .dot_id = hips, .share = 0.25f }};
	crig::VertexPin[2] second = {
		{ .vertex = 1, .dot_id = hips, .share = 0.5f },
		{ .vertex = 2, .dot_id = hips, .share = 0.5f },
	};

	app.pin_dabs(first[..]);
	app.pin_dabs(second[..]);
	test::@check(app.undo(), "step back over the second stroke");
	test::@check(app.undo_stack.can_redo(), "it is sitting in the redo tail");

	// A third stroke forks the timeline, discarding the second's range.
	crig::VertexPin[1] third = {{ .vertex = 3, .dot_id = hips, .share = 0.1f }};
	app.pin_dabs(third[..]);

	test::@check(!app.undo_stack.can_redo(), "the tail is gone");
	test::@check(app.doc.pin_of(0, hips) == 0.25f && app.doc.pin_of(3, hips) == 0.1f,
		"the branch that was kept is intact");
	test::@check(app.doc.pin_of(1, hips) == 0.0f, "and the abandoned one left nothing behind");

	// Both surviving strokes back off, which walks the store down to empty.
	test::@check(app.undo() && app.undo(), "both surviving strokes still undo");
	test::eq(app.doc.pins.len(), (sz)0);
}

// ---------------------------------------------------------------------------
// The weight verb
//
// The one thing a caller says out loud: one dot's own weight on some vertices.
// What these assert is that the weight asked for is the weight written, that no
// other dot's moves to make room for it, and that a share — what the views and
// the file show — is that weight over the row's total.

// One dot's share of one vertex, normalised the way the views and the file are.
fn float share_of(crig::AppState* app, uint vertex, uint dot)
{
	crig::RigView? opened = app.open_rig(mem);
	if (catch opened) return -1.0f;
	crig::RigView view = opened;
	defer view.free(mem);

	sz joint = view.joint_of(dot);
	if (joint < 0) return -1.0f;

	float[] dense = app.weights(mem, &view);
	defer alloc::free(mem, dense);

	usz bones = view.len();
	usz at = (usz)vertex * bones;
	float sum = 0.0f;
	for (usz b = 0; b < bones; b++) sum += dense[at + b];
	return sum > 0.0f ? dense[at + (usz)joint] / sum : 0.0f;
}

// One dot's own weight on one vertex, as the views read it before dividing.
fn float weight_of(crig::AppState* app, uint vertex, uint dot)
{
	crig::RigView? opened = app.open_rig(mem);
	if (catch opened) return -1.0f;
	crig::RigView view = opened;
	defer view.free(mem);
	float[] column = app.column_of(mem, &view, dot);
	defer if (column.len > 0) alloc::free(mem, column);
	return (usz)vertex < column.len ? column[vertex] : -1.0f;
}

<*
 A weight asked for is the weight written, and nothing else on the vertex moves:
 the share it comes to is that weight over the row's total.

 *Re-introduce:* rescale the rest of the row to make room, as the share verb
 did, and the other dot's weight moves.
*>
fn void a_weight_asked_for_is_the_weight_written() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	uint knee = helpers::dot_named(&app, "knee");
	uint[1] one = { 0 };
	float knee_had = weight_of(&app, 0, knee);

	float[4] targets = { 0.0f, 0.1f, 0.5f, 0.85f };
	foreach (want : targets)
	{
		crig::PaintResult did = app.paint_share(hips, one[..], want);
		test::@check(did.blocked == 0, "the vertex can be given a weight of %s", want);
		test::@check(weight_of(&app, 0, hips) == want, "asked for %s, measured %s", want, weight_of(&app, 0, hips));
		test::@check(weight_of(&app, 0, knee) == knee_had, "the knee's weight moved to %s", weight_of(&app, 0, knee));
	}
	float rest = 0.0f;
	foreach (dot : app.doc.dots.array_view()) if (dot.id != hips) rest += weight_of(&app, 0, dot.id);
	test::@check(math::abs(share_of(&app, 0, hips) - 0.85f / (0.85f + rest)) < 1.0e-5f,
		"the share is not the weight over the row's total");
}

<*
 The brush raises a joint the vertex gave nothing, and the joint already there
 makes room — and a stroke of several moves is one undo step.
*>
fn void the_brush_raises_a_zero_weight_in_one_step() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	uint knee = helpers::dot_named(&app, "knee");
	uint[1] one = { 0 };

	// Vertex 0 wholly the hips', so the knee holds exactly nothing there.
	state_row(&app, 0, hips, 1.0f);
	test::@check(share_of(&app, 0, knee) == 0.0f, "the knee did not start at nothing");

	app.begin_stroke();
	float[1] half = { 0.5f };
	test::@check(app.brush_share(knee, one[..], 1.0f, half[..]) > 0, "the dab changed nothing");
	float first = weight_of(&app, 0, knee);
	test::@check(math::abs(first - 0.5f) < 1.0e-5f, "a half pull from nothing landed at %f", first);
	app.brush_share(knee, one[..], 1.0f, half[..]);
	test::@check(math::abs(weight_of(&app, 0, knee) - 0.75f) < 1.0e-5f,
		"a second half pull landed at %f", weight_of(&app, 0, knee));
	test::@check(math::abs(weight_of(&app, 0, hips) - 0.25f) < 1.0e-5f, "the hips kept %f, not the 0.25 left", weight_of(&app, 0, hips));
	app.end_stroke();

	test::@check(app.undo(), "the stroke left nothing to undo");
	test::@check(weight_of(&app, 0, knee) == 0.0f, "one undo left the knee at %f", weight_of(&app, 0, knee));
	test::@check(math::abs(share_of(&app, 0, hips) - 1.0f) < 1.0e-5f, "undo did not give the hips the vertex back");

	// Taking off goes all the way to nothing too.
	app.redo();
	app.begin_stroke();
	float[1] all = { 1.0f };
	app.brush_share(knee, one[..], 0.0f, all[..]);
	app.end_stroke();
	test::@check(weight_of(&app, 0, knee) == 0.0f, "a full take-off left %f", weight_of(&app, 0, knee));
}

<*
 The brush's strength is the share it leaves. An Add takes the joint up to it
 and scales the others down in their ratio; going over again changes nothing.
 A Remove brings the joint down to 1 minus it, through its own weight alone.

 Re-introduce: write only the painted column in `brush_rows`, and the full Add
 stops at half the vertex.
*>
fn void the_brush_paints_a_joint_to_the_share_its_strength_names() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	uint knee = helpers::dot_named(&app, "knee");
	uint foot = helpers::dot_named(&app, "foot");
	uint[1] one = { 0 };
	float[1] all = { 1.0f };

	// Full strength: the knee takes the vertex whole, the hips come off it.
	state_row(&app, 0, hips, 1.0f);
	app.begin_stroke();
	test::@check(app.brush_share(knee, one[..], 1.0f, all[..], 1.0f) > 0, "the full Add changed nothing");
	app.end_stroke();
	test::@check(math::abs(share_of(&app, 0, knee) - 1.0f) < 1.0e-5f, "a full Add left the knee %f", share_of(&app, 0, knee));
	test::eq(weight_of(&app, 0, hips), 0.0f);

	// Half strength leaves the hips half, and a second stroke leaves it there.
	state_row(&app, 0, hips, 1.0f);
	for (int pass = 0; pass < 2; pass++)
	{
		app.begin_stroke();
		app.brush_share(knee, one[..], 1.0f, all[..], 0.5f);
		app.end_stroke();
		test::@check(math::abs(share_of(&app, 0, knee) - 0.5f) < 1.0e-5f, "pass %d left the knee %f", pass, share_of(&app, 0, knee));
		test::@check(math::abs(share_of(&app, 0, hips) - 0.5f) < 1.0e-5f, "pass %d left the hips %f", pass, share_of(&app, 0, hips));
	}

	// Two others make room in their ratio: 0.6 and 0.4 become 0.3 and 0.2.
	state_row(&app, 0, hips, 0.6f, foot);
	app.begin_stroke();
	app.brush_share(knee, one[..], 1.0f, all[..], 0.5f);
	app.end_stroke();
	test::@check(math::abs(weight_of(&app, 0, hips) - 0.3f) < 1.0e-5f, "the hips went to %f", weight_of(&app, 0, hips));
	test::@check(math::abs(weight_of(&app, 0, foot) - 0.2f) < 1.0e-5f, "the foot went to %f", weight_of(&app, 0, foot));

	// A half Remove lowers the hips to half and raises nobody.
	state_row(&app, 0, hips, 0.8f, knee);
	app.begin_stroke();
	app.brush_share(hips, one[..], 0.0f, all[..], 0.5f);
	app.end_stroke();
	test::@check(math::abs(share_of(&app, 0, hips) - 0.5f) < 1.0e-5f, "a half Remove left the hips %f", share_of(&app, 0, hips));
	test::@check(math::abs(weight_of(&app, 0, knee) - 0.2f) < 1.0e-5f, "the knee moved to %f", weight_of(&app, 0, knee));
}

<*
 Taking the only dot on a vertex off it leaves the vertex to nobody, and says
 so: nothing hands it to anyone.
*>
fn void taking_the_only_dot_off_leaves_the_vertex_unused() @test
{
	crig::AppState app = shared_app::open_cube();
	defer app.free();

	uint only = app.doc.add_dot({ 0, 0, 0 }, "only");
	uint[1] one = { 0 };

	crig::PaintResult did = app.paint_share(only, one[..], 0.5f);
	test::@check(did.emptied == 0 && did.changed == 1, "half of a lone dot's vertex was refused");
	test::@check(math::abs(share_of(&app, 0, only) - 1.0f) < 1.0e-6f, "the lone dot does not hold all of what is left");

	did = app.paint_share(only, one[..], 0.0f);
	test::@check(did.emptied == 1 && did.changed == 1, "taking the lone dot off was not reported as emptying the vertex");
	crig::WeightSurvey survey = app.survey_weights(mem)!!;
	defer survey.free(mem);
	test::eq(survey.unused, (usz)1);
}

<*
 A weight asked for is the joint's own, so it holds where it was put when the
 dot moves. What re-derives with the dot is the automatic weights of the joints
 nobody edited — never a weight somebody named.
*>
fn void a_stated_weight_holds_when_the_dot_moves() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	uint[1] one = { 0 };

	app.paint_share(hips, one[..], 0.5f);
	test::@check(weight_of(&app, 0, hips) == 0.5f, "the weight was not written");

	usz stated = (usz)app.doc.pins.len();
	app.doc.move_dot(hips, { -0.9, -0.9, -0.9 });
	app.mark_rig_stale();

	test::@check(weight_of(&app, 0, hips) == 0.5f, "moving the dot moved a stated weight to %s", weight_of(&app, 0, hips));
	test::@check((usz)app.doc.pins.len() == stated, "the stored column changed");
}

<*
 A weight request is one undoable stroke over every vertex it touched.
*>
fn void a_share_request_is_one_step() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	uint[4] some = { 0, 1, 2, 3 };

	crig::PaintResult did = app.paint_share(hips, some[..], 0.2f);
	test::@check(did.changed == 4, "four vertices changed %d", did.changed);
	for (uint v = 0; v < 4; v++)
	{
		test::@check(weight_of(&app, v, hips) == 0.2f, "vertex %d measured %s", v, weight_of(&app, v, hips));
	}

	test::@check(app.undo(), "the whole request is one step");
	test::eq(app.doc.pins.len(), (sz)0);
	test::@check(!app.weights_held(hips), "the undo left the hips held");
}

// ---------------------------------------------------------------------------
// What live use turned up
//
// Four things the tests above could not have caught, because each is about the
// mode being *used* rather than about the arithmetic: two modes open at once,
// a view that never repaints while the hand is moving, and a brush with two
// settings and nothing between them.

<*
 The Area tool and the brush cannot both be open: both claim a press on the
 mesh for the selected joint.
*>
fn void the_brush_and_the_area_tool_are_exclusive() @test
{
	crig::AppState app = chained();
	defer app.free();

	app.select(helpers::dot_named(&app, "hips"));

	test::@check(app.begin_area(), "the Area tool opened");
	test::@check(app.begin_brush(), "the brush opened over it");
	test::@check(!app.areaing, "opening the brush left the Area tool open underneath it");

	test::@check(app.begin_area(), "the Area tool opened again");
	test::@check(!app.brushing, "opening the Area tool left the brush open underneath it");
	app.end_area();
}

<*
 A clip parked with the knee bent, so the brush has a posed body to aim at.

 The chain fixture keyed once through the same door the viewport's G uses:
 `key_pose_edit` lands the draft and parks the clip at the keyed frame, which
 leaves `animating` set with the clock stopped — the state the animation
 workspace sits in between edits. Returns the knee.
*>
fn uint park_bent_knee(crig::AppState* app)
{
	uint knee = helpers::dot_named(app, "knee");
	AnimRef clip = app.new_clip("bend", 1.0f, from_rest: true);
	app.editing = clip;
	Quaternionf turn = quaternion::from_axis_angle{float}(((Vec3){ 0, 0, 1 }), 1.2f);
	if (!app.pose_from_clip(clip, 0.0f) || !app.set_working_pose(knee, turn, {})) return 0;
	app.pose_edit_pending = true;
	if (!app.key_pose_edit()) return 0;
	return knee;
}

<*
 The brush opens over a parked clip and paints the body on screen, not the one
 it was modelled in.

 The whole reason to paint a pose: a fold is only visible while the joint is
 bent, and the animation workspace is where every joint is. So the stroke reads
 the vertices where the palette put them — a circle around a posed vertex's
 pixel takes it, and a circle around the rest-pose pixel it left behind does
 not — and the mesh reskins as the stroke lands, without the clip being stopped.

 The accelerator over the skin is the one thing a stroke puts off: it stands
 while the button is down and is rebuilt once on release, so the frames in
 between pay for a sparsify and an upload rather than a mirrored tree.
*>
fn void the_brush_paints_the_posed_body_under_a_parked_clip() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint knee = park_bent_knee(&app);
	test::@check(knee != 0, "the fixture could not key a bent knee");
	test::@check(app.animating && app.anim_paused && app.rig_locked(),
		"keying the pose did not leave the clip parked");
	test::@check(app.posed_surface_shown(), "the parked clip put no posed surface on screen");

	app.select(knee);
	test::@check(app.begin_brush(), "the brush refused to open over the parked clip");
	test::@check(app.animating && app.anim_paused, "opening the brush stopped the clip");

	// The posed vertex nearest the eye that the bend actually moved: in sight by
	// construction, and far enough from its rest position for the two pixels
	// to be told apart.
	Vec2 viewport = { 800, 600 };
	Matrix4f vp = app.camera.view_projection(viewport.x / viewport.y);
	Vec3 eye = app.camera.eye();
	usz count = app.geometry.positions.len;
	usz chosen = count;
	float nearest = float::max;
	for (usz v = 0; v < count; v++)
	{
		Vec3 posed = app.shown_position(v);
		if ((posed - app.geometry.positions[v]).length() < 0.2f) continue;
		float gap = (posed - eye).length();
		if (gap < nearest) { nearest = gap; chosen = v; }
	}
	test::@check(chosen < count, "the bend moved no vertex of the cube");
	Vec2 posed_pixel = crig::project(vp, app.shown_position(chosen), viewport)!!;
	Vec2 rest_pixel = crig::project(vp, app.geometry.positions[chosen], viewport)!!;
	float radius = 6.0f;
	test::@check((posed_pixel - rest_pixel).length() > 2.0f * radius,
		"the bend moved the vertex only %.1f px on screen — the two circles overlap",
		(posed_pixel - rest_pixel).length());

	uint[] under = alloc::new_array(mem, uint, (sz)count);
	defer alloc::free(mem, under);
	float[] strength = alloc::new_array(mem, float, (sz)count);
	defer alloc::free(mem, strength);

	usz at_posed = app.brush_vertices(under, strength, vp, viewport, eye, posed_pixel, radius);
	bool took = false;
	for (usz i = 0; i < at_posed; i++) took = took || under[i] == (uint)chosen;
	test::@check(took, "a circle around the posed vertex's pixel did not take it (%d under it)", at_posed);

	usz at_rest = app.brush_vertices(under, strength, vp, viewport, eye, rest_pixel, radius);
	bool ghost = false;
	for (usz i = 0; i < at_rest; i++) ghost = ghost || under[i] == (uint)chosen;
	test::@check(!ghost, "a circle around the rest-pose pixel took the vertex the pose moved away");

	// A stroke: the knee comes off the vertex, the skin on screen follows on
	// the same call, and the clip stays parked throughout.
	sz joint;
	{
		RigView view = app.open_rig(mem)!!;
		defer view.free(mem);
		joint = view.joint_of(knee);
	}
	float before = skin_weight(&app, chosen, joint);
	test::@check(before > 0.0f, "the fixture's knee holds none of the chosen vertex to begin with");

	uint skin_was = app.skin_generation;
	app.begin_stroke();
	usz hit = app.brush_vertices(under, strength, vp, viewport, eye, posed_pixel, radius);
	for (usz i = 0; i < hit; i++) strength[i] = app.stroke_pull(under[i], strength[i]);
	crig::PaintResult did = app.paint_share(knee, under[:hit], 0.0f, strength[:hit]);
	test::@check(did.changed > 0, "the stroke changed nothing");
	test::@check(app.skin_generation > skin_was, "the stroke did not reskin the parked body");
	test::@check(skin_weight(&app, chosen, joint) < before,
		"the reskinned body still gives the knee %.3f of the vertex, was %.3f",
		skin_weight(&app, chosen, joint), before);
	test::@check(app.stroke_open && app.surface_stale && app.deformed_surface.root != null,
		"the stroke rebuilt the posed surface on the move rather than leaving it standing");
	test::@check(app.animating && app.anim_paused && app.pose_palette.len > 0,
		"the stroke took the clip down");

	app.end_stroke();
	test::@check(!app.stroke_open && !app.surface_stale,
		"lifting the button did not rebuild the posed surface");
	test::@check(app.posed_surface_shown(), "the rebuilt surface does not serve the palette on screen");

	// Rest-mesh tools stay off: the clip is still parked, and painting has not
	// made the body on screen the one a dot would be placed in.
	test::@check(app.rig_locked(), "painting over the clip unlocked the rest rig");
	app.end_brush();
}

// The sparse weight the GPU is given for `joint` at `vertex`, or 0 when the
// joint is not among its influences.
fn float skin_weight(crig::AppState* app, usz vertex, sz joint)
{
	if (joint < 0 || app.skin.slots == 0) return 0.0f;
	usz base = vertex * (usz)app.skin.slots;
	for (uint slot = 0; slot < app.skin.slots; slot++)
	{
		if ((sz)app.skin.joints[base + slot] == joint) return app.skin.weights[base + slot];
	}
	return 0.0f;
}

<*
 A rig edit under a parked clip reaches the body on screen once the hand is
 still.

 A paused player skips its tick and a draft never has one, so nothing rebinds
 the skin after a reach notch or a dot drag: the tints caught up on the
 debounce and the body did not, until the playhead happened to move. Now the
 skin runs on the same timer — a stream of notches is one bind, and the body
 follows the last of them.
*>
fn void a_rig_edit_under_a_parked_clip_reskins_after_the_debounce() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint knee = park_bent_knee(&app);
	test::@check(knee != 0, "the fixture could not key a bent knee");
	uint skin_was = app.skin_generation;

	test::@check(app.set_reach_recorded(knee, 0.4f), "the reach would not set");
	app.undo_stack.commit();
	app.mark_rig_stale();
	test::@check(app.skin_stale && app.skin_generation == skin_was,
		"a reach change rebound the skin on the spot rather than waiting for the hand to still");
	test::@check(app.ticking(), "a parked body waiting on a rebind asked for no frames");

	app.tick_skin(crig::WEIGHT_DEBOUNCE * 0.5f);
	test::@check(app.skin_generation == skin_was, "the skin rebound before the debounce ran out");
	// A second edit inside the window starts it over, the way the tints' does.
	app.mark_rig_stale();
	app.tick_skin(crig::WEIGHT_DEBOUNCE * 0.75f);
	test::@check(app.skin_generation == skin_was, "a second edit did not restart the countdown");

	app.tick_skin(crig::WEIGHT_DEBOUNCE);
	test::@check(app.skin_generation > skin_was && !app.skin_stale,
		"the parked body did not reskin once the hand was still");
	test::@check(app.animating && app.anim_paused && app.posed_surface_shown(),
		"the rebind took the clip down");
}

<*
 Opening the brush over a *running* clip parks it where it is.

 A body walking out from under the circle is not one anybody can aim at, and
 stopping playback outright would put the mesh back at rest — the one thing a
 user opening a brush over a pose did not ask for. So the clock stops, the
 same way a scrub stops it, and the playhead lands on the frame that was
 showing.
*>
fn void the_brush_parks_a_running_clip() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint knee = park_bent_knee(&app);
	test::@check(knee != 0, "the fixture could not key a bent knee");
	app.resume_clip();
	test::@check(app.animating && !app.anim_paused, "the clip did not resume");
	app.anim_time = 0.4f;

	app.select(knee);
	test::@check(app.begin_brush(), "the brush refused to open over the running clip");
	test::@check(app.animating && app.anim_paused, "opening the brush did not park the clip");
	test::@check(app.edit_time == 0.4f, "the playhead did not land where the clip was stopped (%.2f)", app.edit_time);
	app.end_brush();
	test::@check(app.animating && app.anim_paused, "closing the brush changed the clip's state");
}

<*
 A cube with one dot on the plane and one off it, to mirror paint across.

 The corners are the whole mesh, and the cube is symmetric about x = 0, so
 every corner's reflection is another corner: -1 ↔ +1 in x with y and z kept,
 which in `cube_positions` pairs 0↔1, 3↔2, 4↔5 and 7↔6. Returns the off-plane
 dot; the plane one is there so the rig has a bone.
*>
fn uint arm_over_the_cube(crig::AppState* app)
{
	uint hip = app.add_recorded({ 0, 0, 0 }, "hip");
	uint arm = app.add_recorded({ -0.5f, 0.5f, 0 }, "arm_L");
	app.connect_recorded(hip, arm);
	app.undo_stack.commit();
	return arm;
}

<*
 Mirroring a dot carries its edited weights across to the twin, at the
 mirror-image vertices, in the same undo step.

 Painting one side and mirroring is the whole workflow — nobody wants to fix
 the same fold twice — and a twin that arrived in the right place with a clean
 layer was a twin that still had to be painted. The vertex mapping is the
 part that can be wrong quietly, so it is asserted corner by corner.
*>
fn void a_mirrored_dot_takes_its_paint_with_it() @test
{
	crig::AppState app = shared_app::open_cube();
	defer app.free();

	uint arm = arm_over_the_cube(&app);
	// The other side is already placed, exactly across the plane. Mirror crosses
	// the paint onto it — it never makes the twin.
	uint twin = app.add_recorded({ 0.5f, 0.5f, 0 }, "arm_R");
	app.connect_recorded(helpers::dot_named(&app, "hip"), twin);
	app.undo_stack.commit();

	uint[1] at0 = { 0 };
	uint[1] at7 = { 7 };
	uint[1] at4 = { 4 };
	app.set_weight_vertices(at0[..], arm, 0.3f);
	app.set_weight_vertices(at7[..], arm, 0.6f);
	app.set_weight_vertices(at4[..], arm, 0.8f);
	sz history = app.undo_stack.cursor;

	app.select(arm);
	usz moved;
	usz square;
	usz unmatched;
	bool painted;
	usz total = app.mirror_selection(&moved, &square, &unmatched, &painted);
	test::@check(total == 1 && moved == 1 && unmatched == 0, "the arm's paint did not cross (total %d, moved %d, unmatched %d)", total, moved, unmatched);
	test::@check(painted, "the mirror did not report the paint crossing");

	test::@check(app.doc.pin_of(1, twin) == 0.3f, "corner 0's dab did not land on corner 1 (%.2f)", app.doc.pin_of(1, twin));
	test::@check(app.doc.pin_of(6, twin) == 0.6f, "corner 7's dab did not land on corner 6 (%.2f)", app.doc.pin_of(6, twin));
	test::@check(app.doc.pin_of(5, twin) == 0.8f, "corner 4's pin did not land on corner 5 (%.2f)", app.doc.pin_of(5, twin));
	test::@check(app.doc.pin_of(0, arm) == 0.3f && app.weights_held(twin), "the crossing painted the wrong side");

	// One undo takes the paint back off the twin — the twin dot stays, it was
	// there before the mirror; one redo brings the crossed paint back.
	test::@check(app.undo(), "the mirror would not undo");
	test::eq(app.undo_stack.cursor, history);
	test::@check(helpers::dot_named(&app, "arm_R") == twin, "undo disturbed the pre-placed twin");
	test::@check(!app.weights_held(twin) && app.doc.pin_of(1, twin) == 0.0f, "undo left the twin's weights");
	test::@check(app.redo(), "the mirror would not redo");
	test::@check(app.doc.pin_of(1, twin) == 0.3f && app.doc.pin_of(5, twin) == 0.8f,
		"redo did not bring the twin's paint back");
}

<*
 The twin's own weights are overwritten by the source's, the way its position
 and reach are — and a twin already carrying the right weights is already in
 place.

 "The selection is the side that survives" has to hold for the weights too, or
 mirroring a repainted side onto a twin painted last week would merge the two
 into something nobody painted. Every twin vertex with a partner across the
 plane takes the source's weight there; one with no partner is left alone,
 since the source says nothing about it.
*>
fn void mirroring_overwrites_the_twins_paint_with_the_sources() @test
{
	crig::AppState app = shared_app::open_cube();
	defer app.free();

	uint arm = arm_over_the_cube(&app);
	uint twin = app.add_recorded({ 0.5f, 0.5f, 0 }, "arm_R");
	app.connect_recorded(helpers::dot_named(&app, "hip"), twin);
	app.undo_stack.commit();

	uint[1] at0 = { 0 };
	uint[1] at1 = { 1 };
	uint[1] at2 = { 2 };
	app.set_weight_vertices(at0[..], arm, 0.3f);  // crosses onto corner 1
	app.set_weight_vertices(at1[..], twin, 0.9f); // overwritten by it
	app.set_weight_vertices(at2[..], twin, 0.1f); // overwritten by corner 3's
	float arm_at_3 = app.doc.pin_of(3, arm);

	app.select(arm);
	usz moved;
	usz square;
	usz unmatched;
	bool painted;
	usz total = app.mirror_selection(&moved, &square, &unmatched, &painted);
	test::@check(total == 1 && moved == 1 && unmatched == 0 && painted,
		"a square twin with the wrong paint was not pulled into line (total %d, moved %d)", total, moved);
	test::@check(app.doc.pin_of(1, twin) == 0.3f, "the source's dab did not overwrite the twin's (%.2f)", app.doc.pin_of(1, twin));
	test::@check(app.doc.pin_of(2, twin) == arm_at_3, "corner 3's weight did not overwrite corner 2's (%.2f)", app.doc.pin_of(2, twin));

	// Mirrored again, there is nothing left to do — and the notice can say so.
	total = app.mirror_selection(&moved, &square, &unmatched, &painted);
	test::@check(total == 0 && square == 1 && !painted,
		"a twin whose paint already matches was mirrored again (total %d, square %d)", total, square);
}

<*
 A stroke asks for the view back at once; a rig edit still waits.

 `WEIGHT_DEBOUNCE` swallows a stream of rig edits, each of which needs a full
 geodesic bind. A stroke is also a stream but it moves no dot, so there is
 nothing expensive to defer — and because every mouse move restarts the timer,
 debouncing it means the picture never arrives until the hand stops. That is not
 a slow brush, it is one that looks like it has jammed.
*>
fn void painting_does_not_wait_for_the_debounce() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	crig::VertexPin[1] dab = {{ .vertex = 0, .dot_id = hips, .share = 0.5f }};

	app.mark_rig_stale();
	test::@check(app.weights_due > 0.0f, "a rig edit stopped waiting out its debounce");

	app.pin_dabs(dab[..]);
	test::@check(app.weights_due == 0.0f, "a stroke was made to wait out the rig debounce");
	test::@check(app.weights_stale, "and it did not ask for the view back at all");
}

<*
 The base bind is kept across a stroke and dropped when the rig moves.

 The whole reason a stroke can repaint per frame: a bind is a pass over every
 vertex against every bone through the voxel grid, and applying a correction is
 one multiply per dab. Caching the half a stroke does not change is what makes
 the immediate answer affordable.
*>
fn void a_stroke_keeps_the_bind_underneath_it() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	app.select(hips);
	app.show_tint(crig::TintMode.FALLOFF);
	app.rebind_tints();
	test::@check(app.base_bind.len > 0, "the view did not leave a bind behind to reuse");

	crig::VertexPin[1] dab = {{ .vertex = 0, .dot_id = hips, .share = 0.5f }};
	app.pin_dabs(dab[..]);
	test::@check(app.base_bind.len > 0, "a stroke threw away the bind it did not change");

	app.mark_rig_stale();
	test::@check(app.base_bind.len == 0, "moving the rig kept a bind that no longer describes it");
}

<*
 A stroke depends on where the circle passed, not on how long it was held there.

 The brush's whole promise, and the reason the radial falloff is the mechanism
 rather than a flow rate: the same gesture twice has to give the same answer.
 `stroke_pull` asks for the part of the falloff this stroke has not already
 given, so a hand that stops moving asks for nothing — while a *new* stroke
 starts the memory over, which is the one place repetition should count because
 it is the one the hand meant.
*>
fn void a_stroke_depends_on_where_it_passed_not_how_long() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	uint[1] one = { 0 };

	app.paint_share(hips, one[..], 0.8f);
	test::@check(math::abs(weight_of(&app, 0, hips) - 0.8f) < 1.0e-5f, "the starting weight was not set");

	// One stroke, the rim of the circle over this vertex the whole way.
	app.begin_stroke();
	float[1] pull = { app.stroke_pull(0, 0.5f) };
	app.paint_share(hips, one[..], 0.0f, pull[..]);
	float after = weight_of(&app, 0, hips);
	test::@check(math::abs(after - 0.4f) < 1.0e-5f,
		"half of the way from 0.8 toward 0 is 0.4, measured %s", after);

	// Held still: the same distance, over and over, and nothing more is owed.
	for (usz i = 0; i < 20; i++)
	{
		float[1] again = { app.stroke_pull(0, 0.5f) };
		test::@check(again[0] == 0.0f, "dwelling at the same distance asked for more pull");
		app.paint_share(hips, one[..], 0.0f, again[..]);
	}
	test::@check(math::abs(weight_of(&app, 0, hips) - after) < 1.0e-6f,
		"holding the brush still moved the vertex");

	// Closer in, same stroke: the extra is owed and the total is the new falloff.
	float[1] closer = { app.stroke_pull(0, 0.75f) };
	app.paint_share(hips, one[..], 0.0f, closer[..]);
	test::@check(math::abs(weight_of(&app, 0, hips) - 0.2f) < 1.0e-5f,
		"three quarters of the way from 0.8 is 0.2, measured %s", weight_of(&app, 0, hips));

	// A second stroke starts the memory over, so it can carry further.
	app.begin_stroke();
	float[1] fresh = { app.stroke_pull(0, 0.75f) };
	test::@check(fresh[0] > 0.0f, "a new stroke was still owed nothing from the last one");
}

<*
 A remove stroke takes a joint all the way off, and leaves no crumb behind.

 What made eye rims unpaintable on a real model: the core reached a vertex the
 rim had already pulled on, the owed pull rounded a hair under 1, and a crumb of
 the joint stayed behind. On a vertex no other joint holds that crumb is the
 joint's whole share, so the falloff view drew it orange — and every later
 stroke skipped it, as a change too small to make.

 Re-introduce: drop the `falloff >= 1` exit from `stroke_pull`, the snap to the
 target in `nudge_column`, or the `UNUSED_TOTAL` test in `joint_share`.
*>
fn void a_remove_stroke_leaves_no_crumb_behind() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	uint[1] one = { 0 };

	// The rim first, then the core, in one stroke: all of the rest is owed.
	app.paint_share(hips, one[..], 0.8f);
	app.begin_stroke();
	float[1] rim = { app.stroke_pull(0, 0.3f) };
	app.paint_share(hips, one[..], 0.0f, rim[..]);
	float[1] core = { app.stroke_pull(0, 1.0f) };
	test::eq(core[0], 1.0f);
	app.paint_share(hips, one[..], 0.0f, core[..]);
	test::eq(weight_of(&app, 0, hips), 0.0f);

	// A crumb already there goes on the next stroke, however gentle.
	app.paint_share(hips, one[..], 3.0e-7f);
	test::@check(weight_of(&app, 0, hips) > 0.0f, "the crumb was not set");
	app.begin_stroke();
	float[1] gentle = { app.stroke_pull(0, 0.5f) };
	app.paint_share(hips, one[..], 0.0f, gentle[..]);
	test::eq(weight_of(&app, 0, hips), 0.0f);

	// And a row of nothing but a crumb is unused, not the joint's whole vertex.
	float[2] crumb = { 3.0e-7f, 0.0f };
	test::eq(crig::joint_share(crumb[..], 0), 0.0f);
}

<*
 The brush takes a joint off a vertex nobody else holds in one pass, however soft.

 Alone on a vertex, any weight is all of it: 0.00001 of nothing else moves the
 vertex exactly as 1 does. So a soft ring that stopped part of the way left the
 joint looking untouched however often it went over — the thumb that kept a
 patch of palm. Where another joint shares the vertex the ring still fades, and
 `paint_share`, the numeric edit, still lands where it is told.
*>
fn void a_brush_remove_clears_a_vertex_nobody_else_holds() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	uint knee = helpers::dot_named(&app, "knee");
	state_row(&app, 0, hips, 0.8f);
	state_row(&app, 1, hips, 0.8f, knee);

	app.begin_stroke();
	uint[2] both = { 0, 1 };
	float[2] soft = { app.stroke_pull(0, 0.3f), app.stroke_pull(1, 0.3f) };
	app.brush_share(hips, both[..], 0.0f, soft[..]);
	app.end_stroke();
	test::eq(weight_of(&app, 0, hips), 0.0f);
	test::@check(math::abs(share_of(&app, 1, hips) - 0.56f) < 1.0e-5f,
		"a soft pass on a shared vertex left a share of %s, not 0.56", share_of(&app, 1, hips));

	crig::RigView? opened = app.open_rig(mem);
	if (catch opened) { test::@check(false, "no rig"); return; }
	crig::RigView view = opened;
	defer view.free(mem);
	float[] rows = app.weights(mem, &view);
	defer if (rows.len > 0) alloc::free(mem, rows);
	usz bones = view.len();
	test::@check(crig::unused_row(rows[0:bones]), "the cleared vertex still has a joint on it");

	// The numeric edit keeps its word on the same lone vertex.
	state_row(&app, 0, hips, 0.8f);
	uint[1] one = { 0 };
	float[1] half = { 0.5f };
	app.paint_share(hips, one[..], 0.0f, half[..]);
	test::@check(math::abs(weight_of(&app, 0, hips) - 0.4f) < 1.0e-5f,
		"paint_share half way from 0.8 is 0.4, measured %s", weight_of(&app, 0, hips));
}

<*
 A partial request moves a vertex part of the way, and repeating it goes further.

 The layer underneath the brush, which knows nothing about strokes: `paint_share`
 blends from where the vertex is toward the target, so composing two pulls lands
 further than one and never overshoots. `stroke_pull` is what turns that into a
 gesture that does not depend on dwelling.
*>
fn void a_partial_request_lands_part_of_the_way() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	uint[1] one = { 0 };
	float[1] half = { 0.5f };

	// From a known starting point, so the fractions below are predictable.
	app.paint_share(hips, one[..], 0.8f);
	float start = weight_of(&app, 0, hips);
	test::@check(math::abs(start - 0.8f) < 1.0e-5f, "the starting weight was not set");

	app.paint_share(hips, one[..], 0.0f, half[..]);
	float once = weight_of(&app, 0, hips);
	test::@check(math::abs(once - 0.4f) < 1.0e-5f,
		"half way from 0.8 toward 0 is 0.4, measured %s", once);

	app.paint_share(hips, one[..], 0.0f, half[..]);
	float twice = weight_of(&app, 0, hips);
	test::@check(math::abs(twice - 0.2f) < 1.0e-5f,
		"and again is 0.2, measured %s", twice);

	// It approaches the target and never crosses it, however many times it runs.
	for (usz i = 0; i < 40; i++) app.paint_share(hips, one[..], 0.0f, half[..]);
	float settled = weight_of(&app, 0, hips);
	test::@check(settled >= 0.0f && settled < 0.01f,
		"repeated partial strokes did not converge on the target, landing at %s", settled);
}

<*
 The brush keeps the on-demand loop awake, and lets it sleep again on the way out.

 crig draws only when something asks for a frame, which is what makes an idle
 editor cost nothing — and it is also what left the brush circle sitting still
 until an unrelated event forced a paint. The circle is drawn where the pointer
 is, so the mode genuinely has somewhere to get to on every frame; `ticking` is
 how anything says so.

 The second half is the part worth guarding: a mode that forgot to stop asking
 would pin the loop at full rate for the rest of the session, and nothing on
 screen would say why.
*>
fn void the_brush_keeps_the_frame_loop_awake() @test
{
	crig::AppState app = chained();
	defer app.free();

	app.select(helpers::dot_named(&app, "hips"));
	app.show_tint(crig::TintMode.OFF);
	app.rebind_tints();
	test::@check(!app.ticking(), "the fixture was already asking for frames before the brush opened");

	test::@check(app.begin_brush(), "the brush opened");

	// Settled first, and this is the whole test: opening the mode puts the
	// falloff up, which marks the weights stale, which makes `ticking` true all
	// by itself. Asserting before the rebind would pass whether or not the brush
	// asked for anything.
	app.rebind_tints();
	test::@check(!app.weights_stale, "the rebind did not settle");
	test::@check(app.ticking(), "the brush did not ask the loop to stay awake");

	app.end_brush();
	app.rebind_tints();
	test::@check(!app.ticking(), "closing the brush left the loop running at full rate");
}

<*
 A gentle stroke goes part of the way and builds up a pass at a time; a full one
 lands in one.

 The brush strength is a cap on what one *stroke* can give, so below full "how
 much" becomes "how many passes" — and holding the brush still adds nothing at
 any strength. At full, the one pass a user slides over a part is enough.

 Written as the arithmetic the brush actually performs, since the geometry that
 produces the falloff needs a camera and this does not: a centred vertex gets
 the strength and each stroke starts the memory over.
*>
fn void a_gentle_pass_builds_up_and_a_full_one_lands() @test
{
	const float GENTLE = 0.35f;

	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	uint[1] one = { 0 };

	// From nothing to as much as the dot can hold, the way ctrl-drag goes.
	app.paint_share(hips, one[..], 0.0f);
	test::@check(weight_of(&app, 0, hips) < 1.0e-4f, "the vertex did not start at nothing");

	float target = 1.0f;

	// Through `stroke_pull`, which is what the viewport does — going straight to
	// `paint_share` would leave the stroke memory empty and the checks below
	// would be measuring a path nothing takes.
	app.begin_stroke();
	float[1] centred = { app.stroke_pull(0, GENTLE) };
	app.paint_share(hips, one[..], target, centred[..]);
	float first = weight_of(&app, 0, hips);
	test::@check(first > 0.2f && first < 0.45f,
		"one centred pass should land near a third of the way, measured %s", first);

	// Held there, the same stroke gives nothing more however many frames arrive.
	for (usz i = 0; i < 20; i++)
	{
		float[1] again = { app.stroke_pull(0, GENTLE) };
		app.paint_share(hips, one[..], target, again[..]);
	}
	test::@check(math::abs(weight_of(&app, 0, hips) - first) < 1.0e-5f,
		"holding the brush still carried it further");

	// Lifting and going again is what gets there.
	float last = first;
	for (usz pass = 0; pass < 3; pass++)
	{
		app.begin_stroke();
		float[1] pull = { app.stroke_pull(0, GENTLE) };
		app.paint_share(hips, one[..], target, pull[..]);

		float now = weight_of(&app, 0, hips);
		test::@check(now > last, "pass %d carried it no further than the one before", pass + 2);
		last = now;
	}
	test::@check(last > 0.75f, "four centred passes should be most of the way, measured %s", last);
	test::@check(last < target, "and never past what was asked for");

	// At full strength one pass is the whole way.
	app.paint_share(hips, one[..], 0.0f);
	app.begin_stroke();
	float[1] full = { app.stroke_pull(0, crig::BRUSH_STRENGTH_MAX) };
	app.paint_share(hips, one[..], target, full[..]);
	test::@check(weight_of(&app, 0, hips) > target - 1.0e-3f,
		"one full-strength pass stopped short, measured %s", weight_of(&app, 0, hips));
}

// ---------------------------------------------------------------------------
// Blend sharpness
//
// The one bind control that is not about a dot: a power over every weight at
// once, which narrows every transition band together. The checks split the same
// way the code does — the primitive on its own arrays, then the two funnels that
// have to agree about it, since a sharpness applied in one and not the other is
// a survey describing a bind nobody is looking at.

<*
 The two values that mean "leave the bind alone" leave it alone, bit for bit,
 and a row that is already rigid comes back untouched at any sharpness.

 Not a nicety: a zero-initialised document is what every rig starts as, so γ=0
 is what the primitive is handed on the overwhelming majority of binds. Reading
 that zero literally would raise every weight to the power of nothing, flatten
 the whole matrix to ones and hand each vertex to whichever joint the tie-break
 picked. Equality rather than an epsilon, because the promise is that the array
 is not touched at all.
*>
fn void sharpening_leaves_unset_and_rigid_rows_alone() @test
{
	// The binder's real range, ends included: scores span orders of magnitude.
	float[6] scores = { 0.0f, 1.0e-6f, 0.25f, 1.0f, 7.5f, 1.0e6f };
	float[6] want = scores;

	crig::sharpen_weights(scores[..], 1.0f);
	foreach (usz i, value : scores)
	{
		test::@check(value == want[i], "gamma 1 moved weight %d from %s to %s", i, want[i], value);
	}

	crig::sharpen_weights(scores[..], 0.0f);
	foreach (usz i, value : scores)
	{
		test::@check(value == want[i], "an unset gamma moved weight %d from %s to %s", i, want[i], value);
	}

	// Below zero is the same unset state — the clamp on the document stores 0 for
	// it, and nothing downstream should have to know that.
	crig::sharpen_weights(scores[..], -2.0f);
	foreach (usz i, value : scores)
	{
		test::@check(value == want[i], "a negative gamma moved weight %d from %s to %s", i, want[i], value);
	}

	// 1 and 0 are their own powers, so a shell pinned to one dot, and every
	// auto-rigid piece the binder decides for itself, is unaffected either way.
	float[4] rigid = { 0.0f, 1.0f, 0.0f, 0.0f };
	foreach (gamma : (float[3]){ 0.25f, 2.0f, 4.0f })
	{
		float[4] row = rigid;
		crig::sharpen_weights(row[..], gamma);
		foreach (usz i, value : row)
		{
			test::@check(value == rigid[i], "gamma %s moved a rigid row's %d from %s to %s", gamma, i, rigid[i], value);
		}
	}
}

<*
 How many rows still have more than one bone meaningfully in play: the vertices
 whose strongest normalised share falls short of `floor`.

 Shares rather than raw weights, because that is what the exporter writes and
 what the falloff view paints — a count over the binder's own units would mean
 something different on every row.
*>
fn usz band_rows(float[] dense, usz bones, float floor)
{
	usz counted = 0;
	for (usz at = 0; at + bones <= dense.len; at += bones)
	{
		float sum = 0.0f;
		float top = 0.0f;
		for (usz b = 0; b < bones; b++)
		{
			sum += dense[at + b];
			if (dense[at + b] > top) top = dense[at + b];
		}
		if (sum > 0.0f && top / sum < floor) counted++;
	}
	return counted;
}

<*
 The point of the whole feature: the band between two bones gets narrower, and
 never by changing which joint wins a vertex.

 A ramp across forty-one vertices in the binder's own units — unnormalised
 scores, which is what the primitive is handed — and the measure is the count of
 vertices still shared between the two bones. On a model assembled from solid
 pieces that count is what reads as mush. A power is monotone, so the order
 within a row survives it, which is what makes it safe between the binder and
 the paint: otherwise the territory map would repaint itself as the sharpness
 moved.
*>
fn void sharpening_narrows_the_band_and_keeps_each_rows_order() @test
{
	float[82] soft;
	for (usz v = 0; v < 41; v++)
	{
		float t = (float)v / 40.0f;
		soft[v * 2] = 0.02f + 4.0f * (1.0f - t);
		soft[v * 2 + 1] = 0.02f + 4.0f * t;
	}
	float[82] sharp = soft;

	usz before = band_rows(soft[..], 2, 0.9f);
	test::@check(before > 0, "the fixture has no transition band to narrow");

	crig::sharpen_weights(sharp[..], 4.0f);
	usz after = band_rows(sharp[..], 2, 0.9f);

	test::@check(after < before, "gamma 4 left %d of the %d shared vertices shared", after, before);

	// And nothing at either end changed hands — the ends are the sanity check on
	// the middle, since a band that narrowed by handing vertices to the wrong bone
	// would count the same and look nothing like it.
	test::@check(sharp[0] > sharp[1] && soft[0] > soft[1], "the first vertex changed owner");
	test::@check(sharp[80] < sharp[81] && soft[80] < soft[81], "the last vertex changed owner");

	float[5] row = { 0.004f, 0.9f, 0.05f, 12.0f, 0.05f };
	float[5] before_row = row;
	crig::sharpen_weights(row[..], 3.0f);
	foreach (usz i, value : row)
	{
		foreach (usz j, other : row)
		{
			if (i == j) continue;
			test::@check((before_row[i] > before_row[j]) == (value > other),
				"gamma 3 swapped %d and %d (%s,%s became %s,%s)", i, j, before_row[i], before_row[j], value, other);
		}
	}
}

<*
 The bind the app hands out carries the document's sharpness.

 `AppState.weights` is the funnel the preview, the export and the paint solver
 all come through, so this is the check that the setting reaches anything at all: the
 dominant dot's share of a vertex rises and a rival's falls, without either of
 them moving.
*>
fn void a_sharpened_document_binds_sharper() @test
{
	crig::AppState app = chained();
	defer app.free();

	// The knee and the foot share the fixture's corner; the hips are a band too
	// far from it to hold any.
	uint hips = helpers::dot_named(&app, "knee");
	uint foot = helpers::dot_named(&app, "foot");

	float hips_soft = share_of(&app, 0, hips);
	float foot_soft = share_of(&app, 0, foot);
	test::@check(hips_soft > 0.0f && foot_soft > 0.0f, "the fixture vertex is not shared to begin with");

	test::@check(app.doc.set_sharpness(4.0f), "the document did not take the sharpness");
	app.mark_rig_stale();

	float hips_sharp = share_of(&app, 0, hips);
	float foot_sharp = share_of(&app, 0, foot);

	bool hips_wins = hips_soft > foot_soft;
	test::@check(hips_wins ? hips_sharp > hips_soft : hips_sharp < hips_soft,
		"the dominant dot's share went from %s to %s", hips_soft, hips_sharp);
	test::@check(hips_wins ? foot_sharp < foot_soft : foot_sharp > foot_soft,
		"the weaker dot's share went from %s to %s", foot_soft, foot_sharp);
}

<*
 A weight asked for is still the weight written under a sharpened bind: the
 sharpness shapes the automatic weights, never a weight somebody named.
*>
fn void a_weight_asked_for_survives_a_sharpened_bind() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	uint[1] one = { 0 };

	test::@check(app.doc.set_sharpness(2.0f), "the document did not take the sharpness");
	app.mark_rig_stale();

	crig::PaintResult did = app.paint_share(hips, one[..], 0.7f);
	test::@check(did.blocked == 0 && did.emptied == 0, "the vertex can be given a weight under gamma 2");
	test::@check(weight_of(&app, 0, hips) == 0.7f, "asked for 0.7 under gamma 2, measured %s", weight_of(&app, 0, hips));
	test::@check(app.doc.set_sharpness(1.0f), "the document did not take the sharpness back");
	app.mark_rig_stale();
	test::@check(weight_of(&app, 0, hips) == 0.7f, "changing the sharpness moved a stated weight to %s", weight_of(&app, 0, hips));
}

<*
 The survey reads the sharpened bind too.

 The survey reads the same funnel, so a sharpness applied anywhere else would
 leave `get_weights` reporting overlaps the mesh no longer has, which is the one
 thing a diagnostic must not do.

 Measured as reach beyond ownership: how many (dot, vertex) pairs a joint holds
 a reportable share of without owning. That is exactly the overlap the setting
 exists to shrink, and unlike an individual share it can only fall — a joint
 that owns a vertex still owns it, and the ones underneath it are pushed toward
 zero and out from under `SHOWN_FLOOR`.
*>
fn void the_survey_reads_the_sharpened_bind() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint knee = helpers::dot_named(&app, "knee");

	crig::WeightSurvey soft = app.survey_weights(mem, knee)!!;
	defer soft.free(mem);

	usz overlap_soft = 0;
	foreach (stake : soft.stakes) overlap_soft += stake.reaches - stake.owns;
	test::@check(overlap_soft > 0, "the fixture has no overlap to sharpen away");

	test::@check(app.doc.set_sharpness(4.0f), "the document did not take the sharpness");
	app.mark_rig_stale();

	crig::WeightSurvey sharp = app.survey_weights(mem, knee)!!;
	defer sharp.free(mem);

	usz overlap_sharp = 0;
	foreach (stake : sharp.stakes) overlap_sharp += stake.reaches - stake.owns;

	test::@check(overlap_sharp <= overlap_soft,
		"the survey reports %d shared holds, against %d before the sharpening",
		overlap_sharp, overlap_soft);

	// And what the knee still takes from its neighbours is less of each vertex.
	float taken_soft = 0.0f;
	foreach (share : soft.shared) taken_soft += share.mean * (float)share.vertices;
	float taken_sharp = 0.0f;
	foreach (share : sharp.shared) taken_sharp += share.mean * (float)share.vertices;
	test::@check(taken_sharp < taken_soft, "the knee takes %f of its neighbours' vertices sharpened, %f soft",
		taken_sharp, taken_soft);

	// Ownership is an argmax and a power is monotone, so nothing changed hands —
	// which is what makes the shrinking overlap a narrower band rather than a
	// different bind.
	foreach (usz i, stake : soft.stakes)
	{
		test::@check(sharp.stakes[i].owns == stake.owns,
			"%s owned %d vertices before the sharpening and %d after",
			stake.name, stake.owns, sharp.stakes[i].owns);
	}
}

// ---------------------------------------------------------------------------
// The binder's own rigid choices, kept rather than thrown away
//
// `rig::rigid_shells` decides which bone an unreachable piece must ride, and
// until `AppState.shell_riders` existed it made that decision inside the bind
// and dropped it on the way out. The checks below are about the app holding on
// to it — that a bind fills it, that a rig edit invalidates it, and that a
// refresh brings it back — since the decision itself is asserted next door in
// test/geodesic_test.c3.

// A subdivided quad, so the fixture below has enough vertices for the prop rule
// to have a proportion to measure against.
fn void add_quad(Vec3List* positions, UintList* indices, Vec3 a, Vec3 b, Vec3 c, Vec3 d, int steps)
{
	uint first = (uint)positions.len();
	int stride = steps + 1;

	for (int j = 0; j <= steps; j++)
	{
		float v = (float)j / (float)steps;
		Vec3 left = a + (d - a) * v;
		Vec3 right = b + (c - b) * v;
		for (int i = 0; i <= steps; i++)
		{
			positions.push(left + (right - left) * ((float)i / (float)steps));
		}
	}

	for (int j = 0; j < steps; j++)
	{
		for (int i = 0; i < steps; i++)
		{
			uint corner = first + (uint)(j * stride + i);
			indices.push(corner);
			indices.push(corner + (uint)stride);
			indices.push(corner + 1);
			indices.push(corner + 1);
			indices.push(corner + (uint)stride);
			indices.push(corner + (uint)stride + 1);
		}
	}
}

// A closed axis-aligned box, six subdivided quads.
fn void add_box(Vec3List* positions, UintList* indices, Vec3 low, Vec3 high, int steps)
{
	Vec3 a = { low.x, low.y, low.z };
	Vec3 b = { high.x, low.y, low.z };
	Vec3 c = { high.x, high.y, low.z };
	Vec3 d = { low.x, high.y, low.z };
	Vec3 e = { low.x, low.y, high.z };
	Vec3 f = { high.x, low.y, high.z };
	Vec3 g = { high.x, high.y, high.z };
	Vec3 h = { low.x, high.y, high.z };

	add_quad(positions, indices, a, b, c, d, steps);
	add_quad(positions, indices, f, e, h, g, steps);
	add_quad(positions, indices, e, f, b, a, steps);
	add_quad(positions, indices, d, c, g, h, steps);
	add_quad(positions, indices, e, a, d, h, steps);
	add_quad(positions, indices, b, f, g, c, steps);
}

<*
 A tall body with a small box floating clear of it: the sword case, and the same
 measurements `body_with_prop` in test/geodesic_test.c3 is built to — the prop
 is clear of the body by several cells, small enough to pass the prop rule's
 size bar, and long enough to lie along two bones so that which one carries it
 is a question rather than a coincidence.

 Writes the number of body vertices to `body_vertices`; everything from there on
 is the prop. The caller frees the mesh.
*>
fn rig::TriMesh body_and_prop(usz* body_vertices)
{
	Vec3List positions;
	UintList indices;
	positions.init(mem);
	indices.init(mem);
	defer
	{
		positions.free();
		indices.free();
	}

	add_box(&positions, &indices, { -0.15, -0.5, -0.15 }, { 0.15, 0.5, 0.15 }, 6);
	*body_vertices = (usz)positions.len();
	add_box(&positions, &indices, { 0.25, -0.05, -0.05 }, { 0.35, 0.50, 0.05 }, 1);

	return { .positions = positions.to_array(mem), .indices = indices.to_array(mem) };
}

<*
 A three-dot spine with the prop hanging beside it, bound through the app.

 The mesh is freed after the state, because the picker's BVH points into it —
 the defers below run in reverse, which is what puts them in that order.
*>
fn crig::AppState propped(rig::TriMesh mesh)
{
	crig::AppState app = crig::new_app(mesh);
	uint hips = app.doc.add_dot({ 0, -0.3, 0 }, "hips");
	uint spine = app.doc.add_dot({ 0, 0, 0 }, "spine");
	uint chest = app.doc.add_dot({ 0, 0.3, 0 }, "chest");
	app.doc.connect(hips, spine);
	app.doc.connect(spine, chest);
	return app;
}

<*
 A rig edit takes the riders away, and a refresh brings them back.

 The indices are positions in a breadth-first joint order, so an edit that
 renumbers the joints leaves every one of them naming a real bone that is not
 the one the binder chose. Nothing is allowed to read them across that, which is
 what `riders_stale` is for — and what a Shells pane's "…" column was.
*>
fn void a_rig_edit_makes_the_riders_stale() @test
{
	usz body_vertices;
	rig::TriMesh mesh = body_and_prop(&body_vertices);
	defer mesh.free(mem);

	crig::AppState app = propped(mesh);
	defer app.free();

	if (app.shells.count != 2)
	{
		test::@check(false, "SKIPPED — the fixture is %d shells, not two", app.shells.count);
		return;
	}
	int prop = app.shells.of[body_vertices];

	crig::RigView? opened = app.open_rig(mem);
	if (catch opened)
	{
		test::@check(false, "the three-dot chain produced no skeleton");
		return;
	}
	crig::RigView view = opened;
	defer view.free(mem);

	app.base_bind_for(&view);
	int before = app.shell_rider((usz)prop);
	test::@check(before >= 0, "the fixture's prop rides nothing, so there is nothing to invalidate");

	uint generation = app.rig_generation;
	app.mark_rig_stale();

	test::@check(app.riders_stale, "a rig edit left the riders looking fresh");
	test::@check(app.rig_generation != generation, "the generation did not move, so no debounce would restart");
	test::@check(app.shell_rider((usz)prop) < 0,
		"a stale rider still answers with joint %d", app.shell_rider((usz)prop));

	// The debounce's own door, and the one the pane goes through.
	app.refresh_shell_riders();
	test::@check(!app.riders_stale, "the refresh left them stale");
	test::@check(app.shell_rider((usz)prop) == before,
		"the refreshed rider is joint %d where the bind said %d", app.shell_rider((usz)prop), before);
}

// ---------------------------------------------------------------------------
// The pin layer
//
// The one layer that states a weight rather than correcting one, so what these
// assert is arithmetic with an exact answer: a share of 1 has to reproduce the
// row `rigid_shells` writes, bit for bit, or a region drawn by hand and a piece
// frozen by the binder would deform differently while claiming to say the same
// thing.

<*
 The primitive stores, updates, removes and refuses.
*>
fn void a_pin_is_stored_updated_and_removed() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");

	test::@check(app.doc.pin_of(0, hips) == 0.0f, "an absent pin reads as something other than nothing");

	test::@check(app.doc.set_pin(0, hips, 0.5f) && app.doc.pins.len() == 1, "one pin stored");
	test::@check(app.doc.pin_of(0, hips) == 0.5f, "and reads back as itself");
	test::@check(!app.doc.set_pin(0, hips, 0.5f), "setting the same share again changes nothing");

	test::@check(app.doc.set_pin(0, hips, 1.0f) && app.doc.pin_of(0, hips) == 1.0f, "the share moved");
	test::@check(app.doc.pins.len() == 1, "and did not store a second entry for the same pair");

	// Out of range is clamped rather than refused: a share is a fraction of one
	// vertex and 1.4 has no reading other than "all of it".
	test::@check(app.doc.set_pin(1, hips, 1.4f) && app.doc.pin_of(1, hips) == 1.0f, "a share above one is clamped");
	test::@check(!app.doc.set_pin(2, hips, -1.0f), "a negative share is a removal of nothing");

	test::@check(app.doc.set_pin(0, hips, 0.0f) && app.doc.pins.len() == 1, "zero removes the entry");
	test::@check(app.doc.pin_of(0, hips) == 0.0f, "and it reads as absent again");
	test::@check(!app.doc.set_pin(0, hips, 0.0f), "removing an absent pin is not a change");

	// A dot that is not in the rig, and the null id.
	test::@check(!app.doc.set_pin(0, 9999, 1.0f), "a pin was made to a dot that does not exist");
	test::@check(!app.doc.set_pin(0, 0, 1.0f), "a pin was made to the null dot");
}

<*
 Only held joints' stored weights reach the bind: an entry left in the document
 for a joint on the automatic weights says nothing, and the binder's column
 stands.
*>
fn void only_held_joints_columns_reach_the_bind() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	uint foot = helpers::dot_named(&app, "foot");

	app.doc.set_pin(0, hips, 0.5f);
	app.doc.set_pin(1, hips, 0.5f);
	app.doc.set_pin(0, foot, 0.25f);
	app.doc.set_held(hips, true);

	crig::RigView? opened = app.open_rig(mem);
	if (catch opened)
	{
		test::@check(false, "the fixture produced no skeleton");
		return;
	}
	crig::RigView view = opened;
	defer view.free(mem);

	test::eq((usz)view.pins.len, (usz)2);
	foreach (pin : view.pins) test::@check(pin.joint == (usz)view.joint_of(hips), "an unheld joint's entry reached the bind");
	test::@check(weight_of(&app, 2, hips) == 0.0f, "a held joint kept a weight where it stores none");
	float[] automatic = app.weights(mem, &view, AUTOMATIC);
	defer alloc::free(mem, automatic);
	test::@check(weight_of(&app, 0, foot) == automatic[(usz)view.joint_of(foot)], "the unheld foot did not keep its automatic weight");
}

<*
 A region of thousands of vertices is one entry on the ledger, and undo puts
 back exactly what was under it.

 The bulk path's whole reason. `set_pin` is a scan of the layer, so a commit or
 a replay that went through it once per vertex would be quadratic in the region
 — and the lasso's ordinary gesture is tens of thousands of vertices.
*>
fn void a_large_region_is_one_step_and_undoes_exactly() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	uint foot = helpers::dot_named(&app, "foot");

	const usz REGION = 4000;

	// Something already underneath, so the undo has a value to come back to
	// rather than only an absence.
	crig::VertexPin[] under = alloc::new_array(mem, crig::VertexPin, REGION / 2);
	defer alloc::free(mem, under);
	for (usz v = 0; v < REGION / 2; v++)
	{
		under[v] = { .vertex = (uint)v, .dot_id = hips, .share = 0.25f };
	}
	test::eq(app.pin_dabs(under), REGION / 2);

	sz edits_before = app.undo_stack.edits.len();

	crig::VertexPin[] region = alloc::new_array(mem, crig::VertexPin, REGION);
	defer alloc::free(mem, region);
	for (usz v = 0; v < REGION; v++)
	{
		region[v] = { .vertex = (uint)v, .dot_id = hips, .share = 1.0f };
	}

	test::eq(app.pin_dabs(region), REGION);
	test::eq(app.undo_stack.edits.len(), edits_before + 1);

	test::@check(app.undo(), "the region is one step on the ledger");

	usz wrong = 0;
	for (usz v = 0; v < REGION; v++)
	{
		float want = v < REGION / 2 ? 0.25f : 0.0f;
		if (app.doc.pin_of((uint)v, hips) != want) wrong++;
	}
	test::eq(wrong, (usz)0);
	test::eq(app.doc.pins.len(), (sz)(REGION / 2));

	test::@check(app.redo(), "and it redoes as one step");
	test::@check(app.doc.pin_of(0, hips) == 1.0f && app.doc.pin_of((uint)(REGION - 1), hips) == 1.0f,
		"the redo did not put every share back");
	test::eq(app.doc.pins.len(), (sz)REGION);

	// A batch that asks for what is already there records nothing at all, which
	// is what keeps a second lasso over the same region off the ledger.
	sz settled = app.undo_stack.edits.len();
	test::eq(app.pin_dabs(region), (usz)0);
	test::eq(app.undo_stack.edits.len(), settled);

	// And one that removes: the layer empties and comes back whole.
	crig::VertexPin[] lift = alloc::new_array(mem, crig::VertexPin, REGION);
	defer alloc::free(mem, lift);
	for (usz v = 0; v < REGION; v++)
	{
		lift[v] = { .vertex = (uint)v, .dot_id = hips, .share = 0.0f };
	}
	test::eq(app.pin_dabs(lift), REGION);
	test::eq(app.doc.pins.len(), (sz)0);

	test::@check(app.undo() && app.doc.pins.len() == (sz)REGION, "undoing the removal left %d pins", app.doc.pins.len());
	test::@check(app.doc.pin_of(7, hips) == 1.0f, "and the shares came back wrong");

	// Unrelated to any of it, so the compaction pass is proven to leave the rest
	// of the layer alone.
	test::@check(app.doc.pin_of(0, foot) == 0.0f, "a rival dot picked up a pin from nowhere");
}

<*
 Setting a region on one dot leaves every other dot's weight there alone: two
 dots over one vertex blend, which is what "it may not change any other joint"
 means.

 *Re-introduce:* clear the rivals' weights on a re-pinned region, as the lasso
 did, and the first dot loses its hold.
*>
fn void setting_a_region_on_one_dot_leaves_another_alone() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");
	uint foot = helpers::dot_named(&app, "foot");

	uint[3] region = { 0, 1, 2 };
	app.set_weight_vertices(region[..], hips, 1.0f);
	float foot_had = weight_of(&app, 0, foot);

	app.set_weight_vertices(region[..], foot, 1.0f);
	test::@check(app.doc.pin_of(0, hips) == 1.0f, "the first dot lost its hold on a vertex given to another");
	test::@check(weight_of(&app, 0, foot) == 1.0f, "the second dot did not get the weight");

	test::@check(app.undo(), "the second region is one step");
	test::@check(app.doc.pin_of(0, hips) == 1.0f && weight_of(&app, 0, foot) == foot_had,
		"undo did not put the foot back as it was");

	app.redo();
	app.set_weight_vertices(region[..], hips, 0.5f);
	test::@check(app.doc.pin_of(0, hips) == 0.5f && app.doc.pin_of(0, foot) == 1.0f,
		"lowering one dot moved the other");
}

<*
 Letting every joint go is one step, and puts every stored weight back on undo.
*>
fn void letting_every_joint_go_is_one_step() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint hips = helpers::dot_named(&app, "hips");

	uint[2] region = { 0, 1 };
	app.set_weight_vertices(region[..], hips, 1.0f);
	sz stored = app.doc.pins.len();

	test::eq(app.release_all_recorded(), (usz)1);
	test::eq(app.doc.pins.len(), (sz)0);
	test::@check(!app.weights_held(hips), "letting go left the hips held");

	test::@check(app.undo() && app.doc.pins.len() == stored, "letting go is one step");
	test::@check(app.doc.pin_of(0, hips) == 1.0f && app.doc.pin_of(1, hips) == 1.0f && app.weights_held(hips),
		"and each weight came back as it was");

	test::@check(app.redo() && app.doc.pins.len() == 0, "letting go redoes");
	test::eq(app.release_all_recorded(), (usz)0);
	test::@check(!app.undo_stack.can_redo(), "letting go of nothing forked the timeline");
}

<*
 A pinned vertex owns its dot in the survey.

 The survey reads the bind through `AppState.weights`, pins included, or the
 numbers would report a bind nobody is looking at.
*>
fn void a_pinned_vertex_owns_its_dot_in_the_survey() @test
{
	crig::AppState app = chained();
	defer app.free();

	uint stray = helpers::dot_named(&app, "stray");

	crig::WeightSurvey before = app.survey_weights(mem)!!;
	usz had = 0;
	foreach (stake : before.stakes)
	{
		if (stake.dot == stray) had = stake.owns;
	}
	before.free(mem);

	// The whole cube, and every other dot off it, so the answer is unambiguous
	// whatever the binder thought.
	uint[8] whole = { 0, 1, 2, 3, 4, 5, 6, 7 };
	app.set_weight_vertices(whole[..], stray, 1.0f);
	foreach (dot : app.doc.dots.array_view()) if (dot.id != stray) app.set_weight_vertices(whole[..], dot.id, 0.0f);

	crig::WeightSurvey after = app.survey_weights(mem)!!;
	defer after.free(mem);

	usz now = 0;
	foreach (stake : after.stakes)
	{
		if (stake.dot != stray)
		{
			test::eq(stake.owns, (usz)0);
		}
		else
		{
			now = stake.owns;
		}
	}
	test::@check(had < (usz)cube_positions.len, "the fixture already gave the stray dot the whole mesh");
	test::eq(now, (usz)cube_positions.len);
}

<*
 A pinned vertex is never reported as stranded.

 The riders' fiat one step finer: the user has said which dot holds it, so how
 far the nearest bone happens to be has stopped being the question.
*>
fn void unclaimed_never_flags_a_pinned_vertex() @test
{
	float[3] nearest = { 0.0f, 100.0f, 100.0f };

	bool[] stray = crig::unclaimed_mask(mem, nearest[..], 3);
	defer alloc::free(mem, stray);
	test::@check(!stray[0] && stray[1] && stray[2], "the fixture does not strand what this is about");

	crig::PinColumn[1] pins = {{ .vertex = 1, .joint = 0, .share = 1.0f }};
	bool[] guarded = crig::unclaimed_mask(mem, nearest[..], 3, null, {}, pins[..]);
	defer alloc::free(mem, guarded);

	test::@check(!guarded[1], "a pinned vertex is still counted as stranded");
	test::@check(guarded[2], "the pin rescued a vertex nobody pinned");
}

<*
 A piece that rides a bone is never counted as stranded.

 The unclaimed count answers "where do I still need a dot", and a piece the
 binder pinned rigidly is not such a place. It cannot be told from the weight
 matrix alone, which is the whole reason `bind_geodesic` reports what it pinned:
 a piece bound rigidly holds weight 1 on one joint, and the distance that
 inverts out of a 1 is a vertex a whole model-unit from any bone — the exact
 reading the cut calls unreached. Without `riders` the count would report every
 prop in the file as work still to do, most loudly for the ones already dealt
 with.

 Two cubes rather than the one the rest of this file uses: the property needs a
 piece no bone reaches, and a single shell with the dots inside it has none.
*>
fn void unclaimed_never_flags_a_pinned_piece() @test
{
	// Quarter scale, and that is load-bearing rather than tidy. A rigidly bound
	// vertex holds weight exactly 1, which inverts to a distance of exactly one
	// model unit — so whether the count mistakes it for unreached mass depends on
	// how big the model is next to that 1. On anything under about a unit and a
	// half it does, which is most characters, and this fixture has to be one of
	// them or it would pass while the count was still lying.
	Vec3[16] positions;
	uint[72] indices;
	foreach (i, position : cube_positions)
	{
		positions[i] = position * 0.25f;
		positions[i + 8] = position * 0.25f + (Vec3) { 1.5, 0, 0 };
	}
	foreach (i, index : cube_indices)
	{
		indices[i] = index;
		indices[i + 36] = index + 8;
	}

	rig::TriMesh pair      = { .positions = positions[..], .indices = indices[..] };
	rig::MeshVoxels voxels = rig::build_voxels(mem, pair);
	defer voxels.free(mem);
	rig::MeshShells shells = rig::build_shells(mem, pair);
	defer shells.free(mem);

	Vec3[1] joints = { { 0, 0, 0 } };
	int[1] parents = { -1 };

	if (shells.count != 2)
	{
		test::@check(false, "SKIPPED — the two cubes did not come out as two shells");
		return;
	}

	// Loose first: nothing is attached, so the far cube is judged on its distance
	// and the count has to see it. Without this half the second one proves
	// nothing — a mask that flagged no vertex at all would pass it.
	usz flagged = count_stray(pair, &voxels, &shells, joints[..], parents[..], {});
	test::@check(flagged == 8, "the far cube is stranded while no bone reaches it, got %d of 8", flagged);

	// Pinned to the only joint there is, which is the answer a piece-sized pin
	// gives. The binder writes that into `riders`, and the mask reads it.
	int[2] attachments = { -1, 0 };
	usz still_flagged  = count_stray(pair, &voxels, &shells, joints[..], parents[..], attachments[..]);
	test::@check(still_flagged == 0, "the far cube is still stranded once it rides a joint, %d of 8", still_flagged);
}

<*
 How many of the second cube's eight vertices `unclaimed_mask` calls stranded,
 through the same bind the app makes.

 @param attachments : `One joint index per shell, -1 to decide automatically.`
*>
fn usz count_stray(
	rig::TriMesh geometry,
	rig::MeshVoxels* voxels,
	rig::MeshShells* shells,
	Vec3[] joints,
	int[] parents,
	int[] attachments) @local
{
	int[] riders = alloc::new_array(mem, int, (sz)shells.count);
	defer alloc::free(mem, riders);

	float[] nearest = alloc::new_array(mem, float, (sz)geometry.positions.len);
	defer alloc::free(mem, nearest);

	float[] dense = rig::bind_geodesic(
		mem, voxels, geometry.positions, joints, parents,
		shells, attachments, riders, {}, nearest);
	defer alloc::free(mem, dense);

	bool[] stray = crig::unclaimed_mask(mem, nearest, geometry.positions.len, shells, riders);
	defer alloc::free(mem, stray);

	usz flagged = 0;
	for (usz v = 8; v < 16; v++) if (stray[v]) flagged++;
	return flagged;
}

// ---------------------------------------------------------------------------
// The region test the lasso gathers with

<*
 A region takes what is inside its outline and nothing else, and a concave one
 excludes the bite taken out of it.

 The bite is the case the bounding box alone cannot answer, and the reason the
 gather runs the crossing test after the box rather than instead of it: a C drawn
 around a shoulder has its opening well inside its own box, and a tool that
 pinned the whole box would take the arm the user was drawing around.
*>
fn void a_region_holds_what_is_inside_its_outline() @test
{
	Vec2[4] square = { { 0, 0 }, { 10, 0 }, { 10, 10 }, { 0, 10 } };

	test::@check(crig::inside_polygon(square[..], { 5, 5 }), "the middle of a square is outside it");
	test::@check(!crig::inside_polygon(square[..], { 15, 5 }), "a point beside a square is inside it");
	test::@check(!crig::inside_polygon(square[..], { 5, -1 }), "a point above a square is inside it");

	// On the other side, where the ray crosses *both* edges: counting them rather
	// than merely finding one is the whole of the even-odd rule, and a test that
	// only ever produced one crossing would pass on a version that never counted.
	test::@check(!crig::inside_polygon(square[..], { -5, 5 }),
		"a point the ray reaches the square through twice reads as inside");

	// Two points and one are not a region, whatever they enclose.
	Vec2[2] line = { { 0, 0 }, { 10, 10 } };
	test::@check(!crig::inside_polygon(line[..], { 5, 5 }), "a line has an inside");

	// A C opening to the right: the notch spans x 4..10 at y 4..6.
	Vec2[8] c_shape = {
		{ 0, 0 }, { 10, 0 }, { 10, 4 }, { 4, 4 },
		{ 4, 6 }, { 10, 6 }, { 10, 10 }, { 0, 10 },
	};
	test::@check(crig::inside_polygon(c_shape[..], { 2, 5 }), "the back of the C is outside it");
	test::@check(crig::inside_polygon(c_shape[..], { 7, 2 }), "the top arm of the C is outside it");
	test::@check(crig::inside_polygon(c_shape[..], { 7, 8 }), "the bottom arm of the C is outside it");
	test::@check(!crig::inside_polygon(c_shape[..], { 7, 5 }),
		"the bite out of the C reads as inside — the box is deciding, not the shape");
}

// ---------------------------------------------------------------------------
// What a drawn region catches
//
// `lasso_vertices`' rule: the visible vertices inside the outline are seeds, and
// the region grows from them along the mesh's own edges into vertices that are
// themselves inside the outline. These fixtures are the cases that tell that rule
// apart from the two simpler ones it sits between — front faces only, which loses
// the back of whatever was drawn around, and plain x-ray, which takes whatever
// happens to be standing behind it.
//
// All of them are looked at head-on, so which vertex hides behind which is
// arithmetic rather than a guess, and the polygons are built from where the
// fixture actually lands rather than from pixel constants — the projection is the
// thing under test's input, not its subject.

// The pane the outlines below are drawn in. Any size does; this one is far enough
// from square that a polygon built for one axis cannot pass by accident on the
// other.
const Vec2 LASSO_VIEWPORT = { 800, 600 };

// Head-on down -z, which is what makes the far side of a fixture the far side.
fn crig::OrbitCamera head_on(Vec3 target, float distance)
{
	return {
		.target = target,
		.distance = distance,
		.yaw = 0.0f,
		.pitch = 0.0f,
		.fov = 45.0f,
		.near_plane = 0.05f,
		.far_plane = 200.0f,
	};
}

<*
 A rectangle around wherever these points land, grown by a margin.

 The outline every check below draws. Built from the projection rather than
 written out in pixels so the fixtures stay readable as geometry: what a test
 means is "around that part of the model", and a constant would have to be
 recomputed by hand the moment a camera moved.

 @require points.len > 0 : `A frame around nothing has no edges.`
*>
fn Vec2[4] frame_around(Matrix4f view_projection, Vec3[] points, float margin)
{
	Vec2 low = crig::project(view_projection, points[0], LASSO_VIEWPORT)!!;
	Vec2 high = low;

	foreach (point : points)
	{
		Vec2 where = crig::project(view_projection, point, LASSO_VIEWPORT)!!;
		if (where.x < low.x) low.x = where.x;
		if (where.y < low.y) low.y = where.y;
		if (where.x > high.x) high.x = where.x;
		if (where.y > high.y) high.y = where.y;
	}

	return {
		{ low.x - margin, low.y - margin },
		{ high.x + margin, low.y - margin },
		{ high.x + margin, high.y + margin },
		{ low.x - margin, high.y + margin },
	};
}

// How many of these positions the picker says are behind something. The guard the
// checks below open with: a fixture whose far half turns out to be in plain sight
// would pass under any rule at all.
fn usz hidden_count(crig::AppState* app, Vec3[] positions)
{
	Vec3 eye = app.camera.eye();
	usz unseen = 0;
	foreach (position : positions)
	{
		if (app.picker.hidden_surface(eye, position)) unseen++;
	}
	return unseen;
}

// Whether a gather caught this vertex.
fn bool caught_by(uint[] caught, uint vertex) @local
{
	foreach (v : caught)
	{
		if (v == vertex) return true;
	}
	return false;
}

<*
 A region drawn around a whole silhouette takes the far side of it too.

 The defect this rule exists for, at its smallest: a leg lassoed from the front,
 with the back of that same leg left holding the bone it had and nothing but the
 falloff view to say so. Every back corner here is hidden behind a front one and
 joined to it around the silhouette without leaving the outline, so every one of
 them is in the region.
*>
fn void a_region_takes_the_far_side_of_what_it_encircles() @test
{
	crig::AppState app = crig::new_app({ .positions = cube_positions[..], .indices = cube_indices[..] });
	defer app.free();

	app.camera = head_on({ 0, 0, 0 }, 6.0f);
	Matrix4f vp = app.camera.view_projection(LASSO_VIEWPORT.x / LASSO_VIEWPORT.y);

	// Half the cube is genuinely out of sight, which is the half a front-faces
	// pass would drop and this one has to find.
	test::eq(hidden_count(&app, cube_positions[..]), (usz)4);

	Vec2[4] shape = frame_around(vp, cube_positions[..], 12.0f);

	uint[8] caught;
	usz found = app.lasso_vertices(caught[..], vp, LASSO_VIEWPORT, app.camera.eye(), shape[..], false);

	test::eq(found, (usz)8);
	for (uint v = 0; v < 8; v++)
	{
		test::@check(caught_by(caught[:found], v), "corner %d of the cube was left out of the region", v);
	}
}

// Two boxes, the near one much the bigger and directly in front of the other:
// judged on the screen alone the far box is inside whatever is drawn around the
// near one, and there is not a triangle joining them.
Vec3[8] near_box_positions = {
	{ -1, -1, -1 }, { 1, -1, -1 }, { 1, 1, -1 }, { -1, 1, -1 },
	{ -1, -1, 1 }, { 1, -1, 1 }, { 1, 1, 1 }, { -1, 1, 1 },
};

Vec3[8] far_box_positions = {
	{ -0.4, -0.4, -5.4 }, { 0.4, -0.4, -5.4 }, { 0.4, 0.4, -5.4 }, { -0.4, 0.4, -5.4 },
	{ -0.4, -0.4, -4.6 }, { 0.4, -0.4, -4.6 }, { 0.4, 0.4, -4.6 }, { -0.4, 0.4, -4.6 },
};

// Both boxes in one mesh, the far one's corners numbered 8 to 15 and its
// triangles the cube's own, shifted along.
fn crig::AppState two_boxes(Vec3[16]* positions, uint[72]* indices)
{
	for (usz i = 0; i < 8; i++)
	{
		(*positions)[i] = near_box_positions[i];
		(*positions)[8 + i] = far_box_positions[i];
	}
	for (usz i = 0; i < 36; i++)
	{
		(*indices)[i] = cube_indices[i];
		(*indices)[36 + i] = cube_indices[i] + 8;
	}

	crig::AppState app = crig::new_app({ .positions = (*positions)[..], .indices = (*indices)[..] });
	app.camera = head_on({ 0, 0, 0 }, 6.0f);
	return app;
}

<*
 A region drawn around the near piece does not take the piece hiding behind it.

 The half of the rule that keeps it from being x-ray with extra steps. Every
 corner of the far box is inside the outline — it is smaller and further away, so
 it projects well within the near box's silhouette — and every one of them is out
 of sight behind it. What decides them is that no edge of the mesh leads there.
*>
fn void a_region_leaves_the_piece_hiding_behind_it() @test
{
	Vec3[16] positions;
	uint[72] indices;

	crig::AppState app = two_boxes(&positions, &indices);
	defer app.free();

	Matrix4f vp = app.camera.view_projection(LASSO_VIEWPORT.x / LASSO_VIEWPORT.y);

	// The far box is hidden outright, and so is the near box's own back.
	test::eq(hidden_count(&app, far_box_positions[..]), (usz)8);
	test::eq(hidden_count(&app, near_box_positions[..]), (usz)4);

	Vec2[4] shape = frame_around(vp, near_box_positions[..], 12.0f);

	// And the far box is inside the outline, so nothing but the walk is excluding
	// it — a fixture where it fell outside would pass on any rule whatever.
	foreach (position : far_box_positions)
	{
		Vec2 where = crig::project(vp, position, LASSO_VIEWPORT)!!;
		test::@check(crig::inside_polygon(shape[..], where),
			"the far box projects outside the outline, so this fixture proves nothing");
	}

	uint[16] caught;
	usz found = app.lasso_vertices(caught[..], vp, LASSO_VIEWPORT, app.camera.eye(), shape[..], false);

	test::eq(found, (usz)8);
	foreach (v : caught[:found])
	{
		test::@check(v < 8, "vertex %d of the far box joined a region drawn around the near one", v);
	}
}

// Two walls facing the camera, one behind the other, joined only along the floor
// between them: 0..3 is the near tower, 4..7 the far one, 8..11 the floor's own
// corners. The only path from one tower to the other runs down through the floor,
// which is below both of them on screen.
Vec3[12] tower_positions = {
	{ -0.5, 1, 1 }, { 0.5, 1, 1 }, { 0.5, 3, 1 }, { -0.5, 3, 1 },
	{ -0.5, 1, -1 }, { 0.5, 1, -1 }, { 0.5, 3, -1 }, { -0.5, 3, -1 },
	{ -0.5, 0, 1 }, { 0.5, 0, 1 }, { -0.5, 0, -1 }, { 0.5, 0, -1 },
};

uint[30] tower_indices = {
	0, 1, 2, 0, 2, 3,       // the near tower
	4, 5, 6, 4, 6, 7,       // the far one
	8, 9, 1, 8, 1, 0,       // near tower down to the floor
	10, 11, 5, 10, 5, 4,    // far tower down to the floor
	8, 9, 11, 8, 11, 10,    // and the floor between them
};

fn crig::AppState two_towers()
{
	crig::AppState app = crig::new_app({ .positions = tower_positions[..], .indices = tower_indices[..] });
	app.camera = head_on({ 0, 2, 0 }, 8.0f);
	return app;
}

<*
 One mesh, and the far half of it is still left alone when the way to it leaves
 the outline.

 The case that separates the walk from plain x-ray, and the one that dies first if
 anyone ever "simplifies" the seeding. Both towers are the same body — there is a
 floor joining them — and the far tower is inside the outline drawn tightly around
 the near one. It stays out because the only edges leading to it run down through
 that floor, and the floor is below the outline.
*>
fn void a_region_stops_where_the_mesh_leaves_the_outline() @test
{
	crig::AppState app = two_towers();
	defer app.free();

	Matrix4f vp = app.camera.view_projection(LASSO_VIEWPORT.x / LASSO_VIEWPORT.y);

	// The far tower is behind the near one, and the near one is in plain sight.
	test::eq(hidden_count(&app, tower_positions[4:4]), (usz)4);
	test::eq(hidden_count(&app, tower_positions[:4]), (usz)0);

	Vec2[4] shape = frame_around(vp, tower_positions[:4], 12.0f);

	// The far tower is inside the outline and the floor is not, which is the whole
	// arrangement: without the first this proves nothing, and without the second
	// there would be a way through.
	for (usz v = 4; v < 12; v++)
	{
		Vec2 where = crig::project(vp, tower_positions[v], LASSO_VIEWPORT)!!;
		bool inside = crig::inside_polygon(shape[..], where);
		test::@check(inside == (v < 8),
			"vertex %d is %s the outline, which is not the fixture this check needs", v,
			inside ? "inside" : "outside");
	}

	uint[12] caught;
	usz found = app.lasso_vertices(caught[..], vp, LASSO_VIEWPORT, app.camera.eye(), shape[..], false);

	test::eq(found, (usz)4);
	foreach (v : caught[:found])
	{
		test::@check(v < 4, "vertex %d was reached through a floor the outline does not contain", v);
	}
}

<*
 Alt takes everything inside the outline, joined or not, seen or not — and
 nothing outside it.

 The deliberate override, and the reason the default can afford to be careful. It
 is the polygon alone: the far box joins the region here, and so does a tower the
 walk refused, but the floor under those towers is still outside the outline and
 still out of the region. X-ray reaches through the model, not around the gesture.
*>
fn void the_xray_lasso_takes_everything_inside_the_outline() @test
{
	Vec3[16] positions;
	uint[72] indices;

	crig::AppState boxes = two_boxes(&positions, &indices);
	defer boxes.free();

	Matrix4f box_vp = boxes.camera.view_projection(LASSO_VIEWPORT.x / LASSO_VIEWPORT.y);
	Vec2[4] box_shape = frame_around(box_vp, near_box_positions[..], 12.0f);

	uint[16] boxed;
	usz found = boxes.lasso_vertices(boxed[..], box_vp, LASSO_VIEWPORT, boxes.camera.eye(), box_shape[..], true);
	test::eq(found, (usz)16);

	crig::AppState towers = two_towers();
	defer towers.free();

	Matrix4f tower_vp = towers.camera.view_projection(LASSO_VIEWPORT.x / LASSO_VIEWPORT.y);
	Vec2[4] tower_shape = frame_around(tower_vp, tower_positions[:4], 12.0f);

	uint[12] reached;
	usz through = towers.lasso_vertices(reached[..], tower_vp, LASSO_VIEWPORT, towers.camera.eye(),
		tower_shape[..], true);

	test::eq(through, (usz)8);
	foreach (v : reached[:through])
	{
		test::@check(v < 8, "x-ray took the floor, which was never inside the outline");
	}
}

<*
 A mesh with no edges to walk still gathers, and gathers what can be seen.

 The fallback, on the one mesh that can reach it: adjacency is unusable only when
 there is not a triangle anywhere, and a mesh with no triangles has no surface to
 hide behind either — so what "visible only" comes to here is everything inside
 the outline. What is being checked is that the path is taken at all rather than
 walking a CSR with no rows in it.
*>
fn void a_region_over_a_point_cloud_gathers_what_it_can_see() @test
{
	crig::AppState app = crig::new_app({ .positions = cube_positions[..] });
	defer app.free();

	app.camera = head_on({ 0, 0, 0 }, 6.0f);
	Matrix4f vp = app.camera.view_projection(LASSO_VIEWPORT.x / LASSO_VIEWPORT.y);

	test::@check(!app.adjacency_for().usable(), "a point cloud has neighbourhoods to walk");

	Vec2[4] shape = frame_around(vp, cube_positions[..], 12.0f);

	uint[8] caught;
	usz found = app.lasso_vertices(caught[..], vp, LASSO_VIEWPORT, app.camera.eye(), shape[..], false);
	test::eq(found, (usz)8);
}

// ---------------------------------------------------------------------------
// Mesh adjacency
//
// The one structure crig builds along the edges rather than through the volume,
// and the whole reason it is not simply the index buffer read back is the weld:
// a glTF exporter splits a vertex at every seam, and a neighbourhood that
// stopped at one would leave a smooth pass showing where the model was
// unwrapped.

// Two quads side by side whose middle edge is duplicated: 2 and 4 sit on the
// same point, as do 3 and 5, and no triangle references both copies. Judged on
// the indices alone this is two pieces that never touch.
Vec3[8] seam_positions = {
	{ 0, 0, 0 }, { 0, 1, 0 },
	{ 1, 0, 0 }, { 1, 1, 0 },
	{ 1, 0, 0 }, { 1, 1, 0 },
	{ 2, 0, 0 }, { 2, 1, 0 },
};

uint[12] seam_indices = {
	0, 2, 3, 0, 3, 1,
	4, 6, 7, 4, 7, 5,
};

// A triangle with two corners on one point. Welded they are one, so the side
// between them is a point rather than a link — and a link from a weld to itself
// would put a vertex into its own average.
Vec3[3] pinched_positions = { { 0, 0, 0 }, { 0, 0, 0 }, { 1, 0, 0 } };
uint[3] pinched_indices = { 0, 1, 2 };

// Whether a weld id is in a neighbour list, for the set claims below.
fn bool lists(uint[] neighbours, uint want) @local
{
	foreach (id : neighbours)
	{
		if (id == want) return true;
	}
	return false;
}

<*
 Neighbourhoods cross a duplicated seam, and the CSR they arrive in is
 well-formed.

 The claim smoothing rests on. Without the weld the two quads here are separate
 neighbourhoods and a Laplacian pass over the boundary between them would stop
 dead at the seam, leaving a ridge exactly where the model happened to be
 unwrapped — which is the defect this exists to prevent and is invisible on any
 mesh that was never split.
*>
fn void a_duplicated_seam_does_not_break_a_neighbourhood() @test
{
	rig::TriMesh mesh = { .positions = seam_positions[..], .indices = seam_indices[..] };

	rig::MeshAdjacency around = rig::build_adjacency(mem, mesh);
	defer around.free(mem);

	test::@check(around.usable(), "a two-quad strip has no neighbourhoods at all");
	test::eq(around.vertices(), (usz)8);

	// Six distinct points from eight vertices: the weld found both copies.
	test::eq(around.classes(), (usz)6);
	test::@check(around.class_of[2] == around.class_of[4] && around.class_of[3] == around.class_of[5],
		"the coincident copies were left in separate welds");

	// And the welded seam reaches both ways, which is the whole point.
	uint seam = around.class_of[2];
	test::@check(lists(around.around(seam), around.class_of[0]),
		"the seam does not reach the quad on its left");
	test::@check(lists(around.around(seam), around.class_of[6]),
		"the seam does not reach the quad on its right");

	// A welded copy is not a second entry to keep in step: both indices resolve to
	// one weld, so they read one list and cannot disagree about it.
	test::@check(around.around(around.class_of[2]).ptr == around.around(around.class_of[4]).ptr,
		"the two copies of the seam read different neighbour lists");

	test::eq((usz)around.offsets.len, around.classes() + 1);
	test::eq((usz)around.offsets[around.offsets.len - 1], (usz)around.neighbours.len);

	usz previous = 0;
	for (usz g = 0; g < around.offsets.len; g++)
	{
		test::@check((usz)around.offsets[g] >= previous,
			"the CSR runs backwards at row %d: %d after %d", g, around.offsets[g], previous);
		previous = (usz)around.offsets[g];
	}

	for (usz g = 0; g < around.classes(); g++)
	{
		test::@check(!lists(around.around(g), (uint)g), "weld %d is its own neighbour", g);

		// Symmetric, since a mean over a neighbourhood on one side has to be a mean
		// over the same edge on the other.
		foreach (n : around.around(g))
		{
			test::@check(lists(around.around((usz)n), (uint)g),
				"weld %d lists %d but not the other way round", g, n);
		}
	}
}

<*
 A triangle side whose ends weld together contributes no link.

 The degenerate case the seam fixture cannot reach: without the guard the pinched
 corner would list its own weld, and a Laplacian pass would then average a point
 partly with itself — a smoothing that quietly does less at exactly the vertices
 a modelling accident produced.
*>
fn void a_pinched_triangle_is_nobodys_own_neighbour() @test
{
	rig::TriMesh mesh = { .positions = pinched_positions[..], .indices = pinched_indices[..] };

	rig::MeshAdjacency around = rig::build_adjacency(mem, mesh);
	defer around.free(mem);

	test::eq(around.classes(), (usz)2);
	test::@check(around.class_of[0] == around.class_of[1], "the pinched corners are two welds");

	uint corner = around.class_of[0];
	test::eq((usz)around.around(corner).len, (usz)1);
	test::@check(!lists(around.around(corner), corner), "the pinched corner is its own neighbour");
	test::@check(lists(around.around(corner), around.class_of[2]), "and it does not reach the third corner");
}

// A mesh with nothing to walk comes back empty rather than refused, the rule
// every structure built off the geometry follows.
fn void a_mesh_with_no_triangles_has_no_neighbourhoods() @test
{
	rig::MeshAdjacency nothing = rig::build_adjacency(mem, {});
	defer nothing.free(mem);
	test::@check(!nothing.usable(), "an empty mesh reports neighbourhoods");
	test::eq(nothing.vertices(), (usz)0);

	rig::TriMesh cloud = { .positions = pinched_positions[..] };
	rig::MeshAdjacency loose = rig::build_adjacency(mem, cloud);
	defer loose.free(mem);
	test::@check(!loose.usable(), "a point cloud reports neighbourhoods");
	test::eq(loose.vertices(), (usz)3);
	test::eq((usz)loose.offsets[loose.offsets.len - 1], (usz)0);
}

// Built on demand and not before: nothing on the binder's path wants it, so a
// session that never asks never pays for the sort.
fn void the_adjacency_is_built_when_it_is_asked_for() @test
{
	crig::AppState app = chained();
	defer app.free();

	test::eq(app.adjacency.vertices(), (usz)0);

	rig::MeshAdjacency* around = app.adjacency_for();
	test::eq(around.vertices(), (usz)cube_positions.len);
	test::@check(around.usable(), "the cube came back with no neighbourhoods");

	// Kept rather than rebuilt on the next ask, which is what the length check
	// buys. Marked in place to prove it: two builds of one mesh are equal down to
	// the byte, and an array freed and taken again is frequently the same array.
	app.adjacency.class_of[0] = 4242;
	test::eq((usz)app.adjacency_for().class_of[0], (usz)4242);

	// A different body under the same rig gets its own: the welds are keyed to
	// vertices this mesh does not have.
	rig::TriMesh other = strip_mesh(6);
	app.replace_geometry(other);
	test::eq(app.adjacency_for().vertices(), (usz)other.positions.len);
	test::@check(app.adjacency.class_of[0] != 4242, "the mark survived the mesh being replaced");
}

// Vertex `v`'s row stated outright: `dot` at `weight`, `other` at the rest of
// one, and every other dot off it.
fn void state_row(crig::AppState* app, uint v, uint dot, float weight, uint other = 0)
{
	uint[1] one = { v };
	foreach (each : app.doc.dots.array_view())
	{
		float want = each.id == dot ? weight : each.id == other ? 1.0f - weight : 0.0f;
		app.set_weight_vertices(one[..], each.id, want);
	}
}

<*
 A flat strip of quads running along x: two rows of `columns` points, two
 triangles per quad between them. The caller frees the mesh with
 `TriMesh.free` once the AppState over it is gone.
*>
fn rig::TriMesh strip_mesh(usz columns)
{
	usz quads = columns - 1;
	rig::TriMesh mesh = {
		.positions = alloc::new_array(mem, Vec3, (sz)(columns * 2)),
		.indices = alloc::new_array(mem, uint, (sz)(quads * 6)),
	};

	for (usz i = 0; i < columns; i++)
	{
		float x = (float)i / (float)(columns - 1);
		mesh.positions[i * 2] = { x, 0.0f, 0.0f };
		mesh.positions[i * 2 + 1] = { x, 0.4f, 0.0f };
	}
	for (usz q = 0; q < quads; q++)
	{
		uint a = (uint)(q * 2);
		mesh.indices[q * 6] = a;
		mesh.indices[q * 6 + 1] = a + 1;
		mesh.indices[q * 6 + 2] = a + 3;
		mesh.indices[q * 6 + 3] = a;
		mesh.indices[q * 6 + 4] = a + 3;
		mesh.indices[q * 6 + 5] = a + 2;
	}
	return mesh;
}

// A square grid of `side` × `side` vertices facing +Z, centred on `centre`.
fn void grid_into(List{Vec3}* positions, List{uint}* indices, Vec3 centre, float size, uint side)
{
	uint first = (uint)positions.len();
	for (uint row = 0; row < side; row++)
	{
		for (uint col = 0; col < side; col++)
		{
			float u = (float)col / (float)(side - 1) - 0.5f;
			float w = (float)row / (float)(side - 1) - 0.5f;
			positions.push(centre + (Vec3){ u * size, w * size, 0.0f });
		}
	}
	for (uint row = 0; row + 1 < side; row++)
	{
		for (uint col = 0; col + 1 < side; col++)
		{
			uint a = first + row * side + col;
			indices.push(a); indices.push(a + 1); indices.push(a + side);
			indices.push(a + 1); indices.push(a + side + 1); indices.push(a + side);
		}
	}
}

<*
 A brush circle over a hand held in front of the chest paints the hand, not the
 chest showing round it: only the surface under the cursor is taken.
*>
fn void the_brush_paints_only_the_surface_under_it() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	grid_into(&positions, &indices, { 0, 0, 0 }, 2.0f, 21);   // the chest
	usz chest = (usz)positions.len();
	grid_into(&positions, &indices, { 0, 0, 1 }, 0.3f, 7);    // the hand, in front of it

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	app.camera.target = { 0, 0, 0 };
	app.camera.distance = 4.0f;
	app.camera.yaw = 0.0f;
	app.camera.pitch = 0.0f;

	Vec2 viewport = { 800, 600 };
	Matrix4f vp = app.camera.view_projection(viewport.x / viewport.y);
	Vec3 eye = app.camera.eye();
	usz count = app.geometry.positions.len;
	uint[] under = alloc::new_array(mem, uint, (sz)count);
	defer alloc::free(mem, under);
	float[] strength = alloc::new_array(mem, float, (sz)count);
	defer alloc::free(mem, strength);

	// Wide enough to take the chest all round the hand.
	Vec2 hand = crig::project(vp, { 0, 0, 1 }, viewport)!!;
	usz hit = app.brush_vertices(under, strength, vp, viewport, eye, hand, 150.0f);
	usz on_hand = 0;
	usz on_chest = 0;
	for (usz i = 0; i < hit; i++)
	{
		if ((usz)under[i] >= chest) { on_hand++; } else { on_chest++; }
	}
	test::@check(on_hand > 0, "the circle over the hand took none of it");
	test::eq(on_chest, (usz)0);

	// Over the chest, clear of the hand, it is the chest that is painted.
	Vec2 side = crig::project(vp, { 0.7f, 0, 0 }, viewport)!!;
	hit = app.brush_vertices(under, strength, vp, viewport, eye, side, 40.0f);
	on_hand = 0;
	on_chest = 0;
	for (usz i = 0; i < hit; i++)
	{
		if ((usz)under[i] >= chest) { on_hand++; } else { on_chest++; }
	}
	test::@check(on_chest > 0, "the circle over the chest took none of it");
	test::eq(on_hand, (usz)0);
}

<*
 With X-ray the same circle over the hand takes the chest behind it, and a wall
 far behind that: every vertex under the brush, hidden or not, however deep.

 Re-introduce: run `mesh_hidden_surface` or `brush_surface` with `xray` set in
 `AppState.brush_vertices`.
*>
fn void the_xray_brush_takes_everything_under_the_circle() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	grid_into(&positions, &indices, { 0, 0, 0 }, 2.0f, 21);   // the chest
	usz chest = (usz)positions.len();
	grid_into(&positions, &indices, { 0, 0, 1 }, 0.3f, 7);    // the hand, in front of it
	usz hand_end = (usz)positions.len();
	grid_into(&positions, &indices, { 0, 0, -3 }, 2.0f, 11);  // the back, far behind the chest

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	app.camera.target = { 0, 0, 0 };
	app.camera.distance = 4.0f;
	app.camera.yaw = 0.0f;
	app.camera.pitch = 0.0f;

	Vec2 viewport = { 800, 600 };
	Matrix4f vp = app.camera.view_projection(viewport.x / viewport.y);
	Vec3 eye = app.camera.eye();
	usz count = app.geometry.positions.len;
	uint[] under = alloc::new_array(mem, uint, (sz)count);
	defer alloc::free(mem, under);
	float[] strength = alloc::new_array(mem, float, (sz)count);
	defer alloc::free(mem, strength);

	Vec2 hand = crig::project(vp, { 0, 0, 1 }, viewport)!!;
	usz hit = app.brush_vertices(under, strength, vp, viewport, eye, hand, 150.0f, xray: true);
	usz on_hand = 0;
	usz on_chest = 0;
	usz on_back = 0;
	for (usz i = 0; i < hit; i++)
	{
		usz v = (usz)under[i];
		if (v >= hand_end) { on_back++; } else if (v >= chest) { on_hand++; } else { on_chest++; }
	}
	test::eq(on_hand, hand_end - chest);
	test::@check(on_chest > 0, "the x-ray circle over the hand took none of the chest behind it");
	// Further behind than the front-only brush's depth allowance reaches.
	test::@check(on_back > 0, "the x-ray circle took nothing from the far back");

	// The chest right behind the hand, which the front-only brush cannot see.
	usz behind = 0;
	for (usz i = 0; i < hit; i++)
	{
		Vec3 at = app.geometry.positions[under[i]];
		if ((usz)under[i] < chest && math::abs(at.x) < 0.1f && math::abs(at.y) < 0.1f) behind++;
	}
	test::@check(behind > 0, "the chest hidden by the hand was not painted");
}

// Where `v` landed in a `brush_vertices` result, or -1.
fn float brush_hit(uint[] under, float[] strength, usz hit, uint v)
{
	for (usz i = 0; i < hit; i++)
	{
		if (under[i] == v) return strength[i];
	}
	return -1.0f;
}

<*
 A circle inside one big face, with no vertex under it, paints that face's
 corners: the nearest one all the way, the others by how near they are. Over a
 corner it paints that corner and leaves the far one alone.

 Re-introduce: drop the face pass from `AppState.brush_vertices`.
*>
fn void the_brush_paints_a_face_it_sits_inside() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	// Corners 0 (-1,-1), 1 (1,-1), 2 (-1,1), 3 (1,1); triangles 0-1-2 and 1-3-2.
	grid_into(&positions, &indices, { 0, 0, 0 }, 2.0f, 2);

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	app.camera.target = { 0, 0, 0 };
	app.camera.distance = 4.0f;
	app.camera.yaw = 0.0f;
	app.camera.pitch = 0.0f;

	Vec2 viewport = { 800, 600 };
	Matrix4f vp = app.camera.view_projection(viewport.x / viewport.y);
	Vec3 eye = app.camera.eye();
	uint[] under = alloc::new_array(mem, uint, 4);
	defer alloc::free(mem, under);
	float[] strength = alloc::new_array(mem, float, 4);
	defer alloc::free(mem, strength);

	// Inside 0-1-2, nearest corner 0 and nowhere near any corner on screen.
	Vec2 inside = crig::project(vp, { -0.5f, -0.6f, 0 }, viewport)!!;
	Vec2 corner = crig::project(vp, { -1, -1, 0 }, viewport)!!;
	test::@check((corner - inside).length() > 40.0f, "the fixture's circle reaches a corner");
	usz hit = app.brush_vertices(under, strength, vp, viewport, eye, inside, 10.0f);
	test::eq(hit, (usz)3);
	float near = brush_hit(under, strength, hit, 0);
	float far = brush_hit(under, strength, hit, 2);
	test::@check(math::abs(near - app.brush_strength) < 1.0e-4f, "the nearest corner took %f, not the full stroke", near);
	test::@check(far > 0.0f && far < near, "the far corner took %f beside the near one's %f", far, near);
	test::@check(brush_hit(under, strength, hit, 3) < 0.0f, "the other triangle's corner was painted");

	// Over corner 1, the opposite corner 2 gets nothing worth a pin.
	Vec2 over = crig::project(vp, { 1, -1, 0 }, viewport)!!;
	hit = app.brush_vertices(under, strength, vp, viewport, eye, over, 10.0f);
	test::@check(math::abs(brush_hit(under, strength, hit, 1) - app.brush_strength) < 1.0e-4f, "the corner under the circle was not painted fully");
	test::@check(brush_hit(under, strength, hit, 2) < 1.0e-3f, "the corner across the quad took %f", brush_hit(under, strength, hit, 2));
}

<*
 The face pass keeps to the front like the vertices do: a circle in the middle of
 a big face does not reach the face behind it, unless X-ray is on. The two are a
 slab's thickness apart, close enough that the depth cut alone would keep both.

 Re-introduce: skip `mesh_hidden_surface` for face touches in
 `AppState.brush_vertices`.
*>
fn void the_face_pass_does_not_paint_through_the_model() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	grid_into(&positions, &indices, { 0, 0, 0.05f }, 2.0f, 2);    // the front, vertices 0-3
	grid_into(&positions, &indices, { 0, 0, -0.05f }, 2.0f, 2);   // the back, 4-7

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	app.camera.target = { 0, 0, 0 };
	app.camera.distance = 5.0f;
	app.camera.yaw = 0.0f;
	app.camera.pitch = 0.0f;

	Vec2 viewport = { 800, 600 };
	Matrix4f vp = app.camera.view_projection(viewport.x / viewport.y);
	Vec3 eye = app.camera.eye();
	uint[] under = alloc::new_array(mem, uint, 8);
	defer alloc::free(mem, under);
	float[] strength = alloc::new_array(mem, float, 8);
	defer alloc::free(mem, strength);

	Vec2 middle = crig::project(vp, { -0.3f, -0.2f, 0.05f }, viewport)!!;
	Vec2 corner = crig::project(vp, { -1, -1, 0.05f }, viewport)!!;
	test::@check((corner - middle).length() > 80.0f, "the fixture's circle reaches a corner");
	usz hit = app.brush_vertices(under, strength, vp, viewport, eye, middle, 40.0f);
	test::@check(hit > 0, "the circle in the middle of the front face painted nothing");
	for (usz i = 0; i < hit; i++) test::@check(under[i] < 4, "vertex %d behind the front face was painted", under[i]);

	hit = app.brush_vertices(under, strength, vp, viewport, eye, middle, 40.0f, xray: true);
	usz behind = 0;
	for (usz i = 0; i < hit; i++) if (under[i] >= 4) behind++;
	test::@check(behind > 0, "the x-ray circle did not reach the face behind");
}

<*
 A remove stroke over vertices the joint holds alone takes it off them anyway —
 nothing hands them to anyone — and says on release that they are unused now.

 Re-introduce: drop `stroke_emptied` from `AppState.brush_share`.
*>
fn void removing_a_joint_with_nowhere_to_go_leaves_the_vertices_unused() @test
{
	crig::AppState app = shared_app::open_cube();
	defer app.free();
	uint only = app.doc.add_dot({ 0, 0, 0 }, "hips");
	app.select(only);

	usz count = app.geometry.positions.len;
	uint[] every = alloc::new_array(mem, uint, (sz)count);
	defer alloc::free(mem, every);
	float[] pulls = alloc::new_array(mem, float, (sz)count);
	defer alloc::free(mem, pulls);
	foreach (v, &vertex : every) *vertex = (uint)v;
	pulls[..] = 1.0f;

	app.begin_stroke();
	test::eq(app.brush_share(only, every, 0.0f, pulls), count);
	test::@check(app.stroke_emptied, "a stroke that left vertices to nobody was not noted");
	app.end_stroke();
	test::@check(app.notice().contains("unused"), "the stroke ended without saying so: %s", app.notice());
	crig::WeightSurvey survey = app.survey_weights(mem)!!;
	defer survey.free(mem);
	test::eq(survey.unused, count);
}

<*
 A 5 × 5 grid held wholly by B, but for its middle vertex, 12: A holds all of it
 but a thousandth, which is F's — the binder's falloff leaving a sliver of a
 far joint on a vertex, as it left a knee on a tail root. C is spare, for a twin.
*>
fn crig::AppState sliver_grid(List{Vec3}* positions, List{uint}* indices)
{
	grid_into(positions, indices, { 0, 0, 0 }, 2.0f, 5);
	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	uint a = app.doc.add_dot({ 0, 0, 0.5f }, "A");
	uint b = app.doc.add_dot({ 0, 1, 0.5f }, "B");
	uint f = app.doc.add_dot({ 0, -3, 0 }, "F");
	app.doc.add_dot({ 1, 0, 0.5f }, "C");

	uint[] every = alloc::new_array(mem, uint, (sz)positions.len());
	defer alloc::free(mem, every);
	foreach (v, &vertex : every) *vertex = (uint)v;
	foreach (dot : app.doc.dots.array_view()) app.set_weight_vertices(every, dot.id, dot.id == b ? 1.0f : 0.0f);
	state_row(&app, 12, a, 0.999f, f);
	return app;
}

<*
 Taking a joint off a vertex moves no other joint's weight there: the middle of
 a grid A held but for F's thousandth keeps the thousandth and B's nothing, and
 the vertex rides what is left. Nothing hands it to the surface around — that is
 the brush's or the lasso's to do.

 *Re-introduce:* hand the freed share to the field, as the brush did, and B's
 weight on the middle moves.
*>
fn void removing_a_joint_moves_no_other_joint() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	crig::AppState app = sliver_grid(&positions, &indices);
	defer app.free();
	uint a = helpers::dot_named(&app, "A");
	uint b = helpers::dot_named(&app, "B");
	uint f = helpers::dot_named(&app, "F");
	float sliver = weight_of(&app, 12, f);
	test::@check(math::abs(sliver - 0.001f) < 1.0e-6f, "the fixture's sliver is %f", sliver);

	uint[1] middle = { 12 };
	float[1] all = { 1.0f };
	app.begin_stroke();
	test::@check(app.brush_share(a, middle[..], 0.0f, all[..]) > 0, "the stroke changed nothing");
	app.end_stroke();
	test::@check(weight_of(&app, 12, a) == 0.0f, "A kept %f", weight_of(&app, 12, a));
	test::@check(weight_of(&app, 12, f) == sliver, "F's sliver moved to %f", weight_of(&app, 12, f));
	test::@check(weight_of(&app, 12, b) == 0.0f, "B was handed %f", weight_of(&app, 12, b));
}

<*
 An Apply moves no other joint either: the twin applied on a far corner comes
 off the middle, and F's thousandth and B's nothing stay as they were.
*>
fn void an_apply_moves_no_other_joint() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	crig::AppState app = sliver_grid(&positions, &indices);
	defer app.free();
	uint a = helpers::dot_named(&app, "A");
	uint b = helpers::dot_named(&app, "B");
	uint c = helpers::dot_named(&app, "C");
	uint f = helpers::dot_named(&app, "F");

	// Each side's part is one corner, far from the middle.
	sz count = positions.len();
	bool[] mine = alloc::new_array(mem, bool, count);
	defer alloc::free(mem, mine);
	bool[] theirs = alloc::new_array(mem, bool, count);
	defer alloc::free(mem, theirs);
	mine[0] = true;
	theirs[4] = true;
	float sliver = weight_of(&app, 12, f);
	test::@check(app.apply_area(c, mine, 0.0f, twin: a, twin_mask: theirs, pieces: true) > 0, "the Apply wrote nothing");

	test::@check(weight_of(&app, 12, a) == 0.0f, "the twin kept %f", weight_of(&app, 12, a));
	test::@check(weight_of(&app, 12, f) == sliver, "F's sliver moved to %f", weight_of(&app, 12, f));
	test::@check(weight_of(&app, 12, b) == 0.0f, "B was handed %f", weight_of(&app, 12, b));
}

<*
 A stray is an island of a joint's weight cut off from the rest of it and far
 away, inside someone else's mesh: on a grid B holds, with K holding its bottom
 two rows and a separate quad of its own, nothing is a stray — until one vertex
 at the top is given to K, which is then listed with B around it.

 Re-introduce: in `AppState.stray_islands`, count an island with no border, and
 K's quad is listed as well.
*>
fn void a_stray_is_a_far_island_of_a_joints_weight() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	// A 9 × 9 grid, rows 0.25 apart from y = -1, and a quad off to the side.
	grid_into(&positions, &indices, { 0, 0, 0 }, 2.0f, 9);
	grid_into(&positions, &indices, { 3, 0, 0 }, 0.5f, 2);

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	uint b = app.doc.add_dot({ 0, 0.5f, 0.5f }, "B");
	uint k = app.doc.add_dot({ 0, -1, 0.5f }, "K");
	uint[] every = alloc::new_array(mem, uint, positions.len());
	defer alloc::free(mem, every);
	foreach (v, &vertex : every) *vertex = (uint)v;
	assign(&app, every[:81], b);
	assign(&app, every[:18], k);
	assign(&app, every[81:4], k);

	crig::StrayIsland[] strays = app.stray_islands(mem);
	test::@check(strays.len == 0, "%d strays on a clean bind", strays.len);
	crig::free_strays(mem, strays);

	uint[1] top = { 76 };
	assign(&app, top[..], k);
	strays = app.stray_islands(mem);
	defer crig::free_strays(mem, strays);
	test::@check(strays.len == 1, "%d strays, not the one given away", strays.len);
	if (strays.len != 1) return;
	test::@check(strays[0].dot == k, "the stray is not K's");
	test::@check(strays[0].vertices.len == 1 && strays[0].vertices[0] == 76, "the stray is not the vertex given away");
	test::@check(strays[0].around_count > 0 && strays[0].around[0] == b, "B does not hold the mesh around it");
	test::@check(math::abs(strays[0].gap - 0.875f) < 0.01f, "the stray sits %f of the height from K's rows, not 0.875", strays[0].gap);
}

// A vertex's automatic share for a dot: the base with the paint over it, no pins.
fn float automatic_share(crig::AppState* app, uint vertex, uint dot)
{
	crig::RigView view = app.open_rig(mem)!!;
	defer view.free(mem);
	usz bones = view.len();
	float[] base = app.base_bind_for(&view);
	sz joint = view.joint_of(dot);
	if (joint < 0 || base.len < ((usz)vertex + 1) * bones) return -1.0f;
	float sum = 0.0f;
	for (usz b = 0; b < bones; b++) sum += base[(usz)vertex * bones + b];
	return sum > 0.0f ? base[(usz)vertex * bones + (usz)joint] / sum : 0.0f;
}

// Give `vertices` wholly to `dot`: its weight full, every other dot off them.
fn void assign(crig::AppState* app, uint[] vertices, uint dot)
{
	foreach (each : app.doc.dots.array_view()) app.set_weight_vertices(vertices, each.id, each.id == dot ? 1.0f : 0.0f);
}

<*
 Fix weights takes a stray's joint off it and touches nothing else: on a grid
 given to B and K at its bottom rows, K put on a top vertex beside B is a stray.
 Fixed, K holds none of it and B exactly what it held; a second survey finds
 nothing, and one undo brings the stray back.

 *Re-introduce:* in `AppState.fix_strays`, fill the stray from the mesh around
 it, and B's weight on the vertex moves.
*>
fn void fixing_a_stray_takes_its_joint_off_it() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	grid_into(&positions, &indices, { 0, 0, 0 }, 2.0f, 9);

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	uint b = app.doc.add_dot({ 0, 0.5f, 0.5f }, "B");
	uint k = app.doc.add_dot({ 0, -1, 0.5f }, "K");
	uint[] every = alloc::new_array(mem, uint, positions.len());
	defer alloc::free(mem, every);
	foreach (v, &vertex : every) *vertex = (uint)v;
	assign(&app, every[18..], b);
	assign(&app, every[:18], k);

	uint[1] top = { 76 };
	app.set_weight_vertices(top[..], k, 1.0f);
	test::eq(app.find_strays(), (usz)1);
	usz fixed = app.fix_weights();
	test::eq(fixed, (usz)1);
	test::@check(weight_of(&app, 76, k) == 0.0f, "the fixed vertex still holds K %f", weight_of(&app, 76, k));
	test::@check(weight_of(&app, 76, b) == 1.0f, "the fix moved B to %f", weight_of(&app, 76, b));
	test::@check(app.strays_current() && app.strays.len == 0, "the survey after the fix still finds strays");
	test::@check(weight_of(&app, 0, k) == 1.0f && weight_of(&app, 75, b) == 1.0f, "the fix touched rows around the stray");

	test::@check(app.undo(), "nothing to undo");
	test::@check(weight_of(&app, 76, k) == 1.0f, "undo did not bring the stray back");
	test::@check(!app.strays_current(), "the survey outlived the undo");
}

<*
 A stray the automatic weights made itself — the binder's row holds the stray's
 joint — is taken off its joint all the same: the joint is held, so the stray
 does not come back.
*>
fn void a_stray_the_binder_made_is_taken_off_too() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	grid_into(&positions, &indices, { 0, 0, 0 }, 2.0f, 9);

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	uint b = app.doc.add_dot({ 0, 0.5f, 0.5f }, "B");
	uint k = app.doc.add_dot({ 0, -1, 0.5f }, "K");
	uint[] every = alloc::new_array(mem, uint, positions.len());
	defer alloc::free(mem, every);
	foreach (v, &vertex : every) *vertex = (uint)v;
	// The bottom middle vertex, which the binder gives K, shown as everyone else's B.
	assign(&app, every, b);
	test::@check(automatic_share(&app, 4, k) >= crig::STRAY_SHARE, "the binder gives K only %f of its own tip", automatic_share(&app, 4, k));

	uint[1] tip = { 4 };
	app.set_weight_vertices(tip[..], k, 1.0f);
	crig::StrayIsland[1] strays = {{ .dot = k, .vertices = tip[..] }};
	test::eq(app.fix_strays(strays[..]), (usz)1);
	test::@check(share_of(&app, 4, b) > 0.99f, "the vertex did not keep the B on it: %f", share_of(&app, 4, b));
	test::@check(app.weights_held(k), "the fixed joint is not held");
}

<*
 An island a pose cannot pull off the mesh around it is no spike: with K a child
 of B and standing on the top vertex given to it, turning K turns that vertex in
 place and turning B carries it with everything else, so nothing is listed.

 Re-introduce: drop the `STRAY_PULL` check in `AppState.stray_islands`.
*>
fn void an_island_a_pose_cannot_pull_out_is_not_a_stray() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	grid_into(&positions, &indices, { 0, 0, 0 }, 2.0f, 9);

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	uint b = app.doc.add_dot({ 0, 0.5f, 0.5f }, "B");
	uint k = app.doc.add_dot({ 0, 1, 0 }, "K");
	app.doc.connect(b, k);
	uint[] every = alloc::new_array(mem, uint, positions.len());
	defer alloc::free(mem, every);
	foreach (v, &vertex : every) *vertex = (uint)v;
	assign(&app, every[18..], b);
	assign(&app, every[:18], k);
	uint[1] top = { 76 };
	assign(&app, top[..], k);

	crig::StrayIsland[] strays = app.stray_islands(mem);
	defer crig::free_strays(mem, strays);
	test::@check(strays.len == 0, "%d strays where K's island turns in place", strays.len);
}

// A 9×9 grid with its centre vertex (40) stored twice: the triangles right of it use the copy, returned.
fn uint seamed_grid(List{Vec3}* positions, List{uint}* indices)
{
	grid_into(positions, indices, { 0, 0, 0 }, 2.0f, 9);
	uint twin = (uint)positions.len();
	Vec3 centre = (*positions)[40];
	positions.push(centre);
	for (sz t = 0; t + 2 < indices.len(); t += 3)
	{
		float x = ((*positions)[(*indices)[t]].x + (*positions)[(*indices)[t + 1]].x + (*positions)[(*indices)[t + 2]].x) / 3.0f;
		if (x <= centre.x) continue;
		for (sz k = t; k < t + 3; k++) if ((*indices)[k] == 40) (*indices)[k] = twin;
	}
	return twin;
}

<*
 A point stored as two vertices takes one weight: painting one copy, by the
 lasso's verb or the brush's, writes both, and one undo puts both back.

 Re-introduce: drop the copy pass from `AppState.join_column`, and the twin
 keeps its old weight.
*>
fn void painting_one_copy_of_a_point_paints_both() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	uint twin = seamed_grid(&positions, &indices);

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	uint b = app.doc.add_dot({ 0, 0.5f, 0.5f }, "B");
	uint k = app.doc.add_dot({ 0, -1, 0.5f }, "K");
	app.doc.connect(b, k);
	float was = weight_of(&app, 40, k);
	test::@check(weight_of(&app, twin, k) == was, "the copies start apart");

	uint[1] one = { 40 };
	app.set_weight_vertices(one[..], k, 0.25f);
	test::@check(weight_of(&app, 40, k) == 0.25f && weight_of(&app, twin, k) == 0.25f,
		"the lasso gave the copies %f and %f", weight_of(&app, 40, k), weight_of(&app, twin, k));

	uint[1] other = { twin };
	float[1] pull = { 1.0f };
	app.nudge_column(k, other[..], 0.75f, pull[..]);
	test::@check(weight_of(&app, 40, k) == 0.75f && weight_of(&app, twin, k) == 0.75f,
		"the brush gave the copies %f and %f", weight_of(&app, 40, k), weight_of(&app, twin, k));

	test::@check(app.undo() && app.undo(), "nothing to undo");
	test::@check(weight_of(&app, 40, k) == was && weight_of(&app, twin, k) == was, "undo did not put both copies back");
}

<*
 Paint on a layer carries to the layer under it, never up: two sheets a hair
 apart, both facing +z. Painting the front one paints the one behind it;
 painting the back one leaves the front as it was.

 Re-introduce: drop the cover test in `carries_to`, and the front sheet takes
 the back one's paint.
*>
fn void paint_carries_to_the_layer_under_it() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	grid_into(&positions, &indices, { 0, 0, 0 }, 2.0f, 9);    // the body
	grid_into(&positions, &indices, { 0, 0, 0.01f }, 2.0f, 9); // a cloth over it
	Vec3[] normals = alloc::new_array(mem, Vec3, positions.len());
	defer alloc::free(mem, normals);
	normals[..] = (Vec3){ 0, 0, 1 };

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .normals = normals, .indices = indices.array_view() });
	defer app.free();
	uint b = app.doc.add_dot({ 0, 0.5f, 0.005f }, "B");
	uint k = app.doc.add_dot({ 0, -1, 0.005f }, "K");
	app.doc.connect(b, k);
	uint body = 40;
	uint cloth = 81 + 40;
	float body_was = weight_of(&app, body, k);
	float cloth_was = weight_of(&app, cloth, k);

	uint[1] front = { cloth };
	app.set_weight_vertices(front[..], k, 0.9f);
	test::@check(weight_of(&app, body, k) == 0.9f, "the body under the cloth holds %f, not the cloth's 0.9", weight_of(&app, body, k));
	test::@check(app.undo(), "nothing to undo");
	test::@check(weight_of(&app, body, k) == body_was, "undo left the body painted");

	uint[1] back = { body };
	app.set_weight_vertices(back[..], k, 0.1f);
	test::@check(weight_of(&app, cloth, k) == cloth_was, "painting the body moved the cloth over it to %f", weight_of(&app, cloth, k));
}

<*
 The tear survey finds copies of a point that edits split, and the tear fix gives
 both the painted copy's row: one undo step, and a second survey finds nothing.

 Re-introduce: in `AppState.fix_tears`, take the copy nearest its automatic
 row, and the paint is lost from both.
*>
fn void fixing_a_tear_keeps_the_painted_copy() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	uint twin = seamed_grid(&positions, &indices);

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	uint b = app.doc.add_dot({ 0, 0.5f, 0.5f }, "B");
	uint k = app.doc.add_dot({ 0, -1, 0.5f }, "K");
	app.doc.connect(b, k);
	test::eq(app.find_tears(), (usz)0);

	// A tear as older sessions hold one: one copy written past the guard.
	crig::RigView view = app.open_rig(mem)!!;
	float[] column = app.column_of(mem, &view, k);
	view.free(mem);
	defer alloc::free(mem, column);
	float was = column[40];
	column[twin] = 1.0f;
	app.store_column(k, column);
	test::eq(app.find_tears(), (usz)1);
	test::@check(app.tears[0].links.len == 1, "the tear has %d pairs, not one", app.tears[0].links.len);

	test::@check(app.fix_tears(app.tears) > 0, "the fix changed nothing");
	test::@check(weight_of(&app, 40, k) == 1.0f && weight_of(&app, twin, k) == 1.0f,
		"the copies hold %f and %f, not the painted 1", weight_of(&app, 40, k), weight_of(&app, twin, k));
	test::eq(app.find_tears(), (usz)0);

	test::@check(app.undo(), "nothing to undo");
	test::@check(weight_of(&app, 40, k) == was && weight_of(&app, twin, k) == 1.0f, "undo did not bring the tear back");
	test::@check(!app.tears_current(), "the survey outlived the undo");
}

<*
 One click clears every joint: on a seamed grid holding a tear and a stray,
 Fix weights leaves neither and one undo brings both back. With nothing wrong it
 writes nothing and adds no undo step.

 Re-introduce: in `AppState.fix_weights`, let each fix commit on its own, and
 the undo brings back only the stray.
*>
fn void one_fix_closes_tears_and_strays_in_one_undo() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	uint twin = seamed_grid(&positions, &indices);

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	uint b = app.doc.add_dot({ 0, 0.5f, 0.5f }, "B");
	uint k = app.doc.add_dot({ 0, -1, 0.5f }, "K");
	uint[] every = alloc::new_array(mem, uint, positions.len());
	defer alloc::free(mem, every);
	foreach (v, &vertex : every) *vertex = (uint)v;
	// K reaches the row under the seam, so what the tear hands it is no stray.
	assign(&app, every[36..], b);
	assign(&app, every[:36], k);

	uint before = app.undo_stack.revision;
	test::eq(app.fix_weights(), (usz)0);
	test::@check(app.undo_stack.revision == before, "a clean rig added an undo step");
	test::@check(app.tears_current() && app.strays_current(), "a clean rig was not surveyed");

	crig::RigView view = app.open_rig(mem)!!;
	float[] column = app.column_of(mem, &view, k);
	view.free(mem);
	defer alloc::free(mem, column);
	column[twin] = 1.0f;
	app.store_column(k, column);
	uint[1] top = { 76 };
	app.set_weight_vertices(top[..], k, 1.0f);
	test::eq(app.find_tears(), (usz)1);
	test::eq(app.find_strays(), (usz)1);

	test::@check(app.fix_weights() > 0, "the fix changed nothing");
	test::@check(app.tears_current() && app.tears.len == 0, "a tear is left");
	test::@check(app.strays_current() && app.strays.len == 0, "a stray is left");
	test::@check(weight_of(&app, 76, k) == 0.0f, "the stray still holds K %f", weight_of(&app, 76, k));
	test::@check(weight_of(&app, 40, k) == weight_of(&app, twin, k), "the copies hold K %f and %f",
		weight_of(&app, 40, k), weight_of(&app, twin, k));

	test::@check(app.undo(), "nothing to undo");
	test::@check(weight_of(&app, 76, k) == 1.0f, "undo did not bring the stray back");
	test::@check(weight_of(&app, 40, k) == 0.0f && weight_of(&app, twin, k) == 1.0f, "undo did not bring the tear back");
}

<*
 The stray survey reads one copy of a point, so a stray on the other copy only
 shows once the tear is closed. Closed first, it leaves both copies in one click.

 Re-introduce: in `AppState.fix_weights`, fix strays before tears, and the tear
 spreads K over both copies with nothing left to take it off.
*>
fn void a_stray_on_a_torn_point_goes_from_both_copies() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	uint twin = seamed_grid(&positions, &indices);

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	uint b = app.doc.add_dot({ 0, 0.5f, 0.5f }, "B");
	uint k = app.doc.add_dot({ 0, -1, 0.5f }, "K");
	// Joined, the seam sits on B's bone, so the copy holding K is the one the edits moved.
	app.doc.connect(b, k);
	uint[] every = alloc::new_array(mem, uint, positions.len());
	defer alloc::free(mem, every);
	foreach (v, &vertex : every) *vertex = (uint)v;
	assign(&app, every[18..], b);
	assign(&app, every[:18], k);

	crig::RigView view = app.open_rig(mem)!!;
	float[] column = app.column_of(mem, &view, k);
	view.free(mem);
	defer alloc::free(mem, column);
	column[twin] = 1.0f;
	app.store_column(k, column);
	test::eq(app.find_tears(), (usz)1);
	test::eq(app.find_strays(), (usz)0);

	test::@check(app.fix_weights() > 0, "the fix changed nothing");
	test::@check(weight_of(&app, 40, k) == 0.0f && weight_of(&app, twin, k) == 0.0f,
		"the copies still hold K %f and %f", weight_of(&app, 40, k), weight_of(&app, twin, k));
	test::@check(weight_of(&app, 40, b) == 1.0f && weight_of(&app, twin, b) == 1.0f, "the fix moved B");
	test::@check(app.tears.len == 0 && app.strays.len == 0, "something is left");
}

<*
 Standalone `fix_strays` keeps a stray's joint on a vertex nothing else really
 holds, so it cannot empty the vertex or promote a crumb. `fix_weights` clears
 sole-holder strays (and sub-`STRAY_REST_FLOOR` crumbs) and re-attaches them
 via `fix_unused` in one undo step. Top vertices 76, 77 and 78 are one island
 of K: B holds 76 fully, 77 not at all, and 78 by a crumb.
*>
fn void a_stray_keeps_its_joint_where_nothing_else_holds_the_vertex() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	grid_into(&positions, &indices, { 0, 0, 0 }, 2.0f, 9);

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	uint b = app.doc.add_dot({ 0, 0.5f, 0.5f }, "B");
	uint k = app.doc.add_dot({ 0, -1, 0.5f }, "K");
	uint[] every = alloc::new_array(mem, uint, positions.len());
	defer alloc::free(mem, every);
	foreach (v, &vertex : every) *vertex = (uint)v;
	assign(&app, every[18..], b);
	assign(&app, every[:18], k);

	uint[3] island = { 76, 77, 78 };
	app.set_weight_vertices(island[..], k, 1.0f);
	uint[1] alone = { 77 };
	app.set_weight_vertices(alone[..], b, 0.0f);
	uint[1] crumb = { 78 };
	app.set_weight_vertices(crumb[..], b, 0.00001f);
	test::eq(app.find_strays(), (usz)1);

	test::eq(app.fix_strays(app.strays), (usz)1);
	test::@check(weight_of(&app, 76, k) == 0.0f, "the vertex B holds still holds K %f", weight_of(&app, 76, k));
	test::@check(weight_of(&app, 77, k) == 1.0f, "standalone fix_strays stripped sole K: %f", weight_of(&app, 77, k));
	test::@check(weight_of(&app, 78, k) == 1.0f, "standalone fix_strays stripped K over crumb: %f", weight_of(&app, 78, k));
	test::eq(app.find_strays(), (usz)1);

	test::@check(app.fix_weights() > 0, "fix_weights did nothing on the remaining sole-holder strays");
	test::@check(weight_of(&app, 77, k) == 0.0f, "fix_weights left K on 77: %f", weight_of(&app, 77, k));
	test::@check(weight_of(&app, 78, k) == 0.0f, "fix_weights left K on 78: %f", weight_of(&app, 78, k));
	test::@check(share_of(&app, 77, b) > 0.99f, "fix_weights did not re-attach 77 to B: %f", share_of(&app, 77, b));
	test::@check(share_of(&app, 78, b) > 0.99f, "fix_weights did not re-attach 78 to B: %f", share_of(&app, 78, b));
	test::@check(app.strays_current() && app.strays.len == 0, "a stray was left after fix_weights");
	test::eq(app.count_unused(), (usz)0);

	test::@check(app.undo(), "nothing to undo");
	test::@check(weight_of(&app, 77, k) == 1.0f && weight_of(&app, 78, k) == 1.0f,
		"one undo did not restore K on 77 and 78");
}

<*
 Two strays on one vertex are each other's only company, so standalone
 `fix_strays` leaves one joint on it; `fix_weights` clears both and re-attaches
 the vertex to B.
*>
fn void two_strays_on_a_vertex_leave_one_joint_on_it() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	grid_into(&positions, &indices, { 0, 0, 0 }, 2.0f, 9);

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	uint b = app.doc.add_dot({ 0, 0.5f, 0.5f }, "B");
	uint k = app.doc.add_dot({ 0, -1, 0.5f }, "K");
	uint m = app.doc.add_dot({ 0, -0.5f, 0.5f }, "M");
	uint[] every = alloc::new_array(mem, uint, positions.len());
	defer alloc::free(mem, every);
	foreach (v, &vertex : every) *vertex = (uint)v;
	assign(&app, every[36..], b);
	assign(&app, every[18:18], m);
	assign(&app, every[:18], k);

	uint[1] top = { 76 };
	app.set_weight_vertices(top[..], k, 1.0f);
	app.set_weight_vertices(top[..], m, 1.0f);
	app.set_weight_vertices(top[..], b, 0.0f);
	test::eq(app.find_strays(), (usz)2);

	app.fix_strays(app.strays);
	float kept = weight_of(&app, 76, k) + weight_of(&app, 76, m);
	test::@check(kept == 1.0f, "K and M hold %f of the vertex between them, not one joint's 1", kept);

	app.fix_weights();
	test::@check(app.strays.len == 0, "a stray was left after fix_weights");
	test::eq(app.count_unused(), (usz)0);
	test::@check(share_of(&app, 76, b) > 0.99f, "fix_weights did not re-attach 76 to B: %f", share_of(&app, 76, b));
}

<*
 Fix weights leaves no view forced on when it repairs everything (clean rig or
 sole-holder stray re-attached to B), and preserves a view already up.
*>
fn void what_fix_weights_leaves_shows_on_the_mesh() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	grid_into(&positions, &indices, { 0, 0, 0 }, 2.0f, 9);

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	uint b = app.doc.add_dot({ 0, 0.5f, 0.5f }, "B");
	uint k = app.doc.add_dot({ 0, -1, 0.5f }, "K");
	uint[] every = alloc::new_array(mem, uint, positions.len());
	defer alloc::free(mem, every);
	foreach (v, &vertex : every) *vertex = (uint)v;
	assign(&app, every[18..], b);
	assign(&app, every[:18], k);
	app.show_tint(OFF);

	app.fix_weights();
	test::@check(app.tint_mode == OFF, "a clean rig turned a view on");

	uint[1] top = { 76 };
	app.set_weight_vertices(top[..], k, 1.0f);
	app.set_weight_vertices(top[..], b, 0.0f);
	app.fix_weights();
	test::@check(app.strays.len == 0, "the sole-holder stray was not repaired by fix_weights");
	test::eq(app.unused_count, (usz)0);
	test::@check(share_of(&app, 76, b) > 0.99f, "repaired vertex went to B=%f", share_of(&app, 76, b));
	test::@check(app.tint_mode == OFF, "a fully repaired rig turned a view on");

	app.show_tint(FALLOFF);
	app.fix_weights();
	test::@check(app.tint_mode == FALLOFF, "the fix swapped the view that was up");
}

<*
 End-to-end on the shipped humanoid: a 100% wrist_L stray on an index_2_L
 vertex is detected via bone-scaled thresholds, stripped and re-attached to
 index_2_L by Fix weights, and restored by one undo.
*>
fn void fix_weights_repairs_finger_stray_in_one_undo() @test
{
	String path = "assets/animations/humanoid.glb";
	rig::TriMesh mesh = rig::load_gltf(mem, path)!!;
	defer mesh.free(mem);
	crig::AppState app = crig::new_app(mesh, path);
	defer app.free();
	test::@check(app.import_rig_from_source(), "the humanoid rig must import");

	uint wrist = helpers::dot_named(&app, "wrist_L");
	uint index_2 = helpers::dot_named(&app, "index_2_L");
	test::@check(wrist != 0 && index_2 != 0, "humanoid has wrist_L and index_2_L");

	crig::RigView view = app.open_rig(mem)!!;
	float[] painted = app.weights(mem, &view);
	usz bones = view.len();
	sz wrist_j = view.joint_of(wrist);
	sz index_2_j = view.joint_of(index_2);
	view.free(mem);
	defer alloc::free(mem, painted);

	rig::MeshAdjacency* around = app.adjacency_for();
	sz picked = -1;
	for (usz c = 0; c < around.classes(); c++)
	{
		usz v = (usz)around.first[c];
		float[] row = painted[v * bones:bones];
		float sum = 0.0f;
		foreach (w : row) sum += w;
		if (sum <= crig::UNUSED_TOTAL) continue;
		if (row[(usz)index_2_j] / sum < 0.9f || row[(usz)wrist_j] > 0.0f) continue;

		bool clean = true;
		foreach (n : around.around(c))
		{
			usz nv = (usz)around.first[n];
			float[] nrow = painted[nv * bones:bones];
			float nsum = 0.0f;
			foreach (w : nrow) nsum += w;
			if (nsum <= crig::UNUSED_TOTAL || nrow[(usz)wrist_j] / nsum >= crig::AREA_LEAK_FLOOR)
			{
				clean = false;
				break;
			}
		}
		if (clean) { picked = (sz)v; break; }
	}
	test::@check(picked >= 0, "found an index_2_L vertex isolated from wrist_L");

	uint[1] target = { (uint)picked };
	assign(&app, target[..], wrist);
	test::eq(app.find_strays(), (usz)1);
	test::eq(app.strays[0].dot, wrist);

	test::@check(app.fix_weights() > 0, "fix_weights did nothing on the finger stray");
	test::@check(app.strays_current() && app.strays.len == 0, "finger stray remained after fix_weights");
	test::eq(app.count_unused(), (usz)0);
	test::@check(weight_of(&app, (uint)picked, wrist) == 0.0f, "wrist_L stayed on vertex %d: %f",
		picked, weight_of(&app, (uint)picked, wrist));
	test::@check(share_of(&app, (uint)picked, index_2) > 0.5f, "vertex %d did not re-attach to index_2_L: %f",
		picked, share_of(&app, (uint)picked, index_2));

	test::@check(app.undo(), "nothing to undo");
	test::@check(weight_of(&app, (uint)picked, wrist) == 1.0f, "undo did not restore wrist_L on vertex %d", picked);
}

<*
 Brush Add leaves any unheld joint that only had zero or noise (<= UNUSED_TOTAL)
 on the painted vertex unheld, instead of rescaling a crumb and locking that joint.
*>
fn void brush_add_leaves_noise_columns_unheld() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	grid_into(&positions, &indices, { 0, 0, 0 }, 2.0f, 9);

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	uint root = app.doc.add_dot({ 0, 0.5f, 0.5f }, "wrist");
	uint a = app.doc.add_dot({ -0.7f, -0.5f, 0.5f }, "finger_a");
	uint b = app.doc.add_dot({ 0.7f, -0.5f, 0.5f }, "finger_b");
	app.doc.connect(root, a);
	app.doc.connect(root, b);

	// Pick a vertex owned by finger_a (so sibling finger_b holds zero automatically).
	uint target = 0;
	bool found = false;
	for (sz v = 0; v < positions.len(); v++)
	{
		if (weight_of(&app, (uint)v, a) > 0.3f && weight_of(&app, (uint)v, root) > 0.05f && weight_of(&app, (uint)v, b) <= crig::UNUSED_TOTAL)
		{
			target = (uint)v;
			found = true;
			break;
		}
	}
	test::@check(found, "no vertex owned by finger_a with zero on sibling finger_b");

	uint[1] hit = { target };
	float[1] full = { 1.0f };
	test::@check(!app.weights_held(b), "finger_b started held");
	app.begin_stroke();
	test::@check(app.brush_share(a, hit[..], 1.0f, full[..], 1.0f) > 0, "brush Add did nothing");
	app.end_stroke();
	test::@check(app.weights_held(a), "painted joint was not held");
	test::@check(app.weights_held(root), "real co-holder root was not held");
	test::@check(!app.weights_held(b), "brush Add on finger_a silently held sibling finger_b");
}

<*
 Fix weights re-attaches unused vertices — both exact zero and crumb-only rows —
 alongside tears and strays in a single undo step, and one undo brings them back.
*>
fn void fix_weights_reattaches_unused_vertices_in_one_undo() @test
{
	List{Vec3} positions;
	positions.init(mem);
	defer positions.free();
	List{uint} indices;
	indices.init(mem);
	defer indices.free();
	grid_into(&positions, &indices, { 0, 0, 0 }, 2.0f, 9);

	crig::AppState app = crig::new_app({ .positions = positions.array_view(), .indices = indices.array_view() });
	defer app.free();
	uint b = app.doc.add_dot({ 0, 0.5f, 0.5f }, "B");
	uint k = app.doc.add_dot({ 0, -1, 0.5f }, "K");
	app.doc.connect(b, k);
	uint[] every = alloc::new_array(mem, uint, positions.len());
	defer alloc::free(mem, every);
	foreach (v, &vertex : every) *vertex = (uint)v;
	assign(&app, every[18..], b);
	assign(&app, every[:18], k);

	// Make vertex 40 exact zero (unused) and vertex 41 a 1e-12 crumb on K (also unused).
	uint[2] hole = { 40, 41 };
	app.set_weight_vertices(hole[..], b, 0.0f);
	uint[1] crumb_v = { 41 };
	app.set_weight_vertices(crumb_v[..], k, 1.0e-12f);
	test::eq(app.count_unused(), (usz)2);

	usz fixed = app.fix_weights();
	test::eq(fixed, (usz)2);
	test::eq(app.count_unused(), (usz)0);
	test::@check(share_of(&app, 40, b) > 0.99f, "re-attached v40 went to B=%f", share_of(&app, 40, b));
	test::@check(share_of(&app, 41, b) > 0.99f, "re-attached crumb v41 went to B=%f", share_of(&app, 41, b));

	test::@check(app.undo(), "nothing to undo");
	test::eq(app.count_unused(), (usz)2);
}
