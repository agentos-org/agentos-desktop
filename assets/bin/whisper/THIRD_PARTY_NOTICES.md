# Third-party notices: whisper

This directory contains prebuilt `whisper-server` binaries for macOS arm64 (Metal) and Windows x64, plus an `ffmpeg` helper.
The license of whisper.cpp is in [LICENSE](LICENSE). This file lists the other components that are compiled into, or shipped next to, those binaries.

## Where the binaries come from

| Platform | Source | Version | License |
|---|---|---|---|
| macOS arm64 | Built from https://github.com/ggml-org/whisper.cpp | whisper.cpp 1.8.2, ggml 0.9.5 | MIT (see [LICENSE](LICENSE)) |
| Windows x64 | Official whisper.cpp Windows release build (the DLLs were built by the upstream GitHub Actions workflow) | whisper.cpp 1.8.4 | MIT (see [LICENSE](LICENSE)) |

The Windows directory also contains the other programs of the same whisper.cpp release (`whisper-cli.exe`, `whisper-bench.exe`, `whisper-stream.exe`, and so on); they are covered by the same license.

## Components compiled into or shipped with the binaries

| Component | Version | Platform | License |
|---|---|---|---|
| [ggml](https://github.com/ggml-org/ggml) (`libggml*.dylib`, `ggml*.dll`, `ggml-metal.metal`) | 0.9.5 (macOS) | macOS, Windows | MIT |
| [cpp-httplib](https://github.com/yhirose/cpp-httplib) | - | macOS, Windows | MIT |
| [nlohmann/json](https://github.com/nlohmann/json) | 3.11.2 | macOS, Windows | MIT |
| [SDL2](https://www.libsdl.org/) (`SDL2.dll`) | 2.28.5 | Windows | zlib |

## FFmpeg (`ffmpeg`)

`whisper-server` is started with `--convert` and calls `ffmpeg` to turn the audio it receives into 16 kHz mono WAV
(`ffmpeg -i <input> -y -ar 16000 -ac 1 -c:a pcm_s16le <output.wav>`). The `ffmpeg` executable in the platform directories is a
**minimal, LGPL-only build of unmodified FFmpeg**. It is a separate program that the application starts as its own process;
it is not linked into `whisper-server` or into the application.

| Item | Value |
|---|---|
| Version | FFmpeg 8.1.4 (tag `n8.1.4`, commit `b591b1fc0f69af869a2462963b96ef8aeeb456b6`) |
| Source | https://github.com/FFmpeg/FFmpeg/archive/refs/tags/n8.1.4.tar.gz, used unmodified |
| License | LGPL-2.1-or-later, text in [LICENSE-FFmpeg-LGPL-2.1.txt](LICENSE-FFmpeg-LGPL-2.1.txt). The build does not enable `--enable-gpl`, `--enable-version3` or `--enable-nonfree` and links no external libraries. |
| Contents | Audio-only: the demuxers and native decoders for WAV/AIFF/CAF/AU, MP3/MP2, AAC, FLAC, Ogg (Vorbis, Opus), Matroska/WebM, MP4/MOV, AMR, WMA, AC-3/E-AC-3, ALAC, WavPack, TTA, APE, plus the WAV muxer and the `aresample` / `aformat` filters. No video codecs, no network protocols, no devices, no `ffplay` / `ffprobe`. |
| macOS arm64 | Committed as `macos-arm64-metal/ffmpeg` (SHA-256 `c244d804eca97eedafc770869c62d938a419d908c22d785682d548de28c7a9ab`). |
| Windows x64 | Not committed yet. Build `ffmpeg.exe` from an MSYS2 MINGW64 shell with `scripts/bin/build_ffmpeg.sh`; `whisper-server` needs it next to `whisper-server.exe`. |

Configuration of the committed macOS build (`ffmpeg -version`):

```text
--disable-everything --disable-autodetect --disable-network --disable-debug --disable-doc --disable-ffplay --disable-ffprobe --disable-avdevice --disable-swscale --disable-stripping --enable-small --enable-protocol='file,pipe' --enable-demuxer='wav,w64,aiff,caf,au,mp3,flac,ogg,matroska,mov,aac,ac3,eac3,amr,asf,avi,mpegts,mpegps,flv,wv,tta,ape' --enable-decoder='pcm_s8,pcm_u8,pcm_s16le,pcm_s16be,pcm_u16le,pcm_u16be,pcm_s24le,pcm_s24be,pcm_u24le,pcm_s32le,pcm_s32be,pcm_u32le,pcm_f32le,pcm_f32be,pcm_f64le,pcm_f64be,pcm_alaw,pcm_mulaw,adpcm_ima_wav,adpcm_ima_qt,adpcm_ms,adpcm_g722,adpcm_swf,mp1,mp1float,mp2,mp2float,mp3,mp3float,aac,aac_latm,ac3,eac3,flac,alac,opus,vorbis,wavpack,wmav1,wmav2,amrnb,amrwb,tta,ape' --enable-parser='aac,aac_latm,ac3,flac,mpegaudio,opus,vorbis,amr' --enable-filter='aresample,aformat,anull,atrim' --enable-muxer=wav --enable-encoder=pcm_s16le --extra-cflags='-mmacosx-version-min=13.0' --extra-ldflags='-mmacosx-version-min=13.0'
```

Corresponding source and rebuilding: the source is the unmodified upstream archive above, and the exact recipe is
[`scripts/bin/build_ffmpeg.sh`](../../../scripts/bin/build_ffmpeg.sh) together with the pinned version in
[`scripts/bin/versions.env`](../../../scripts/bin/versions.env). Running that script produces a replacement `ffmpeg` that can be
dropped into this directory. FFmpeg is a trademark of Fabrice Bellard, originator of the FFmpeg project.

## License texts

### ggml

```text
MIT License

Copyright (c) 2023-2026 The ggml authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### cpp-httplib

```text
The MIT License (MIT)

Copyright (c) 2017 yhirose

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### nlohmann/json

```text
MIT License

Copyright (c) 2013-2022 Niels Lohmann

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### SDL2

```text
Copyright (C) 1997-2023 Sam Lantinga <slouken@libsdl.org>

This software is provided 'as-is', without any express or implied
warranty.  In no event will the authors be held liable for any damages
arising from the use of this software.

Permission is granted to anyone to use this software for any purpose,
including commercial applications, and to alter it and redistribute it
freely, subject to the following restrictions:

1. The origin of this software must not be misrepresented; you must not
   claim that you wrote the original software. If you use this software
   in a product, an acknowledgment in the product documentation would be
   appreciated but is not required.
2. Altered source versions must be plainly marked as such, and must not be
   misrepresented as being the original software.
3. This notice may not be removed or altered from any source distribution.
```
