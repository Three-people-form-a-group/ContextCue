import { promptAction } from '@kit.ArkUI';
import { StyleConstants } from '../common/StyleConstants';
import { TimetableCourse, PeriodRow, derivePeriods, minutesOfHm, hmText } from '../common/TimetableCourse';
import { ScheduleModel } from '../common/ScheduleModel';
import { ScheduleCalibratorSheet } from './ScheduleCalibratorSheet';
import { TimetableSchedule } from '../timetable/model/TimetableTypes';
import { CreateReminderInput } from '../model/CreateReminderInput';
import { ReminderSource, TriggerType } from '../model/ReminderEnums';
import { getAppServices } from '../app/AppServiceRegistry';
import { CourseDraft, TimetableDraft } from '../timetable/model/TimetableTypes';
import { RefreshSignal } from '../common/RefreshSignal';
import { UiMode } from '../common/UiMode';
import { Theme } from '../common/Theme';
import { hapticTap } from '../common/Haptics';
import { CourseDetailSheet } from './CourseDetailSheet';
import { CourseEditSheet } from './CourseEditSheet';
import { TimetableImportSheet } from './TimetableImportSheet';

const DAY_LABELS: string[] = ['一', '二', '三', '四', '五', '六', '日'];
const DAY_NUMBERS: number[] = [1, 2, 3, 4, 5, 6, 7];

const DAY_START_HOUR: number = 6;
/** 时间轴视觉边界：24:00（当天第 1440 分钟），只作为刻度和空档末端，课程不会落在这里 */
const DAY_END_HOUR: number = 24;
/** 可填写的最晚时刻 23:59：时间选择器只支持 0-23 时，表单不接受 24:00 */
const MAX_EDIT_MINUTES: number = 23 * 60 + 59;
const HOUR_HEIGHT: number = 56;
const GUTTER_WIDTH: number = 42;
/** 七日课表：一行 = 一个节次，左栏显示节号与真实开始时间 */
const PERIOD_ROW_HEIGHT: number = 46;
/** 午休在表格里占一条横向留白带 */
const LUNCH_ROW_HEIGHT: number = 24;
/** 晚餐在表格里同样占一条留白带 */
const DINNER_ROW_HEIGHT: number = 22;
const PERIOD_GUTTER_WIDTH: number = 34;

const MODE_WEEK: string = 'week';
const MODE_DAY: string = 'day';

/**
 * 日程中心 → 课表视图。
 *
 * 两种模式：
 *   整周（默认）：以「节次」为行的七日表格。七列固定可见，左侧显示节号与真实开始时间，
 *                 跨节课程跨行展示，午休是一条横向留白带；
 *   单日时间轴：点某天表头进入。按真实时间线性排布，用于看具体某一节的间隔。
 * 点课程打开详情并可编辑/删除；「作息」打开时间轴校准器。
 *
 * 数据来自 `TimetableService`（getTimetable / getWeekInfo），保存走 saveTimetable。
 */
@Component
export struct TimetableView {
  @State selectedWeek: number = 1;
  @State selectedDay: number = 1;
  @State mode: string = MODE_WEEK;
  /** 左右滑到课程表边界时的回弹位移 */
  @State edgeNudgeX: number = 0;
  /** 从 TimetableService 读来的课程 */
  @State courses: TimetableCourse[] = [];
  /** 由课程时间推导出的表格行 */
  @State periodsList: PeriodRow[] = [];
  @State currentWeek: number = 1;
  @State totalWeeks: number = 16;
  @State semesterName: string = '';
  @State weekStartDate: string = '';
  @State anchorDate: string = '';
  @State anchorWeek: number = 1;
  @State loadError: string = '';
  @State showDetail: boolean = false;
  @State detailCourse: TimetableCourse = new TimetableCourse('', '', '', '', 1, '00:00', '00:00', [], 0);
  @State showEdit: boolean = false;
  @State editCourse: TimetableCourse = new TimetableCourse('', '', '', '', 1, '00:00', '00:00', [], 0);
  @State editIsNew: boolean = true;
  @State showImport: boolean = false;
  /** 导入保存期间防止连点导致重复导入 */
  private importingTimetable: boolean = false;
  /** 自定义作息（展示规则）；没有则按课程时间推导行 */
  @State scheduleModel: ScheduleModel | undefined = undefined;
  @State showCalibrator: boolean = false;
  /** 「设置当前周 / 删除课程表」弹层 */
  @State showWeekSheet: boolean = false;
  @State weekDraft: number = 1;
  @StorageLink('uiMode') uiMode: string = UiMode.JOURNAL;

  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    const weekday: number = new Date().getDay();
    this.selectedDay = weekday === 0 ? 7 : weekday;
    this.loadTimetable();
  }

  /** 数据只从 TimetableService 读；组件重建时重新拉一次 */
  private async loadTimetable(): Promise<void> {
    const services = getAppServices();
    const info = await services.timetableService.getWeekInfo();
    if (info.success && info.data !== undefined) {
      this.currentWeek = info.data.currentWeek;
      this.totalWeeks = info.data.totalWeeks;
      this.semesterName = info.data.semesterName;
      this.weekStartDate = info.data.weekStartDate;
      if (this.selectedWeek <= 1) {
        this.selectedWeek = info.data.currentWeek;
      }
    }
    const result = await services.timetableService.getTimetable();
    if (result.success && result.data !== undefined) {
      const loaded: TimetableCourse[] = [];
      for (let i = 0; i < result.data.courses.length; i++) {
        loaded.push(TimetableCourse.fromStored(result.data.courses[i]));
      }
      this.courses = loaded;
      this.semesterName = result.data.semesterName;
      this.anchorDate = result.data.anchorDate;
      this.anchorWeek = result.data.anchorWeek;
      this.scheduleModel = ScheduleModel.fromStored(result.data.schedule);
      this.loadError = '';
    } else {
      this.courses = [];
      if (result.error !== undefined && result.error.code !== 'TIMETABLE_NOT_FOUND') {
        this.loadError = result.error.message;
      }
    }
    this.rebuildPeriods();
  }

  // ---------- 日期 ----------

  /** 当前周的周一（getWeekInfo.weekStartDate 为 "YYYY-MM-DD"） */
  private mondayOfCurrentWeek(): Date {
    if (this.weekStartDate !== '') {
      const parts: string[] = this.weekStartDate.split('-');
      if (parts.length === 3) {
        return new Date(parseInt(parts[0], 10), parseInt(parts[1], 10) - 1, parseInt(parts[2], 10));
      }
    }
    const now: Date = new Date();
    const weekday: number = now.getDay() === 0 ? 7 : now.getDay();
    return new Date(now.getFullYear(), now.getMonth(), now.getDate() - (weekday - 1));
  }

  private mondayOfWeek(week: number): Date {
    const base: Date = this.mondayOfCurrentWeek();
    base.setDate(base.getDate() + (week - this.currentWeek) * 7);
    return base;
  }

  private dateOfDay(day: number): Date {
    const monday: Date = this.mondayOfWeek(this.selectedWeek);
    return new Date(monday.getFullYear(), monday.getMonth(), monday.getDate() + (day - 1));
  }

  private isToday(day: number): boolean {
    const weekday: number = new Date().getDay();
    return (weekday === 0 ? 7 : weekday) === day && this.selectedWeek === this.currentWeek;
  }

  /** 单日视图标题：第 8 周 · 周三 10.21 */
  private dayTitle(): string {
    const date: Date = this.dateOfDay(this.selectedDay);
    return `第 ${this.selectedWeek} 周 · 周${DAY_LABELS[this.selectedDay - 1]} ${date.getMonth() + 1}.${date.getDate()}`;
  }

  // ---------- 时间 ----------

  private hours(): number[] {
    const out: number[] = [];
    for (let h = DAY_START_HOUR; h < DAY_END_HOUR; h++) {
      out.push(h);
    }
    return out;
  }

  private gridHeight(): number {
    return this.hours().length * HOUR_HEIGHT;
  }

  private hourLabel(hour: number): string {
    return hour < 10 ? `0${hour}:00` : `${hour}:00`;
  }

  private minutesOf(time: string): number {
    const parts: string[] = time.split(':');
    if (parts.length < 2) {
      return 0;
    }
    return parseInt(parts[0], 10) * 60 + parseInt(parts[1], 10);
  }

  private formatMinutes(minutes: number): string {
    const h: number = Math.floor(minutes / 60);
    const m: number = minutes % 60;
    return `${h < 10 ? `0${h}` : `${h}`}:${m < 10 ? `0${m}` : `${m}`}`;
  }

  private blockTop(course: TimetableCourse): number {
    const minutes: number = this.minutesOf(course.startTime) - DAY_START_HOUR * 60;
    return Math.max(0, (minutes / 60) * HOUR_HEIGHT);
  }

  private blockHeight(course: TimetableCourse): number {
    const span: number = this.minutesOf(course.endTime) - this.minutesOf(course.startTime);
    return Math.max(26, (span / 60) * HOUR_HEIGHT);
  }

  private gapTop(gap: number[]): number {
    return Math.max(0, ((gap[0] - DAY_START_HOUR * 60) / 60) * HOUR_HEIGHT);
  }

  private gapHeight(gap: number[]): number {
    return ((gap[1] - gap[0]) / 60) * HOUR_HEIGHT;
  }

  // ---------- 节次表格的换算 ----------

  private periods(): PeriodRow[] {
    return this.periodsList;
  }

  /**
   * 生成表格行：
   *   有作息 → 用作息推算的节次；作息之外的课程（早于第一节或晚于最后一节）各补一行，
   *             再按开始时间统一排序、重新编号；
   *   没作息 → 直接由课程时间合并推导。
   */
  private rebuildPeriods(): void {
    if (this.scheduleModel === undefined) {
      this.periodsList = derivePeriods(this.courses);
      return;
    }
    const base: PeriodRow[] = this.scheduleModel.periods();
    const extras: number[][] = [];
    for (let i = 0; i < this.courses.length; i++) {
      const c: TimetableCourse = this.courses[i];
      const start: number = minutesOfHm(c.startTime);
      const end: number = minutesOfHm(c.endTime);
      let inside: boolean = false;
      for (let p = 0; p < base.length; p++) {
        if (start >= base[p].startMinutes && start < base[p].endMinutes) {
          inside = true;
          break;
        }
      }
      if (!inside && end > start) {
        extras.push([start, end]);
      }
    }
    extras.sort((a: number[], b: number[]) => a[0] - b[0]);
    const mergedExtras: number[][] = [];
    for (let i = 0; i < extras.length; i++) {
      const iv: number[] = extras[i];
      if (mergedExtras.length === 0) {
        mergedExtras.push([iv[0], iv[1]]);
        continue;
      }
      const last: number[] = mergedExtras[mergedExtras.length - 1];
      if (iv[0] <= last[1]) {
        if (iv[1] > last[1]) {
          last[1] = iv[1];
        }
      } else {
        mergedExtras.push([iv[0], iv[1]]);
      }
    }
    const all: number[][] = [];
    for (let i = 0; i < base.length; i++) {
      all.push([base[i].startMinutes, base[i].endMinutes]);
    }
    for (let i = 0; i < mergedExtras.length; i++) {
      all.push(mergedExtras[i]);
    }
    all.sort((a: number[], b: number[]) => a[0] - b[0]);
    const rows: PeriodRow[] = [];
    for (let i = 0; i < all.length; i++) {
      rows.push(new PeriodRow(i + 1, all[i][0], all[i][1]));
    }
    this.periodsList = rows;
  }

  /** 休息带：真实课程数据里没有作息表，不再插入 */
  private bandBefore(idx: number): string {
    return '';
  }

  private bandHeight(band: string): number {
    if (band === 'lunch') {
      return LUNCH_ROW_HEIGHT;
    }
    if (band === 'dinner') {
      return DINNER_ROW_HEIGHT;
    }
    return 0;
  }

  /** 整个表格的高度（含休息带） */
  private tableHeight(): number {
    const list: PeriodRow[] = this.periods();
    let height: number = 0;
    for (let i = 0; i < list.length; i++) {
      if (i > 0) {
        height += this.bandHeight(this.bandBefore(i));
      }
      height += PERIOD_ROW_HEIGHT;
    }
    return height;
  }

  /** 第 index 节所在行的纵向位置 */
  private rowOffset(index: number): number {
    const list: PeriodRow[] = this.periods();
    let offset: number = 0;
    for (let i = 0; i < list.length; i++) {
      if (i > 0) {
        offset += this.bandHeight(this.bandBefore(i));
      }
      if (list[i].index === index) {
        return offset;
      }
      offset += PERIOD_ROW_HEIGHT;
    }
    return offset;
  }

  /** 某一时刻落在第几节（取开始时间不晚于它的最后一节） */
  private periodIndexAt(minutes: number): number {
    const list: PeriodRow[] = this.periods();
    if (list.length === 0) {
      return 1;
    }
    let index: number = list[0].index;
    for (let i = 0; i < list.length; i++) {
      if (list[i].startMinutes <= minutes) {
        index = list[i].index;
      }
    }
    return index;
  }

  private startPeriodOf(course: TimetableCourse): number {
    return this.periodIndexAt(this.minutesOf(course.startTime));
  }

  /** 结束节次：用 end-1 分钟判定，避免「09:40 恰好等于第二节结束」被算到下一节 */
  private endPeriodOf(course: TimetableCourse): number {
    const startPeriod: number = this.startPeriodOf(course);
    const endMinutes: number = Math.max(this.minutesOf(course.endTime) - 1, this.minutesOf(course.startTime));
    return Math.max(startPeriod, this.periodIndexAt(endMinutes));
  }

  private courseTop(course: TimetableCourse): number {
    return this.rowOffset(this.startPeriodOf(course));
  }

  private courseHeight(course: TimetableCourse): number {
    const span: number = this.endPeriodOf(course) - this.startPeriodOf(course) + 1;
    return span * PERIOD_ROW_HEIGHT;
  }



  /** 当前时刻在时间轴上的纵向位置 */
  private nowTop(): number {
    const now: Date = new Date();
    const minutes: number = now.getHours() * 60 + now.getMinutes() - DAY_START_HOUR * 60;
    return Math.max(0, (minutes / 60) * HOUR_HEIGHT);
  }

  /** 当前时刻是否落在时间轴覆盖的 06:00–24:00 内 */
  private nowWithinAxis(): boolean {
    const now: Date = new Date();
    const minutes: number = now.getHours() * 60 + now.getMinutes();
    return minutes >= DAY_START_HOUR * 60 && minutes <= DAY_END_HOUR * 60;
  }

  // ---------- 课程与空档 ----------

  private coursesOnDay(day: number): TimetableCourse[] {
    const out: TimetableCourse[] = [];
    for (let i = 0; i < this.courses.length; i++) {
      const c: TimetableCourse = this.courses[i];
      if (c.dayOfWeek === day && c.weeks.indexOf(this.selectedWeek) >= 0) {
        out.push(c);
      }
    }
    out.sort((a: TimetableCourse, b: TimetableCourse) => this.minutesOf(a.startTime) - this.minutesOf(b.startTime));
    return out;
  }

  private dayCourses(): TimetableCourse[] {
    return this.coursesOnDay(this.selectedDay);
  }

  /** 某一天内的重叠分栏：周览表格与单日时间轴共用同一套排布规则 */
  private lanesOfDay(day: number): TimetableCourse[][] {
    const list: TimetableCourse[] = this.coursesOnDay(day);
    const lanes: TimetableCourse[][] = [];
    for (let i = 0; i < list.length; i++) {
      const c: TimetableCourse = list[i];
      let placed: boolean = false;
      for (let l = 0; l < lanes.length; l++) {
        const lane: TimetableCourse[] = lanes[l];
        const last: TimetableCourse = lane[lane.length - 1];
        if (this.minutesOf(last.endTime) <= this.minutesOf(c.startTime)) {
          lane.push(c);
          placed = true;
          break;
        }
      }
      if (!placed) {
        const nextLane: TimetableCourse[] = [];
        nextLane.push(c);
        lanes.push(nextLane);
      }
    }
    return lanes;
  }

  private lanes(): TimetableCourse[][] {
    return this.lanesOfDay(this.selectedDay);
  }

  private mergedIntervals(): number[][] {
    const list: TimetableCourse[] = this.dayCourses();
    const intervals: number[][] = [];
    for (let i = 0; i < list.length; i++) {
      intervals.push([this.minutesOf(list[i].startTime), this.minutesOf(list[i].endTime)]);
    }
    intervals.sort((a: number[], b: number[]) => a[0] - b[0]);
    const merged: number[][] = [];
    for (let i = 0; i < intervals.length; i++) {
      const iv: number[] = intervals[i];
      if (merged.length === 0) {
        merged.push([iv[0], iv[1]]);
        continue;
      }
      const last: number[] = merged[merged.length - 1];
      if (iv[0] <= last[1]) {
        if (iv[1] > last[1]) {
          last[1] = iv[1];
        }
      } else {
        merged.push([iv[0], iv[1]]);
      }
    }
    return merged;
  }

  private gaps(): number[][] {
    const merged: number[][] = this.mergedIntervals();
    const out: number[][] = [];
    let cursor: number = DAY_START_HOUR * 60;
    const end: number = DAY_END_HOUR * 60;
    for (let i = 0; i < merged.length; i++) {
      const iv: number[] = merged[i];
      if (iv[0] > cursor) {
        out.push([cursor, iv[0]]);
      }
      if (iv[1] > cursor) {
        cursor = iv[1];
      }
    }
    if (cursor < end) {
      out.push([cursor, end]);
    }
    const filtered: number[][] = [];
    for (let i = 0; i < out.length; i++) {
      if (out[i][1] - out[i][0] >= 30) {
        filtered.push(out[i]);
      }
    }
    return filtered;
  }

  /**
   * 课程色板：低饱和的旧纸色 + 同色系深墨左缘。
   * 只有 5 组、亮度接近，目标是像印刷品的套色，而不是一排彩色标签。
   * 顺序固定，同一门课在整周表格和单日时间轴里始终同色。
   */
  private tint(course: TimetableCourse): ResourceColor {
    if (Theme.isMinimal(this.uiMode)) {
      return Theme.surface(this.uiMode);
    }
    const palette: Resource[] = [
      $r('app.color.course_tint_1'),
      $r('app.color.course_tint_2'),
      $r('app.color.course_tint_3'),
      $r('app.color.course_tint_4'),
      $r('app.color.course_tint_5'),
      $r('app.color.course_tint_6')
    ];
    return palette[course.tone % palette.length];
  }

  private edge(course: TimetableCourse): ResourceColor {
    if (Theme.isMinimal(this.uiMode)) {
      return Theme.rule(this.uiMode);
    }
    const palette: Resource[] = [
      $r('app.color.course_edge_1'),
      $r('app.color.course_edge_2'),
      $r('app.color.course_edge_3'),
      $r('app.color.course_edge_4'),
      $r('app.color.course_edge_5'),
      $r('app.color.course_edge_6')
    ];
    return palette[course.tone % palette.length];
  }

  /**
   * 课程块的 ForEach key 必须带上会被编辑的字段。
   * 只写 id 的话，编辑保存后 id 不变，ArkUI 判定该项未变化而跳过重建，
   * 课程块就会停在旧的时间/标题上——这是"编辑后课表不刷新"的第二处原因。
   */
  private courseKey(course: TimetableCourse): string {
    return `${course.id}|${course.dayOfWeek}|${course.startTime}|${course.endTime}` +
      `|${course.name}|${course.teacher}|${course.location}|${course.tone}|${course.weeks.join(',')}`;
  }

  /** 泳道 key 同样要跟着课程内容变化，否则整个泳道容器不会被重建 */
  private laneKey(day: number, lane: TimetableCourse[], laneIndex: number): string {
    let key: string = `lane-${this.selectedWeek}-${day}-${laneIndex}`;
    for (let i = 0; i < lane.length; i++) {
      key += `#${this.courseKey(lane[i])}`;
    }
    return key;
  }

  // ---------- 交互 ----------

  private shiftWeek(delta: number): void {
    const next: number = this.selectedWeek + delta;
    if (next >= 1 && next <= this.totalWeeks) {
      this.selectedWeek = next;
    }
  }

  /** 单日翻页：跨周时自动落到相邻周的周一 / 周日 */
  private shiftDay(delta: number): void {
    let day: number = this.selectedDay + delta;
    if (day > 7) {
      if (this.selectedWeek < this.totalWeeks) {
        this.selectedWeek += 1;
        day = 1;
      } else {
        day = 7;
      }
    } else if (day < 1) {
      if (this.selectedWeek > 1) {
        this.selectedWeek -= 1;
        day = 7;
      } else {
        day = 1;
      }
    }
    this.selectedDay = day;
  }

  /** 左右滑：周览翻周，单日翻日 */
  private swipeNext(): void {
    if (this.mode === MODE_WEEK) {
      this.shiftWeek(1);
    } else {
      this.shiftDay(1);
    }
  }

  private swipePrev(): void {
    if (this.mode === MODE_WEEK) {
      this.shiftWeek(-1);
    } else {
      this.shiftDay(-1);
    }
  }

  /** 周览看周次、单日看日期，判断还能不能继续往右/往左 */
  private canSwipeNext(): boolean {
    if (this.mode === MODE_WEEK) {
      return this.selectedWeek < this.totalWeeks;
    }
    return this.selectedDay < 7 || this.selectedWeek < this.totalWeeks;
  }

  private canSwipePrev(): boolean {
    if (this.mode === MODE_WEEK) {
      return this.selectedWeek > 1;
    }
    return this.selectedDay > 1 || this.selectedWeek > 1;
  }

  /** 已经到边界：内容朝手势方向轻推一下再弹回，明确告诉用户“到头了” */
  private nudgeHorizontal(direction: number): void {
    hapticTap();
    this.getUIContext().animateTo({ duration: 110, curve: Curve.EaseOut }, () => {
      this.edgeNudgeX = direction * 14;
    });
    setTimeout(() => {
      this.getUIContext().animateTo({ duration: 260, curve: Curve.Friction }, () => {
        this.edgeNudgeX = 0;
      });
    }, 110);
  }

  /** 进入单日视图后把时间轴滚到第一节课，避免每次都从 06:00 的空白看起 */
  private enterDayMode(): void {
    this.mode = MODE_DAY;
    setTimeout(() => {
      this.scrollToFirstCourse();
    }, 80);
  }

  /**
   * 打开添加表单。
   * @param startTime 预填开始时间（点空档时传入空档起点）
   * @param gapEnd 可选：空档结束时间（当天第几分钟），用于把结束时间夹在空档内，
   *               避免点 30 分钟的空档却造出一门压到下一节课上的课程
   */
  private openAdd(startTime: string, gapEnd?: number): void {
    let startMinutes: number = this.minutesOf(startTime !== '' ? startTime : '08:00');
    if (startMinutes > MAX_EDIT_MINUTES - 15) {
      startMinutes = MAX_EDIT_MINUTES - 15;
    }
    let limit: number = MAX_EDIT_MINUTES;
    if (gapEnd !== undefined && gapEnd < limit) {
      limit = gapEnd;
    }
    let endMinutes: number = startMinutes + 100;
    if (endMinutes > limit) {
      endMinutes = limit;
    }
    if (endMinutes <= startMinutes) {
      endMinutes = Math.min(MAX_EDIT_MINUTES, startMinutes + 15);
    }
    this.editCourse = new TimetableCourse('', '', '', '', this.selectedDay,
      this.formatMinutes(startMinutes), this.formatMinutes(endMinutes), [], 0);
    this.editIsNew = true;
    this.showEdit = true;
  }

  private openEdit(course: TimetableCourse): void {
    this.showDetail = false;
    this.editCourse = course;
    this.editIsNew = false;
    this.showEdit = true;
  }

  private saveCourse(course: TimetableCourse): void {
    const next: TimetableCourse[] = [];
    let replaced: boolean = false;
    for (let i = 0; i < this.courses.length; i++) {
      if (this.courses[i].id === course.id) {
        next.push(course);
        replaced = true;
      } else {
        next.push(this.courses[i]);
      }
    }
    if (!replaced) {
      next.push(course);
    }
    this.showEdit = false;
    this.selectedDay = course.dayOfWeek;
    this.persist(next);
  }

  private deleteCourse(course: TimetableCourse): void {
    const next: TimetableCourse[] = [];
    for (let i = 0; i < this.courses.length; i++) {
      if (this.courses[i].id !== course.id) {
        next.push(this.courses[i]);
      }
    }
    this.showDetail = false;
    this.persist(next);
  }

  /** 整份课程表写回 TimetableService：服务负责生成本周/下周的提醒 */
  private async persist(courses: TimetableCourse[]): Promise<void> {
    const draft: TimetableDraft = {
      semesterName: this.semesterName === '' ? '我的课程表' : this.semesterName,
      anchorDate: this.anchorDate === '' ? this.todayIso() : this.anchorDate,
      anchorWeek: this.anchorWeek > 0 ? this.anchorWeek : this.currentWeek,
      courses: courses.map((c: TimetableCourse) => c.toDraft())
    };
    if (this.scheduleModel !== undefined) {
      draft.schedule = this.scheduleModel.toStored();
    }
    const result = await getAppServices().timetableService.saveTimetable(draft);
    if (!result.success) {
      this.getUIContext().getPromptAction().showToast({
        message: result.error === undefined ? '课程表保存失败' : result.error.message
      });
      return;
    }
    if (result.data !== undefined && result.data.reminders.failedCount > 0) {
      this.getUIContext().getPromptAction().showToast({
        message: `课程表已保存，${result.data.reminders.failedCount} 条上课提醒生成失败`
      });
    }
    RefreshSignal.bump();
    await this.loadTimetable();
  }

  private todayIso(): string {
    const d: Date = new Date();
    return `${d.getFullYear()}-${d.getMonth() + 1 < 10 ? '0' : ''}${d.getMonth() + 1}` +
      `-${d.getDate() < 10 ? '0' : ''}${d.getDate()}`;
  }

  private confirmDelete(course: TimetableCourse): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '删除课程',
      message: `确定删除「${course.name}」吗？`,
      buttons: [
        { text: '取消', color: $r('app.color.text_secondary') },
        { text: '删除', color: $r('app.color.detail_ink') }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 1) {
        this.deleteCourse(course);
      }
    }).catch(() => {
    });
  }

  /** 应用作息：先记下新的作息；勾了「同时按新作息重排」就把课程时间映射到新的节次网格 */
  private async applySchedule(model: ScheduleModel, shiftCourses: boolean): Promise<void> {
    this.showCalibrator = false;
    const previous: ScheduleModel | undefined = this.scheduleModel;
    this.scheduleModel = model;
    let courses: TimetableCourse[] = this.courses;
    if (shiftCourses && previous !== undefined) {
      courses = this.remapCourses(previous, model);
    }
    this.courses = courses;
    this.rebuildPeriods();
    await this.persist(courses);
  }

  /**
   * 按新作息的节次网格重排课程：
   *   1. 用旧作息找到课程开始的节次；
   *   2. 用新作息该节的时长，按原课程分钟数换算出它应覆盖几个新节次；
   *   3. 起点落在新节次开始，终点落在覆盖的最后一节结束。
   * 这样每节时长从 45 改 40/90 时，课程块和提醒时间会真正跟着变。
   * 未落在任何节次（早于第一节/课间空档）的课程按第一节偏移平移；锁定节次保持原样。
   */
  private remapCourses(previous: ScheduleModel, next: ScheduleModel): TimetableCourse[] {
    const out: TimetableCourse[] = [];
    const delta: number = minutesOfHm(next.firstStart) - minutesOfHm(previous.firstStart);
    const nextRows: PeriodRow[] = next.periods();
    for (let i = 0; i < this.courses.length; i++) {
      const c: TimetableCourse = this.courses[i];
      const startMin: number = minutesOfHm(c.startTime);
      const endMin: number = minutesOfHm(c.endTime);
      const startIdx: number = previous.periodIndexAt(startMin);
      if (startIdx <= 0 || nextRows.length === 0) {
        out.push(new TimetableCourse(c.id, c.name, c.teacher, c.location, c.dayOfWeek,
          this.shiftClock(c.startTime, delta), this.shiftClock(c.endTime, delta), c.weeks, c.tone));
        continue;
      }
      if (next.isLocked(startIdx)) {
        out.push(c);
        continue;
      }
      let startRow: PeriodRow | undefined = undefined;
      for (let r = 0; r < nextRows.length; r++) {
        if (nextRows[r].index === startIdx) {
          startRow = nextRows[r];
          break;
        }
      }
      if (startRow === undefined) {
        out.push(c);
        continue;
      }
      const periodMinutes: number = Math.max(1, startRow.endMinutes - startRow.startMinutes);
      // 原课程覆盖几个新节次：2.5 节按 2 节算，避免 100 分钟课被拉到 3 个 40 分钟节次
      const periodCount: number = Math.max(1,
        Math.floor((endMin - startMin) / periodMinutes + 0.25));
      const targetIndex: number = startIdx + periodCount - 1;
      let endRow: PeriodRow = nextRows[nextRows.length - 1];
      for (let r = 0; r < nextRows.length; r++) {
        if (nextRows[r].index === targetIndex) {
          endRow = nextRows[r];
          break;
        }
      }
      out.push(new TimetableCourse(c.id, c.name, c.teacher, c.location, c.dayOfWeek,
        startRow.start, endRow.end, c.weeks, c.tone));
    }
    return out;
  }

  private shiftClock(text: string, delta: number): string {
    const m: number = Math.max(0, Math.min(MAX_EDIT_MINUTES, minutesOfHm(text) + delta));
    return hmText(m);
  }

  /** 设置"本周是第 N 周"：以今天为锚点重存一次，服务据此换算当前周 */
  private async setAnchorWeek(week: number): Promise<void> {
    const draft: TimetableDraft = {
      semesterName: this.semesterName === '' ? '我的课程表' : this.semesterName,
      anchorDate: this.todayIso(),
      anchorWeek: week,
      courses: this.courses.map((c: TimetableCourse) => c.toDraft())
    };
    if (this.scheduleModel !== undefined) {
      draft.schedule = this.scheduleModel.toStored();
    }
    const result = await getAppServices().timetableService.saveTimetable(draft);
    if (!result.success) {
      this.getUIContext().getPromptAction().showToast({
        message: result.error === undefined ? '设置失败' : result.error.message
      });
      return;
    }
    this.showWeekSheet = false;
    this.selectedWeek = week;
    RefreshSignal.bump();
    await this.loadTimetable();
    this.getUIContext().getPromptAction().showToast({ message: `已把本周设为第 ${week} 周` });
  }

  private confirmDeleteTimetable(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '删除课程表',
      message: '会删除整张课表，并清理它生成的未来上课提醒。已触发的提醒保留。',
      buttons: [
        { text: '取消', color: $r('app.color.text_secondary') },
        { text: '删除', color: $r('app.color.detail_ink') }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 1) {
        this.deleteTimetable();
      }
    }).catch(() => {
    });
  }

  private async deleteTimetable(): Promise<void> {
    const result = await getAppServices().timetableService.deleteTimetable();
    if (!result.success) {
      this.getUIContext().getPromptAction().showToast({
        message: result.error === undefined ? '删除失败' : result.error.message
      });
      return;
    }
    RefreshSignal.bump();
    this.showWeekSheet = false;
    this.scheduleModel = undefined;
    this.selectedWeek = 1;
    await this.loadTimetable();
    this.getUIContext().getPromptAction().showToast({ message: '课程表已删除' });
  }

  /** 这一周这次课的真实时刻：日期取自所选周，时间取自课程 */
  private occurrenceEpoch(course: TimetableCourse): number {
    const date: Date = this.dateOfDay(course.dayOfWeek);
    const minutes: number = minutesOfHm(course.startTime);
    return new Date(date.getFullYear(), date.getMonth(), date.getDate(),
      Math.floor(minutes / 60), minutes % 60, 0, 0).getTime();
  }

  /**
   * 只调整这一周这次课：找到这次课生成的提醒，改它的时间，课程表本身不变。
   * 提醒只为本周/下周生成，更远的周次找不到时给出提示。
   */
  private async adjustOccurrence(course: TimetableCourse): Promise<void> {
    const epoch: number = this.occurrenceEpoch(course);
    if (epoch <= Date.now()) {
      this.getUIContext().getPromptAction().showToast({ message: '这次课已经过去了' });
      return;
    }
    const result = await getAppServices().reminderService.findAll();
    if (!result.success || result.data === undefined) {
      this.getUIContext().getPromptAction().showToast({ message: '读取提醒失败' });
      return;
    }
    let foundId: string = '';
    let foundContent: string = '';
    let foundSource: ReminderSource = ReminderSource.MANUAL;
    for (let i = 0; i < result.data.length; i++) {
      const r = result.data[i];
      if (r.triggerTime === epoch && r.content.indexOf(course.name) >= 0) {
        foundId = r.id;
        foundContent = r.content;
        foundSource = r.source;
        break;
      }
    }
    if (foundId === '') {
      this.getUIContext().getPromptAction().showToast({
        message: '这节课的提醒还没生成（只生成本周和下周）'
      });
      return;
    }
    const current: Date = new Date(epoch);
    this.getUIContext().showTimePickerDialog({
      selected: current,
      format: TimePickerFormat.HOUR_MINUTE,
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult) => {
        const next: number = new Date(current.getFullYear(), current.getMonth(), current.getDate(),
          value.hour, value.minute, 0, 0).getTime();
        const input: CreateReminderInput = {
          content: foundContent,
          triggerType: TriggerType.TIME,
          triggerTime: next,
          source: foundSource
        };
        this.updateOccurrence(foundId, input);
      }
    });
  }

  private async updateOccurrence(id: string, input: CreateReminderInput): Promise<void> {
    const result = await getAppServices().reminderService.update(id, input);
    if (!result.success) {
      this.getUIContext().getPromptAction().showToast({
        message: result.error === undefined ? '调整失败' : result.error.message
      });
      return;
    }
    RefreshSignal.bump();
    this.getUIContext().getPromptAction().showToast({ message: '已调整这次课的上课提醒' });
  }

  private calibratorInitial(): string {
    const m: ScheduleModel = this.scheduleModel === undefined ? ScheduleModel.regular() : this.scheduleModel;
    return JSON.stringify(m.toStored());
  }

  private async applyImported(draft: TimetableDraft): Promise<void> {
    if (this.importingTimetable) {
      return;
    }
    this.importingTimetable = true;
    try {
      const existing = await getAppServices().timetableService.getTimetable();
      if (existing.success && existing.data !== undefined) {
        const count: number = existing.data.courses.length;
        const confirmed: boolean = await new Promise<boolean>((resolve: (value: boolean) => void) => {
          this.getUIContext().getPromptAction().showDialog({
            title: '覆盖当前课程表？',
            message: `当前课程表有 ${count} 门课。导入会替换它，并清理旧课表生成的未来上课提醒；` +
              '已触发/已完成的提醒保留。',
            buttons: [
              { text: '取消', color: $r('app.color.text_secondary') },
              { text: '覆盖导入', color: $r('app.color.detail_ink') }
            ]
          }).then((res: promptAction.ShowDialogSuccessResponse) => {
            resolve(res.index === 1);
          }).catch(() => {
            resolve(false);
          });
        });
        if (!confirmed) {
          return;
        }
      }
      await this.performImport(draft);
    } finally {
      this.importingTimetable = false;
    }
  }

  private async performImport(draft: TimetableDraft): Promise<void> {
    const result = await getAppServices().timetableService.saveTimetable(draft);
    if (!result.success) {
      // 保存失败时保留弹层和用户选择的内容，方便修改后重试
      this.getUIContext().getPromptAction().showToast({
        message: result.error === undefined ? '导入失败' : result.error.message
      });
      return;
    }
    this.showImport = false;
    RefreshSignal.bump();
    this.selectedWeek = 1;
    await this.loadTimetable();
    const reminders = result.data === undefined ? undefined : result.data.reminders;
    const created: number = reminders === undefined ? 0 : reminders.createdCount;
    const failed: number = reminders === undefined ? 0 : reminders.failedCount;
    this.getUIContext().getPromptAction().showToast({
      message: failed > 0
        ? `已导入，生成 ${created} 条上课提醒，${failed} 条失败`
        : `已导入，生成 ${created} 条上课提醒`
    });
  }

  private scrollToFirstCourse(): void {
    const list: TimetableCourse[] = this.dayCourses();
    if (list.length === 0) {
      return;
    }
    const top: number = this.blockTop(list[0]) - 16;
    this.scroller.scrollTo({ xOffset: 0, yOffset: Math.max(0, top), animation: true });
  }

  // ---------- 视图 ----------

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() {
        this.ToolbarBlock()
        if (this.mode === MODE_WEEK) {
          this.WeekTableBlock()
        } else {
          this.WeekStripBlock()
          this.DayTimelineBlock()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Theme.bg(this.uiMode))

      if (this.showDetail) {
        CourseDetailSheet({
          course: this.detailCourse,
          onAdjustThis: () => {
            this.adjustOccurrence(this.detailCourse);
          },
          onClose: () => {
            this.showDetail = false;
          },
          onEdit: () => {
            this.openEdit(this.detailCourse);
          },
          onDelete: () => {
            this.confirmDelete(this.detailCourse);
          }
        })
      }

      if (this.showWeekSheet) {
        Column() {
          Row() {
            Text('取消')
              .fontSize(14)
              .fontColor(Theme.sub(this.uiMode))
              .height(StyleConstants.TOUCH_TARGET_MIN)
              .padding({ left: 8, right: 8 })
              .textAlign(TextAlign.Center)
              .onClick(() => {
                this.showWeekSheet = false;
              })
            Blank()
            Text('周次设置')
              .fontSize(15)
              .fontWeight(900)
              .fontColor(Theme.text(this.uiMode))
            Blank()
            Text('保存')
              .fontSize(14)
              .fontWeight(900)
              .fontColor(Theme.accent(this.uiMode))
              .height(StyleConstants.TOUCH_TARGET_MIN)
              .padding({ left: 8, right: 8 })
              .textAlign(TextAlign.Center)
              .onClick(() => {
                this.setAnchorWeek(this.weekDraft);
              })
          }
          .width('100%')
          .height(48)
          .alignItems(VerticalAlign.Center)

          Column({ space: 14 }) {
            Text('本周是第几周？')
              .fontSize(13)
              .fontColor(Theme.sub(this.uiMode))
            Row({ space: 18 }) {
              Text('－')
                .fontSize(20)
                .fontWeight(900)
                .fontColor(Theme.text(this.uiMode))
                .width(44)
                .height(44)
                .textAlign(TextAlign.Center)
                .border({ width: 1, color: Theme.rule(this.uiMode) })
                .borderRadius(22)
                .onClick(() => {
                  this.weekDraft = Math.max(1, this.weekDraft - 1);
                })
              Text(`${this.weekDraft}`)
                .fontSize(40)
                .fontWeight(900)
                .fontColor(Theme.text(this.uiMode))
                .width(80)
                .textAlign(TextAlign.Center)
              Text('＋')
                .fontSize(20)
                .fontWeight(900)
                .fontColor(Theme.text(this.uiMode))
                .width(44)
                .height(44)
                .textAlign(TextAlign.Center)
                .border({ width: 1, color: Theme.rule(this.uiMode) })
                .borderRadius(22)
                .onClick(() => {
                  this.weekDraft = Math.min(30, this.weekDraft + 1);
                })
            }
            .alignItems(VerticalAlign.Center)

            Text('以今天为锚点重算周次，课程所在周会随之对应。')
              .fontSize(10)
              .fontColor(Theme.sub(this.uiMode))

            Blank()

            Text('删除整张课程表')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.alert(this.uiMode))
              .height(44)
              .width('100%')
              .textAlign(TextAlign.Center)
              .border({ width: { top: 1 }, color: Theme.rule(this.uiMode) })
              .onClick(() => {
                this.confirmDeleteTimetable();
              })
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ top: 10 })
          .alignItems(HorizontalAlign.Center)
        }
        .width('100%')
        .height('56%')
        .padding(StyleConstants.SPACE_LG)
        .backgroundColor(Theme.surface(this.uiMode))
        .borderRadius({ topLeft: 0, topRight: StyleConstants.RADIUS_LG, bottomLeft: 0, bottomRight: 0 })
      }

      if (this.showCalibrator) {
        ScheduleCalibratorSheet({
          initial: this.calibratorInitial(),
          onApply: (model: ScheduleModel, shiftCourses: boolean) => {
            this.applySchedule(model, shiftCourses);
          },
          onClose: () => {
            this.showCalibrator = false;
          }
        })
      }

      if (this.showImport) {
        TimetableImportSheet({
          onApply: (draft: TimetableDraft) => {
            // 保存成功后才关闭弹层；失败时保留用户已经粘贴/选择的内容
            this.applyImported(draft);
          },
          onClose: () => {
            this.showImport = false;
          },
          onEditSchedule: () => {
            // 导入页里发现作息不对：先关导入，打开作息校准器；设置完重新导入
            this.showImport = false;
            this.showCalibrator = true;
          }
        })
      }

      if (this.showEdit) {
        CourseEditSheet({
          initial: this.editCourse,
          isNew: this.editIsNew,
          onSave: (course: TimetableCourse) => {
            this.saveCourse(course);
          },
          onClose: () => {
            this.showEdit = false;
          }
        })
      }

    }
    .width('100%')
    .height('100%')
    // 左右滑：周览翻周、单日翻日。只接管水平方向，竖向滚动不受影响
    .gesture(
      PanGesture({ direction: PanDirection.Horizontal, distance: 24 })
        .onActionEnd((event: GestureEvent) => {
          // 任何弹层打开时都不翻页，避免在表单上横滑把底下的课表换掉
          if (this.showDetail || this.showEdit || this.showImport || this.showCalibrator || this.showWeekSheet) {
            return;
          }
          if (event.offsetX <= -48) {
            if (this.canSwipeNext()) {
              this.swipeNext();
            } else {
              this.nudgeHorizontal(-1);
            }
          } else if (event.offsetX >= 48) {
            if (this.canSwipePrev()) {
              this.swipePrev();
            } else {
              this.nudgeHorizontal(1);
            }
          }
        })
    )
  }

  /**
   * 顶部工具条：整周只显示周次 + 学期；单日显示返回整周 + 当天日期。
   * 日程页本身已有标题栏，课表不能再叠一层大报头，否则课表被挤出屏幕。
   */
  @Builder
  ToolbarBlock() {
    Column() {
      if (this.mode === MODE_DAY) {
        Row({ space: 2 }) {
          Text('‹ 整周')
            .fontSize(12)
            .fontWeight(900)
            .fontColor(Theme.text(this.uiMode))
            .height(36)
            .padding({ right: 6 })
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.mode = MODE_WEEK;
            })
          Blank()
          Column({ space: 1 }) {
            Text(this.dayTitle())
              .fontSize(13)
              .fontWeight(900)
              .fontColor(Theme.text(this.uiMode))
            Text('单日时间轴')
              .fontSize(8)
              .fontColor(Theme.sub(this.uiMode))
              .letterSpacing(1)
          }
          .alignItems(HorizontalAlign.Center)
          Blank()
          Text('＋')
            .fontSize(16)
            .fontWeight(900)
            .fontColor(Theme.accent(this.uiMode))
            .width(26)
            .height(36)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.openAdd('');
            })
        }
        .width('100%')
        .height(42)
        .alignItems(VerticalAlign.Center)
      } else {
        Row({ space: 2 }) {
          Text('‹')
            .fontSize(18)
            .fontWeight(900)
            .fontColor(Theme.text(this.uiMode))
            .width(22)
            .height(36)
            .textAlign(TextAlign.Center)
            .opacity(this.selectedWeek > 1 ? 1 : 0.25)
            .onClick(() => {
              this.shiftWeek(-1);
            })
          Column({ space: 1 }) {
            Text(`第 ${this.selectedWeek} 周`)
              .fontSize(17)
              .fontWeight(900)
              .fontColor(Theme.ink(this.uiMode))
            Text(this.semesterName === '' ? '尚未导入课程表' : this.semesterName)
              .fontSize(8)
              .fontColor(Theme.sub(this.uiMode))
          }
          .alignItems(HorizontalAlign.Start)
          .onClick(() => {
            this.weekDraft = this.selectedWeek;
            this.showWeekSheet = true;
          })
          Text('›')
            .fontSize(18)
            .fontWeight(900)
            .fontColor(Theme.text(this.uiMode))
            .width(22)
            .height(36)
            .textAlign(TextAlign.Center)
            .opacity(this.selectedWeek < this.totalWeeks ? 1 : 0.25)
            .onClick(() => {
              this.shiftWeek(1);
            })
          Blank()
          Text('作息')
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.accent(this.uiMode))
            .height(36)
            .padding({ left: 5, right: 5 })
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.showCalibrator = true;
            })
          Text('导入')
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.accent(this.uiMode))
            .decoration({ type: TextDecorationType.Underline })
            .height(36)
            .padding({ left: 5, right: 5 })
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.showImport = true;
            })
          Text('＋')
            .fontSize(16)
            .fontWeight(900)
            .fontColor(Theme.accent(this.uiMode))
            .width(26)
            .height(36)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.openAdd('');
            })
        }
        .width('100%')
        .height(42)
        .alignItems(VerticalAlign.Center)
      }

      Column()
        .width('100%')
        .height(StyleConstants.RULE_HEAVY)
        .backgroundColor(Theme.ink(this.uiMode))
    }
    .width('100%')
    .padding({
      left: StyleConstants.PAGE_PADDING_H,
      right: StyleConstants.PAGE_PADDING_H
    })
  }

  /**
   * 周览：表格形式。
   * 左侧时间栏 + 周一至周日七列；课程按开始时间占行、按时长跨行，
   * 一眼看出哪天哪一段有课、哪一段空着。点表头某天进入单日时间轴。
   */
  @Builder
  WeekTableBlock() {
    Column() {
      // 表头：星期行固定在顶部，七列始终可见
      Row() {
        Column()
          .width(PERIOD_GUTTER_WIDTH)
        ForEach(DAY_NUMBERS, (day: number) => {
          Column({ space: 1 }) {
            Text(DAY_LABELS[day - 1])
              .fontSize(9)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.isToday(day)
                ? Theme.accent(this.uiMode)
                : Theme.sub(this.uiMode))
            Text(`${this.dateOfDay(day).getDate()}`)
              .fontSize(14)
              .fontWeight(900)
              .fontColor(this.isToday(day)
                ? Theme.accent(this.uiMode)
                : Theme.text(this.uiMode))
            // 今天：小型砖红标记，而不是整格填色
            Column()
              .width(12)
              .height(3)
              .borderRadius(2)
              .backgroundColor(this.isToday(day)
                ? Theme.accent(this.uiMode)
                : Color.Transparent)
          }
          .layoutWeight(1)
          .height(46)
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .border({
            width: { left: StyleConstants.HAIRLINE_HEIGHT },
            color: Theme.rule(this.uiMode)
          })
          .onClick(() => {
            this.selectedDay = day;
            this.enterDayMode();
          })
        }, (day: number) => `week-head-${day}`)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .border({
        width: { bottom: StyleConstants.RULE_HEAVY },
        color: Theme.ink(this.uiMode)
      })

      if (this.periodsList.length === 0) {
        Column({ space: 8 }) {
          Text(this.loadError === '' ? '还没有课程表' : this.loadError)
            .fontSize(16)
            .fontWeight(900)
            .fontColor(this.loadError === '' ? Theme.text(this.uiMode) : Theme.alert(this.uiMode))
          Text('点右上角「导入」粘贴 JSON，或「＋」手动添加第一门课')
            .fontSize(12)
            .fontColor(Theme.sub(this.uiMode))
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding({ top: 40, bottom: 40 })
        .alignItems(HorizontalAlign.Center)
      }

      // 表体：节次栏 + 七列
      Scroll() {
        Row() {
          // 节次栏：节号 + 真实开始时间
          Column() {
            ForEach(this.periods(), (p: PeriodRow, idx: number) => {
              if (this.bandBefore(idx) !== '') {
                Column() {
                  Text(this.bandBefore(idx) === 'lunch' ? '午休' : '晚餐')
                    .fontSize(7)
                    .fontColor(Theme.sub(this.uiMode))
                }
                .width('100%')
                .height(this.bandHeight(this.bandBefore(idx)))
                .justifyContent(FlexAlign.Center)
                .alignItems(HorizontalAlign.End)
                .padding({ right: 3 })
                .backgroundColor(Theme.subtleBg(this.uiMode))
              }
              Column({ space: 0 }) {
                Text(`${p.index}`)
                  .fontSize(11)
                  .fontWeight(900)
                  .fontColor(Theme.text(this.uiMode))
                Text(p.start)
                  .fontSize(7)
                  .fontColor(Theme.sub(this.uiMode))
              }
              .width('100%')
              .height(PERIOD_ROW_HEIGHT)
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.End)
              .padding({ right: 3 })
            }, (p: PeriodRow) => `gutter-${p.index}-${p.start}-${p.end}`)
          }
          .width(PERIOD_GUTTER_WIDTH)
          .height(this.tableHeight())

          // 七天
          ForEach(DAY_NUMBERS, (day: number) => {
            Stack({ alignContent: Alignment.TopStart }) {
              // 行网格 + 午休留白带
              Column() {
                ForEach(this.periods(), (p: PeriodRow, idx: number) => {
                  if (this.bandBefore(idx) !== '') {
                    Column()
                      .width('100%')
                      .height(this.bandHeight(this.bandBefore(idx)))
                      .backgroundColor(Theme.subtleBg(this.uiMode))
                  }
                  Column()
                    .width('100%')
                    .height(PERIOD_ROW_HEIGHT)
                    .border({
                      width: { top: StyleConstants.HAIRLINE_HEIGHT },
                      color: Theme.rule(this.uiMode)
                    })
                }, (p: PeriodRow) => `row-${day}-${p.index}`)
              }
              .width('100%')

              // 课程：跨节时跨行；同一天重叠时横向分栏
              Row() {
                ForEach(this.lanesOfDay(day), (lane: TimetableCourse[], laneIndex: number) => {
                  Stack({ alignContent: Alignment.TopStart }) {
                    ForEach(lane, (course: TimetableCourse) => {
                      this.PeriodCourseCell(course)
                    }, (course: TimetableCourse) => `cell-${day}-${this.courseKey(course)}`)
                  }
                  .layoutWeight(1)
                  .height(this.tableHeight())
                }, (lane: TimetableCourse[], laneIndex: number) => `lane-${day}-${this.laneKey(day, lane, laneIndex)}`)
              }
              .width('100%')
              .height(this.tableHeight())
            }
            .layoutWeight(1)
            .height(this.tableHeight())
            .border({
              width: { left: StyleConstants.HAIRLINE_HEIGHT },
              color: Theme.rule(this.uiMode)
            })
          }, (day: number) => `col-${day}`)
        }
        .width('100%')
        .translate({ x: this.edgeNudgeX })
      }
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .layoutWeight(1)
    }
    .width('100%')
    .layoutWeight(1)
    .padding({
      left: StyleConstants.PAGE_PADDING_H,
      right: StyleConstants.PAGE_PADDING_H
    })
  }

  /** 课程块：列窄，只放短名；跨节之后高度足够才补教室 */
  @Builder
  PeriodCourseCell(course: TimetableCourse) {
    Column({ space: 2 }) {
      Text(course.name)
        .fontSize(11)
        .fontWeight(900)
        .fontColor($r('app.color.ink_on_paper'))
        .maxLines(this.courseHeight(course) >= PERIOD_ROW_HEIGHT * 2 ? 2 : 1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Text(`${course.startTime}–${course.endTime}`)
        .fontSize(8)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink_on_paper'))
        .opacity(0.7)
        .maxLines(1)
        .width('100%')
      if (this.courseHeight(course) >= PERIOD_ROW_HEIGHT * 2) {
        if (course.location !== '') {
          Text(course.location)
            .fontSize(8)
            .fontColor($r('app.color.ink_on_paper'))
            .opacity(0.75)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        if (course.teacher !== '') {
          Text(course.teacher)
            .fontSize(8)
            .fontColor($r('app.color.ink_on_paper'))
            .opacity(0.6)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('96%')
    .height(this.courseHeight(course) - 3)
    .padding({
      left: 3,
      right: 2,
      top: 3,
      bottom: 2
    })
    .backgroundColor(this.tint(course))
    .border({
      width: { top: 2 },
      color: this.edge(course)
    })
    .position({ y: this.courseTop(course) })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
    .onClick(() => {
      this.detailCourse = course;
      this.showDetail = true;
    })
  }

  @Builder
  WeekStripBlock() {
    Row() {
      ForEach(DAY_NUMBERS, (day: number) => {
        Column({ space: 2 }) {
          Text(DAY_LABELS[day - 1])
            .fontSize(10)
            .fontWeight(this.selectedDay === day ? 900 : FontWeight.Medium)
            .fontColor(this.selectedDay === day
              ? Theme.surface(this.uiMode)
              : (this.isToday(day) ? Theme.accent(this.uiMode) : Theme.sub(this.uiMode)))
          Text(`${this.dateOfDay(day).getDate()}`)
            .fontSize(18)
            .fontWeight(900)
            .fontColor(this.selectedDay === day
              ? Theme.surface(this.uiMode)
              : Theme.text(this.uiMode))
          Text(`${this.coursesOnDay(day).length}`)
            .fontSize(9)
            .fontColor(this.selectedDay === day
              ? Theme.surface(this.uiMode)
              : Theme.sub(this.uiMode))
          Row({ space: 2 }) {
            ForEach(this.coursesOnDay(day).slice(0, 3), (course: TimetableCourse) => {
              Column()
                .width(4)
                .height(4)
                .borderRadius(2)
                .backgroundColor(this.selectedDay === day
                  ? Theme.surface(this.uiMode)
                  : this.edge(course))
            }, (course: TimetableCourse) => `dot-${this.courseKey(course)}`)
          }
          .height(5)
        }
        .layoutWeight(1)
        .height(78)
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .backgroundColor(this.selectedDay === day ? Theme.ink(this.uiMode) : Color.Transparent)
        .borderRadius({
          topLeft: 0,
          topRight: 10,
          bottomLeft: 0,
          bottomRight: 10
        })
        .onClick(() => {
          this.selectedDay = day;
        })
      }, (day: number) => `strip-${day}`)
    }
    .width('100%')
    .padding({
      left: StyleConstants.PAGE_PADDING_H,
      right: StyleConstants.PAGE_PADDING_H
    })
    .margin({ bottom: StyleConstants.SPACE_XS })
  }

  @Builder
  DayTimelineBlock() {
    Scroll(this.scroller) {
      Row() {
        Column() {
          ForEach(this.hours(), (hour: number) => {
            Column() {
              Text(this.hourLabel(hour))
                .fontSize(9)
                .fontColor(Theme.sub(this.uiMode))
              Blank()
            }
            .width('100%')
            .height(HOUR_HEIGHT)
            .padding({ right: 5 })
            .alignItems(HorizontalAlign.End)
          }, (hour: number) => `hour-${hour}`)
        }
        .width(GUTTER_WIDTH)
        .height(this.gridHeight())
        // 时间轴主线：让左侧刻度读起来是一条连续的轴，而不是孤立的数字
        .border({
          width: { right: 1.5 },
          color: Theme.ink(this.uiMode)
        })

        Stack({ alignContent: Alignment.TopStart }) {
          // 整点刻度：只在轴线上往外留一小段短线。
          // 不再铺满整行的横线——那会让它读成"日历格子"，而不是时间轴。
          Column() {
            ForEach(this.hours(), (hour: number) => {
              Column() {
                Column()
                  .width(7)
                  .height(1)
                  .backgroundColor(Theme.sub(this.uiMode))
                  .opacity(0.45)
              }
              .width('100%')
              .height(HOUR_HEIGHT)
              .alignItems(HorizontalAlign.Start)
            }, (hour: number) => `tick-${hour}`)
          }
          .width('100%')

          Row() {
            ForEach(this.lanes(), (lane: TimetableCourse[], laneIndex: number) => {
              Stack({ alignContent: Alignment.TopStart }) {
                ForEach(lane, (course: TimetableCourse) => {
                  this.TimelineCourseBlock(course)
                }, (course: TimetableCourse) => this.courseKey(course))
              }
              .layoutWeight(1)
              .height(this.gridHeight())
            }, (lane: TimetableCourse[], laneIndex: number) => this.laneKey(this.selectedDay, lane, laneIndex))
          }
          .width('100%')
          .height(this.gridHeight())

          ForEach(this.gaps(), (gap: number[], gapIndex: number) => {
            this.GapBlock(gap)
          }, (gap: number[], gapIndex: number) => `gap-${gap[0]}-${gap[1]}`)

          // 当前时刻：只有看的正是今天时才出现
          if (this.isToday(this.selectedDay) && this.nowWithinAxis()) {
            Row() {
              Column()
                .width(7)
                .height(7)
                .borderRadius(4)
                .backgroundColor(Theme.accent(this.uiMode))
                .margin({ right: 2 })
              Column()
                .layoutWeight(1)
                .height(2)
                .backgroundColor(Theme.accent(this.uiMode))
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            .position({ x: 0, y: this.nowTop() })
          }
        }
        .layoutWeight(1)
        .height(this.gridHeight())
      }
      .width('100%')
      .translate({ x: this.edgeNudgeX })
    }
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .layoutWeight(1)
  }

  @Builder
  TimelineCourseBlock(course: TimetableCourse) {
    Column({ space: 1 }) {
      Text(`${course.startTime} – ${course.endTime}`)
        .fontSize(9)
        .fontWeight(900)
        .fontColor(this.edge(course))
        .maxLines(1)
      Text(course.name)
        .fontSize(14)
        .fontWeight(900)
        .fontColor($r('app.color.ink_on_paper'))
        .maxLines(this.blockHeight(course) >= 70 ? 2 : 1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      if (this.blockHeight(course) >= 70 && course.location !== '') {
        Text(course.location)
          .fontSize(9)
          .fontColor($r('app.color.ink_on_paper'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .height(this.blockHeight(course))
    .padding({
      left: 6,
      right: 6,
      top: 4,
      bottom: 4
    })
    .backgroundColor(this.tint(course))
    .border({
      width: { left: 2 },
      color: this.edge(course)
    })
    .position({ y: this.blockTop(course) })
    .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
    .onClick(() => {
      this.detailCourse = course;
      this.showDetail = true;
    })
  }

  /** 空闲时段：只留一行小字，不画边框，让课程块继续当主角 */
  @Builder
  GapBlock(gap: number[]) {
    Row() {
      Text(this.gapHeight(gap) >= 40
        ? `${this.formatMinutes(gap[0])}–${this.formatMinutes(gap[1])} 空闲 · 点击添加`
        : '＋')
        .fontSize(9)
        .fontColor(Theme.sub(this.uiMode))
        .opacity(0.7)
    }
    .width('100%')
    .height(this.gapHeight(gap))
    .padding({ left: 10 })
    .alignItems(VerticalAlign.Center)
    .position({ y: this.gapTop(gap) })
    .onClick(() => {
      this.openAdd(this.formatMinutes(gap[0]), gap[1]);
    })
  }
}
