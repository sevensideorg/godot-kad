"""Scripted reference fixture using the public PCB CLI, not an external AI trial."""
import json
from pathlib import Path
import uuid

HERE = Path(__file__).resolve().parent


def load(name):
    return json.loads((HERE/name).read_text())


def schematic_point(values):
    # KiCad connection points use the project default 50 mil grid.
    return [str(round(v/1.27)*1270000)+'nm' for v in values]


def construct(cli, output, libraries):
    layout = load('layout.json')
    info = cli.call('new','--directory',output,'--name','Representative','--layers','4',
                    '--width','80mm','--height','60mm')['data']
    board = Path(info['board'])
    def edit(ops):
        return cli.edit(board,ops)
    def library(file, key):
        models = cli.call('symbols','--input',libraries/'symbols'/file)['data']['models']
        return models[key]
    models = {
        'U1':library('MCU_ST_STM32G0.kicad_sym','KiCad:STM32G031K_4-6-8_Ux'),
        'U4':library('Amplifier_Operational.kicad_sym','KiCad:LM2904'),
    }
    # These authored pin tables are transcribed from the cited manufacturer
    # diagrams. The external power port explicitly declares source/return roles,
    # equivalent to annotating the specified external supply with power flags.
    def definition(prefix, pins):
        return dict(prefix=prefix,pins={k:dict(label=label,type=kind) for k,(label,kind) in pins.items()})
    models['U2']=definition('U',{'1':('SDA','bidirectional'),'2':('SCL','input'),'3':('ALERT','open_collector'),
                               '4':('GND','power_in'),'5':('A2','input'),'6':('A1','input'),'7':('A0','input'),'8':('V+','power_in')})
    models['U3']=definition('U',{'1':('VIN','power_in'),'2':('GND','power_in'),'3':('EN','input'),
                               '4':('NC','no_connect'),'5':('VOUT','power_out')})
    usb={'A5':('CC1','passive'),'A9':('VBUS','power_out'),'A12':('GND','power_out'),
         'B5':('CC2','passive'),'B9':('VBUS','passive'),'B12':('GND','passive'),'S1':('SHIELD','passive')}
    models['J1']=definition('J',usb)
    models['TP']=definition('TP',{'1':('','passive')})
    for ref in ['J4','J5']:
        count=12 if ref=='J4' else 10
        models[ref]=definition('J',{str(n):('','passive') for n in range(1,count+1)})
    sheets={name:str(uuid.uuid4()) for name in layout['sheets']}
    edit([dict(op='setSheet',id=id,parent='',name=name) for name,id in sheets.items()])
    assignments={ref:(name,i) for name,refs in layout['sheets'].items() for i,ref in enumerate(refs)}
    ops=[]
    for ref,part in layout['parts'].items():
        name,index=assignments[ref]
        pos=[45+(index%3)*85,30+(index//3)*48]
        if ref=='U1':pos=[65,78]
        if name=='Controller' and ref!='U1':pos=[175,30+index*30]
        if name=='Analog':
            # Unit IDs and positions are queried below, including the power unit.
            pos=[45+((index-1)%3)*85,90+((index-1)//3)*48] if ref!='U4' else [40,35]
        model=models.get(ref,models.get('TP') if ref.startswith('TP') else None)
        op=dict(op='addFootprint',package=part['package'],ref=ref,value=part['value'],
                position=[f'{x}mm' for x in part['position']],symbol=schematic_point(pos),sheet=sheets[name])
        if model: op.update(model='F6:'+('TestPoint' if ref.startswith('TP') else ref),definition=model)
        elif ref[0]=='R':op['model']='Resistor'
        elif ref[0]=='C':op['model']='Capacitor'
        elif ref=='D1':op['model']='LED'
        elif ref=='SW1':op['model']='Switch'
        else:op['model']='Connector 4'
        ops.append(op)
    edit(ops)
    initial=cli.call('inspect',board=board)['data']
    labels=[dict(op='moveReference',id=p['id'],local=[f'{v}mm' for v in layout['parts'][p['ref']]['referenceLocal']])
            for p in initial['footprints'] if 'referenceLocal' in layout['parts'][p['ref']]]
    if labels:edit(labels)
    snap=cli.call('inspect',board=board)['data']
    symbols=snap['circuit']['symbols']
    pads={}
    for part in snap['footprints']:
        for p in part['pads']:
            if p['number'] and p['kind']!='np_thru_hole':pads.setdefault((part['ref'],p['number']),[]).append(p['id'])
    wiring={}
    def wire(net,ref,pin):
        key=(ref,str(pin))
        if key in wiring:raise ValueError(f'duplicate design terminal {key}')
        if key not in pads:raise ValueError(f'no design terminal {key}')
        wiring[key]=net
    def mcu(label,net):
        pin=[p for p,v in models['U1']['pins'].items() if v['label']==label]
        if len(pin)!=1:raise ValueError(label)
        wire(net,'U1',pin[0])
    for label,net in {'VDD':'V3','VSS':'GND','PF2':'NRST','PA0':'AIN','PA1':'ALERT','PA2':'UART_TX','PA3':'UART_RX','PA4':'LED_DRIVE',
                      'PB6':'SCL','PB7':'SDA','PA13':'SWDIO','PA14':'SWCLK_BOOT0'}.items():
        if label=='VSS':
            for pin in ['5','33']:wire(net,'U1',pin)
        else:mcu(label,net)
    for ref,labels in [('J4',['PB9','PC14','PC15','PA5','PA6','PA7','PB0','PB1','PB2','PA8']),
                       ('J5',['PC6','PA9/PA11','PA10/PA12','PA15','PB3','PB4','PB5','PB8'])]:
        for n,label in enumerate(labels,1):
            net={'PA9/PA11':'PA11','PA10/PA12':'PA12'}.get(label,label)
            mcu(label,net);wire(net,ref,n)
        wire('V3',ref,len(labels)+1);wire('GND',ref,len(labels)+2)
    for pin,net in {'1':'SDA','2':'SCL','3':'ALERT','4':'GND','5':'GND','6':'GND','7':'GND','8':'V3'}.items():wire(net,'U2',pin)
    for pin,net in {'1':'VIN5','2':'GND','3':'VIN5','5':'V3'}.items():wire(net,'U3',pin)
    # Unit semantics, rather than oracle terminal numbers, resolve the dual amp.
    for pin,p in models['U4']['pins'].items():
        net= ('V3' if p['label']=='V+' else 'GND') if p['unit']==3 else 'VREF' if p['label']=='+' else 'BUF'+str(p['unit'])
        wire(net,'U4',pin)
    for pin,(label,_) in usb.items():wire({'GND':'GND','SHIELD':'GND','VBUS':'VIN5','CC1':'CC1','CC2':'CC2','DP':'USB_DP','DN':'USB_DN','SBU1':'SBU1','SBU2':'SBU2'}[label],'J1',pin)
    for ref,nets in {'J2':['V3','SWDIO','SWCLK_BOOT0','GND'],'J3':['V3','HOST_RX','HOST_TX','GND']}.items():
        for i,net in enumerate(nets,1):wire(net,ref,i)
    resistor=[('V3','SCL'),('V3','SDA'),('V3','NRST'),('SWCLK_BOOT0','GND'),('LED_DRIVE','LED_A'),
              ('UART_TX','HOST_RX'),('UART_RX','HOST_TX'),('V3','ALERT'),('NRST','RESET_SW'),
              ('CC1','GND'),('CC2','GND'),('V3','VREF'),('VREF','GND'),('BUF1','AIN')]
    for i,nets in enumerate(resistor,1):
        for p,net in enumerate(nets,1):wire(net,'R'+str(i),p)
    for i,net in enumerate(['VIN5','V3','V3','V3','V3','V3','NRST','VIN5','V3','VREF','AIN'],1):
        wire(net,'C'+str(i),1);wire('GND','C'+str(i),2)
    for ref,nets in {'D1':['GND','LED_A'],'SW1':['RESET_SW','GND']}.items():
        for p,net in enumerate(nets,1):wire(net,ref,p)
    for i,net in enumerate(['VIN5','V3','GND','SCL','SDA'],1):wire(net,'TP'+str(i),1)
    wire('BUF2','TP10',1)
    codes={name:str(i) for i,name in enumerate(sorted(set(wiring.values())),1)}
    edit([dict(op='addNet',id=code,name=name) for name,code in codes.items()]+
         [dict(op='assignPadNet',id=id,net=codes[name]) for terminal,name in wiring.items() for id in pads[terminal]])
    edit([dict(op='addHole',position=[f'{x}mm',f'{y}mm'],diameter=f'{d}mm') for x,y,d in layout['holes']])
    # Keep units and their values intact while giving each unit a readable place.
    unit_ops=[]
    for s in symbols:
        if s['ref']=='U4':
            unit_ops.append(dict(op='moveSymbol',id=s['id'],position=schematic_point([40+70*(s['unit']-1),35])))
    edit(unit_ops)
    return board, edit


def finish(cli, board, edit):
    """Replay reviewed geometry through existing transactions, then fill GND."""
    routes=load('routes.json')
    state=cli.call('inspect',board=board)['data']
    codes={n['name']:n['id'] for n in state['nets']}
    point=lambda p:[str(n)+'nm' for n in p]
    ops=[dict(op='addTrack',net=codes[net],layer=layer,start=point([x,y]),end=point([xx,yy]),width='0.2mm')
         for net,layer,x,y,xx,yy in routes['tracks']]
    ops += [dict(op='addVia',net=codes[net],position=point([x,y]),size='0.6mm',drill='0.3mm')
            for net,x,y in routes['vias']]
    for start in range(0,len(ops),500):edit(ops[start:start+500])
    edit([dict(op='setNetClass',id='F6',nets=sorted(codes.keys()-{''}),width='0.2mm',clearance='0.2mm',size='0.6mm',drill='0.3mm')])
    edit([dict(op='addZone',net=codes['GND'],layer='In1.Cu',points=[['0.5mm','0.5mm'],['79.5mm','0.5mm'],['79.5mm','59.5mm'],['0.5mm','59.5mm']],
               clearance='0.25mm',minThickness='0.2mm',connection='solid')])
    revision=cli.call('inspect',board=board)['revision']
    cli.call('refill','--revision',revision,board=board)
    revision=cli.call('inspect',board=board)['revision']
    cli.call('save','--revision',revision,board=board)
