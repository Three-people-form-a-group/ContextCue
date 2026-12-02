import { StyleConstants } from '../common/StyleConstants';
import { UiMode } from '../common/UiMode';
import { Theme } from '../common/Theme';

/**
 * 课程表 JSON 导入教程：字段说明、完整示例、导入后的行为与常见错误。
 * 以弹层形式盖在导入弹层之上，避免再开一条导航。
 */
@Component
export struct TimetableImportGuide {
  onUseSample: () => void = () => {};
  onClose: () => void = () => {};
  @StorageLink('uiMode') uiMode: string = UiMode.JOURNAL;

  private prettyExample(): string {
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
  SectionTitle(no: string, title: string) {
    Row({ space: 8 }) {
      Text(no)
        .fontSize(11)
        .fontWeight(900)
        .fontColor(Theme.accent(this.uiMode))
      Text(title)
        .fontSize(13)
        .fontWeight(900)
        .fontColor(Theme.text(this.uiMode))
    }
    .width('100%')
    .margin({ top: 16, bottom: 6 })
    .alignItems(VerticalAlign.Center)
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
        .width(104)
      Text(desc)
        .fontSize(11)
        .lineHeight(18)
        .fontColor(Theme.sub(this.uiMode))
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ top: 5, bottom: 5 })
    .alignItems(VerticalAlign.Top)
    .border({ width: { bottom: StyleConstants.HAIRLINE_HEIGHT }, color: Theme.rule(this.uiMode) })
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
            this.Body('课程表 JSON 只接受下面这一种结构。教务系统导出的格式如果不一样，需要先整理成这个结构再粘贴。')
            this.SectionTitle('01', '顶层字段')
            this.FieldRow('semesterName', '学期名称，字符串，必填')
            this.FieldRow('anchorDate', '锚点日期，YYYY-MM-DD，必填')
            this.FieldRow('anchorWeek', '这个日期是第几周，整数，必填')
            this.FieldRow('courses', '课程数组，至少一门，必填')
            this.FieldRow('schedule', '可选。整份作息；不传就沿用上一次导入的作息')

            this.SectionTitle('02', '每门课程')
            this.FieldRow('name', '课程名，必填')
            this.FieldRow('teacher', '老师，选填')
            this.FieldRow('location', '教室，选填；会拼进提醒内容')
            this.FieldRow('dayOfWeek', '1 = 周一 … 7 = 周日')
            this.FieldRow('startTime / endTime', 'HH:mm，结束必须晚于开始')
            this.FieldRow('weeks', '周次数组，例如 [1,2,3,4]；周次从 1 开始')

            this.SectionTitle('03', '作息（可选）')
            this.Body('如果传了 schedule，firstStart、duration、breakMinutes 三个字段必须有；午休和晚餐可省略。导入后也可以在课程表页的「作息」里继续调。')
            this.FieldRow('firstStart', '第一节开始时间，HH:mm')
            this.FieldRow('duration', '每节时长（分钟），1–720')
            this.FieldRow('breakMinutes', '课间（分钟），0–240')
            this.FieldRow('lunchStart / lunchEnd', '午休窗口，可省略')
            this.FieldRow('dinnerStart / dinnerEnd', '晚餐窗口，可省略')

            this.SectionTitle('04', '完整示例')
            Text(this.prettyExample())
              .fontSize(10)
              .fontFamily('monospace')
              .lineHeight(16)
              .fontColor(Theme.text(this.uiMode))
              .padding(10)
              .backgroundColor(Theme.subtleBg(this.uiMode))
              .width('100%')
              .wordBreak(WordBreak.BREAK_ALL)
              .copyOption(CopyOptions.LocalDevice)

            this.SectionTitle('05', '导入后会发生什么')
            this.Body('· 导入会替换整张课表；旧课表生成的未来上课提醒会清理，已触发/已完成的保留。\n' +
              '· 会生成本周和下周的上课提醒；课程时间就是提醒时间。\n' +
              '· 作息只决定课表的行怎么画；勾选「同时按新作息重排课程时间」才会改课程的真实时间。\n' +
              '· 想改每节时长或课间，可以改 JSON 里的 schedule，或导入后在「作息」里调。')

            this.SectionTitle('06', '常见错误')
            this.Body('· JSON 引号、逗号不合法：先在编辑器里检查语法。\n' +
              '· dayOfWeek 不在 1–7、时间不是 HH:mm、weeks 为空。\n' +
              '· 每节时长超出 1–720、课间超出 0–240。\n' +
              '· 教务系统导出的是表格/CSV：需要先转成上面的 JSON 结构。')
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ top: 4, bottom: 12 })
        }
        .scrollBar(BarState.Off)
        .layoutWeight(1)
        .width('100%')

        Row({ space: 12 }) {
          Text('填入示例')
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
          Text('知道了')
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
      .height('92%')
      .padding(StyleConstants.SPACE_LG)
      .backgroundColor(Theme.surface(this.uiMode))
      .borderRadius({ topLeft: 0, topRight: StyleConstants.RADIUS_LG, bottomLeft: 0, bottomRight: 0 })
    }
    .width('100%')
    .height('100%')
  }
}
