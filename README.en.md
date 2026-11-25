# 无弦之琴 · FPGA Music Synthesizer

[<kbd>中文</kbd>](./README.md) · **English**

Tongji University’s team 咋又不响了 won a **national third prize** in the FPGA track of the 2026 National Undergraduate Embedded Chip and System Design Competition. For Gowin’s second challenge, the team built a real-time hardware synthesizer with seven timbres.

Touch any of the 12 copper keys to play a note, or press several to play a chord. The force of the initial press sets the note’s attack level. Move a slider to bend the pitch, switch from piano to guitar, and watch the spectrum change on the HDMI display. The key LEDs guide practice, and a companion Android app lets you send scores to the instrument or play from your phone over Bluetooth.

**Finals build** · [FPGA project](fpga/fpga_project_1.gprj) · [Android app](android/)

![The instrument on a workbench, with copper touch keys at the front, sliders and a small LCD in the middle, and an HDMI display at the back.](docs/images/instrument.jpg)

Each copper key has its own pressure sensor. The small LCD shows octave, timbre, volume and effect settings. The HDMI display can show the waveform, spectrum, stereo Lissajous plot or score.

## Specifications and measurements

| Parameter | Specification |
| --- | --- |
| Oscillator | Direct digital synthesis (DDS) |
| Polyphony | 32 voices in RTL simulation, 13 simultaneous notes verified on hardware |
| Partials per voice | Up to 32 |
| Timbres | 7 |
| Effects | Delay, reverb, chorus |
| Performance controls | 12 velocity-sensitive touch keys, pitch bend, vibrato |
| Audio output | 48 kHz / 16-bit / stereo |
| Key-to-audio latency | 4.5 ms average, 6.6 ms measured maximum (effects bypassed) |

For timbre presets and the on-board test procedure, see [§3.3 of the technical report (Chinese, pp. 19–21)](docs/technical-report.pdf#page=19).

## From touch to sound

A Gowin GW5AST FPGA on a Tang Mega 138K NEO Dock handles synthesis, mixing and effects in Verilog.

1. **Capture the attack.** When a key registers a touch, the FPGA samples that key’s pressure sensor and latches the peak over roughly 2 ms to set the note’s velocity.
2. **Generate each voice.** Eight engines run in parallel, each time-sharing four voices. Square and triangle waves are generated directly. Additive synthesis produces the xylophone, piano, organ and user-adjustable timbres. A Karplus–Strong string model produces the plucked guitar tone.
3. **Mix and output.** The voices are mixed and can be processed with vibrato and a selectable stereo effect. A slider sets the wet/dry mix before the samples reach the PT8211 DAC.

## Projects and directories

A single checkout of `main` contains both finals projects. The commit links identify the original revisions used in the demonstration.

| Project | Open in this checkout | Original finals commit |
| --- | --- | --- |
| FPGA synthesizer | Open [fpga/fpga_project_1.gprj](fpga/fpga_project_1.gprj) in GOWIN EDA. | [`dfc4d8b5`](https://github.com/fennir1/fpga_music/commit/dfc4d8b5de5f9c28542045bd92ea88512202e656) |
| Android app | Open [android/](android/) in Android Studio. | [`8fe8ef2a`](https://github.com/fennir1/fpga_music/commit/8fe8ef2a391b166eaa90d5f1479998b485fb378d) |

- [experiments/hc05/](experiments/hc05/) contains the early standalone HC-05 serial test project and pin constraints.
- [archive/early-rtl/](archive/early-rtl/) preserves the earlier audio, input and peripheral modules formerly at the repository root. [fpga_music/](fpga_music/) contains the development-stage integration sources, simulations and directories used by the score tools.

[Technical report (Chinese, PDF)](docs/technical-report.pdf) · [Hardware schematic](docs/原理图.pdf) · [Baseboard drawing](docs/底板图.pdf) · [Base Bluetooth protocol (Chinese)](docs/bluetooth/bt_protocol.md) · Finals Bluetooth implementation ([FPGA command handler](fpga/src/bt/bt_cmd_apply.v) / [Android parser](android/app/src/main/java/com/wuxianqin/app/Protocol.kt))
