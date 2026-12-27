<*
 Clip pins: delegates pin types, window logic, and analytic 2-bone + CCD IK solver to `rig.c3l`,
 keeping `AnimTemplate` rewriters and mirroring helpers here.
*>
module crig;

import rig;
import std::math;
import std::sort;

alias AnimPin = rig::PinSpec;

const usz IK_RUN_MAX = rig::IK_RUN_MAX;
const uint PIN_PASSES = rig::PIN_PASSES;
const float PIN_MAX_STEP = rig::PIN_MAX_STEP;
const float PIN_TOLERANCE = rig::PIN_TOLERANCE;
const float PIN_REACH_COMFORT = rig::PIN_REACH_COMFORT;
const float PIN_SEED_BEND = rig::PIN_SEED_BEND;
const float PIN_STRAIGHT = rig::PIN_STRAIGHT;
const usz POSE_JOINT_STEPS = 12;

fn AnimPin pin_defaults(Allocator allocator, String joint, Vec3 at, float from, float to)
	=> rig::pin_defaults(allocator, joint, at, from, to);

fn bool pins_overlap(AnimPin* a, AnimPin* b) => rig::pins_overlap(a, b);
fn void free_pins(Allocator allocator, AnimPin[] pins) => rig::free_pins(allocator, pins);

fn AnimPin[] pins_copy(Allocator allocator, AnimPin[] source, float scale = 1.0f, float shift = 0.0f, float limit = -1.0f)
	=> rig::pins_copy(allocator, source, scale, shift, limit);

fn AnimPin[] pins_cut(Allocator allocator, AnimPin[] source, float start, float end)
	=> rig::pins_cut(allocator, source, start, end);

fn AnimPin[] pins_mirrored(Allocator allocator, AnimPin[] source)
{
	AnimPin[] out = pins_copy(allocator, source);
	foreach (&pin : out)
	{
		pin.joint = twin_or_same(allocator, pin.joint);
		pin.relative_to = twin_or_same(allocator, pin.relative_to);
		pin.at.x = -pin.at.x;
		pin.travel.x = -pin.travel.x;
		pin.orient = reflected_rotation(pin.orient);
	}
	return out;
}

fn sz pin_index_of(AnimPin[] pins, String joint) => rig::pin_index_of(pins, joint);

fn sz pin_index_at(AnimPin[] pins, String joint, float time, float duration, bool loop)
	=> rig::pin_index_at(pins, joint, time, duration, loop);

fn sz pin_index_overlapping(AnimPin[] pins, String joint, float from, float to)
	=> rig::pin_index_overlapping(pins, joint, from, to);

fn bool pin_plays(AnimPin* pin) @local => rig::pin_plays(pin);

fn AnimTemplate clip_with_pins(Allocator allocator, AnimTemplate source, AnimPin[] next)
{
	AnimTemplate clip = clip_copy(allocator, source);
	free_pins(allocator, clip.pins);
	clip.pins = next;
	return clip;
}

fn AnimTemplate clip_with_pin_at(Allocator allocator, AnimTemplate source, sz at, AnimPin pin)
{
	AnimPin[] next = alloc::new_array(allocator, AnimPin, (sz)(source.pins.len + 1));
	usz write;
	bool placed;
	foreach (usz i, &held : source.pins)
	{
		if ((sz)i == at)
		{
			next[write++] = pin;
			placed = true;
			continue;
		}
		if (held.joint == pin.joint && pins_overlap(held, &pin)) continue;
		next[write++] = held.copy(allocator);
	}
	if (!placed) next[write++] = pin;
	AnimPin[] kept = alloc::new_array(allocator, AnimPin, (sz)write);
	foreach (usz i, held : next[:write]) kept[i] = held;
	alloc::free(allocator, next);
	return clip_with_pins(allocator, source, kept);
}

fn AnimTemplate clip_without_pin_at(Allocator allocator, AnimTemplate source, sz at)
{
	if (at < 0 || (usz)at >= source.pins.len) return clip_copy(allocator, source);
	AnimPin[] next = alloc::new_array(allocator, AnimPin, (sz)(source.pins.len - 1));
	usz write;
	foreach (usz i, &held : source.pins)
	{
		if ((sz)i == at) continue;
		next[write++] = held.copy(allocator);
	}
	return clip_with_pins(allocator, source, next);
}

fn AnimTemplate clip_without_pin(Allocator allocator, AnimTemplate source, String joint)
{
	usz kept;
	foreach (&held : source.pins) if (held.joint != joint) kept++;
	if (kept == source.pins.len) return clip_copy(allocator, source);
	AnimPin[] next = alloc::new_array(allocator, AnimPin, (sz)kept);
	usz write;
	foreach (&held : source.pins) if (held.joint != joint) next[write++] = held.copy(allocator);
	return clip_with_pins(allocator, source, next);
}

fn AnimTemplate clip_copy_without_pins(Allocator allocator, AnimTemplate source)
{
	AnimTemplate out = clip_copy(allocator, source);
	free_pins(allocator, out.pins);
	out.pins = {};
	return out;
}

fn bool AnimTemplate.plays_pins(&self)
{
	foreach (&pin : self.pins) if (pin_plays(pin)) return true;
	return false;
}

fn bool AnimTemplate.plays_live_layers(&self) => self.plays_pins() || self.plays_paths() || self.plays_aims();
fn bool AnimTemplate.plays_holds(&self) => self.plays_pins() || self.plays_paths();

fn float[] pin_sample_times(Allocator allocator, AnimTemplate* clip, float[] times)
{
	if (!clip.plays_pins()) return times;
	float[] merged = alloc::new_array(allocator, float, (sz)(times.len + clip.pins.len * 6));
	usz used;
	foreach (time : times) merged[used++] = time;
	alloc::free(allocator, times);
	sort::quicksort(merged[:used]);
	foreach (&pin : clip.pins)
	{
		if (!pin_plays(pin)) continue;
		float[6] edges = {
			pin.from, pin.to, pin.from + pin.blend, pin.to - pin.blend,
			pin.blend > 0.0f ? pin.from : pin.from - ANIM_SAME_TIME * 2.0f,
			pin.blend > 0.0f ? pin.to : pin.to + ANIM_SAME_TIME * 2.0f,
		};
		foreach (edge : edges)
		{
			if (edge < 0.0f || edge > clip.duration) continue;
			bool near;
			for (usz j = 0; j < used; j++)
			{
				if (math::abs(merged[j] - edge) < ANIM_SAME_TIME) { near = true; break; }
			}
			if (!near && used < merged.len) merged[used++] = edge;
		}
	}
	sort::quicksort(merged[:used]);
	float[] out = alloc::new_array(allocator, float, (sz)used);
	foreach (usz i, time : merged[:used]) out[i] = time;
	alloc::free(allocator, merged);
	return out;
}

fn usz pin_run(rig::Skeleton* skeleton, usz joint, usz[] out) => rig::pin_run(skeleton, joint, out);

fn float pin_reach(
	Allocator allocator,
	rig::Skeleton* skeleton,
	rig::Pose* pose,
	usz[] run,
	usz tip,
	Vec3 target,
	float tolerance,
	AimClamp clamp = null,
	void* ctx = null)
	=> rig::pin_reach(allocator, skeleton, pose, run, tip, target, tolerance, clamp, ctx);

fn void pin_hold_rotation(
	Allocator allocator,
	rig::Skeleton* skeleton,
	rig::Pose* pose,
	usz joint,
	Quaternionf held,
	AimClamp clamp = null,
	void* ctx = null)
	=> rig::pin_hold_rotation(allocator, skeleton, pose, joint, held, clamp, ctx);

fn bool pin_reference_allowed(rig::Skeleton* skeleton, usz joint, usz reference)
	=> rig::pin_reference_allowed(skeleton, joint, reference);

fn void pin_pose(
	Allocator allocator,
	rig::Skeleton* skeleton,
	String[] names,
	AnimPin[] pins,
	float time,
	float duration,
	bool loop,
	rig::Pose* pose,
	float scale,
	AimClamp clamp = null,
	void* ctx = null)
	=> rig::pin_pose(allocator, skeleton, names, pins, time, duration, loop, pose, scale, clamp, ctx);

fn void pin_mark_turned(rig::Skeleton* skeleton, String[] names, AnimTemplate* clip, bool[] turned)
{
	path_mark_turned(skeleton, names, clip, turned);
	foreach (&pin : clip.pins)
	{
		if (!pin_plays(pin)) continue;
		foreach (usz j, name : names)
		{
			if (j >= skeleton.len() || name != pin.joint) continue;
			if (pin.rotation) turned[j] = true;
			if (pin.position)
			{
				usz[IK_RUN_MAX] run;
				usz count = pin_run(skeleton, j, run[..]);
				for (usz k = 0; k < count; k++) turned[run[k]] = true;
			}
			break;
		}
	}
}
