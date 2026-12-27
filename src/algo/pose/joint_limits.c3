<*
 Per-joint rotation-limit data and the bone-local frame that gives X/Y/Z a
 meaning.

 A pose is still stored as a quaternion. These three axes are an editing frame,
 not glTF's quaternion components and not a second pose representation. The
 frame is expressed in model space at rest; a posing caller carries it by the
 parent's world rotation before decomposing or constraining a local turn.

 The three angles are a swing and a twist, not Euler angles: X and Z are the swing
 across the bone (where the bone points) and Y is the twist about it. See
 `joint_angles_from_rotation`.

 Limits are sparse and dot-keyed in `RigDocument`. An absent entry means the
 joint is entirely free, whatever angle it is turned to. Once limits are active,
 each axis either moves inside its range or stays at its locked value. Keeping
 that distinction explicit avoids pretending that an active table is the same
 thing as unconstrained quaternion motion.
*>
module crig;

import rig;
import std::math;

alias JointRotationAxis = rig::JointRotationAxis;
alias JointAxisLimit = rig::JointAxisLimit;

<*
 Everything authored for one joint's rotation constraints.

 `constrained` is separate from the axis values. Without it, all quaternion
 motion is free and a rotation is handed back as given, not rebuilt from its
 angles.

 A fork cannot infer which child defines the bone. `primary_child` records that
 choice by dot id. `saved_frame`, when present, is an explicit rest/model-space
 frame and wins over topology; it is what a later frame-edit gizmo will write.
*>
struct JointRotationLimits
{
	uint dot_id;
	JointAxisLimit[3] axes;
	bool constrained;
	uint primary_child;
	Quaternionf saved_frame;
	bool has_saved_frame;
}

<*
 The value returned for a joint with no stored settings.

 The axis rows are useful defaults for a panel, but `constrained` stays false:
 no decomposition or clamp is allowed to change a quaternion until the user
 actually enables limits.
*>
fn JointRotationLimits unconstrained_rotation(uint dot_id)
{
	JointRotationLimits out = {
		.dot_id = dot_id,
		.constrained = false,
		.saved_frame = quaternion::IDENTITY,
	};
	foreach (&axis : out.axes)
	{
		*axis = {
			.allowed = true,
			.minimum = -(float)math::PI,
			.maximum = (float)math::PI,
			.locked = 0.0f,
		};
	}
	return out;
}

fn bool JointRotationLimits.same(self, JointRotationLimits other)
{
	if (self.dot_id != other.dot_id || self.constrained != other.constrained
		|| self.primary_child != other.primary_child
		|| self.has_saved_frame != other.has_saved_frame) return false;
	if (self.has_saved_frame && self.saved_frame.v != other.saved_frame.v) return false;
	for (usz i = 0; i < 3; i++) if (!self.axes[i].same(other.axes[i])) return false;
	return true;
}

fn bool JointRotationLimits.valid(self)
{
	foreach (axis : self.axes) if (!axis.valid()) return false;
	if (!self.has_saved_frame) return true;

	float[<4>] q = self.saved_frame.v;
	if (!math::is_finite(q.x) || !math::is_finite(q.y)
		|| !math::is_finite(q.z) || !math::is_finite(q.w)) return false;
	return q.dot(q) > 1.0e-12f;
}

<*
 This joint's stored settings, or the explicitly unconstrained value.
*>
fn JointRotationLimits RigDocument.rotation_limits_of(&self, uint dot_id)
{
	foreach (limits : self.rotation_limits.array_view())
	{
		if (limits.dot_id == dot_id) return limits;
	}
	return unconstrained_rotation(dot_id);
}

<*
 Store or replace one joint's settings.

 A completely reset value is stored as absence. Edited axis values, a frame or
 a primary-child choice may remain while limits are inactive, so switching the
 table off and back on does not erase the numbers the user chose. Saved
 quaternions are normalized at the boundary so every reader receives an
 orthonormal basis.

 @param normalize : `False to keep the frame's bits, for undo putting back a table the document already held.`
 @return `True when the document changed. Invalid data and exact no-ops return false.`
*>
fn bool RigDocument.set_rotation_limits(&self, uint dot_id, JointRotationLimits limits, bool normalize = true)
{
	if (dot_id == 0 || !self.find(dot_id)) return false;
	limits.dot_id = dot_id;
	if (!limits.valid()) return false;
	if (limits.primary_child == dot_id) return false;
	if (limits.primary_child != 0 && !self.find(limits.primary_child)) return false;
	// Undo puts back a table exactly as it was held: normalizing a frame again
	// moves its last bit, and a file's frames arrive normalized only to its digits.
	if (limits.has_saved_frame && normalize) limits.saved_frame = limits.saved_frame.normalize();

	JointRotationLimits reset = unconstrained_rotation(dot_id);
	bool default_axes = true;
	for (usz i = 0; i < 3; i++)
	{
		if (!limits.axes[i].same(reset.axes[i])) { default_axes = false; break; }
	}
	bool empty = !limits.constrained && default_axes
		&& limits.primary_child == 0 && !limits.has_saved_frame;
	foreach (sz i, held : self.rotation_limits.array_view())
	{
		if (held.dot_id != dot_id) continue;
		if (empty)
		{
			self.rotation_limits.remove_at(i);
			return true;
		}
		if (held.same(limits)) return false;
		*self.rotation_limits.get_ref(i) = limits;
		return true;
	}

	if (empty) return false;
	self.rotation_limits.push(limits);
	return true;
}

<*
 Why a bone-local frame could not be produced.

 A fork is not one of them: its bone runs to the child `continuing_child`
 picks, one whole child rather than an average, so editing an unrelated branch
 never moves its axes.
*>
alias JointLimitFrameStatus = rig::JointLimitFrameStatus;
alias JointLimitFrame = rig::JointLimitFrame;

<*
 Carry a rest/model-space limit frame into the pose without letting the selected
 joint rotate its own boundary away.

 `Pose.world_rotations` contains the composed pose turn at every joint. The
 selected joint's limit belongs immediately below its parent, so only that
 parent's composed turn carries the frame. A root has no parent and therefore
 keeps the rest frame. Gizmo drawing and locked R gestures use this same helper;
 numeric decomposition stays parent-relative and needs no carried copy.
*>
fn Quaternionf carried_joint_limit_frame(
	JointLimitFrame frame,
	rig::Skeleton* skeleton,
	Quaternionf[] world_rotations,
	usz joint)
	=> rig::carried_joint_limit_frame(frame, skeleton, world_rotations, joint);

const float SWING_TWIST_EDGE = rig::SWING_TWIST_EDGE;

fn Vec3 joint_angles_from_rotation(JointLimitFrame frame, Quaternionf rotation)
	=> rig::joint_angles_from_rotation(frame, rotation);

fn Quaternionf rotation_from_joint_angles(JointLimitFrame frame, Vec3 angles)
	=> rig::rotation_from_joint_angles(frame, angles);

fn Quaternionf constrain_joint_rotation(
	JointLimitFrame frame,
	JointRotationLimits limits,
	Quaternionf rotation)
{
	if (!limits.constrained || !frame.usable()) return rotation.normalize();
	return rig::constrain_rotation(frame, limits.axes, rotation);
}

<*
 Apply every active document limit to an evaluated pose, in place.

 This is the common stateless evaluator used after a clip has been sampled or
 blended. It changes only the temporary pose handed to it: the document's limit
 rows and the animation keys they constrain are both borrowed and untouched.
 Rotations in `rig::Pose` are parent-relative, which is also the space
 `constrain_joint_rotation` reads; a parent's permitted turn will carry its
 descendants later when the palette is composed, without being folded into
 their local rotations here.

 Rows whose bone-local frame cannot currently be derived are left unchanged.
 That is the same refusal direct FK and IK make, and avoids inventing axes for a
 branch whose primary child has not been chosen.

 Short arrays are tolerated and only their shared prefix is evaluated. Ordinary
 callers pass the three arrays from one `RigView`, where their lengths agree;
 prefix handling keeps a stale or partially-pruned diagnostic view safe.

 @param dot_ids : `The dot each skeleton joint was built from, in joint order.`
 @param pose : `A sampled pose. Offsets are deliberately preserved verbatim.`
*>
fn void constrain_pose_to_joint_limits(
	RigDocument* doc,
	rig::Skeleton* skeleton,
	uint[] dot_ids,
	rig::Pose* pose)
{
	usz count = skeleton.len();
	if (dot_ids.len < count) count = dot_ids.len;
	if (pose.rotations.len < count) count = pose.rotations.len;

	for (usz joint = 0; joint < count; joint++)
	{
		JointRotationLimits limits = doc.rotation_limits_of(dot_ids[joint]);
		if (!limits.constrained) continue;

		JointLimitFrame frame = joint_limit_frame(skeleton, dot_ids, limits);
		if (!frame.usable()) continue;
		pose.rotations[joint] = constrain_joint_rotation(frame, limits,
			pose.rotations[joint]);
	}
}

const float LIMIT_FRAME_EDGE_SQ = rig::LIMIT_FRAME_EDGE_SQ;
const float LIMIT_FRAME_NEAR_AXIS = rig::LIMIT_FRAME_NEAR_AXIS;
const float HAND_FRAME_KEEP = rig::HAND_FRAME_KEEP;

fn bool knuckle_line(rig::Skeleton* skeleton, usz joint, Vec3* across) @private
	=> rig::knuckle_line(skeleton, joint, across);

fn JointLimitFrame joint_limit_frame_by_index(
	rig::Skeleton* skeleton,
	usz joint,
	int primary_child = -1,
	uint[] direction_ids = {})
	=> rig::joint_limit_frame_by_index(skeleton, joint, primary_child, direction_ids);

fn bool limit_frame_forks(rig::Skeleton* skeleton, usz joint)
	=> rig::limit_frame_forks(skeleton, joint);

fn usz continuing_child(rig::Skeleton* skeleton, usz joint) @private
	=> rig::continuing_child(skeleton, joint);

<*
 Derive one joint's rest/model-space bone-local frame.

 The skeleton and dot ids must come from the same `build_skeleton` call. Zero
 length children are ignored when a real child exists; if none can define the
 direction, a leaf falls back to parent -> joint. A fork follows
 `continuing_child` unless `primary_child` names one of its direct non-zero
 children.

 The returned frame is stable rest data. To display it over a pose or constrain
 a local rotation, carry it by the selected joint's *parent* world rotation. A
 gizmo that intentionally follows the current bone may additionally apply the
 joint turn, but doing that for the limit itself would let the boundary rotate
 away from the motion it is meant to stop.
*>
fn JointLimitFrame joint_limit_frame(
	rig::Skeleton* skeleton,
	uint[] dot_ids,
	JointRotationLimits limits)
{
	usz count = skeleton.len();
	if (dot_ids.len < count || limits.dot_id == 0)
	{
		return { .status = JOINT_NOT_FOUND, .rotation = quaternion::IDENTITY };
	}

	usz joint = count;
	foreach (usz i, id : dot_ids) if (i < count && id == limits.dot_id) { joint = i; break; }
	if (joint >= count)
	{
		return { .status = JOINT_NOT_FOUND, .rotation = quaternion::IDENTITY };
	}

	if (limits.has_saved_frame)
	{
		if (!limits.valid())
		{
			return { .status = INVALID_SAVED_FRAME, .rotation = quaternion::IDENTITY };
		}
		return { .status = READY, .rotation = limits.saved_frame.normalize() };
	}

	int primary = -1;
	if (limits.primary_child != 0)
	{
		// Use an out-of-range value when the dot no longer exists. The shared
		// topology helper then returns PRIMARY_CHILD_INVALID rather than treating
		// it as automatic selection.
		primary = (int)count;
		foreach (usz i, id : dot_ids)
		{
			if (i >= count) break;
			if (id == limits.primary_child) { primary = (int)i; break; }
		}
	}
	return joint_limit_frame_by_index(skeleton, joint, primary, dot_ids);
}

<*
 A table moved from `from` onto `to`, two frames on one bone that differ by a
 roll about it: its swing rows traded by the nearest quarter turn of that roll,
 its twist row as it is.

 	`JointRotationLimits moved = limits_rolled_onto(limits, limits.saved_frame, derived.rotation);`

 A quarter turn about Y carries the X-Z plane onto itself, so a table rolled by
 an exact one allows exactly what it did: turned a quarter, the swing that read
 (x, z) reads (z, -x). What is left of the roll past the nearest quarter, an
 eighth of a turn at most, turns the box by that much. `from` is laid onto
 `to`'s bone first (`bone_carry`), so a frame saved off a bone that has since
 moved is read by the roll it kept.
*>
fn JointRotationLimits limits_rolled_onto(JointRotationLimits limits, Quaternionf from, Quaternionf to)
{
	Quaternionf there = to.normalize();
	Quaternionf held = from.normalize();
	Quaternionf carried = bone_carry(held.rotate_vec3({ 0, 1, 0 }),
		there.rotate_vec3({ 0, 1, 0 })).mul(held).normalize();
	float[<4>] roll = there.invert().mul(carried).normalize().v;
	float turn = 2.0f * (float)math::atan2(roll.y, roll.w);
	int quarters = (int)math::round(turn / ((float)math::PI * 0.5f));
	quarters = ((quarters % 4) + 4) % 4;

	JointAxisLimit x = limits.axes[0];
	JointAxisLimit z = limits.axes[2];
	switch (quarters)
	{
		case 1:
			limits.axes[0] = z;
			limits.axes[2] = x.negated();
		case 2:
			limits.axes[0] = x.negated();
			limits.axes[2] = z.negated();
		case 3:
			limits.axes[0] = z.negated();
			limits.axes[2] = x;
		default:
			break;
	}
	return limits;
}

<*
 The table moved onto the axes its bone derives — for a digit, its hand's — its
 saved frame dropped and its swing rows traded by the nearest quarter turn of
 the roll between the two (`limits_rolled_onto`). A table with no saved frame,
 or on a bone that derives none, comes back as it is.
*>
fn JointRotationLimits limits_on_bone_axes(rig::Skeleton* skeleton, uint[] dot_ids, JointRotationLimits limits)
{
	if (!limits.has_saved_frame) return limits;
	JointRotationLimits moved = limits;
	moved.has_saved_frame = false;
	moved.saved_frame = quaternion::IDENTITY;
	JointLimitFrame derived = joint_limit_frame(skeleton, dot_ids, moved);
	if (!derived.usable()) return limits;
	return limits_rolled_onto(moved, limits.saved_frame, derived.rotation);
}

<*
 How far apart, as the cosine of half the angle, a saved frame and its bone's
 derived one have to be for the joint card to offer the bone's: a degree, so a
 frame saved on the derived one is not offered back to itself.
*>
const float SAVED_FRAME_APART = 0.99996f;

<*
 Whether a table's saved frame sits off the axes its bone derives — for a
 digit, its hand's — by more than `SAVED_FRAME_APART`: a table a
 move or a mirror pinned, which `limits_rolled_onto` can carry back.
*>
fn bool saved_frame_apart(rig::Skeleton* skeleton, uint[] dot_ids, JointRotationLimits limits)
{
	if (!limits.has_saved_frame) return false;
	Quaternionf saved = limits.saved_frame.normalize();
	limits.has_saved_frame = false;
	JointLimitFrame derived = joint_limit_frame(skeleton, dot_ids, limits);
	if (!derived.usable()) return false;
	return math::abs(derived.rotation.normalize().v.dot(saved.v)) < SAVED_FRAME_APART;
}

// ---------------------------------------------------------------------------
// The other side of the symmetry plane

<*
 How nearly a twin's derived axes have to be the source's reflected before a
 limit table is read across them as they are, rather than pinned to a frame
 reflected outright. Five degrees: a pair the mirror just squared up is exact,
 and a parent sitting a hair off the plane skews the bones below it by less.
*>
const float MIRROR_FRAME_ALIGNMENT = rig::MIRROR_FRAME_ALIGNMENT;

fn Quaternionf reflected_rotation(Quaternionf q) => rig::reflected_rotation(q);

fn Quaternionf reflected_limit_frame(Quaternionf frame, Vec3 signs)
	=> rig::reflected_limit_frame(frame, signs);

fn Vec3 natural_reflection_signs(Quaternionf frame)
	=> rig::natural_reflection_signs(frame);

fn bool reflection_signs_between(Quaternionf source, Quaternionf twin, Vec3* signs)
	=> rig::reflection_signs_between(source, twin, signs);

<*
 The table a joint's twin across the symmetry plane needs to move the way the
 joint does in a mirror.

 	`JointRotationLimits mirrored;`
 	`if (mirrored_rotation_limits(&skeleton, dot_ids, held, twin, twin_primary, &mirrored)) ...`

 A limit is a box in the joint's own axes, and a reflection is not the identity
 on those axes: a knee flexes about the same X on both legs, but a hip's twist
 and its abduction reverse. So the table is not copied but read against the
 twin's bone-local frame, and it stays a box only because that frame is the
 source's reflected with each axis possibly turned about — which is exactly
 what the automatic rule gives mirrored bones. A turn about the source's axis
 by θ is a turn about the twin's by -sθ, s the sign of that axis, and each
 range follows.

 The twin's axes are its own where its bone can carry them: the source's
 primary child crosses as `twin_primary`, and a saved frame crosses as the
 same adjustment off the twin's derived frame — what a pack does with one.
 Where the twin's derived frame is missing or is no reflection of the source's
 — a twin that branches where its source does not, or is wired to other bones
 — the source's frame is reflected outright and saved on the twin, so the
 numbers mean the same there even though its own bone does not define them.

 @param twin_primary : `The twin of the source's primary child, or 0 when it names none.`
 @return `False when the source's own frame cannot be derived: a table with no axes has no reflection.`
*>
fn bool mirrored_rotation_limits(
	rig::Skeleton* skeleton,
	uint[] dot_ids,
	JointRotationLimits source,
	uint twin,
	uint twin_primary,
	JointRotationLimits* out)
{
	JointLimitFrame frame = joint_limit_frame(skeleton, dot_ids, source);
	if (!frame.usable()) return false;

	JointRotationLimits mirrored = source;
	mirrored.dot_id = twin;
	mirrored.primary_child = twin_primary;
	mirrored.has_saved_frame = false;
	mirrored.saved_frame = quaternion::IDENTITY;

	// What the two bones say on their own, which is what a table is written
	// against when neither side is pinned.
	JointRotationLimits base = source;
	base.has_saved_frame = false;
	base.saved_frame = quaternion::IDENTITY;
	JointLimitFrame derived = joint_limit_frame(skeleton, dot_ids, base);
	JointLimitFrame twin_derived = joint_limit_frame(skeleton, dot_ids, mirrored);

	Vec3 signs;
	bool own = derived.usable() && twin_derived.usable()
		&& reflection_signs_between(derived.rotation, twin_derived.rotation, &signs);
	if (!own) signs = natural_reflection_signs(frame.rotation);
	if (!own || source.has_saved_frame)
	{
		mirrored.has_saved_frame = true;
		mirrored.saved_frame = reflected_limit_frame(frame.rotation, signs);
	}

	foreach (usz i, &axis : mirrored.axes)
	{
		if (signs[i] < 0.0f) continue;
		*axis = {
			.allowed = axis.allowed,
			.minimum = -axis.maximum,
			.maximum = -axis.minimum,
			.locked = -axis.locked,
		};
	}
	*out = mirrored;
	return true;
}
