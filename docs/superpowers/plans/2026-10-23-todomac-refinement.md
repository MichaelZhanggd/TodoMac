# TodoMac 精修 Implementation Plan

> **For agentic workers:** Use superpowers:executing-plans in this session. User approved the illustrated report and its recommended next release.

**Goal:** 实现报告建议的视觉精修、移到清单、快捷改期。
**Architecture:** 复用 SwiftUI 原生侧栏与 TodoStore 快照撤销。数据结构不变，通知统一通过现有 coordinator 更新。
**Tech Stack:** SwiftUI / AppKit / SwiftData, macOS 26+。
**Spec:** 本会话 2026-10-23 TodoMac 竞品与优化报告，推荐下一版及建议布局。

## Global Constraints
- 本地单窗口；保持现有图标、主题、音效、搜索、原生文字撤销。
- 本轮仅视觉精修、移清单与快捷改期；日期语义迁移、备份、手动排序以后另做。
- 真实数据不作测试；临时验证代码交付前删除。

## Review Focus
- 移动与改期后撤销／重做保留任务 ID、备注、完成状态。
- 改期不覆盖其他字段；取消不写入；清除取消通知。
- 今天／明天保留既有时分，无提醒默认 09:00；过去时间明确提示不补发。
- 760×520 下长标题、日期、菜单不相互遮挡；浅深色可读。
- 汇总来源放标题下，普通清单快捷输入保持可用，原生侧栏仅一种选中态。

### Task 1: 数据操作
- [ ] 临时 SwiftData harness：移动→撤销→重做→重开数据库；提醒更新／清除与通知同步；日历跨月和夏令时验证。
- [ ] TodoStore.moveTodo(_:to:) throws；TodoStore.setReminder(_:date:) async throws；TodoReminderDate.date(dayOffset:existing:now:calendar:) -> Date。
- [ ] 运行 swiftc harness，预期全部断言通过。

### Task 2: 原生界面
- [ ] MainView/TodoStyle：28pt 标题，常规任务字重，短任务行约 50pt，内容最大宽 900pt，顶部快捷新增，分场景空状态。
- [ ] 任务行日期按钮打开原生 popover，今天／明天、DatePicker、取消／保存／清除；操作菜单提供移清单和详情。
- [ ] Release 构建与真实窗口检查；修改无测试价值的视觉参数不增加单元测试。

### Task 3: 交付验证
- [ ] 临时模拟 App 使用独立容器验证 UI，确认取消与移动改期路径。
- [ ] Debug/Release 构建、签名与 git diff --check；独立审阅修改。
- [ ] README 更新，删除临时测试，保留截图与验证结果。

## 后续授权与验证记录（2026-11-03）
用户追加创建时间倒排及手动排序，已实现可选字段自动迁移、每清单模式保存、拖动把手、菜单上下移动和完整快照撤销。
已通过：迁移、默认排序、手动排序、撤销／重做、新任务顶部、模式切换、磁盘重开；Debug/Release 与签名检查。独立代码审阅未发现确定问题。
UI 已验证：快捷改期保存与取消、移清单及撤销、上移与新建置顶、窄窗口布局。拖动实机验证被窗口切换中断，深色本轮未复测，均不宣称已验收。
