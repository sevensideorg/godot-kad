# Session helpers for disposable examples. The caller supplies $Pcb and $board.
function Invoke-BoardCommand {
    (& $Pcb @args --board $board --non-interactive --json | ConvertFrom-Json).data
}
function Submit-BoardEdits([array]$Operations) {
    $revision = (& $Pcb inspect --board $board --json | ConvertFrom-Json).revision
    $request = @{baseRevision=$revision; operations=$Operations} | ConvertTo-Json -Depth 12 -Compress
    $plan = ($request | & $Pcb plan --input - --board $board --json | ConvertFrom-Json).data.plan | ConvertTo-Json -Depth 16 -Compress
    $null = $plan | & $Pcb diff --input - --board $board --json
    $null = $plan | & $Pcb apply --input - --board $board --json
}
