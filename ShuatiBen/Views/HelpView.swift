import SwiftUI

struct HelpView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                section(title: "刷题", lines: [
                    "首页点题库卡片进入刷题，会从上次刷到的位置继续。",
                    "顺序 / 随机 / 只看错题 / 只看收藏四种模式可切换，切换后从第一题开始；还能按单选、多选、判断筛选题型。",
                    "单选和判断点选即判对错；多选先选好再点「确认」。答错的题会自动进错题本，答对后从错题队列移除（错题本里保留）。",
                    "选项打乱：把选项顺序打乱显示，判题仍按原答案；判断题不打乱。",
                    "答对自动下一题：答对后短暂停留自动前进；答错停留看解析。",
                    "背题模式：直接标出正确答案并显示解析，不作答、不计成绩，适合快速过题。",
                    "左右滑动或点上一题 / 下一题切题；没答就点下一题会记为跳过，之后回来还能再答。",
                    "星标收藏题目；题卡可按题型分组查看全库进度，点题号直接跳转。",
                    "首页搜索框输入题干关键词，可跨全部题库搜题，点结果直达该题。",
                    "题库卡片右上角菜单里有「重新刷题」：只清空作答记录和正确率，收藏、错题本、考试历史都保留。"
                ])

                section(title: "错题本", lines: [
                    "每个题库有独立错题本，首页题库卡片上可进入。",
                    "刷题和模拟考试中答错的题都会记进来，并统计错的次数和最近一次错选。",
                    "在错题本里重做答对，不会自动删掉错题记录；确认掌握后可在错题本里清空。"
                ])

                section(title: "模拟考试", lines: [
                    "可按单选 / 多选 / 判断的数量抽题，题源可选单个题库或混合，可设考试时长（也可不限时）。",
                    "考试中途退出进度会保留，回来可以接着考；到时自动交卷。",
                    "交卷后显示得分、各题型正确情况和逐题回顾，答错的题进对应题库的错题本。",
                    "历次考试成绩保存在考试历史里（最近 50 场）。"
                ])

                section(title: "导入题库", lines: [
                    "首页「模拟考试」下面点「导入题库」，选 Excel(.xlsx) 或文字版 PDF 文件，App 会自动识别类型并解析。",
                    "Excel 请按模板列顺序：题型、题干、选项A-D、答案（多选如 ACD，判断写对/错）、解析。",
                    "解析后先预览：有问题的题会单独列出，默认丢弃，可勾选保留；确认后生成新题库，和内置题库一样刷题、记错题、做模考。",
                    "导入题库只存在本机，不参与云同步；卡片右上角菜单可重命名或删除（记录一并删除）。"
                ])

                section(title: "云同步（坚果云）", lines: [
                    "iOS 版云同步走坚果云：点首页右上角云同步按钮，填坚果云账号（邮箱或手机号）和应用密码登录，刷题记录、错题本、考试历史会同步到坚果云「刷题本同步」文件夹，换手机登录同一坚果云账号即可拉回。",
                    "应用密码不是登录密码：在坚果云网页登录后，进入「账户信息—安全选项」，在「第三方应用管理」里添加应用并生成应用密码，填生成的应用密码。",
                    "答题后记录会攒一会儿再自动上传，切到后台也会补传；也可以在云同步页点「立即同步」。首次登录时本机和坚果云都有记录会让你选择保留哪一份，拿不准就选本机记录。",
                    "没登录时记录只保存在本机；卸载 App 会清掉本机记录，卸载前请先登录同步或导出备份。"
                ])

                section(title: "备份与恢复", lines: [
                    "导出：「我的」→「备份与恢复」→「导出备份」，会生成「刷题本备份-日期.json」文件，可存到「文件」App、发微信或邮件给自己留存。",
                    "导入：点「导入备份」选择备份文件，核对备份日期和题数后确认。导入会覆盖本机现有记录（刷题进度、错题本、收藏、考试历史），导入前建议先导出一份当前记录。",
                    "iOS 与安卓备份文件互通：安卓版导出的备份可在这里导入，本机导出的也可到安卓版恢复。导入题库本身不进备份，换机后需重新导入题库文件。",
                    "云同步不可用期间，记录只存在本机；卸载 App 或换手机前务必先导出备份，建议平时也定期导出一份存好。"
                ])

                section(title: "注意事项", lines: [
                    "各题库的进度、错题、收藏互相独立，互不影响。",
                    "题目有误或解析有问题，反馈邮箱：txtx1018@163.com。",
                    "关注公众号「悲伤的笑嘻嘻」，获取更新消息和反馈入口。"
                ])
            }
            .padding(16)
        }
        .background(Theme.ambientBackground)
        .navigationTitle("使用说明")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }

    private func section(title: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundColor(Theme.textPrimary)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .top, spacing: 6) {
                    Text("·")
                        .foregroundColor(Theme.accent)
                    Text(line)
                        .foregroundColor(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }
}
