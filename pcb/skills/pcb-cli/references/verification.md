# Verification

Use an authorized copy. If KiCad is installed, preserve project and rule files alongside it. Run `kicad-cli pcb drc --format json --output $baseline $board` on the original on-disk revision, then repeat to another output file after saving. Compare violation types, affected UUIDs and unconnected items. Report existing, new and resolved issues separately. A successful process exit means a report was generated. It does not prove electrical correctness. If the board is already dirty, the on-disk file may not represent the session. Resolve this before comparing.

Check the current coordinates and transaction history. On revision conflict discard the plan, inspect again and regenerate it. On external modification preserve both versions and stop. No built-in full DRC or manufacturing export is available in 0.3.
