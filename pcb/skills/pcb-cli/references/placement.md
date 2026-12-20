# Placement

Use query with a reference filter, then match exact reference and UUID. Keep the original board origin. Positive X points right and positive Y down. Returned coordinates are integer nanometres encoded as decimal strings. Angles are decimal degree strings normalized to [0, 360). Positive rotation is counterclockwise.

Use the current boardId, baseRevision and an operations array. Use 1–1000 distinct target IDs. Each entry includes op and id, plus the fields below. Check the matching contracts/v1/placement.schema.json in the package.

| op | Additional fields | Effect |
| --- | --- | --- |
| move | x and y, or dx and dy | Absolute coordinates or relative offsets with mm or nm units |
| rotate | angle | Absolute angle about the part origin, up to six fractional digits |
| rotate | degrees, optional pivotId | Relative rotation. A shared pivot requires a multiple of 90° |
| flip | optional pivotId | Reflect across the vertical line at the pivot, exchange F/B layers and adjust pad geometry |
| lock, unlock | none | Set the placement lock. Obtain explicit authorization before unlocking |

Without pivotId each part uses its own origin. For a group rotation or flip, repeat the same pivotId in every operation including the pivot itself. Positions are evaluated against the same base revision. An invalid target rejects the whole batch. Unchanged parts are omitted from the diff. An entirely unchanged plan is rejected.

Check movable before geometry edits, flippable for flips, and lockable before changing locks. Avoid grouped boards, zones, custom pad shapes and other unsupported structures. Review beforePose and afterPose for every changed part. Check boundaries, design rules and clearance separately. Fixed tracks can become disconnected. Do not infer an electrical connection from overlap.

[plan-placement.ps1](../templates/plan-placement.ps1) prepares a reviewable multi-part plan and stops after diff. [move-one.ps1](../templates/move-one.ps1) prepares a +1 mm X translation and accepts -Apply when authorized. Saving is separate.
