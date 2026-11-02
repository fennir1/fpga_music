const fs = require('fs');
const path = require('path');
const samples = fs.readFileSync(path.join(__dirname,'build/test_audio.txt'),'utf8').trim().split(/\s+/).map(Number);
const n=4096;
if(samples.length !== n || samples.some(x=>!Number.isFinite(x))) throw Error('Expected 4096 PCM samples');
const re=Float64Array.from(samples), im=new Float64Array(n);
for(let i=1,j=0;i<n;i++) {
  let b=n>>1; for(;j&b;b>>=1) j^=b; j^=b;
  if(i<j) [re[i],re[j]]=[re[j],re[i]];
}
for(let len=2;len<=n;len*=2) for(let start=0;start<n;start+=len) for(let j=0;j<len/2;j++) {
  const a=-2*Math.PI*j/len,c=Math.cos(a),s=Math.sin(a),p=start+j,q=p+len/2;
  const r=re[q]*c-im[q]*s,t=re[q]*s+im[q]*c;
  re[q]=re[p]-r; im[q]=im[p]-t; re[p]+=r; im[p]+=t;
}
const amp=Array.from({length:n/2},(_,i)=>2*Math.hypot(re[i],im[i])/n);
const expected=Array.from({length:32},(_,i)=>48+i*24);
const levels=expected.map(i=>amp[i]),lo=Math.min(...levels),hi=Math.max(...levels);
if(lo<1 || lo/hi<0.98) throw Error(`Unequal or missing partials: min=${lo}, max=${hi}`);
for(const i of expected) if(amp[i]<amp[i-1]*10 || amp[i]<amp[i+1]*10) throw Error(`Unresolved peak at bin ${i}`);
const unexpected=Math.max(...amp.filter((_,i)=>!expected.includes(i)));
if(unexpected>lo/10) throw Error(`Unexpected spectral energy: ${unexpected}`);
if(samples.some(x=>Math.abs(x)>=32767)) throw Error('Clipped PCM');
const summary={samples:n,sample_rate:48000,fundamental_hz:562.5,peak_count:32,
  min_peak_amplitude:lo,max_peak_amplitude:hi,min_max_ratio:lo/hi,
  strongest_other_bin:unexpected,max_abs_pcm:Math.max(...samples.map(Math.abs)),
  note:'RTL PCM FFT; not an HDMI or physical-board measurement'};
fs.writeFileSync(path.join(__dirname,'build/spectrum.json'),JSON.stringify(summary,null,2)+'\n');
console.log('PASS: 32/32 independent equal-amplitude PCM peaks; '+JSON.stringify(summary));
