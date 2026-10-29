from pathlib import Path
import subprocess
from PIL import Image
r=Path(__file__).resolve().parents[1];o=r/'build/sim';o.mkdir(parents=True,exist_ok=True)
sources=[str(p.relative_to(r)) for p in (r/'src').rglob('*.v') if 'hdmi' not in p.name and 'dvi' not in p.name]
cmd=['D:/iverilog1/bin/iverilog.exe','-g2012','-Wall','-s','tb_display','-o','build/sim/tb_display.vvp',*sources,'sim/tb_display.sv']
logs=[]
for c in [cmd,['D:/iverilog1/bin/vvp.exe','build/sim/tb_display.vvp']]:
 p=subprocess.run(c,cwd=r,capture_output=True,text=True,errors='replace');logs.append(p.stdout+p.stderr);print(p.stdout,flush=True)
 if p.returncode:
  print(p.stderr);(o/'display_results.txt').write_text('\n'.join(logs));raise SystemExit(p.returncode)
(o/'display_results.txt').write_text('\n'.join(logs))
for n in ['silence','tone','dual','clip','stale']:Image.open(o/(n+'.ppm')).save(r/('references/'+n+'.png'))
