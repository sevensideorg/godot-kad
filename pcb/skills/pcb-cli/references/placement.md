# Placement

Use query with a reference filter, then match the exact reference and UUID. Only movable front-side simple SMD footprints are eligible. The board file origin is unchanged. Positive X points right, positive Y down. Returned coordinates are integer nanometres encoded as decimal strings. Send absolute values with mm or nm. No rotation or layer changes.

An edit batch contains baseRevision and operations. Each operation contains op set to move, id, x and y. Each target appears at most once. The sample [move-one.ps1](../templates/move-one.ps1) creates a plan for a +1 mm X translation. By default it stops after the diff. Use -Apply only with explicit authorization of this exact change. Saving is separate.

The core checks revision, identity, locks, edit subset and coordinate range. Independently verify placement boundaries, design rules and clearance. If required constraints cannot be established, stop before applying.
