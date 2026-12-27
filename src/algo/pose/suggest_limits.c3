<*
 Joint limits read off a rig with no body plan, delegating rest-pose shape
 analysis and group sharing to `rig.c3l`.
*>
module crig;

import rig;
import std::math;

alias LimitShape = rig::LimitShape;
alias SwingWay = rig::SwingWay;
alias SuggestedJoint = rig::SuggestedJoint;

const float SUGGEST_DEGREE = rig::SUGGEST_DEGREE;
const float SUGGEST_HINGE_BEND = rig::SUGGEST_HINGE_BEND;
const float SUGGEST_HINGE_FOLD = rig::SUGGEST_HINGE_FOLD;
const float SUGGEST_HINGE_OPEN_PAST = rig::SUGGEST_HINGE_OPEN_PAST;
const float SUGGEST_HINGE_SIDE = rig::SUGGEST_HINGE_SIDE;
const float SUGGEST_HINGE_TWIST = rig::SUGGEST_HINGE_TWIST;
const float SUGGEST_BASE_SWING = rig::SUGGEST_BASE_SWING;
const float SUGGEST_BASE_TWIST = rig::SUGGEST_BASE_TWIST;
const float SUGGEST_MID_SWING = rig::SUGGEST_MID_SWING;
const float SUGGEST_TWIST = rig::SUGGEST_TWIST;
const float SUGGEST_TIP_SWING = rig::SUGGEST_TIP_SWING;
// How far past a clip's extreme a widened row reaches.
const float SUGGEST_CLIP_MARGIN = 0.1f;

fn usz bone_children(rig::Skeleton* skeleton, usz joint, usz* last = null)
	=> rig::bone_children(skeleton, joint, last);

fn void read_limit_shapes(rig::Skeleton* skeleton, SuggestedJoint[] out)
	=> rig::read_limit_shapes(skeleton, out);

fn JointLimitFrame suggested_frame(rig::Skeleton* skeleton, uint[] dot_ids, usz joint, SuggestedJoint s)
{
	JointRotationLimits table = suggested_table(skeleton, dot_ids, joint, s);
	return joint_limit_frame(skeleton, dot_ids, table);
}

fn JointRotationLimits suggested_table(rig::Skeleton* skeleton, uint[] dot_ids, usz joint, SuggestedJoint s)
{
	rig::JointLimitSpec spec = rig::suggested_limit_spec(skeleton, joint, s);
	return {
		.dot_id = dot_ids[joint],
		.constrained = spec.constrained,
		.axes = spec.axes,
		.primary_child = 0,
		.saved_frame = spec.saved_frame,
		.has_saved_frame = spec.has_saved_frame,
	};
}

fn void share_in_groups(SuggestedJoint[] joints) => rig::share_in_groups(joints);

<*
 Widen a table's rows to the angles a clip reaches, plus a margin.

 @return "Whether any row grew"
*>
fn bool widen_to_clip(JointRotationLimits* table, Vec3 low, Vec3 high)
{
	bool grew = false;
	for (usz i = 0; i < 3; i++)
	{
		JointAxisLimit* row = &table.axes[i];
		if (high[i] > row.maximum)
		{
			row.maximum = math::min(high[i] * (1.0f + SUGGEST_CLIP_MARGIN), (float)math::PI);
			grew = true;
		}
		if (low[i] < row.minimum)
		{
			row.minimum = math::max(low[i] * (1.0f + SUGGEST_CLIP_MARGIN), -(float)math::PI);
			grew = true;
		}
	}
	return grew;
}
