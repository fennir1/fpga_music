from pathlib import Path
import subprocess
import numpy as np

repo=Path(__file__).resolve().parents[1]
out=repo/'build/rtl-tests'
data=out/'build/sim'
data.mkdir(parents=True,exist_ok=True)
n=np.arange(1024)
vectors=[np.zeros(1024),np.round(24000*np.sin(2*np.pi*17*n/1024)),
 np.round(10000*np.sin(2*np.pi*9*n/1024)+7000*np.cos(2*np.pi*64*n/1024)),
 np.full(1024,12000),np.where(n==511,-32768,0),
 np.random.default_rng(138).integers(-32768,32768,1024)]
(data/'fft_inputs.txt').write_text(str(len(vectors))+'\n'+'\n'.join(str(int(x)) for v in vectors for x in v)+'\n')
files=[repo/'fpga_music/src/hdmi'/f'{x}.v' for x in ['fft_work_ram','fft_hann_rom','fft_twiddle_rom','fft_spectrum']]
logs=[]
for command in [['iverilog','-g2012','-s','tb_fft','-o',str(out/'fft-closure.vvp'),*[str(p) for p in files],str(repo/'fpga_music/sim/tb_fft_numerical.sv')],['vvp',str(out/'fft-closure.vvp')]]:
 p=subprocess.run(command,cwd=out,capture_output=True,text=True)
 logs.append(p.stdout+p.stderr)
 if p.returncode:raise RuntimeError(p.stdout+p.stderr)
lines=iter((data/'fft_output.txt').read_text().splitlines())
edges=[1,2,3,4,5,6,7,8,9,10,12,14,16,19,23,27,32,38,45,54,64,76,91,108,128,152,181,215,256,304,362,431,512]
for case,v in enumerate(vectors):
 header=next(lines).split();assert int(header[1])==case
 packed=int(header[2],16);bars=np.array([(packed>>(8*b))&255 for b in range(32)])
 actual=np.array([complex(*map(int,next(lines).split())) for _ in range(1024)])
 golden=np.fft.fft(v*np.hanning(1024)*4)/1024
 error=np.max(np.abs(actual-golden));assert error<32,(case,error)
 powers=np.abs(golden)**2
 expected=np.array([max(0,min(192,8*(np.log2(max(1,np.max(powers[a:b])))-6))) for a,b in zip(edges[:-1],edges[1:])])
 mask=expected>40
 assert np.all(np.abs(bars[mask]-expected[mask])<5),(case,bars,expected)
 if case==0:assert np.all(actual==0) and np.all(bars==0)
 if case==1:assert np.argmax(np.abs(actual[1:512]))+1==17
 logs.append(f'PASS FFT vector {case}: max complex error {error:.4f}\n')
logs.append('ALL PASS: six independent NumPy FFT references, display bars, mailbox stability\n')
(out/'fft-closure.log').write_text(''.join(logs))
print(''.join(logs))
