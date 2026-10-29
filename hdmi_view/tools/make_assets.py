"""Deterministic coefficient ROMs; no run-time paths or external IP needed."""
from pathlib import Path
import math
r=Path(__file__).resolve().parents[1]
def signed16(x):return round(max(-32767,min(32767,x)))&65535
def rom(name,width,aw,vals,pre=''):
 s='`timescale 1ns/1ps\nmodule '+name+'(input wire clk,input wire ['+str(aw-1)+':0] addr,output reg ['+str(width-1)+':0] q);\n'+pre
 sel='mirror' if pre else 'addr'
 s+='reg ['+str(width-1)+':0] words[0:'+str(len(vals)-1)+'];\ninitial begin\n'
 for i,v in enumerate(vals):s+='words['+str(i)+']='+str(width)+"'h"+format(v,'x')+';\n'
 s+='end\nalways @(posedge clk)q<=words['+sel+'];\nendmodule\n'
 (r/('src/'+name+'.v')).write_text(s)
rom('fft_hann_rom',16,10,[round(32767*(.5-.5*math.cos(2*math.pi*n/1023))) for n in range(512)],'wire [8:0] mirror=addr[9]?~addr[8:0]:addr[8:0];\n')
rom('fft_twiddle_rom',32,9,[(signed16(32767*math.cos(2*math.pi*k/1024))<<16)|signed16(-32767*math.sin(2*math.pi*k/1024)) for k in range(512)])
vals=[signed16(32767*math.sin(2*math.pi*k/1024)) for k in range(1024)]
rom('scope_sine_rom',16,10,vals)
print('Generated Hann, twiddle and sine ROMs')
