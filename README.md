# InternalStorageSettings-CN

InternalStorageSettings 的并入汉化版源码工程。目标进程：`com.apple.Preferences`（设置 → iPhone 储存空间）。
基线上游版本：1.1.5，作者署名：一个人的冬季。

## 目录结构

```
InternalStorageSettings-CN/
├── Sources/
│   └── InternalStorageSettings_CN.m   # 合并实现：主功能 fishhook + 显示层汉化 hook
├── InternalStorageSettings_CN.plist    # Filter：只注入 Preferences
├── fishhook/
│   ├── fishhook.c                      # Facebook fishhook（BSD 3-Clause）
│   └── fishhook.h
├── control                             # 包元数据（名称/作者/描述/架构/依赖）
├── Makefile                            # theos 构建配置
└── LICENSE                             # 上游 BSD 3-Clause
```

## 功能

### 1. 主功能：启用隐藏存储设置
fishhook 把 `STStorageIsInternalInstall` 固定返回 `true`，让储存空间页显示被隐藏的内部存储 / 调试详情设置。该部分沿用上游逻辑，未改行为。

### 2. 界面汉化：定向显示层替换
**定向范围**：文本改写只在 `STStorage*` 存储调试页归属内生效（沿响应链判定最近控制器，前缀 `STStorage`）；弹窗只对命中 radar / disk space / proceed / report attached 关键词的诊断弹窗改写。设置内其它面板、其它插件界面原样放行，不经过映射。`OK` / `Cancel` 仅在该 radar 弹窗的动作按钮内替换。

在显示层把以下文案换成中文，只改显示标题，不动偏好键、字典键、派发选择子和持久化值：

| 英文原文（匹配方式） | 中文 |
|---|---|
| `This will generate a radar…`（前缀） | 这将生成一份附带磁盘空间报告的雷达反馈，准备过程最多可能需要 10 分钟。 |
| `Would you like to proceed…`（前缀） | 是否继续？ |
| `RADAR` | 诊断报告 |
| `OK` | 好的 |
| `Cancel` | 取消 |
| `INTERNAL ONLY` | 仅内部使用 |
| `Media apps` | 媒体应用 |
| `Reported : …`（行首标签） | 已上报：… |
| `Calculated : …`（行首标签） | 已计算：… |
| `Size:`（括号内标签） | 大小： |

> 详情页内部代号 `D:/S:/E:/P:/FSPRG:` 与系统服务名（Siri、MobileAssets、Spotlight 等）保留原文，不强译。

挂钩对象：`UILabel setText:` / `setAttributedText:`、`UIButton setTitle:forState:`、`UIBarButtonItem setTitle:`、`UIAlertController`（弹出时改写 title/message）。

## 构建

依赖 theos 工具链与 iPhoneOS 16.5 SDK：

```sh
make package FINALPACKAGE=1
```

- 架构：单片 `arm64e`（见 `Makefile` 的 `ARCHS`）。
- 注入过滤器只覆盖 Preferences，不做全局 hook。
- hook 走 Objective-C runtime 方法替换，不链 CydiaSubstrate。

## 边界与说明

- 本仓库为源码工程，不含编译产物与 Mach-O 二进制；本机旧版 clang 不承诺编出可靠的新 ptrauth arm64e 成品，可装机包建议由 macOS CI（Xcode / 新版 clang）出。
- 未改：包名 `com.nathan.internalstoragesettings`、偏好域、类名、通知名、URL、SF Symbol 图标名。
- `fishhook` 来源于 Facebook 开源项目，许可证见 `fishhook/` 与 `LICENSE`。
