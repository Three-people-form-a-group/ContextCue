import { StyleConstants } from '../common/StyleConstants';
import { UiMode } from '../common/UiMode';
import { Theme } from '../common/Theme';

/**
 * 课程表 JSON 导入教程。
 *
 * 默认只显示最短示例；字段说明、作息、导入行为、常见错误都折叠起来，
 * 避免一打开就是一大段文字。需要时再展开。
 */
@Component
export struct TimetableImportGuide {
  onUseSample: () => void = () => {};
  onClose: () => void = () => {};
  @StorageLink('uiMode') uiMode: string = UiMode.JOURNAL;
  @State showFull: boolean = false;
  @State showFields: boolean = false;
  @State showSchedule: boolean = false;
  @State showAfter: boolean = false;
  @State showErrors: boolean = false;

  private minimalExample(): string {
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

  private fullExample(): string {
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
        .width(108)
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

  private isExpanded(kind: string): boolean {
    if (kind === 'fields') {
      return this.showFields;
    }
    if (kind === 'schedule') {
      return this.showSchedule;
    }
    if (kind === 'after') {
      return this.showAfter;
    }
    return this.showErrors;
  }

  private toggle(kind: string): void {
    if (kind === 'fields') {
      this.showFields = !this.showFields;
    } else if (kind === 'schedule') {
      this.showSchedule = !this.showSchedule;
    } else if (kind === 'after') {
      this.showAfter = !this.showAfter;
    } else {
      this.showErrors = !this.showErrors;
    }
  }

  /** 折叠标题直接读 this，展开状态不会因为 @Builder 按值传参而停在旧文案 */
  @Builder
  ToggleRow(label: string, kind: string) {
    Row() {
      Text(label)
        .fontSize(13)
        .fontWeight(900)
        .fontColor(Theme.text(this.uiMode))
      Blank()
      Text(this.isExpanded(kind) ? '收起 ›' : '展开 ›')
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
          Text('导入教程')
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
            this.Body('整份课表是一个 JSON 对象。最少只需要学期、锚点日期和课程；下面是最短示例。')

            Row({ space: 8 }) {
              Text('最小示例')
                .fontSize(11)
                .fontWeight(900)
                .fontColor(Theme.text(this.uiMode))
                .layoutWeight(1)
              Text(this.showFull ? '收起完整示例' : '看完整示例')
                .fontSize(11)
                .fontWeight(FontWeight.Bold)
                .fontColor(Theme.accent(this.uiMode))
                .decoration({ type: TextDecorationType.Underline })
                .height(32)
                .padding({ left: 4, right: 4 })
                .textAlign(TextAlign.Center)
                .onClick(() => {
                  this.showFull = !this.showFull;
                })
            }
            .width('100%')
            .margin({ top: 10, bottom: 6 })
            .alignItems(VerticalAlign.Center)

            this.CodeBlock(this.showFull ? this.fullExample() : this.minimalExample())

            this.ToggleRow('字段说明', 'fields')
            if (this.showFields) {
              this.FieldRow('semesterName', '学期名称，字符串，必填')
              this.FieldRow('anchorDate', '锚点日期，YYYY-MM-DD，必填')
              this.FieldRow('anchorWeek', '这个日期是第几周，整数，必填')
              this.FieldRow('courses', '课程数组，至少一门，必填')
              this.FieldRow('name', '课程名，必填')
              this.FieldRow('dayOfWeek', '1 = 周一 … 7 = 周日')
              this.FieldRow('startTime / endTime', 'HH:mm，结束必须晚于开始')
              this.FieldRow('weeks', '周次数组，例如 [1,2,3,4]；从 1 开始')
              this.FieldRow('teacher / location', '选填；教室会拼进提醒内容')
            }

            this.ToggleRow('作息字段（可选）', 'schedule')
            if (this.showSchedule) {
              this.Body('不传 schedule 就沿用上一次导入的作息；传了 firstStart、duration、breakMinutes 三项必须有。导入后也可以在课表页的「作息」里继续调。')
              this.FieldRow('firstStart', '第一节开始时间，HH:mm')
              this.FieldRow('duration', '每节时长（分钟），1–720')
              this.FieldRow('breakMinutes', '课间（分钟），0–240')
              this.FieldRow('lunchStart / lunchEnd', '午休窗口，可省略')
              this.FieldRow('dinnerStart / dinnerEnd', '晚餐窗口，可省略')
            }

            this.ToggleRow('导入后会怎样', 'after')
            if (this.showAfter) {
              this.Body('· 替换整张课表；旧课表生成的未来上课提醒会清理，已触发/已完成的保留。\n' +
                '· 生成本周和下周的提醒；课程时间就是提醒时间。\n' +
                '· 作息只决定课表的行；勾选「同时按新作息重排课程时间」才会改课程的真实时间。')
            }

            this.ToggleRow('常见错误', 'errors')
            if (this.showErrors) {
              this.Body('· JSON 引号、逗号不合法：先在编辑器里检查语法。\n' +
                '· dayOfWeek 不在 1–7、时间不是 HH:mm、weeks 为空。\n' +
                '· 每节时长超出 1–720、课间超出 0–240。\n' +
                '· 教务系统导出的是表格/CSV：需要先转成上面的 JSON 结构。')
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ top: 4, bottom: 12 })
        }
        .scrollBar(BarState.Off)
        .layoutWeight(1)
        .width('100%')

        Row({ space: 12 }) {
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
      .height('78%')
      .padding(StyleConstants.SPACE_LG)
      .backgroundColor(Theme.surface(this.uiMode))
      .borderRadius({ topLeft: 0, topRight: StyleConstants.RADIUS_LG, bottomLeft: 0, bottomRight: 0 })
    }
    .width('100%')
    .height('100%')
  }
}
