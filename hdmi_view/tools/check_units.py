from pathlib import Path
import subprocess,runpy
r=Path(__file__).resolve().parents[1];o=r/'build/sim';o.mkdir(parents=True,exist_ok=True)
prim='D:/Gowin/Gowin_V1.9.11.03_Education_x64/IDE/simlib/gw5a/prim_sim.v'
cases=[('tb_capture',['audio_scope_capture']),('tb_link',['audio_scope_link']),('tb_delay',['pcm_delay32']),('tb_xy',['xy_trace_capture']),('tb_audio',['pt8211_scope_tx','scope_demo_source','scope_sine_rom']),('tb_report',['uart_tx','hdmi_report']),('tb_pll',['hdmi_pll',prim]),('tb_phy',['vendor/dvi_tx_tmds_phy',prim])]
logs=[]
for tb,src in cases:
 for cmd in [['D:/iverilog1/bin/iverilog.exe','-g2012','-Wall','-s',tb,'-o',str(o/(tb+'.vvp')),*[s if s.endswith('.v') else 'src/'+s+'.v' for s in src],'sim/'+tb+'.sv'],['D:/iverilog1/bin/vvp.exe',str(o/(tb+'.vvp'))]]:
  p=subprocess.run(cmd,cwd=r,capture_output=True,text=True,errors='replace');logs.append(p.stdout+p.stderr);print(p.stdout,flush=True)
  if p.returncode:print(p.stderr);(o/'unit_results.txt').write_text('\n'.join(logs));raise SystemExit(p.returncode)
(o/'unit_results.txt').write_text('\n'.join(logs));print('ALL UNIT CHECKS PASSED',flush=True)
