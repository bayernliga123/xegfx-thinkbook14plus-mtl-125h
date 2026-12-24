# Native video decoder

Decodes H.264, HEVC, VP9 and AV1 through Vulkan Video on Mesa ANV. It replaces FFmpeg in `libxevdec.dylib`.

| File | Job |
|---|---|
| `parser/` | Bitstream parser from Khronos Vulkan-Video-Samples (Apache-2.0). The H.264, HEVC and VP9 parsers were rewritten and AV1 was patched. Changes are marked `XEV`. |
| `xev_dec.cpp` | Turns parser output into decode calls and orders the pictures |
| `xev_vk.cpp` | Vulkan device, sessions, picture pool and download |
| `xev_bits.c`, `xev_av.c` | MP4 to Annex B conversion, HDR metadata, packet and frame types |

## Results on the ThinkBook (`8086:7D55`)

Each clip was decoded in several modes (async, sync, seek and others) and compared with a software decode, picture by picture. The clips come from FATE, libvpx, libaom and local encodes, and include odd sizes such as 852x720 and size changes inside a stream. The driver had the Mesa patch from `userland/patches-fork/`.

| Codec | Cases passed | Cases that did not pass |
|---|---|---|
| AV1 | 443 of 443 | |
| VP9 | 1029 of 1091 | 62 refused: a side below 16 pixels, or no keyframe at the start |
| H.264 | 781 of 792 | 11 refused: lossless or monochrome |
| HEVC | 741 of 751 | 9 refused: wider or taller than 8192 pixels. One async HDR10 case hangs in VideoToolbox, also with Apple's decoder. |

At 1080p, compared with the FFmpeg-based decoder it replaces. Other programs were running, so treat the numbers as approximate:

| Codec | CPU time per frame | Maximum speed |
|---|---|---|
| H.264 | 16% less | 393 to 486 fps |
| HEVC | 24% less | 411 to 621 fps |
| VP9 | 26% less | 319 to 463 fps |
| AV1 | 18% less | 333 to 499 fps |

## Limits

- H.264 10-bit, 4:2:2, 4:4:4 and 12-bit video are refused when the session opens, so that VideoToolbox can choose another decoder.
- AV1 film grain plays without the grain.
- For VP9 streams with several spatial layers, the decoder outputs only the highest layer. AV1 spatial layers are untested.
- The fuzzer never reached some HEVC paths, such as the PPS range extension.

## Tests

```bash
# CPU only: the real parser and decoder with a fake GPU
bash tests/build_fuzz.sh /tmp/xev asan            # or assert, tsan, plain, cov
python3 tests/mkpk.py clip.mp4 clip.pk            # needs ffprobe and ffmpeg (FFMPEG=path)
/tmp/xev/fuzz_parser check clip.pk                # compare the picture order with clip.order
ASAN_OPTIONS=detect_leaks=0 /tmp/xev/fuzz_parser fuzz 1 60 clip.pk
```

`XEV_THREAD=1` releases frames on another thread, for the `tsan` build. `tests/test_xev_bits.c` covers the bitstream helpers. `tests/test_xev_vk.cpp` needs the real driver and a short VP9 clip.
