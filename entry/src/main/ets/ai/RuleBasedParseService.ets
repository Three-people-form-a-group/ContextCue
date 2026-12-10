import { AIParseContext, AIService } from './contract/AIService';
import { AIParseIssue, AIParseIssueCode, AIParseOutcome, AIParseStatus } from './model/AIParseResult';
import { SceneResolveStatus, SceneResolver } from '../reminder/contract/SceneResolver';
import { CreateReminderInput } from '../model/CreateReminderInput';
import { LocationTriggerMode, ReminderSource, TriggerType } from '../model/ReminderEnums';
import { validateCreateReminderInput } from '../model/ReminderModelRules';
import { parseTimeInput } from '../common/UiTimeInputParser';

/**
 * 规则式自然语言解析：不依赖任何模型服务，离线可用。
 *
 * 定位方式：在句子里滑动寻找时间片段与地点片段，剩余部分作为事项内容。
 * 时间片段直接交给 UiTimeInputParser 换算；地点片段与已保存地点列表做
 * 包含匹配（存「九龙湖实验室」、说「实验室」也能命中）。
 *
 * 能力边界：只覆盖「时间 + 地点 + 事项」的规整句式（评测集的大多数基础
 * 用例）；模糊表达（「下周三之前」「傍晚」）返回需要确认而不是猜测。
 * 发布构建用它替代 DefaultAIService，避免 AI 资质要求；AI 版本保留在
 * 开发/演示构建中。
 */
export class RuleBasedParseService implements AIService {
  private readonly sceneResolver: SceneResolver;

  constructor(sceneResolver: SceneResolver) {
    this.sceneResolver = sceneResolver;
  }

  async parseReminder(text: string, context: AIParseContext): Promise<AIParseOutcome> {
    const raw: string = text.trim();
    if (raw === '') {
      return this.confirmation([this.issue(AIParseIssueCode.INVALID_INPUT, 'text', '先输入一句话，例如“明天下午五点去图书馆还书”')]);
    }
    if (!Number.isFinite(context.now)) {
      return this.failed([this.issue(AIParseIssueCode.INVALID_INPUT, 'now', '解析失败，请重试')]);
    }

    // ---- 地点：对已保存地点做包含匹配，优先长名（先匹配到「九龙湖实验室」再看「实验室」）----
    const sceneNames: string[] = [];
    const provided: string[] | undefined = context.savedSceneNames;
    if (provided !== undefined) {
      for (let i = 0; i < provided.length; i++) {
        const name: string = provided[i].trim();
        if (name.length > 0 && raw.includes(name)) {
          sceneNames.push(name);
        }
      }
    }
    sceneNames.sort((a: string, b: string): number => b.length - a.length);
    const sceneName: string = sceneNames.length > 0 ? sceneNames[0] : '';

    // ---- 时间：把句子里的日期/时段/钟点词切出来交给 UiTimeInputParser ----
    // 明说过去的日期（昨天/前天）直接判为过去时间，不静默换算成今天/明天
    const pastDayMarkers: string[] = ['昨天', '昨日', '前天'];
    for (let i = 0; i < pastDayMarkers.length; i++) {
      if (raw.includes(pastDayMarkers[i])) {
        return this.confirmation([this.issue(AIParseIssueCode.INVALID_TIME, 'triggerTime',
          `「${pastDayMarkers[i]}」已经过去了，请在下面填写新的时间`)], this.partialDraft(raw, sceneName, ''));
      }
    }
    const timeText: string = extractTimeText(raw);
    const parsed = timeText === '' ? undefined : parseTimeInput(timeText, context.now);
    const hasTime: boolean = parsed !== undefined && parsed.ok && !parsed.isPast;
    // 过去时间不静默改写：作为「需要确认」返回，用户可在编辑台改
    if (parsed !== undefined && parsed.ok && parsed.isPast) {
      return this.confirmation([this.issue(AIParseIssueCode.INVALID_TIME, 'triggerTime',
        `「${timeText}」已经过去了，请在下面调整时间`)], this.partialDraft(raw, sceneName, timeText));
    }

    // ---- 类型判定 ----
    if (!hasTime && sceneName === '') {
      return this.confirmation([this.issue(AIParseIssueCode.AMBIGUOUS_RESULT, undefined,
        '没有识别到可用的时间或已保存的地点，请直接在下面填写，或换一种说法')]);
    }

    const content: string = extractContent(raw, timeText, sceneName);
    let triggerType: TriggerType;
    if (hasTime && sceneName !== '') {
      triggerType = TriggerType.BOTH;
    } else if (hasTime) {
      triggerType = TriggerType.TIME;
    } else {
      triggerType = TriggerType.LOCATION;
    }

    // ---- 地点解析与降级：纯规则版同样遵循「未保存地点不阻断」的口径 ----
    let draft: CreateReminderInput = {
      content: content,
      triggerType: triggerType,
      triggerTime: hasTime ? parsed?.timestamp : undefined,
      sceneId: undefined,
      sceneName: sceneName === '' ? undefined : sceneName,
      locationTriggerMode: sceneName === '' ? undefined : LocationTriggerMode.ENTER,
      source: ReminderSource.MANUAL
    };
    if (sceneName !== '') {
      try {
        const resolution = await this.sceneResolver.resolveByName(sceneName);
        if (resolution.status === SceneResolveStatus.RESOLVED && resolution.match !== undefined &&
          resolution.match.id.trim().length > 0) {
          draft.sceneId = resolution.match.id;
          draft.sceneName = resolution.match.name;
        } else if (triggerType === TriggerType.BOTH) {
          // 有时间但地点匹配不上：降级为纯时间提醒，地点留在内容里
          draft.triggerType = TriggerType.TIME;
          draft.content = content.includes(sceneName) ? content : `${content}（${sceneName}）`;
          draft.sceneName = undefined;
          draft.sceneId = undefined;
          draft.locationTriggerMode = undefined;
        } else {
          // 纯地点提醒找不到地点：返回部分草稿，让用户在编辑台选择或新增
          return this.confirmation([this.issue(AIParseIssueCode.UNRESOLVED_LOCATION, 'sceneName',
            `「${sceneName}」还没有保存为地点，可以在下面用当前位置新增`)], draft);
        }
      } catch (_) {
        return this.failed([this.issue(AIParseIssueCode.SCENE_RESOLVER_ERROR, 'sceneName', '暂时无法解析，请重试')]);
      }
    }

    if (draft.content === '') {
      return this.confirmation([this.issue(AIParseIssueCode.AMBIGUOUS_RESULT, 'content',
        '识别到了时间/地点，但事项内容是空的，请在下面补充')], draft);
    }

    const modelErrors = validateCreateReminderInput(draft, context.now);
    if (modelErrors.length > 0) {
      return this.confirmation([this.issue(AIParseIssueCode.AMBIGUOUS_RESULT, modelErrors[0].field, '请核对下面的内容')], draft);
    }
    return { status: AIParseStatus.READY, draft: draft, issues: [] };
  }

  /** 地点未解析时的部分草稿：内容、地点名保留，由编辑台引导补全 */
  private partialDraft(raw: string, sceneName: string, timeText: string): CreateReminderInput {
    return {
      content: extractContent(raw, timeText, sceneName),
      triggerType: TriggerType.TIME,
      sceneName: sceneName === '' ? undefined : sceneName,
      source: ReminderSource.MANUAL
    };
  }

  private issue(code: AIParseIssueCode, field: string | undefined, message: string): AIParseIssue {
    return { code: code, field: field, message: message, retryable: false };
  }

  private confirmation(issues: AIParseIssue[], draft?: CreateReminderInput): AIParseOutcome {
    return { status: AIParseStatus.NEEDS_CONFIRMATION, draft: draft, issues: issues };
  }

  private failed(issues: AIParseIssue[]): AIParseOutcome {
    return { status: AIParseStatus.FAILED, issues: issues };
  }
}

/** 时间片段的定位词表：日期、时段、钟点及其组合（钟点兼容中文数字）。 */
const CN_CLOCK: string = '(?:\\d{1,2}:\\d{1,2}|[0-9零〇一二三四五六七八九十两]{1,3}[点时]\\s*[0-9零〇一二三四五六七八九十两半]{0,3}分?)';
const CN_PERIOD: string = '(?:凌晨|早上|早晨|上午|中午|下午|傍晚|晚上|夜里|夜间)';

const TIME_PATTERNS: RegExp[] = [
  new RegExp('\\d{4}[-/年]\\d{1,2}[-/月]\\d{1,2}\\s*(?:日|号)?\\s*(?:' + CN_CLOCK + '|' + CN_PERIOD + ')?'),
  new RegExp('\\d{1,2}[-/月]\\d{1,2}日?\\s*(?:' + CN_CLOCK + ')?'),
  new RegExp('(?:今天|今日|明天|明日|后天)' + CN_PERIOD + '?\\s*(?:' + CN_CLOCK + ')?'),
  new RegExp('(?:今晚|明晚)(?:' + CN_CLOCK + ')?'),
  new RegExp('(?:周[一二三四五六日天]|星期[一二三四五六日天])' + CN_PERIOD + '?\\s*(?:' + CN_CLOCK + ')?'),
  new RegExp(CN_PERIOD + '\\s*' + CN_CLOCK),
  new RegExp(CN_CLOCK)
];

/**
 * 从句子里抽出最像时间的片段。
 * 逐个模式找最早出现的匹配（不是最长：句子通常时间在前），把匹配到的
 * 子串连同它前面的时段词一起交给 parseTimeInput。
 */
export function extractTimeText(sentence: string): string {
  let best: string = '';
  let bestIndex: number = sentence.length;
  for (let i = 0; i < TIME_PATTERNS.length; i++) {
    const m: RegExpMatchArray | null = sentence.match(TIME_PATTERNS[i]);
    if (m !== null && m.index !== undefined && m[0].trim().length > 0) {
      if (m.index < bestIndex || (m.index === bestIndex && m[0].length > best.length)) {
        best = m[0];
        bestIndex = m.index;
      }
    }
  }
  if (best === '') {
    return '';
  }
  // 把匹配起点之前的时段词带上：「下午三点」的「三点」单独命中时补「下午」
  const prefix: string = sentence.substring(Math.max(0, bestIndex - 3), bestIndex);
  const periodWords: string[] = ['凌晨', '早上', '早晨', '上午', '中午', '下午', '傍晚', '晚上', '夜里', '夜间'];
  let withPeriod: string = best;
  for (let i = 0; i < periodWords.length; i++) {
    if (prefix.includes(periodWords[i]) && !best.includes(periodWords[i])) {
      withPeriod = periodWords[i] + best;
      break;
    }
  }
  return withPeriod.trim();
}

/** 事项内容 = 原句去掉时间片段、地点名和常见连接词，收拢多余标点与空格。 */
export function extractContent(sentence: string, timeText: string, sceneName: string): string {
  let content: string = sentence;
  if (timeText !== '') {
    content = content.replace(timeText, '');
  }
  if (sceneName !== '' && content.includes(sceneName)) {
    content = content.replace(sceneName, '');
  }
  content = content.replace(/^提醒我/, '');
  content = content.replace(/(去|到|在)\s*$/g, '');
  content = content.replace(/^[，,。.、\s]+|[，,。.、\s]+$/g, '');
  content = content.replace(/\s{2,}/g, ' ');
  return content.trim();
}
