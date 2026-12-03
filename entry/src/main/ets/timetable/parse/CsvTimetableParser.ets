import { CourseDraft } from '../model/TimetableTypes';
import { ScheduleModel } from '../../common/ScheduleModel';

/** 列索引；-1 表示没有这一列。时间列与节次列二选一。 */
export interface CsvColumnMap {
  name: number;
  day: number;
  start: number;
  end: number;
  /** 第几节（用当前作息换算成时间） */
  startPeriod: number;
  endPeriod: number;
  weeks: number;
  teacher: number;
  location: number;
}

export interface CsvRowIssue {
  /** 文件里的行号（表头为第 1 行） */
  row: number;
  message: string;
}

export interface CsvCourseParseResult {
  courses: CourseDraft[];
  issues: CsvRowIssue[];
}

export function emptyColumnMap(): CsvColumnMap {
  return { name: -1, day: -1, start: -1, end: -1, startPeriod: -1, endPeriod: -1,
    weeks: -1, teacher: -1, location: -1 };
}

function detectDelimiter(text: string): string {
  let comma: number = 0;
  let semicolon: number = 0;
  let tab: number = 0;
  let quoted: boolean = false;
  for (let i = 0; i < text.length; i++) {
    const ch: string = text.charAt(i);
    if (ch === '"') {
      quoted = !quoted;
      continue;
    }
    if (quoted) {
      continue;
    }
    if (ch === '\n' || ch === '\r') {
      break;
    }
    if (ch === ',') {
      comma++;
    } else if (ch === ';') {
      semicolon++;
    } else if (ch === '\t') {
      tab++;
    }
  }
  if (semicolon > comma && semicolon >= tab) {
    return ';';
  }
  if (tab > comma && tab > semicolon) {
    return '\t';
  }
  return ',';
}

/** 解析 CSV：支持引号、逗号/分号/制表符、CRLF、BOM；返回逐行单元格 */
export function parseCsv(text: string, forcedDelimiter?: string): string[][] {
  const delimiter: string = forcedDelimiter === undefined ? detectDelimiter(text) : forcedDelimiter;
  const rows: string[][] = [];
  let row: string[] = [];
  let cell: string = '';
  let quoted: boolean = false;
  let i: number = 0;
  // 去掉 UTF-8 BOM
  if (text.length > 0 && text.charCodeAt(0) === 0xFEFF) {
    i = 1;
  }
  while (i < text.length) {
    const ch: string = text.charAt(i);
    if (quoted) {
      if (ch === '"') {
        if (i + 1 < text.length && text.charAt(i + 1) === '"') {
          cell += '"';
          i += 2;
          continue;
        }
        quoted = false;
        i++;
        continue;
      }
      cell += ch;
      i++;
      continue;
    }
    if (ch === '"') {
      quoted = true;
      i++;
      continue;
    }
    if (ch === delimiter) {
      row.push(cell);
      cell = '';
      i++;
      continue;
    }
    if (ch === '\r') {
      i++;
      continue;
    }
    if (ch === '\n') {
      row.push(cell);
      rows.push(row);
      row = [];
      cell = '';
      i++;
      continue;
    }
    cell += ch;
    i++;
  }
  row.push(cell);
  rows.push(row);
  // 丢掉尾部完全空白的行
  const out: string[][] = [];
  for (let r = 0; r < rows.length; r++) {
    let hasValue: boolean = false;
    for (let c = 0; c < rows[r].length; c++) {
      if (rows[r][c].trim() !== '') {
        hasValue = true;
        break;
      }
    }
    if (hasValue) {
      out.push(rows[r]);
    }
  }
  return out;
}

function normalizeHeader(text: string): string {
  return text.replace(/\s/g, '')
    .replace(/[（）()【】\[\]_\-/、]/g, '')
    .replace(/：/g, ':')
    .toLowerCase();
}

function matchesHeader(header: string, aliases: string[]): boolean {
  const normalized: string = normalizeHeader(header);
  for (let i = 0; i < aliases.length; i++) {
    const alias: string = normalizeHeader(aliases[i]);
    if (normalized === alias || (alias.length >= 2 && normalized.indexOf(alias) >= 0)) {
      return true;
    }
  }
  return false;
}

function findColumn(headers: string[], aliases: string[]): number {
  for (let i = 0; i < headers.length; i++) {
    if (matchesHeader(headers[i], aliases)) {
      return i;
    }
  }
  return -1;
}

/** 自动识别常见教务表头；识别不到返回 -1，由页面让用户手动映射 */
export function autoDetectColumns(headers: string[]): CsvColumnMap {
  return {
    name: findColumn(headers, ['课程名称', '课程名', '教学班', '课程班', '课程', '科目', '名称',
      'subject', 'course', 'coursename']),
    day: findColumn(headers, ['星期', '周几', '星期几', '上课星期', '上课日', 'day', 'weekday', 'dayofweek']),
    // 只认“时间”，不要用泛化的“开始/结束”误吃“开始节次/结束节次”
    start: findColumn(headers, ['开始时间', '上课时间', '起始时间', '上课时刻', 'starttime']),
    end: findColumn(headers, ['结束时间', '下课时间', '终止时间', '下课时刻', 'endtime']),
    startPeriod: findColumn(headers, ['开始节次', '开始节', '起始节次', '起始节', '上课节次', '起节', 'startperiod']),
    endPeriod: findColumn(headers, ['结束节次', '结束节', '终止节次', '终止节', '下课节次', '止节', 'endperiod']),
    weeks: findColumn(headers, ['上课周次', '周次', '周数', '教学周', '起止周', '上课周', 'weeks', 'week']),
    teacher: findColumn(headers, ['任课教师', '任课老师', '上课教师', '授课教师', '教师', '老师', 'teacher']),
    location: findColumn(headers, ['上课地点', '教室名称', '教室', '地点', '场地', '上课教室', '授课地点',
      'location', 'room', 'classroom'])
  };
}

function cell(row: string[], index: number): string {
  if (index < 0 || index >= row.length) {
    return '';
  }
  return row[index].trim();
}

/** 星期：1 / 周一 / 星期一 / 一 / 天 都接受 */
export function parseDayValue(text: string): number {
  let value: string = text.trim().replace(/\.0+$/, '');
  if (value === '') {
    return 0;
  }
  if (/^[1-7]$/.test(value)) {
    return Number(value);
  }
  value = value.replace('星期', '').replace('周', '').replace('礼拜', '').trim();
  const map: string[] = ['一', '二', '三', '四', '五', '六', '日'];
  for (let i = 0; i < map.length; i++) {
    if (value === map[i] || (i === 6 && value === '天')) {
      return i + 1;
    }
  }
  return 0;
}

/** 时间：08:00 / 8:00 / 08：00 / 08:00:00 → HH:mm */
export function parseTimeValue(text: string): string {
  const value: string = text.trim().replace('：', ':');
  const match = value.match(/^(\d{1,2}):(\d{1,2})(?::\d{1,2})?$/);
  if (match === null) {
    return '';
  }
  const hour: number = Number(match[1]);
  const minute: number = Number(match[2]);
  if (!Number.isFinite(hour) || !Number.isFinite(minute) || hour < 0 || hour > 23 || minute < 0 || minute > 59) {
    return '';
  }
  const h: string = hour < 10 ? `0${hour}` : `${hour}`;
  const m: string = minute < 10 ? `0${minute}` : `${minute}`;
  return `${h}:${m}`;
}

/**
 * 周次：1-16 / 1,3,5 / 1-16周 / 1-16单周 / 1-16(双)
 * 单双周按“分段”生效：1-4周,6-16周(双) 只让第二段取双周。
 */
export function parseWeekList(text: string): number[] {
  const raw: string = text.trim().replace(/[()（）]/g, '');
  if (raw === '') {
    return [];
  }
  const parts: string[] = raw.split(/[,，、;；\s]+/);
  const weeks: number[] = [];
  for (let i = 0; i < parts.length; i++) {
    let part: string = parts[i].trim();
    if (part === '') {
      continue;
    }
    const oddOnly: boolean = part.indexOf('单') >= 0;
    const evenOnly: boolean = part.indexOf('双') >= 0;
    part = part.replace(/周/g, '').replace(/单/g, '').replace(/双/g, '').trim();
    if (part === '') {
      continue;
    }
    if (part.indexOf('-') >= 0) {
      const bounds: string[] = part.split('-');
      if (bounds.length !== 2) {
        continue;
      }
      const from: number = Number(bounds[0]);
      const to: number = Number(bounds[1]);
      if (!Number.isFinite(from) || !Number.isFinite(to) || from < 1 || to > 30 || from > to) {
        continue;
      }
      for (let w = from; w <= to; w++) {
        if ((oddOnly && w % 2 === 0) || (evenOnly && w % 2 === 1)) {
          continue;
        }
        weeks.push(w);
      }
    } else {
      const w: number = Number(part);
      if (!Number.isFinite(w) || w < 1 || w > 30) {
        continue;
      }
      if ((oddOnly && w % 2 === 0) || (evenOnly && w % 2 === 1)) {
        continue;
      }
      weeks.push(w);
    }
  }
  weeks.sort((a: number, b: number) => a - b);
  const unique: number[] = [];
  for (let i = 0; i < weeks.length; i++) {
    if (i === 0 || weeks[i] !== weeks[i - 1]) {
      unique.push(weeks[i]);
    }
  }
  return unique;
}

/** 在前几行里找最像表头的一行，兼容标题行/说明行 */
export function detectHeaderRow(rows: string[][]): number {
  let bestIndex: number = 0;
  let bestScore: number = 0;
  const limit: number = Math.min(rows.length, 6);
  for (let r = 0; r < limit; r++) {
    const map: CsvColumnMap = autoDetectColumns(rows[r]);
    let score: number = 0;
    if (map.name >= 0) { score++; }
    if (map.day >= 0) { score++; }
    if (map.weeks >= 0) { score++; }
    if (map.start >= 0 && map.end >= 0) { score++; }
    if (map.startPeriod >= 0 && map.endPeriod >= 0) { score++; }
    if (score > bestScore) {
      bestScore = score;
      bestIndex = r;
    }
  }
  return bestIndex;
}

/**
 * 根据列映射逐行转课程；有问题的行列出行号，页面阻止导入。
 * periodModel 用于把“开始节次/结束节次”换算成时间；不传时只接受 HH:mm 时间列。
 */
export function buildCsvCourses(rows: string[][], map: CsvColumnMap,
  firstDataRow: number = 2, periodModel?: ScheduleModel): CsvCourseParseResult {
  const courses: CourseDraft[] = [];
  const issues: CsvRowIssue[] = [];
  for (let i = 0; i < rows.length; i++) {
    const row: string[] = rows[i];
    const rowNo: number = firstDataRow + i;
    const name: string = cell(row, map.name);
    const day: number = parseDayValue(cell(row, map.day));
    let start: string = '';
    let end: string = '';
    if (map.start >= 0 && map.end >= 0) {
      start = parseTimeValue(cell(row, map.start));
      end = parseTimeValue(cell(row, map.end));
    }
    if ((start === '' || end === '') && map.startPeriod >= 0 && map.endPeriod >= 0) {
      const startPeriod: number = Number.parseInt(cell(row, map.startPeriod), 10);
      const endPeriod: number = Number.parseInt(cell(row, map.endPeriod), 10);
      if (Number.isFinite(startPeriod) && Number.isFinite(endPeriod) &&
        startPeriod >= 1 && endPeriod >= startPeriod && periodModel !== undefined) {
        start = periodModel.startOf(startPeriod);
        end = periodModel.endOf(endPeriod);
      }
    }
    const weeks: number[] = parseWeekList(cell(row, map.weeks));
    let rowInvalid: boolean = false;
    if (name === '') {
      issues.push({ row: rowNo, message: '课程名为空' });
      rowInvalid = true;
    }
    if (day < 1 || day > 7) {
      issues.push({ row: rowNo, message: '星期无法识别（需要 1–7 或 周一…周日）' });
      rowInvalid = true;
    }
    if (start === '' || end === '') {
      issues.push({ row: rowNo, message: '开始/结束时间无法识别（HH:mm 或 第几节）' });
      rowInvalid = true;
    } else if (start >= end) {
      issues.push({ row: rowNo, message: '结束时间必须晚于开始时间' });
      rowInvalid = true;
    }
    if (weeks.length === 0) {
      issues.push({ row: rowNo, message: '周次为空或格式不正确' });
      rowInvalid = true;
    }
    if (rowInvalid) {
      continue;
    }
    const teacher: string = cell(row, map.teacher);
    const location: string = cell(row, map.location);
    const course: CourseDraft = {
      name: name,
      dayOfWeek: day,
      startTime: start,
      endTime: end,
      weeks: weeks
    };
    if (teacher !== '') {
      course.teacher = teacher;
    }
    if (location !== '') {
      course.location = location;
    }
    courses.push(course);
  }
  if (courses.length === 0 && issues.length === 0) {
    issues.push({ row: firstDataRow, message: '没有识别到课程行' });
  }
  return { courses: courses, issues: issues };
}
