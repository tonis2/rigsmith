<*
 Root motion: where a clip's travel lives.

 A walk can carry the figure forward on its hips (the usual authored form), on a
 dedicated root joint under the hips (what a game engine reads as root motion),
 or not at all (in place, for an engine that moves the character itself).

 **Travel** is the straight line from where the hips start to where they are at
 the clip's last key, spread evenly over time, the same rule import uses to take
 a walk off the treadmill. Sway and bob around that line stay on the hips.
 Across the ground plane always; height and turning (yaw about the vertical)
 only when asked.
**Pinned** travel is not a line: the hips are held over where they start at
every moment, so a walk that speeds up, curves or comes back stays on the spot.

 **The root joint** is a skeleton root with a single child (the hips) that sits
 near the floor below it, or one named like "root". A rig without one can be
 made in place but has nothing to carry root motion.

 Two uses share `move_root_in_pose`: the export applies it to every baked sample
 (exact, the project clip untouched), and `clip_root_moved` rewrites the clip's
 own keys for the Animations menu.
*>
module crig;

import rig;
import std::math;
import std::math::vector;
import std::math::quaternion;
import std::collections::list;

alias RootMotionMode = rig::RootMotionMode;
alias RootMotionPolicy = rig::RootMotionPolicy;
alias MotionRoots = rig::MotionRoots;
alias RootTravel = rig::RootTravel;

enum RootMotionOutcome : char
{
	MOVED,
	NO_TRAVEL,     // nothing to move: already in place, or already on the root joint
	NO_ROOT_JOINT, // ON_ROOT on a rig without one
	NO_KEYS,       // a clip too short to travel
	UNNAMED,       // a joint the change has to key has no name
}

const float ROOT_JOINT_FLOOR @local = rig::ROOT_JOINT_FLOOR;
const float ROOT_JOINT_BELOW_HIPS @local = rig::ROOT_JOINT_BELOW_HIPS;

fn MotionRoots motion_roots(rig::Skeleton* skeleton, String[] names = {})
	=> rig::motion_roots(skeleton, names);

fn void world_of(rig::Skeleton* skeleton, rig::Pose* pose, usz joint, Vec3* at, Quaternionf* turn)
	=> rig::joint_world(skeleton, pose, joint, at, turn);

fn RootTravel measure_root_travel(rig::Skeleton* skeleton, MotionRoots roots, rig::Pose* first,
	rig::Pose* last, float until, RootMotionPolicy policy)
	=> rig::measure_root_travel(skeleton, roots, first, last, until, policy);

fn void move_root_in_pose(rig::Skeleton* skeleton, rig::Pose* pose, MotionRoots roots,
	RootMotionMode mode, RootTravel travel, float t)
	=> rig::move_root_in_pose(skeleton, pose, roots, mode, travel, t);

// The joints whose keys a root-motion change rewrites.
fn usz[] root_motion_joints(Allocator allocator, rig::Skeleton* skeleton, MotionRoots roots) @local
{
	List{usz} out;
	out.init(allocator);
	defer out.free();
	if (roots.root < 0)
	{
		if (roots.hips >= 0) out.push((usz)roots.hips);
	}
	else
	{
		out.push((usz)roots.root);
		for (usz j = 0; j < skeleton.len(); j++)
		{
			if (skeleton.parents[j] == (int)roots.root) out.push(j);
		}
	}
	return out.to_array(allocator);
}

// Seconds over which a clip's travel is spread: up to its last key.
fn float travel_until(AnimTemplate clip)
{
	if (clip.keyframes.len == 0) return 0.0f;
	return math::min(clip.keyframes[clip.keyframes.len - 1].time, clip.duration);
}

<*
 The clip with its travel moved, rewritten as keys.

 The root joint (or the hips on a rig without one) and the root's children are
 keyed at every time any of them was keyed, plus the start and the last key, with
 the values `move_root_in_pose` gives the sampled pose there. Between keys the
 clip's own interpolation carries the new values, so an eased or smooth span
 follows its travel closely rather than exactly. With turning, rotation keys are
 carried back into the clip's own bone frame.

 @param names : `The rig's joints in the clip's words.`
 @param out : `The rewritten clip, owned, when this returns MOVED.`
*>
fn RootMotionOutcome clip_root_moved(Allocator allocator, AnimTemplate source, rig::Skeleton* skeleton,
	String[] names, RootMotionPolicy policy, AnimTemplate* out)
{
	if (!policy.active()) return NO_TRAVEL;
	MotionRoots roots = motion_roots(skeleton, names);
	if (roots.hips < 0) return NO_KEYS;
	if (policy.mode == ON_ROOT && roots.root < 0) return NO_ROOT_JOINT;
	float until = travel_until(source);
	if (until <= 0.0f) return NO_KEYS;

	usz[] moved = root_motion_joints(mem, skeleton, roots);
	defer alloc::free(mem, moved);
	foreach (j : moved)
	{
		if (j >= names.len || names[j].len == 0) return UNNAMED;
	}

	// Sampled at every key: off compiled tracks, or each sample walks the whole
	// clip. A clip fresh out of another rewrite (a smoothing) has none yet.
	AnimTemplate probe = source;
	bool compiled_here = !source.tracks_compiled;
	if (compiled_here)
	{
		probe.owned = false;
		probe.tracks = {};
		probe.compile_tracks(mem);
	}
	defer if (compiled_here) free_tracks(probe);

	float height = skeleton.height();
	rig::Pose first = probe.pose(mem, skeleton, names, 0.0f, false);
	defer first.free(mem);
	rig::Pose last = probe.pose(mem, skeleton, names, until, false);
	defer last.free(mem);
	RootTravel travel = measure_root_travel(skeleton, roots, &first, &last, until, policy);
	// Pinned, an out-and-back walk ends where it began, so look at every key.
	bool moves = travel.moves(height, policy.mode);

	// Every time one of the moved joints is keyed, and the two ends of the travel.
	List{float} times;
	times.init(mem);
	defer times.free();
	times.push(0.0f);
	foreach (frame : source.keyframes)
	{
		bool keyed = false;
		foreach (dot : frame.dots)
		{
			foreach (j : moved) if (dot.joint_name == names[j]) keyed = true;
		}
		if (keyed || math::abs(frame.time - until) < ANIM_SAME_TIME) times.push(frame.time);
	}
	times.push(until);
	if (!moves && travel.pinned)
	{
		float least = math::max(height, 1.0e-6f) * 1.0e-4f;
		foreach (t : times.array_view())
		{
			rig::Pose pose = probe.pose(mem, skeleton, names, t, false);
			defer pose.free(mem);
			if (travel.strays(skeleton, roots, &pose, policy.mode) > least) { moves = true; break; }
		}
	}
	if (!moves) return NO_TRAVEL;

	Vec3[] bones = skeleton.bone_directions(mem);
	defer if (bones.len > 0) alloc::free(mem, bones);
	float unit = height > 0.0f ? height : 1.0f;

	// The bone each moved joint's keys were recorded against, looked up once.
	Vec3[] source_bones = alloc::new_array(mem, Vec3, (sz)moved.len);
	defer alloc::free(mem, source_bones);
	if (policy.turning)
	{
		foreach (usz i, j : moved) source_bones[i] = clip_bone_of(source, names[j]);
	}

	List{AnimKeyframe} keys;
	keys.init(mem, (sz)times.len());
	defer keys.free();
	float previous = -1.0f;
	foreach (t : times.array_view())
	{
		if (previous >= 0.0f && math::abs(t - previous) < ANIM_SAME_TIME) continue;
		previous = t;
		rig::Pose pose = probe.pose(mem, skeleton, names, t, false);
		defer pose.free(mem);
		move_root_in_pose(skeleton, &pose, roots, policy.mode, travel, t);

		AnimKeyDot[] dots = alloc::new_array(allocator, AnimKeyDot, (sz)moved.len);
		Quaternionf root_authored = quaternion::IDENTITY;
		foreach (usz i, j : moved)
		{
			AnimKeyDot dot = {
				.joint_name = names[j].copy(allocator),
				.channels = policy.turning ? BOTH : TRANSLATION,
				.move = pose.offsets[j] / unit,
			};
			if (policy.turning)
			{
				Vec3 source_bone = source_bones[i];
				Quaternionf onto = bone_carry(source_bone, j < bones.len ? bones[j] : (Vec3){});
				Quaternionf authored;
				if (skeleton.parents[j] < 0)
				{
					authored = onto.invert().mul(pose.rotations[j]).mul(onto).normalize();
					root_authored = authored;
				}
				else
				{
					usz parent = (usz)skeleton.parents[j];
					Quaternionf carried = pose.rotations[parent].mul(pose.rotations[j]);
					authored = root_authored.invert()
						.mul(onto.invert().mul(carried).mul(onto)).normalize();
				}
				axis_angle_of(authored, &dot.axis, &dot.angle);
				dot.bone = source_bone;
			}
			dots[i] = dot;
		}
		keys.push({ .time = t, .dots = dots });
	}
	AnimTemplate current = clip_with_keys(allocator, source, keys.to_array(allocator));
	current.duration = source.duration;
	// Made in place, the walk keeps the stride it took off.
	if (policy.mode == IN_PLACE) current.travel = travel_taken(source.travel, travel.hips_shift, until, height);
	*out = current;
	return MOVED;
}

<*
 The travel a clip made in place keeps: the hips' shift across the floor it took
 off over `until` seconds, or what it kept before when that shift is nothing.
*>
fn AnimTravel travel_taken(AnimTravel before, Vec3 shift, float until, float height)
{
	float flat = math::sqrt(shift.x * shift.x + shift.z * shift.z);
	float unit = height > 0.0f ? height : 1.0f;
	if (until <= 0.0f || flat <= unit * 1.0e-4f) return before;
	return { flat / unit, flat / unit / until };
}

<*
 How far a clip still carries its hips across the floor, as Make in place would
 take it off: zero for a clip that stays where it starts.

 @param [&in] skeleton
 @param names : "The rig's joints in the clip's words"
*>
fn AnimTravel clip_travel(rig::Skeleton* skeleton, String[] names, AnimTemplate clip)
{
	MotionRoots roots = motion_roots(skeleton, names);
	float until = travel_until(clip);
	if (roots.hips < 0 || until <= 0.0f) return {};
	rig::Pose first = clip.pose(mem, skeleton, names, 0.0f, false);
	defer first.free(mem);
	rig::Pose last = clip.pose(mem, skeleton, names, until, false);
	defer last.free(mem);
	RootTravel travel = measure_root_travel(skeleton, roots, &first, &last, until, { .mode = IN_PLACE });
	return travel_taken({}, travel.hips_shift, until, skeleton.height());
}

// The bone direction a clip recorded for a joint, or zero when it recorded none.
fn Vec3 clip_bone_of(AnimTemplate clip, String joint) @local
{
	foreach (frame : clip.keyframes)
	{
		foreach (dot : frame.dots)
		{
			if (dot.joint_name == joint && dot.bone.length_sq() > 1.0e-12f) return dot.bone;
		}
	}
	return {};
}

<*
 Whether this rig has a root joint under the hips to carry travel.
*>
fn bool has_root_joint(RigDocument* doc, rig::TriMesh* geometry, rig::MeshShells* shells)
{
	RigView? opened = open_rig(doc, geometry, shells, mem);
	if (catch opened) return false;
	RigView view = opened;
	defer view.free(mem);
	return motion_roots(&view.skeleton, view.names).root >= 0;
}
