# 刷题本 iOS 原生版（SwiftUI）

变配电中级工 · 高级工刷题本的 iOS 原生版，非网页套壳。题库打包进 App，离线可用；
云同步 1.2 起走坚果云 WebDAV（网页 / 安卓仍走 CloudBase，暂时不互通），
同步文件为坚果云「刷题本同步/shuati-sync.json」，记录格式仍是 `qb.*` 键。
主题只有海盐蓝一套，支持深色模式。详见 CHANGES-1.3.md（1.2 改动见 CHANGES-1.2.md）。

## 功能

- 两本题库：中级工 1982（单选 1129 / 多选 172 / 判断 681）、高级工 798（单选 639 / 判断 159），
  进度、错题、收藏各库独立。
- 刷题：顺序 / 随机 / 只看错题 / 只看收藏、题型筛选、选项打乱（判断不打乱）、
  答对自动下一题（可关）、滑动切题、解析直接显示、收藏、题卡导航（按题型分组）、
  首页跨库搜索、背题模式、重新刷题（只清答题记录）。
- 错题本：每库独立、复习模式、导出 CSV（系统分享）、清空。
- 模拟考试：来源中级 / 高级 / 混合（另可出来源于导入题库）、题量与时长自填（时长 0 = 不限时）、
  优先抽未做题、倒计时自动交卷、成绩与逐题解析、考试历史（≤50 场）、
  考试错题进错题本、未完成考试可继续。
- 云同步（坚果云）：账号（邮箱/手机号）+ 应用密码登录（应用密码在坚果云网页
  「账户信息—安全选项」生成，不是登录密码，凭证存 Keychain）；
  自动同步（变更攒 60 秒防抖上传、切后台补传）、冲突时弹窗选择不静默覆盖
  （默认倾向本机）、手动上传 / 拉取（确认时对比两边计数）、诊断信息。

## 编译（GitHub Actions 云端，无需 Mac）

1. 在 GitHub 新建仓库（私有即可），把本目录全部文件传上去（注意 `.github/workflows/`
   目录也要传，网页上传时容易漏隐藏目录，建议用 Git 客户端或逐个确认）。
2. 打开仓库的 Actions 页，运行 `Build IPA (unsigned)`（push 到 main 也会自动跑）。
   workflow 用 macOS runner 上最新的 Xcode 编译——runner 的 Xcode 带 iOS 27 SDK 时
   即自动使用 iOS 27 SDK；若 `macos-26` 镜像暂不可用，把 workflow 里的
   `runs-on: macos-26` 改成 `macos-latest` 即可。
3. 编译成功后在该次运行的 Artifacts 里下载 `ShuatiBen-unsigned-ipa`，
   解压得到未签名 `ShuatiBen-unsigned.ipa`。
4. 用自己的开发者证书签名后安装（爱思助手 / Sideloadly / AltStore / 自有签名服务均可；
   证书密码只在你自己手里操作，不要发给任何人）。
   也可以按 workflow 底部注释配置 Secrets 改为 CI 内签名。

工程由 XcodeGen 生成：`project.yml` 是工程定义，CI 里自动 `xcodegen generate`。
本地有 Mac 时：`brew install xcodegen && xcodegen generate && open ShuatiBen.xcodeproj`。

- Bundle ID：`com.dashuyu.shuati`（与安卓版、手环版一致）
- 部署目标：iOS 26.0；版本 1.3（build 4）
- 图标：网页版 icon 生成的 1024 图

## 目录

```
project.yml                  XcodeGen 工程定义
.github/workflows/           云端编译未签名 IPA
ShuatiBen/
  ShuatiBenApp.swift         入口
  Models.swift               题库与记录模型（与网页版 JSON 格式一致）
  AppStore.swift             本地存储（UserDefaults，qb.* 键与网页版一致）
  Theme.swift                海盐蓝配色
  Views/                     首页 / 刷题 / 模考 / 错题本 / 云同步 / 使用说明
  Cloud/                     坚果云 WebDAV 客户端 + 同步引擎
  Resources/banks/           两本题库 JSON（与网页版 data/ 同源；仓库里以 parts/ 分片存放，CI 重组）
  Assets.xcassets/           App 图标
```

## 已知风险（第一版）

- 本机无 Mac，代码未经 Xcode 编译验证：首次 CI 编译若报错，把日志发回即可逐个修。
- 云同步走坚果云 WebDAV（Basic Auth + 应用密码），需真机登录实测：
  登录 → 立即同步看诊断计数 → 坚果云网页确认「刷题本同步/shuati-sync.json」存在 →
  答一题等 60 秒或切后台后确认文件更新时间变化。
- 与网页版差异：无主题切换（只有海盐蓝）、无公众号二维码区块（底部文案保留）、
  无备份导入导出入口（与网页版现状一致）。
