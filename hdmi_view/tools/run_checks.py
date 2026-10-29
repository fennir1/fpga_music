"""HDM03 simulation, native B-step build and release identity verification."""
from pathlib import Path
import argparse, hashlib, json, random, re, shutil, subprocess
import xml.etree.ElementTree as ET
root=Path(__file__).resolve().parents[1]
out=root/'build/sim';out.mkdir(parents=True,exist_ok=True)
parser=argparse.ArgumentParser();parser.add_argument('--build',action='store_true');parser.add_argument('--verify',action='store_true');parser.add_argument('--resume-build',action='store_true')
args=parser.parse_args();logs=[]
if args.resume_build:
    assert not args.verify
    args.build=True
    checkpoint=json.loads((out/'verified_inputs.json').read_text())
    for group in ['inputs_sha256','evidence_sha256']:
        for name,h in checkpoint[group].items():
            assert hashlib.sha256((root/name).read_bytes()).hexdigest().upper()==h,'Resume evidence changed: '+name
    logs.append('REUSED VERIFIED SIMULATIONS: unchanged RTL/test inputs and image/FFT evidence; see verified_inputs.json')
project=root/'hdmi_v03_B.gprj'
prim=Path('D:/Gowin/Gowin_V1.9.11.03_Education_x64/IDE/simlib/gw5a/prim_sim.v')
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest().upper()
def run(cmd):
    command=[str(v) for v in cmd]
    if command[0].lower().endswith('gw_sh.exe'):
        # File redirection avoids console pipe/EOF behavior during Gowin cleanup.
        target=out/'native_build_console.txt'
        with target.open('w',encoding='utf-8') as native_log:
            p=subprocess.run(command,cwd=root,stdin=subprocess.DEVNULL,stdout=native_log,
                stderr=subprocess.STDOUT,creationflags=0x08000000)
        stdout=target.read_text(encoding='utf-8',errors='replace');stderr=''
        assert 'HDM03_NATIVE_RUN_ALL_RETURNED' in stdout,'Native run all did not return'
    else:
        p=subprocess.run(command,cwd=root,capture_output=True,text=True,errors='replace')
        stdout=p.stdout;stderr=p.stderr
    logs.extend(['COMMAND: '+' '.join(command),stdout,stderr,'EXIT: '+str(p.returncode)])
    print(stdout,end='',flush=True)
    if p.returncode:print(stderr,flush=True);raise RuntimeError('Command failed')
    return stdout

files=[root/f.attrib['path'] for f in ET.parse(project).findall('.//File')]
deps=files+[project]+sorted((root/'tools').glob('*.py'))+[root/'tools/build.tcl']+[
    root/'README.md',root/'SOURCES.md',root/'INTEGRATION.md',root/'DESIGN.md']+sorted((root/'sim').glob('*.sv'))

def identities():return {p.relative_to(root).as_posix():sha(p) for p in deps}
def tmds_vectors():
    rd=0;lines=[];rng=random.Random(1024600)
    stream=[(0,0,c) for c in range(4)]+[(1,d,0) for d in range(256)]+[(1,d,0) for d in range(255,-1,-1)]
    stream += [(int(i%1344<1024),rng.randrange(256),rng.randrange(4)) for i in range(12000)]
    for en,d,c in stream:
        if not en:
            word=[0b1101010100,0b0010101011,0b0101010100,0b1010101011][c];rd=0
        else:
            xnor=d.bit_count()>4 or (d.bit_count()==4 and not d&1)
            bits=[d&1]
            for i in range(1,8):bits.append(bits[-1]^((d>>i)&1)^int(xnor))
            qm=sum(v<<i for i,v in enumerate(bits));q8=int(not xnor)
            balance=2*qm.bit_count()-8
            if rd==0 or balance==0:
                word=((1-q8)<<9)|(q8<<8)|(qm if q8 else qm^255)
                rd += balance if q8 else -balance
            elif (rd>0 and balance>0) or (rd<0 and balance<0):
                word=(1<<9)|(q8<<8)|(qm^255);rd += 2*q8-balance
            else:
                word=(q8<<8)|qm;rd += balance-2*(1-q8)
        lines.append(f'{en} {d} {c} {word}')
    (out/'tmds_vectors.txt').write_text('\n'.join(lines)+'\n')
def inspect_build():
    pnr=root/'build/B/impl/pnr'
    timing=(pnr/'hdmi_v03_B_tr_content.html').read_text(errors='replace')
    for k in ['Setup','Hold']:
        assert re.search(r'Numbers of '+k+r' Violated Endpoints</td>\s*<td>0</td>',timing),k+' timing failed'
    assert '51.250' in timing and '256.250' in timing,'Missing expected PLL clocks'
    pin=(pnr/'hdmi_v03_B.pin.html').read_text(errors='replace')
    for ball in ['J14','H14','J15','H15','K17','J17','G15','G16','V22','U15','J16','Y17','AB17','AA16','AB16']:
        assert re.search(r'>'+ball+r'/\d+<',pin),'Missing constrained ball '+ball
    resources=(pnr/'hdmi_v03_B.rpt.txt').read_text(errors='replace')
    bram=int(re.search(r'BSRAM\s+\| (\d+)/340',resources).group(1))
    assert 6<=bram<=20,'Unexpected FFT/XY RAM implementation'
    slacks=re.findall(r'<td class="label">Slack:</td>\s*<td>([-\d.]+)</td>',timing)
    assert slacks and min(map(float,slacks))>=0,'Negative pulse-width slack'
    assert 'Recovery Paths Table' in timing and 'Removal Paths Table' in timing
    fmax=re.findall(r'<td>([^<]+)</td>\s*<td>([\d.]+)\(MHz\)</td>\s*<td>([\d.]+)\(MHz\)</td>',timing)
    return {'minimum_reported_pulse_slack_ns':min(map(float,slacks)),'bsram_blocks':bram,'setup_violations':0,'hold_violations':0,'pin_audit':'all 8 TMDS balls, V22/U15/J16 and PT8211 pins present',
        'fmax_mhz':{name:float(actual) for name,required,actual in fmax},
        'report':'build/B/impl/pnr/hdmi_v03_B_tr_content.html'}
try:
    assert all(p.is_file() for p in deps),'Missing self-contained project file'
    before=identities()
    if not args.verify and not args.resume_build:
        tmds_vectors()
        cases=[('tb_timing',['src/video_timing.v']),('tb_capture',['src/audio_scope_capture.v']),('tb_link',['src/audio_scope_link.v']),
            ('tb_audio',['src/pt8211_scope_tx.v','src/scope_demo_source.v','src/scope_sine_rom.v']),
            ('tb_tmds',['src/vendor/dvi_tx_tmds_enc.v']),('tb_report',['src/uart_tx.v','src/hdmi_report.v']),
            ('tb_xy',['src/xy_trace_capture.v']),('tb_delay',['src/pcm_delay32.v']),
            ('tb_pll',['src/hdmi_pll.v',str(prim)]),
            ('tb_phy',['src/vendor/dvi_tx_tmds_phy.v',str(prim)])]
        for tb,sources in cases:
            run(['D:/iverilog1/bin/iverilog.exe','-g2012','-Wall','-s',tb,'-o',out/(tb+'.vvp'),*sources,'sim/'+tb+'.sv'])
            result=run(['D:/iverilog1/bin/vvp.exe',out/(tb+'.vvp')]);assert 'ALL ' in result and 'CHECKS PASSED' in result,tb

        run(['python','tools/check_fft.py'])
        run(['python','tools/run_display.py'])
        cpfiles=files+[project]+sorted((root/'sim').glob('*.sv'))+[root/'tools/check_fft.py',root/'tools/run_display.py']
        checkpoint={'inputs_sha256':{p.relative_to(root).as_posix():sha(p) for p in cpfiles},
            'evidence_sha256':{p.relative_to(root).as_posix():sha(p) for p in [out/'fft_results.txt',out/'display_results.txt']+sorted((root/'references').glob('*.png'))}}
        (out/'verified_inputs.json').write_text(json.dumps(checkpoint,indent=2)+'\n')
    if args.build:
        run(['D:/Gowin/Gowin_V1.9.11.03_Education_x64/IDE/bin/gw_sh.exe','tools/build.tcl'])
        checked=inspect_build();assert before==identities(),'Sources changed during simulation/build'
        image=root/'build/B/impl/pnr/hdmi_v03_B.fs'
        assert 30000000<image.stat().st_size<50000000,'Unexpected bitstream size'
        header=image.read_bytes()[:512].decode('ascii',errors='replace')
        assert '//Device Version: B' in header and 'GW5AST-LV138PG484AC1/I0' in header
        shipped=root/'release'/image.name;shutil.copy2(image,shipped)
        manifest={'version':'HDM03','device':'GW5AST-LV138PG484AC1/I0','device_version':'B',
            'top':'hdmi_visual_top','bitstream':shipped.name,'bytes':shipped.stat().st_size,'sha256':sha(shipped),
            'hardware_status':'NOT TESTED','simulation_groups':12,'mode':{'active':[1024,600],'total':[1344,635],
            'pixel_hz':51250000,'serializer_hz':256250000,'refresh_hz':51250000/(1344*635)},
            'verification':checked,'sources_sha256':before,
            'images_sha256':{p.name:sha(p) for p in sorted((root/'references').glob('*.png'))},
            'evidence_sha256':{p.name:sha(p) for p in [out/'fft_results.txt',out/'display_results.txt',out/'verified_inputs.json']},'gowin_primitive_model_sha256':sha(prim)}
        (root/'release/manifest.json').write_text(json.dumps(manifest,indent=2)+'\n',encoding='utf-8')
        print('RELEASE: '+str(shipped)+'\nSHA256: '+manifest['sha256'],flush=True)
    if args.verify:
        m=json.loads((root/'release/manifest.json').read_text(encoding='utf-8'))
        assert m['sources_sha256']==identities(),'Source identity changed'
        for image in [root/'release'/m['bitstream'],root/'build/B/impl/pnr'/m['bitstream']]:
            assert image.stat().st_size==m['bytes'] and sha(image)==m['sha256']
        assert inspect_build()==m['verification']
        for n,h in m['images_sha256'].items():assert sha(root/'references'/n)==h
        for n,h in m['evidence_sha256'].items():assert sha(out/n)==h
        print('FINAL RELEASE AUDIT PASSED',flush=True)
finally:
    (out/('audit_results.txt' if args.verify else 'results.txt')).write_text('\n'.join(logs),encoding='utf-8')
