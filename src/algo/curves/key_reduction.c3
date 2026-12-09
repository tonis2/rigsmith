<*
 Key reduction: drop baked export samples that the straight line (slerp for
 turns) between their neighbours already reproduces.

 A sample goes only when every joint's turn and slide, and every end joint's
 world position (hands, feet, head), stays within tolerance of the full bake at
 every dropped sample. Tolerances are relative to the rig's height, so Light and
 Strong mean the same on a figure in metres or centimetres.

 Protected samples are never dropped: the first and last, both sides of a Step
 (held) edge, the start of every held span, the clip's contact changes and a
 loop's wrap.
*>
module crig;

import rig;
import std::math;
import std::math::vector;
import std::math::quaternion;
import std::collections::list;

enum KeyReduction : char
{
	OFF,
	LIGHT,
	STRONG,
}

struct ReductionTolerance
{
	float angle; // radians per joint
	float move;  // model units per joint slide
	float reach; // model units at the end joints
}

fn ReductionTolerance KeyReduction.tolerance(self, float height)
{
	float h = height > 0.0f ? height : 1.0f;
	switch (self)
	{
		case LIGHT: return { .angle = 0.25f * (float)math::PI / 180.0f, .move = 5.0e-4f * h, .reach = 1.0e-3f * h };
		case STRONG: return { .angle = (float)math::PI / 180.0f, .move = 2.0e-3f * h, .reach = 4.0e-3f * h };
		default: return {};
	}
}

<*
 Which samples of a baked run must be kept whatever the tolerance says.

 The caller owns the array.
*>
fn bool[] protected_samples(Allocator allocator, AnimTemplate template, float[] times)
{
	usz n = times.len;
	bool[] keep = alloc::new_array(allocator, bool, (sz)n);
	if (n == 0) return keep;
	keep[0] = true;
	keep[n - 1] = true;

	// Both sides of a Step edge: the adjacent-float sample and the key it jumps to.
	for (usz k = 0; k + 1 < n; k++)
	{
		if (times[k + 1] - times[k] < 1.0e-4f)
		{
			keep[k] = true;
			keep[k + 1] = true;
		}
	}

	// The start of every held span.
	foreach (frame : template.keyframes)
	{
		bool held = false;
		foreach (dot : frame.dots)
		{
			if ((dot.keys_rotation() && dot.rotation_interpolation == HOLD)
				|| (dot.keys_translation() && dot.translation_interpolation == HOLD)) held = true;
		}
		if (held) keep_nearest(keep, times, frame.time);
	}

	// Contact changes and a loop's wrap.
	if (template.ground.solves() && template.duration > 0.0f)
	{
		foreach (foot : template.ground.feet)
		{
			keep_nearest(keep, times, foot.down * template.duration);
			keep_nearest(keep, times, foot.up * template.duration);
		}
	}
	if (template.loop && template.keyframes.len > 0)
	{
		keep_nearest(keep, times, template.keyframes[template.keyframes.len - 1].time);
	}
	return keep;
}

fn void keep_nearest(bool[] keep, float[] times, float time) @local
{
	usz best = 0;
	float gap = 3.0e38f;
	foreach (usz k, t : times)
	{
		float d = math::abs(t - time);
		if (d < gap) { gap = d; best = k; }
	}
	if (times.len > 0) keep[best] = true;
}

// The end joints a reduction's reach check watches: every joint with no child.
fn usz[] end_joints(Allocator allocator, rig::Skeleton* skeleton) @local
{
	usz joints = skeleton.len();
	List{usz} out;
	out.init(allocator);
	defer out.free();
	for (usz j = 0; j < joints; j++)
	{
		bool parent_of = false;
		for (usz c = 0; c < joints; c++)
		{
			if (skeleton.parents[c] == (int)j) { parent_of = true; break; }
		}
		if (!parent_of) out.push(j);
	}
	return out.to_array(allocator);
}

// Every joint's world position under a pose, parents first.
fn void pose_positions(rig::Skeleton* skeleton, rig::Pose* pose, Vec3[] at, Quaternionf[] turn) @local
{
	foreach (usz j, joint : skeleton.joints)
	{
		int parent = skeleton.parents[j];
		if (parent < 0)
		{
			at[j] = joint + pose.offsets[j];
			turn[j] = pose.rotations[j];
			continue;
		}
		usz p = (usz)parent;
		at[j] = at[p] + turn[p].rotate_vec3(joint - skeleton.joints[p] + pose.offsets[j]);
		turn[j] = turn[p].mul(pose.rotations[j]);
	}
}

// The angle between two turns, either sign. acos, not `angle_between_turns`: key
// reduction depends on its rounding, and changing it cuts an imported clip's keys by two thirds; see bugs.md.
fn float turn_gap(Quaternionf a, Quaternionf b)
{
	float d = math::min(math::abs(a.v.dot(b.v)), 1.0f);
	return 2.0f * math::acos(d);
}

// The most samples one kept span may skip, which bounds the check's cost.
const usz REDUCTION_LONGEST_SPAN @local = 240;

struct ReductionScratch @local
{
	rig::Pose guess;
	Vec3[] at;
	Quaternionf[] turn;
}

<*
 Whether every sample strictly between `from` and `to` is within tolerance of
 the straight line between those two.
*>
fn bool span_holds(rig::Skeleton* skeleton, float[] times, rig::Pose[] posed, Vec3[] reach_at,
	usz[] ends, usz from, usz to, ReductionTolerance tolerance, ReductionScratch* scratch) @local
{
	usz joints = skeleton.len();
	float width = times[to] - times[from];
	for (usz k = from + 1; k < to; k++)
	{
		float f = width > 0.0f ? (times[k] - times[from]) / width : 0.0f;
		for (usz j = 0; j < joints; j++)
		{
			Quaternionf a = posed[from].rotations[j];
			Quaternionf b = posed[to].rotations[j];
			Quaternionf guess = a.v.dot(b.v) < 0.0f ? a.slerp(-b, f) : a.slerp(b, f);
			guess = guess.normalize();
			if (turn_gap(guess, posed[k].rotations[j]) > tolerance.angle) return false;
			Vec3 slide = posed[from].offsets[j] + (posed[to].offsets[j] - posed[from].offsets[j]) * f;
			if ((slide - posed[k].offsets[j]).length() > tolerance.move) return false;
			scratch.guess.rotations[j] = guess;
			scratch.guess.offsets[j] = slide;
		}
		pose_positions(skeleton, &scratch.guess, scratch.at, scratch.turn);
		foreach (usz e, j : ends)
		{
			if ((scratch.at[j] - reach_at[k * ends.len + e]).length() > tolerance.reach) return false;
		}
	}
	return true;
}

<*
 The indices of the samples to keep, in order. Always keeps the protected ones.

 The caller owns the result.
*>
fn usz[] reduce_samples(Allocator allocator, rig::Skeleton* skeleton, float[] times, rig::Pose[] posed,
	bool[] protect, ReductionTolerance tolerance)
{
	usz n = times.len;
	List{usz} kept;
	kept.init(allocator);
	defer kept.free();
	if (n <= 2)
	{
		for (usz k = 0; k < n; k++) kept.push(k);
		return kept.to_array(allocator);
	}

	usz joints = skeleton.len();
	usz[] ends = end_joints(mem, skeleton);
	defer alloc::free(mem, ends);

	// Every sample's end-joint positions under the full bake, read once.
	Vec3[] reach_at = alloc::new_array(mem, Vec3, (sz)(n * ends.len));
	defer alloc::free(mem, reach_at);
	ReductionScratch scratch = {
		.guess = rig::rest_pose(mem, joints),
		.at = alloc::new_array(mem, Vec3, (sz)joints),
		.turn = alloc::new_array(mem, Quaternionf, (sz)joints),
	};
	defer
	{
		scratch.guess.free(mem);
		alloc::free(mem, scratch.at);
		alloc::free(mem, scratch.turn);
	}
	for (usz k = 0; k < n; k++)
	{
		pose_positions(skeleton, &posed[k], scratch.at, scratch.turn);
		foreach (usz e, j : ends) reach_at[k * ends.len + e] = scratch.at[j];
	}

	kept.push(0);
	usz anchor = 0;
	usz candidate = 1;
	while (candidate + 1 < n)
	{
		if (protect[candidate] || candidate + 1 - anchor > REDUCTION_LONGEST_SPAN
			|| !span_holds(skeleton, times, posed, reach_at, ends, anchor, candidate + 1, tolerance, &scratch))
		{
			kept.push(candidate);
			anchor = candidate;
		}
		candidate++;
	}
	kept.push(n - 1);
	return kept.to_array(allocator);
}

<*
 Whether two poses agree within tolerance: every joint's turn and slide, and
 every end joint's place in the world.
*>
fn bool poses_agree(rig::Skeleton* skeleton, usz[] ends, rig::Pose* a, rig::Pose* b,
	ReductionTolerance tolerance, ReductionScratch* scratch, ReductionScratch* other) @local
{
	foreach (usz j, joint : skeleton.joints)
	{
		if (turn_gap(a.rotations[j], b.rotations[j]) > tolerance.angle) return false;
		if ((a.offsets[j] - b.offsets[j]).length() > tolerance.move) return false;
	}
	pose_positions(skeleton, a, scratch.at, scratch.turn);
	pose_positions(skeleton, b, other.at, other.turn);
	foreach (j : ends)
	{
		if ((scratch.at[j] - other.at[j]).length() > tolerance.reach) return false;
	}
	return true;
}

<*
 The clip with the keys it can lose without changing its motion.

 Whole keyframes go, one at a time from the start, and a key is only dropped when
 the clip without it still plays within tolerance of the original at every key
 and midway between keys over the stretch it affects. Checking the clip's own
 interpolation (smooth, eased, stepped) rather than assuming straight lines, and
 always against the original, so the errors of several drops cannot add up.
 Protected keys (the first and last, held and stepped keys, ground contacts, a
 loop's wrap) stay.

 @param names : `The rig's joints in the clip's words.`
 @param out : `The rewritten clip, owned, when this returns true.`
 @return `False when no key could go.`
*>
fn bool clip_keys_reduced(Allocator allocator, AnimTemplate source, rig::Skeleton* skeleton,
	String[] names, KeyReduction level, AnimTemplate* out)
{
	usz n = source.keyframes.len;
	if (level == OFF || n <= 2) return false;
	ReductionTolerance tolerance = level.tolerance(skeleton.height());

	float[] key_times = alloc::new_array(mem, float, (sz)n);
	defer alloc::free(mem, key_times);
	foreach (usz k, frame : source.keyframes) key_times[k] = frame.time;
	bool[] protect = protected_samples(mem, source, key_times);
	defer alloc::free(mem, protect);

	// What the clip plays now: at each key, and halfway to the next.
	usz checks = 2 * n - 1;
	rig::Pose[] truth = alloc::new_array(mem, rig::Pose, (sz)checks);
	defer
	{
		foreach (&pose : truth) pose.free(mem);
		alloc::free(mem, truth);
	}
	for (usz c = 0; c < checks; c++)
	{
		float t = c % 2 == 0 ? key_times[c / 2] : 0.5f * (key_times[c / 2] + key_times[c / 2 + 1]);
		truth[c] = source.pose(mem, skeleton, names, t, false, honor_solo: false);
	}

	usz joints = skeleton.len();
	usz[] ends = end_joints(mem, skeleton);
	defer alloc::free(mem, ends);
	ReductionScratch left = {
		.guess = rig::rest_pose(mem, joints),
		.at = alloc::new_array(mem, Vec3, (sz)joints),
		.turn = alloc::new_array(mem, Quaternionf, (sz)joints),
	};
	ReductionScratch right = {
		.guess = rig::rest_pose(mem, joints),
		.at = alloc::new_array(mem, Vec3, (sz)joints),
		.turn = alloc::new_array(mem, Quaternionf, (sz)joints),
	};
	defer
	{
		left.guess.free(mem);
		right.guess.free(mem);
		alloc::free(mem, left.at);
		alloc::free(mem, left.turn);
		alloc::free(mem, right.at);
		alloc::free(mem, right.turn);
	}

	bool[] kept = alloc::new_array(mem, bool, (sz)n);
	defer alloc::free(mem, kept);
	foreach (&k : kept) *k = true;
	AnimKeyframe[] trial_frames = alloc::new_array(mem, AnimKeyframe, (sz)n);
	defer alloc::free(mem, trial_frames);

	// A clip that keys every joint's channels on every key — a generated or baked
	// one — has nothing outside a stretch reaching into it: a dropped key changes the
	// curve only between the kept keys round it, and a smooth curve only two keys
	// further. So its trial is those keys alone rather than the whole clip, which is
	// what keeps a clip of six hundred keys from costing six hundred whole-clip
	// compiles. A loop reads round its seam, so it is always whole.
	bool local = !source.loop && keys_uniform(source);
	usz dropped = 0;
	for (usz k = 1; k + 1 < n; k++)
	{
		if (protect[k]) continue;
		kept[k] = false;
		usz lo = k - 1;
		while (!kept[lo]) lo--;
		usz hi = k + 1;
		while (!kept[hi]) hi++;

		usz from = 0;
		usz to = n - 1;
		if (local)
		{
			from = lo;
			for (usz reach = 0; reach < 2 && from > 0; reach++)
			{
				from--;
				while (from > 0 && !kept[from]) from--;
			}
			to = hi;
			for (usz reach = 0; reach < 2 && to + 1 < n; reach++)
			{
				to++;
				while (to + 1 < n && !kept[to]) to++;
			}
		}

		// A clip that shares the original's curves and skips the dropped keys.
		usz count = 0;
		for (usz i = from; i <= to; i++) if (kept[i]) trial_frames[count++] = source.keyframes[i];
		AnimTemplate trial = source;
		trial.keyframes = trial_frames[:count];
		trial.owned = false;
		// The source's compiled lookup indexes the source's keys, not these.
		trial.tracks = {};
		trial.tracks_compiled = false;
		trial.compile_tracks(mem);

		bool holds = true;
		for (usz c = 2 * lo + 1; c < 2 * hi && holds; c++)
		{
			float t = c % 2 == 0 ? key_times[c / 2] : 0.5f * (key_times[c / 2] + key_times[c / 2 + 1]);
			rig::Pose now = trial.pose(mem, skeleton, names, t, false, honor_solo: false);
			holds = poses_agree(skeleton, ends, &truth[c], &now, tolerance, &left, &right);
			now.free(mem);
		}
		foreach (track : trial.tracks)
		{
			if (track.rotations.len > 0) alloc::free(mem, track.rotations);
			if (track.translations.len > 0) alloc::free(mem, track.translations);
		}
		if (trial.tracks.len > 0) alloc::free(mem, trial.tracks);
		if (holds)
		{
			dropped++;
		}
		else
		{
			kept[k] = true;
		}
	}
	AnimKeyframe[] frames = alloc::new_array(allocator, AnimKeyframe, (sz)(n - dropped));
	usz at = 0;
	for (usz i = 0; i < n; i++)
	{
		if (kept[i]) frames[at++] = keyframe_copy(allocator, source.keyframes[i]);
	}
	AnimTemplate reduced = clip_with_frames(allocator, source, frames, source.duration);

	// Then the joints a kept key does not need. Half the tolerance per channel,
	// since a chain's errors add up at its end, and the whole clip checked after;
	// when that check fails, tighter, and failing that the whole keys alone.
	usz thinned = 0;
	foreach (factor : (float[]){ 0.5f, 0.25f })
	{
		ReductionTolerance per_channel = { .angle = tolerance.angle * factor, .move = tolerance.move * factor, .reach = tolerance.reach };
		AnimKeyframe[] thin;
		usz removed = thin_channels(allocator, source, reduced, skeleton, key_times, per_channel, &thin);
		if (removed == 0) break;
		AnimTemplate trial = reduced;
		trial.keyframes = thin;
		trial.owned = false;
		trial.tracks = {};
		trial.tracks_compiled = false;
		trial.compile_tracks(mem);
		bool holds = true;
		for (usz c = 0; c < checks && holds; c++)
		{
			float t = c % 2 == 0 ? key_times[c / 2] : 0.5f * (key_times[c / 2] + key_times[c / 2 + 1]);
			rig::Pose now = trial.pose(mem, skeleton, names, t, false, honor_solo: false);
			holds = poses_agree(skeleton, ends, &truth[c], &now, tolerance, &left, &right);
			now.free(mem);
		}
		free_tracks(trial);
		if (!holds)
		{
			foreach (&frame : thin) frame.free(allocator);
			alloc::free(allocator, thin);
			continue;
		}
		foreach (&frame : reduced.keyframes) frame.free(allocator);
		alloc::free(allocator, reduced.keyframes);
		reduced.keyframes = thin;
		thinned = removed;
		break;
	}

	if (dropped == 0 && thinned == 0)
	{
		reduced.free(allocator);
		return false;
	}
	*out = reduced;
	return true;
}

<*
 Whether every key of the clip keys the same channels of the same joints, in the
 same order — so the curve at any time depends only on the keys round it.
*>
fn bool keys_uniform(AnimTemplate clip) @local
{
	if (clip.keyframes.len == 0) return false;
	AnimKeyDot[] first = clip.keyframes[0].dots;
	foreach (frame : clip.keyframes)
	{
		if (frame.dots.len != first.len) return false;
		foreach (usz i, dot : frame.dots)
		{
			if (dot.joint_name != first[i].joint_name || dot.channels != first[i].channels) return false;
		}
	}
	return true;
}

// Frees tracks `compile_tracks(mem)` built on a borrowed template.
fn void free_tracks(AnimTemplate clip)
{
	foreach (track : clip.tracks)
	{
		if (track.rotations.len > 0) alloc::free(mem, track.rotations);
		if (track.translations.len > 0) alloc::free(mem, track.translations);
	}
	if (clip.tracks.len > 0) alloc::free(mem, clip.tracks);
}

// One joint's single channel extracted out of a clip's sparse keyframes, so
// `thin_channels` evaluates trial curves by index instead of scanning `frame.dots`
// by joint name on every sample.
struct ChannelKey @local
{
	float time;
	Quaternionf rot;
	Vec3 move;
	AnimInterpolation interpolation;
	AnimEase ease;
	AnimTangents tangents;
	bool plain;
}

fn usz extract_channel_keys(AnimTemplate clip, usz[] indices, String joint, bool rotation, ChannelKey[] out) @local
{
	foreach (usz i, k : indices)
	{
		AnimKeyframe frame = clip.keyframes[k];
		AnimKeyDot dot;
		frame.channel_dot(joint, rotation, &dot);
		AnimInterpolation mode = dot.interpolation(rotation, clip.blend);
		AnimEase ease = dot.ease(rotation);
		out[i] = {
			.time = frame.time,
			.rot = rotation ? quaternion::from_axis_angle{float}(dot.axis.normalize(), dot.angle) : quaternion::IDENTITY,
			.move = dot.move,
			.interpolation = mode,
			.ease = ease,
			.tangents = dot.tangents(rotation),
			.plain = mode != HOLD && ease.none(),
		};
	}
	return indices.len;
}

fn bool channel_endpoints_match(ChannelKey[] keys, bool rotation, bool cyclic, float duration, bool* distinct_terminal) @local
{
	*distinct_terminal = false;
	if (!cyclic || keys.len < 2) return false;
	ChannelKey first = keys[0];
	ChannelKey last = keys[keys.len - 1];
	if (math::abs(first.time) > ANIM_CLOSE_EPSILON || last.time < duration - ANIM_CLOSE_EPSILON) return false;
	bool same = rotation
		? 1.0f - math::abs(first.rot.v.dot(last.rot.v)) <= ANIM_SAME_POSE_EPSILON
		: (first.move - last.move).length() <= ANIM_SAME_POSE_EPSILON;
	if (!same) *distinct_terminal = true;
	return same;
}

fn usz channel_key_at(ChannelKey[] keys, usz[] live, sz ordinal, usz cycle, bool cyclic, float duration, float* time) @local
{
	if (!cyclic)
	{
		usz at = (usz)math::clamp(ordinal, (sz)0, (sz)cycle - 1);
		usz idx = live.len > 0 ? live[at] : at;
		*time = keys[idx].time;
		return idx;
	}
	sz turns = ordinal >= 0 ? ordinal / (sz)cycle : -(((sz)cycle - 1 - ordinal) / (sz)cycle);
	usz at = (usz)(ordinal - turns * (sz)cycle);
	usz idx = live.len > 0 ? live[at] : at;
	*time = keys[idx].time + (float)turns * duration;
	return idx;
}

fn bool channel_span_of(ChannelKey[] keys, usz[] live, bool cyclic, float duration,
	usz cycle, bool distinct_terminal, float time, sz* seg_hint,
	AnimSpan* out, usz* p0, usz* p1, usz* p2, usz* p3) @local
{
	usz count = live.len > 0 ? live.len : keys.len;
	if (count == 0) return false;
	if (count == 1)
	{
		usz only = live.len > 0 ? live[0] : 0;
		*p0 = only; *p1 = only; *p2 = only; *p3 = only;
		out.interpolation = keys[only].interpolation;
		return true;
	}
	if (distinct_terminal && math::abs(time - duration) <= ANIM_CLOSE_EPSILON)
	{
		usz last = live.len > 0 ? live[count - 1] : count - 1;
		*p0 = last; *p1 = last; *p2 = last; *p3 = last;
		out.interpolation = keys[last].interpolation;
		return true;
	}
	if (cycle == 1)
	{
		usz only = live.len > 0 ? live[0] : 0;
		*p0 = only; *p1 = only; *p2 = only; *p3 = only;
		out.interpolation = keys[only].interpolation;
		return true;
	}

	float first_time = keys[live.len > 0 ? live[0] : 0].time;
	float clock = time;
	if (cyclic) { clock -= duration * math::floor((clock - first_time) / duration); }
	else
	{
		float last_time = keys[live.len > 0 ? live[cycle - 1] : cycle - 1].time;
		clock = math::clamp(clock, first_time, last_time);
	}
	sz segments = cyclic ? (sz)cycle : (sz)cycle - 1;
	sz seg = -1;
	if (seg_hint && *seg_hint >= 0 && *seg_hint < segments)
	{
		sz h = *seg_hint;
		float h_lo, h_hi;
		channel_key_at(keys, live, h, cycle, cyclic, duration, &h_lo);
		channel_key_at(keys, live, h + 1, cycle, cyclic, duration, &h_hi);
		if (clock >= h_lo && (clock < h_hi || h == segments - 1))
		{
			seg = h;
		}
		else if (h + 1 < segments && clock >= h_hi)
		{
			float next_hi;
			channel_key_at(keys, live, h + 2, cycle, cyclic, duration, &next_hi);
			if (clock < next_hi || h + 1 == segments - 1) seg = h + 1;
		}
	}
	if (seg < 0)
	{
		sz lo = 0;
		sz hi = segments;
		while (lo < hi)
		{
			sz mid = (lo + hi) / 2;
			float upper;
			channel_key_at(keys, live, mid + 1, cycle, cyclic, duration, &upper);
			if (clock < upper) { hi = mid; } else { lo = mid + 1; }
		}
		seg = lo < segments ? lo : segments - 1;
	}
	if (seg_hint) *seg_hint = seg;
	float t0, t1, t2, t3;
	*p1 = channel_key_at(keys, live, seg, cycle, cyclic, duration, &t1);
	*p2 = channel_key_at(keys, live, seg + 1, cycle, cyclic, duration, &t2);
	*p0 = channel_key_at(keys, live, seg - 1, cycle, cyclic, duration, &t0);
	*p3 = channel_key_at(keys, live, seg + 2, cycle, cyclic, duration, &t3);
	ChannelKey outgoing = keys[*p1];
	ChannelKey arriving = keys[*p2];
	out.interpolation = outgoing.interpolation;
	out.ease = outgoing.ease;
	out.leaving = outgoing.tangents;
	out.arriving = arriving.tangents;
	if (out.leaving.explicit() || out.arriving.explicit()) out.ease = {};
	out.span = t2 - t1;
	out.left = t2 - t0;
	out.right = t3 - t1;
	out.blend = out.span > 0.0f ? math::clamp((clock - t1) / out.span, 0.0f, 1.0f) : 0.0f;
	return true;
}

fn Quaternionf eval_channel_rot(ChannelKey[] keys, usz[] live, bool cyclic, float duration,
	usz cycle, bool distinct_terminal, float time, sz* seg_hint) @local
{
	AnimSpan at;
	usz p0, p1, p2, p3;
	if (!channel_span_of(keys, live, cyclic, duration, cycle, distinct_terminal, time, seg_hint, &at, &p0, &p1, &p2, &p3))
	{
		return quaternion::IDENTITY;
	}
	return at.turn(keys[p0].rot, keys[p1].rot, keys[p2].rot, keys[p3].rot);
}

fn Vec3 eval_channel_move(ChannelKey[] keys, usz[] live, bool cyclic, float duration,
	usz cycle, bool distinct_terminal, float time, sz* seg_hint) @local
{
	AnimSpan at;
	usz p0, p1, p2, p3;
	if (!channel_span_of(keys, live, cyclic, duration, cycle, distinct_terminal, time, seg_hint, &at, &p0, &p1, &p2, &p3))
	{
		return {};
	}
	return at.slide(keys[p0].move, keys[p1].move, keys[p2].move, keys[p3].move);
}

<*
 `reduced`'s keys with every channel key dropped that the curve through its
 neighbours already reproduces: one joint, one channel at a time, against
 `source` — the clip before any reduction — so the error of one drop is never
 the baseline for the next.

 A drop is checked over the stretch it can reach, two of the channel's keys
 either side, since a smooth curve reads past its neighbours; and on a loop
 near its ends, over the whole clip. A track's first and last keys stay, as do
 protected keys, and held or eased ones, and one whose neighbour's segment
 would take over with a different interpolation. A key left with no channel
 goes.

 @param key_times : `The source's key times, which the checks sample at and midway between.`
 @param out : `The keys, owned, when this returns more than zero.`
 @return `How many channel keys went.`
*>
fn usz thin_channels(Allocator allocator, AnimTemplate source, AnimTemplate reduced, rig::Skeleton* skeleton,
	float[] key_times, ReductionTolerance tolerance, AnimKeyframe[]* out) @local
{
	usz n = reduced.keyframes.len;
	if (n <= 2 || key_times.len == 0) return 0;
	float height = skeleton.height() > 0.0f ? skeleton.height() : 1.0f;
	if (keys_linear(source) && keys_linear(reduced)) return thin_linear(allocator, source, reduced, height, tolerance, out);

	usz checks = 2 * key_times.len - 1;
	float[] check_at = alloc::new_array(mem, float, (sz)checks);
	defer alloc::free(mem, check_at);
	for (usz c = 0; c < checks; c++)
	{
		check_at[c] = c % 2 == 0 ? key_times[c / 2] : 0.5f * (key_times[c / 2] + key_times[c / 2 + 1]);
	}

	AnimTemplate truth = source;
	truth.owned = false;
	truth.tracks = {};
	truth.tracks_compiled = false;
	truth.compile_tracks(mem);
	defer free_tracks(truth);

	AnimTemplate probe = reduced;
	probe.owned = false;
	probe.tracks = {};
	probe.tracks_compiled = false;
	probe.compile_tracks(mem);
	defer free_tracks(probe);
	usz tracks = probe.tracks.len;

	float[] times = alloc::new_array(mem, float, (sz)n);
	defer alloc::free(mem, times);
	foreach (usz k, frame : reduced.keyframes) times[k] = frame.time;
	bool[] protect = protected_samples(mem, reduced, times);
	defer alloc::free(mem, protect);

	// Which channel keys went, by key and track: [key * tracks * 2 + track * 2 + channel].
	bool[] gone = alloc::new_array(mem, bool, (sz)(n * tracks * 2));
	defer alloc::free(mem, gone);
	bool truth_cyclic = source.loop && source.duration > 0.0f;
	bool cyclic = reduced.loop && reduced.duration > 0.0f;

	ChannelKey[] reduced_buf = alloc::new_array(mem, ChannelKey, (sz)n);
	ChannelKey[] truth_buf = alloc::new_array(mem, ChannelKey, (sz)source.keyframes.len);
	Quaternionf[] truth_rot = alloc::new_array(mem, Quaternionf, (sz)checks);
	Vec3[] truth_move = alloc::new_array(mem, Vec3, (sz)checks);
	bool[] alive = alloc::new_array(mem, bool, (sz)n);
	usz[] live = alloc::new_array(mem, usz, (sz)n);
	defer
	{
		alloc::free(mem, reduced_buf);
		alloc::free(mem, truth_buf);
		alloc::free(mem, truth_rot);
		alloc::free(mem, truth_move);
		alloc::free(mem, alive);
		alloc::free(mem, live);
	}

	usz removed = 0;
	for (usz t = 0; t < tracks; t++)
	{
		String joint = probe.tracks[t].joint_name;
		for (usz ch = 0; ch < 2; ch++)
		{
			bool rotation = ch == 0;
			usz[] keys = rotation ? probe.tracks[t].rotations : probe.tracks[t].translations;
			usz m = keys.len;
			if (m <= 2) continue;

			ChannelKey[] reduced_keys = reduced_buf[:extract_channel_keys(reduced, keys, joint, rotation, reduced_buf)];
			bool distinct_ends;
			bool same_ends = channel_endpoints_match(reduced_keys, rotation, cyclic, reduced.duration, &distinct_ends);

			usz[] truth_indices = truth.compiled_indices(joint, rotation);
			ChannelKey[] truth_keys = truth_buf[:extract_channel_keys(truth, truth_indices, joint, rotation, truth_buf)];
			bool truth_distinct;
			bool truth_same = channel_endpoints_match(truth_keys, rotation, truth_cyclic, source.duration, &truth_distinct);
			usz truth_cycle = truth_same ? truth_keys.len - 1 : truth_keys.len;
			sz truth_seg = 0;
			for (usz c = 0; c < checks; c++)
			{
				if (rotation)
				{
					truth_rot[c] = eval_channel_rot(truth_keys, {}, truth_cyclic, source.duration, truth_cycle, truth_distinct, check_at[c], &truth_seg);
				}
				else
				{
					truth_move[c] = eval_channel_move(truth_keys, {}, truth_cyclic, source.duration, truth_cycle, truth_distinct, check_at[c], &truth_seg);
				}
			}

			for (usz i = 0; i < m; i++) alive[i] = true;

			for (usz r = 1; r + 1 < m; r++)
			{
				usz key = keys[r];
				if (protect[key]) continue;
				if (!reduced_keys[r].plain) continue;
				usz before = r - 1;
				while (!alive[before]) before--;
				if (!reduced_keys[before].plain || reduced_keys[before].interpolation != reduced_keys[r].interpolation) continue;

				// The stretch this drop can reach: two live keys either side.
				usz lo = before;
				usz reach = 1;
				while (lo > 0 && reach < 2)
				{
					lo--;
					if (alive[lo]) reach++;
				}
				usz hi = r + 1;
				reach = 1;
				while (hi + 1 < m && reach < 2)
				{
					hi++;
					if (alive[hi]) reach++;
				}
				bool whole = cyclic && (lo == 0 || hi == m - 1);
				float from = whole ? -1.0e30f : reduced_keys[lo].time;
				float to = whole ? 1.0e30f : reduced_keys[hi].time;

				alive[r] = false;
				usz count = 0;
				for (usz i = 0; i < m; i++) if (alive[i]) live[count++] = i;
				usz[] live_view = live[:count];
				usz cycle = same_ends ? count - 1 : count;

				usz c_start = 0;
				if (!whole)
				{
					usz cl = 0;
					usz ch_hi = checks;
					while (cl < ch_hi)
					{
						usz mid = (cl + ch_hi) / 2;
						if (check_at[mid] < from) { cl = mid + 1; } else { ch_hi = mid; }
					}
					c_start = cl;
				}

				bool holds = true;
				sz probe_seg = 0;
				for (usz c = c_start; c < checks && holds; c++)
				{
					float at = check_at[c];
					if (!whole && at > to) break;
					if (rotation)
					{
						Quaternionf sample = eval_channel_rot(reduced_keys, live_view, cyclic, reduced.duration, cycle, distinct_ends, at, &probe_seg);
						holds = turn_gap(sample, truth_rot[c]) <= tolerance.angle;
					}
					else
					{
						Vec3 sample = eval_channel_move(reduced_keys, live_view, cyclic, reduced.duration, cycle, distinct_ends, at, &probe_seg);
						holds = (sample - truth_move[c]).length() * height <= tolerance.move;
					}
				}
				if (holds)
				{
					gone[key * tracks * 2 + t * 2 + ch] = true;
					removed++;
				}
				else
				{
					alive[r] = true;
				}
			}
		}
	}
	if (removed == 0) return 0;
	String[] track_names = alloc::new_array(mem, String, (sz)tracks);
	defer alloc::free(mem, track_names);
	foreach (usz t, track : probe.tracks[:tracks]) track_names[t] = track.joint_name;
	*out = keys_without_channels(allocator, reduced, track_names, gone);
	return removed;
}

<*
 `reduced`'s keys with the channel keys `gone` marks left out — indexed
 [key * tracks * 2 + track * 2 + channel], channel 0 the rotation — and a key left
 with no channel dropped. Owned.
*>
fn AnimKeyframe[] keys_without_channels(Allocator allocator, AnimTemplate reduced, String[] track_names, bool[] gone) @local
{
	usz tracks = track_names.len;
	List{AnimKeyframe} kept;
	kept.init(allocator);
	defer kept.free();
	foreach (usz k, frame : reduced.keyframes)
	{
		List{AnimKeyDot} dots;
		dots.init(allocator);
		defer dots.free();
		foreach (dot : frame.dots)
		{
			usz t = 0;
			while (t < tracks && track_names[t] != dot.joint_name) t++;
			bool turns = dot.keys_rotation() && !(t < tracks && gone[k * tracks * 2 + t * 2]);
			bool slides = dot.keys_translation() && !(t < tracks && gone[k * tracks * 2 + t * 2 + 1]);
			if (!turns && !slides) continue;
			AnimKeyDot copy = dot.copy(allocator);
			if (!turns)
			{
				copy.channels = TRANSLATION;
				copy.rotation_interpolation = INHERIT;
				copy.rotation_ease = {};
				copy.rotation_tangents = {};
			}
			else if (!slides)
			{
				copy.channels = ROTATION;
				copy.translation_interpolation = INHERIT;
				copy.translation_ease = {};
				copy.translation_tangents = {};
			}
			dots.push(copy);
		}
		if (dots.len() == 0) continue;
		kept.push({ .time = frame.time, .dots = dots.to_array(allocator) });
	}
	return kept.to_array(allocator);
}

<*
 Whether every key of the clip moves its channels in straight lines: the same
 channels of the same joints on every key (`keys_uniform`), each leaving linearly
 and with no ease, on a clip that does not loop. Then a channel key's drop is
 decided by the straight segment over the gap it leaves alone — what
 `thin_linear` does without evaluating the clip.
*>
fn bool keys_linear(AnimTemplate clip) @local
{
	if (clip.loop || !keys_uniform(clip)) return false;
	foreach (frame : clip.keyframes)
	{
		foreach (dot : frame.dots)
		{
			if (dot.keys_rotation() && (dot.interpolation(true, clip.blend) != LINEAR || !dot.ease(true).none())) return false;
			if (dot.keys_translation() && (dot.interpolation(false, clip.blend) != LINEAR || !dot.ease(false).none())) return false;
		}
	}
	return true;
}

<*
 `thin_channels` for a clip of straight segments (`keys_linear`): each channel
 key, in order, goes when the straight segment from the last key kept to the next
 one stays within tolerance of `source` at every source key and midway between
 them inside it. Read off the keys' own values, with no clip evaluated, so a
 generated clip of six hundred keys thins in a moment rather than minutes.

 @return `How many channel keys went; zero when the reduced keys are not a subset of the source's.`
*>
fn usz thin_linear(Allocator allocator, AnimTemplate source, AnimTemplate reduced, float height,
	ReductionTolerance tolerance, AnimKeyframe[]* out) @local
{
	usz n = reduced.keyframes.len;
	usz s = source.keyframes.len;
	if (n <= 2 || s < n) return 0;
	AnimKeyDot[] layout = reduced.keyframes[0].dots;
	usz tracks = layout.len;
	if (source.keyframes[0].dots.len != tracks) return 0;
	foreach (usz t, dot : layout) if (source.keyframes[0].dots[t].joint_name != dot.joint_name) return 0;

	// Where each kept key is among the source's.
	usz[] at = alloc::new_array(mem, usz, (sz)n);
	defer alloc::free(mem, at);
	usz cursor = 0;
	foreach (usz k, frame : reduced.keyframes)
	{
		while (cursor < s && source.keyframes[cursor].time < frame.time - ANIM_SAME_TIME) cursor++;
		if (cursor >= s || math::abs(source.keyframes[cursor].time - frame.time) > ANIM_SAME_TIME) return 0;
		at[k] = cursor;
	}

	// Every source key's value per track, read once.
	Quaternionf[] turns = alloc::new_array(mem, Quaternionf, (sz)(s * tracks));
	defer alloc::free(mem, turns);
	Vec3[] moves = alloc::new_array(mem, Vec3, (sz)(s * tracks));
	defer alloc::free(mem, moves);
	foreach (usz i, frame : source.keyframes)
	{
		foreach (usz t, dot : frame.dots)
		{
			turns[i * tracks + t] = quaternion::from_axis_angle{float}(dot.axis.normalize(), dot.angle);
			moves[i * tracks + t] = dot.move;
		}
	}

	float[] times = alloc::new_array(mem, float, (sz)n);
	defer alloc::free(mem, times);
	foreach (usz k, frame : reduced.keyframes) times[k] = frame.time;
	bool[] protect = protected_samples(mem, reduced, times);
	defer alloc::free(mem, protect);

	bool[] gone = alloc::new_array(mem, bool, (sz)(n * tracks * 2));
	defer alloc::free(mem, gone);
	usz removed = 0;
	for (usz t = 0; t < tracks; t++)
	{
		for (usz ch = 0; ch < 2; ch++)
		{
			bool rotation = ch == 0;
			if (rotation ? !layout[t].keys_rotation() : !layout[t].keys_translation()) continue;
			usz before = 0;
			for (usz r = 1; r + 1 < n; r++)
			{
				if (protect[r])
				{
					before = r;
					continue;
				}
				usz a = at[before];
				usz b = at[r + 1];
				float from = source.keyframes[a].time;
				float span = source.keyframes[b].time - from;
				bool holds = span > 0.0f;
				for (usz i = a; i < b && holds; i++)
				{
					// The source key itself, then midway to the next.
					for (usz half = 0; half < 2 && holds; half++)
					{
						if (i == a && half == 0) continue;
						float time = half == 0 ? source.keyframes[i].time
							: 0.5f * (source.keyframes[i].time + source.keyframes[i + 1].time);
						float u = (time - from) / span;
						if (rotation)
						{
							Quaternionf truth = half == 0 ? turns[i * tracks + t]
								: slerp_short(turns[i * tracks + t], turns[(i + 1) * tracks + t], 0.5f);
							Quaternionf straight = slerp_short(turns[a * tracks + t], turns[b * tracks + t], u);
							holds = turn_gap(straight, truth) <= tolerance.angle;
						}
						else
						{
							Vec3 truth = half == 0 ? moves[i * tracks + t]
								: (moves[i * tracks + t] + moves[(i + 1) * tracks + t]) * 0.5f;
							Vec3 straight = moves[a * tracks + t] + (moves[b * tracks + t] - moves[a * tracks + t]) * u;
							holds = (straight - truth).length() * height <= tolerance.move;
						}
					}
				}
				if (holds)
				{
					gone[r * tracks * 2 + t * 2 + ch] = true;
					removed++;
				}
				else
				{
					before = r;
				}
			}
		}
	}
	if (removed == 0) return 0;
	String[] track_names = alloc::new_array(mem, String, (sz)tracks);
	defer alloc::free(mem, track_names);
	foreach (usz t, dot : layout) track_names[t] = dot.joint_name;
	*out = keys_without_channels(allocator, reduced, track_names, gone);
	return removed;
}

// ---------------------------------------------------------------------------
// Per-curve keys: which of a baked run's samples one written curve needs.
//
// A baked run keys every joint at every sample, because one joint somewhere
// needed each one: an aimed head, a limb bending against its limit, a smooth
// curve between keys. Most curves need few of them. A still finger is one value
// for the whole clip, and a limb keyed linearly lies on the straight line through
// the samples the head added. glTF lets each curve name its own key times, so a
// file carries each curve's own samples and no others, and plays the same.

<*
 How far a written curve may stray from the samples it was baked to.
*>
struct CurveTolerance
{
	float angle; // radians
	float move;  // model units
}

<*
 What every baked file is written to: below anything visible — a few
 ten-thousandths of a degree a joint, a hundred-thousandth of the rig's height —
 and above float noise. A sample the straight line between its neighbours
 already reproduces goes; every other stays.
*>
fn CurveTolerance baked_curve_tolerance(float height)
{
	float h = height > 0.0f ? height : 1.0f;
	return { .angle = 1.0e-5f, .move = 1.0e-5f * h };
}

// The most samples one kept span may skip, which bounds the check's cost.
const usz CURVE_LONGEST_SPAN @local = 240;

<*
 The angle between two turns, either sign of the quaternion. From the chord
 rather than the dot product, whose acos cannot resolve turns closer than a few
 hundredths of a degree in float.
*>
fn float turn_apart(Quaternionf a, Quaternionf b)
{
	float[<4>] d = a.v.dot(b.v) < 0.0f ? a.v + b.v : a.v - b.v;
	return 4.0f * math::asin(math::min(d.length() * 0.5f, 1.0f));
}

<*
 Whether one curve stays within tolerance of its first value throughout. Pass
 `turns` or `slides` and the other empty.
*>
fn bool curve_holds(Quaternionf[] turns, Vec3[] slides, CurveTolerance tolerance)
{
	foreach (turn : turns) if (turn_apart(turn, turns[0]) > tolerance.angle) return false;
	foreach (slide : slides) if ((slide - slides[0]).length() > tolerance.move) return false;
	return true;
}

// The slerp a glTF reader plays between two keys: the shortest way round, at an
// even pace. Not the stdlib's, which blends in a straight line under about 36
// degrees and drifts from the slerp by far more than this tolerance.
fn Quaternionf curve_slerp(Quaternionf a, Quaternionf b, float f) @local
{
	float[<4>] p = a.v;
	float[<4>] q = a.v.dot(b.v) < 0.0f ? -b.v : b.v;
	// The angle from the chord and the sum, which stay precise where an acos of
	// the dot does not.
	float angle = 2.0f * math::atan2((p - q).length(), (p + q).length());
	float s = math::sin(angle);
	if (s < 1.0e-6f) return { .v = (p + (q - p) * f).normalize() };
	return { .v = ((p * math::sin((1.0f - f) * angle) + q * math::sin(f * angle)) / s).normalize() };
}

// Whether every sample strictly between `from` and `to` lies within tolerance of
// the straight line between those two: a lerp for slides, and for turns the
// slerp a glTF reader plays.
fn bool curve_span_holds(float[] times, Quaternionf[] turns, Vec3[] slides, usz from, usz to,
	CurveTolerance tolerance) @local
{
	float width = times[to] - times[from];
	for (usz k = from + 1; k < to; k++)
	{
		float f = width > 0.0f ? (times[k] - times[from]) / width : 0.0f;
		if (turns.len > 0)
		{
			Quaternionf guess = curve_slerp(turns[from], turns[to], f);
			if (turn_apart(guess, turns[k]) > tolerance.angle) return false;
		}
		if (slides.len > 0)
		{
			Vec3 guess = slides[from] + (slides[to] - slides[from]) * f;
			if ((guess - slides[k]).length() > tolerance.move) return false;
		}
	}
	return true;
}

<*
 The samples of one baked curve a file has to carry, as ascending indices into
 `times`. Pass `turns` or `slides`, one value per time, and the other empty.

 With `thin`, a sample goes when the straight line between the kept samples
 around it reproduces it within `tolerance`. The first and last always stay, so
 the curve keeps the clip's span. A step's two sides survive on their own: the
 line across a jump misses the sample before it.

 With `may_hold`, a curve that never strays from its first value keeps that one
 alone, which a reader holds for the whole clip (glTF's clamp, and
 `sample_at`'s). The caller allows it only when some other curve of the clip
 moves, because the moving curves are what carry the clip's length.

 @return `Empty when every sample is needed, which is also what the writers take for "all of them". The caller owns the result.`
*>
fn usz[] curve_keys(Allocator allocator, float[] times, Quaternionf[] turns, Vec3[] slides,
	CurveTolerance tolerance, bool may_hold, bool thin = true)
{
	usz n = times.len;
	if (n <= 1 || (turns.len != n && slides.len != n)) return {};
	if (may_hold && curve_holds(turns, slides, tolerance)) return alloc::new_array(allocator, usz, 1);
	if (!thin || n <= 2) return {};

	List{usz} kept;
	kept.init(allocator);
	defer kept.free();
	kept.push(0);
	usz anchor = 0;
	for (usz candidate = 1; candidate + 1 < n; candidate++)
	{
		if (candidate + 1 - anchor > CURVE_LONGEST_SPAN
			|| !curve_span_holds(times, turns, slides, anchor, candidate + 1, tolerance))
		{
			kept.push(candidate);
			anchor = candidate;
		}
	}
	kept.push(n - 1);
	if ((usz)kept.len() == n) return {};
	return kept.to_array(allocator);
}

<*
 Whether any joint of a baked run moves beyond `tolerance` from where it starts:
 what lets a writer hold the still curves at one key.
*>
fn bool samples_move(rig::Pose[] posed, usz joints, CurveTolerance tolerance)
{
	for (usz k = 1; k < posed.len; k++)
	{
		for (usz j = 0; j < joints; j++)
		{
			if (turn_apart(posed[k].rotations[j], posed[0].rotations[j]) > tolerance.angle) return true;
			if ((posed[k].offsets[j] - posed[0].offsets[j]).length() > tolerance.move) return true;
		}
	}
	return false;
}

<*
 Whether two key lists name the same samples. Empty is "every sample", so it
 matches only another empty one.
*>
fn bool same_keys(usz[] a, usz[] b)
{
	if (a.len != b.len) return false;
	foreach (usz i, k : a) if (b[i] != k) return false;
	return true;
}

// Every channel a clip keys, counting a joint keyed on both as two.
fn usz channel_keys(AnimTemplate clip)
{
	usz count = 0;
	foreach (frame : clip.keyframes)
	{
		foreach (dot : frame.dots) count += (usz)(dot.keys_rotation() ? 1 : 0) + (usz)(dot.keys_translation() ? 1 : 0);
	}
	return count;
}
