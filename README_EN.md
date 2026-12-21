# WSA-AOSP16

[简体中文](README.md) | **English**

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

> Engineering patchset, image packing pipeline, source-level AOSP 16 (`android-security-16.0.0_r11` / `2026-12-05`) build workflow, and technical documentation for porting **Android 16 (AOSP 16 / API 36)** onto **Windows Subsystem for Android (WSA 2407)**.
>
> Runs AOSP 16 with native Windows 11 independent app windows, native WSA networking (`eth0` as `TRANSPORT_WIFI`), official x86_64 Google Play Services (GApps 16), high-performance Intel Houdini 14.0.0 (`arm64-v8a` + `armeabi-v7a`, using the non-expired WSABuilds LTS #8+ binary), and **r46 event-driven dynamic memory reclamation (3 GiB ZRAM + Hyper-V `page_reporting`)** — plus fixes for SurfaceView / Unity rendering, Play Store 120 s verification timeout, and automatic Windows shared folder mounting.

---

## Key Highlights & Breakthroughs

| Area | Tools | Problem Solved |
| :--- | :--- | :--- |
| **r46: Pure AOSP 16 `2026-12-05` Security Baseline & Event-Driven Dynamic Memory** | `android-security-16.0.0_r11` + [`wsa_dynmem.sh`](tools/dynmem/wsa_dynmem.sh) + [`init.windows_x86_64.rc.r46`](tools/dynmem/init.windows_x86_64.rc.r46) | (1) Rebased onto clean AOSP 16 `android-security-16.0.0_r11` (`BP2A.250805.056`, security patch **`2026-12-05`**) with source-level `SurfaceFlinger` `METADATA_TASK_ID` inheritance, single title bar, `eth0` connectivity, and Permissive SELinux compatibility; (2) adds event-driven dynamic memory daemon [`wsa_dynmem.sh`](tools/dynmem/wsa_dynmem.sh) with 3 GiB `lzo-rle` ZRAM + Hyper-V `page_reporting` and **zero periodic polling**: blocks on `logcat -b events` and reclaims 5 s after an app window closes (`deep` when idle, `cache_only` without `compact_memory` if another app is still active; toggleable via `setprop persist.sys.wsa.dynmem 0`), returning ~1.5 GB of host `vmmemWSA` private memory (`5,119 MB → 3,625 MB`); (3) preserves global high refresh rate while optionally locking Arknights (CN/JP) to 60 FPS via AOSP 16 `GameManager`. |
| **Native Multi-Window Composition (HWC 2.4 + SF)** | [`patch_hwc_taskid.py`](tools/patches/patch_hwc_taskid.py) + [`patch_services_taskid.py`](tools/patches/patch_services_taskid.py) | Bridges AOSP 16 `SurfaceFlinger` → `hwcomposer.windows.so` via HWC 2.4 GenericMetadata `"org.chromium.arc.V1_0.TaskId"` (`METADATA_TASK_ID = 3`), restoring native Windows 11 independent freeform windows and bidirectional focus sync. |
| **r45: `TRANSPORT_WIFI` Overlay, Package Verification & Shared Folder Fix** | `WsaEth0WifiOverlay` + `UserApp.r45.apk` + `init.windows_x86_64.rc` | (1) Adds a static RRO (`com.android.connectivity.resources:array/config_ethernet_interfaces = ["eth0;*;;1"]`) so `eth0` reports `TRANSPORT_WIFI` at boot, fixing "offline" false positives in Apple Music and Wi-Fi-only apps; (2) guards `UserApp` `PackageVerificationReceiver` against null root hashes (eliminating the 120 s Play Store / sideload install timeout while preserving host verification for non-null hashes); (3) triggers `external_storage.emulated_0.mounted=true` on `sys.boot_completed=1` to auto-mount `/sdcard/Windows`. |
| **r44: Recursive Child-Layer Metadata Inheritance (SurfaceView / Unity windows)** | [`patch_sf_metadata_inherit.py`](tools/patches/patch_sf_metadata_inherit.py) | AOSP 16 `LayerSnapshotBuilder::updateMetadata` only looks keys up in the layer's own `requested.metadata` map, so a parent `Task`'s `METADATA_TASK_ID` is **never inherited** by child layers. `SurfaceView` (BLAST) layers therefore keep `mTaskId = 0` and get dropped by `hwcomposer.windows.so`'s `Layer::validate()` — Unity games and video `SurfaceView`s render blank in Windows 11 independent windows. r44 injects a register-preserving "inherit-then-merge" helper into a `.text` code cave and repoints all 3 snapshot paths' GenericMetadata lookup from `requested.metadata` to `snapshot.layerMetadata`. |
| **WSA Shell & Notification Bridge** | [`build_systemui_wsa.py`](tools/patches/build_systemui_wsa.py) | Grafts `WsaTaskManager`, `Shell`, and `Notification` RCM channels onto stock A16 `SystemUI.apk` (isolating bundled `com/google/protobuf/` in-place to `com/google/protobuw/`), bringing **5/5 Binder services** and **25/25 RCM channels** online. |
| **Duplicate Caption Bar Removal** | [`patch_systemui_nocaption.py`](tools/patches/patch_systemui_nocaption.py) | Patches `CaptionWindowDecorViewModel.shouldShowWindowDecor$1` to return `false`, eliminating the redundant AOSP 16 inner freeform caption bar beneath the native Windows 11 title bar. |
| **Native WSA Networking & A16 System Fixes** | [`build_services_wsa.py`](tools/patches/build_services_wsa.py) + [`patch_systemapp.py`](tools/patches/patch_systemapp.py) + [`patch_userapp.py`](tools/patches/patch_userapp.py) | Clean-room A16 `WsaLaunchParamsModifier`; `SystemApp` P5 surgically NOPs `setNetworkCapabilities` (keeping `EthernetManager.updateConfiguration()` intact while bypassing A16 `EthernetServiceImpl.enforceAutomotiveDevice()`, restoring native `eth0` IPv4/DNS and `VALIDATED` connectivity); fixes A16's 6-arg `OnOpNotedListener` and adds `UserApp` `ACTION_MAIN` desktop fallback. |
| **Intel Houdini 14.0.0 A16 Shim (Recommended)** | [`houdini_a16_shim.c`](tools/nativebridge/houdini_a16_shim.c) + [`pack_houdini_shim.sh`](tools/pack/pack_houdini_shim.sh) | Original 11 KB pure-C **NativeBridge v8 → v6 shim** (zero modifications to `libart.so` or `libhoudini.so`): (1) implements A16 ART v7 `getTrampolineForFunctionPointer` and v8 `isNativeBridgeFunctionPointer` to eliminate `CHECK(native_method != nullptr)` `SIGABRT`; (2) dynamically resolves A16 x86_64 ThinLTO `linker64` symbols (`__dl__ZL6solist.llvm.*` & `__dl__ZL12g_cfi_shadow.llvm.*`) at runtime to eliminate guest `mprotect()` `SIGSEGV`. Keeps stock Intel Houdini 14.0.0 speed and full `arm64-v8a` + `armeabi-v7a` support. |
| **Optional: Native A16 Berberis Translation** | [`pack_ndk_translation.sh`](tools/pack/pack_ndk_translation.sh) | Alternative pipeline injecting Android 16's official `libndk_translation.so` (Berberis, 64-bit `arm64-v8a` only) from the Android 16 SDK image. |
| **Official A16 x86_64 GApps** | [`pack_gapps16.sh`](tools/pack/pack_gapps16.sh) | Extracts native x86_64 API 36 Google priv-apps (7 packages incl. `PrebuiltGmsCore`, `Phonesky`, `GoogleServicesFramework`) plus `permissions`/`sysconfig`/`default-permissions` from the official Android 16 SDK `google_apis_playstore` image. |
| **Cross-Gen `fuse-bpf` Kernel Fix** | [`post_boot_fixes.ps1`](tools/deploy/post_boot_fixes.ps1) | Sets `persist.sys.fuse.bpf.override=false` so A16 `vold` bind-mounts `/Android/data` and `/Android/obb` cleanly on WSA's A13 kernel, fixing `FuseDaemon: Rejected` errors across all apps. |
| **Start Menu Native Android Desktop Shortcut** | [`create_desktop_shortcut.ps1`](tools/deploy/create_desktop_shortcut.ps1) | Combined with the `UserApp` `ACTION_MAIN` fallback and disabling `SecondaryDisplayLauncher`, launches AOSP 16 Launcher3 directly from the Windows Start Menu. |
| **Zero-Copy VHDX Toolkit** | [`tools/vhdx/`](tools/vhdx/) | Pure-Python dynamic/fixed VHDX extractor (`vhdx_extract.py`), 16 MiB block packer with CRC32C & readback MD5 verification (`raw2vhdx.py`), and a zero-copy FUSE3 read-only VHDX mounter supporting dynamic BAT `chunk_ratio` (`vhdx_fuse_ro.py`). |

---

## Repository Structure

```text
WSA-AOSP16/
├── LICENSE                                  # MIT License
├── README.md                                # Simplified Chinese README
├── README_EN.md                             # English README (this file)
├── docs/
│   └── ARCHITECTURE.md                      # Deep-dive architecture, binary/DEX offsets & verification
└── tools/
    ├── vhdx/
    │   ├── vhdx_extract.py                  # Read-only VHDX -> raw ext4 extractor
    │   ├── raw2vhdx.py                      # raw ext4 -> dynamic VHDX packer with MD5 verify
    │   └── vhdx_fuse_ro.py                  # Pure-Python FUSE3 zero-copy read-only VHDX mounter
    ├── patches/
    │   ├── patch_hwc_taskid.py              # hwcomposer.windows.so ELF patch (TaskId passthrough)
    │   ├── patch_sf_metadata_inherit.py     # r44: SurfaceFlinger child-layer METADATA_TASK_ID inheritance
    │   ├── build_services_wsa.py            # A16 services.jar + WsaLaunchParamsModifier builder
    │   ├── patch_services_taskid.py         # WindowStateAnimator.createSurfaceLocked TaskId patch
    │   ├── build_systemui_wsa.py            # A16 SystemUI.apk WSA Shell/Notification grafter
    │   ├── patch_systemui_nocaption.py      # Disable duplicate A16 freeform caption bar
    │   ├── patch_systemapp.py               # SystemApp.apk A16 compatibility patches (P1-P6)
    │   └── patch_userapp.py                 # UserApp.apk permission fix + ACTION_MAIN fallback
    ├── nativebridge/
    │   └── houdini_a16_shim.c               # Original A16 NativeBridge v8->v6 + ThinLTO linker64 shim
    ├── pack/
    │   ├── pack_gapps16.sh                  # Inject official Android 16 x86_64 GApps into system.vhdx
    │   ├── pack_houdini_shim.sh             # Inject libhoudini_a16_shim.so (keeps Intel Houdini 14.0.0)
    │   └── pack_ndk_translation.sh          # Optional: inject Berberis / libndk_translation (64-bit only)
    ├── dynmem/
    │   ├── wsa_dynmem.sh                    # r46: event-driven dynamic memory daemon (3 GiB ZRAM + close-triggered reclaim)
    │   └── init.windows_x86_64.rc.r46       # r46: init service declaration & /sdcard/Windows auto-mount
    └── deploy/
        ├── deploy_wsa_images.ps1            # Deploy system.vhdx / vendor.vhdx with backup & MD5 check
        ├── post_boot_fixes.ps1              # Apply fuse-bpf override & disable SecondaryDisplayLauncher
        └── create_desktop_shortcut.ps1      # Create Windows Start Menu shortcut to native desktop
```

---

## Prerequisites

- **Windows 11 (x64)** with WSA `2407.40000.4.0` (x64) installed — **Important: use a `vendor.vhdx` from WSABuilds LTS #8 (2026-09-04) or later (updated `libhoudini`), not the expired stock 2407 binary**
- **WSL2 (Ubuntu / Debian)** with `e2fsprogs` (`debugfs`, `tune2fs`, `e2fsck`), `python3`, and optionally `libfuse3` (for `vhdx_fuse_ro.py`)
- **JDK 17+** and **Android SDK** (`build-tools 36.x`, `platforms/android-36/android.jar`)
- **Official Android 16 x86_64 system image** from Android SDK Manager (`system-images/android-36/google_apis_playstore/x86_64/system.img`)
- **AOSP platform signing key** (`platform.pk8` & `platform.x509.pem` matching the target AOSP 16 `framework-res.apk`, available in AOSP `build/target/product/security/`)

---

## Quick Start

For full technical details, byte offsets, and verification steps, see [**docs/ARCHITECTURE.md**](docs/ARCHITECTURE.md).

### 1. Build Component Patches

Extract stock `hwcomposer.windows.so`, `services.jar`, `SystemUI.apk`, `SystemApp.apk`, and `UserApp.apk` from your local WSA 2407 and AOSP 16 images, then run:

```bash
# 1) Patch vendor hwcomposer.windows.so (HWC 2.4 TaskId passthrough)
python3 tools/patches/patch_hwc_taskid.py \
  --input hwcomposer.windows.so \
  --output hwcomposer.windows.patched.so

# 1b) r44: patch A16 system/bin/surfaceflinger (recursive child-layer
#     METADATA_TASK_ID inheritance; fixes Unity / SurfaceView blank windows)
python3 tools/patches/patch_sf_metadata_inherit.py \
  --input surfaceflinger \
  --output surfaceflinger.patched

# 2) Build & patch A16 services.jar (WsaLaunchParamsModifier + METADATA_TASK_ID)
python3 tools/patches/build_services_wsa.py \
  --a16-services a16_services.jar \
  --wsa-services-dex wsa-services.dex \
  --output services.step1.jar \
  --build-tools "$ANDROID_SDK/build-tools/36.1.0" \
  --android-jar "$ANDROID_SDK/platforms/android-36/android.jar"

python3 tools/patches/patch_services_taskid.py \
  --input services.step1.jar \
  --output services.patched.jar \
  --dexdump "$ANDROID_SDK/build-tools/36.1.0/dexdump"

# 3) Build & patch A16 SystemUI.apk (WSA Shell/Notification bridge + remove double caption bar)
python3 tools/patches/build_systemui_wsa.py \
  --a16-systemui a16_SystemUI.apk \
  --a13-c24-dex sysui_c24.dex \
  --output SystemUI.step1.apk \
  --build-tools "$ANDROID_SDK/build-tools/36.1.0" \
  --android-jar "$ANDROID_SDK/platforms/android-36/android.jar" \
  --key platform.pk8 --cert platform.x509.pem

python3 tools/patches/patch_systemui_nocaption.py \
  --input SystemUI.step1.apk \
  --output SystemUI.patched.apk \
  --build-tools "$ANDROID_SDK/build-tools/36.1.0" \
  --key platform.pk8 --cert platform.x509.pem

# 4) Patch SystemApp.apk & UserApp.apk
python3 tools/patches/patch_systemapp.py \
  --input SystemApp.apk --output SystemApp.patched.apk \
  --build-tools "$ANDROID_SDK/build-tools/36.1.0" \
  --key platform.pk8 --cert platform.x509.pem

python3 tools/patches/patch_userapp.py \
  --input UserApp.apk --output UserApp.patched.apk \
  --build-tools "$ANDROID_SDK/build-tools/36.1.0" \
  --key platform.pk8 --cert platform.x509.pem
```

### 2. Build `libhoudini_a16_shim.so` & Pack Images (Recommended)

Cross-compile the 64-bit and 32-bit compatibility shims with Android NDK r27+ (~11 KB, pure C, zero extra dependencies):

```bash
"$ANDROID_NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/clang" \
  --target=x86_64-linux-android35 -shared -fPIC -O2 -Wall -Wextra -fvisibility=hidden \
  -Wl,-soname,libhoudini_a16_shim.so -o libhoudini_a16_shim_64.so \
  tools/nativebridge/houdini_a16_shim.c -ldl -llog

"$ANDROID_NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/clang" \
  --target=i686-linux-android35 -shared -fPIC -O2 -Wall -Wextra -fvisibility=hidden \
  -Wl,-soname,libhoudini_a16_shim.so -o libhoudini_a16_shim_32.so \
  tools/nativebridge/houdini_a16_shim.c -ldl -llog
```

Then pack GApps 16 and `libhoudini_a16_shim.so` in WSL2 (or run `pack_ndk_translation.sh` if you prefer Berberis):

```bash
# 1) Inject official Android 16 x86_64 GApps (7 packages + permissions/sysconfig)
sudo bash tools/pack/pack_gapps16.sh \
  --in-system system-aosp16-base.vhdx \
  --sdk-image "/mnt/c/.../Android/Sdk/system-images/android-36/google_apis_playstore/x86_64/system.img" \
  --out-system system-aosp16-gapps.vhdx \
  --userapp UserApp.patched.apk

# 2) Inject Intel Houdini 14.0.0 NativeBridge v8 Shim + SystemApp networking fix (recommended)
sudo bash tools/pack/pack_houdini_shim.sh \
  --in-system system-aosp16-gapps.vhdx \
  --in-vendor vendor-hwc-patched.vhdx \
  --shim64 libhoudini_a16_shim_64.so \
  --shim32 libhoudini_a16_shim_32.so \
  --systemapp SystemApp.patched.apk \
  --out-system system-aosp16-r43.vhdx \
  --out-vendor vendor-aosp16-r43.vhdx
```

### 3. Deploy & Apply Post-Boot Fixes (Windows PowerShell)

```powershell
# 1) Deploy with automatic backup & MD5 verification
.\tools\deploy\deploy_wsa_images.ps1 `
  -WsaDir "D:\Path\To\WSA" `
  -SystemVhdx ".\system-aosp16-ndk.vhdx" `
  -VendorVhdx ".\vendor-aosp16-ndk.vhdx"

# 2) After booting WSA, apply fuse-bpf override & disable SecondaryDisplayLauncher (reboot WSA once)
.\tools\deploy\post_boot_fixes.ps1 -Serial "127.0.0.1:58526"

# 3) Optional: create a Start Menu shortcut to the native Android desktop
.\tools\deploy\create_desktop_shortcut.ps1 -ShortcutName "WSA Android Desktop"
```

---

## Verification Summary

- **Cold boot**: ~`18s – 26s` to `sys.boot_completed=1` (`21.3s` verified on r46), zero `HeartbeatTimeout`, zero `FATAL EXCEPTION` / `Fatal signal`
- **r46 security patch & event-driven dynamic memory**: Upgraded to AOSP 16 **`2026-12-05`** (`android-security-16.0.0_r11` / `BP2A.250805.056`); 3 GiB `lzo-rle` `zram0` and zero-polling close-triggered reclamation verified to drop host `vmmemWSA` PrivateMem from `5,119 MB` to `3,625 MB` (WorkingSet `3,039 MB`) 5 s after closing an app window; inspect live state via `/data/local/tmp/wsa_dynmem.state` or disable on the fly with `setprop persist.sys.wsa.dynmem 0`
- **WSA host integration**: 5/5 Binder services online, 25/25 RCM channels connected (`Composition`, `Shell`, `Notification`, `TSF` IME, `Clipboard`, `Audio`, etc.)
- **Windowing & IME**: Native Windows 11 independent freeform windows with single title bar, native host IME (TSF), and one-click Start Menu desktop launcher
- **r45 networking, installer & shared folder**: `eth0` reports `TRANSPORT_WIFI` via static RRO (fixing Apple Music and Wi-Fi-check apps); Play Store / APK installs no longer hit the 120 s `PackageVerificationReceiver` NPE timeout; `/sdcard/Windows` mounts automatically on boot
- **r44 child-layer rendering**: `SurfaceView` (BLAST) layers and Unity games now render inside independent windows. `LayerSnapshotBuilder` recursively propagates the parent container's `METADATA_TASK_ID` to every child layer, so no layer is dropped with `mTaskId = 0`
- **Networking & WebView**: `eth0` receives IPv4/GW/DNS automatically on boot, reaching `VALIDATED` in <1s; WebView browsing and Google Play connectivity work out of the box
- **App ecosystem**: Official API 36 x86_64 Google Play Services ready; Intel Houdini 14.0.0 bridged via `libhoudini_a16_shim.so` runs both `arm64-v8a` and `armeabi-v7a` apps stably — including demanding Unity ARM64 titles with anti-cheat SDKs (`libtersafe2.so`, `libtprt.so`, `libsmsdk.so`) at `0 SIGABRT` / `0 SIGSEGV`; full `/Android/data` & `/Android/obb` access (`FuseDaemon: Rejected = 0`)

---

## Known Limitations & Notes

1. **Launch Entry Point**: Always launch WSA via Start Menu shortcuts or the MSIX `AppExecutionAlias` (`WsaClient.exe /launch wsa://<package>`), never by double-clicking `WsaClient\WsaClient.exe` directly inside the installation directory.
2. **ARM Translation Choice & `libhoudini` Expiration Warning (Important)**:
   - **`libhoudini_a16_shim.so` + Intel Houdini 14.0.0** is recommended (supports both `arm64-v8a` and `armeabi-v7a` with superior game/anti-cheat compatibility); `pack_ndk_translation.sh` (Berberis, 64-bit `arm64-v8a` only) remains available as an optional alternative.
   - **⚠️ Expiration Time-Bomb Warning**: The **original `libhoudini` shipped in stock Microsoft WSA `2407.40000.4.0` expired on `2026-09-01`** (enforced via its internal `ibt_get_expire_date` check), causing ARM apps to crash or hang on splash screens after that date.
   - When reproducing from scratch, always start from a **`vendor.vhdx` from WSABuilds LTS #8 (2026-09-04) or newer**, or use the `vendor.vhdx` provided in this repository's Releases — its bundled `libhoudini.so` (`14.0.0_z.GoogleGame_com1.3` 64-bit / `14.0.0_y.GoogleGame_com1.3` 32-bit) has been verified directly via `ibt_get_expire_date()` to remain valid until **`2028-07-01`**.
3. **Target Build Offsets**: Byte offsets in `tools/patches/` include strict pre-patch assertions verified against WSA `2407.40000.4.0` (x64) and AOSP 16 `BP2A.250605.031.A2`. Other builds require updating offsets accordingly.

---

## Related Projects

Several independent community projects explore newer Android versions on Microsoft's WSA host or alternative desktop Android architectures:

**Newer Android on Microsoft's WSA host**
- [wesmar/wsa-next](https://github.com/wesmar/wsa-next) — Android 15 built from AOSP with Google Play, Linux 6.18, and an installer; includes Windows 10 and ARM64 builds
- [Ognisty321/WSA-AOSP](https://github.com/Ognisty321/WSA-AOSP) — Android 17 built from AOSP with Linux 6.18 and host graphics libraries rebuilt from source
- [likemusic/WSA-Reborn](https://github.com/likemusic/WSA-Reborn) — Android 14–17 and LineageOS builds from source with a custom guest bridge and documented patches (no prebuilt images)

**Android apps on the desktop without Microsoft's WSA host**
- [thisisthepy/desktop-subsystem-for-android](https://github.com/thisisthepy/desktop-subsystem-for-android) — open-source host and VM for Windows
- [SrLeCuack/SurfaceDual](https://github.com/SrLeCuack/SurfaceDual) — Android 17 in Hyper-V on Snapdragon X tablets
- [RoutineMiku/apkstart](https://github.com/RoutineMiku/apkstart) — run APKs as Windows apps on top of the Android Emulator
- [harkhowalia-1/MacSubsystemForAndroid](https://github.com/harkhowalia-1/MacSubsystemForAndroid) — the same concept for Apple silicon Macs

**Stock WSA (Android 13) builds and tooling**
- [MustardChef/WSABuilds](https://github.com/MustardChef/WSABuilds) / [LSPosed/MagiskOnWSALocal](https://github.com/LSPosed/MagiskOnWSALocal) — prebuilt WSA packages and local build tooling with Magisk/GApps
- [wesmar/WSAPatch](https://github.com/wesmar/WSAPatch) (Windows 11 26H1 crash fix) / [cinit/WSAPatch](https://github.com/cinit/WSAPatch) (Windows 10 support)
- [WSA-Community/WSA-Linux-Kernel](https://github.com/WSA-Community/WSA-Linux-Kernel) / [Will0wn/WSALoader](https://github.com/Will0wn/WSALoader) — WSA kernel sources and `WsaClient` mod loader

---

## Disclaimer & License

- This repository **only contains original build scripts, patch generators, and technical documentation**. It **does not contain or distribute** any proprietary or third-party binaries (such as Microsoft WSA images/APKs, Google GApps APKs, or signing keys). Users must obtain base images and Android SDK components legally on their own.
- Licensed under the [**MIT License**](LICENSE).
