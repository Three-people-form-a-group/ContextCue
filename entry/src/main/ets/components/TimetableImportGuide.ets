import { StyleConstants } from '../common/StyleConstants';
import { UiMode } from '../common/UiMode';
import { Theme } from '../common/Theme';

/**
 * 课程表导入教程：JSON / CSV 两种格式各自的字段、示例和获取文件步骤。
 * 入口与按钮名称按应用实际界面写，避免教程和界面不一致。
 */
@Component
export struct TimetableImportGuide {
  format: string = 'json';
  onUseSample: () => void = () => {};
  onClose: () => void = () => {};
  @StorageLink('uiMode') uiMode: string = UiMode.JOURNAL;
  @State showExampleFull: boolean = false;
  @State showFields: boolean = false;
  @State showHowTo: boolean = false;
  @State showAfter: boolean = false;
  @State showErrors: boolean = false;

  private isCsvLike(): boolean {
    return this.format === 'csv' || this.format === 'table';
  }

  private formatLabel(): string {
    if (this.format === 'table') {
      return '粘贴表格';
    }
    return this.format === 'json' ? 'JSON 文件' : 'CSV 文件';
  }

  private minimalJson(): string {
    return `{
  "semesterName": "2026 秋季",
  "anchorDate": "2026-09-07",
  "anchorWeek": 1,
  "courses": [{
    "name": "高等数学",
    "dayOfWeek": 1,
    "startTime": "08:00",
    "endTime": "09:40",
    "weeks": [1, 2, 3, 4, 5, 6, 7, 8]
  }]
}`;
  }

  private fullJson(): string {
    return `{
  "semesterName": "2026-2027 学年第一学期",
  "anchorDate": "2026-09-07",
  "anchorWeek": 1,
  "schedule": {
    "firstStart": "08:00",
    "duration": 45,
    "breakMinutes": 10,
    "lunchStart": "12:00",
    "lunchEnd": "14:00"
  },
  "courses": [
    {
      "name": "高等数学",
      "teacher": "张老师",
      "location": "教三-401",
      "dayOfWeek": 1,
      "startTime": "08:00",
      "endTime": "09:40",
      "weeks": [1, 2, 3, 4, 5, 6, 7, 8]
    }
  ]
}`;
  }

  private csvExample(): string {
    return `课程名称,星期,开始时间,结束时间,周次,教室,老师
高等数学,周一,08:00,09:40,1-8周,教三-401,张老师
大学英语,周三,10:00,11:40,1-16单周,外语楼-203,李老师`;
  }

  @Builder
  Body(text: string) {
    Text(text)
      .fontSize(11)
      .lineHeight(18)
      .fontColor(Theme.sub(this.uiMode))
      .width('100%')
  }

  @Builder
  FieldRow(name: string, desc: string) {
    Row({ space: 10 }) {
      Text(name)
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor(Theme.text(this.uiMode))
        .width(112)
      Text(desc)
        .fontSize(11)
        .lineHeight(18)
        .fontColor(Theme.sub(this.uiMode))
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ top: 4, bottom: 4 })
    .alignItems(VerticalAlign.Top)
    .border({ width: { bottom: StyleConstants.HAIRLINE_HEIGHT }, color: Theme.rule(this.uiMode) })
  }

  private toggle(kind: string): void {
    if (kind === 'fields') {
      this.showFields = !this.showFields;
    } else if (kind === 'howto') {
      this.showHowTo = !this.showHowTo;
    } else if (kind === 'after') {
      this.showAfter = !this.showAfter;
    } else {
      this.showErrors = !this.showErrors;
    }
  }

  @Builder
  ToggleRow(label: string, kind: string) {
    Row() {
      Text(label)
        .fontSize(13)
        .fontWeight(900)
        .fontColor(Theme.text(this.uiMode))
      Blank()
      // 直接在 builder 内读 @State：通过方法间接读在某些 ArkUI 版本上不会登记依赖，
      // 会出现“点了展开但文字/内容不变”的假死状态
      Text((kind === 'fields' ? this.showFields
        : kind === 'howto' ? this.showHowTo
        : kind === 'after' ? this.showAfter
        : this.showErrors) ? '收起 ›' : '展开 ›')
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor(Theme.accent(this.uiMode))
    }
    .width('100%')
    .height(44)
    .alignItems(VerticalAlign.Center)
    .border({ width: { bottom: StyleConstants.HAIRLINE_HEIGHT }, color: Theme.rule(this.uiMode) })
    .onClick(() => {
      this.toggle(kind);
    })
  }

  @Builder
  CodeBlock(text: string) {
    Text(text)
      .fontSize(10)
      .fontFamily('monospace')
      .lineHeight(16)
      .fontColor(Theme.text(this.uiMode))
      .padding(10)
      .backgroundColor(Theme.subtleBg(this.uiMode))
      .width('100%')
      .wordBreak(WordBreak.BREAK_ALL)
      .copyOption(CopyOptions.LocalDevice)
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.archive_ink'))
        .opacity(0.5)
        .onClick(() => {
          this.onClose();
        })

      Column() {
        Row() {
          Text(this.format === 'table' ? '粘贴表格教程'
            : (this.format === 'csv' ? 'CSV 导入教程' : 'JSON 导入教程'))
            .fontSize(15)
            .fontWeight(900)
            .fontColor(Theme.text(this.uiMode))
          Blank()
          Text('×')
            .fontSize(22)
            .fontWeight(900)
            .fontColor(Theme.text(this.uiMode))
            .width(StyleConstants.TOUCH_TARGET_MIN)
            .height(StyleConstants.TOUCH_TARGET_MIN)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.onClose();
            })
        }
        .width('100%')
        .height(48)
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column() {
            this.Body('入口：底部「日程」→ 顶部切到「课表」→ 右上角「导入」→ 选择「' +
              this.formatLabel() + '」。')

            if (this.isCsvLike()) {
              if (this.format === 'table') {
                this.Body('在电脑的 Excel / WPS，或教务网页的课表表格里，从表头开始选中整张表，复制；' +
                  '回到应用按上面的入口进入「粘贴表格」，长按输入框粘贴，再点「解析表格」。\n' +
                  '表格需要一行一门课，并且包含表头。')
              } else {
                this.Body('第一种：直接用教务导出的表格。\n' +
                  '在电脑的 Excel / WPS 里打开教务导出的课程表（.xls / .xlsx 都可以先打开），整理成“一行一门课”，' +
                  '然后「文件 → 另存为 → CSV UTF-8（逗号分隔）」。把文件发到手机，再按上面的入口导入。\n' +
                  '如果只有「CSV（逗号分隔）」也可以，应用会尝试按 GBK/UTF-8 读取。')
              }
              this.Body('没有现成文件时，也可以按下面的列名自己整理。')
              Text('示例 CSV（长按下面这段可复制）')
                .fontSize(11)
                .fontWeight(900)
                .fontColor(Theme.text(this.uiMode))
                .width('100%')
                .margin({ top: 10, bottom: 6 })
              this.CodeBlock(this.csvExample())
            } else {
              this.Body('本应用不直接登录教务系统。JSON 文件需要按下面结构整理；可以先点底部的「填入示例并预览」，再按同样的结构改成自己的课程。')
              Row({ space: 8 }) {
                Text(this.showExampleFull ? '完整示例' : '最小示例')
                  .fontSize(11)
                  .fontWeight(900)
                  .fontColor(Theme.text(this.uiMode))
                  .layoutWeight(1)
                Text(this.showExampleFull ? '收起完整示例' : '看完整示例')
                  .fontSize(11)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Theme.accent(this.uiMode))
                  .decoration({ type: TextDecorationType.Underline })
                  .height(32)
                  .padding({ left: 4, right: 4 })
                  .textAlign(TextAlign.Center)
                  .onClick(() => {
                    this.showExampleFull = !this.showExampleFull;
                  })
              }
              .width('100%')
              .margin({ top: 10, bottom: 6 })
              .alignItems(VerticalAlign.Center)
              // 不把状态算好的文本传给 @Builder：按值传参在状态变化时不会刷新。
              // 直接写在 build 里，切换“完整示例”才会真的换内容。
              Text(this.showExampleFull ? this.fullJson() : this.minimalJson())
                .fontSize(10)
                .fontFamily('monospace')
                .lineHeight(16)
                .fontColor(Theme.text(this.uiMode))
                .padding(10)
                .backgroundColor(Theme.subtleBg(this.uiMode))
                .width('100%')
                .wordBreak(WordBreak.BREAK_ALL)
                .copyOption(CopyOptions.LocalDevice)
            }

            this.ToggleRow(this.isCsvLike() ? '列名与格式' : '字段说明', 'fields')
            if (this.showFields) {
              if (this.isCsvLike()) {
                this.FieldRow('课程名称', '必填。表头也可以叫 课程名 / 课程 / 名称')
                this.FieldRow('星期', '必填。1–7 或 周一…周日 / 星期一…星期日')
                this.FieldRow('开始时间 / 结束时间', 'HH:mm，例如 08:00；与节次列二选一')
                this.FieldRow('开始节次 / 结束节次', '第几节，例如 3 / 4；用课表页「作息」换算成时间')
                this.FieldRow('周次', '必填。1-16、1,3,5、1-16单周、1-4周,6-16周(双) 都支持')
                this.FieldRow('教室 / 老师', '选填。表头叫 上课地点 / 教室名称 / 地点、上课教师 / 教师 / 老师')
                this.FieldRow('表头识别不了', '导入页会显示列映射，手动把每一列指到对应字段')
              } else {
                this.FieldRow('semesterName', '学期名称，字符串，必填')
                this.FieldRow('anchorDate', '锚点日期，YYYY-MM-DD，必填')
                this.FieldRow('anchorWeek', '这个日期是第几周，整数，必填')
                this.FieldRow('courses', '课程数组，至少一门，必填')
                this.FieldRow('name', '课程名，必填')
                this.FieldRow('dayOfWeek', '1 = 周一 … 7 = 周日')
                this.FieldRow('startTime / endTime', 'HH:mm，结束必须晚于开始')
                this.FieldRow('weeks', '周次数组，例如 [1,2,3,4]；从 1 开始')
                this.FieldRow('teacher / location', '选填；教室会拼进提醒内容')
                this.FieldRow('schedule', '可选；firstStart、duration、breakMinutes')
              }
            }

            this.ToggleRow('导入后会怎样', 'after')
            if (this.showAfter) {
              this.Body('· 导入前会先预览；确认后才会替换当前课程表。\n' +
                '· 旧课表生成的未来上课提醒会清理，已触发/已完成的保留。\n' +
                '· 会生成本周和下周的提醒；课程时间就是提醒时间。\n' +
                '· 导入后可以在课表里点课程修改/删除，也可以用右上角「作息」调整节次。' +
                (this.isCsvLike()
                  ? '\n· ' + (this.format === 'table' ? '粘贴的表格' : 'CSV') +
                    '没有学期和当前周，导入页会让你填一个“本周第几周”。\n' +
                    '· 如果表格是“开始节次/结束节次”，应用会用课表页右上角「作息」的时间换算；先设好作息再导入更准确。'
                  : ''))
            }

            this.ToggleRow('常见错误', 'errors')
            if (this.showErrors) {
              this.Body(this.isCsvLike()
                ? '· 表头没对上：用导入页的列映射手动指定。\n' +
                  '· 星期不是 1–7/周一…周日，或时间不是 HH:mm。\n' +
                  '· 合并单元格、多个 sheet、两行表头：先在 Excel 里整理成一行一门课。\n' +
                  '· 周次为空或格式不正确。\n' +
                  '· 中文乱码：优先另存为 CSV UTF-8。'
                : '· JSON 引号、逗号不合法。\n' +
                  '· dayOfWeek 不在 1–7、时间不是 HH:mm、weeks 为空。\n' +
                  '· 每节时长超出 1–720、课间超出 0–240。')
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ top: 4, bottom: 12 })
        }
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .layoutWeight(1)
        .width('100%')

        Row({ space: 12 }) {
          if (this.format === 'json') {
            Text('填入示例并预览')
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.ink(this.uiMode))
              .height(StyleConstants.TOUCH_TARGET_MIN)
              .padding({ left: 10, right: 10 })
              .textAlign(TextAlign.Center)
              .border({ width: 1, color: Theme.rule(this.uiMode) })
              .borderRadius({ topLeft: 0, topRight: 8, bottomLeft: 0, bottomRight: 8 })
              .onClick(() => {
                this.onUseSample();
              })
          }
          Blank()
          Text('关闭')
            .fontSize(13)
            .fontWeight(900)
            .fontColor(Theme.accent(this.uiMode))
            .height(StyleConstants.TOUCH_TARGET_MIN)
            .padding({ left: 12, right: 12 })
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.onClose();
            })
        }
        .width('100%')
        .padding({ top: 8 })
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .height('80%')
      .padding(StyleConstants.SPACE_LG)
      .backgroundColor(Theme.surface(this.uiMode))
      .borderRadius({ topLeft: 0, topRight: StyleConstants.RADIUS_LG, bottomLeft: 0, bottomRight: 0 })
    }
    .width('100%')
    .height('100%')
  }
}
