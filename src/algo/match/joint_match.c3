<*
 Matching a source rig onto a `Preset` body plan, delegating name-free shape matching to `rig.c3l`.
*>
module crig;

import rig;
import std::math;
import std::math::vector;

const float MATCH_POSITION_WEIGHT = rig::MATCH_POSITION_WEIGHT;
const float MATCH_MIN_AGREEMENT = rig::MATCH_MIN_AGREEMENT;
const float MATCH_FLAT @local = 1.0e-6f;
const float MATCH_HAND_REACH @local = 0.16f;

alias MatchShape = rig::MatchShape;
alias JointMatch = rig::JointMatch;

fn MatchShape preset_shape(Allocator allocator, Preset plan)
{
	Vec3 aspect = plan_aspect(plan);
	MatchShape shape = {
		.at = alloc::new_array(allocator, Vec3, (sz)plan.dots.len),
		.parent = alloc::new_array(allocator, int, (sz)plan.dots.len),
		.optional = alloc::new_array(allocator, bool, (sz)plan.dots.len),
	};
	foreach (usz i, dot : plan.dots)
	{
		shape.at[i] = { dot.at.x * aspect.x, dot.at.y * aspect.y, dot.at.z * aspect.z };
		shape.parent[i] = dot.parent;
		shape.optional[i] = dot.optional;
	}
	return shape;
}

fn Vec3 plan_aspect(Preset plan) @local
{
	Vec3 extent = plan.extent;
	if (extent.x <= MATCH_FLAT || extent.y <= MATCH_FLAT || extent.z <= MATCH_FLAT)
	{
		return { 1, 1, 1 };
	}
	return extent;
}

fn void free_preset_shape(Allocator allocator, MatchShape shape)
{
	if (shape.at.len > 0) alloc::free(allocator, shape.at);
	if (shape.parent.len > 0) alloc::free(allocator, shape.parent);
	if (shape.moved.len > 0) alloc::free(allocator, shape.moved);
	if (shape.optional.len > 0) alloc::free(allocator, shape.optional);
	if (shape.trimmed.len > 0) alloc::free(allocator, shape.trimmed);
}

fn JointMatch match_preset(Allocator allocator, MatchShape source, Preset plan)
{
	PresetDot[] inferred = inferred_hands(allocator, plan);
	defer if (inferred.len > 0) alloc::free(allocator, inferred);
	if (inferred.len > 0) plan.dots = inferred;

	MatchShape full = preset_shape(allocator, plan);
	JointMatch whole = match_shapes(allocator, source, full);
	free_preset_shape(allocator, full);

	usz spare = 0;
	foreach (dot : plan.dots)
	{
		if (dot.optional) spare++;
	}
	if (spare == 0) return whole;

	usz[] back;
	MatchShape core = required_shape(allocator, plan, &back);
	JointMatch plain = match_shapes(allocator, source, core);
	free_preset_shape(allocator, core);

	foreach (usz j, int d : plain.dot)
	{
		if (d >= 0) plain.dot[j] = (int)back[(usz)d];
	}
	alloc::free(allocator, back);

	if (plain.matched > whole.matched || (plain.matched == whole.matched && whole.extra == 0))
	{
		whole.free(allocator);
		return plain;
	}
	plain.free(allocator);
	return whole;
}

fn PresetDot[] inferred_hands(Allocator allocator, Preset plan) @local
{
	usz count = plan.dots.len;
	foreach (dot : plan.dots)
	{
		if (dot.optional) return {};
	}
	if (count == 0) return {};

	Vec3 aspect = plan_aspect(plan);
	float figure = aspect.max();
	Vec3[] at = alloc::new_array(allocator, Vec3, (sz)count);
	usz[] kids = alloc::new_array(allocator, usz, (sz)count);
	float[] reach = alloc::new_array(allocator, float, (sz)count);
	bool[] branched = alloc::new_array(allocator, bool, (sz)count);
	bool[] hand = alloc::new_array(allocator, bool, (sz)count);
	defer
	{
		alloc::free(allocator, at);
		alloc::free(allocator, kids);
		alloc::free(allocator, reach);
		alloc::free(allocator, branched);
		alloc::free(allocator, hand);
	}

	foreach (usz i, dot : plan.dots)
	{
		at[i] = { dot.at.x * aspect.x, dot.at.y * aspect.y, dot.at.z * aspect.z };
		if (dot.parent >= 0 && (usz)dot.parent < count) kids[(usz)dot.parent]++;
	}

	for (usz i = count; i > 0; i--)
	{
		usz d = i - 1;
		if (kids[d] > 1) branched[d] = true;
		int up = plan.dots[d].parent;
		if (up < 0 || (usz)up >= count) continue;
		float here = reach[d] + (at[d] - at[(usz)up]).length();
		reach[(usz)up] = math::max(reach[(usz)up], here);
		if (branched[d]) branched[(usz)up] = true;
	}

	bool found = false;
	for (usz d = 0; d < count; d++)
	{
		if (kids[d] < 3 || reach[d] >= figure * MATCH_HAND_REACH) continue;
		bool fans = true;
		foreach (usz c, dot : plan.dots)
		{
			if (dot.parent == (int)d && branched[c]) fans = false;
		}
		if (!fans) continue;
		hand[d] = true;
		found = true;
	}
	if (!found) return {};

	PresetDot[] out = alloc::new_array(allocator, PresetDot, (sz)count);
	out[:count] = plan.dots[:count];
	bool[] below = alloc::new_array(allocator, bool, (sz)count);
	defer alloc::free(allocator, below);
	foreach (usz i, dot : plan.dots)
	{
		if (dot.parent < 0 || (usz)dot.parent >= count) continue;
		below[i] = hand[(usz)dot.parent] || below[(usz)dot.parent];
		out[i].optional = below[i];
	}
	return out;
}

fn MatchShape required_shape(Allocator allocator, Preset plan, usz[]* back) @local
{
	usz count = 0;
	foreach (dot : plan.dots)
	{
		if (!dot.optional) count++;
	}

	MatchShape shape = {
		.at = alloc::new_array(allocator, Vec3, (sz)count),
		.parent = alloc::new_array(allocator, int, (sz)count),
		.trimmed = alloc::new_array(allocator, bool, (sz)count),
	};
	usz[] full = alloc::new_array(allocator, usz, (sz)count);

	int[] stands_for = alloc::new_array(allocator, int, (sz)plan.dots.len);
	defer alloc::free(allocator, stands_for);

	Vec3 aspect = plan_aspect(plan);
	usz next = 0;
	foreach (usz i, dot : plan.dots)
	{
		int up = dot.parent >= 0 ? stands_for[(usz)dot.parent] : -1;
		if (dot.optional)
		{
			stands_for[i] = up;
			if (up >= 0) shape.trimmed[(usz)up] = true;
			continue;
		}
		stands_for[i] = (int)next;
		shape.at[next] = { dot.at.x * aspect.x, dot.at.y * aspect.y, dot.at.z * aspect.z };
		shape.parent[next] = up;
		full[next] = i;
		next++;
	}

	*back = full;
	return shape;
}

fn JointMatch match_shapes(Allocator allocator, MatchShape source, MatchShape plan)
	=> rig::match_shapes(allocator, source, plan);
