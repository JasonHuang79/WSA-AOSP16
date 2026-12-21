# WSA-AOSP16

**简体中文** | [English](README_EN.md)

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

> 将 **Android 16（AOSP 16 / API 36）** 完整移植至 **Windows Subsystem for Android（WSA 2407）** 的工程化补丁集、镜像打包流水线与技术文档。
>
> 基于最新纯 **AOSP 16 安全补丁分支（`android-security-16.0.0_r11` / `BP2A.250805.056` / `2026-12-05`）** 的源码级移植与工程化补丁集、镜像打包流水线及技术文档，将 Android 16 完整运行于 **Windows Subsystem for Android（WSA 2407）**。
>
> 在 Windows 11 原生独立窗口中稳定运行 AOSP 16、原厂联网（`eth0` 映射 `TRANSPORT_WIFI`）、官方 x86_64 Google Play（GApps 16）、高性能 Intel Houdini 14.0.0（全 ABI `arm64-v8a` + `armeabi-v7a`，使用 WSABuilds LTS #8+ 未过期版本）与 **r46 事件驱动动态内存回收（3 GiB ZRAM + Hyper-V `page_reporting`）**，并修复 Unity 游戏 / `SurfaceView` 渲染、Play 商店 120s 校验超时与 Windows 共享文件夹自动挂载。

---

## 核心特性与技术突破

| 模块 | 实现内容 | 解决的核心难题 |
| :--- | :--- | :--- |
| **r46：纯 AOSP 16 `2026-12-05` 安全补丁基线 + 事件驱动动态内存回收** | `android-security-16.0.0_r11` + [`wsa_dynmem.sh`](tools/dynmem/wsa_dynmem.sh) + [`init.windows_x86_64.rc.r46`](tools/dynmem/init.windows_x86_64.rc.r46) | ① 升级至纯 AOSP 16 最新安全补丁基线（`BP2A.250805.056` / `2026-12-05`），将 `SurfaceFlinger` 子图层 `METADATA_TASK_ID` 递归继承、单标题栏、`eth0` 联网与 Permissive SELinux 兼容全部内化至源码编译；② 新增事件驱动动态内存守护 [`wsa_dynmem.sh`](tools/dynmem/wsa_dynmem.sh)：启用 3 GiB `lzo-rle` ZRAM 与 Hyper-V `page_reporting`，开机一次性释放启动缓存后 **0 定时轮询**，仅通过 `logcat -b events` 在关闭应用窗口 5s 后按是否仍有活跃前台应用执行 `deep` 或 `cache_only` 回收（绝不对运行中游戏触发 `compact_memory`，支持 `setprop persist.sys.wsa.dynmem 0` 热关），实测关窗即可将宿主机 `vmmemWSA` 私有内存由 ~5.1 GB 回收至 ~3.6 GB；③ 保留全局高刷，同时为明日方舟（CN/JP）通过 AOSP 16 `GameManager` 可选锁 60 FPS 避免高刷叠加 GPU 压力。 |
| **原生多窗口合成（HWC 2.4 + SF）** | [`patch_hwc_taskid.py`](tools/patches/patch_hwc_taskid.py) + [`patch_services_taskid.py`](tools/patches/patch_services_taskid.py) | 打通 AOSP 16 `SurfaceFlinger` → `hwcomposer.windows.so` 的 `org.chromium.arc.V1_0.TaskId`（`METADATA_TASK_ID = 3`）像素层透传，实现 Windows 11 主桌面原生独立自由窗口渲染与双向焦点同步。 |
| **r45：Wi-Fi 传输伪装、安装包校验与共享目录修复** | `WsaEth0WifiOverlay` + `UserApp.r45.apk` + `init.windows_x86_64.rc` | ① 注入静态 RRO Overlay（`com.android.connectivity.resources:array/config_ethernet_interfaces = ["eth0;*;;1"]`），让 `eth0` 开机直接上报为 `TRANSPORT_WIFI`，彻底修复 Apple Music 等仅识别 Wi-Fi 的应用误判离线；② 修复 `UserApp` `PackageVerificationReceiver` 在遇到无 root-hash 安装包时的 `NullPointerException`（解决 Play 商店/侧载安装 120 秒校验超时，同时保留有 hash 包的宿主校验）；③ 在 `sys.boot_completed=1` 自动触发 `external_storage.emulated_0.mounted=true`，恢复 `/sdcard/Windows` 共享目录挂载。 |
| **r44：子图层元数据递归继承（SurfaceView / Unity 独立窗口修复）** | [`patch_sf_metadata_inherit.py`](tools/patches/patch_sf_metadata_inherit.py) | AOSP 16 `LayerSnapshotBuilder::updateMetadata` 只在本图层 `requested.metadata` 中查找 GenericMetadata，父容器 `Task` 上的 `METADATA_TASK_ID` **不会递归继承**到子图层；`SurfaceView`（BLAST）层因此 `mTaskId` 恒为 `0`，被 `hwcomposer.windows.so` 的 `Layer::validate()` 丢弃，表现为 Unity 游戏与视频类 `SurfaceView` 在 Windows 11 独立窗口中黑屏 / 不显示。r44 在 `.text` 尾部 code cave 注入"先继承、再合并"的寄存器全保留 helper，并把 3 条快照路径的 GenericMetadata 查表基址从 `requested.metadata` 改指 `snapshot.layerMetadata`，使子图层完整获得父容器 TaskId。 |
| **WSA Shell 与通知桥接** | [`build_systemui_wsa.py`](tools/patches/build_systemui_wsa.py) | 将 `WsaTaskManager`、`Shell` 与 `Notification` RCM 通道嫁接至原生 A16 `SystemUI.apk`（`com/google/protobuf/` 原地重命名隔离为 `com/google/protobuw/`），全量 **5 个 Binder 服务** 与 **25 条 RCM 通道** 在线。 |
| **消除 A16 双标题栏** | [`patch_systemui_nocaption.py`](tools/patches/patch_systemui_nocaption.py) | 禁用 A16 `CaptionWindowDecorViewModel.shouldShowWindowDecor$1`，保留原生 Windows 11 标题栏，彻底消除自由窗口多余的 Android 内层标题栏。 |
| **A16 原生联网与系统兼容** | [`build_services_wsa.py`](tools/patches/build_services_wsa.py) + [`patch_systemapp.py`](tools/patches/patch_systemapp.py) + [`patch_userapp.py`](tools/patches/patch_userapp.py) | 重写纯 A16 `WsaLaunchParamsModifier`；`SystemApp` P5 精准改为 NOP `setNetworkCapabilities`（保留 `EthernetManager.updateConfiguration()`，绕过 A16 `EthernetServiceImpl.enforceAutomotiveDevice()` 校验，恢复 `eth0` 原生 IPv4/DNS 与 `VALIDATED` 联网）；修复 A16 6 参数 `OnOpNotedListener` 与原生桌面 `ACTION_MAIN` 兜底。 |
| **Intel Houdini 14.0.0 A16 兼容桥（推荐）** | [`houdini_a16_shim.c`](tools/nativebridge/houdini_a16_shim.c) + [`pack_houdini_shim.sh`](tools/pack/pack_houdini_shim.sh) | 原创 11 KB 纯 C **NativeBridge v8 → v6 兼容层**（零改动 `libart.so` / `libhoudini.so`）：① 补齐 A16 ART `getTrampolineForFunctionPointer`（v7）与 `isNativeBridgeFunctionPointer`（v8），根治 `CHECK(native_method != nullptr)` `SIGABRT`；② 运行时动态解析 A16 ThinLTO `linker64` 中被加上 `.llvm.<hash>` 后缀的 `__dl__ZL6solist` 与 `__dl__ZL12g_cfi_shadow`，根治 guest `mprotect()` `SIGSEGV`。完整保留原厂 Houdini 14.0.0 高性能与 64/32 位 ARM（`arm64-v8a` + `armeabi-v7a`）全兼容。 |
| **可选：原生 A16 Berberis 翻译层** | [`pack_ndk_translation.sh`](tools/pack/pack_ndk_translation.sh) | 作为备选方案，也可从官方 Android 16 SDK `system.img` 注入原生 `libndk_translation.so`（Berberis，仅 64 位 `arm64-v8a`）。 |
| **官方 A16 x86_64 GApps** | [`pack_gapps16.sh`](tools/pack/pack_gapps16.sh) | 直接从官方 Android 16 SDK `google_apis_playstore/x86_64/system.img` 提取原生 x86_64 API 36 GApps 7 件套（`GmsCore`、`Phonesky`、`GSF` 等）与完整权限/sysconfig/default-permissions。 |
| **`fuse-bpf` 跨代内核修复** | [`post_boot_fixes.ps1`](tools/deploy/post_boot_fixes.ps1) | 通过持久化属性 `persist.sys.fuse.bpf.override=false` 解决 WSA A13 内核与 A16 `vold`/`FuseDaemon` 冲突，恢复所有应用对自有 `/Android/data` 与 `/Android/obb` 的正常读写。 |
| **开始菜单直达原生桌面** | [`create_desktop_shortcut.ps1`](tools/deploy/create_desktop_shortcut.ps1) | 配合 `UserApp` `ACTION_MAIN` 补丁与禁用 `SecondaryDisplayLauncher`，在 Windows 开始菜单一键直达 AOSP 16 原生 Launcher3 桌面。 |
| **零拷贝 VHDX 工具集** | [`tools/vhdx/`](tools/vhdx/) | 纯 Python 实现动态/固定 VHDX 解包（`vhdx_extract.py`）、16 MiB 块重打包与反解 MD5 校验（`raw2vhdx.py`），以及支持动态 VHDX `chunk_ratio` 的零拷贝 FUSE3 只读挂载器（`vhdx_fuse_ro.py`）。 |

---

## 仓库目录结构

```text
WSA-AOSP16/
├── LICENSE                                  # MIT 开源协议
├── README.md                                # 简体中文说明（当前文档）
├── README_EN.md                             # English README
├── docs/
│   └── ARCHITECTURE.md                      # 架构解析、二进制/DEX 补丁偏移与验证指标
└── tools/
    ├── vhdx/
    │   ├── vhdx_extract.py                  # VHDX -> raw ext4 只读解包器
    │   ├── raw2vhdx.py                      # raw ext4 -> 动态 VHDX（含 CRC32C 与反解 MD5 校验）
    │   └── vhdx_fuse_ro.py                  # 纯 Python FUSE3 零拷贝 VHDX 只读挂载器
    ├── patches/
    │   ├── patch_hwc_taskid.py              # hwcomposer.windows.so ELF 补丁（TaskId 透传）
    │   ├── patch_sf_metadata_inherit.py     # r44：SurfaceFlinger 子图层 METADATA_TASK_ID 递归继承补丁
    │   ├── build_services_wsa.py            # A16 services.jar + WsaLaunchParamsModifier 构建
    │   ├── patch_services_taskid.py         # WindowStateAnimator.createSurfaceLocked TaskId 补丁
    │   ├── build_systemui_wsa.py            # A16 SystemUI.apk 嫁接 WsaTaskManager/Shell/Notification
    │   ├── patch_systemui_nocaption.py      # 禁用 A16 自由窗口内层双标题栏
    │   ├── patch_systemapp.py               # SystemApp.apk A16 兼容补丁（P1–P6）
    │   └── patch_userapp.py                 # UserApp.apk 权限修复 + 原生桌面 ACTION_MAIN 兜底
    ├── nativebridge/
    │   └── houdini_a16_shim.c               # 原创 A16 NativeBridge v8->v6 + ThinLTO linker64 兼容层
    ├── pack/
    │   ├── pack_gapps16.sh                  # 从官方 Android 16 SDK 镜像注入 x86_64 GApps 16
    │   ├── pack_houdini_shim.sh             # 注入 libhoudini_a16_shim.so（保留原厂 Intel Houdini 14.0.0）
    │   └── pack_ndk_translation.sh          # 可选：注入 Berberis / libndk_translation（纯 64 位）
    ├── dynmem/
    │   ├── wsa_dynmem.sh                    # r46：事件驱动动态内存守护（3 GiB ZRAM + 关窗精准回收）
    │   └── init.windows_x86_64.rc.r46       # r46：init 服务声明与 /sdcard/Windows 自动挂载
    └── deploy/
        ├── deploy_wsa_images.ps1            # 安全部署 system.vhdx / vendor.vhdx（自动备份 + MD5 校验）
        ├── post_boot_fixes.ps1              # 首次开机后应用 fuse-bpf 修复与禁用 SecondaryDisplayLauncher
        └── create_desktop_shortcut.ps1      # 在 Windows 开始菜单创建原生 Android 桌面快捷方式
```

---

## 环境要求

- **Windows 11（x64）**，已安装 WSA `2407.40000.4.0`（x64）——**注意：请使用 WSABuilds LTS #8（2026-09-04）及之后版本的底包 `vendor.vhdx`（已替换新版 `libhoudini`），切勿使用微软原版 2407 自带的已过期 `libhoudini`**
- **WSL2（Ubuntu / Debian）**，安装 `e2fsprogs`（`debugfs`、`tune2fs`、`e2fsck`）、`python3`、`libfuse3`（可选，用于 `vhdx_fuse_ro.py`）
- **JDK 17+** 与 **Android SDK**（`build-tools 36.x`、`platforms/android-36/android.jar`）
- **官方 Android 16 x86_64 系统镜像**：通过 Android Studio SDK Manager 下载 `system-images/android-36/google_apis_playstore/x86_64/system.img`
- **AOSP 平台测试签名密钥**：与目标 AOSP 16 `framework-res.apk` 匹配的 `platform.pk8` 与 `platform.x509.pem`（可从 AOSP `build/target/product/security/` 获取）

---

## 快速复现流程

详细的底层原理、偏移表与校验命令请参见 [**技术架构文档（docs/ARCHITECTURE.md）**](docs/ARCHITECTURE.md)。

### 1. 构建组件补丁

从原厂 WSA 2407 镜像及目标 AOSP 16 系统镜像提取原始 `hwcomposer.windows.so`、`services.jar`、`SystemUI.apk`、`SystemApp.apk`、`UserApp.apk` 后，按顺序执行：

```bash
# 1) 修补 vendor hwcomposer.windows.so（HWC 2.4 TaskId 透传）
python3 tools/patches/patch_hwc_taskid.py \
  --input hwcomposer.windows.so \
  --output hwcomposer.windows.patched.so

# 1b) r44：修补 A16 system/bin/surfaceflinger（子图层 METADATA_TASK_ID 递归继承，
#     修复 Unity 游戏 / SurfaceView 在 Windows 11 独立窗口不显示）
python3 tools/patches/patch_sf_metadata_inherit.py \
  --input surfaceflinger \
  --output surfaceflinger.patched

# 2) 构建并修补 A16 services.jar（WsaLaunchParamsModifier + METADATA_TASK_ID）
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

# 3) 构建并修补 A16 SystemUI.apk（嫁接 WSA Shell/Notification + 消除双标题栏）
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

# 4) 修补 SystemApp.apk 与 UserApp.apk
python3 tools/patches/patch_systemapp.py \
  --input SystemApp.apk --output SystemApp.patched.apk \
  --build-tools "$ANDROID_SDK/build-tools/36.1.0" \
  --key platform.pk8 --cert platform.x509.pem

python3 tools/patches/patch_userapp.py \
  --input UserApp.apk --output UserApp.patched.apk \
  --build-tools "$ANDROID_SDK/build-tools/36.1.0" \
  --key platform.pk8 --cert platform.x509.pem
```

### 2. 编译 `libhoudini_a16_shim.so` 并打包镜像（推荐方案）

使用 Android NDK（r27+）交叉编译 64 位与 32 位兼容桥（纯 C，无外部依赖，体积 ~11 KB）：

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

随后在 WSL2 中注入官方 GApps 16 与 `libhoudini_a16_shim.so`（如需改用 Berberis，可执行 `pack_ndk_translation.sh`）：

```bash
# 1) 注入官方 Android 16 x86_64 GApps 7 件套 + 权限配置
sudo bash tools/pack/pack_gapps16.sh \
  --in-system system-aosp16-base.vhdx \
  --sdk-image "/mnt/c/.../Android/Sdk/system-images/android-36/google_apis_playstore/x86_64/system.img" \
  --out-system system-aosp16-gapps.vhdx \
  --userapp UserApp.patched.apk

# 2) 注入 Intel Houdini 14.0.0 NativeBridge v8 Shim + SystemApp 联网修复补丁（推荐）
sudo bash tools/pack/pack_houdini_shim.sh \
  --in-system system-aosp16-gapps.vhdx \
  --in-vendor vendor-hwc-patched.vhdx \
  --shim64 libhoudini_a16_shim_64.so \
  --shim32 libhoudini_a16_shim_32.so \
  --systemapp SystemApp.patched.apk \
  --out-system system-aosp16-r43.vhdx \
  --out-vendor vendor-aosp16-r43.vhdx
```

### 3. 部署、首次开机修复与开始菜单快捷方式（Windows PowerShell）

```powershell
# 1) 安全部署（自动备份原镜像并校验 MD5）
.\tools\deploy\deploy_wsa_images.ps1 `
  -WsaDir "D:\Path\To\WSA" `
  -SystemVhdx ".\system-aosp16-ndk.vhdx" `
  -VendorVhdx ".\vendor-aosp16-ndk.vhdx"

# 2) 启动 WSA 后执行一次 fuse-bpf 修复与桌面直达配置（随后重启 WSA 生效）
.\tools\deploy\post_boot_fixes.ps1 -Serial "127.0.0.1:58526"

# 3) 可选：在 Windows 开始菜单创建原生 Android 桌面快捷方式
.\tools\deploy\create_desktop_shortcut.ps1
```

---

## 实机验收摘要

- **冷启动速度**：约 `18s – 26s` 到达 `sys.boot_completed=1`（r46 实测 `21.3s`），零 `HeartbeatTimeout`、零 `FATAL EXCEPTION` / `Fatal signal`
- **r46 安全补丁与事件驱动动态内存**：安全补丁级别升级至 **`2026-12-05`**（`android-security-16.0.0_r11` / `BP2A.250805.056`）；3 GiB `zram0`（`lzo-rle`）与事件驱动回收在线，运行中 0 定时打扰，关窗 5s 后自动触发 `reclaim(deep)` 将宿主机 `vmmemWSA` 私有内存由 `5,119 MB` 回收至 `3,625 MB`（工作集 `3,039 MB`），可通过 `/data/local/tmp/wsa_dynmem.state` 查看状态或 `setprop persist.sys.wsa.dynmem 0` 随时停用
- **WSA 集成完整度**：5/5 WSA Binder 服务在线、25/25 RCM 通道建链（含 `Composition`、`Shell`、`Notification`、`TSF` 中文输入法、`Clipboard`、`Audio` 等）
- **窗口与输入体验**：Windows 11 主桌面原生独立自由窗口，单标题栏，支持 Windows 宿主中文输入法（TSF）与开始菜单一键直达原生桌面
- **r45 网络传输、安装校验与共享目录**：`eth0` 通过静态 RRO 自动上报 `TRANSPORT_WIFI`，Apple Music 等 Wi-Fi 检测类应用联网正常；Play 商店与本地 APK 安装不再触发 `PackageVerificationReceiver` 120s 超时；`/sdcard/Windows` 共享文件夹随开机自动挂载
- **r44 子图层渲染**：`SurfaceView`（BLAST）与 Unity 游戏在独立窗口中正常出画。`surfaceflinger` 的 `LayerSnapshotBuilder` 已把父容器 `METADATA_TASK_ID` 递归下发给所有子图层，`mTaskId = 0` 被 HWC 丢弃的情况归零
- **原生网络与网页**：`eth0` 开机自动下发 IPv4/网关/DNS，`ConnectivityService` 1 秒内 `VALIDATED`，`WebView` 网页浏览与 Google Play 联网正常
- **应用生态与兼容**：官方 A16 x86_64 Google Play 服务就绪；Intel Houdini 14.0.0 经 `libhoudini_a16_shim.so` 桥接后完整支持 `arm64-v8a` 与 `armeabi-v7a`，大型 Unity ARM64 游戏（含腾讯 `libtersafe2.so`/`libtprt.so` 与数美 `libsmsdk.so` 反作弊组件）稳定运行，`0 SIGABRT` / `0 SIGSEGV`；`Android/data` 与 `Android/obb` 权限正常（`FuseDaemon: Rejected = 0`）

---

## 已知限制与注意事项

1. **正确启动方式**：请始终通过 Windows 开始菜单快捷方式或 MSIX `AppExecutionAlias`（`WsaClient.exe /launch wsa://<package>`）启动；勿直接双击安装目录内 `WsaClient\WsaClient.exe`（缺少 MSIX 依赖上下文）。
2. **ARM 翻译层选择与 `libhoudini` 到期提醒（重要）**：
   - 默认推荐 **`libhoudini_a16_shim.so` + Intel Houdini 14.0.0**（同时支持 `arm64-v8a` 与 `armeabi-v7a`，性能与反作弊兼容性最佳）；`pack_ndk_translation.sh`（Berberis）仅保留作为可选纯 64 位替代方案。
   - **⚠️ 到期时间炸弹提醒**：**微软原版 WSA `2407.40000.4.0` 原带的那一版 `libhoudini` 已于 `2026-09-01` 过期**（内置 `ibt_get_expire_date` 校验），直接使用微软原版 `vendor.vhdx` 会导致 ARM 应用闪退或卡死在启动页。
   - 复现构建时请务必使用 **WSABuilds LTS #8（2026-09-04）或更新版本** 的 `vendor.vhdx`，或直接使用本仓库 Release 提供的 `vendor.vhdx`——实测其内置的 `libhoudini.so`（64 位 `14.0.0_z.GoogleGame_com1.3` / 32 位 `14.0.0_y.GoogleGame_com1.3`）经 `ibt_get_expire_date()` 读取确认有效期至 **`2028-07-01`**。
3. **补丁字节偏移绑定**：`tools/patches/` 中的绝对偏移均带有严格的字节前置断言（`assert`），针对 WSA `2407.40000.4.0`（x64）与 AOSP 16 `BP2A.250605.031.A2` 校验；若用于其他版本，需重新核对对应符号偏移。
4. **中文输入法提示**：请在 Android 系统设置中启用 WSA 宿主键盘/输入法通道（`TSF` RCM 通道），即可直接复用 Windows 11 原生中文输入法。

---

## 相关项目

目前社区已有多个围绕桌面端 Android 与 WSA 延续维护的独立项目，供按需选择与互相借鉴：

**基于微软 WSA 宿主的新版 Android 移植**
- [wesmar/wsa-next](https://github.com/wesmar/wsa-next) — 基于 AOSP 源码构建的 Android 15、Linux 6.18、Google Play 与独立安装器，支持 Windows 10 及 ARM64
- [Ognisty321/WSA-AOSP](https://github.com/Ognisty321/WSA-AOSP) — 基于 AOSP 源码构建的 Android 17、Linux 6.18，并从源码重编宿主图形库
- [likemusic/WSA-Reborn](https://github.com/likemusic/WSA-Reborn) — 基于 AOSP / LineageOS 源码构建 Android 14–17 及自研 Guest 桥接层（含详尽补丁文档，不分发预编译镜像）

**不依赖微软 WSA 宿主的桌面 Android 方案**
- [thisisthepy/desktop-subsystem-for-android](https://github.com/thisisthepy/desktop-subsystem-for-android) — 面向 Windows 的开源宿主与虚拟机方案
- [SrLeCuack/SurfaceDual](https://github.com/SrLeCuack/SurfaceDual) — 在 Snapdragon X 平板的 Hyper-V 上运行 Android 17
- [RoutineMiku/apkstart](https://github.com/RoutineMiku/apkstart) — 基于 Android Emulator 将 APK 以 Windows 应用形式运行
- [harkhowalia-1/MacSubsystemForAndroid](https://github.com/harkhowalia-1/MacSubsystemForAndroid) — Apple Silicon Mac 平台的同类桌面 Android 方案

**原版 WSA（Android 13）构建与生态工具**
- [MustardChef/WSABuilds](https://github.com/MustardChef/WSABuilds) / [LSPosed/MagiskOnWSALocal](https://github.com/LSPosed/MagiskOnWSALocal) — 集成 Magisk / GApps 的预编译底包与本地构建脚本
- [wesmar/WSAPatch](https://github.com/wesmar/WSAPatch)（Windows 11 26H1 崩溃修复） / [cinit/WSAPatch](https://github.com/cinit/WSAPatch)（Windows 10 兼容）
- [WSA-Community/WSA-Linux-Kernel](https://github.com/WSA-Community/WSA-Linux-Kernel) / [Will0wn/WSALoader](https://github.com/Will0wn/WSALoader) — WSA 内核源码与 `WsaClient` 模组加载器

---

## 免责声明与开源协议

- 本仓库**仅包含原创构建脚本、补丁生成代码与技术文档**，**不包含也不分发**任何专有或第三方闭源二进制文件（如 Microsoft WSA 镜像/APK、Google GApps/Play 服务 APK、签名私钥等）。使用者需自行合法获取基础镜像与 Android SDK 资源。
- 本项目基于 [**MIT License**](LICENSE) 开源。
