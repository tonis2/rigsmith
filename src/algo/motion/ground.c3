<*
 Putting a clip's feet on the floor, delegating grounding types and solver to `rig.c3l`.
*>
module crig;

import rig;
import std::math;

alias AnimFoot = rig::FootContact;
alias AnimGround = rig::GroundSpec;
alias GroundContacts = rig::GroundContacts;
alias GroundFloor = rig::GroundFloor;

const float GROUND_FOOT_BAND = rig::GROUND_FOOT_BAND;
const float GROUND_FAR = rig::GROUND_FAR;
const float GROUND_FLIGHT_BLEND = rig::GROUND_FLIGHT_BLEND;

fn GroundContacts ground_contacts(
	rig::Skeleton* skeleton,
	String[] names,
	AnimGround ground,
	float phase,
	usz[] contact,
	bool[] down)
	=> rig::ground_contacts(skeleton, names, ground, phase, contact, down);

fn void ground_pose(
	Allocator allocator,
	rig::Skeleton* skeleton,
	String[] names,
	AnimGround ground,
	rig::Pose* pose,
	float phase)
	=> rig::ground_pose(allocator, skeleton, names, ground, pose, phase);

fn float joint_clearance(rig::Skeleton* skeleton, Matrix4f[] palette, usz joint, GroundFloor level)
	=> rig::joint_clearance(skeleton, palette, joint, level);

fn GroundFloor floor_of_solve(rig::Skeleton* skeleton, usz[] contact, float floor, bool floor_set)
	=> rig::floor_of_solve(skeleton, contact, floor, floor_set);

fn bool joint_under(rig::Skeleton* skeleton, usz top, usz joint)
	=> rig::joint_under(skeleton, top, joint);
