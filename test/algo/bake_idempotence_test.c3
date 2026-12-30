<*
 Saving a model is idempotent for its clips. See rules/files.md.
*>
module crig_tests::bake_idempotence;

import crig;
import gltf_edit;
import rig;
import std::core::test;
import std::math;
import std::math::quaternion;
import std::math::vector;

fn rig::Skeleton two_joint_skeleton(Vec3* joints, int* parents) @local
{
	joints[0] = { 0, 1, 0 };
	joints[1] = { 0, 0.5f, 0 };
	parents[0] = -1;
	parents[1] = 0;
	return { .joints = joints[:2], .parents = parents[:2] };
}

fn crig::AnimTemplate smooth_grounded_clip(String name, usz count, float span) @local
{
	crig::AnimKeyframe[] keys = alloc::new_array(mem, crig::AnimKeyframe, (sz)count);
	for (usz i = 0; i < count; i++)
	{
		float t = (float)i * span;
		float phase = count > 1 ? (float)i / (float)(count - 1) : 0.0f;
		crig::AnimKeyDot[] dots = alloc::new_array(mem, crig::AnimKeyDot, 1);
		dots[0] = {
			.joint_name = "knee".copy(mem),
			.axis = { 1, 0, 0 },
			.angle = 0.6f * math::sin(phase * 2.0f * (float)math::PI),
			.channels = ROTATION,
		};
		keys[i] = { .time = t, .dots = dots };
	}
	crig::AnimFoot[] feet = alloc::new_array(mem, crig::AnimFoot, 1);
	feet[0] = { .joint = "knee".copy(mem), .down = 0.2f, .up = 0.8f };
	float duration = count > 1 ? (float)(count - 1) * span : 1.0f;
	return {
		.name = name.copy(mem),
		.duration = duration,
		.keyframes = keys,
		.owned = true,
		.loop = true,
		.blend = SMOOTH,
		.ground = { .feet = feet },
	};
}

// Rebuild an AnimTemplate from a baked ReskinClip while preserving SMOOTH + ground.
fn crig::AnimTemplate template_from_reskin(gltf_edit::ReskinClip baked, String[] names,
	crig::AnimTemplate meta) @local
{
	usz count = baked.times.len;
	crig::AnimKeyframe[] keys = alloc::new_array(mem, crig::AnimKeyframe, (sz)count);
	for (usz i = 0; i < count; i++)
	{
		crig::AnimKeyDot[] dots = alloc::new_array(mem, crig::AnimKeyDot, (sz)baked.curves.len);
		foreach (usz c, curve : baked.curves)
		{
			Quaternionf q = curve.turns.len > i ? curve.turns[i] : (Quaternionf){ 0, 0, 0, 1 };
			float w = math::clamp(q.v.w, -1.0f, 1.0f);
			float angle = 2.0f * math::acos(math::abs(w));
			float s = math::sqrt(math::max(0.0f, 1.0f - w * w));
			Vec3 axis = s > 1.0e-6f ? (Vec3){ q.v.x / s, q.v.y / s, q.v.z / s } : (Vec3){ 1, 0, 0 };
			if (w < 0.0f) axis = -axis;
			dots[c] = {
				.joint_name = names[curve.joint].copy(mem),
				.axis = axis,
				.angle = angle,
				.channels = ROTATION,
			};
		}
		keys[i] = { .time = baked.times[i], .dots = dots };
	}
	crig::AnimFoot[] feet = alloc::new_array(mem, crig::AnimFoot, (sz)meta.ground.feet.len);
	foreach (usz f, foot : meta.ground.feet)
	{
		feet[f] = { .joint = foot.joint.copy(mem), .down = foot.down, .up = foot.up, .off_floor = foot.off_floor };
	}
	return {
		.name = baked.name.copy(mem),
		.duration = meta.duration,
		.keyframes = keys,
		.owned = true,
		.loop = meta.loop,
		.blend = meta.blend,
		.ground = { .feet = feet, .floor = meta.ground.floor, .floor_set = meta.ground.floor_set },
	};
}

fn void smooth_grounded_bake_is_idempotent() @test
{
	Vec3[2] jpos;
	int[2] parents;
	rig::Skeleton skel = two_joint_skeleton(&jpos[0], &parents[0]);
	String[2] names = { "hips", "knee" };

	crig::AnimTemplate source = smooth_grounded_clip("Walk", 4, 1.0f / 3.0f);
	defer source.free(mem);
	crig::AnimTemplate[1] s0 = { source };

	gltf_edit::ReskinClip[] first = crig::reskin_clips(mem, &skel, names[..], s0[..]);
	defer crig::free_reskin_clips(mem, first);
	test::@check(first.len == 1, "first bake dropped clip");
	if (first.len != 1) return;

	crig::AnimTemplate round1 = template_from_reskin(first[0], names[..], source);
	defer round1.free(mem);
	crig::AnimTemplate[1] s1 = { round1 };
	gltf_edit::ReskinClip[] second = crig::reskin_clips(mem, &skel, names[..], s1[..]);
	defer crig::free_reskin_clips(mem, second);
	test::@check(second.len == 1, "second bake dropped clip");
	if (second.len != 1) return;

	crig::AnimTemplate round2 = template_from_reskin(second[0], names[..], source);
	defer round2.free(mem);
	crig::AnimTemplate[1] s2 = { round2 };
	gltf_edit::ReskinClip[] third = crig::reskin_clips(mem, &skel, names[..], s2[..]);
	defer crig::free_reskin_clips(mem, third);
	test::@check(third.len == 1, "third bake dropped clip");
	if (third.len != 1) return;

	test::@check(second[0].times.len <= 80,
		"second bake exploded to %d samples for a 1.0s clip (first=%d)",
		second[0].times.len, first[0].times.len);
	test::@check(third[0].times.len <= second[0].times.len,
		"third bake grew from %d to %d samples",
		second[0].times.len, third[0].times.len);
}

fn void sub_millisecond_smooth_grounded_clip_heals_on_bake() @test
{
	Vec3[2] jpos;
	int[2] parents;
	rig::Skeleton skel = two_joint_skeleton(&jpos[0], &parents[0]);
	String[2] names = { "hips", "knee" };

	crig::AnimTemplate dense = smooth_grounded_clip("Dense", 2000, 0.0001f);
	defer dense.free(mem);
	crig::AnimTemplate[1] arr = { dense };

	gltf_edit::ReskinClip[] baked = crig::reskin_clips(mem, &skel, names[..], arr[..]);
	defer crig::free_reskin_clips(mem, baked);
	test::@check(baked.len == 1, "bake dropped dense clip");
	if (baked.len != 1) return;

	test::@check(baked[0].times.len <= 250,
		"sub-millisecond clip did not heal: %d samples (expected <= 250)",
		baked[0].times.len);
}

fn void apply_clip_extras_drops_empty_frames_when_sparse_filters() @test
{
	const usz KEYS = 20;
	crig::AnimKeyframe[] frames = alloc::new_array(mem, crig::AnimKeyframe, KEYS);
	for (usz i = 0; i < KEYS; i++)
	{
		crig::AnimKeyDot[] dots = alloc::new_array(mem, crig::AnimKeyDot, 1);
		dots[0] = {
			.joint_name = "knee".copy(mem),
			.axis = { 1, 0, 0 },
			.angle = 0.05f * (float)i,
			.channels = ROTATION,
		};
		frames[i] = { .time = (float)i * 0.05f, .dots = dots };
	}
	crig::AnimTemplate[] clips = alloc::new_array(mem, crig::AnimTemplate, 1);
	clips[0] = {
		.name = "clip".copy(mem),
		.duration = 0.95f,
		.keyframes = frames,
		.owned = true,
	};
	defer crig::free_animations(mem, clips);

	// 0.0 -> i=0, 0.5 -> i=10, 0.95 -> i=19.
	crig::apply_clip_extras(mem, clips,
		`{"clip":{"sparse":[{"time":0.0,"dots":[{"joint":"knee","channels":"rotation"}]},{"time":0.5,"dots":[{"joint":"knee","channels":"rotation"}]},{"time":0.95,"dots":[{"joint":"knee","channels":"rotation"}]}]}}`);

	test::@check(clips[0].keyframes.len == 3,
		"expected 3 keyframes after sparse filter, got %d",
		clips[0].keyframes.len);
	foreach (frame : clips[0].keyframes)
	{
		test::@check(frame.dots.len > 0, "empty keyframe survived sparse filter at t=%f", frame.time);
	}
}

fn void clip_extras_settings_only_omits_sparse_for_all_clips() @test
{
	crig::AnimTemplate clip = smooth_grounded_clip("Walk", 4, 0.25f);
	defer clip.free(mem);
	crig::AnimTemplate[1] clips = { clip };

	String kept = crig::clip_extras_text(mem, clips[..]);
	defer if (kept.len > 0) kept.free(mem);
	test::@check(kept.contains(`"sparse"`), "library pack extras should keep sparse schedule: %s", kept);

	String settings = crig::clip_extras_text(mem, clips[..], schedule: SETTINGS_ONLY);
	defer if (settings.len > 0) settings.free(mem);
	test::@check(settings.contains(`"duration"`) && settings.contains(`"blend":"smooth"`)
		&& settings.contains(`"ground"`), "settings_only lost clip settings: %s", settings);
	test::@check(!settings.contains(`"sparse"`), "settings_only wrote sparse schedule: %s", settings);
}
