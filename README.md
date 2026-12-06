# miui14美化模块（Art Manager）

指纹图标 / 充电动画 / 开机动画 / 充电音效 四合一皮肤管理模块，带 WebUI 管理界面。

## 系统兼容性

- **MIUI14**：四类资源完全生效（本模块内置皮肤均为 MIUI14 版本）
- **澎湃OS（HyperOS）**：
  - 开机动画：自动探测 ROM 实际路径（odm/vendor/system/product）挂载替换，可正常生效
  - 指纹图标：路径已自动适配，但内置指纹皮肤资源仅适配 MIUI14，在澎湃上可能不生效（无报错但无效果）；放入澎湃适配版主题文件即可
  - 充电动画：同理，overlay 的资源名依赖 SystemUI 版本，澎湃需澎湃适配版 apk

## 内置皮肤清单

| 类别 | 皮肤 | 来源 |
|---|---|---|
| 指纹图标 | 红魔指纹 | 红魔指纹图标模块 |
| 指纹图标 | iqoo指纹 / oppo指纹 | MIUI14A13 指纹图标 |
| 指纹图标 | 星光指纹特效 / IQOO指纹特效 | 指纹识别光效类主题（归入特效分组） |
| 指纹图标 | 隐藏指纹 | MIUI14A13 隐藏指纹图标（含 com.miui.home） |
| 指纹图标 | IQOO指纹特效 | 更换系统指纹特效和息屏指纹显示IQOO（含 AOD 指纹动画，已预打包为主题文件） |
| 充电动画 | 猫羽雫 | 猫羽雫充电动画 1.0 |
| 开机动画 | 甘城猫猫 | 甘城猫猫第二屏开机动画 |
| 开机动画 | 贾维斯 | 贾维斯（锁屏充电音效兼开机动画） |
| 充电音效 | 贾维斯提示音 / 贾维斯全套音效 | 贾维斯充电提示音模块（含 charging/disconnect/Lock/LowBattery/bootaudio） |

## 指纹样式与指纹特效可同时生效

- **指纹样式**（红魔/iqoo/oppo/星光/隐藏/IQOO特效）与**指纹特效**（特效①②③识别光效）是两个独立选择，各选一个后模块会用内置 7zz 自动合并主题文件
- 指纹特效只在系统「设置 → 锁屏 → 指纹识别效果」开关**开启**时显示，请先开启该开关
- 澎湃OS 没有对应的指纹主题适配，指纹样式/特效可能不生效

## 使用

1. 在 KernelSU / APatch / Magisk(WebUIX) 的模块列表中找到「miui14美化模块」
2. 点击 **WebUI** 按钮打开管理界面（**必须从管理器内打开**，外部浏览器没有 root JS API，只能浏览皮肤预览）
3. 每个皮肤带缩略图预览，点击卡片即应用：
   - 充电动画：启用/停用免重启秒切（RRO overlay），切换皮肤时自动停用上一个，避免冲突
   - 指纹图标：自动重启 SystemUI，未生效则重启设备
   - 开机动画：重启后生效
   - 充电音效：重启 SystemUI 或设备后生效
4. 页面顶部会显示当前检测到的 API（如 `API: ksu.exec`）；若显示「未检测到管理器 API」，说明不是从管理器内打开的，无法执行操作

## 添加新皮肤（免重打包）

模块安装后，把皮肤放进对应 assets 目录即可，界面自动识别：

| 类别 | 目录 | 皮肤文件夹内需要的文件 |
|---|---|---|
| 指纹图标 | `/data/adb/modules/art_manager/assets/zhiwen/<皮肤名>/` | `com.android.systemui`（MIUI 主题引擎文件），可选 `com.miui.home` |
| 充电动画 | `/data/adb/modules/art_manager/assets/charge/<皮肤名>/` | `任意名.apk`（targetPackage=com.android.systemui 的 overlay）+ 可选 `pkg.txt`（写 overlay 包名，用于免重启启用） |
| 开机动画 | `/data/adb/modules/art_manager/assets/boot/<皮肤名>/` | `bootanimation.zip` |
| 充电音效 | `/data/adb/modules/art_manager/assets/sound/<皮肤名>/` | `charging.ogg` / `disconnect.ogg` / `Lock.ogg` / `LowBattery.ogg` / `bootaudio.mp3`（按需放置） |

目录结构示例：

```
assets/
├── zhiwen/红魔指纹/com.android.systemui
├── charge/猫羽雫/充电动画.apk
│         猫羽雫/pkg.txt        （内容: overlay 包名）
├── boot/甘城猫猫/bootanimation.zip
└── sound/贾维斯提示音/charging.ogg
```

用 MT 管理器等文件管理器以 root 权限放入即可，刷新 WebUI 自动出现。

## 配置存储

皮肤选择保存在 `/data/adb/art_manager/config`，模块更新不影响。

## 兼容性

- KernelSU：原生 WebUI（ksu.exec）
- APatch：原生 WebUI（kpatch.exec）
- Magisk：需搭配 WebUIX 等提供 WebUI 的管理器
