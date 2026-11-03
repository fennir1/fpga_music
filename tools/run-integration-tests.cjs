// Requires Node.js and Icarus Verilog in PATH. No npm dependencies.
const fs=require('fs'),cp=require('child_process'),path=require('path');
const root=path.resolve(__dirname,'..'),build=path.join(root,'build','rtl-tests');fs.mkdirSync(build,{recursive:true});
fs.mkdirSync(path.join(build,'build/sim'),{recursive:true});
fs.copyFileSync(path.join(root,'fpga_music/sim/ks_golden.hex'),path.join(build,'ks_golden.hex'));
const integration=process.argv.includes('--integration');let tests=[];
if(integration){
 const production=JSON.parse(fs.readFileSync(path.join(root,'fpga_music/synth/integration-files.json'),'utf8'))
  .filter(f=>!f.includes('/hdmi/')&&!f.includes('/adc/'));
 tests.push({name:'tb_integrated_top',files:['fpga_music/sim/tb_integrated_top.v',...production,'fpga_music/sim/integration_external_stubs.v']});
 // 复杂曲多声部播放器接进 bt_top 之后的选曲路由（4/5 走新播放器，0-3 走旧播放器）
 tests.push({name:'tb_bt_top_poly',files:['fpga_music/sim/tb_bt_top_poly.v',...production,'fpga_music/sim/integration_external_stubs.v']});
}else{
 const script=fs.readFileSync(path.join(root,'fpga_music/wip/bt/run_tb.sh'),'utf8').replace(/\\\r?\n/g,' ');
 for(const match of script.matchAll(/^run (\w+)\s+([^\n]+)/gm))tests.push({name:match[1],files:match[2].trim().split(/\s+/).map(f=>path.posix.normalize('fpga_music/wip/bt/'+f))});
 const featureFiles=fs.readdirSync(path.join(root,'fpga_music/src/features')).filter(f=>f.endsWith('.v')).map(f=>'fpga_music/src/features/'+f);
 for(const name of ['tb_features','tb_audio_router','tb_drum_audio','tb_tx_mux'])tests.push({name,files:[name==='tb_features' ? 'fpga_music/sim/tb_features_integrated.v' : 'extensions/2026-11-02_game_remote_drums/tests/'+name+'.v',...featureFiles]});
 tests.push({name:'tb_feature_report',files:['fpga_music/sim/tb_feature_report.v','fpga_music/src/features/feature_report.v']});
 tests.push({name:'tb_adc_priority',files:['fpga_music/sim/tb_adc_priority.v','fpga_music/src/adc/adc15_scan.v']});
 tests.push({name:'tb_bt_controls',files:['fpga_music/sim/tb_bt_controls.v','fpga_music/src/controls/volume_control.v','fpga_music/src/controls/timbre_control.v','fpga_music/src/octave_control.v','fpga_music/src/fx/effect_control_v2.v']});
 tests.push({name:'tb_audio_capacity',files:['fpga_music/sim/tb_audio_capacity.v','fpga_music/src/poly_voice_square.v','fpga_music/src/instrument_voice_shared.v','fpga_music/src/timbre_presets.v','fpga_music/src/sine_rom.v','fpga_music/src/adsr_envelope.v','fpga_music/src/physical/guitar_engine.v','fpga_music/src/physical/ks_string.v','fpga_music/src/physical/note_to_delay.v']});
 // 复杂曲多声部播放器：逐事件调度 + 播放器到 allocator 的整链
 tests.push({name:'tb_poly_sequencer',files:['fpga_music/sim/tb_poly_sequencer.v','fpga_music/src/sequencer/poly_sequencer.v','fpga_music/src/sequencer/poly_song_rom.v']});
 tests.push({name:'tb_poly_playback_chain',files:['fpga_music/sim/tb_poly_playback_chain.v','fpga_music/src/sequencer/poly_sequencer.v','fpga_music/src/sequencer/poly_song_rom.v','fpga_music/src/sequencer/note_merge.v','fpga_music/src/music_voice_allocator.v']});
}
if(!integration){
 tests.push({name:'tb_hdmi_serializer_reset',files:['fpga_music/sim/tb_hdmi_serializer_reset.v','fpga_music/src/hdmi/vendor/dvi_tx_tmds_phy.v']});
 tests.push({name:'tb_ks_string',files:['fpga_music/sim/tb_ks_string.v','fpga_music/src/physical/ks_string.v']});
 tests.push({name:'tb_guitar_engine',files:['fpga_music/sim/tb_guitar_engine.v','fpga_music/src/physical/guitar_engine.v','fpga_music/src/physical/ks_string.v','fpga_music/src/physical/note_to_delay.v']});
 tests.push({name:'tb_display',files:['fpga_music/sim/tb_hdmi_display.sv','fpga_music/sim/fixtures/scope_demo_source.v','fpga_music/sim/fixtures/scope_sine_rom.v','fpga_music/sim/fixtures/pcm_delay32.v',...fs.readdirSync(path.join(root,'fpga_music/src/hdmi')).filter(f=>f.endsWith('.v')).map(f=>'fpga_music/src/hdmi/'+f)]});
}
let fail=0;
for(const test of tests){
 const out=path.join(build,test.name+'.vvp');fs.rmSync(out,{force:true});
 const compiled=cp.spawnSync('iverilog',['-g2005','-s',test.name,'-o',out,...test.files.map(f=>path.join(root,f))],{encoding:'utf8'});
 fs.writeFileSync(path.join(build,test.name+'-compile.log'),(compiled.stdout||'')+(compiled.stderr||''));
 if(compiled.status!==0){console.error('COMPILE FAIL',test.name,compiled.status);fail++;continue;}
 const run=cp.spawnSync('vvp',[out],{cwd:build,encoding:'utf8',timeout:600000});
 const output=(run.stdout||'')+(run.stderr||'');fs.writeFileSync(path.join(build,test.name+'.log'),output);
 if(run.status!==0||!/\bPASS(?:ED)?\b/.test(output)){console.error('FAIL',test.name,output.slice(-1200));fail++;}
 else console.log('PASS',test.name);
}
console.log('pass='+(tests.length-fail)+' fail='+fail);process.exitCode=fail?1:0;
