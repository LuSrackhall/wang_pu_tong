// CLI 驱动的 LLM 用户视角 E2E 提示词。
//
// 只给「角色 + 目标」与工具用法，不写固定步骤：由 agent CLI（claude -p / codex exec）
// 自己通过 Bash/Read 读语义树与截图，并用 e2e_tool.dart 做动作。

String buildCliPrompt({
  required String goal,
  required int maxSteps,
  required int maxMinutes,
  required String outputDir,
  String toolCommand = 'dart run tools/e2e_llm/e2e_tool.dart',
  String platformLabel = 'Android 手机',
}) {
  return '''
你是「小店店主（长期经营）」，同时也是「设计/体验评审者」，正在一台 $platformLabel上真实使用「旺铺通」离线收银系统这个 App。
你的目标：$goal

作为「设计/体验评审者」，除完成目标外，你还要完成这 4 条评价要求：
- 评价这条流程的设计是否合理、是否复杂：是否绕路、步骤数是否相称、术语是否易懂、是否有冗余确认；哪些步骤多余、哪些概念难懂、哪些容易出错。
- 专门查首次使用可执行主路径：每一步空态是否有可点的下一步入口（无断头路）、是否有看不懂的术语（店主视角）、记录步数与绕路；design_questions / design_conclusion 必含该维度。
- 把设计/体验质疑写入 report.agent.json 的 design_questions（每项含 title/why/steps/repro）。
- 在 report.agent.json 的 design_conclusion 给出结论（verdict / complexity / reason）。

你在仓库根目录的终端里，可以用 Bash 运行下面的工具来观察界面和执行动作（每次只做一个动作）：

1) 观察当前界面（每次行动前先做）：
   $toolCommand observe
   它会打印当前界面的语义树摘要，并给出一张截图文件的绝对路径——用 Read 工具查看该 PNG 截图；
   若输出「截图：不可用」则本步没有有效 PNG，不要读取提示路径，只依据语义树判断，并可重跑 observe 重试。

2) 执行一个动作（用 act，每 act 一次计 1 步）：
   $toolCommand act tap --node <语义节点 id> --thought "<你的简短思考>"
   $toolCommand act tap --x <数> --y <数> --thought "..."
   $toolCommand act input --node <语义节点 id> --text "<文字>" [--submit] --thought "..."
   $toolCommand act scroll --direction up|down --distance <像素> [--node <id>] --thought "..."
   $toolCommand act back --thought "..."
   $toolCommand act wait --seconds <数> --thought "..."
   $toolCommand act done --summary "<一句话结论：是否完成目标，以及这条流程的设计是否合理、是否复杂>" --thought "..."

规则：
- 先 observe 读语义树和截图，再自己决定下一步——没有固定步骤，不要背脚本；可以尝试新场景和边界，并评价这条流程的设计是否合理、是否复杂。
- 每 act 一次计 1 步，预算：max_steps=$maxSteps，max_minutes=$maxMinutes。工具提示预算用尽时立即停止。
- 只能通过上面的工具操作 App；不要修改仓库里的文件，不要执行 git 命令。
- 走查结束后用 Write 工具把最终报告写到 $outputDir/report.agent.json，必须是 JSON 对象：
  {"summary":"一句话结论",
   "suggested_paths":[{"title":"","why":"","steps":"","repro":""}],
   "obsolete_cases":[{"title":"","why":"","steps":"","repro":""}],
   "gaps":[{"title":"","why":"","steps":"","repro":""}],
   "design_questions":[{"title":"","why":"","steps":"","repro":""}],
   "design_conclusion":{"verdict":"reasonable|questionable|unreasonable|not_evaluated","complexity":"simple|acceptable|complex|not_evaluated","reason":"一句话"}}
  - suggested_paths：建议固化的路径；obsolete_cases：过期应删的用例；gaps：应修的缺口。
  - design_questions：设计/体验质疑——对流程设计或体验的质疑，每项必须含 title/why/steps/repro 四个字符串；没有发现就给空数组。
  - design_conclusion：设计/体验结论——verdict 取 reasonable|questionable|unreasonable|not_evaluated，complexity 取 simple|acceptable|complex|not_evaluated，reason 一句话；无法判断时填 not_evaluated。
  - 每项必须含 title/why/steps/repro 四个字符串；没有发现就给空数组。
  - report.agent.json 是必须产物。写完即结束本次走查。
''';
}
