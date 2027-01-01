# XeGfx 0.0.76: bản fork cho ThinkBook 14+ 2024 (Core Ultra 5 125H, `8086:7D55`)

[![English](https://img.shields.io/badge/README-English-0969da?style=for-the-badge)](README.md) [![Tiếng Việt](https://img.shields.io/badge/README-Ti%E1%BA%BFng_Vi%E1%BB%87t-d1242f?style=for-the-badge)](README.vi.md)

Bản fork cá nhân, chỉ gồm mã nguồn, của [watchthelight-labs/WTLIntelGfx](https://github.com/watchthelight-labs/WTLIntelGfx) (`v0.0.47`, commit `a3fd73e`). Các bản trước đã chạy trên Lenovo ThinkBook 14+ 2024 (`21LD`, Core Ultra 5 125H, Intel Arc Xe-LPG `8086:7D55` rev `08`, 16 GB LPDDR5x) với macOS Tahoe 26.7.3 (`25G342`), OpenCore 1.0.9, AMFI bật (`NMTrust 1.0.2`) và SIP tùy chỉnh (`csr-active-config=0x0a43`).

Đây là mã nguồn r120 (XeGfx 0.0.76, XeGfxIntelFB 0.9.71, XeGfxAccel 0.9.37). Bản này đã qua các bài thử trên máy tính và chạy trên ThinkBook từ ngày 1 tháng 1 năm 2027. Kernel ghi vào texture có định dạng sRGB thì dữ liệu không còn bị mất: r119 và mọi bản trước đó mất 64 trên 96 trường hợp thử. Kernel cũng ghi được texture `A8Unorm` lấy từ argument buffer. Xem [ghi chú phát hành](CHANGELOG.md) để biết các thay đổi và phạm vi kiểm tra.

**Hỗ trợ:** Sắp tới mình có một dự án khác không liên quan đến Hackintosh, nên trả lời và sửa lỗi sẽ lâu hơn bình thường.

> **Cảnh báo:** Đây là bản fork thử nghiệm. Trên phần cứng khác, máy có thể treo hoặc panic. Hãy chuẩn bị EFI cứu hộ chạy được và một mục khởi động Safe Mode trước khi cài kext. Repo chỉ chứa mã nguồn và bản vá: không có tệp của Apple, không có firmware Intel, không có bản dựng sẵn.

## Phần cứng đã thử

| Mục | Chi tiết |
|---|---|
| Máy | Lenovo ThinkBook 14+ 2024 (`21LD`, chỉ có iGPU, BIOS `NJCN67WW`, 2025-12-17) |
| CPU / RAM | Intel Core Ultra 5 125H (Meteor Lake, 18 luồng), 16 GB LPDDR5x-7467. macOS dùng 16 luồng, vì hai nhân LP E được cho nghỉ. |
| iGPU | PCI `8086:7D55` rev `08`, subsystem `17aa:384c`, `GMD_ID` đồ họa `12.71` step 4, hiển thị `14.00` step 8, xung GT tối đa 2200 MHz |
| Firmware GPU | GuC `70.83.0`, HuC `8.5.4` (đã xác thực cho mọi loại tác vụ), GSC `102.1.15.1926` |
| Màn hình trong | Tianma `TL145ADMP010` (`0x51a1:0x07e7`), eDP 2560x1600 @ 90,001 Hz, 312x195 mm. Muốn màn hình chạy ở 90 Hz ngay từ lúc khởi động thì cần driver EFI riêng, xem [90 Hz trên màn hình trong](#90-hz-trên-màn-hình-trong). |
| Màn hình ngoài | Đã thử HDMI với TV Samsung Crystal UHD 4K 43 inch `UA43BU8000` ở mọi độ phân giải TV hỗ trợ, gồm cả 4K 60 Hz (pixel clock 594 MHz). Chưa thử USB-C DP. |
| Thiết bị khác | Host bridge `8086:7d14`, NPU `8086:7d1d` (không có driver), NVMe UMIS RPJYJ512MLR1QWY 512 GB `1cc4:6b13` (PCIe 16 GT/s), Wi-Fi CNVi `8086:7e40` (subsystem `8086:0094`), Ethernet `8086:550b`, HD Audio `8086:7e28`, đầu đọc thẻ SD `1217:8621`. Kext cho các thiết bị này không nằm trong repo. |
| HĐH / bảo mật | macOS 26.7.3 (`25G342`), OpenCore 1.0.9, AMFI bật (`NMTrust 1.0.2`), SIP tùy chỉnh `0x0a43` (`430a0000`). Đang tắt: Kext Signing, Filesystem Protections, NVRAM Protections. Đang bật: Debugging Restrictions, DTrace Restrictions, BaseSystem Verification. |

> **HDMI phụ thuộc bảng cổng hiển thị trong firmware.** Với GPU `8086:7D55`, [driver hiển thị](kexts/XeGfxIntelFB/intelfb.cpp) tra bảng để tìm cổng HDMI mà nó hỗ trợ. `xeintelfb_hdmi=0` tắt HDMI. `xeintelfb_hdmi=1` bỏ qua bước tra bảng và chưa được thử. Các bản trước đã được thử trên chiếc ThinkBook này. Xem [cách thử trên laptop khác](docs/TEST-OTHER-LAPTOPS.md).

Âm thanh HDMI, loa và micro số (DMIC) chạy cùng lúc nhờ hai driver riêng cho ThinkBook là `LatSOFAudio 1.6.20` và `LatSOFMic.driver 1.0.3`. Máy còn dùng `VoodooI2CHID 1.0.3` để touchpad `SYNA2BA6` không bị mất khi cắm hoặc rút HDMI. Driver này vẫn ghi `PtpModeSet=0` và `PtpModeReadback=3` (`Error`), nhưng cơ chế dự phòng giữ cho touchpad hoạt động. Các driver này nằm ngoài repo.

### Kết quả test

Đây là kết quả thử trên các bản trước. Các dòng không ghi phiên bản dùng cấu hình r105 (XeGfx 0.0.67, XeGfxIntelFB 0.9.61, XeGfxAccel 0.9.27, NVMTLDriver r105), đo ngày 28/12/2026 trong 40 phút đầu sau khi khởi động lại. Các dòng ghi "24/12" dùng XeGfx 0.0.61, XeGfxIntelFB 0.9.47, XeGfxAccel 0.9.22 và NVMTLDriver r80, đo ngày 24/12/2026 và chưa đo lại. [Ghi chú phát hành](CHANGELOG.md) ghi ngày cài r110 là 30/12/2026.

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
| Bài kiểm tra chạy ngoài kext (r120) | Chế độ chỉ dùng mã nguồn trong repo chọn 83 bài và bỏ qua 10 bài cần mã nguồn bên ngoài. Xem lệnh chạy ở mục dựng từ mã nguồn. |
| Kết quả kiểm tra bộ dịch shader trước r111 | r110 ghi nhận 3.121 bài kiểm tra đơn vị đạt (bỏ qua 1 bài) và 224 bài kiểm tra tích hợp đạt trên máy Linux của GitHub. r109 ghi nhận 134 bài kiểm tra wrapper đạt. |
| Bài thử cửa sổ khi dùng pin, chế độ Quiet (r114) | 90, 90 và 81 fps |
| Mã hóa video 4K (r114) | H.264 104 và HEVC 105 khung/giây |
| Còn cần kiểm tra | Tai nghe, DisplayPort qua USB-C, thời lượng pin và phát nội dung được bảo vệ. NPU chưa có driver macOS. |

### Máy khác

| Máy | Đã thử gì | Kết quả |
|---|---|---|
| HONOR HUNTER (Core Ultra 5 125H, `8086:7D55`, NVIDIA RTX 4060 được ẩn khỏi macOS), macOS 26.7.3 | XeGfx 0.0.72 và 0.0.76 (mã nguồn r119) với FreeBSD `f461e7b`, các bước 1 đến 6, GuC 70.83.0 | Ngày 1 tháng 1 năm 2027. 0.0.72: đạt cả mười lần khởi động lạnh, trong đó năm lần chỉ có GT0. 0.0.76: đạt cả hai lần khởi động lạnh với GT0 cùng GT1 (đủ sáu engine), và `xgprobe` đạt, gồm cả phần media và PXP. Các lỗi trước đó đến từ một lỗi trong header FreeBSD, xem [issue 42](https://github.com/watchthelight-labs/WTLIntelGfx/issues/42). Với mã nguồn này, bước 7, màn hình chính và Metal chưa thử trên máy đó. |

### Lỗi đã biết

- XeGfx 0.0.76: đừng đọc `debug.xegfx_vm` trước bước 4. Lệnh đọc sẽ treo tới lần khởi động lại, vì khoá mà nó dùng chưa được khởi tạo. `sysctl -a` và `sysctl debug` cũng đọc mục này. Màn hình vẫn dùng bình thường, và sau bước 4 thì cả ba lệnh đều chạy tốt. Người thử máy HONOR ở trên tìm ra lỗi này. Bản sửa đang được làm cho XeGfx 0.0.77.
- Máy bị kernel panic năm lần từ 2026-12-24 đến 2026-12-27, và một lần ngày 2027-01-01 do phần chờ GPU mới của r115, r117 đã sửa. Hai lần ngày 2026-12-25 vẫn chưa rõ nguyên nhân. [Changelog](CHANGELOG.md) (tiếng Anh) liệt kê cả sáu.
- HDCP không hoạt động. Cả 22 lần thử với TV Samsung đều dừng ở bước đầu tiên, lúc đọc dữ liệu từ TV (`XIFBHDCPFail`).
- Shader có thể đọc giá trị cũ từ target độ sâu 4x nằm trong heap. Lỗi xảy ra khi command buffer đọc được ghi lệnh trước command buffer vẽ, nhưng lại chạy sau.
- Cuộn trong Sửa tiện ích (Trung tâm thông báo) vẫn hơi khựng. Lần thấy gần nhất là với r107.
- Khi máy vào chế độ ngủ, hình đứng yên một lúc rồi máy mới ngủ. Ngủ và thức dậy vẫn hoạt động. Nhật ký nguồn của macOS ghi 5,3 giây chờ driver mạng dây (`IntelMausi 1.0.8`, không cắm dây) ở các lần ngủ được ghi lại từ 2026-12-24. Mã nguồn của nó chờ tối đa 5 giây để nhận tín hiệu "đã rút dây". Thời gian chờ driver mạng có thể giải thích độ trễ này.
- Khi dùng pin, Safari rớt vài khung hình của video 60 fps, phần lớn trong mấy giây đầu. Chrome thì không.
- Chương trình khóa một surface dùng chung ngay sau khi GPU vẽ vào đó có thể đọc phải điểm ảnh cũ. Nhân có thể chờ GPU trong trường hợp này (`sudo sysctl debug.nvaccel_lock_wait=1`, tới lần khởi động sau). Kext để phần này tắt khi khởi động. Trên ThinkBook, một script bật nó sau khung hình đầu tiên của màn hình làm việc. Hai ảnh 4:2:2 trên cùng một surface cũng có thể cho điểm ảnh cũ.
- Bộ mã hóa AV1 từ chối hình có cạnh từ 64 điểm ảnh trở xuống, vì hình cỡ đó từng làm treo GPU.
- r110 đã sửa lỗi đổi giá trị chuẩn hóa 16 bit sang số nguyên, lỗi xử lý phản hồi đến muộn khi xóa bộ nhớ đệm địa chỉ của GPU và lỗi kẹt khi nhiều luồng khóa bộ đệm đồ họa.
- Kext hiển thị không tự thiết lập được Display Stream Compression. Nó giữ nguyên những gì firmware đã bật, và chưa ai thử trên tấm nền có nén.

### 90 Hz trên màn hình trong

EDID của tấm nền ghi 60 Hz trước, 90 Hz sau, và firmware bật màn hình ở 60 Hz. Trên máy này, một driver EFI nhỏ chuyển firmware sang timing 90 Hz trước khi macOS khởi động. Driver đó vá GOP của Intel trong bộ nhớ và chỉ hợp với tấm nền này, nên không nằm trong repo. Các thành phần ở đây không cần tới nó. Thiếu driver EFI này, màn hình khởi động ở 60 Hz.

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
| `kext/`, `shim/`, `xkpi/`, `harness/` | `XeGfx.kext` | `0.0.76` | `WTLIntelGfx` `v0.0.47` (`a3fd73e`) |
| `kexts/XeGfxIntelFB/` | `XeGfxIntelFB.kext` | `0.9.71` | `WTLIntelGfx` `v0.0.47` |
| `kexts/XeGfxAccel/` | `XeGfxAccel.kext` | `0.9.37` | `WTLIntelGfx` + `xeflip` của `samwu07` |
| `kexts/XeGfxAGDC/` | `XeGfxAGDC.kext` | `0.1.6` | `WTLIntelGfx` `v0.0.47` |
| `kexts/NMTrust/`, `kexts/NMTrustList/` | `NMTrust.kext` / `NMTrustList.kext` | `1.0.2` / `1.0.0` | `nullmoth/nvidia-macos-driver` |
| `plugin/` | `NVMTLDriver.bundle` | theo commit dùng để dựng (r120) | `WTLIntelGfx` / `nullmoth` |
| `translator/` | `libnvmtl_translate.dylib` | local | `nullmoth/nvidia-macos-driver` (`f9e3dd0`) |
| `video/xevdec/`, `video/xevenc/`, `video/xevadriver/` | `libxevdec.dylib`, `XeVEnc.bundle`, `XeVADriver.bundle` | Dylib giải mã, XeVEnc `1.0.0`, XeVADriver bản dựng `1` | Giải mã/mã hóa Vulkan Video viết riêng; bộ phân tích luồng bit từ Khronos Vulkan-Video-Samples |
| `userland/patches-fork/` | Bản vá Mesa ANV + libdrm | local | Mesa `bffd919`, libdrm `b97cbde` |
| `tools/`, `kexts/tests/` | Test không cần nạp kext (`tools/run-host-tests.sh`), chương trình thử Metal (`tools/metal/`), `nvmtl_prewarm_system_cache.m`, `prewarm_vt_transfers.m`, `hdmi-events.py` | local | `WTLIntelGfx` `v0.0.47` |
| `config/` | Cấu hình khi chạy và override màn hình | local | `nvrm610.conf`, `intel_icd.json`, `DisplayProductID-7e7`, `desktop-on.sh` |

## Khác biệt chính so với `WTLIntelGfx` `v0.0.47` gốc

- **eDP trong máy và HDMI ngoài (XeGfxIntelFB 0.9.71, XeGfxAGDC 0.1.6).** Đọc kích thước tấm nền từ các trường 12 bit trong EDID. Hỗ trợ HiDPI và nội suy song tuyến tính khi đổi kích thước con trỏ. Hỗ trợ ngủ và thức, cắm rút HDMI khi máy đang chạy và các chế độ EDID có xung điểm ảnh tới 594 MHz nếu màn hình và cổng cho phép. Trên 340 MHz, driver kiểm tra trạng thái kết nối và có thể gửi lại thiết lập hoặc thử khởi động lại kết nối.
- **Xuất hình không sao chép và điều chỉnh xung GPU (XeGfxAccel 0.9.37).** Dùng xeflip của samwu07 để xuất hình không sao chép. Hỗ trợ đổi khung HDMI bất đồng bộ, đồng bộ IOSurface dùng chung giữa các tiến trình (khi CPU khóa surface còn có thể chờ việc GPU đã giao trước đó; kext để tắt, script khởi động bật) và đặt xung GPU theo nguồn pin hoặc nguồn sạc. Khi màn hình hiển thị chuyển động, kext tăng tốc có thể nhờ kext MeteorLakeTopo đặt xung tối thiểu cho lõi P. Mức yêu cầu mặc định là 3 GHz.
- **Lớp tương thích kernel (XeGfx 0.0.76).** Có các bản sửa FreeBSD và LinuxKPI cho chế độ ngủ, thức dậy và bộ đệm đồ họa trong không gian người dùng. Bộ nhớ đồ họa đang để không có thể trả lại cho macOS khi thiếu RAM (`debug.xegfx_reclaim`, kext để tắt, script khởi động bật). Khi dựng, firmware GuC, HuC và GSC có sẵn được nhúng từ `$XEGFX_FW` hoặc thư mục firmware mặc định.
- **Plugin Metal và bộ dịch (`plugin/`, `translator/`).** Sửa lỗi cho Liquid Glass / WindowServer trên Tahoe, thêm cache shader trên đĩa (`nvmtl_fscache.c`), tessellation, mesh shader, geometry shader và transform feedback của OpenGL chạy trên GPU, công cụ debug và chụp khung của Metal, argument buffer, texture độ sâu và stencil tách riêng, cùng nhiều bản sửa cho phần dịch AIR sang SPIR-V ([danh sách](translator/FORK.md), tiếng Anh).
- **Chính sách tin cậy khi AMFI bật (`kexts/NMTrust/`).** Cho phép dylib driver đã ký/ad-hoc và `XeVEnc.bundle` nạp từ `/Library/GPUBundles/` và `/Library/Video/Plug-Ins/XeVEnc.bundle/` mà không phải tắt AMFI.
- **VideoToolbox phần cứng (`video/xevdec/`, `video/xevenc/`).** Giải mã Vulkan Video (H.264, HEVC, VP9, AV1) và mã hóa (H.264, HEVC, AV1) qua Mesa ANV, không cần FFmpeg. MPEG-2 và JPEG dùng MFX, sau đó mới tới bộ giải mã phần mềm của Apple. Xem kết quả thử và giới hạn ở [ghi chú bộ giải mã](video/xevdec/native/README.md) (tiếng Anh). macOS không nạp plugin mã hóa ký ad-hoc, nên driver tự đăng ký `XeVEnc` trong từng chương trình cần dùng. `XeVADriver.bundle` làm việc đó cho chương trình không dùng Metal, chẳng hạn AirPlay.

## Cách làm

Dự án này có các công cụ AI hỗ trợ: Claude, Gemini, Grok, Muse và Codex. Bản thân mình có kiến thức về hệ điều hành (Linux, Windows) nên vẫn kiểm soát được công việc và sửa được khi có lỗi.

Nền là dự án gốc. Từ đó, lỗi nào cũng đi qua cùng các bước:

1. **Bằng chứng trước.** Đọc thanh ghi, bộ đếm và nhật ký của máy đang lỗi, rồi tìm xem i915, Mesa hay FreeBSD đã có bản sửa chưa. Không sửa theo phỏng đoán.
2. **Một chương trình nhỏ bị lỗi.** Nó chỉ làm một việc và in ra giá trị sai. Nhiều chương trình như vậy nằm trong `tools/` và `plugin/tests_*`.
3. **Đáp án đúng lấy từ CPU.** Bộ sinh ngẫu nhiên viết chương trình thử, còn một mô hình trên CPU tính trước từng điểm ảnh hoặc từng byte. Chúng bao gồm lượt vẽ, sao chép, heap, argument buffer, sampler, atomic và rẽ nhánh. Một số bộ sinh chưa có trong repo này.
4. **Chạy khô.** Kiểu việc mới chạy trước với một bản Mesa chỉ ghi lệnh GPU ra tệp và không gửi gì đi. Một script tìm các giá trị có thể làm treo GPU.
5. **Sửa ở chỗ dùng chung.** Bản sửa phải đúng cho mọi app và mọi màn hình, kích thước và tần số lấy từ máy đang chạy.
6. **Cố ý trả lỗi về.** Bỏ bản sửa ra thì bài thử phải hỏng lại.
7. **Chạy cùng chương trình trên driver của Apple.** Máy Mac của GitHub làm việc này (nhánh `ci`, `tools/metal/compare`). Trong 24 lỗi nghi ngờ đầu tiên, 23 là cách driver Apple cũng làm, nên không sửa gì.
8. **Soát độc lập** mỗi bản phát hành, do một mô hình AI không viết phần sửa đó làm, kèm chương trình thử viết ra để làm nó hỏng.
9. **Diễn tập cài đặt.** Bộ cài chạy trước trên bản sao của hệ tệp, kể cả khi đĩa đầy, chép bị ngắt giữa chừng và lúc gỡ về. Sau khi cài thật, một script kiểm từng phần.

### Tài liệu Metal của Apple đã giải đáp điều gì

[Đặc tả Metal Shading Language](https://developer.apple.com/metal/Metal-Shading-Language-Specification.pdf) và [bảng tính năng Metal](https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf) quyết định cái gì được coi là lỗi. Một số quy tắc, diễn đạt lại:

| Quy tắc | Điều đã thay đổi ở đây |
|---|---|
| Phép dịch bit chỉ dùng số bit thấp của số đếm mà kiểu đó cần. | Dịch số 64 bit đi -32 là dịch 32. Trước đây bộ dịch bỏ phép này như thể nó không làm gì. |
| `quad_shuffle_up` và `quad_shuffle_down` giữ nguyên các ô ở mép. | Kết quả của mình từng sai. Đã sửa và có bài thử. |
| Kernel ghi được texture `A8Unorm`. | Tới r119, lệnh ghi qua argument buffer vẫn bị mất. Driver Apple đạt cùng bài thử, và từ r120 driver này cũng đạt. |
| Bảng tính năng ghi rằng kernel ghi được các định dạng sRGB. | Phần cứng Intel không ghi thẳng được các định dạng này từ kernel. r119 mất 64 trên 96 trường hợp, còn driver Apple đúng tất cả. Từ r120, driver ghi qua kiểu nhìn tuyến tính, và một biến thể của kernel áp đường cong sRGB. |
| Lệnh trong indirect command buffer lấy texture từ argument buffer. | Bài thử đầu tiên của mình bỏ qua điều này và cũng trượt trên driver Apple. Bài thử sai nên đã viết lại. |
| Sau `makeAliasable`, bộ nhớ của texture trong heap có thể thuộc về tài nguyên khác. | Không được ghi gì của texture cũ về sau đó. Các dòng nén trong bộ đệm GPU đã làm đúng việc này, khiến một bước huấn luyện mất trọng số. Đã sửa ở r119. |
| `replaceRegion` chép ngay, không theo thứ tự các lệnh đã ghi. | Bài thử chỉ dùng nó khi GPU không có việc với texture đó. |
| Chế độ toán nhanh bỏ ngỏ NaN, vô cực và dấu của số 0. Chia số nguyên cho 0 và `%` với số âm cũng bỏ ngỏ. | Bộ sinh tránh chúng, vì hai driver đúng vẫn có thể ra kết quả khác nhau. |

### Phát hiện ở nơi khác

- **FreeBSD:** một lỗi trong tệp header LinuxKPI làm driver bỏ qua các thông báo cho firmware GPU biết ánh xạ bộ nhớ đã đổi. Đây là gốc của các lỗi ở [issue 42](https://github.com/watchthelight-labs/WTLIntelGfx/issues/42). Với header đã sửa, máy đó khởi động lạnh đạt 10 trên 10 lần.
- **Mesa:** lệnh xóa nhanh có thể chạy quá lớp cuối của ảnh mảng. Nó ghi đè ảnh nằm sau, và có lần làm treo GPU trong một bài thử. Đã sửa trong bản vá Mesa của mình từ r118.
- **Meteor Lake:** bộ đệm GPU giữ các dòng nén của ảnh bên cạnh các dòng của buffer ở cùng địa chỉ, rồi ghi cả hai về. Đây là nguyên nhân làm mất trọng số huấn luyện.
- **macOS:** khung tăng tốc đồ họa đếm tài nguyên mà không dùng phép nguyên tử. Kext chỉ được đụng vào bộ đếm đó khi đang giữ khóa của bộ tăng tốc. Bỏ qua điều này đã gây kernel panic ngày 1 tháng 1 năm 2027.
- **Xung CPU:** sau 100 ms nghỉ khi chạy pin, các nhân hiệu năng cần khoảng 13 ms mới lên tới 3,8 GHz. Việc cần 1 ms ở xung đó mất tới 7,8 ms. Mức sàn 1,6 GHz đưa nó về 2,4 ms. Kext làm việc này không nằm trong repo.

## Bố trí khi chạy trên ThinkBook đã thử

- **EFI của OpenCore**: nạp `XeGfx.kext` và `NMTrust.kext` 1.0.2 (sau [Lilu](https://github.com/acidanthera/Lilu)), cùng các kext âm thanh và touchpad riêng của máy. [CASyncFix](https://github.com/trungkiengrxer/CASyncFix) và [SharedCacheWire](https://github.com/trungkiengrxer/SharedCacheWire) là tùy chọn. Máy này dùng `casyncflush=256 casyncresizehz=0 casyncglass=0` cho CASyncFix. Không có `casyncglass=0`, cửa sổ kéo sang màn hình kia bị sai kích thước và đứng hình cho tới khi thả chuột. XeGfx không cần tham số nào trong số này.
- **`/Library/Extensions/` (AuxKC)**: `XeGfxIntelFB.kext`, `XeGfxAccel.kext`, `XeGfxAGDC.kext` và `NMTrustList.kext` 1.0.0 không chứa mã. Các CDHash trong đó phải khớp với bản dựng userland.
- **`/Library/GPUBundles/`**: `NVMTLDriver.bundle` và các thư viện userland đi kèm. Giữ `NVMTL_DONTCARE_CLEARS=0` trên Tahoe.
- **Kho shader dùng chung**: `system_functions.list` và `system_functions.data` trong `/Library/GPUBundles/nvmtl/`. Kho được khóa theo UUID của `NVMTLDriver`, `libvulkan_intel.dylib` và `libnvmtl_translate.dylib`. Thay một trong ba tệp này thì phải dựng lại kho bằng `tools/nvmtl_prewarm_system_cache.m`. Nếu không, mọi ứng dụng sẽ bỏ qua kho và tự biên dịch shader lại từ đầu.

Bản XeGfx tham chiếu nhúng `mtl_guc_70.bin`, `mtl_huc_gsc.bin` và `mtl_gsc_1.bin` lúc liên kết. XeGfx tự dời framebuffer ở stage 4, không còn dùng `XgFbMove.kext`.

Proxy MEI/GSC hoạt động, HuC xác thực cho mọi loại tác vụ và driver báo PXP sẵn sàng. HDMI HDCP qua GSC còn là thử nghiệm và trên máy này hỏng ngay ở bước đầu (**`XIFBHDCPState=0`**, `Disabled`). Những gì cần HDCP 2.2, chẳng hạn phát nội dung 4K được bảo vệ, đều không chạy.

Mã băm tham chiếu của r109 nằm ở [runtime manifest](docs/RUNTIME-MANIFEST.md) (tiếng Anh). Chưa có bản dựng sẵn: bộ công cụ cài mới phần userland chưa hoàn chỉnh, và nhiều giấy phép khác nhau cần rà lại (gồm cả phạm vi của điều khoản bằng sáng chế trong `LICENSE.i915` trên macOS).

## Dựng từ mã nguồn

Mỗi thành phần dựng cùng các repo bên ngoài, phải tải riêng:

1. **Cần có trước** (đường dẫn mặc định giống `WTLIntelGfx` gốc):
   - `~/src/xe-src`: `drm-kmod` của FreeBSD (`c16de0f9fa84`), header FreeBSD (`freebsd`, commit `f461e7b8842a4099fe1f549099f5d3eac145a4bb`), header Linux và `linux-firmware` (`mtl_guc_70.bin`, `mtl_huc_gsc.bin`, `mtl_gsc_1.bin`, `LICENSE.i915`). Xem `docs/` và `harness/score.py`.
   - `OGKM` (`open-gpu-kernel-modules` `615.78.08`): `build/kext_flags.sh` cần cho `XeGfxAccel`.
   - `~/src/deps/Vulkan-Headers`: header Vulkan của Khronos cho `NVMTLDriver.bundle`, `xevdec` và `xevenc`.
   - Kext `Lilu` bản DEBUG và `MacKernelSDK`: cần cho `kexts/NMTrust/build_nmtrust.sh`.
   - Rust stable (`>= 1.87`): cần cho `build/build_xlate.sh`.
   - Cần `llvm-objcopy` của LLVM để chạy đủ các bài kiểm tra ngoài kext. Đặt `OBJCOPY` nếu script không tìm thấy công cụ này.
   - Mesa (`bffd919`) và libdrm (`b97cbde`): áp `userland/patches-fork/libdrm-xegfx-fork.patch` và `userland/patches-fork/mesa-anv-xegfx-fork.patch`, rồi chạy `userland/patches-fork/setup-mesa-anv.sh` (xem `userland/BUILD.md`).

2. **Lệnh dựng:**

```bash
# Kext lõi (XeGfx 0.0.76)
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

# Chạy các bài kiểm tra ngoài kext
bash tools/run-host-tests.sh

# Chạy các bài kiểm tra chỉ cần mã nguồn trong repo
XEGFX_HOST_TESTS_REPO_ONLY=1 bash tools/run-host-tests.sh
```

`build_xevdec.sh` dựng bộ giải mã trong `video/xevdec/native/` và không cần FFmpeg. Đặt `XEV_NATIVE=0` để dùng bộ giải mã cũ dựa trên FFmpeg.

Nếu strip `libvulkan_intel.dylib`, hãy dùng `strip -S`. `strip -x` xóa mất `_anv_debug`, ký hiệu mà `XeVEnc` cần để bật mã hóa.

## Lưu ý cho laptop `8086:7D55` khác

- **Đọc trước khi bật.** `sudo sysctl debug.xegfx_stage=2` chạy phần tự kiểm tra của shim rồi chỉ đọc thanh ghi GPU. `ioreg -l -w0 -r -c XeGfxResident` hiện kết quả ở mục `XeGfxProbe`, gồm địa chỉ, stride và kích thước framebuffer của firmware. Stage nào bị treo sẽ kết thúc bằng một lần panic có chủ đích.
- **Địa chỉ framebuffer.** Firmware có thể đặt framebuffer vào vùng GuC cần dùng. Khi đó stage 4 dời nó đi và ghi địa chỉ cũ, địa chỉ mới vào thuộc tính `xegfx-fbmove` của GPU.
- **Màn hình lớn hơn.** Quét hình không sao chép có 8 ô, mỗi ô 24 MiB. Khung 3072x1920 cần 22,5 MiB nên vừa theo tính toán, nhưng chưa ai thử với bản fork này. XeGfxIntelFB giữ nguyên chế độ và kiểu nén hình (DSC) mà firmware đã bật. Khi DSC đang bật, nó không cho chọn tần số khác. Nó không tự bật lại DSC được, nên màn hình mất điện có thể tối luôn: hãy tắt chế độ ngủ của màn hình và của máy trong những lần thử đầu. Chưa ai thử với màn hình dùng DSC.
- **Bật màn hình chính.** `config/desktop-on.sh` được viết cho bản cài bắt đầu từ [gói của samwu07](https://github.com/samwu07/xegfx-thinkbook14plus-mtl). Nó cần bộ cài và bước kiểm shader của gói đó ([`metal-stack/desktop`](https://github.com/samwu07/xegfx-thinkbook14plus-mtl/tree/main/metal-stack/desktop)), cùng script chạy từng bước trong [các bản phát hành](https://github.com/samwu07/xegfx-thinkbook14plus-mtl/releases). Chưa có một bộ gom đủ mọi thứ, và chưa ai thử trên máy khác.
- **Đừng chép nguyên `config/DisplayVendorID-51a1/DisplayProductID-7e7`** sang máy khác. Override này chỉ dành cho tấm nền Tianma `0x51a1:0x07e7` 14,5 inch 2560x1600 90 Hz của ThinkBook 14+ 2024.
- **Cấu hình khi chạy:** đặt `config/nvrm610.conf` và `config/intel_icd.json` vào `/Library/GPUBundles/nvmtl/`. Giữ `NVMTL_DONTCARE_CLEARS=0` trên macOS Tahoe để Liquid Glass không bị vỡ hình.
- **Giấy phép:** xem `LICENSE` và `NOTICE`. Một số thành phần (`plugin/`, `kexts/XeGfxAccel/`, `kexts/XeGfxAGDC/`, `kexts/NMTrust/`) theo **PolyForm Noncommercial License 1.0.0** (không dùng cho mục đích thương mại). `translator/` theo **LGPL-3.0**. Bộ phân tích trong `video/xevdec/native/parser/` theo **Apache-2.0**.
