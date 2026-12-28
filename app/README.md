# Agent-Pocket Mobile & iPad App (Flutter)

Agent-Pocket（语兜）移动端与 iPad 客户端，基于 **Flutter + `im_net_sdk` C++ FFI** 构建，支持 iOS、iPadOS（自适应双栏控制台布局）与 Android。

## 目录结构（DDD 四层）

- `lib/domain/`：纯 Dart 领域模型、配对二维码解析与 `ImRelaySdk` 端口定义
- `lib/application/`：登录配对、会话操作、下行消息路由、远程更新等用例编排
- `lib/infrastructure/`：`im_net_sdk` Dart FFI 绑定与诊断日志
- `lib/presentation/`：主题、页面（会话、详情、设置、关于）与多态消息渲染注册表
- `test/`：核心协议、配对、多机筛选、审批与渲染单元测试

## 本地测试

```bash
cd app
flutter pub get
flutter test
```

## 本地构建

复制 `app/env.example.json` 为 `app/env.json` 并填入对应中转凭证，然后通过 `--dart-define-from-file=env.json` 构建：

```bash
flutter run --dart-define-from-file=env.json
```

> 说明：完整真机构建需要配合 `im_net_sdk` 原生库（iOS `im_net_sdk.xcframework` / Android `jniLibs`）。普通体验用户可直接前往 [codepixel.top](https://codepixel.top/#agent-pocket) 下载预编译 Android APK（iOS / iPadOS 正在准备上架中）。
