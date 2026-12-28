# 刷题本 iOS 1.3 改动说明：题库更新 + 删除摸底试卷

## 改动

- 题库更新：中级工 2027 → 1982 题（删 45 道重复题；单选 1129 / 多选 172 / 判断 681）；
  高级工仍 798 题（单选 639 / 判断 159），修正 4 处答案：
  第 13 题恒流源 C、第 15 题变压器温度 B、第 297 题蓄电池浮充 2.15~2.2（不变）、
  第 299 题电压互感器精度级 A。
- 删除「变电摸底试卷」题库：删 `ShuatiBen/Resources/banks/moni.json`（仓库里需同步删除），
  内置题库只剩中级工 + 高级工两本（导入题库不受影响）。
  代码清理：`Models.swift`（BankID.moni、builtins、题库名、ExamCfg/HistoryEntry 的
  moni 来源与 moniCount 字段）、`AppStore.swift`、`Views/ExamView.swift`
  （模考来源选项、混合来源文案、抽题排序）、`Views/HelpView.swift` 文案。
- 题库分片重新生成：`Resources/banks/parts/` 下 biandian-mid 7 片、gaoji 3 片
  （格式不变：gzip → base64 → 每片 80000 字符），已自验证拼接解码与源 JSON 逐字节一致。
  workflow 里两本题库的期望 sha256 已同步更新为新题库的哈希。
- 版本：MARKETING_VERSION 1.2 → 1.3，CURRENT_PROJECT_VERSION 3 → 4
  （`project.yml`、`Views/RootView.swift` 版本兜底文案同步）。
- 坚果云 WebDAV 同步逻辑未动；Bundle ID `com.dashuyu.shuati`、显示名「刷题本」、
  部署目标 iOS 26.0 均不变。

## 旧记录容错

- 旧考试配置来源为摸底时自动回落中级工；旧考试历史里的摸底题在加载清洗时被剔除，
  纯摸底的一场历史整条去掉，混合场次保留中级/高级部分并重算题数，不崩。
- 旧历史 JSON 里的 moniCount 字段解码时忽略；摸底的进度/错题本键不再加载展示
  （本机与云端旧键保留不动，不影响两本题库记录）。

## 注意

- 中级工删重复题后题号整体前移，旧进度/错题/收藏按题号记录，
  删题位置之后的记录会与新题号错位（本次未做题号迁移）。
- 仓库里不要传原始 `biandian-mid.json` / `gaoji.json`（网页上传会被拒），
  只传 `parts/` 分片，CI 编译前自动重组并校验 sha256。

## 未验证项

- 本机为 Linux 环境，无 Xcode，未实际编译；需 GitHub Actions（macos-26）首跑验证。
  已做残留引用 grep、括号平衡、分片往返校验、图标/显示名/Bundle 预检。
- 升级后真机需确认：首页只剩两本题库、模考来源无摸底、旧记录打开不崩。
