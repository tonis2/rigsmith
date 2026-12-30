<*
 get_api_docs: the conventions, a section at a time, and the tool reference.

 Two things live here, and they used to be one. The **conventions** are prose
 that no schema has room for — what an angle is measured in, why a walk cycle
 must not key the root's height, which axes a rotation is about once the chain
 above the joint has turned. The **tool reference** is each tool's own
 description and JSON Schema, and that is not prose kept here at all: it is read
 off the `ToolDef` the wire validates against, by `append_tool_help` below.

 That second part is the change. This document used to carry a hand-written
 summary of all twenty-seven tools — seven and a half thousand characters
 restating, a little less precisely, what the registrations already said. Two
 copies of one fact drift apart, and the copy an agent reads was the one with no
 compiler behind it. So the summaries are gone and `{"tool":"apply_clip"}` answers
 from the registry, which makes this file the conventions and a renderer.

 **Sectioned, because the whole of it was twenty thousand characters.** A caller
 that needs to know how a ground spec works should not be handed the physics
 solver's five constants to find out. No arguments gives an index — a line per
 section and every tool's name, 2.8k — and one section is pulled by name, about
 0.7k. `"all"` is still there for a caller that wants the lot, now 12.5k, and is
 what the `crig://api-docs` resource serves.

 The listed description names every section, deliberately: it is the one
 piece of this that a client keeps in front of the model anyway, and naming them
 there is what makes the common case one call rather than an index followed by a
 second.

 The prose is stored unescaped and goes out through `append_json_string`. A
 sentence that wants a quotation mark in it should be able to have one without
 that being a decision about JSON.
*>
module crig;

import std::collections::object;

excuse DOCS_BAD_ARGS;

const String API_DOCS_URI = "crig://api-docs";

<*
 Bumped whenever anything here changes meaning.

 An agent works from what it remembers of a surface as much as from what it
 fetches, and this is the one number that tells it the two have diverged.
*>
const int API_DOCS_VERSION = 62;

// Always in the index, because everything else assumes them and both are one
// line. `units` is JSON rather than prose — it is a table, and reading it as a
// sentence is work a caller should not have to do.
const String DOCS_SPACE = "glTF: +Y up, the model faces +Z; positions are unnormalised model space";
const String DOCS_UNITS = `{"time":"seconds","angle":"radians","rotation":"quaternion [x,y,z,w]","move":"fraction of rig height"}`;

<*
 One section of the conventions.

 `hook` is what the index carries: a line saying what the section answers, so
 that picking one is a decision a caller can make without reading all of them.
 It is not a summary — a hook that tried to be one would be the duplication this
 file just got rid of, in miniature.
*>
struct DocTopic
{
	String name;
	String hook;
	String text;
}

<*
 The conventions. Order is the order the index reports and the order `"all"`
 writes them in: what a clip is, then how to write one, then how to look at what
 you wrote, then the rig underneath it.
*>
const DocTopic[*] DOC_TOPICS = {
	{
		.name = "quality",
		.hook = "The bar a clip has to clear before it is done, and the loop that gets it there.",
		.text = `A clip is done when measure_clip says "verdict":"usable" (clip_verdict says the same of the clip's keys alone, leaving out faults of the rig — of_rig — which every clip on the rig shares until edit_rig mends them) and a contact sheet from the side and the front shows what was meant — not when the keys are written. Every tool that writes a clip (apply_clip, patch_clip, tween_poses, solve_targets with bake, author_gait, set_layer, pin_feet and every rewrite) answers with measure_clip's numbers under "metrics", so the verdict is read off the answer you already have. The numbers are of the clip as it plays and exports: the keys held inside the rig's joint limits, grounded, pinned and aimed — get_pose reads the same pose and lists under "limited" every joint whose keyed turn the limits changed. The loop, in order. 1. The rig first: get_scene's rig.rig_issues must be empty. outside_mesh is a joint standing off the body, which binds nothing (get_sections finds where its limb runs); loose_shell a small separate piece split between two joints, which stretches into a spike when they move (its fix attaches it to the joint both hang from); limits_inverted means a knee, elbow or thigh whose limit table lets it move only the wrong way, limits_blocked one that lets it move neither way (a toe whose rows are on the wrong axes), limits_stale a table still pinned to where its bone pointed before the joint moved — each makes every clip on the rig play with that joint clamped, and no clip edit mends it: edit_rig with {"op":"plan_limits"} does, re-reading the body plan's limits, carrying every table onto its bone and putting each hinge's rows right. Mend the rig before judging any clip on it. 2. Write or generate the motion (author_gait for a cycle of legs, generate_motion for a take, apply_clip for anything keyed). 3. Read the answer's metrics. Each issue names a joint, a phase and, for a pop on a key, the key; "fixes" names the call that mends each kind with its arguments filled in. pop is a joint snapping — a leftover partial key between whole poses (remove_keys), a limit clamp flipping a joint (mend the limits or the pose), or a loop whose last frame jumps to its first (close_loop or make_loop). foot_slide, floor_penetration, loop_position and loop_velocity are as the ground, cycles and repair sections describe. aim_stare is a note, not a fault: a head locked on one still point holds while the body moves, which is right for a figure watching something and wrong for locomotion. skin_stretch is the skin itself tearing where the joints read clean: an edge pulled past tolerance between two joints that move apart — pin a small piece to one joint (edit_rig attach), weight cloth with blend_weights (top joint, side joints), or paint a seam region to one joint. 4. Render the keys, or four to nine moments, from Left and from Front: a figure can measure clean and still read wrong — arms that never swing, a spine that never counters the hips, a head that does not settle. A walk moves the whole body: the pelvis bobs twice a cycle and turns with the leading leg, the chest turns against it, the arms swing opposite the legs, the head stays level. 5. Repeat until usable, then save_project. Do the work with the tools, not around them: cut loops with make_loop rather than a script of your own, edit a dense take with patch_clip or a layer rather than rewriting its keys, and remove stray keys with remove_keys — a script that writes a hundred keys by hand is how leftover partial keys and seam snaps get in. A one-shot (a jump, a vault) is "loop":false; only a cycle loops.`,
	},
	{
		.name = "clips",
		.hook = "How a keyframe addresses a joint, and how a clip name is looked up.",
		.text = `Rotation and translation are independent tracks per joint. An entry may key either or both; an omitted joint or channel has no key at that time, so its value is sampled between that channel's own surrounding keys and unrelated keyframes do not interrupt it. Explicit identity rotation or zero movement is therefore a real key, not the same as omission. Unnamed dots are addressed as bone_<id> for reading, but only named dots can be animated. A bare clip name is looked for across every pack and ranked: the clip bound to the character first, then the Authored pack, then a pack whose clip fits the rig, then the rest; only a tie at the best rank is an error. "Pack/Clip" says which pack outright, dividing at the last slash.`,
	},
	{
		.name = "authoring",
		.hook = "Where apply_clip writes, and what it takes to make that survive a restart.",
		.text = `apply_clip writes into the project's Authored pack and binds the clip into the timeline, so it is a first-class editable clip: it appears in the clip chooser and the Animations list, becomes the selected clip, and the transport's Play/Pause controls it — a played clip holds its frame when paused rather than snapping back to whatever the timeline last held. save_project persists its authored keys and grounding settings in the model's .rigsmith.json sidecar, which is the same in-place save Ctrl+S makes; get_scene reports authored_dirty so you can tell a save is owed. save_pack is the other kind of save and does not stand in for it: it publishes a reusable library file without consuming the project's editable copies or changing their bindings. With both copies loaded, use Pack/Clip to disambiguate their names. Euler angles are turned about the X, then Y, then Z axes of whichever frame the entry's space names; a rotation about a limb's own bone is not what an euler triple gives, so prefer an explicit axis and angle when the axis matters. Taking a clip off the character again is unbind_clip, one undo step: the clip stays in its pack or file and only stops being one of the character's bound animations, so the next Save no longer writes it into the model. delete_clip goes further and deletes one of the project's own animations for good — what the asset browser's Delete does: it takes the clip off the character and out of the authored pack, and a clip saved into the loaded model is also written out of its glb by re-saving the model. It takes a bare name or Pack/Clip, refuses a library file's clips, and undo brings the clip and its binding back (the next Save writes a restored clip back into the file). delete_model_clip is the same for a name the loaded model's file holds. duplicate_clip copies a clip under a new name — keys, layers, ground spec, pins and aims — so a variant can be tried without touching the original. blend_in writes the opening of a shot: a one-shot clip that starts from the rest pose (a T-pose, on a rig that rests in one) or a saved pose, holds it for hold seconds, eases over blend seconds into another clip at a phase of its cycle and follows it for some cycles, the clip's layers baked in and its contact windows moved onto the new timing.`,
	},
	{
		.name = "turning",
		.hook = "Which axes a rotation is about, local against world, and the sign of every limb.",
		.text = `A rotation is about an axis through the joint, and the model faces +Z. Which axes those are is what a keyframe entry's space decides. With the default, local, they are the parent's as this clip has already turned it — so a joint's axis moves as the joints above it move, and coincides with the model's own only while nothing above the joint is turned. That is the trap on any rig posed away from the pose it rests in: once a shoulder has rolled an arm down, the elbow's hinge is no longer the world X it was in the T-pose. With world, the entry states where the joint points against the model's axes whatever the chain above is doing, and Rigsmith converts. Signs, on a limb hanging downward: positive X swings its far end toward -Z, so thigh and shoulder positive is backward, a knee bends positive only, an elbow negative only, positive ankle points the toes down, positive spine leans the torso forward.`,
	},
	{
		.name = "targets",
		.hook = "Placing a hand or foot by a point instead of by angle, and how to bake it.",
		.text = `solve_targets places an effector — a hand, a foot — at a point by bending the run of joints above it (wrist through elbow through shoulder, ankle through knee through thigh) with the same limit-aware IK a pinned foot is held by, so a reach never lands a joint out of its range. It is for the part of authoring no schema helps with: the shoulder and elbow angles that put a hand where it was wanted, without composing them by hand. A position is [x,y,z] in the model space get_skeleton and get_pose report, or an offset from another joint's place with relative_to — hands ahead of the knees is relative_to a knee. An orientation holds the effector flat once it is placed, a palm down or a foot on the floor, and is a world quaternion in the [x,y,z,w] form get_pose reports. Solve from the rest pose, or from a clip at a time with from, to refine a pose it already has. The answer is a residual per target — how far the joint still is from its point, as a fraction of rig height, reached true when it is within tolerance — and a keyframe in exactly apply_clip's shape. solve_targets writes nothing and spends no undo step: apply_clip with that keyframe bakes it to ordinary editable keys, the same read-then-write round trip get_clip and apply_clip are, so a caller can read the residuals and nudge a target before committing. An effector with no unbranched run above it — a root, or a joint whose parent forks, like the hips — cannot be placed this way and comes back reached false. Which way a two-bone limb bends is a pole: give a target a pole point and the elbow or knee is turned to point at it after the reach, about the root-to-effector line the reach settled, so the effector stays put (unless a joint limit clamps the twist) — point a knee ahead, an elbow back. A pole is ignored where there is no bend to aim — a one-bone limb, a target the limb reaches straight, or a pole on the root-to-effector line itself — and pole_aimed with pole_note on each target report when a pole was aimed, clamped by a limit, or ignored and why. Solving position and orientation together — a wrist that must reach and twist against its limits at once — is still a later increment; orientation is held after the reach, right for a flat foot and a palm. To place a target over time instead of once, give solve_targets a bake argument and a path for position — see the gaits topic.`,
	},
	{
		.name = "editing",
		.hook = "Offsetting a few joints of a clip over a range, without rewriting the rest.",
		.text = `apply_clip writes a whole clip; patch_clip changes part of one. To move a hand a little in an otherwise-right clip, apply_clip would have you send every track back unchanged, and one dropped track is a silent regression — so patch_clip offsets only the joints named and leaves every other track, every other channel, the interpolation and the grounding exactly as they were. An offset is additive: a rotation turns the joint further from where the clip already had it, a move slides it further, composed onto the value the clip holds rather than replacing it. Omit range for a uniform offset across the whole clip; give a sub-range as {"phase":[a,b]} (fractions of the cycle) or {"time":[a,b]} (seconds) to hold the offset at full value from start to end, eased in and out through the clip's own interpolation in the gaps just outside — nothing beyond the range moves, and a joint sparse inside it still gets the edit because the two edges are keyed. space is the same choice a keyframe entry draws in apply_clip: local, the joint's parent frame, is the default and needs no rig; world states the offset against the model's own axes whatever the joints above are doing and reads the rig to convert, which is what "tilt the forearm down" wants when the shoulder is already rolled — see the turning topic. The patch lands in the authored pack as one undo step. It does not retime, invent a key in a channel the joint does not drive, or touch the ground spec; holding a foot on the floor is pin_feet, and reshaping the whole cycle is apply_clip.`,
	},
	{
		.name = "playback",
		.hook = "play is for the person at the screen; get_pose is for the caller.",
		.text = `play starts a clip in Rigsmith's own player, which is what the person at the screen is watching, and stop puts the mesh back at rest. Playing is for them, not for the caller: reading a clip back is get_pose, which answers for any clip at any time whether or not anything is playing. One clip plays at a time, and starting another replaces it.`,
	},
	{
		.name = "cycles",
		.hook = "Phase against seconds, and what blend smooth changes about a keyframe.",
		.text = `A clip's phase is t / duration, 0 to 1, and that is what a ground spec's contact windows and a mirror's lag are stated in — never seconds, so retiming a clip carries its footfalls with it. Each joint channel follows its own key times. Its outgoing key may use hold, linear or auto interpolation; omission inherits the clip blend. Hold changes exactly at the next key. Auto fits a cubic through that track's values and, on a looping clip, through the loop point, so an eight-key cycle needs no ninth key restating the first — though one that states it is recognised and not counted twice.`,
	},
	{
		.name = "ground",
		.hook = "Why a clip must key no root height of its own, and what measure_clip checks.",
		.text = `A clip says which joints touch the floor and when; Rigsmith solves the root's height for it, per frame, against the rig actually loaded. That is the one part of a cycle that cannot be authored portably — where the hips sit for the stance foot to reach the ground is a fact about thigh and shin length, so a keyframe stating it has stated it for one skeleton. Write no root Y of your own: while any contact is down, the solve sets the root's height outright — an authored root Y, keyed or from a layer, is cancelled there, so stance height comes from how the legs bend (straighten the knees and the solve lifts the hips). An authored root Y adds on top only while every foot is off the floor, which is where a flight arc goes. A foot may be named once for each window it is down, so a jump's takeoff and landing are two entries, and off_floor marks a contact the height solve leaves alone (a hand on a wall). A contact is read with the joints under it, each against where it stood at rest: name the ankle and the whole foot counts, the heel carrying a heel strike and the toe a toe-off, so the body does not dip through either. Every foot of the rig is kept out of the floor, named or not, so planting one foot cannot bury the other. measure_clip is how to check the result: foot_slide and floor_penetration are what separate walking from skating, and neither is visible in a screenshot. It answers with aggregates and with a localized issues list beside them — each fault named to a joint and a phase, so the number that says a cycle is wrong also says where to edit: a foot's worst slide, the joint sunk deepest, each axis an animated rotation runs past its limit, and a looping clip's worst position or velocity break at the seam (with the root's intended travel removed, so a travelling cycle is not flagged for travelling). Each issue states its unit and a tolerances block states what each had to clear. That height solve is only the vertical half. The horizontal half — a stance foot holding its place while the pelvis moves over it, rather than skating sideways with the leg — needs the leg to bend, which the root cannot do, so pin_feet holds it: it pins each foot to the floor across every window it is down (from the ground spec, or read off the motion with windows "auto"), and the pin bends the leg live as the clip plays, so it can be moved, re-timed or cleared later and bakes into keys only on export. Its travel argument is the gait speed an in-place cycle is not actually moving at, so a pinned foot creeps backward by it — a treadmill; zero, the default, is a foot fixed in the world, right for a clip that travels, a jump and any plain no-skate hold.`,
	},
	{
		.name = "gaits",
		.hook = "Walk, trot and gallop from the rig's own legs, and baking a target path over time.",
		.text = `author_gait writes a locomotion cycle without any angle being guessed. Name a gait (walk, trot, pace, gallop, or custom with each foot's offset) and a duration; it finds the feet — each left/right pair of limbs near the floor that ends in a toe, the lowest joint whose child is a toe being the one the floor meets — or takes them from feet, draws each foot's path (stance slides back along the floor at a constant speed, swing carries it forward through a lifted arc, every foot a fixed share of the cycle behind the next) and solves each leg onto it. A leg is the two to four bones from the first joint below a fork down to the foot; it is solved in the plane the rest leg bends in, so a splayed leg works, the knee bends the side it already rests on (on an upright two-legged figure, straight ahead, the thigh taking up any bow in the rest pose so the knee bends about its own hinge), and a leg of three or four bones holds its metatarsal or foot at a preferred tilt and tilts it only as far as the reach needs, where a two-bone leg is plain two-bone IK. The clip lands in the authored pack as dense linear keys (samples a cycle, default 40), one undo step, with a ground spec saying when each foot is down. The root's Y is keyed only as the pelvis drop the legs were solved for; while a foot is down the floor solve sets the pelvis height from the legs themselves. A straight-legged figure is solved for a hip a little lower (pelvis_drop) so it never walks on locked knees; give pelvis_drop (model units) to set it yourself — smaller for straighter legs, larger for a crouch — and arms {swing, elbow, elbow_swing, spread} to scale the upper body's arm swing, elbow bend, how much the elbow swings and how far the arms hang out from the body (each a multiplier, 1 the default). Rewriting a clip of the same name keeps the layers laid over it (keep_layers false starts clean). The figure does not travel. ground_speed, in model units a second, is the treadmill its stance feet run at, so it is also how fast to move the character through the world; travel is the same as a pin_feet argument. The answer carries measure_clip's numbers for the clip, so foot_slide and floor_penetration are known at once. duty, stride (model units) and lift (a fraction of the leg) override the gait's own. Baking a path is the same idea for one limb: solve_targets with bake {clip, duration, loop, samples, path} takes targets whose position is a path, [{time, position}], and solves every target at each sample instant from the previous instant's pose, so a foot following a path stays in one solution, then writes the keys as one clip in one undo step. path is linear or smooth between keys, a looping clip carries its paths round from the last key to the first, and the answer gives the worst residual each target had over the clip. A three-bone run whose last bone is short against the two above it (a hock and a paw) gets the leg rule in solve_targets too, so it reaches with the knee and keeps the paw's tilt rather than swinging it about. An upright figure on two legs gets the rest of a walking body too, unless upper_body is false: the pelvis drops into each footfall and turns with the leg that swings forward (the legs solved inside the turned pelvis, so the feet do not slide for it), the chest turns against it, the arms come down from a T-pose and swing opposite the legs with the elbows bent (a trot, which on two legs is a run, bends them near a right angle), and the head rides it all level. Every leg is solved inside the rig's joint limits — each joint held where the rig lets it, the leg walked forward and re-aimed by what it missed — so the keys are what plays; a rig whose limit tables are wrong (get_scene's rig_issues) holds its legs short of the stride, which edit_rig plan_limits mends. If the cycle still measures as sliding, pin_feet "auto" (the default) pins the feet and keeps the pins only if they hold them better; the answer's pinned and slide_before_pins say what happened. Every foot of an author_gait cycle also follows a motion path (see the paths topic): a closed curve whose stance is a straight line on the floor between the slice where it lands (tag down) and where it lifts (tag up), with more slices through the swing, so the feet stay where the keys put them and moving a path moves a foot. The paths are generated until edited; running author_gait again writes the generated ones afresh and keeps a foot's path edited by hand. The body above the legs goes in a keyed override layer of its own, "Body motion", which can be muted, weighed or faded like any strip. The clip keeps the gait it was written from (get_clip's gait), which is what the Path strip and a dragged stride or lift write it again from.`,
	},
	{
		.name = "looking",
		.hook = "screenshot, render and set_camera, and the question no picture answers.",
		.text = `Three tools answer with a picture and they are not interchangeable. screenshot is the window as it stands, which is the one to reach for when the question is about the interface — a panel over the viewport, a gizmo at the wrong depth. render poses a clip at instants of its own choosing, from a camera of its own choosing, and puts both back: a contact sheet of four to nine moments over a cycle, from the left, is how a gait is read, and render {"keys": true} lays out every keyframe the clip has, each tile labelled with its key number and time. set_camera moves the camera and leaves it, for the person watching; set_camera {"frame": true} centres it on the character being edited, which is the first thing to try when a picture comes back as empty floor. Camera targets are model space like every other point, carried through the character's placement. render with overlays false draws the model alone — no interface, gizmo, HUD text or rig overlay — in square tiles, which is the picture to lay beside a reference video frame or another take; square true crops the ordinary viewport tiles square about their centre, so a wide pane does not leave the model small. render_poses draws the mesh alone too, to files, for a training set; render_studio draws the two-camera studio picture (front and right side, side by side) a video model animates for that set's finder. None of them answers a question with a number in it — a foot sliding four centimetres under a leg that looks planted is invisible in every one of them and is what measure_clip is for.`,
	},
	{
		.name = "rigging",
		.hook = "apply_plan, edit_rig and build_body, and what a body plan holds back.",
		.text = `apply_plan fits a body plan onto the loaded mesh and is usually the first call, because a clip addresses joints by name and an unrigged mesh has none. edit_rig changes the rig afterwards: a list of ops applied as one undo step, and an op that fails takes the whole call back. Its limits op edits persistent bone-local rotation limits in radians, as a swing and a twist. A rig with no body plan — a spider, anything with many legs — gets a first set from its suggest_limits op: hinges where a joint is bent at rest, cones at the base of a limb, ranges stopped where the mesh meets itself and shared across matching legs; edit them from there. The joint's Y runs along its bone, and a rotation is read as a twist about Y followed by a swing across it: x and z are the swing (its rotation vector on the joint's X and Z, which say where the bone points), and y is the twist about the bone. A turn about one axis alone reads as that angle on that axis, so a knee that only bends is x alone. An allowed axis stays between minimum and maximum, a disallowed one stays at locked, an angle past its range goes to the nearer end round the circle (a knee limited to 0..150 degrees and asked for -170 lands at 150), and reset removes the table so the joint is entirely free. A branch's axes follow the child that carries its bone on — the one along the bone coming in, or at the root the one leading the most of the skeleton, so the hips follow the spine — and primary_child names another, or an explicit rest/model-space frame quaternion replaces them; get_skeleton reads the complete table back. A finger's axes follow its hand: X runs along the line across the knuckles, so x bends every finger and the thumb toward the palm and z spreads it, however each one leans. A table pinned to a frame of its own (an older file, a moved joint, a mirror) keeps it until bone_axes:true moves it onto the bone's axes, its x and z rows traded by the nearest quarter turn so the joint allows what it did. Limits are rig metadata, not animation keys, and so are collision exclusions: exclude tells the self-collision check never to test two joints' skin regions against each other and include puts them back, for a cape meant to hang through the arm it is skinned beside — an ordinary rig needs none, since one region, regions one bone apart and contacts modelled into the rest pose are already left alone, and get_skeleton lists whatever was excluded. undo and redo step the same history the viewport writes, so a step may take back an edit made here or one the user made by hand. Positions are model space, the space get_skeleton reports; placed and moved dots are pulled inside the mesh unless snap is false. The M-key mirror reflects a joint onto its named twin across the body's symmetry plane, and finds that plane on its own from the rig: its position from the centre joints — the ones whose names carry no side, which sit on the midline whatever the mesh is shaped like — and its orientation from the paired joints' average left-to-right axis. So a lopsided mesh (a tail, a wing, an off-centre export) no longer throws the position off, and a character modelled turned about the vertical — its shoulders and hips at different depths — mirrors across the tilted plane its own joints describe rather than straight across world X (which for a turned rig throws a twin out in front). A near-square rig stays exactly world-aligned, so nothing changes for a forward-facing one. The stored plane, reported by get_scene as symmetry_x, is only the world-aligned fallback (defaulting to the mesh's bounding-box centre) for a rig with no joints to read a plane from. The symmetry op sets that stored fallback: a "plane" number sets it outright, "from":"skeleton" derives it from the centre joints, "from":"mesh" resets it to the box centre. build_body goes the other way, generating a mesh around a rig that is already placed — which is how a rig gets a body it is allowed to ship, and how save_pack gets something to write as a body plan. What a plan places is not the whole of what it carries: joints save_pack was told are optional are held back, because nothing about a model's proportions says where a knuckle goes, and a plan that names none places every joint it has onto every model it is ever fitted to.`,
	},
	{
		.name = "scripting",
		.hook = "Why most tools are not in tools/list, and how a script reaches them.",
		.text = `Only a few of Rigsmith's tools are in tools/list — get_scene, get_crig_docs, measure_clip, render, set_camera, solve_targets, the pose library (list_poses, get_saved_pose, tween_poses), get_annotations, import_clip, undo and redo — beside three's own run_script, screenshot and get_api_docs. Every other tool is registered and dispatched exactly the same way, by the same name, on the same wire; it is hidden, not removed. The reason is what a surface costs when nobody uses it: twenty-six descriptions and their schemas are some thirty-five thousand characters that a client keeps in front of the model for a whole session whether or not the session rigs anything, and most of these tools are loops rather than decisions — edit_rig places sixty-five dots, apply_clip composes a hundred and fifty orientations, paint_weights is measure-adjust-measure. A loop is cheaper written once as JavaScript than emitted call by call. So a client that already knows a name simply calls it, and a client that wants the loop writes a script. Inside three's run_script every tool in this table is crig.ops.<camelCase of its name>, taking objects and answering objects — no JSON.stringify: crig.ops.applyPlan("biped"), crig.ops.editRig([{op:"place",...}]), crig.ops.getSkeleton(), crig.ops.getPose("walk",{t:0.5}), crig.ops.applyClip(spec), crig.ops.measureClip("walk"), crig.ops.paintWeights(spec), crig.ops.play("walk"), crig.ops.savePack("Walks"). The same script reaches three's own API, which is the reason to write one rather than to send calls. Arguments come from the registry rather than from prose: crig.help() names every tool here, crig.help("apply_clip") returns that tool's own description and JSON Schema, and get_crig_docs with a tool argument is the same answer from the wire for a caller that would rather not write a script to ask. Every tool has a wrapper — the prelude reads the tool table at boot, so a tool without a short form of its own takes its argument object: crig.ops.turnModel({facing:"+x"}), crig.ops.getVertices({shell:3,height:[0.1,0.3]}) — and crig.call(name, args) reaches any tool by its wire name. A script has no setTimeout; crig.wait(seconds) pauses it, and crig.wait(seconds, check) returns true as soon as check() does, or false at the end — generate_motion's job is pumped while it waits, so crig.wait(60, () => crig.call("generate_motion").state !== "running") waits for a generation inside one script. The window does not draw while a script waits. A refused call throws an Error carrying the tool's own refusal sentence, so try/catch reads exactly what the wire would have said. Every run_script reply carries a picture of the window unless the call passes image:false beside source: pass it for a script that only reads or edits, and look with render when the look is the question. Two things to know before the first script: each ops call is its own undo entry, so a script is not yet one Ctrl+Z; and undo and redo are refused from inside one — they step a cursor the calls around them recorded against — which is why they stay on the wire. crig.data, the document as live objects with writable dot properties and typed-array views over the mesh, is not installed under three yet; a script that reaches for it gets undefined, and the reads it replaced are crig.ops.getSkeleton, crig.ops.getScene, and crig.ops.getVertices for the mesh's positions.`,
	},
	{
		.name = "weights",
		.hook = "Weights are derived; corrections ride on top; a pin is the last word.",
		.text = `Weights are automatic until a joint is edited, and its own from then on. An automatic joint's weights come from the binder and follow the rig: it measures each joint's distance to every vertex through the body, and a joint holds a vertex only while it is nearly as near as the vertex's owner — within a soft edge, a share of its own bone — so a joint's weight ends a band past its neighbours instead of reaching the whole mesh as a faint tail. A dot owns a vertex when no other dot holds it more strongly, and reaches it when it holds any usable share; ownership is exclusive, reach is not, and where two dots reach far into each other the mesh between them stretches when they disagree. get_weights measures that overlap, show_weights paints it. A joint holds the bone below it — the thigh answers to the hip, the shin to the knee — and a leaf holds half a bone past its own tip. reach ranks a dot down beyond a radius, attach makes a whole piece of the mesh ride one dot rigidly, and sharpness raises every automatic weight to a power; fingers are cut at their knuckles, each joint holding its own segment and the palm the wrist's, and knuckle_blend sets how wide the shared band at each knuckle is. Every edit to one joint's weights — paint_weights (its own weight on some vertices), pin_weights (the lasso), edit_rig's grow and soft (its edge pushed out or pulled in, and how far it blends: the Weights card's Grow, Shrink and Soft edge) and the card's Apply — writes that joint's column and no other, and holds it: from then on its weights stay as written whatever the rig does, moving the dot included, until reset puts it back on the automatic weights. The hand brush is the one exception: its strength is the share it leaves, so an Add scales the other joints on the vertex down to make room (holding them too), and a Remove lowers only the joint. Nothing rescales another dot to make room, so a vertex's share is each dot's weight over the row's total, two dots on one vertex blend, and taking a dot off a vertex nobody else holds leaves it unused — it follows the root, and the brush takes such a vertex all the way in one pass, since any weight left there still moves the whole of it; get_weights counts them and show_weights with unused marks them. A spike a pose pulls out of the body is a few vertices held by a dot far from them: get_weights with strays finds those islands (scaled to the model height or the surrounding joint's bone) and the dots around them, standalone fix_strays takes each one's dot off it except on a vertex nothing else holds, and get_weights with vertices reads any vertex's row. A point the file stores as two vertices, at a UV seam or a hard edge, always takes one weight: every edit writes all its copies, and carries on to a layer lying under the one painted (a collar's paint reaches the chest beneath it, never the other way). A hole a pose opens along a seam is copies older edits split: get_weights with tears finds them and fix_tears gives each copy the weights painted on it. The Weights card's Fix weights runs fix_tears, clears strays (including sole-holder strays and sub-floor crumbs on them), then runs fix_unused to re-attach them, as one undo step.`,
	},
	{
		.name = "physics",
		.hook = "Secondary motion on chains, what the values mean, and why the bake is not optional.",
		.text = `Secondary motion — a tail, an ear, a braid — is simulated rather than keyed, and the setting lives on the rig, not on a clip: set_secondary_motion gives a chain of bones secondary motion once and it then swings under everything that plays. A chain is a root dot and a tip dot below it on one line of bones; name only the root and the run below it is followed through every joint with exactly one child, so a tail needs one entry. At a fork, name the tip you mean. The root's position stays the animation's and its rotation is simulated, so the skeleton's own root cannot start a chain. How a chain moves is a preset — hair, tail (the default), ear or soft — that starts four values you may then state: flexibility from 0 (follows the clip exactly) to 1 (a rope), damping from 0 (rings for ever) to 1 (a dead stop), gravity as a multiplier on earth's, and collide, whether the chain is pushed out of the character. The character is its own deformed skin, with the chain's triangles left out of it, and the chain is held off by its own thickness as measured from its skin weights plus the collision clearance — nothing to type. Where a chain may swing is its joints' rotation limits, the same tables edit_rig's limits op writes and playback obeys: a joint with none swings freely, a joint with a table stops where the table says, every substep. Colliders are extra capsules swept along a bone, for a rig with no mesh bound or a KHR runtime, which is where they are written. The workflow is four calls: set_secondary_motion to describe the chains, play to watch them (its sim flag turns the solver off for a side-by-side), bake_physics to record one clip's worth of the simulation as ordinary keyframes, then save_pack or an export to ship it. That third call is not optional bookkeeping. Physics runs only while the player is running, so render and screenshot show the keyed pose with no jiggle in it whatever the rig says, and a saved pack or an exported glTF carries no solver — only a baked clip shows secondary motion in a picture or in another program. get_skeleton reads the setup back: a secondary list of the chains in the same shape set_secondary_motion takes, and the capsules as a colliders list beside the joints.`,
	},
	{
		.name = "review",
		.hook = "Saved poses, sketches, and how the person points at them.",
		.text = `The person steers the animation from inside Rigsmith, and this is how it reaches you. Saved poses are the project's pose library, the list in Rigsmith's Pose tab: the person poses the character, saves it under a name, and then asks for it by name — "animate between walk-start and walk-end". get_scene's saved_poses names them; list_poses names them with how many joints each holds, and get_saved_pose reads one in the joint shape apply_clip takes. Use those values as the reference, rather than guessing the pose from its name. save_pose captures the pose a clip has at a time (name, clip, t, optionally joints), and delete_pose removes one; each is one undo step. tween_poses writes a clip from one saved pose to another (duration, back for there-and-back, loop, blend), the starting point for 'animate between these two poses'; refine it with patch_clip or apply_clip (several saved poses become keys of one clip), then measure_clip. get_annotations returns what they sketched on the viewport (the Sketch tool, the pencil in the viewport's tool column): red marks a fault, green a keeper, blue a note, each with the clip and time on screen and the joints it passes near, and screenshot shows the marks painted over the model.`,
	},
	{
		.name = "layers",
		.hook = "Adjustments stacked over a clip: keyed deltas and generators, and where they live.",
		.text = `A clip is its base keys plus an ordered stack of layers, applied bottom to top (index 0 first). A layer has a name, a weight from 0 to 1, mute, solo, an optional time range (start and end seconds) with fade_in and fade_out, a mask of joint names (each entry includes the joints below it; empty is the whole body) and a mode. Additive adds on top of what is underneath: a keyed additive layer holds deltas from rest — identity and zero mean no change — so one breath layer rides on any walk; per joint the turn becomes turn * slerp(identity, delta, weight) and the slide grows by weight * delta. Override blends what is underneath toward the layer, only on the channels the layer keys or drives. The content is keyed — sparse keys in apply_clip's own keyframe shape — or a generator: wave (a sine down the chain from joint to tip, or down every single-child run if no tip, with axis, amplitude in radians, cycles per clip duration, lag as the fraction of a cycle each joint trails the last, falloff as an amplitude multiplier per joint and phase as the fraction of a cycle the whole wave is delayed by: the k-th joint down the chain turns amplitude · falloff^k · sin(2π(cycles·t/duration − phase − lag·k))), noise (joint/tip, axis, amplitude, seed and cycles; three seeded sines that loop seamlessly) or pulse (joint/tip, axis, amplitude, at and width in seconds). On a looping clip cycles is rounded to a whole number so the loop closes. A generator's axis, like a keyed additive layer's, is in the joint's own frame after the clip has turned it — the model's axes at rest, not the bone's — so on an arm the clip has already lowered, a turn meant about the model's X is that axis read through the joint's rotation (get_pose); in override mode it is the parent's posed frame. A layer's move on the root of a grounded clip is cancelled while a foot is down, as a keyed one is (see ground). Layers are evaluated inside the pose sampler, before retargeting and everything after it (joint limits, the ground solve, secondary motion), so playback, get_pose, measure_clip, bake_physics and every baked export see them without being asked. While any layer is solo only solo layers play in Rigsmith; an export ignores solo and goes by mute alone. Layers live in the project sidecar only (save_project) — a saved or exported glb carries the flattened channels and no layer data, and a library pack written with save_pack bakes a layered clip the same way. set_layer adds, replaces, removes or moves one layer in one undo step; apply_clip takes and get_clip reports a layers array, and an apply_clip that leaves layers out keeps the clip's existing stack (an empty array clears it). merge_layers bakes the unmuted stack into ordinary keys and clears it; with into it bakes a new clip of that name instead and leaves the source layered. Mirroring a clip mirrors its layers too: a keyed layer's entries are reflected onto their twins, a mask names the twins and a generator runs down the twin chain. A part of the motion can be taken out of the base: set_layer op extract lifts every key of the named joints (each with the joints below it) into a new full-weight override layer at the bottom of the stack, the pose unchanged, so a tail becomes a layer that can be muted, weighed, edited or deleted apart from the rest; remove_keys with joints drops those keys outright, leaving the joints at rest. A layer can be shared: set_layer op share gives it to other clips of the character (a library clip is forked first), linked — every copy holds the same link, and an edit of the motion in any of them (keys, mask, name, mode, a generator's numbers) is made in all of them in the same undo step, while each clip keeps its own weight, mute, solo, range, fades and fit. A shared keyed layer keeps its own clock: its keys span its length (the clip it was shared from), and fit lays that on each clip — stretch spreads it over the clip's duration so a cycle stays one cycle, keep plays its own seconds and holds its last pose, repeat plays its own seconds over and over. Retiming or trimming a clip leaves a shared layer's keys alone; it fits the new length. op unlink makes a clip's copy its own again, laid on that clip's seconds, and mirroring a clip unlinks its shared layers. Layers are also strips on tracks — the Layers sheet, the timeline's third mode. A strip's track (0 the lowest; higher tracks play over lower ones; strips on one track never overlap) is moved with set_layer op move_strip, which also moves it in time to start at at. A piece is laid with op piece: another animation of the character ({"clip": name}) becomes a linked piece — a keyed override layer holding that clip flattened, its source naming it, rebuilt whenever the source changes, in the same undo step; a clip that would end up playing itself is refused, a renamed source is followed and a deleted one leaves the piece as its own copy (op make_local does that on purpose). A piece on its own clock that keeps or repeats its seconds is placed by offset (the clip second its first frame plays at) and speed (its seconds per clip second); trimming start or end cuts into it without moving what plays.`,
	},
	{
		.name = "paths",
		.hook = "Curves a joint follows: points, slices, how they solve, and how a gait uses them.",
		.text = `A motion path is a curve a joint follows over a clip: a hand along an arc, a foot through its step, a tail's tip through a swish. It names the joint, the points the curve runs through (model space, as fractions of the rig's height like a pin's at; a sharp point has no tangent, so two sharp points in a row are joined by a straight line), whether it is closed, and its slices: at each slice's time the joint is u of the way along the curve by length (0 the first point, 1 the last, or the first again on a closed curve), moving at a steady speed between consecutive slices and waiting before the first and after the last, unless the clip loops and the curve is closed, when the last slice runs on into the first, forward. A slice may be tagged down or up where a foot lands or lifts. Paths are applied live with the clip's pins — each becomes a position pin at that instant, after the joint limits and the floor and before the aims — so the joint's limb (the unbranched run above it) bends to put it on the curve, the hips lower when the curve is out of reach, and muting the path gives the keys back. A path with follow true turns its joint as well: the joint keeps the world orientation its keys give it, turned by however much the curve has turned since its start (the least turn along it, so the curve's own twist is not added and a closed curve comes round as it set off), so a hand swept along an arc or a tail's tip through a swish faces the way it travels at the angle it was keyed. get_paths reads them; set_path adds, replaces or removes one, makes one from a joint's present motion (from_motion: a point and a slice every eighth of a second, so following it changes nothing until a point is moved), or bakes every path into the keys of the joints it bends (bake), which an export does on its own. In Rigsmith the Path tool draws a path by clicking its points, drags points and slices in the 3D view (a slice slides along the curve) and retimes slices on the sheet's path lanes. author_gait lays one path per foot (see the gaits topic): dragging a generated foot path's stance end changes the stride and the top of its swing the lift, for every foot, writing the gait again; dragging any other point makes that foot's path the person's own.`,
	},
	{
		.name = "pins",
		.hook = "Holding joints in place while another is posed: set_pins, pose_joint, and what a pin does on a grounded clip.",
		.text = `A pin holds a joint where it stands while another joint is dragged: position (Pin position) keeps the joint at a point and keeps its angle too, softly: the part stays as it faces while its joint limits allow, and gives way as little as it must beyond, so a pinned foot stays flat until the ankle cannot bend further. rotation (Pin angle) keeps the angle hard, even if the body has to stop for it, a foot flat on the floor whatever the depth. It is the whole of how a figure sits, squats or reaches without its hands and feet sliding: pin both feet, pull the hips down, and the legs fold to keep them. set_pins pins by joint name, each captured from the pose showing — give clip and time to choose it — and clear drops them; get_pins reads the set and how well each held. pose_joint is the drag itself, made by a caller: move (a delta) or target (a point) drags the joint, turn {axis, angle} turns it, and it runs the same gesture the mouse does — one whole-body solve over every pin, the grab and the joint limits, with balance leaning the body over pinned feet — started from the pose the gesture began with, so the same target gives the same pose; the grabbed part goes to the point; a trunk joint keeps the world angle it had, softly, so a hip pulled down drops the body with the chest still upright, and a foot keeps its world angle too, so it stays flat, while any other limb's joint keeps its angle to its parent, so an elbow pulled turns the forearm with the upper arm and a moved hand stays in line with its forearm — keep_angle says which outright (true keeps the angle to the parent, false holds the world angle); left out, the joint's Keep angle cell on the Joint card decides, lit when the joint keeps its angle to its parent, which a person can set either way for a limb, and the Alt-drag swaps it for one drag, so a moved hand keeps its world facing and a lifted foot tilts with its shin. It keys the result like releasing the mouse with Auto-key on. Its answer has the joint's miss against the point asked for and every pin's residual, which is how far that pin ended from its point on the body as it is shown, so a pin that could not hold says so rather than reporting zero. A pin the gesture cannot reach (a limb too short, a joint limit, a foot that cannot stay flat at that depth) reports its miss and the body stops where the pins allow it; unpin one, or ask for less. A clip with a ground spec is shown with the floor solve applied, which lifts or lowers the whole figure so its feet touch the floor. So the contacts planted at that moment are held in place by the gesture as well, and a contact the gesture would push below the floor is held on it: pull a dog's pelvis down with both hind paws pinned and the front paws stay on the floor, the legs fold, and nothing lifts the pelvis back up. A pin on a foot's position and angle already holds the toe below it, which is not pinned a second time; a pin on the position alone leaves the planted toe its own hold. With no clip open pins belong to the session — they are not saved with the project and go when a document loads. With a clip open they are the clip's own pins: set_pins writes them into it (one undo step each), they hold the joint while the clip plays, bakes and exports, and from, to and blend (seconds) give each pin's window and the ease at its ends; get_pins lists them as clip_pins. During a gesture only the pins whose window covers the playhead steer it. Posing over a clip is one undo step per keyed gesture. A joint may hold several clip pins whose windows do not overlap — a jump's takeoff and its landing — and set_pins edits the one under the playhead (or the one its from..to overlaps); a pin may also travel, sliding its held point at a steady speed, which is a stance foot on an in-place cycle's treadmill. pin_feet is the short way to all of this for feet: it reads every window each foot is down (the ground spec, else the motion) and pins each one flat on the floor in one undo step, answering with how far each foot strayed; pin_feet with clear takes them off again. A clip pin may also be held relative to another joint (set_pins' relative_to): its point and angle are then in that joint's posed frame, captured where the two stand now, so it rides the joint wherever the clip carries it — a support hand on a sword the other hand swings. Such pins run after every other pin, from where their joint ended up; an aim that turns that joint afterwards is not followed. They hold during playback and export but steer no gesture, and get_pins and get_clip report relative_to. If a pinned leg folds the wrong way, the rig's limits are suspect: measure_clip's limit_saturation on a natural clip says so, and edit_rig's plan_limits op puts the body plan's limits back.`,
	},
	{
		.name = "props",
		.hook = "A placeholder sword, wand or staff in a hand: set_prop, the two-hand grip, and the socket export writes.",
		.text = `A held prop is a placeholder Rigsmith builds itself — a wooden sword, a wand or a staff — riding a hand. It belongs to the character, not to a clip, so it shows in every clip; set_prop puts one in a hand (kind sword, wand or staff), changes it, or takes it away (kind none), one undo step each. It sits where it would in the palm unless offset and turn say otherwise: offset is where the grip is from the joint, a share of the rig's height in the joint's rest frame, turn the quaternion taking the prop's +Y (toward its tip) into that frame, and length is its size end to end as a share of the rig's height. get_skeleton lists the props. Nothing about a prop poses the body. A two-hand grip is a clip pin on the other hand held relative to the prop hand: set_pins with {"joint":"wrist_L","relative_to":"wrist_R","position":true,"rotation":true} and a clip open captures the left hand where it is now in the right hand's frame, so it stays on the handle as the right hand swings, in playback and export alike; the Attachment panel's Grip (right-click a joint → Attachments…) does the same over the whole clip and replaces that hand's other pins on it. Renders (render_poses, render_studio) leave props out, so a training set sees the body alone. Save and every export write an empty node named <joint>.socket under the hand's joint — the grip at its origin, +Y along the prop — and no mesh: a game hangs its own weapon there. Saving again reuses that node.`,
	},
	{
		.name = "repair",
		.hook = "Fixing a generated clip: trim, make_loop, smooth_clip, pin_feet, patch or layer, then measure.",
		.text = `A clip generate_motion writes is a take, not a cycle: it starts from a stand, settles, maybe trails off, and its joints carry the small disagreements of a model that guessed each frame — a trembling hand, a buzzing spine, a foot that skates or dips through the floor, a knee folded harder than this rig's proportions want. It lands not looping, with its keys already thinned to the ones the motion needs (dense keeps every frame), and is repaired in this order, each step one undo step that answers with measure_clip's numbers. 1. Look first: render with keys or four to nine times from the side, and measure_clip. 2. Cut: make_loop for a cycle — walk, run, climb — giving period as the range one cycle lasts (two steps; about 0.9 to 1.3 s for a walk, 0.6 to 0.9 s for a run); it finds the best-matching start and period, crossfades the seam so it flows in speed as well as pose, and lands a new looping clip, answering with the seam angle (under about 0.1 radians is a good cut). An idle is not a repeated stride: make_loop with whole true keeps the whole take and blends its end into its start, so nothing but the crossfade is dropped. For a one-shot — a jump, a vault — trim_clip keep [start, end] instead. 3. Smooth: smooth_clip with window 0.1 takes out jitter and keeps the motion's shape; give joints to touch only the hands or the spine, and leave hold_contacts on so planted feet are not dragged. 4. Feet: pin_feet holds each foot on the floor across every window it is down — from a ground spec when the clip has one, else read off the motion — with travel set to the in-place cycle's speed so the pinned foot runs back on its treadmill (measure_clip's ground_speed times the rig's height, along the facing). Its residuals say where a leg could not reach. 5. Poses: a limb that is wrong over a stretch is patch_clip with a range, or an additive keyed layer (set_layer) of a few keys over the dense base — never key-by-key edits of a hundred keys. 6. Check again: measure_clip's foot_slide and floor_penetration, limit_saturation, and the loop seam; render the keys. If limit_saturation appears on every natural motion — knees and hips over by a radian or more — the rig's limits are inverted, which makes pins and IK fold legs the wrong way: edit_rig with the op plan_limits puts the body plan's limits back. retime_clip, optimize_clip, remove_movement and close_loop are the rest of the Animations pane's clip tools, reachable the same way.`,
	},
	{
		.name = "levels",
		.hook = "A level .glb behind the characters: what Import takes for one, open_level, get_level, ground_at, and its colliders as the ground.",
		.text = `A level is a scene .glb from another tool, drawn behind the characters with its own materials and lights; Rigsmith never edits, saves or undoes it, and its rigged characters are drawn as the file has them. In Rigsmith, File › Import .glb… opens a file as the level, replacing the open one, when it has a collider outside a rig or two or more rigged armatures; it refuses a .cutscene.glb and adds anything else as a character. The level is then the first row of the Scene pane, whose right-click frames it, shows or hides its colliders, or removes it. add_character refuses a level by the same rule, and a cutscene file; open_level opens any .glb as the level, replacing the open one, and close_level removes it. open_level reads it over the next frames, so the window stays alive: get_level reports state (waiting, reading, placing, shown) and progress, and once it is shown, how many nodes, colliders and lights it brought and its bounds. While a level is open the floor grid is gone and the file's sun and lamps light the view; frame points the camera at all of it. The scene file remembers the level as "level", relative to the scene where the characters' paths are, and opening the scene opens it again; a level file that has gone is a notice, not a failure. The ground is the level's KHR_physics_rigid_bodies colliders, not what is drawn: ground_at's at is a ray straight down from 0.5 m above the point, so a branch overhead is not hit, and plants, the level's characters and Rigsmith's own never count; screen is a pixel of the 3D view, dropped onto the ground under the collider it meets. get_level's colliders draws them in the view, drawn meshes green and proxy shapes orange. The level's navigation grid is not read. render and screenshot show the level; render_poses and render_studio leave it out.`,
	},
	{
		.name = "cutscenes",
		.hook = "Cutscenes in the scene: actors, strips, walk paths and paired walks, the Animations dock, the preview, render over cutscene time and export_cutscene.",
		.text = `A scene holds a list of cutscenes; its characters and its level are shared by all of them. A character is an actor once it has a row, the name the game finds it by: add_actor gives one to a character file (path, standing at at, dropped onto the level's ground with ground), to a level's rigged character (level_node alone: it is read from the level file itself by its armature, its joints and, as its clips, the level's animations that drive them by the file's names; it stands where the level puts the node at the node's scale, has no mesh or file of its own, and the level's own copy is drawn posed by it; it is read-only outside one-off editing, an edit on it taken back and refused, and never saved; several can be read from one level. With the character's own file as path, that file stands in instead, replacing one read from the level and keeping its row: at the node's place and facing, its feet where the copy's are, scaled to the level copy's height, and the level's own copy is hidden until it is removed), or to a character already in (no path: the one being edited, or the one character names; a new row is renamed in every cutscene). get_cutscenes lists the cutscenes, the actors (each one's read_from: level, file or memory, as get_scene's characters say too) and the level's rigged characters. get_cutscene answers one in the CUSTOM_cutscene extension's shape, actors with row and strips, plus each path's knots and each actor's character and level_node, and a problems list: a clip the actor's file lacks (for one read from the level, a clip the level has none of for its armature), a strip ending after the cutscene, a move with no path of two points, a turn toward an actor the cutscene lacks, an actor row no character has, a move or paired walk whose clip still travels (its root motion adds to the path) or whose ground speed is not known (a move timed at 1 m/s, a walk not fitted), an actor whose character does not face +Z, and the collider a walk passes through at the actor's width and height (the walk is still allowed). Strips are {"type":"move","start","end","path","ease","turn","clip","loop","speed","fade","offset","ground_speed"}, {"type":"turn","start","end","ease","actor":"row"} or {"point":[x,y,z]}, and {"type":"play","start","end","clip","loop","speed","fade","offset","ground_speed","speed_held"}; a move's path is its index into the cutscene's paths, and a path is {"name","knots":[[x,y,z],...]}, sampled every 0.25 m into its points and dropped onto the level's colliders (ground_at's ground; the curve's height where there is none), its length the dropped line's; the points are sampled and dropped again when the scene or the level opens — place knots with ground_at, or on y = 0 without a level. A walk is a play over a move: a play that starts while a move of the same actor runs (the latest begun, on a path of two points) is paired with it and, when its clip's ground speed is 0.1 m/s or more and speed_held is false, plays at speed (path length ÷ move length) ÷ ground speed, so the feet keep to the path. Rigsmith refits it whenever that actor's strips or a path change. A walk that starts and ends with its move is tied to it: when the move is moved or trimmed in Rigsmith (dragged on the sheet, its card's Start or End, or cut back by another strip) the walk takes the move's new start and end in the same undo step; one over only part of its move keeps its times. Alt-dragging the play's end or typing its speed sets speed_held, and the card's Fit clears it. A move that plays a clip of its own is fitted the same way by its own length. set_cutscene takes every speed as given and refits nothing. The ground speed is the strip's own ground_speed (m/s) or its clip's; ground_speed and speed_held are kept in the scene file only, never exported. A clip's ground speed is the travel Make in place took off it (the clip's travel, kept in its extras), the travel of a clip that still travels, or the speed its planted feet run back at. The ease moves the actor along the path while the clip plays at an even rate, as in the game, so with an ease other than linear the feet slide where the walk speeds up and slows down. set_cutscene writes one back whole (new adds, delete deletes), each one undo step of the cutscene history: undo and redo take history "cutscene"; the person's Ctrl+Z takes back whichever came last, a cutscene step or a character's edit. An actor's home is where its character stands in the scene. set_cutscene_time preview true stands every actor where the cutscene has it at t, playing its strip's clip by name among its character's clips, a loop wrapped by the clip's own length, held between strips, at rest before its first; while it plays, a strip fades in over its fade from what played before it (held, or playing on), a joint the new clip does not key keeping the old pose until the fade is done, as the game's player does; a scrubbed or paused frame is a cut, as the game's seek is; preview false puts every character back as it was. While the preview is on, render's times are cutscene seconds when no clip is named, the 3D view draws the walk paths, and the Animations dock shows the cutscene unless a one-off is open. In Rigsmith, picking "Cutscene · <name>" in the dock's clip chooser, or + New › Cutscene, turns the preview on; picking a clip turns it off. The dock's sheet has a Path and a Clip lane per actor; the Pieces bin beside it holds + Path, Turn and + One-off as icons by its title, then the paths and the target actor's clips, each dragged onto a lane or clicked to lay at the playhead (a path makes a move without a clip, and a click on one only picks it). A character is picked by clicking him in the 3D view; his clips are in Assets › Animations under his name (the folder icon on the bin's Clips header opens it), and dragging one onto his Clip lane lays a play that pairs with the move under it, a clip he lacks bound to him first as his own undo step. focus_character makes that character's actor the shown cutscene's target actor, the one the bin's pieces go to. Right-click a path piece for Rename…, Draw more, Walk here (a move and a walk over it, one undo step) and Delete, or an actor's header or a strip for theirs; + Add actor adds a row. The right column shows the picked strip's card, else the cutscene's name, length, fps and problems. One-off acting is a clip made for one cutscene alone: get_cutscene's one_offs lists them, each {row, clip} with the clip in the session file's form (name, duration, loop, blend, keys [{time, dots [{joint, axis, angle, move, bone, channels}]}], pins: move a fraction of rig height, bone [0,0,0], channels rotation, translation or both), and a strip with one_off true plays its actor's one-off named clip; set_cutscene writes them back. The bin's + One-off adds an empty one and a 2 s play strip of it at the playhead; deleting the last strip that plays one deletes it in the same step. set_cutscene_time one_off {actor, strip} edits it with the character's own tools (pose_joint, set_pins, the key tools, undo and redo step its edits), the character standing where the cutscene has it and the others posed at the cutscene time its playhead stands for; pose_joint world_target drags a joint to a point of the level, which set_pins then holds; one_off false goes back, the whole edit one cutscene step. The one-off is saved with the scene, never in the character's own files. A strip that does not loop follows its one-off's length. Export bakes each one-off a strip plays (pins and aims included) into a glTF animation on stub nodes, a channel only for the joints it keys or holds, in the joint frames of the file the game plays it on: the character's own for an actor with no level node, the level's armature for a stand-in, whose rig is read when the level comes in; a stand-in whose rig differs from the level's in joint names, parents or rest rotations is refused, named in problems; for an actor read from the level, its own armature's frames, carried from Rigsmith's by the rest rotations, never refused for them. When the level comes in, each stand-in reads its node's place, facing, scale and lift again, each actor read from the level reads its rig and clips again from the file, and one whose node is gone keeps what it had, named in problems. export_cutscene writes the .cutscene.glb, as File › Export .glb…'s Cutscene choice does, a place only for actors with no level node; positions here are where an actor's feet stand, and an actor standing in for a level node has its walks written lifted by how far that node's origin stands over its feet (get_cutscenes' lift), since the game puts the node itself on the path; what the game would refuse is refused with the reason.`,
	},
};

<*
 The tool table as an index: `[{name, listed}, …]`, or with each tool's
 description when the caller can afford one.

 Read off the `ToolDef` rather than from a list kept beside it, which is the
 whole point — the schema a tool validates against is the only description of it
 that cannot be wrong, and a hand-written index of a surface this wide is a
 promise to keep two things in step forever.

 `with_descriptions` is the difference between the two doors. A script's
 `crig.help()` carries them, because a script filters the index before anything
 reaches the reply and pays for only the rows it returns. The wire's index does
 not, because it goes straight into the model's context and twenty-seven
 descriptions are thirteen thousand characters — which is the cost this whole
 arrangement exists to avoid. Names are enough to choose from; `{"tool":name}`
 is how the choice is then read.
*>
fn void append_tool_index(DString* out, ToolTable* server, bool with_descriptions)
{
	out.append_char('[');
	for (usz i = 0; i < server.tools_len; i++)
	{
		ToolDef* tool = &server.tools[i];
		if (i > 0) out.append_char(',');
		out.append_string(`{"name":`);
		append_json_string(out, tool.name);
		out.appendf(`,"listed":%s`, tool.hidden ? "false" : "true");
		if (with_descriptions)
		{
			out.append_string(`,"description":`);
			append_json_string(out, tool.description);
		}
		out.append_char('}');
	}
	out.append_char(']');
}

<*
 One tool's registration: `{name, listed, description, schema}`.

 The same bytes on both doors — `get_api_docs` with a `tool` and a script's
 `crig.help(name)` — because it is one function and neither of them formats
 anything of its own.

 @return `false when no tool has that name, having written nothing.`
*>
fn bool append_tool_help(DString* out, ToolTable* server, String name)
{
	for (usz i = 0; i < server.tools_len; i++)
	{
		ToolDef* tool = &server.tools[i];
		if (tool.name != name) continue;

		out.append_string(`{"name":`);
		append_json_string(out, tool.name);
		out.appendf(`,"listed":%s,"description":`, tool.hidden ? "false" : "true");
		append_json_string(out, tool.description);
		// Verbatim: it is already JSON, and quoting it would hand back the
		// characters of the schema instead of the schema.
		out.append_string(`,"schema":`);
		out.append_string(tool.input_schema.len > 0 ? tool.input_schema : "{}");
		out.append_char('}');
		return true;
	}
	return false;
}

// The sentence a bad `topic` or `tool` gets: every name that would have worked.
// A refusal that lists the alternatives is one retry; a refusal that does not is
// a guess.
fn void append_topic_names(DString* detail) @local
{
	for (usz i = 0; i < DOC_TOPICS.len; i++)
	{
		if (i > 0) detail.append_string(i + 1 == DOC_TOPICS.len ? " and " : ", ");
		detail.append_string(DOC_TOPICS[i].name);
	}
}

<*
 get_api_docs.

 @param args : `{"topic": name | "all"} or {"tool": name}; omit both for the index.`
 @param detail : `Filled with what was asked for and what exists, when this faults.`
 @return? DOCS_BAD_ARGS : `No topic or tool of that name, or both were asked for at once.`
*>
fn String? api_docs(AppState* app, Object* args, DString* detail)
{
	String topic = "";
	String tool = "";
	if (args != null && args.is_keyable())
	{
		if (try asked = args.get_string("topic")) topic = asked.trim();
		if (try asked = args.get_string("tool")) tool = asked.trim();
	}

	if (topic.len > 0 && tool.len > 0)
	{
		detail.appendf(
			`get_api_docs takes "topic" or "tool", not both: a topic is a convention every tool follows and a tool is one tool's own arguments. Ask for %s, then for %s.`,
			topic, tool);
		return DOCS_BAD_ARGS~;
	}

	// Every path but a plain topic reads the registry, and that is not worth a
	// branch: the table is literals and one pointer, so building it costs a memcpy
	// of a few kilobytes of stack, and there is no second surface to keep in step
	// with the wire's.
	ToolTable server = new_tool_table(app);

	if (tool.len > 0)
	{
		DString out = dstring::new(mem);
		defer out.free();
		if (!append_tool_help(&out, &server, tool))
		{
			detail.appendf(
				`there is no tool called %s. get_api_docs with no arguments lists every one of them, listed or not.`,
				tool);
			return DOCS_BAD_ARGS~;
		}
		return out.copy_str(mem);
	}

	if (topic == "all") return api_docs_all(&server);
	if (topic.len == 0) return api_docs_index(&server);

	foreach (DocTopic entry : DOC_TOPICS)
	{
		if (entry.name != topic) continue;
		DString out = dstring::new(mem);
		defer out.free();
		out.appendf(`{"version":%d,"topic":`, API_DOCS_VERSION);
		append_json_string(&out, entry.name);
		out.append_string(`,"text":`);
		append_json_string(&out, entry.text);
		out.append_char('}');
		return out.copy_str(mem);
	}

	detail.appendf(`there is no topic called %s. The topics are `, topic);
	append_topic_names(detail);
	detail.append_string(`, or "all" for every one of them.`);
	return DOCS_BAD_ARGS~;
}

<*
 The index: what to ask for next, and nothing a caller has to read past.

 The hidden count is counted rather than written down, because a sentence saying
 twenty-one when the table says twenty-two is the kind of small lie that costs an
 agent a retry.
*>
fn String api_docs_index(ToolTable* server)
{
	DString out = dstring::new(mem);
	defer out.free();
	append_preamble(&out);

	usz hidden = 0;
	for (usz i = 0; i < server.tools_len; i++)
	{
		if (server.tools[i].hidden) hidden++;
	}

	DString reading = dstring::new(mem);
	defer reading.free();
	reading.append_string(`No arguments gives this index. {"topic":"ground"} returns one section in full, {"topic":"all"} returns every section — about twelve thousand characters — and {"tool":"apply_clip"} returns that tool's own description and JSON Schema off the registration itself, which is the same answer a script gets from crig.help(name).`);
	reading.appendf(
		` %d of the tools below are not in tools/list; they are registered and dispatched all the same, and a script reaches each one as crig.ops.<camelCase of its name>. See the scripting topic.`,
		hidden);
	out.append_string(`,"reading":`);
	append_json_string(&out, reading.str_view());

	out.append_string(`,"topics":[`);
	foreach (usz i, DocTopic entry : DOC_TOPICS)
	{
		if (i > 0) out.append_char(',');
		out.append_string(`{"name":`);
		append_json_string(&out, entry.name);
		out.append_string(`,"hook":`);
		append_json_string(&out, entry.hook);
		out.append_char('}');
	}
	out.append_string(`],"tools":`);
	append_tool_index(&out, server, false);
	out.append_char('}');
	return out.copy_str(mem);
}

// Every section, keyed by name — the shape this document had before it was
// sectioned, less the tool summaries the registry now answers for.
fn String api_docs_all(ToolTable* server)
{
	DString out = dstring::new(mem);
	defer out.free();
	append_preamble(&out);
	foreach (DocTopic entry : DOC_TOPICS)
	{
		out.append_char(',');
		append_json_string(&out, entry.name);
		out.append_char(':');
		append_json_string(&out, entry.text);
	}
	out.append_string(`,"tools":`);
	append_tool_index(&out, server, false);
	out.append_char('}');
	return out.copy_str(mem);
}

// The version and the two conventions no section is without. Leaves the object
// open for whatever the caller asked for.
fn void append_preamble(DString* out) @local
{
	out.appendf(`{"version":%d,"space":`, API_DOCS_VERSION);
	append_json_string(out, DOCS_SPACE);
	out.append_string(`,"units":`);
	out.append_string(DOCS_UNITS);
}

fn String? tool_get_api_docs(Object* args, void* user_data, DString* detail) @private
{
	return api_docs((AppState*)user_data, args, detail);
}

// The resource takes no arguments, so it answers with the lot. A client fetches
// a resource because it asked for one, which is the opposite of the always-on
// cost the sectioning exists to cut.
<*
 The API document as three's `get_api_docs` section for Rigsmith.

 Kept as a function because `api_docs_all` builds it from the registrations and
 the `crig://api-docs` resource the tests serve wants the whole of it.
*>
fn String crig_api_docs(AppState* app)
{
	ToolTable server = new_tool_table(app);
	return api_docs_all(&server);
}

<*
 One string in, the docs it names out — the `crig.help(name)` renderer.

 The scripting side of `api_docs`, reading the module-global `tools` table rather
 than building one, because a script only reaches this after `install_crig_script`
 has filled it. The order is tool-first: `crig.help` is documented as "one tool's
 description and JSON Schema", so a name that is both — none are — reads as the
 tool. `""` is the index, `"all"` is every section, a topic name is that section,
 and anything else falls back to the index so a wrong guess still learns what it
 could have asked.

 @return `The docs as JSON, owned by the caller.`
*>
fn String crig_help_text(String name)
{
	if (name.len == 0) return api_docs_index(&tools);
	if (name == "all") return api_docs_all(&tools);

	DString out = dstring::new(mem);
	defer out.free();
	if (append_tool_help(&out, &tools, name)) return out.copy_str(mem);

	foreach (DocTopic entry : DOC_TOPICS)
	{
		if (entry.name != name) continue;
		out.clear();
		out.appendf(`{"version":%d,"topic":`, API_DOCS_VERSION);
		append_json_string(&out, entry.name);
		out.append_string(`,"text":`);
		append_json_string(&out, entry.text);
		out.append_char('}');
		return out.copy_str(mem);
	}

	return api_docs_index(&tools);
}
