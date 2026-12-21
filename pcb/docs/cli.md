# Concise CLI workflows

Use matching `pcb` and `pcb-core` binaries; `schema.data.commandViews: 1` identifies
these additive commands. The JSON envelope, numeric application version and legacy
command output remain unchanged. See [headless setup](headless.md) for Cloud use.

```sh
pcb get board.kicad_pcb U1
pcb plan board.kicad_pcb --revision N --input edits.json --output plan.json --brief
pcb apply board.kicad_pcb --input plan.json --brief
```

Take `N` and the target UUID from the first response. `edits.json` may contain only
`operations`; conflicting `baseRevision` and `--revision` values are rejected.
Review the plan response and relevant details at `data.report`, then apply that
same `plan.json`. It retains normalized operations, transaction, generated UUIDs
and embedded library bytes. An extra `diff` is optional. A conflict requires
refreshing affected state and replanning; no command substitutes the latest revision.
Apply does not save the board file. Use `save BOARD --revision N` separately.

## Targeted reads

| Command | Result |
| --- | --- |
| `status BOARD` | Current board ID, revision, dirty state, object counts, stackup, refill requirement and Undo/Redo transaction IDs |
| `get BOARD REF_OR_UUID` | One exact footprint: identity, pose, locks, capabilities, groups and pad count |
| `get BOARD REF_OR_UUID --pads` | The same footprint with physical pad details |
| `query BOARD --brief --filter TEXT` | Substring search with compact rows and page metadata |
| `schematic BOARD --brief --filter TEXT --sheet UUID` | Selected symbols with pin counts; omit selectors when unnecessary |
| `symbols --brief --filter TEXT` | Selected library symbol names, prefixes and pin counts |

`BOARD` and `--board BOARD` are alternatives; combining them fails. `get` also
accepts `--target REF_OR_UUID`. It distinguishes U1 from U10, and stops with exit 2
and candidate identities for missing or ambiguous targets. Candidate lists are
limited to 100 with the full match count; group member lists to 20 with explicit
counts and truncation flags. Read capabilities before editing unsupported or
locked shapes. Counts include the unassigned net, as full inspect does.

`query`, `schematic`, `library`, `symbols`, and `catalog search/show` accept
`--limit`/`--offset`. With `--brief` the default page is 20; results provide `total`,
`returned` and `nextOffset` (null at the end). To read pins, geometry or supplier
parameters, omit `--brief` for the selected page or request its full report.
Schematic findings describe the whole circuit, not just the selected page;
`findingScope`, counts and truncation flags make this explicit.

## Summaries and reports

`--brief` emits compact JSON. It is available for status/get/inspect/query,
schematic/library/symbols, plan/sync/diff/apply, history/undo/redo/save, and catalog
search/show. Other commands reject these output options until their summaries are
defined. Normal output without these flags retains its existing structure.

`--report NEW.json` writes the complete response for the requested selection;
it does not expand a page into the whole board. Combined with `--brief`, stdout
contains the summary and an absolute `data.report` path. Brief plan/sync/diff/apply,
history and Undo/Redo create a private temporary report automatically if no path
is supplied. These successful reports persist for inspection; remove them when
the task finishes, or select a persistent workspace path explicitly.

Plan summaries retain warnings, check state, connection completeness, refill
requirements and change IDs/poses. Large fields and lists use `omittedFields`,
counts or truncation flags; read relevant report details before approval.
`ok: true` means the command succeeded, not that the design passed full DRC.
Revision, transaction and replay metadata remain available on apply receipts.

Reports and applicable plan files must be new paths and are published individually
without overwriting. Report staging is checked before an operation. If publication
fails *after* an edit succeeds, the command returns exit 3 with `ok: false`,
`data.operationSucceeded: true` and the actual committed revision/receipt. Do not
assume rollback or regenerate a transaction: inspect state/history before retrying.
The board transaction and separate artifact publications are not one atomic unit.
