# Clips

## One door to land a clip
- **Rule:** `land_clip` lands an edit to an existing clip. `author_clip` lands a new one. A library clip that's edited forks into the authored pack, in the rig's joint names, and its row moves with it, so there's one row and that row is the edit.
- **Why:** MCP edits used `author_clip`, which left a second row with the same name, and saving kept the first: the unedited library clip.
- **Tests:** `test/rules/clip_landing_test.c3`.

## A copy of a clip is in the rig's words
- **Rule:** `AppState.duplicate_clip` makes every copy, so a copy of a library clip keeps moving its joints.
- **Why:** the UI's Duplicate skipped the respelling, and those joints stopped moving.
- **Tests:** `a_copy_of_a_library_clip_keeps_moving_its_joints`.

## What get_clip writes, apply_clip reads back whole
- **Rule:** keys, tangents, the gait and the ground survive a round trip, a floor with no feet included.
- **Why:** a round trip flattened tangents and lost the gait. Files lost a stated floor unless it had feet.
- **Tests:** `test/rules/clip_round_trip_test.c3`.

## Import keeps its keys
- **Rule:** how many keys an imported clip keeps is a deliberate setting. The humanoid's Walk_slow imports with 2,081 joint keys.
- **Why:** tidying an angle helper cut the count silently and no test noticed, because the pose barely moved. Fewer keys changes what a user edits.
- **Tests:** `an_imported_clip_keeps_its_keys`.

## A gait can be asked for at a speed
- **Rule:** `author_gait {speed}` chooses the stride and duration so `ground_speed` comes out at that speed. The cycle is 2.3 leg heights times the Froude number to the 0.3, and the stride is the duty's share of it. A given stride or duration is kept and the other worked out. A walk past a Froude number of 0.5, reading model units as metres, carries a warning that a figure that size runs.
- **Why:** the game moves a character one 1 m tile per 0.6 s, and matching the goblin's walk to it was worked out by hand from `ground_speed` and the model's scale.
- **Tests:** `test/gait_speed_test.c3`.
