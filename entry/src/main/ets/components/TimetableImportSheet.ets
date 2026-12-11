import { picker, fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { StyleConstants } from '../common/StyleConstants';
import { UiMode } from '../common/UiMode';
import { Theme } from '../common/Theme';
import { ScheduleModel } from '../common/ScheduleModel';
import { PeriodRow } from '../common/TimetableCourse';
import { getAppServices } from '../app/AppServiceRegistry';
import { parseTimetableData, TimetableDataParseResult } from '../timetable/parse/TimetableDataParser';
import { CourseDraft, TimetableDraft } from '../timetable/model/TimetableTypes';
import {
  autoDetectColumns,
  buildCsvCourses,
  detectHeaderRow,
  parseCsv,
  CsvColumnMap,
  CsvCourseParseResult
} from '../timetable/parse/CsvTimetableParser';
import { TimetableImportGuide } from './TimetableImportGuide';

/**
 * 课程表导入：先选格式（JSON / CSV），再选文件，按格式给出教程与预览。
 *
 * JSON：文件或粘贴文本，结构固定。
 * CSV：从 Excel/WPS 另存为 CSV；自动识别表头，识别不到时手动列映射。
 * 只有解析出有效课程后「确认导入」才可用；覆盖确认由课程表页负责。
 */
@Component
export struct TimetableImportSheet {
  onApply: (draft: TimetableDraft) => void = () => {};
  onClose: () => void = () => {};
  /** 去课表页打开作息设置；设置完需要重新进入导入 */
  onEditSchedule: () => void = () => {};

  /** '' 选择格式；json 文件；paste 粘贴 JSON；csv 文件；table 粘贴表格 */
  @State mode: string = '';
  @State text: string = '';
  @State tableText: string = '';
  @State draft: TimetableDraft | undefined = undefined;
  @State issuesText: string = '';
  @State busy: boolean = false;
  @State fileName: string = '';
  @State showGuide: boolean = false;
  @State guideFormat: string = 'json';

  // CSV 状态
  @State csvHeaders: string[] = [];
  @State csvRows: string[][] = [];
  /** 数据从文件第几行开始，用于错误提示里的行号 */
  @State csvDataStartRow: number = 2;
  @State mapName: number = -1;
  @State mapDay: number = -1;
  @State mapStart: number = -1;
  @State mapEnd: number = -1;
  @State mapStartPeriod: number = -1;
  @State mapEndPeriod: number = -1;
  @State mapWeeks: number = -1;
  @State mapTeacher: number = -1;
  @State mapLocation: number = -1;
  /** 用课表页当前作息把“第几节”换算成时间 */
  private periodModel: ScheduleModel = ScheduleModel.regular();
  @State hasStoredSchedule: boolean = false;
  /** 没有已保存作息时，必须让用户确认默认作息，不能悄悄用 */
  @State periodConfirmed: boolean = false;
  @State showMapping: boolean = false;
  @State semesterName: string = '我的课程表';
  /** CSV 没有当前周信息，必须让用户明确填一次 */
  @State anchorWeekText: string = '';

  @StorageLink('uiMode') uiMode: string = UiMode.JOURNAL;

  private todayIso(): string {
    const d: Date = new Date();
    const m: string = d.getMonth() + 1 < 10 ? `0${d.getMonth() + 1}` : `${d.getMonth() + 1}`;
    const day: string = d.getDate() < 10 ? `0${d.getDate()}` : `${d.getDate()}`;
    return `${d.getFullYear()}-${m}-${day}`;
  }

  /** 示例数据按"今天 = 第 1 周"生成，保证导入后能生成本周/下周的提醒 */
  private sampleJson(): string {
    return `{"semesterName":"2026-2027 学年第一学期","anchorDate":"${this.todayIso()}","anchorWeek":1,` +
      `"schedule":{"firstStart":"08:00","duration":45,"breakMinutes":10,` +
      `"lunchStart":"12:00","lunchEnd":"14:00","dinnerStart":"17:30","dinnerEnd":"18:30"},` +
      `"courses":[` +
      `{"name":"高等数学","teacher":"张老师","location":"教三-401","dayOfWeek":1,"startTime":"08:00","endTime":"09:40","weeks":[1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16]},` +
      `{"name":"大学英语","location":"外语楼-203","dayOfWeek":1,"startTime":"10:00","endTime":"11:40","weeks":[1,2,3,4,5,6,7,8]},` +
      `{"name":"数据结构","teacher":"王老师","location":"计算机楼-305","dayOfWeek":3,"startTime":"14:00","endTime":"15:40","weeks":[1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16]},` +
      `{"name":"人工智能导论","dayOfWeek":5,"startTime":"15:00","endTime":"16:40","weeks":[3,4,5,6,7,8]}` +
      `]}`;
  }

  private parse(raw: string): void {
    const result: TimetableDataParseResult = parseTimetableData(raw);
    if (result.value !== undefined && result.issues.length === 0) {
      this.draft = result.value;
      this.issuesText = '';
      return;
    }
    this.draft = undefined;
    const messages: string[] = [];
    for (let i = 0; i < result.issues.length && i < 3; i++) {
      messages.push(result.issues[i].message);
    }
    this.issuesText = messages.length === 0 ? '解析失败，请检查 JSON 格式' : messages.join('；');
  }

  private draftCourses(): CourseDraft[] {
    return this.draft === undefined ? [] : this.draft.courses;
  }

  private fileNameOf(uri: string): string {
    const index: number = uri.lastIndexOf('/');
    let name: string = index >= 0 ? uri.substring(index + 1) : uri;
    try {
      name = decodeURIComponent(name);
    } catch (_) {
    }
    return name;
  }

  private async parseTable(): Promise<void> {
    if (this.busy) {
      return;
    }
    const text: string = this.tableText.trim();
    if (text === '') {
      this.issuesText = '先在上面粘贴从 Excel/教务页面复制的表格';
      return;
    }
    this.busy = true;
    this.issuesText = '';
    try {
      // 粘贴表格同样要用课表页当前作息换算节次
      await this.loadPeriodModel();
      // Excel / 网页复制出来的表格是制表符分隔，强制用 tab，避免单元格里的逗号被误判
      this.processCsv(text, '\t');
    } finally {
      this.busy = false;
    }
  }

  private async loadPeriodModel(): Promise<void> {
    try {
      const result = await getAppServices().timetableService.getTimetable();
      if (result.success && result.data !== undefined) {
        const model: ScheduleModel | undefined = ScheduleModel.fromStored(result.data.schedule);
        if (model !== undefined) {
          this.periodModel = model;
          this.hasStoredSchedule = true;
          return;
        }
      }
    } catch (_) {
    }
    this.periodModel = ScheduleModel.regular();
    this.hasStoredSchedule = false;
  }

  private async pickFile(format: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.issuesText = '';
    try {
      const documentPicker = new picker.DocumentViewPicker(getContext(this));
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = [format === 'csv' ? '.csv' : '.json'];
      const uris: string[] = await documentPicker.select(options);
      if (uris.length === 0) {
        return;
      }
      const uri: string = uris[0];
      this.fileName = this.fileNameOf(uri);
      const content: string = this.readText(uri);
      if (format === 'csv') {
        await this.loadPeriodModel();
        this.processCsv(content);
      } else {
        this.text = content;
        this.parse(content);
      }
    } catch (_) {
      this.draft = undefined;
      this.issuesText = '读取文件失败，请换一个文件或检查文件权限';
    } finally {
      this.busy = false;
    }
  }

  private readText(uri: string): string {
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const stat = fs.statSync(file.fd);
      const buffer: ArrayBuffer = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, buffer);
      const bytes: Uint8Array = new Uint8Array(buffer);
      let decoded: string = util.TextDecoder.create('utf-8').decodeToString(bytes);
      if (decoded.indexOf('�') >= 0) {
        try {
          decoded = util.TextDecoder.create('gbk').decodeToString(bytes);
        } catch (_) {
        }
        if (decoded.indexOf('�') >= 0) {
          try {
            decoded = util.TextDecoder.create('gb18030').decodeToString(bytes);
          } catch (_) {
          }
        }
      }
      if (decoded.length > 0 && decoded.charCodeAt(0) === 0xFEFF) {
        decoded = decoded.substring(1);
      }
      return decoded;
    } finally {
      fs.closeSync(file);
    }
  }

  private processCsv(content: string, forcedDelimiter?: string): void {
    const rows: string[][] = parseCsv(content, forcedDelimiter);
    if (rows.length < 2) {
      this.draft = undefined;
      this.issuesText = 'CSV 至少需要一行表头和一行课程';
      return;
    }
    const headerIndex: number = detectHeaderRow(rows);
    this.csvHeaders = rows[headerIndex];
    const data: string[][] = [];
    for (let i = headerIndex + 1; i < rows.length; i++) {
      data.push(rows[i]);
    }
    this.csvRows = data;
    this.csvDataStartRow = headerIndex + 2;
    const map: CsvColumnMap = autoDetectColumns(this.csvHeaders);
    this.mapName = map.name;
    this.mapDay = map.day;
    this.mapStart = map.start;
    this.mapEnd = map.end;
    this.mapStartPeriod = map.startPeriod;
    this.mapEndPeriod = map.endPeriod;
    this.mapWeeks = map.weeks;
    this.mapTeacher = map.teacher;
    this.mapLocation = map.location;
    this.periodConfirmed = false;
    this.showMapping = !this.allRequiredMapped();
    if (this.semesterName.trim() === '') {
      this.semesterName = '我的课程表';
    }
    this.rebuildCsvDraft();
  }

  private currentMap(): CsvColumnMap {
    return {
      name: this.mapName,
      day: this.mapDay,
      start: this.mapStart,
      end: this.mapEnd,
      startPeriod: this.mapStartPeriod,
      endPeriod: this.mapEndPeriod,
      weeks: this.mapWeeks,
      teacher: this.mapTeacher,
      location: this.mapLocation
    };
  }

  private mapValue(kind: string): number {
    if (kind === 'name') {
      return this.mapName;
    }
    if (kind === 'day') {
      return this.mapDay;
    }
    if (kind === 'start') {
      return this.mapStart;
    }
    if (kind === 'end') {
      return this.mapEnd;
    }
    if (kind === 'startPeriod') {
      return this.mapStartPeriod;
    }
    if (kind === 'endPeriod') {
      return this.mapEndPeriod;
    }
    if (kind === 'weeks') {
      return this.mapWeeks;
    }
    if (kind === 'teacher') {
      return this.mapTeacher;
    }
    return this.mapLocation;
  }

  private setMap(kind: string, index: number): void {
    if (kind === 'name') {
      this.mapName = index;
    } else if (kind === 'day') {
      this.mapDay = index;
    } else if (kind === 'start') {
      this.mapStart = index;
    } else if (kind === 'end') {
      this.mapEnd = index;
    } else if (kind === 'startPeriod') {
      this.mapStartPeriod = index;
    } else if (kind === 'endPeriod') {
      this.mapEndPeriod = index;
    } else if (kind === 'weeks') {
      this.mapWeeks = index;
    } else if (kind === 'teacher') {
      this.mapTeacher = index;
    } else if (kind === 'location') {
      this.mapLocation = index;
    }
    this.rebuildCsvDraft();
  }

  private hasTimePair(): boolean {
    return this.mapStart >= 0 && this.mapEnd >= 0;
  }

  private hasPeriodPair(): boolean {
    return this.mapStartPeriod >= 0 && this.mapEndPeriod >= 0;
  }

  private allRequiredMapped(): boolean {
    return this.mapName >= 0 && this.mapDay >= 0 && this.mapWeeks >= 0 &&
      (this.hasTimePair() || this.hasPeriodPair());
  }

  private rebuildCsvDraft(): void {
    if (this.csvHeaders.length === 0) {
      return;
    }
    if (!this.allRequiredMapped()) {
      this.draft = undefined;
      this.issuesText = '表头没有全部识别：需要课程名、星期、周次，以及开始/结束时间或开始/结束节次';
      return;
    }
    if (!this.hasTimePair() && this.hasPeriodPair() && !this.hasStoredSchedule && !this.periodConfirmed) {
      this.draft = undefined;
      this.issuesText = '请先确认节次时间，或点“去设置作息”';
      return;
    }
    const parsed: CsvCourseParseResult = buildCsvCourses(this.csvRows, this.currentMap(),
      this.csvDataStartRow, this.periodModel);
    if (parsed.issues.length > 0) {
      const messages: string[] = [];
      for (let i = 0; i < parsed.issues.length && i < 3; i++) {
        messages.push(`第 ${parsed.issues[i].row} 行：${parsed.issues[i].message}`);
      }
      this.draft = undefined;
      this.issuesText = messages.join('；');
      return;
    }
    const week: number = Number.parseInt(this.anchorWeekText, 10);
    if (!Number.isFinite(week) || week < 1 || week > 30) {
      this.draft = undefined;
      this.issuesText = '本周第几周需要填 1–30';
      return;
    }
    if (parsed.courses.length === 0) {
      this.draft = undefined;
      this.issuesText = '没有识别到可用课程';
      return;
    }
    const semester: string = this.semesterName.trim() === '' ? '我的课程表' : this.semesterName.trim();
    const next: TimetableDraft = {
      semesterName: semester,
      anchorDate: this.todayIso(),
      anchorWeek: week,
      courses: parsed.courses
    };
    // 用节次导入且当前还没有作息时，把换算用的作息一起存下来，
    // 保证课表行和提醒时间一致；已有作息则沿用。
    if (!this.hasTimePair() && this.hasPeriodPair() && !this.hasStoredSchedule) {
      next.schedule = this.periodModel.toStored();
    }
    this.draft = next;
    this.issuesText = '';
  }

  private backToChoose(): void {
    this.mode = '';
    this.draft = undefined;
    this.issuesText = '';
    this.fileName = '';
    this.tableText = '';
    this.csvHeaders = [];
    this.csvRows = [];
    this.csvDataStartRow = 2;
    this.showMapping = false;
    this.periodConfirmed = false;
    this.showGuide = false;
  }

  private enterJson(): void {
    this.mode = 'json';
    this.draft = undefined;
    this.issuesText = '';
    this.fileName = '';
    this.text = '';
  }

  private enterCsv(): void {
    this.mode = 'csv';
    this.draft = undefined;
    this.issuesText = '';
    this.fileName = '';
    this.csvHeaders = [];
    this.csvRows = [];
    this.csvDataStartRow = 2;
    this.showMapping = false;
    this.periodConfirmed = false;
  }

  private enterTable(): void {
    this.mode = 'table';
    this.draft = undefined;
    this.issuesText = '';
    this.fileName = '';
    this.tableText = '';
    this.csvHeaders = [];
    this.csvRows = [];
    this.csvDataStartRow = 2;
    this.showMapping = false;
    this.periodConfirmed = false;
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.archive_ink'))
        .opacity(0.35)
        .onClick(() => {
          this.onClose();
        })

      Column() {
        Row() {
          Text(this.mode === '' ? '取消' : '返回')
            .fontSize(14)
            .fontColor(Theme.sub(this.uiMode))
            .height(StyleConstants.TOUCH_TARGET_MIN)
            .padding({ left: 8, right: 8 })
            .textAlign(TextAlign.Center)
            .onClick(() => {
              if (this.mode === '') {
                this.onClose();
              } else {
                this.backToChoose();
              }
            })
          Blank()
          Text('导入课程表')
            .fontSize(15)
            .fontWeight(900)
            .fontColor(Theme.text(this.uiMode))
          Blank()
          Text('确认导入')
            .fontSize(14)
            .fontWeight(900)
            .fontColor(this.draft === undefined ? Theme.sub(this.uiMode) : Theme.accent(this.uiMode))
            .opacity(this.draft === undefined ? 0.4 : 1)
            .height(StyleConstants.TOUCH_TARGET_MIN)
            .padding({ left: 8, right: 8 })
            .textAlign(TextAlign.Center)
            .onClick(() => {
              if (this.draft !== undefined) {
                this.onApply(this.draft);
              }
            })
        }
        .width('100%')
        .height(48)
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column({ space: 10 }) {
            if (this.mode === '') {
              this.ChooseBlock()
            } else if (this.mode === 'csv' || this.mode === 'table') {
              this.CsvBlock()
            } else {
              this.JsonBlock()
            }
            if (this.issuesText !== '') {
              Text(this.issuesText)
                .fontSize(11)
                .fontWeight(FontWeight.Bold)
                .fontColor(Theme.alert(this.uiMode))
                .width('100%')
                .maxLines(4)
            }
            if (this.draft !== undefined) {
              this.PreviewBlock()
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ top: 10, bottom: 12 })
        }
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .layoutWeight(1)
        .width('100%')
      }
      .width('100%')
      .height(this.mode === '' ? '60%' : '88%')
      .padding(StyleConstants.SPACE_LG)
      .backgroundColor(Theme.surface(this.uiMode))
      .borderRadius({ topLeft: 0, topRight: StyleConstants.RADIUS_LG, bottomLeft: 0, bottomRight: 0 })

      if (this.showGuide) {
        TimetableImportGuide({
          format: this.guideFormat,
          onUseSample: () => {
            this.mode = 'paste';
            this.text = this.sampleJson();
            this.fileName = '';
            this.showGuide = false;
            this.parse(this.text);
          },
          onClose: () => {
            this.showGuide = false;
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  ChooseBlock() {
    Text('选择导入格式')
      .fontSize(20)
      .fontWeight(900)
      .fontColor(Theme.text(this.uiMode))
      .width('100%')

    Column({ space: 6 }) {
      Row() {
        Text('JSON 文件')
          .fontSize(16)
          .fontWeight(900)
          .fontColor(Theme.text(this.uiMode))
        Blank()
        Text('选择 ›')
          .fontSize(12)
          .fontWeight(900)
          .fontColor(Theme.accent(this.uiMode))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      Text('结构固定；适合从示例整理或同学分享的文件。')
        .fontSize(11)
        .fontColor(Theme.sub(this.uiMode))
        .width('100%')
    }
    .width('100%')
    .padding(14)
    .border({ width: 1, color: Theme.rule(this.uiMode) })
    .borderRadius({ topLeft: 0, topRight: 12, bottomLeft: 0, bottomRight: 12 })
    .onClick(() => {
      this.enterJson();
    })

    Column({ space: 6 }) {
      Row() {
        Text('CSV 文件')
          .fontSize(16)
          .fontWeight(900)
          .fontColor(Theme.text(this.uiMode))
        Blank()
        Text('选择 ›')
          .fontSize(12)
          .fontWeight(900)
          .fontColor(Theme.accent(this.uiMode))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      Text('从 Excel / WPS 另存为 CSV；自动识别表头，识别不到可手动映射。')
        .fontSize(11)
        .fontColor(Theme.sub(this.uiMode))
        .width('100%')
    }
    .width('100%')
    .padding(14)
    .border({ width: 1, color: Theme.rule(this.uiMode) })
    .borderRadius({ topLeft: 0, topRight: 12, bottomLeft: 0, bottomRight: 12 })
    .onClick(() => {
      this.enterCsv();
    })

    Column({ space: 6 }) {
      Row() {
        Text('粘贴表格')
          .fontSize(16)
          .fontWeight(900)
          .fontColor(Theme.text(this.uiMode))
        Blank()
        Text('选择 ›')
          .fontSize(12)
          .fontWeight(900)
          .fontColor(Theme.accent(this.uiMode))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      Text('在 Excel/WPS 或教务页面复制课表，直接粘贴；不用保存文件。')
        .fontSize(11)
        .fontColor(Theme.sub(this.uiMode))
        .width('100%')
    }
    .width('100%')
    .padding(14)
    .border({ width: 1, color: Theme.rule(this.uiMode) })
    .borderRadius({ topLeft: 0, topRight: 12, bottomLeft: 0, bottomRight: 12 })
    .onClick(() => {
      this.enterTable();
    })

    Text('三种方式都会先预览；确认后才会覆盖当前课程表。')
      .fontSize(10)
      .fontColor(Theme.sub(this.uiMode))
      .width('100%')
  }

  @Builder
  JsonBlock() {
    Row({ space: 8 }) {
      Text(this.mode === 'paste'
        ? '粘贴 JSON 文本，解析后预览。'
        : '选择 .json 文件，读取后预览。')
        .fontSize(11)
        .fontColor(Theme.sub(this.uiMode))
        .layoutWeight(1)
      Text('查看 JSON 教程 ›')
        .fontSize(11)
        .fontWeight(900)
        .fontColor(Theme.accent(this.uiMode))
        .decoration({ type: TextDecorationType.Underline })
        .height(32)
        .padding({ left: 4, right: 4 })
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.guideFormat = 'json';
          this.showGuide = true;
        })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)

    Row({ space: 10 }) {
      Text(this.busy ? '读取中…' : '选择 JSON 文件')
        .fontSize(12)
        .fontWeight(900)
        .fontColor(this.busy ? Theme.sub(this.uiMode) : Theme.accent(this.uiMode))
        .height(36)
        .padding({ left: 10, right: 10 })
        .textAlign(TextAlign.Center)
        .border({ width: 1, color: Theme.rule(this.uiMode) })
        .borderRadius({ topLeft: 0, topRight: 8, bottomLeft: 0, bottomRight: 8 })
        .onClick(() => {
          if (!this.busy) {
            this.pickFile('json');
          }
        })
      Text('粘贴 JSON 文本')
        .fontSize(12)
        .fontWeight(FontWeight.Bold)
        .fontColor(Theme.ink(this.uiMode))
        .height(36)
        .padding({ left: 10, right: 10 })
        .textAlign(TextAlign.Center)
        .border({ width: 1, color: Theme.rule(this.uiMode) })
        .borderRadius({ topLeft: 0, topRight: 8, bottomLeft: 0, bottomRight: 8 })
        .onClick(() => {
          this.mode = 'paste';
          if (this.text === '') {
            this.text = this.sampleJson();
          }
        })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)

    if (this.fileName !== '') {
      Text(`已选择：${this.fileName}`)
        .fontSize(10)
        .fontColor(Theme.sub(this.uiMode))
        .maxLines(1)
        .width('100%')
    }

    if (this.mode === 'paste') {
      TextArea({ text: this.text, placeholder: '在此粘贴课程表 JSON' })
        .onChange((value: string) => {
          this.text = value;
          this.draft = undefined;
          this.issuesText = '';
        })
        .fontSize(12)
        .fontColor(Theme.text(this.uiMode))
        .backgroundColor(Theme.subtleBg(this.uiMode))
        .height(170)
        .width('100%')

      Row({ space: 10 }) {
        Text('解析 JSON')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.accent(this.uiMode))
          .height(36)
          .padding({ left: 10, right: 10 })
          .textAlign(TextAlign.Center)
          .border({ width: 1, color: Theme.rule(this.uiMode) })
          .borderRadius({ topLeft: 0, topRight: 8, bottomLeft: 0, bottomRight: 8 })
          .onClick(() => {
            this.parse(this.text);
          })
        Text('填入示例')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.ink(this.uiMode))
          .height(36)
          .padding({ left: 10, right: 10 })
          .textAlign(TextAlign.Center)
          .border({ width: 1, color: Theme.rule(this.uiMode) })
          .borderRadius({ topLeft: 0, topRight: 8, bottomLeft: 0, bottomRight: 8 })
          .onClick(() => {
            this.text = this.sampleJson();
            this.draft = undefined;
            this.issuesText = '';
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
  }

  @Builder
  CsvBlock() {
    Row({ space: 8 }) {
      Text(this.mode === 'table'
        ? '在 Excel/WPS 里选中整张课表（含表头）复制，粘贴到下面。'
        : '选择 .csv 文件；表头识别不了可以在下面手动映射。')
        .fontSize(11)
        .fontColor(Theme.sub(this.uiMode))
        .layoutWeight(1)
      Text(this.mode === 'table' ? '查看粘贴表格教程 ›' : '查看 CSV 教程 ›')
        .fontSize(11)
        .fontWeight(900)
        .fontColor(Theme.accent(this.uiMode))
        .decoration({ type: TextDecorationType.Underline })
        .height(32)
        .padding({ left: 4, right: 4 })
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.guideFormat = this.mode === 'table' ? 'table' : 'csv';
          this.showGuide = true;
        })
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)

    if (this.mode === 'table') {
      TextArea({ text: this.tableText, placeholder: '在 Excel/WPS 里选中课表复制，然后在这里粘贴' })
        .onChange((value: string) => {
          this.tableText = value;
          this.draft = undefined;
          this.issuesText = '';
          this.csvHeaders = [];
          this.csvRows = [];
        })
        .fontSize(12)
        .fontColor(Theme.text(this.uiMode))
        .backgroundColor(Theme.subtleBg(this.uiMode))
        .height(150)
        .width('100%')

      Row({ space: 10 }) {
        Text(this.busy ? '解析中…' : '解析表格')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.busy ? Theme.sub(this.uiMode) : Theme.accent(this.uiMode))
          .height(36)
          .padding({ left: 10, right: 10 })
          .textAlign(TextAlign.Center)
          .border({ width: 1, color: Theme.rule(this.uiMode) })
          .borderRadius({ topLeft: 0, topRight: 8, bottomLeft: 0, bottomRight: 8 })
          .onClick(() => {
            if (!this.busy) {
              this.parseTable();
            }
          })
        Text('清空')
          .fontSize(12)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.sub(this.uiMode))
          .height(36)
          .padding({ left: 10, right: 10 })
          .textAlign(TextAlign.Center)
          .border({ width: 1, color: Theme.rule(this.uiMode) })
          .borderRadius({ topLeft: 0, topRight: 8, bottomLeft: 0, bottomRight: 8 })
          .onClick(() => {
            this.tableText = '';
            this.csvHeaders = [];
            this.csvRows = [];
            this.draft = undefined;
            this.issuesText = '';
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    } else {
      Text(this.busy ? '读取中…' : '选择 CSV 文件')
        .fontSize(12)
        .fontWeight(900)
        .fontColor(this.busy ? Theme.sub(this.uiMode) : Theme.accent(this.uiMode))
        .height(36)
        .padding({ left: 10, right: 10 })
        .textAlign(TextAlign.Center)
        .border({ width: 1, color: Theme.rule(this.uiMode) })
        .borderRadius({ topLeft: 0, topRight: 8, bottomLeft: 0, bottomRight: 8 })
        .onClick(() => {
          if (!this.busy) {
            this.pickFile('csv');
          }
        })

      if (this.fileName !== '') {
        Text(`已选择：${this.fileName}`)
          .fontSize(10)
          .fontColor(Theme.sub(this.uiMode))
          .maxLines(1)
          .width('100%')
      }
    }

    if (this.csvHeaders.length > 0) {
      Row({ space: 8 }) {
        Text('学期名称')
          .fontSize(11)
          .fontColor(Theme.sub(this.uiMode))
          .width(62)
        TextInput({ text: this.semesterName, placeholder: '我的课程表' })
          .onChange((value: string) => {
            this.semesterName = value;
            this.rebuildCsvDraft();
          })
          .fontSize(12)
          .fontColor(Theme.text(this.uiMode))
          .backgroundColor(Color.Transparent)
          .layoutWeight(1)
          .height(38)
          .padding({ left: 0, right: 0 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .border({ width: { bottom: 1 }, color: Theme.rule(this.uiMode) })

      Row({ space: 8 }) {
        Text('本周第几周')
          .fontSize(11)
          .fontColor(Theme.sub(this.uiMode))
          .width(62)
        TextInput({ text: this.anchorWeekText, placeholder: '例如：13' })
          .type(InputType.Number)
          .onChange((value: string) => {
            this.anchorWeekText = value;
            this.rebuildCsvDraft();
          })
          .fontSize(12)
          .fontColor(Theme.text(this.uiMode))
          .backgroundColor(Color.Transparent)
          .width(64)
          .height(38)
          .padding({ left: 0, right: 0 })
        Text('按今天所在周填写；导入后也能在课表页调整')
          .fontSize(9)
          .fontColor(Theme.sub(this.uiMode))
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .border({ width: { bottom: 1 }, color: Theme.rule(this.uiMode) })

      if (this.showMapping) {
        if (!this.allRequiredMapped()) {
          Text('必填列还没对上，请手动选择：')
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.alert(this.uiMode))
            .width('100%')
        }
        this.MapRow('课程名称', 'name', false)
        this.MapRow('星期', 'day', false)
        Text('时间列和节次列二选一；教务系统常导出“开始节次/结束节次”')
          .fontSize(9)
          .fontColor(Theme.sub(this.uiMode))
          .width('100%')
        this.MapRow('开始时间', 'start', true)
        this.MapRow('结束时间', 'end', true)
        this.MapRow('开始节次', 'startPeriod', true)
        this.MapRow('结束节次', 'endPeriod', true)
        this.MapRow('周次', 'weeks', false)
        this.MapRow('教室', 'location', true)
        this.MapRow('老师', 'teacher', true)
        if (this.allRequiredMapped()) {
          Text('收起列映射 ›')
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.accent(this.uiMode))
            .height(32)
            .onClick(() => {
              this.showMapping = false;
            })
        }
      } else {
        Text('表头已自动识别；点这里调整列映射 ›')
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.accent(this.uiMode))
          .height(32)
          .onClick(() => {
            this.showMapping = true;
          })
      }

      if (!this.hasTimePair() && this.hasPeriodPair()) {
        this.PeriodTableBlock()
      }

      Text('CSV 不含作息；导入后可在课表页右上角「作息」调整节次。')
        .fontSize(9)
        .fontColor(Theme.sub(this.uiMode))
        .maxLines(2)
        .width('100%')
    }
  }

  /** 节次换算时间必须让用户看见并确认；没有已存作息时不允许直接拿默认值导入 */
  @Builder
  PeriodTableBlock() {
    Text(this.hasStoredSchedule ? '节次时间（按当前作息换算）' : '节次时间（尚无作息，下面是默认值）')
      .fontSize(11)
      .fontWeight(900)
      .fontColor(this.hasStoredSchedule ? Theme.text(this.uiMode) : Theme.alert(this.uiMode))
      .width('100%')
      .margin({ top: 6 })

    Column() {
      ForEach(this.periodModel.periods(), (p: PeriodRow) => {
        Row() {
          Text(`第 ${p.index} 节`)
            .fontSize(10)
            .fontColor(Theme.sub(this.uiMode))
          Blank()
          Text(`${p.start}–${p.end}`)
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.text(this.uiMode))
        }
        .width('100%')
        .height(24)
        .alignItems(VerticalAlign.Center)
      }, (p: PeriodRow) => `period-${p.index}-${p.start}-${p.end}`)
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
    .backgroundColor(Theme.subtleBg(this.uiMode))

    if (!this.hasStoredSchedule) {
      Row({ space: 8 }) {
        Checkbox({ name: 'periodConfirm' })
          .select(this.periodConfirmed)
          .onChange((value: boolean) => {
            this.periodConfirmed = value;
            this.rebuildCsvDraft();
          })
        Text('使用这份默认作息导入')
          .fontSize(11)
          .fontColor(Theme.text(this.uiMode))
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text('如果这不是你们学校的作息，请点“去设置作息”；不要按默认时间硬导。')
        .fontSize(9)
        .fontColor(Theme.sub(this.uiMode))
        .maxLines(3)
        .width('100%')
    }

    Text('去设置作息 ›')
      .fontSize(11)
      .fontWeight(FontWeight.Bold)
      .fontColor(Theme.accent(this.uiMode))
      .height(32)
      .onClick(() => {
        this.onEditSchedule();
      })
  }

  @Builder
  MapRow(label: string, kind: string, optional: boolean) {
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        Text(label)
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.text(this.uiMode))
        Blank()
        Text(optional ? '选填' : '必填')
          .fontSize(9)
          .fontColor(optional ? Theme.sub(this.uiMode) : Theme.alert(this.uiMode))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Row({ space: 6 }) {
          if (optional) {
            this.MapChip('不导入', kind, -1)
          }
          ForEach(this.csvHeaders, (header: string, index: number) => {
            this.MapChip(header, kind, index)
          }, (header: string, index: number) => `${kind}-${index}-${header}`)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .width('100%')
      .height(32)
    }
    .width('100%')
    .padding({ top: 4, bottom: 4 })
  }

  @Builder
  MapChip(label: string, kind: string, index: number) {
    Text(label)
      .fontSize(10)
      .fontWeight(this.mapValue(kind) === index ? 900 : FontWeight.Regular)
      .fontColor(this.mapValue(kind) === index ? $r('app.color.archive_paper') : Theme.text(this.uiMode))
      .height(28)
      .padding({ left: 8, right: 8 })
      .textAlign(TextAlign.Center)
      .backgroundColor(this.mapValue(kind) === index ? $r('app.color.archive_ink') : Color.Transparent)
      .border({ width: this.mapValue(kind) === index ? 0 : 1, color: Theme.rule(this.uiMode) })
      .borderRadius({ topLeft: 0, topRight: 6, bottomLeft: 0, bottomRight: 6 })
      .onClick(() => {
        this.setMap(kind, index);
      })
  }

  @Builder
  PreviewBlock() {
    Column({ space: 6 }) {
      Text(`识别到 ${this.draftCourses().length} 门课 · ${this.draft === undefined ? '' : this.draft.semesterName}`)
        .fontSize(12)
        .fontWeight(900)
        .fontColor(Theme.text(this.uiMode))
      Text('导入后可在课表里点课程修改或删除')
        .fontSize(9)
        .fontColor(Theme.sub(this.uiMode))
      ForEach(this.draftCourses(), (c: CourseDraft) => {
        Row({ space: 8 }) {
          Text(`周${c.dayOfWeek}`)
            .fontSize(10)
            .fontColor(Theme.sub(this.uiMode))
            .width(24)
          Text(`${c.startTime}-${c.endTime}`)
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.text(this.uiMode))
            .width(84)
          Text(c.name)
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.text(this.uiMode))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }, (c: CourseDraft, idx: number) => `import-${idx}-${c.name}-${c.dayOfWeek}-${c.startTime}`)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(10)
    .border({ width: 1, color: Theme.rule(this.uiMode) })
  }
}
