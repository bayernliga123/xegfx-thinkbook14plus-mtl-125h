# XeGfx 0.0.71: bản fork cho ThinkBook 14+ 2024 (Core Ultra 5 125H, `8086:7D55`)

[![English](https://img.shields.io/badge/README-English-0969da?style=for-the-badge)](README.md) [![Tiếng Việt](https://img.shields.io/badge/README-Ti%E1%BA%BFng_Vi%E1%BB%87t-d1242f?style=for-the-badge)](README.vi.md)

Bản fork cá nhân, chỉ gồm mã nguồn, của [watchthelight-labs/WTLIntelGfx](https://github.com/watchthelight-labs/WTLIntelGfx) (`v0.0.47`, commit `a3fd73e`). Bản này chạy trên Lenovo ThinkBook 14+ 2024 (`21LD`, Core Ultra 5 125H, Intel Arc Xe-LPG `8086:7D55` rev `08`, 16 GB LPDDR5x) với macOS Tahoe 26.7.3 (`25G342`), OpenCore 1.0.9, AMFI bật (`NMTrust 1.0.2`) và SIP tùy chỉnh (`csr-active-config=0x0a43`).

Mã nguồn ở đây là r111 (XeGfx 0.0.71, XeGfxIntelFB 0.9.69, XeGfxAccel 0.9.33). r111 chưa được cài; [changelog](CHANGELOG.md) ghi phần nào đã thử và thử bằng cách nào. Các số đo bên dưới lấy từ những phiên bản ghi kèm.

r111 thay đổi:

- **Bộ dịch shader:** shader không còn đọc được ra ngoài bảng texture (lỗi này từng làm treo GPU một lần), và một số trường hợp ra sai texture hay sai giá trị đã được sửa. Đã đo trên GPU của máy này bằng chương trình thử: 42 bộ texture cho 2572 kết quả đúng, 0 sai, 29 lần từ chối. Bộ dịch mới chưa được cài.
- **Kext lõi:** bộ nhớ chỉ được trả lại sau khi GPU xác nhận; lần treo GPU đầu tiên được ghi lại các thanh ghi vào log. Chỉ mới thử ngoài máy.
- **Màn hình:** độ sáng đi theo giá trị macOS đặt (nhờ đó cảm biến sáng đổi được độ sáng, driver cảm biến không nằm trong repo này); HDMI trên 340 MHz được ghi lại thiết lập và khởi động lại liên kết có giới hạn. HDR10 qua HDMI mặc định tắt (`xeintelfb_hdr=1`), chưa từng chạy trên TV. Chỉ mới thử ngoài máy.
- **Video:** H.264/HEVC có khung B trong trang dùng `requestVideoFrameCallback` không còn bị giữ khung. Đo bằng chương trình thử: bản r110 trả 5 đến 6 trên 90 khung, bản mới 90 trên 90. Chưa chạy trong Safari; phát tiếp sau khi tua vẫn có thể rất chậm.

TODO-AFTER-INSTALL: ngày cài r111.

Theo dõi tại [WTLIntelGfx#42](https://github.com/watchthelight-labs/WTLIntelGfx/issues/42).

> **Cảnh báo:** Đây là bản fork thử nghiệm. Trên phần cứng khác, máy có thể treo hoặc panic. Hãy chuẩn bị EFI cứu hộ chạy được và một mục khởi động Safe Mode trước khi cài kext. Repo chỉ chứa mã nguồn và bản vá: không có tệp của Apple, không có firmware Intel, không có bản dựng sẵn.

Bản tiếng Anh là bản gốc. Nếu hai bản khác nhau, hãy theo [README.md](README.md).

## Phần cứng đã thử

| Mục | Chi tiết |
|---|---|
| Máy | Lenovo ThinkBook 14+ 2024 (`21LD`, chỉ có iGPU, BIOS `NJCN67WW`, 2025-12-17) |
| CPU / RAM | Intel Core Ultra 5 125H (Meteor Lake, 18 luồng), 16 GB LPDDR5x-7467. macOS dùng 16 luồng, vì hai nhân LP E được cho nghỉ. |
| iGPU | PCI `8086:7D55` rev `08`, subsystem `17aa:384c`, `GMD_ID` đồ họa `12.71` step 4, hiển thị `14.00` step 8, xung GT tối đa 2200 MHz |
| Firmware GPU | GuC `70.83.0`, HuC `8.5.4` (đã xác thực cho mọi loại tác vụ), GSC `102.1.15.1926` |
| Màn hình trong | Tianma `TL145ADMP010` (`0x51a1:0x07e7`), eDP 2560x1600 @ 90,001 Hz, 312x195 mm. Mức 90 Hz cần một driver EFI riêng, xem [90 Hz trên màn hình trong](#90-hz-trên-màn-hình-trong). |
| Màn hình ngoài | Đã thử HDMI với TV Samsung Crystal UHD 4K 43 inch `UA43BU8000` ở mọi độ phân giải TV hỗ trợ, gồm cả 4K 60 Hz (pixel clock 594 MHz). Chưa thử USB-C DP. |
| Thiết bị khác | Host bridge `8086:7d14`, NPU `8086:7d1d` (không có driver), NVMe UMIS RPJYJ512MLR1QWY 512 GB `1cc4:6b13` (PCIe 16 GT/s), Wi-Fi CNVi `8086:7e40` (subsystem `8086:0094`), Ethernet `8086:550b`, HD Audio `8086:7e28`, đầu đọc thẻ SD `1217:8621`. Kext cho các thiết bị này không nằm trong repo. |
| HĐH / bảo mật | macOS 26.7.3 (`25G342`), OpenCore 1.0.9, AMFI bật (`NMTrust 1.0.2`), SIP tùy chỉnh `0x0a43` (`430a0000`). Đang tắt: Kext Signing, Filesystem Protections, NVRAM Protections. Đang bật: Debugging Restrictions, DTrace Restrictions, BaseSystem Verification. |

> **HDMI phụ thuộc bảng cổng của firmware.** [XeGfxIntelFB 0.9.68](kexts/XeGfxIntelFB/intelfb.cpp) bật HDMI cho GPU `8086:7D55` khi VBT mô tả một cổng HDMI dùng được trên port B. `xeintelfb_hdmi=0` tắt HDMI, `xeintelfb_hdmi=1` bỏ qua bảng và chưa ai thử. Mới chạy trên đúng laptop này. Xem [trang thử cho laptop khác](docs/TEST-OTHER-LAPTOPS.md).

Âm thanh HDMI, loa và micro số (DMIC) chạy cùng lúc nhờ hai driver riêng cho ThinkBook là `LatSOFAudio 1.6.19` và `LatSOFMic.driver 1.0.3`. Máy còn dùng `VoodooI2CHID 1.0.3` để touchpad `SYNA2BA6` không bị mất khi cắm hoặc rút HDMI. Driver này vẫn ghi `PtpModeSet=0` và `PtpModeReadback=3` (`Error`), nhưng cơ chế dự phòng giữ cho touchpad hoạt động. Các driver này nằm ngoài repo.

### Kết quả test

Đo ngày 2026-12-28 với XeGfx 0.0.67, XeGfxIntelFB 0.9.61, XeGfxAccel 0.9.27 và NVMTLDriver r105, trong 40 phút đầu sau khi khởi động lại. Dòng ghi "24/12" được đo ngày 2026-12-24 với XeGfx 0.0.61, XeGfxIntelFB 0.9.47, XeGfxAccel 0.9.22 và NVMTLDriver r80, chưa đo lại. r110 được cài ngày 2026-12-30, xem [changelog](CHANGELOG.md) (tiếng Anh). Dòng nào ghi bản mới hơn là đo với bản đó.

| Bài test | Kết quả |
|---|---|
| Khởi tạo GPU | Cả hai GT chạy với GuC submission. HuC xác thực cho mọi loại tác vụ, proxy GSC và PXP đều báo sẵn sàng. 25 thông điệp MEI mỗi chiều, 0 lần quá hạn. GPU không phải reset lần nào. |
| Metal | macOS báo `Metal 3` và 6144 MB VRAM động |
| Cửa sổ chuyển động, màn hình trong 90 Hz | Cửa sổ thường rộng 400 point: 90 fps. Cửa sổ kính: 74 fps ở 400 point, 67 fps ở 1000 point. Đo một lượt. Bản local ngày 27/12 (r103) đạt 88, 67 và 57 fps. r106 khi dùng pin, hai lượt: 88 đến 89, 87 và 83 đến 84 fps. r107, mỗi kiểu một lượt: cắm sạc 90, 89 và 87 fps, dùng pin 90, 90 và 87 fps. |
| Cửa sổ chuyển động, TV 4K 60 Hz | Cửa sổ thường và cửa sổ kính 1000 point: 60 fps. Cửa sổ mờ 1900 point: 59 fps. Đo một lượt. r103 đạt 60, 59 và 56 fps. r106 khi dùng pin: 56, 55 và 52 fps. r107: cắm sạc 59, 59 và 59 fps, dùng pin 58, 59 và 58 fps. |
| Đọc lại hình ngay sau khi vẽ (r109) | Canvas trong WebKit: đạt 103/105 bài. Hai bài còn lại cũng không đạt khi WebKit vẽ bằng phần mềm. Core Graphics trên surface dùng chung: đạt 34/34. |
| AirPlay lên TV Samsung (r109) | Hai phiên. Phiên đầu macOS bỏ 9 đến 16 hình mỗi giây vì hàng đợi gửi bị đầy. Phiên sau đạt tới 51 hình mỗi giây, không bỏ hình nào. |
| Quét hình không sao chép | 38.371 lần lật khung: 0 lần sao chép, 0 lần quá hạn. HDMI: 1.915 lần lật, không mất khung nào. |
| GPU chờ surface dùng chung | 166 lần chờ, 53 lần chạm giới hạn 9,4 ms |
| Tần số màn hình trong (XeGfxIntelFB 0.9.61) | Đổi 90 sang 60 Hz rồi về, hai lần, trên tấm nền của máy: không đen màn, không nháy. Với 0.9.62, menu chọn tần số trong System Settings có 60 và 90 Hz, đổi được. |
| HDMI | TV Samsung ở 3840x2160, 60 Hz (594 MHz). Rút cáp rồi cắm lại thì có hình trở lại. |
| Mã hóa phần cứng | 6 bài mã hóa thử (H.264, HEVC và AV1) đủ mọi khung hình. 24/12: đạt 12/12 bài, sau đó hơn 1.300 phiên liên tiếp không lần nào GPU phải reset. |
| Giải mã phần cứng (24/12) | AV1 đạt 443/443 ca, VP9 1029/1091, H.264 781/792, HEVC 741/751. Bộ giải mã đã thay đổi kể từ đó. Các ca không đạt nằm ở [ghi chú bộ giải mã](video/xevdec/native/README.md). |
| Phát lại VP9 (24/12) | 0 khung hỏng trong 24.000 (XeGfx 0.0.60 hỏng 4 trong 24.000) |
| % GPU trong Activity Monitor (24/12) | Hiện 79 đến 82% khi tải thật là 77% |
| Kho shader dùng chung (24/12) | Lần đổi màu VideoToolbox đầu tiên trong một ứng dụng mất 0,2 giây, trước đó là 5,75 giây |
| Wi-Fi (24/12) | Đã kết nối 802.11ax ở 5 GHz, độ rộng kênh 80 MHz (`ForbiddenItlwm 0.7.1`) |
| Âm thanh và touchpad (24/12) | Loa, DMIC và touchpad `SYNA2BA6` hoạt động (`LatSOFAudio 1.6.19`, `VoodooI2CHID 1.0.3`) |
| Ethernet và đầu đọc thẻ SD (24/12) | Driver nạp được (`IntelMausi 1.0.8`, `BayHubSDXC 1.0.3`). Chưa thử truyền dữ liệu. |
| Test không cần nạp kext | Cả 58 bài đều đạt (`tools/run-host-tests.sh`) |
| Test bộ dịch shader | 3.121 unit test (1 bỏ qua) và 134 test của wrapper đều đạt. Cả 224 test tích hợp đều đạt trên máy Linux của GitHub. |
| Chưa thử | USB-C DP, thời lượng pin, HDCP, HDR. NPU không có driver macOS. |

### Lỗi đã biết

- Máy bị kernel panic năm lần từ 2026-12-24 đến 2026-12-27. Hai lần ngày 2026-12-25 vẫn chưa rõ nguyên nhân. [Changelog](CHANGELOG.md) (tiếng Anh) liệt kê cả năm.
- HDCP không hoạt động. Cả 22 lần thử với TV Samsung đều dừng ở bước đầu tiên, lúc đọc dữ liệu từ TV (`XIFBHDCPFail`).
- Shader có thể đọc giá trị cũ từ target độ sâu 4x nằm trong heap. Lỗi xảy ra khi command buffer đọc được ghi lệnh trước command buffer vẽ, nhưng lại chạy sau.
- Cuộn trong Sửa tiện ích (Trung tâm thông báo) vẫn hơi khựng. Lần thấy gần nhất là với r107.
- Khi máy vào chế độ ngủ, hình đứng yên một lúc rồi máy mới ngủ. Ngủ và thức dậy vẫn hoạt động. Nhật ký nguồn của macOS ghi 5,3 giây chờ driver mạng dây (`IntelMausi 1.0.8`, không cắm dây) ở các lần ngủ được ghi lại từ 2026-12-24. Mã nguồn của nó chờ tối đa 5 giây để nhận tín hiệu "đã rút dây". Đây không phải lỗi của driver đồ họa. Đó là nguyên nhân có khả năng nhất, chưa được chứng minh.
- Khi dùng pin, Safari rớt vài khung hình của video 60 fps, phần lớn trong mấy giây đầu. Chrome thì không.
- Nếu một chương trình vẽ bằng Metal vào surface dùng chung rồi để chương trình khác đọc ngay mà không chờ GPU, chương trình kia có thể đọc phải hình cũ.
- Shader đổi giá trị `unorm` 16 bit ra số nguyên trong một biểu thức thì chỉ còn 8 bit thấp. Bản sửa có trong phiên bản sau.
- Khi một lần xóa bộ nhớ đệm địa chỉ của GPU (TLB) bị quá hạn, kext lõi có thể nhầm câu trả lời đến muộn với câu trả lời cho lần sau. Khi đó bộ nhớ có thể bị dùng lại quá sớm. Máy này ghi nhận một lần quá hạn vào ngày 2026-12-30. Bản sửa có trong phiên bản sau.
- Ba luồng khóa cùng các bộ đệm GPU theo vòng tròn có thể chờ nhau mãi. Bản sửa có trong phiên bản sau.
- Kext hiển thị không tự thiết lập được Display Stream Compression. Nó giữ nguyên những gì firmware đã bật, và chưa ai thử trên tấm nền có nén.

### 90 Hz trên màn hình trong

EDID của tấm nền ghi 60 Hz trước, 90 Hz sau, và firmware bật màn hình ở 60 Hz. Trên máy này, một driver EFI nhỏ chuyển firmware sang timing 90 Hz trước khi macOS khởi động. Driver đó vá GOP của Intel trong bộ nhớ và chỉ hợp với tấm nền này, nên không nằm trong repo. Các thành phần ở đây không cần tới nó. Không có nó thì màn hình chạy ở 60 Hz.

XeGfxIntelFB 0.9.61 cũng đọc các tần số trong EDID của tấm nền và chuyển được giữa chúng. Kext chỉ hiện tần số đang chạy cho tới khi một lần thử được xác nhận: `debug.xeintelfb_panel_hz` thử một tần số trong 8 giây, `debug.xeintelfb_panel_keep=1` lưu tần số đó cho tấm nền. Ngày 2026-12-28, tấm nền của máy đã được đổi từ 90 sang 60 Hz rồi về theo cách này, hai lần, không đen màn và không nháy. Từ 0.9.62, kext đưa ra các tần số sau khi driver màn hình được mở, và macOS nhận đủ cả hai.

## Thiết lập BIOS và SREP (`NJCN67WW`)

Lenovo ẩn menu `Advanced` và `Power` của Intel trên `NJCN67WW`. Trên máy này, **SREP** (Smokeless Runtime EFI Patcher `0.1.4c`) vá `H2OFormBrowserDxe` và `SetupUtilityApp` trong bộ nhớ để đổi tab `Restart` thành `Advanced` (`c6d4769e-...`) và tab `Security` thành `Power` (`a6712873-...`). Không nạp BIOS đã sửa.

NVRAM UEFI đang dùng (`SaSetup`, `CpuSetup`, `PchSetup`, `Setup`, `SystemConfig`) khác mặc định của `NJCN67WW` (`isflash.bin`) ở các mục dưới đây. Danh sách bỏ qua những trường do firmware tự điền, như timing bộ nhớ MRC và bảng tỉ lệ turbo của CPU.

| Thiết lập | Đường dẫn menu (`NJCN67WW`) | Offset NVRAM | Mặc định | Đang dùng | Kiểm chứng / ghi chú |
|---|---|---|---|---|---|
| **CFG Lock** | `Advanced -> Power & Performance -> CPU - Power Management Control -> CPU Lock Configuration` | `CpuSetup+0x40` | `Enabled (1)` | **`Disabled (0)`** | `S0ixStandby` báo `MSR 0xE2 = 0x74000008` (`CFG lock off`). Nhờ vậy `AppleXcpmCfgLock` và `AppleCpuPmCfgLock` để `false` trong OpenCore. |
| **Overclocking Lock** | `Advanced -> Power & Performance` | `CpuSetup+0xf9` | `Enabled (1)` | **`Disabled (0)`** | Mở khóa cùng CFG Lock. |
| **DVMT Pre-Allocated** | `Advanced -> System Agent (SA) Configuration -> Graphics Configuration` | `SaSetup+0xa7` | `64M (2)` | **`128M (4)`** | `XeGfxProbe` đọc `ggc = 0x4c0` (`GMS = 0x04` = 128 MiB stolen, `GGMS = 3` = 8 MiB GTT). |
| **Primary Display** | `Advanced -> System Agent (SA) Configuration -> Graphics Configuration` | `SaSetup+0xb0` | `HG (4)` | **`IGFX (0)`** | Đi cùng `Advanced -> Chipset Configuration -> Display Mode` (`SystemConfig+0x1aa`: `Dynamic (4)` -> `Integrated GPU only (1)`). |
| **RC6 (Render Standby)** | `Advanced -> Power & Performance -> GT/Media - Power Management Control` | `SaSetup+0x80` | `Enabled (1)` | **`Disabled (0)`** | `XeGfx` vẫn bật GuC RC khi chạy. `MC6 (Media Standby)` giữ `Enabled (1)`. |
| **Secure Boot** | `Security -> Secure Boot` | `SystemConfig+0x101` | `Enabled (1)` | **`Disabled (0)`** | OpenCore cần mục này. |

Các giá trị NVRAM khác đáng lưu ý:
- **Đã đổi so với mặc định:** `VCCST status of IOM` (`SaSetup+0xba`: `Enabled -> Disabled`) và `DPR Memory Size (MB)` (`CpuSetup+0xab`: `4 -> 0`).
- **Giữ mặc định:** `VT-d` (`SaSetup+0xa8 = Enabled (1)`, xử lý trong OpenCore bằng cách bỏ bảng `DMAR` và đặt `DisableIoMapper = true`), `Above 4GB MMIO BIOS assignment` (`SaSetup+0xa9 = Enabled (1)`), `PCIE Resizable BAR Support` (`PchSetup+0x3b6 = Auto (2)`), `Enable VMD controller` (`SaSetup+0xf0 = Disabled (0)`), `Low Power S0 Idle Capability` (`Setup+0x1d = Enabled (1)`) và `USB4 CM Mode` (`Setup+0xb0d = OS Dependent (2)`).

> **Cảnh báo:** Đừng áp thẳng các offset NVRAM của `NJCN67WW` (`CpuSetup+0x40`, `SaSetup+0xa7`...) lên máy khác hoặc phiên bản BIOS khác. Offset thay đổi theo từng bản firmware. Hãy dùng SREP hoặc tự trích IFR từ firmware của máy trước.

## Các thành phần trong repo

| Thư mục | Thành phần | Phiên bản | Nguồn gốc |
|---|---|---|---|
| `kext/`, `shim/`, `xkpi/`, `harness/` | `XeGfx.kext` | `0.0.71` | `WTLIntelGfx` `v0.0.47` (`a3fd73e`) |
| `kexts/XeGfxIntelFB/` | `XeGfxIntelFB.kext` | `0.9.69` | `WTLIntelGfx` `v0.0.47` |
| `kexts/XeGfxAccel/` | `XeGfxAccel.kext` | `0.9.33` | `WTLIntelGfx` + `xeflip` của `samwu07` |
| `kexts/XeGfxAGDC/` | `XeGfxAGDC.kext` | `0.1.5` | `WTLIntelGfx` `v0.0.47` |
| `kexts/NMTrust/`, `kexts/NMTrustList/` | `NMTrust.kext` / `NMTrustList.kext` | `1.0.2` / `1.0.0` | `nullmoth/nvidia-macos-driver` |
| `plugin/` | `NVMTLDriver.bundle` | `0.1` (bản local `r109`) | `WTLIntelGfx` / `nullmoth` |
| `translator/` | `libnvmtl_translate.dylib` | local | `nullmoth/nvidia-macos-driver` (`f9e3dd0`) |
| `video/xevdec/`, `video/xevenc/`, `video/xevadriver/` | `libxevdec.dylib`, `XeVEnc.bundle`, `XeVADriver.bundle` | `1.0.0` | Giải mã/mã hóa Vulkan Video viết riêng; bộ phân tích luồng bit từ Khronos Vulkan-Video-Samples |
| `userland/patches-fork/` | Bản vá Mesa ANV + libdrm | local | Mesa `bffd919`, libdrm `b97cbde` |
| `tools/`, `kexts/tests/` | Test không cần nạp kext (`tools/run-host-tests.sh`), chương trình thử Metal (`tools/metal/`), `nvmtl_prewarm_system_cache.m`, `prewarm_vt_transfers.m`, `hdmi-events.py` | local | `WTLIntelGfx` `v0.0.47` |
| `config/` | Cấu hình khi chạy và override màn hình | local | `nvrm610.conf`, `intel_icd.json`, `DisplayProductID-7e7`, `desktop-on.sh` |

## Khác biệt chính so với `WTLIntelGfx` `v0.0.47` gốc

- **eDP trong máy và HDMI ngoài (`XeGfxIntelFB 0.9.69`, `XeGfxAGDC 0.1.5`).** Đọc kích thước tấm nền 12 bit từ EDID DTD (`312x195 mm`, đã gửi lên repo gốc ở [WTLIntelGfx#41](https://github.com/watchthelight-labs/WTLIntelGfx/pull/41)), hỗ trợ co giãn HiDPI (`scalerFeatures`, co giãn con trỏ bilinear), khôi phục sau khi ngủ/thức, và framebuffer HDMI thường trực trên Pipe B, có hotplug và các chế độ EDID tới 594 MHz. Trên 340 MHz, kext kiểm tra màn hình còn bật scrambling hay không và tự khôi phục kết nối.
- **Lật khung GGTT không sao chép và tăng xung GPU (`XeGfxAccel 0.9.33`).** Tích hợp quét hình `xeflip` không sao chép qua GGTT (dựa trên `xeflip_core.h` / `xeflip_glue.inc` của `samwu07`), lật khung HDMI Pipe B bất đồng bộ (`hdmi_async.inc`), đồng bộ IOSurface của tiến trình khác, và tự tăng xung GT theo nguồn điện AC/pin. Một khung chỉ được tính là xong khi đã lên màn hình, nhờ đó WindowServer dùng được ba bộ đệm. Khi hình trên màn hình đang chuyển động, kext này nhờ `MeteorLakeTopo` giữ lõi P từ 3 GHz trở lên. `MeteorLakeTopo` là kext riêng, không công bố ở đây; thiếu nó thì yêu cầu này không có tác dụng.
- **Độ ổn định của lớp shim trong kernel (`XeGfx 0.0.71`).** Sửa lớp shim FreeBSD và LinuxKPI để chạy lâu ổn định, xử lý ngủ/thức và bộ nhớ userptr, đồng thời đưa về khoảng 17 bản sửa từ các phiên bản Linux mới hơn. Bản 0.0.61 sửa lỗi tranh chấp ở media engine có thể làm hỏng hình video tới khung khóa kế tiếp, 0.0.65 sửa lỗi mọi ứng dụng mới mở đều treo, 0.0.66 sửa danh sách reader mà RCU và SRCU dùng chung. Firmware GuC, HuC và GSC được nhúng khi có trong `$XEGFX_FW` lúc liên kết.
- **Plugin Metal và bộ dịch (`plugin/`, `translator/`).** Sửa lỗi cho Liquid Glass / WindowServer trên Tahoe, thêm cache shader trên đĩa (`nvmtl_fscache.c`), tessellation, mesh shader, argument buffer, texture độ sâu và stencil tách riêng, cùng nhiều bản sửa cho phần dịch AIR sang SPIR-V ([danh sách](translator/FORK.md), tiếng Anh).
- **Chính sách tin cậy khi AMFI bật (`kexts/NMTrust/`).** Cho phép dylib driver đã ký/ad-hoc và `XeVEnc.bundle` nạp từ `/Library/GPUBundles/` và `/Library/Video/Plug-Ins/XeVEnc.bundle/` mà không phải tắt AMFI.
- **VideoToolbox phần cứng (`video/xevdec/`, `video/xevenc/`).** Giải mã Vulkan Video (H.264, HEVC, VP9, AV1) và mã hóa (H.264, HEVC, AV1) qua Mesa ANV, không cần FFmpeg. MPEG-2 và JPEG dùng MFX, sau đó mới tới bộ giải mã phần mềm của Apple. Xem kết quả thử và giới hạn ở [ghi chú bộ giải mã](video/xevdec/native/README.md) (tiếng Anh). macOS không nạp plugin mã hóa ký ad-hoc, nên driver tự đăng ký `XeVEnc` trong từng chương trình cần dùng. `XeVADriver.bundle` làm việc đó cho chương trình không dùng Metal, chẳng hạn AirPlay.

## Bố trí khi chạy trên ThinkBook đã thử

- **EFI của OpenCore**: nạp `XeGfx.kext` và `NMTrust.kext` 1.0.2 (sau [Lilu](https://github.com/acidanthera/Lilu)), cùng các kext âm thanh và touchpad riêng của máy. [CASyncFix](https://github.com/trungkiengrxer/CASyncFix) và [SharedCacheWire](https://github.com/trungkiengrxer/SharedCacheWire) là tùy chọn. Máy này dùng `casyncflush=256 casyncresizehz=0 casyncglass=0` cho CASyncFix. Không có `casyncglass=0`, cửa sổ kéo sang màn hình kia bị sai kích thước và đứng hình cho tới khi thả chuột. XeGfx không cần tham số nào trong số này.
- **`/Library/Extensions/` (AuxKC)**: `XeGfxIntelFB.kext`, `XeGfxAccel.kext`, `XeGfxAGDC.kext` và `NMTrustList.kext` 1.0.0 không chứa mã. Các CDHash trong đó phải khớp với bản dựng userland.
- **`/Library/GPUBundles/`**: `NVMTLDriver.bundle` và các thư viện userland đi kèm. Giữ `NVMTL_DONTCARE_CLEARS=0` trên Tahoe.
- **Kho shader dùng chung**: `system_functions.list` và `system_functions.data` trong `/Library/GPUBundles/nvmtl/`. Kho được khóa theo UUID của `NVMTLDriver`, `libvulkan_intel.dylib` và `libnvmtl_translate.dylib`. Thay một trong ba tệp này thì phải dựng lại kho bằng `tools/nvmtl_prewarm_system_cache.m`. Nếu không, mọi ứng dụng sẽ bỏ qua kho và tự biên dịch shader lại từ đầu.

Bản XeGfx tham chiếu nhúng `mtl_guc_70.bin`, `mtl_huc_gsc.bin` và `mtl_gsc_1.bin` lúc liên kết. XeGfx tự dời framebuffer ở stage 4, không còn dùng `XgFbMove.kext`.

Proxy MEI/GSC hoạt động, HuC xác thực cho mọi loại tác vụ và driver báo PXP sẵn sàng. HDMI HDCP qua GSC còn là thử nghiệm và trên máy này hỏng ngay ở bước đầu (**`XIFBHDCPState=0`**, `Disabled`). Những gì cần HDCP 2.2, chẳng hạn phát nội dung 4K được bảo vệ, đều không chạy.

Mã băm tham chiếu nằm ở [runtime manifest](docs/RUNTIME-MANIFEST.md) (tiếng Anh). Chưa có bản dựng sẵn: bộ công cụ cài mới phần userland chưa hoàn chỉnh, và nhiều giấy phép khác nhau cần rà lại (gồm cả phạm vi của điều khoản bằng sáng chế trong `LICENSE.i915` trên macOS).

## Dựng từ mã nguồn

Mỗi thành phần dựng cùng các repo bên ngoài, phải tải riêng:

1. **Cần có trước** (đường dẫn mặc định giống `WTLIntelGfx` gốc):
   - `~/src/xe-src`: `drm-kmod` của FreeBSD, header FreeBSD, header Linux và `linux-firmware` (`mtl_guc_70.bin`, `mtl_huc_gsc.bin`, `mtl_gsc_1.bin`, `LICENSE.i915`). Xem `docs/` và `harness/score.py`.
   - `OGKM` (`open-gpu-kernel-modules` `615.78.08`): `build/kext_flags.sh` cần cho `XeGfxAccel`.
   - `~/src/deps/Vulkan-Headers`: header Vulkan của Khronos cho `NVMTLDriver.bundle`, `xevdec` và `xevenc`.
   - Kext `Lilu` bản DEBUG và `MacKernelSDK`: cần cho `kexts/NMTrust/build_nmtrust.sh`.
   - Rust stable (`>= 1.87`): cần cho `build/build_xlate.sh`.
   - `llvm-objcopy` của LLVM: sáu bài test cần tới. Đặt `OBJCOPY` nếu script không tự tìm thấy.
   - Mesa (`bffd919`) và libdrm (`b97cbde`): áp `userland/patches-fork/libdrm-xegfx-fork.patch` và `userland/patches-fork/mesa-anv-xegfx-fork.patch`, rồi chạy `userland/patches-fork/setup-mesa-anv.sh` (xem `userland/BUILD.md`).

2. **Lệnh dựng:**

```bash
# Kext lõi (XeGfx 0.0.71)
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk bash build/build_xegfx.sh

# Kext hiển thị, AGDC và tăng tốc
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk bash build/build_xegfxintelfb.sh
bash build/build_xegfxagdc.sh
bash build/build_xegfxaccel_xeflip.sh

# Plugin Metal và bộ dịch AIR -> SPIR-V (plugin cần SDK macOS 26)
RELEASE=1 bash build/build_plugin.sh
bash build/build_xlate.sh

# Tùy chọn: kext tin cậy CDHash khi AMFI bật
bash kexts/NMTrust/build_nmtrust.sh /path/to/Lilu.kext /path/to/MacKernelSDK /path/to/out

# Tùy chọn: giải mã / mã hóa VideoToolbox bằng phần cứng
bash video/xevenc/build_xevenc.sh
bash video/xevdec/build_xevdec.sh

# Test không cần GPU, không cần sudo
bash tools/run-host-tests.sh
```

`build_xevdec.sh` dựng bộ giải mã trong `video/xevdec/native/` và không cần FFmpeg. Đặt `XEV_NATIVE=0` để dùng bộ giải mã cũ dựa trên FFmpeg.

Nếu strip `libvulkan_intel.dylib`, hãy dùng `strip -S`. `strip -x` xóa mất `_anv_debug`, ký hiệu mà `XeVEnc` cần để bật mã hóa.

## Lưu ý cho laptop `8086:7D55` khác

- **Đọc trước khi bật.** `sudo sysctl debug.xegfx_stage=2` chạy phần tự kiểm tra của shim rồi chỉ đọc thanh ghi GPU. `ioreg -l -w0 -r -c XeGfxResident` hiện kết quả ở mục `XeGfxProbe`, gồm địa chỉ, stride và kích thước framebuffer của firmware. Stage nào bị treo sẽ kết thúc bằng một lần panic có chủ đích.
- **Địa chỉ framebuffer.** Firmware có thể đặt framebuffer vào vùng GuC cần dùng. Khi đó stage 4 dời nó đi và ghi địa chỉ cũ, địa chỉ mới vào thuộc tính `xegfx-fbmove` của GPU.
- **Màn hình lớn hơn.** Quét hình không sao chép có 8 ô, mỗi ô 24 MiB. Khung 3072x1920 cần 22,5 MiB nên vừa theo tính toán, nhưng chưa ai thử với bản fork này. XeGfxIntelFB giữ nguyên chế độ và kiểu nén hình (DSC) mà firmware đã bật. Khi DSC đang bật, nó không cho chọn tần số khác. Nó không tự bật lại DSC được, nên màn hình mất điện có thể tối luôn: hãy tắt chế độ ngủ của màn hình và của máy trong những lần thử đầu. Chưa ai thử với màn hình dùng DSC.
- **Đừng chép nguyên `config/DisplayVendorID-51a1/DisplayProductID-7e7`** sang máy khác. Override này chỉ dành cho tấm nền Tianma `0x51a1:0x07e7` 14,5 inch 2560x1600 90 Hz của ThinkBook 14+ 2024.
- **Cấu hình khi chạy:** đặt `config/nvrm610.conf` và `config/intel_icd.json` vào `/Library/GPUBundles/nvmtl/`. Giữ `NVMTL_DONTCARE_CLEARS=0` trên macOS Tahoe để Liquid Glass không bị vỡ hình.
- **Giấy phép:** xem `LICENSE` và `NOTICE`. Một số thành phần (`plugin/`, `kexts/XeGfxAccel/`, `kexts/XeGfxAGDC/`, `kexts/NMTrust/`) theo **PolyForm Noncommercial License 1.0.0** (không dùng cho mục đích thương mại). `translator/` theo **LGPL-3.0**. Bộ phân tích trong `video/xevdec/native/parser/` theo **Apache-2.0**.
