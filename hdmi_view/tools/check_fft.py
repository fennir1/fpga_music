from pathlib import Path
import subprocess
import numpy as np
r=Path(__file__).resolve().parents[1];o=r/'build/sim';o.mkdir(parents=True,exist_ok=True)
n=np.arange(1024)
vectors=[np.zeros(1024),np.round(24000*np.sin(2*np.pi*17*n/1024)),
 np.round(10000*np.sin(2*np.pi*9*n/1024)+7000*np.cos(2*np.pi*64*n/1024)),
 np.full(1024,12000),np.where(n==511,-32768,0),
 np.random.default_rng(138).integers(-32768,32768,1024)]
(o/'fft_inputs.txt').write_text(str(len(vectors))+'\n'+'\n'.join(str(int(x)) for v in vectors for x in v)+'\n')
sources=['fft_work_ram','fft_hann_rom','fft_twiddle_rom','fft_spectrum']
logs=[]
for c in [['D:/iverilog1/bin/iverilog.exe','-g2012','-Wall','-s','tb_fft','-o',str(o/'fft.vvp'),*['src/'+s+'.v' for s in sources],'sim/tb_fft.sv'],['D:/iverilog1/bin/vvp.exe',str(o/'fft.vvp')]]:
 p=subprocess.run(c,cwd=r,capture_output=True,text=True,errors='replace');logs.append(p.stdout+p.stderr);print(p.stdout,flush=True)
 if p.returncode:print(p.stderr);raise SystemExit(p.returncode)
lines=iter((o/'fft_output.txt').read_text().splitlines())
edges=[1,2,3,4,5,6,7,8,9,10,12,14,16,19,23,27,32,38,45,54,64,76,91,108,128,152,181,215,256,304,362,431,512]
for case,v in enumerate(vectors):
 header=next(lines).split();assert int(header[1])==case
 packed=int(header[2],16);bars=np.array([(packed>>(8*b))&255 for b in range(32)])
 actual=np.array([complex(*map(int,next(lines).split())) for _ in range(1024)])
 golden=np.fft.fft(v*np.hanning(1024)*4)/1024
 error=np.max(np.abs(actual-golden));assert error<32,(case,error)
 powers=np.abs(golden)**2
 expected=np.array([max(0,min(192,8*(np.log2(max(1,np.max(powers[a:b])))-6))) for a,b in zip(edges[:-1],edges[1:])])
 # Quantization affects small coefficients most; compare bars where meaningful signal exists.
 mask=expected>40
 assert np.all(np.abs(bars[mask]-expected[mask])<5),(case,bars,expected)
 if case==0:assert np.all(actual==0) and np.all(bars==0)
 if case==1:assert np.argmax(np.abs(actual[1:512]))+1==17
 if case==2:
  assert np.argmax(np.abs(actual[1:40]))+1==9
  assert np.argmax(np.abs(actual[48:80]))+48==64
 msg=f'FFT case {case}: independent NumPy max complex error {error:.3f} Q16.2 units; peak/bin/log groups PASS'
 logs.append(msg);print(msg,flush=True)
logs.append('ALL FFT GOLDEN CHECKS PASSED')
(o/'fft_results.txt').write_text('\n'.join(logs));print(logs[-1],flush=True)
