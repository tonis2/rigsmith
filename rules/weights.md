# Weights

## An edit to one joint never changes another
- **Rule:** a joint follows the automatic bind until it is edited. Then it holds its own column. No tool rescales or re-derives another joint's weights, except the brush's Add: it paints the joint to the share its strength names and scales the other joints on that vertex down to make room. Nothing ever raises another joint. A joint holding at most `UNUSED_TOTAL` on a painted vertex is noise, not a holder — brush Add leaves it untouched so it is not silently held. Sibling chains (neighbouring fingers) keep zero weight in automatic binds rather than a `SIBLING_LEAK` crumb.
- **Why:** predictability. In the owner's words (2026-10-23): "I don't like rigsmith forcing its automatic changes once I try to edit certain joints". The brush exception (2026-11-07): painting head over a face the body held stopped at 50%; "If I paint 100% with weight paint while face is selected, I think rigsmith should automatically remove weight from body joint at that place." Leaving noise columns untouched (2026-12-01): a single brush Add on one hand joint rescaled `1e-12` sibling crumbs on every finger and silently held all 44 arm and hand joints.
- **Tests:** `an_edit_to_one_joint_never_changes_another` in `test/rules/weight_rules_test.c3`; `held_weights_test.c3`; `the_brush_paints_a_joint_to_the_share_its_strength_names` and `brush_add_leaves_noise_columns_unheld` in `weights_test.c3`; `a_knuckle_holds_only_its_two_joints` in `digit_weights_test.c3`.
- **Tried and rejected:** handing weight to neighbours when a joint is taken off (`others_of`, `field_row`, `restate_share`). Keeping every vertex owned. Make rigid and Smooth weights wrote several columns and were deleted on 2026-10-26.

## Rows need not sum to 1
- **Rule:** a row summing to at most `UNUSED_TOTAL` is an unused vertex, shown by the Unused overlay. Editing never fills it in automatically; only an explicit **Fix weights** (or `fix_unused`) repairs it. Every reader — views, survey, stray/tear checks, skinning and glTF export (`rig::sparsify_skin`) — treats rows summing to at most `UNUSED_TOTAL` identically as unused, so a `1e-12` crumb is never normalised to full weight on an unrelated joint.
- **Why:** editing stays predictable when a joint is brushed off a vertex, while **Fix weights** catches unattached vertices that otherwise snap to the root (`hips`) as spikes in animation (2026-12-01: 22 hand vertices had zero or `1e-12` weights and caused 135× spikes while Fix weights said "No strays or tears").
- **Tests:** `unused_weights_test.c3`; `test/algo/unused_fix_test.c3`; `weights_test.c3`.

## Removing the last joint leaves a vertex truly unused
- **Rule:** a brush Remove on a vertex nobody else holds takes the joint off all the way, in one pass.
- **Why:** a soft stroke left crumbs (1e-5) that still counted as 100% share: the recurring "can't remove thumb from palm" bug. Given the choice of handing the weight on or leaving it unused, the owner chose unused (2026-10-26).
- **Tests:** `weights_test.c3`.
- **Tried and rejected:** handing the weight to the surrounding joint or the parent.

## Every weight write goes through `replace_column`
- **Rule:** one write primitive. `store_column` is the documented exception, for importing a file's weights.
- **Why:** the guards live there. Reading goes through one funnel too, `AppState.weights`.
- **Tests:** `every_reader_counts_the_same_owners`.

## Seam copies keep one weight
- **Rule:** vertices stored twice for UVs or hard edges always take the same weight. `join_column` runs inside `replace_column`, and only writes the column being written.
- **Why:** on nero_3d the run clip opened holes at the neck, collar and hood, and painting one area tore another (2026-10-28). 93 seam pairs had different weights, all from hand edits.
- **Tests:** `copies_of_a_point_keep_one_weight`; tears tests in `weights_test.c3`.

## The tear fix repairs seams only
- **Rule:** it covers seam copies. Each copy takes the row the edits moved furthest from automatic, so the painted side wins.
- **Why:** seams alone (106 vertices) closed every visible hole in the run.
- **Tried and rejected:** automatic layer repair. A cluster copy, a directional copy and a distance blend changed 600 to 1,400 vertices, and broke a belt strap, created spine strays, or never reached zero tears. Don't bring it back without a before and after on a scratch copy.

## Tears close before strays, then unused vertices re-attach
- **Rule:** Fix weights closes tears first, then fixes strays, then fills unused vertices (`sum <= UNUSED_TOTAL`), as one undo step. Each unused weld class takes the chain-isolated (`rig::isolate_chains`) average of its used welded neighbours in a wavefront, falling back to the automatic bind for a completely unused component. When Fix weights leaves any unused vertices, it turns on the Unused overlay.
- **Why:** the stray survey reads one copy of a point, so a stray on the other copy only shows once tears close; removing strays before filling unused vertices stops a neighbour flood from copying a stray onto an unused vertex; isolating chains stops webbing vertices between two fingers from blending sibling fingers.
- **Tests:** `a_stray_on_a_torn_point_goes_from_both_copies`, `one_fix_closes_tears_and_strays_in_one_undo`, `fix_weights_reattaches_unused_vertices_in_one_undo` in `weights_test.c3`; `test/algo/unused_fix_test.c3`.

## Strays scale to the bone they sit on
- **Rule:** a minor weight island is a stray when its gap to its joint's main region and its `pull_apart` both clear either the whole-body thresholds (`STRAY_GAP * height`, `STRAY_PULL * height`) or the surrounding joint's own bone scale (`STRAY_BONE_GAP * bone`, `STRAY_BONE_PULL * bone`, via `skeleton_bone_length`).
- **Why:** on a 1.80 m biped, `0.10 * height` (18 cm) and `0.05 * height` (9 cm/rad) are wider than an entire hand (~17 cm), so a wrist vertex stuck on a finger knuckle (`gap = 3.7 cm`, `pull = 6.7 cm/rad`) went undetected while spiking 3× on every curl. Scaling against the surrounding joint's bone catches finger and thumb strays while keeping knuckle blends and torso seams at zero false positives.
- **Tests:** `test/algo/stray_detection_test.c3`; `weights_test.c3`.

## A stray fix never empties a vertex
- **Rule:** standalone `fix_strays` keeps a stray's joint on any vertex whose remaining joints hold less than `STRAY_REST_FLOOR`, so calling `fix_strays` alone never empties a vertex or promotes a crumb. **Fix weights** (`AppState.fix_weights`), which runs `fix_unused` immediately after `fix_strays` in the same undo step, clears sole-holder strays (and any sub-`STRAY_REST_FLOOR` crumbs above `UNUSED_TOTAL` on those vertices) so `fix_unused` re-attaches them from their chain-isolated welded neighbours. If Fix weights still leaves strays or tears, it turns on Weight preview so the red marks show.
- **Why:** standalone `fix_strays` still guards against leaving vertices unattached (`steiner`, 2026-11-06), while **Fix weights** can repair 100%-stray vertices (such as an imported finger vertex weighted solely to `wrist_L`) in one undoable click once `fix_unused` (2026-12-01) follows it.
- **Tests:** `a_stray_keeps_its_joint_where_nothing_else_holds_the_vertex`, `two_strays_on_a_vertex_leave_one_joint_on_it`, `what_fix_weights_leaves_shows_on_the_mesh`, `fix_weights_repairs_finger_stray_in_one_undo` in `weights_test.c3`.

## Paint carries only downward
- **Rule:** a layer partner takes the painted value only when automatic rows agree and it lies under the painted surface or back to back with it. Paint never carries up onto a covering layer, or sideways.
- **Why:** paint carried onto a hidden layer must not appear as a stray; paint on a covering layer would show.

## One view of the weights
- **Rule:** weight views always draw the edited weights, plainly.
- **Why:** the owner couldn't tell which weights were active.
- **Tried and rejected:** the Compare toggle and the blue hand-edit cast, both removed 2026-10-22.

## Offer one button that finds and fixes, not a readout
- **Rule:** for a defect the user can't fix by hand, add one action that finds it and fixes it, one undo step. What it can't fix stays marked.
- **Why:** the owner called an "Under the cursor" readout useless: hovering never lands on the bad vertex, and it showed a blend they still couldn't fix (2026-10-21). Separate find and fix buttons for strays and tears then cost up to four clicks, and the owner chose one button with no preview (2026-11-06).
- **Tried and rejected:** the cursor readout. Separate find and fix buttons.

## One weight tool at a time
- **Rule:** brush, area and lasso never overlap, and whichever is open owns a press on the mesh, whatever transform tool was left on. Read it through `AppState.weight_tool`.
- **Why:** each mode had this fixed separately (`bcbb7a2`, `25975bf`, `00a32ef`): grow, island click and lasso drag quietly orbited.
- **Tests:** `one_weight_mode_at_a_time`.

## A clip's check measures the skin
- **Rule:** `measure_clip` and the Check panel pose the mesh by its own weights through the clip, and an edge of the mesh pulled past three times its rest length is a `skin_stretch` fault, which makes the verdict needs_work. It also needs to grow past 4% of rig height, or 2% on a piece with at most 5% of the vertices, since a piece should not stretch at all. Each fault names its shell and the two joints holding its ends. A small separate piece split between two joints, and smaller than the gap between them, is a `loose_shell` rig issue whose fix attaches it to the joint both of its holders hang from (a knot between a thigh and the hips goes to the hips).
- **Why:** on a goblin's walk `measure_clip` said usable while a belt knot stretched into a spike and the skirt split down the middle on every step. Only close-up renders showed it.
- **Tried and rejected:** a 2.5× tolerance with 1% growth. It flagged the shipped humanoid's crotch (3.5×, growth 2.7%) and a chest piece on its own clean walk.
- **Tests:** `test/skin_check_test.c3`.

## Cloth hangs from its top joint
- **Rule:** `blend_weights` gives a region (a shell, box, height range or side) to its top joint whole at the top, and blends the side joints in toward the bottom and toward each side, least on the mirror plane. Each vertex takes only the side joint on its own side, and every other joint holding the region is taken off it, as one undo step. Every hand edit that holds a joint's column says so in its answer (`held`).
- **Why:** the binder weights cloth as body: a skirt's hem went 38% to the knees, its middle was shared by two thighs and split on every step, and the fix took a gradient computed outside Rigsmith and 80 `paint_weights` calls.
- **Tests:** `test/region_paint_test.c3`, `test/algo/blend_region_test.c3`, and a row in the every-edit sweep.

## Vertices by where they are
- **Rule:** `paint_weights`, `pin_weights`, `blend_weights` and `get_vertices` take the same region keys: `shell` or `shells`, `box`, `height` and `side`, where left is +X past the mirror plane. Each key narrows the selection, and `get_vertices` lists exactly what a paint over the same keys selects.
- **Why:** finding a goblin's skirt meant parsing the .glb outside Rigsmith, rebuilding its shells by welding positions and checking their order against `get_shells`.
- **Tests:** `test/region_paint_test.c3`.

## An attach says what still holds the piece
- **Rule:** a held column keeps its weights whatever an attach says, so `edit_rig attach` lists under `attach_held` every held joint other than the rider that still holds part of the piece, each with a `paint_weights {weight: 0, shell}` fix that takes it off.
- **Why:** on the goblin a belt attached to the hips after the skirt was blended still stretched 10.9× between a thigh and the hips. The blend had held the thighs, and the attach changed nothing for them.
- **Tests:** `an_attach_says_which_held_joints_still_hold_the_piece` in `test/skin_check_test.c3`.
