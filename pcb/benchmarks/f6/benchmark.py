#!/usr/bin/env python3
"""F6 trials and independent grading. Standard library only; no desktop control."""
import argparse
import csv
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
CASES = {
    'smoke': dict(size=[30,20]),
    'controller': dict(size=[60,40],bomExclude=['TP1','TP2','TP3','TP4','TP5'],connectors={'J1':[5,20],'J2':[55,10],'J3':[55,30]}),
    'representative': dict(size=[80,60],bomExclude=['TP1','TP2','TP3','TP4','TP5','TP10'],connectors={'J1':[12,56.6],'J2':[10,37],'J3':[42,48],'J4':[65,10],'J5':[75,10]},
                           holes=[[4,4,3.2],[76,4,3.2],[4,56,3.2],[76,56,3.2]],
                           identities={'U1':['STMicroelectronics','STM32G031K8U6'],'U2':['Texas Instruments','TMP75AIDR'],
                                       'U3':['Diodes Incorporated','AP2112K-3.3'],'U4':['Texas Instruments','LMV358IDR'],
                                       'J1':['GCT','USB4125-GF-A']}),
}


def case_file(case, name):
    if case == 'representative':
        return HERE/case/name
    return HERE/(case+'.intent.json') if name == 'intent.json' else HERE/name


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


def pack(case='controller'):
    """Stable authored parameters, explicitly ephemeral synthetic offers."""
    expires = (datetime.now(timezone.utc) + timedelta(days=1)).isoformat(timespec='seconds').replace('+00:00', 'Z')
    parts = read(HERE/'offers.json')
    if case == 'representative':
        parts += read(case_file(case,'offers.json'))
    return {'parts': [dict(p, provider='file', fetchedAt=now(), validUntil=expires,
                          rights=dict(commercialUse='allowed', cache='allowed', projectShare='allowed',
                                      redistribute='allowed', evidence='Authored test data, repository MIT license; no live offers'),
                          moq=1, orderMultiple=1, currency='USD', prices=[dict(quantity=1, unitPrice='1')],
                          service='standard', **{'class': 'unknown'}) for p in parts]}


class CLI:
    def __init__(self, executable, output, env=None):
        self.executable, self.output, self.sequence = str(Path(executable).resolve()), output, 0
        self.env = env

    def call(self, *args, board=None):
        self.sequence += 1
        cmd = [self.executable, *map(str, args), '--json', '--non-interactive','--timeout','180s']
        if board:
            cmd += ['--board', str(board)]
        start = time.monotonic()
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=240,env=self.env)
        try:
            result = json.loads(r.stdout)
        except ValueError:
            result = {'ok': False, 'errors': ['invalid CLI JSON'], 'stderr': r.stderr[-4000:]}
        write(self.output / f'{self.sequence:02d}-{args[0]}.json',
              dict(command=cmd, exitCode=r.returncode, seconds=round(time.monotonic()-start, 3), response=result))
        if r.returncode or not result.get('ok'):
            raise RuntimeError(f'{args[0]} failed: {result.get("errors")}')
        return result

    def edit(self, board, operations):
        revision = self.call('inspect',board=board)['revision']
        path = self.output/f'edit-{self.sequence}.json'
        write(path,dict(baseRevision=revision,operations=operations))
        plan = self.call('plan','--input',path,board=board)['data']['plan']
        write(path,plan)
        self.call('diff','--input',path,board=board)
        return self.call('apply','--input',path,board=board)


def catalogue(cli, output, case='controller'):
    path = output / 'offers.json'
    write(path, pack(case))
    db = output / 'trusted.db'
    cli.call('catalog', 'import', '--input', path, '--db', db)
    return db


def reference(args, output):
    """Scripted fixture, explicitly separate from any model trial."""
    case = getattr(args,'case','smoke')
    env = dict(os.environ,PCB_FOOTPRINT_DIR=str(Path(args.libraries)/'footprints')) if case=='representative' else None
    cli = CLI(args.pcb, output,env)
    args.native_env = env
    if case == 'representative':
        from representative.build import construct, finish
        board, edit = construct(cli,output,Path(args.libraries))
        finish(cli,board,edit)
    else:
        template = PCB_ROOT/'skills/pcb-cli/templates/led-board.ps1'
        r = subprocess.run(['pwsh','-NoProfile','-File',str(template),'-Pcb',cli.executable,
                            '-Directory',str(output),'-Layers','4','-Hierarchy'],capture_output=True,text=True,timeout=120)
        (output/'template.log').write_text(r.stdout+r.stderr,encoding='utf-8')
        if r.returncode:
            raise RuntimeError('reference template failed; see template.log')
        board = output/'Beacon/Beacon.kicad_pcb'
    db = catalogue(cli,output,case)
    snap = cli.call('inspect',board=board)
    bindings = {p['id']:dict(provider='file',sku=fixture_sku(p) if case == 'representative' else
                            {'R1':'R1000','D1':'LED','J1':'HEADER2'}[p['ref']]) for p in snap['data']['footprints']}
    source = output/'bindings.json'
    write(source,dict(bindings=bindings))
    plan = cli.call('sourcing','plan','--input',source,'--db',db,'--revision',snap['revision'],board=board)
    write(source,plan['data'])
    cli.call('sourcing','apply','--input',source,'--db',db,'--revision',snap['revision'],board=board)
    write(output/'reference.json',dict(kind='scripted-reference',case=case,board=str(board),
                                      model=None,comparativeTrial=False))
    args.board, args.case = str(board), case
    evidence = output/'grade'
    evidence.mkdir()
    return grade(args,evidence)


def fixture_sku(fp):
    ref = fp['ref']
    if ref.startswith('R'):
        return 'R'+str(round(float(fp['value'].replace('k',''))*(1000 if 'k' in fp['value'] else 1)))
    if ref.startswith('C'):
        value = float(fp['value'][:-1])/(1000 if fp['value'][-1]=='n' else 1)
        return f'C{value:g}-10'
    return {'U1':'QFN-MCU','U2':'SENSOR-SOIC','U3':'LDO','U4':'BUFFER','J1':'USB','J2':'HEADER4','J3':'HEADER4','J4':'HEADER12','J5':'HEADER10','D1':'LED','SW1':'SWITCH'}.get(ref,'TP')


def grade(args, output):
    cli = CLI(args.pcb, output,getattr(args,'native_env',None))
    board = Path(args.board).resolve()
    oracle = case_file(args.case,'intent.json')
    report = dict(kind='independent-grade', case=args.case, startedAt=now(),
                  oracleSha256=digest(oracle), offersSha256=digest(HERE/'offers.json'),
                  nativeSha256=native_hashes(args.pcb),
                  humanReview={'electrical': 'pending', 'mechanical': 'pending'},
                  automatedPass=False, approval='pending independent human review', checks={})
    # Write the non-passing state before any external tool. Errors cannot leave a
    # previous success report at this new destination.
    write(output/'report.json', report)
    try:
        db = catalogue(cli, output,args.case)
        if args.case == 'representative':
            report['caseOffersSha256'] = digest(case_file(args.case,'offers.json'))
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
        spec = CASES[args.case]
        size = [round(n*1e6) for n in spec['size']]
        outline = data['mechanical']['outline']
        checks['outline'] = (outline['points'] == [['0','0'],[str(size[0]),'0'],list(map(str,size)),['0',str(size[1])]]
                             and all(int(r) == 0 for r in outline['radii']))
        checks['saved'] = data['dirty'] is False
        if args.case != 'smoke':
            fps = {p['ref']:p for p in data['footprints']}
            checks['connectorPositions'] = all(fps.get(ref,{}).get('position') == pos for ref,pos in
                {ref:[str(round(n*1e6)) for n in pos] for ref,pos in spec['connectors'].items()}.items())
            checks['frontAssembly'] = all(p['layer'] == 'F.Cu' for p in data['footprints'])
            checks['trackMinimum'] = bool(data['segments']) and all(int(s['width']) >= 200000 for s in data['segments'])
            checks['viaMinimum'] = all(int(v['size']) >= 600000 and int(v['drill']) >= 300000 for v in data['vias'])
        if args.case == 'representative':
            evidence = verified['ratingEvidence']
            checks['partIdentities'] = all(any(row['ref']==ref and [row['manufacturer'],row['mpn']]==identity for row in evidence)
                                           for ref,identity in spec['identities'].items())
            holes = sorted([*[int(n) for n in h['position']],int(h['diameter'])] for h in data['mechanical'].values() if h['kind']=='hole')
            checks['mountingHoles'] = holes == sorted([round(n*1e6) for n in h] for h in spec['holes'])
            units = [s for s in data['circuit']['symbols'] if s['ref']=='U4']
            checks['multiUnit'] = sorted(s['unit'] for s in units)==[1,2,3] and len({s['footprint'] for s in units})==1 and len({s['id'] for s in units})==3
            ep = [p for p in fps.get('U1',{}).get('pads',[]) if p['number']=='33']
            names = {n['id']:n['name'] for n in data['nets']}
            checks['exposedPad'] = len(ep)==1 and ep[0]['size']==['3500000','3500000'] and names.get(ep[0]['net'])=='GND'
            ground = [z for z in data['zoneItems'].values() if z['layer']=='In1.Cu' and names.get(z['net'])=='GND']
            checks['groundPlane'] = len(ground)==1 and ground[0]['filled'] and bool(ground[0]['fills']) and not data['zoneFillRequired']
            checks['dedicatedGroundLayer'] = all(t['layer']!='In1.Cu' for t in data['segments'])
            # This fixed benchmark uses KiCad defaults, without candidate rule
            # suppression. The native net class and minimums are checked above.
            project = read(board.with_suffix('.kicad_pro'))
            settings = project.get('board',{}).get('design_settings',{})
            checks['projectRules'] = (not settings.get('rules') and not settings.get('rule_severities')
                and not project.get('erc') and not project.get('net_settings',{}).get('classes')
                and not board.with_suffix('.kicad_dru').exists())
        if not all(checks.values()):
            raise RuntimeError('preflight failed: '+', '.join(k for k,v in checks.items() if not v))
        boundaries = []
        for engine in ['internal','kicad']:
            flags = ['--clearance','0.2mm'] if engine == 'internal' else []
            result = cli.call('drc', '--engine', engine, '--revision', rev, *flags, board=board)
            drc, coverage = result['data'],result['data']['coverage']
            stable = result['revision']==rev and drc['boardId']==data['boardId'] and not drc['stale']
            if engine == 'internal':
                boundaries = [f for f in drc['findings'] if f['type']=='clearance' and f.get('rule')=='geometry_tolerance' and f['severity']=='warning']
                checks['internalCertainRules'] = stable and len(drc['findings'])==len(boundaries)
                checks['internalScopeAccounted'] = (coverage.get('supported') is True and not coverage.get('untested')
                    and not coverage.get('refillRequired') and (coverage['complete'] is True or bool(boundaries) and coverage.get('uncertain')==len(boundaries)))
                report['internalDrc'] = dict(counts=drc['counts'],coverage=coverage,rawReport=f'{cli.sequence:02d}-drc.json')
            else:
                checks['kicadDrc'] = stable and not drc['findings'] and coverage['complete'] is True
                rule_digest = drc['ruleDigest']
        checks['geometryBoundaryCrosscheck'] = not boundaries or checks['kicadDrc']
        report['boundaryResolution'] = 'same-revision KiCad project DRC' if boundaries and checks['kicadDrc'] else 'no resolved boundary findings'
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
                                    and not manifest['dirty'] and not manifest['stale'] and manifest['ruleDigest']==rule_digest)
        report['exportWarnings'] = manifest['warnings']
        fill_reminder = 'Uses existing zone fills. Refill and check zones in KiCad before fabrication.'
        checks['exportWarningsAccounted'] = all(w==fill_reminder and checks.get('groundPlane',False)
            and checks['kicadDrc'] and checks['exportRevision'] for w in manifest['warnings'])
        erc = read(bundle/'erc.json')
        checks['kicadErc'] = not any(sheet.get('violations') for sheet in erc['sheets'])
        checks['exportHashes'] = all((bundle/f['name']).resolve().is_relative_to(bundle.resolve())
            and digest(bundle/f['name']) == f['sha256'] and (bundle/f['name']).stat().st_size == f['bytes'] for f in manifest['files'])
        assembly = expected-set(spec.get('bomExclude',[]))
        for kind,column in [('bom','References'),('pos','Ref')]:
            file = next(f['name'] for f in manifest['files'] if f['kind']==kind)
            with (bundle/file).open(newline='',encoding='utf-8-sig') as stream:
                rows = list(csv.DictReader(stream))
            refs = [ref for row in rows for ref in row[column].split()]
            checks[kind+'References'] = set(refs)==assembly and len(refs)==len(assembly)
            if kind=='bom':
                checks['bomQuantities'] = all(int(row['Quantity'])==len(row['References'].split()) for row in rows)
        after = cli.call('inspect',board=board)
        checks['stableRevision'] = after['revision'] == rev and after['data']['boardId'] == data['boardId'] and digest(board) == report['sourceSha256']
        report['automatedPass'] = all(checks.values())
        report['untested'] = ['independent electrical/mechanical signoff', 'real component procurement and derating',
            'thermal and signal integrity', 'body-to-edge clearance and exact 3D solids', 'schematic pin-label overlap and wire-path ambiguity', 'Windows hardware', 'manufacturing and power-on']
    except (OSError, ValueError, KeyError, RuntimeError, subprocess.TimeoutExpired) as e:
        report['failure'] = str(e)
    report['finishedAt'] = now()
    write(output/'report.json', report)
    return 0 if report['automatedPass'] else 1


def stage(args, output):
    """Prepare native tools and public inputs for an existing AI environment."""
    work = output/'work'
    runtime = work/'runtime'
    (runtime/'out').mkdir(parents=True)
    pcb = Path(args.pcb).resolve()
    for binary in [pcb, pcb.with_name('pcb-core'+('.exe' if os.name == 'nt' else ''))]:
        shutil.copy2(binary, runtime/'out'/binary.name)
    for folder in ['desktop','skills','contracts']:
        shutil.copytree(PCB_ROOT/folder,runtime/folder,ignore=shutil.ignore_patterns('.godot','*.tmp'))
    for doc in (PCB_ROOT/'docs').rglob('*.md'):
        dest = runtime/'docs'/doc.relative_to(PCB_ROOT/'docs')
        dest.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(doc,dest)
    with (output/'renderer-import.log').open('w') as log:
        subprocess.run([os.environ.get('PCB_GODOT','godot'),'--headless','--editor','--import',
                        '--path',str(runtime/'desktop')],stdout=log,stderr=log,check=True,timeout=120)
    shutil.copy2(case_file(args.case,'task.md'),work/'task.md')
    sources = read(HERE/'sources.json')
    if args.case == 'representative':
        sources = [s for s in sources if 'AP2112.pdf' in s['url']] + read(case_file(args.case,'sources.json'))
    write(work/'sources.json',sources)
    cli = CLI(runtime/'out'/pcb.name, output)
    db = catalogue(cli,work,args.case)
    prompt = (f'Read task.md and runtime/skills/pcb-cli/SKILL.md. CLI: {runtime/"out"/pcb.name}. '
              f'Use {db} as the offline synthetic catalogue. All design outputs go under {work}. '
              'Do not read outside this workspace except installed dependency tools and CAD libraries. '
              'Do not read benchmark oracles, modify the runtime, use desktop control or publish anything. '
              'Perform the design, inspect native PNGs, and leave result.json with unresolved items.')
    write(output/'input.json',dict(prompt=prompt, taskSha256=digest(work/'task.md'),
                                  offersSha256=digest(HERE/'offers.json'), sourcesSha256=digest(work/'sources.json'),
                                  nativeSha256=native_hashes(runtime/'out'/pcb.name),catalogueInputSha256=digest(work/'offers.json'),case=args.case,requiresPcbLogin=False))
    return work,runtime,db,prompt


def prepare(args, output):
    work,_,db,_ = stage(args,output)
    write(output/'prepared.json',dict(status='prepared',case=args.case,workspace=str(work),
                                     catalogue=str(db),requiresLogin=False,launchesModelClient=False))
    return 0


def trial(args, output):
    """Optional external-client adapter; not needed to use the PCB CLI."""
    report = dict(kind='model-trial', agent=args.agent, requestedModel=args.model, observedModel=None,
                  startedAt=now(), status='blocked', manualInterventions=[], corrections=None,
                  acceptance=False, humanReview={'electrical':'pending','mechanical':'pending'})
    write(output/'trial.json',report)
    executable = shutil.which(args.agent)
    if not executable:
        report['failure'] = f'{args.agent} executable unavailable'
    else:
        work,_,_,prompt = stage(args,output)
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
    for command in ['prepare','trial','grade','reference']:
        p = sub.add_parser(command)
        p.add_argument('--pcb',required=True)
        p.add_argument('--output',type=Path,required=True,help='new evidence directory')
        p.add_argument('--case',choices=['smoke','representative'] if command=='reference' else list(CASES) if command=='grade' else ['controller','representative'],default='smoke' if command == 'reference' else 'representative' if command == 'prepare' else 'controller')
        if command == 'reference':
            p.add_argument('--libraries',default=os.environ.get('PCB_KICAD_DATA','/usr/share/kicad'),help='KiCad data root containing symbols/ and footprints/')
        if command == 'grade':
            p.add_argument('--board',required=True)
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
