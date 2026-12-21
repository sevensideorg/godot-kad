#!/usr/bin/env python3
"""F6 trials and independent grading. Standard library only; no desktop control."""
import argparse
from datetime import datetime, timedelta, timezone
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import time

HERE = Path(__file__).resolve().parent
PCB_ROOT = HERE.parents[1]


def now():
    return datetime.now(timezone.utc).isoformat(timespec='seconds').replace('+00:00', 'Z')


def read(path):
    return json.loads(Path(path).read_text(encoding='utf-8'))


def write(path, value):
    Path(path).write_text(json.dumps(value, indent=2) + '\n', encoding='utf-8')


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def native_hashes(executable):
    pcb = Path(executable).resolve()
    return {p.name: digest(p) for p in [pcb,pcb.with_name('pcb-core'+('.exe' if os.name == 'nt' else ''))]}


def pack():
    """Stable authored parameters, explicitly ephemeral synthetic offers."""
    expires = (datetime.now(timezone.utc) + timedelta(days=1)).isoformat(timespec='seconds').replace('+00:00', 'Z')
    return {'parts': [dict(p, provider='file', fetchedAt=now(), validUntil=expires,
                          rights=dict(commercialUse='allowed', cache='allowed', projectShare='allowed',
                                      redistribute='allowed', evidence='Authored test data, repository MIT license; no live offers'),
                          moq=1, orderMultiple=1, currency='USD', prices=[dict(quantity=1, unitPrice='1')],
                          service='standard', **{'class': 'unknown'}) for p in read(HERE / 'offers.json')]}


class CLI:
    def __init__(self, executable, output):
        self.executable, self.output, self.sequence = str(Path(executable).resolve()), output, 0

    def call(self, *args, board=None):
        self.sequence += 1
        cmd = [self.executable, *map(str, args), '--json', '--non-interactive']
        if board:
            cmd += ['--board', str(board)]
        start = time.monotonic()
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=240)
        try:
            result = json.loads(r.stdout)
        except ValueError:
            result = {'ok': False, 'errors': ['invalid CLI JSON'], 'stderr': r.stderr[-4000:]}
        write(self.output / f'{self.sequence:02d}-{args[0]}.json',
              dict(command=cmd, exitCode=r.returncode, seconds=round(time.monotonic()-start, 3), response=result))
        if r.returncode or not result.get('ok'):
            raise RuntimeError(f'{args[0]} failed: {result.get("errors")}')
        return result


def catalogue(cli, output):
    path = output / 'offers.json'
    write(path, pack())
    db = output / 'trusted.db'
    cli.call('catalog', 'import', '--input', path, '--db', db)
    return db


def reference(args, output):
    """Reuse the existing four-layer example; this is explicitly not an AI run."""
    cli = CLI(args.pcb, output)
    template = PCB_ROOT/'skills/pcb-cli/templates/led-board.ps1'
    r = subprocess.run(['pwsh','-NoProfile','-File',str(template),'-Pcb',cli.executable,
                        '-Directory',str(output),'-Layers','4','-Hierarchy'],capture_output=True,text=True,timeout=120)
    (output/'template.log').write_text(r.stdout+r.stderr,encoding='utf-8')
    if r.returncode:
        raise RuntimeError('reference template failed; see template.log')
    board = output/'Beacon/Beacon.kicad_pcb'
    db = catalogue(cli,output)
    snap = cli.call('inspect',board=board)
    bindings = {p['id']:dict(provider='file',sku={'R1':'R1000','D1':'LED','J1':'HEADER2'}[p['ref']])
                for p in snap['data']['footprints']}
    source = output/'bindings.json'
    write(source,dict(bindings=bindings))
    plan = cli.call('sourcing','plan','--input',source,'--db',db,'--revision',snap['revision'],board=board)
    write(source,plan['data'])
    cli.call('sourcing','apply','--input',source,'--db',db,'--revision',snap['revision'],board=board)
    write(output/'reference.json',dict(kind='scripted-reference',case='smoke',board=str(board),
                                      model=None,comparativeTrial=False))
    args.board, args.case = str(board), 'smoke'
    evidence = output/'grade'
    evidence.mkdir()
    return grade(args,evidence)


def grade(args, output):
    cli = CLI(args.pcb, output)
    board = Path(args.board).resolve()
    oracle = HERE / f'{args.case}.intent.json'
    report = dict(kind='independent-grade', case=args.case, startedAt=now(),
                  oracleSha256=digest(oracle), offersSha256=digest(HERE/'offers.json'),
                  nativeSha256=native_hashes(args.pcb),
                  humanReview={'electrical': 'pending', 'mechanical': 'pending'},
                  automatedPass=False, approval='pending independent human review', checks={})
    # Write the non-passing state before any external tool. Errors cannot leave a
    # previous success report at this new destination.
    write(output/'report.json', report)
    try:
        db = catalogue(cli, output)
        before = cli.call('inspect', board=board)
        rev, data = before['revision'], before['data']
        checks = report['checks']
        report.update(board=str(board), boardId=data['boardId'], revision=rev, sourceSha256=digest(board))
        verified = cli.call('verify', '--input', oracle, '--revision', rev, '--db', db, board=board)['data']
        checks['intentAndRatings'] = verified['matches'] is True and not verified.get('unverified')
        checks['basicErc'] = not verified['ercFindings']
        expected = set(read(oracle)['values'])
        checks['components'] = {p['ref'] for p in data['footprints']} == expected and len(data['footprints']) == len(expected)
        stack = data['stackup']
        checks['stackup'] = stack['layers'] == ['F.Cu','In1.Cu','In2.Cu','B.Cu'] and stack['total'] == 1600000
        size = [30000000,20000000] if args.case == 'smoke' else [60000000,40000000]
        outline = data['mechanical']['outline']
        checks['outline'] = (outline['points'] == [['0','0'],[str(size[0]),'0'],list(map(str,size)),['0',str(size[1])]]
                             and all(int(r) == 0 for r in outline['radii']))
        checks['saved'] = data['dirty'] is False
        if args.case == 'controller':
            fps = {p['ref']:p for p in data['footprints']}
            checks['connectorPositions'] = all(fps.get(ref,{}).get('position') == pos for ref,pos in
                {'J1':['5000000','20000000'],'J2':['55000000','10000000'],'J3':['55000000','30000000']}.items())
            checks['frontAssembly'] = all(p['layer'] == 'F.Cu' for p in data['footprints'])
            checks['trackMinimum'] = bool(data['segments']) and all(int(s['width']) >= 200000 for s in data['segments'])
            checks['viaMinimum'] = all(int(v['size']) >= 600000 and int(v['drill']) >= 300000 for v in data['vias'])
        for engine in ['internal','kicad']:
            flags = ['--clearance','0.2mm'] if engine == 'internal' else []
            drc = cli.call('drc', '--engine', engine, '--revision', rev, *flags, board=board)['data']
            coverage = drc['coverage']
            checks[engine+'Drc'] = (drc['engine'] == engine and not drc['stale'] and not drc['findings']
                                   and coverage['complete'] is True and not coverage.get('untested')
                                   and not coverage.get('refillRequired') and not coverage.get('uncertain'))
        ids = {p['id'] for p in data['footprints']} | {s['id'] for s in data['circuit']['symbols']}
        images = []
        views = [('schematic', sheet) for sheet in ['', *sorted(data['circuit']['sheets'])]] + [('pcb',''),('3d','')]
        for view, sheet in views:
            name = view+('-'+sheet if sheet else '')
            flags = ['--sheet',sheet] if sheet else []
            image = cli.call('render','--view',view,'--revision',rev,'--output',output/(name+'.png'),*flags,board=board)
            meta = image['data']
            targets = {t['id'] for t in meta['targets']}
            expected_targets = ({s['id'] for s in data['circuit']['symbols'] if s['sheet'] == sheet}
                                if view == 'schematic' else {p['id'] for p in data['footprints']})
            checks[name+'Image'] = image['revision'] == rev and targets == expected_targets and targets <= ids
            if view == 'schematic':
                checks[name+'Text'] = not meta['textOverlaps']
            images.append(dict(view=view, sheet=sheet, revision=rev, sha256=digest(meta['path']), targets=sorted(targets)))
        report['images'] = images
        bundle = output/'fabrication'
        cli.call('export','--format','gerber,drill,bom,pos,schematic','--drc','--revision',rev,'--output',bundle,board=board)
        manifest = read(bundle/'manifest.json')
        checks['exportRevision'] = (manifest['boardId'] == data['boardId'] and manifest['revision'] == rev
                                    and not manifest['dirty'] and not manifest['stale'] and not manifest['warnings'])
        checks['exportHashes'] = all((bundle/f['name']).resolve().is_relative_to(bundle.resolve())
            and digest(bundle/f['name']) == f['sha256'] and (bundle/f['name']).stat().st_size == f['bytes'] for f in manifest['files'])
        after = cli.call('inspect',board=board)
        checks['stableRevision'] = after['revision'] == rev and after['data']['boardId'] == data['boardId'] and digest(board) == report['sourceSha256']
        report['automatedPass'] = all(checks.values())
        report['untested'] = ['independent electrical/mechanical signoff', 'real component procurement and derating',
            'thermal and signal integrity', 'body-to-edge clearance and exact 3D solids', 'Windows hardware', 'manufacturing and power-on']
    except (OSError, ValueError, KeyError, RuntimeError, subprocess.TimeoutExpired) as e:
        report['failure'] = str(e)
    report['finishedAt'] = now()
    write(output/'report.json', report)
    return 0 if report['automatedPass'] else 1


def trial(args, output):
    """One actual CLI invocation, with raw events. Never substitute a script run."""
    report = dict(kind='model-trial', agent=args.agent, requestedModel=args.model, observedModel=None,
                  startedAt=now(), status='blocked', manualInterventions=[], corrections=None,
                  acceptance=False, humanReview={'electrical':'pending','mechanical':'pending'})
    write(output/'trial.json',report)
    executable = shutil.which(args.agent)
    if not executable:
        report['failure'] = f'{args.agent} executable unavailable'
    else:
        work = output/'work'
        runtime = work/'runtime'
        (runtime/'out').mkdir(parents=True)
        pcb = Path(args.pcb).resolve()
        for binary in [pcb, pcb.with_name('pcb-core'+('.exe' if os.name == 'nt' else ''))]:
            shutil.copy2(binary, runtime/'out'/binary.name)
        for folder in ['desktop','skills','contracts']:
            shutil.copytree(PCB_ROOT/folder,runtime/folder,ignore=shutil.ignore_patterns('.godot','*.tmp'))
        with (output/'renderer-import.log').open('w') as log:
            subprocess.run([os.environ.get('PCB_GODOT','godot'),'--headless','--editor','--import',
                            '--path',str(runtime/'desktop')],stdout=log,stderr=log,check=True,timeout=120)
        shutil.copy2(HERE/'task.md',work/'task.md')
        shutil.copy2(HERE/'sources.json',work/'sources.json')
        cli = CLI(runtime/'out'/pcb.name, output)
        db = catalogue(cli,work)
        prompt = (f'Read task.md and runtime/skills/pcb-cli/SKILL.md. CLI: {runtime/"out"/pcb.name}. '
                  f'Use {db} as the offline synthetic catalogue. All design outputs go under {work}. '
                  'Do not read outside this workspace except installed dependency tools and CAD libraries. '
                  'Do not read benchmark oracles, modify the runtime, use desktop control or publish anything. '
                  'Perform the design, inspect native PNGs, and leave result.json with unresolved items.')
        write(output/'input.json',dict(prompt=prompt, taskSha256=digest(work/'task.md'),
                                      offersSha256=digest(HERE/'offers.json'), sourcesSha256=digest(work/'sources.json'),
                                      nativeSha256=native_hashes(runtime/'out'/pcb.name)))
        if args.agent == 'codex':
            cmd = [executable,'exec','--ignore-user-config','--ephemeral','--sandbox','workspace-write',
                   '--skip-git-repo-check','--json','--model',args.model,'-C',str(work),prompt]
        else:
            cmd = [executable,'-p','--model',args.model,'--output-format','stream-json','--verbose',prompt]
        report['command'] = cmd
        report['cliVersion'] = subprocess.run([executable,'--version'],capture_output=True,text=True,timeout=20).stdout.strip()
        try:
            with (output/'events.jsonl').open('w') as stdout, (output/'stderr.log').open('w') as stderr:
                proc = subprocess.Popen(cmd,cwd=work,stdout=stdout,stderr=stderr,start_new_session=os.name!='nt')
                try:
                    code = proc.wait(timeout=args.timeout)
                except subprocess.TimeoutExpired:
                    if os.name == 'nt':
                        subprocess.run(['taskkill','/PID',str(proc.pid),'/T','/F'],capture_output=True,timeout=20)
                    else:
                        os.killpg(proc.pid,signal.SIGKILL)
                    proc.wait()
                    raise
            report['exitCode'] = code
            report['status'] = 'completed-ungraded' if code == 0 and (work/'result.json').is_file() else 'failed'
        except subprocess.TimeoutExpired:
            report.update(status='timed-out', failure='model CLI time limit exceeded')
        report['traceReview'] = 'pending: verify observed model, corrections, image reading and interventions from raw events; final prose is not evidence'
    report['finishedAt'] = now()
    write(output/'trial.json',report)
    return 0 if report['status'] == 'completed-ungraded' else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command',required=True)
    for command in ['trial','grade','reference']:
        p = sub.add_parser(command)
        p.add_argument('--pcb',required=True)
        p.add_argument('--output',type=Path,required=True,help='new evidence directory')
        if command == 'grade':
            p.add_argument('--board',required=True)
            p.add_argument('--case',choices=['controller','smoke'],default='controller')
        elif command == 'trial':
            p.add_argument('--agent',choices=['codex','claude'],required=True)
            p.add_argument('--model',required=True,help='explicit model ID; actual model must be checked in events')
            p.add_argument('--timeout',type=int,default=1800)
    args = parser.parse_args()
    if args.command == 'trial' and args.timeout <= 0:
        parser.error('positive timeout required')
    args.output = args.output.resolve()
    args.output.mkdir(parents=True,exist_ok=False)
    try:
        return globals()[args.command](args,args.output)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as e:
        path = args.output/('trial.json' if args.command == 'trial' else 'report.json')
        report = read(path) if path.exists() else dict(kind=args.command)
        report.update(status='failed',failure=str(e),finishedAt=now(),acceptance=False)
        write(path,report)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
