import { promptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { BUILD_MODE_NAME } from '../../../../build/default/generated/profile/default/BuildProfile';
import { ensureNotificationEnabled } from '../common/NotificationPermission';
import { hapticTap } from '../common/Haptics';
import { NotifyPref } from '../common/NotifyPref';
import { StyleConstants } from '../common/StyleConstants';
import { UiMode } from '../common/UiMode';
import { Theme } from '../common/Theme';
import { RouterConstants, ReminderEditNavParam } from '../common/RouterConstants';
import { getAppServices } from '../app/AppServiceRegistry';
import { reconcileOnAppForeground } from '../app/IntegratedServices';
import { RefreshSignal } from '../common/RefreshSignal';
import { Reminder } from '../model/Reminder';
import { CreateReminderInput } from '../model/CreateReminderInput';
import { OperationError } from '../model/OperationResult';
import { Scene } from '../model/Scene';
import { LocationSceneService, SceneLocationState, SceneUpdateResult } from '../location/scene/LocationSceneService';
import { SCENE_MAX_RADIUS_METERS, SCENE_MIN_RADIUS_METERS } from '../location/scene/SceneCatalog';
import { DraftStore, ReminderDraft } from '../common/DraftStore';
import { formatLeadMinutes } from '../common/ReminderView';
import { parseTimeInput, TimeParseResult } from '../common/UiTimeInputParser';
import { ReminderSource, TriggerType } from '../model/ReminderEnums';
import { AIParseOutcome, AIParseStatus } from '../ai/model/AIParseResult';
import { TopBar } from '../components/TopBar';
import { FormItem } from '../components/FormItem';

/**
 * 提醒编辑页 —— 报纸编辑工作台。
 *
 * 版面：灰蓝桌面 + 悬挂大编号（01–04）+ 粗细分隔线 + 下划线输入。
 * 不使用纸片容器，层级完全由编号、字号、栏线与留白构成。
 * 业务逻辑保持不变：带入原提醒、保存写入临时 UI 数据源、日期/时间选择器、
 * 手动解析与确认、离开前询问、过期时间弹窗。
 */
@Component
export struct ReminderEditPage {
  pathStack: NavPathStack = new NavPathStack();
  @StorageLink('uiMode') uiMode: string = UiMode.JOURNAL;
  @State pageTitle: string = '新建提醒';
  @State pageOverline: string = '草稿';
  @State titleInput: string = '';
  @State selectedTimeMs: number = 0;
  /** 提前提醒分钟数；0 = 准时。仅时间提醒有效 */
  @State leadMinutes: number = 0;
  @State manualInput: string = '';
  @State saveError: string = '';
  /** 内容区的就地校验提示，避免用户只看到底部的错误 */
  @State contentError: string = '';
  /** 保存失败的错误码：决定是否给出“允许定位”这类动作 */
  @State saveErrorCode: string = '';
  /** 已保存但投递未生效时的非阻断提示 */
  @State saveWarning: string = '';
  /** warning 的错误码，用于决定是否显示“去开定位权限” */
  @State saveWarningCodes: string[] = [];
  /** 带 warning 保存后停留在本页，按钮改为“返回”，避免重复创建 */
  @State saved: boolean = false;
  /** 触发方式选择：时间 / 地点 / 时间+地点 */
  @State typeSel: TriggerType = TriggerType.TIME;
  /** 地点名称（显示用；保存以 selectedSceneId 为准） */
  @State sceneInput: string = '';
  /** 已选场景；地点提醒保存时必须非空 */
  @State selectedSceneId: string = '';
  /** 已保存的场景列表与「用当前位置新增」面板 */
  @State scenes: Scene[] = [];
  /** 目录成功加载过才敢判断“选中的地点已被删除” */
  private scenesLoaded: boolean = false;
  @State showSceneCreator: boolean = false;
  /** 非空表示正在修改这个场景；空串表示新增 */
  @State sceneEditingId: string = '';
  @State sceneNameInput: string = '';
  @State sceneRadiusInput: string = '200';
  @State sceneBusy: boolean = false;
  @State sceneError: string = '';
  /** 自然语言输入与解析状态 */
  @State nlText: string = '';
  @State nlBusy: boolean = false;
  @State nlMessage: string = '';
  @State nlRetryable: boolean = false;
  /** 本次内容是否来自 AI 解析（保存时写入 source） */
  private sourceFromAi: boolean = false;

  /** 编辑模式下的提醒 id；空串表示新建 */
  private originalId: string = '';
  private originalSource: ReminderSource = ReminderSource.MANUAL;
  private draftKeyValue: string = '';
  private initialTitle: string = '';
  private initialTimeMs: number = 0;
  private initialLeadMinutes: number = 0;

  aboutToAppear(): void {
    const params: Array<Object> =
      this.pathStack.getParamByName(RouterConstants.PAGE_REMINDER_EDIT) as Array<Object>;
    if (params.length > 0) {
      const last: Object = params[params.length - 1];
      if (last instanceof ReminderEditNavParam) {
        if (last.draftKey !== undefined && last.draftKey !== '') {
          this.draftKeyValue = last.draftKey;
        }
        if (last.mode === RouterConstants.EDIT_MODE_EDIT) {
          this.pageTitle = '编辑提醒';
          this.pageOverline = '修改中';
          this.originalId = last.id;
        }
      }
    }
    if (this.originalId !== '') {
      this.loadOriginal();
    }
    if (this.selectedTimeMs === 0) {
      const next: Date = new Date();
      next.setMinutes(0, 0, 0);
      next.setHours(next.getHours() + 1);
      this.selectedTimeMs = next.getTime();
    }
    // 没有显式传入草稿键时：编辑已有提醒用它的 id，新建则生成一个新的草稿键
    if (this.draftKeyValue === '') {
      this.draftKeyValue = this.originalId === '' ? `draft-${Date.now()}` : this.originalId;
    }
    // 有草稿就恢复，并提示用户
    const draft: ReminderDraft | undefined = DraftStore.get(this.draftKeyValue);
    if (draft !== undefined) {
      this.titleInput = draft.title;
      if (draft.timeMs > 0) {
        this.selectedTimeMs = draft.timeMs;
      }
      this.typeSel = this.toTriggerType(draft.triggerType);
      this.sceneInput = draft.sceneName;
      this.leadMinutes = draft.leadMinutes;
      this.pageOverline = '已恢复草稿';
    }
    this.initialTitle = this.titleInput;
    this.initialTimeMs = this.selectedTimeMs;
    this.initialLeadMinutes = this.leadMinutes;
    this.loadScenes();
  }

  /** 已保存的场景；草稿或 AI 只给了名称时，唯一同名可恢复选择 */
  private async loadScenes(): Promise<void> {
    const service: LocationSceneService | undefined = this.sceneService();
    if (service === undefined) {
      return;
    }
    try {
      this.scenes = await service.list();
      this.scenesLoaded = true;
    } catch (_) {
      this.scenes = [];
    }
    if (this.selectedSceneId === '' && this.sceneInput.trim() !== '') {
      const sameName: Scene[] = this.scenes.filter((scene: Scene) =>
        scene.name.trim() === this.sceneInput.trim());
      if (sameName.length === 1) {
        this.selectedSceneId = sameName[0].id;
      }
    }
    // 场景改名后以目录里的名称为准
    for (let i = 0; i < this.scenes.length; i++) {
      if (this.scenes[i].id === this.selectedSceneId) {
        this.sceneInput = this.scenes[i].name;
        break;
      }
    }
    this.reconcileSelectedScene();
  }

  /** 选中的场景已被删除时保留名称提示，但不要让它看起来还是“已选” */
  private reconcileSelectedScene(): void {
    if (!this.scenesLoaded || this.selectedSceneId === '') {
      return;
    }
    for (let i = 0; i < this.scenes.length; i++) {
      if (this.scenes[i].id === this.selectedSceneId) {
        return;
      }
    }
    this.selectedSceneId = '';
  }

  private sceneService(): LocationSceneService | undefined {
    try {
      return getAppServices().sceneService;
    } catch (_) {
      return undefined;
    }
  }

  private aiConfigured(): boolean {
    try {
      return getAppServices().aiConfigured;
    } catch (_) {
      return false;
    }
  }

  /** 发布构建组装的是规则式解析：自然语言入口保留（离线可用），但不属于 AI。 */
  private nlAvailable(): boolean {
    return this.aiConfigured() || (BUILD_MODE_NAME as string) === 'release';
  }

  /** 编辑模式：按 id 从服务读最新提醒填表（导航参数只带 id） */
  private async loadOriginal(): Promise<void> {
    const result = await getAppServices().reminderService.findById(this.originalId);
    if (!result.success || result.data === undefined) {
      this.saveError = result.error === undefined ? '读取提醒失败' : result.error.message;
      return;
    }
    const r: Reminder = result.data;
    this.originalSource = r.source;
    // 有草稿时以草稿为准：服务里的旧内容不能覆盖用户尚未保存的编辑
    if (DraftStore.get(this.draftKeyValue) !== undefined) {
      return;
    }
    this.titleInput = r.content;
    if (r.triggerTime !== undefined) {
      this.selectedTimeMs = r.triggerTime;
    }
    this.typeSel = r.triggerType;
    this.leadMinutes = r.leadMinutes === undefined ? 0 : r.leadMinutes;
    this.selectedSceneId = r.sceneId === undefined ? '' : r.sceneId;
    this.sceneInput = r.sceneName === undefined ? '' : r.sceneName;
    this.reconcileSelectedScene();
    this.initialTitle = this.titleInput;
    this.initialTimeMs = this.selectedTimeMs;
    this.initialLeadMinutes = this.leadMinutes;
  }

  private toTriggerType(value: string): TriggerType {
    if (value === TriggerType.LOCATION) {
      return TriggerType.LOCATION;
    }
    if (value === TriggerType.BOTH) {
      return TriggerType.BOTH;
    }
    return TriggerType.TIME;
  }

  private draftKey(): string {
    return this.draftKeyValue;
  }

  private buildDraft(): ReminderDraft {
    return new ReminderDraft(this.titleInput, this.selectedTimeMs, this.typeSel, this.sceneInput, Date.now(),
      this.leadMinutes);
  }

  /** 页内「存草稿」：存完留在当前页，继续写 */
  private saveDraftInPlace(): void {
    DraftStore.save(getContext(this), this.draftKey(), this.buildDraft());
    // 草稿已落盘，再把基线对齐，离开时就不会重复追问
    this.initialTitle = this.titleInput;
    this.initialTimeMs = this.selectedTimeMs;
    this.initialLeadMinutes = this.leadMinutes;
    this.pageOverline = '草稿已保存';
    this.getUIContext().getPromptAction().showToast({ message: '已存为草稿' });
  }

  private saveDraftAndExit(): void {
    DraftStore.save(getContext(this), this.draftKey(), this.buildDraft());
    this.pathStack.pop();
  }

  private isDirty(): boolean {
    return this.titleInput !== this.initialTitle || this.selectedTimeMs !== this.initialTimeMs ||
      this.leadMinutes !== this.initialLeadMinutes;
  }

  private requestExit(): void {
    if (!this.isDirty()) {
      this.pathStack.pop();
      return;
    }
    this.getUIContext().getPromptAction().showDialog({
      title: '离开编辑',
      message: '改动尚未保存。可以存成草稿，下次进来继续写。',
      buttons: [
        { text: '存草稿', color: $r('app.color.text_secondary') },
        { text: '放弃', color: $r('app.color.text_secondary') },
        { text: '保存', color: $r('app.color.detail_ink') }
      ]
    }).then((result: promptAction.ShowDialogSuccessResponse) => {
      if (result.index === 0) {
        this.saveDraftAndExit();
      } else if (result.index === 1) {
        DraftStore.clear(getContext(this), this.draftKey());
        this.pathStack.pop();
      } else if (result.index === 2) {
        this.save();
      }
    }).catch(() => {
    });
  }

  private placeRelevant(): boolean {
    return this.typeSel !== TriggerType.TIME;
  }

  /**
   * 区块编号统一由这里算：按固定顺序累加"可见"区块，
   * 隐藏的区块不占号，避免出现 01 02 03 03 这种重复。
   */
  /** 区块颜色：极简统一近黑；手账按区块区分，相邻区块不重色 */
  private sectionColor(kind: string): ResourceColor {
    if (this.uiMode !== UiMode.JOURNAL) {
      return Theme.text(this.uiMode);
    }
    if (kind === 'nl') {
      return $r('app.color.accent_mint');
    }
    if (kind === 'content') {
      return $r('app.color.accent_coral');
    }
    if (kind === 'trigger') {
      return $r('app.color.accent_sky');
    }
    if (kind === 'time') {
      return $r('app.color.accent_mustard');
    }
    return $r('app.color.accent_sage');
  }

  private sectionNo(kind: string): string {
    let n: number = 0;
    n += 1;
    if (kind === 'nl') {
      return n < 10 ? `0${n}` : `${n}`;
    }
    n += 1;
    if (kind === 'content') {
      return n < 10 ? `0${n}` : `${n}`;
    }
    n += 1;
    if (kind === 'trigger') {
      return n < 10 ? `0${n}` : `${n}`;
    }
    if (this.timeRelevant()) {
      n += 1;
      if (kind === 'time') {
        return n < 10 ? `0${n}` : `${n}`;
      }
    }
    if (this.placeRelevant()) {
      n += 1;
      if (kind === 'place') {
        return n < 10 ? `0${n}` : `${n}`;
      }
    }
    return '';
  }

  /** 调 AIService 解析自然语言；解析本身不保存任何东西，只回填表单 */
  private async parseNaturalLanguage(): Promise<void> {
    const text: string = this.nlText.trim();
    if (text === '') {
      this.nlMessage = '先输入一句话，例如“明天下午五点去图书馆还书”';
      this.nlRetryable = false;
      return;
    }
    if (!this.nlAvailable()) {
      // 没配真实模型时不再用内置样例假装解析，直接告诉用户当前能力边界
      this.nlMessage = '还没有配置 AI，自然语言解析不可用。请到 设置 → AI 与辅助 → AI 配置';
      this.nlRetryable = false;
      return;
    }
    this.nlBusy = true;
    this.nlMessage = '';
    this.nlRetryable = false;
    try {
      // 把已保存地点注入解析上下文：提示词里给出列表，服务层再按匹配结果兜底，
      // 未保存地点的“时间+地点”会自动降级为纯时间提醒而不是卡在确认上。
      let savedSceneNames: string[] | undefined = undefined;
      const sceneService: LocationSceneService | undefined = this.sceneService();
      if (sceneService !== undefined) {
        try {
          const savedScenes: Scene[] = await sceneService.list();
          const names: string[] = [];
          for (let i = 0; i < savedScenes.length; i++) {
            const name: string = savedScenes[i].name.trim();
            if (name.length > 0) {
              names.push(name);
            }
          }
          savedSceneNames = names;
        } catch (_) {
          // 地点列表读不到不影响解析本身：提示词按“暂无已保存地点”处理，
          // 服务层降级逻辑仍能兜住未保存地点。
        }
      }
      const outcome: AIParseOutcome = await getAppServices().aiService.parseReminder(text, {
        now: Date.now(),
        timeZone: 'Asia/Shanghai',
        locale: 'zh-CN',
        savedSceneNames: savedSceneNames
      });
      this.applyParsed(outcome);
    } catch (_) {
      this.nlMessage = '解析失败，请稍后重试';
      this.nlRetryable = true;
    } finally {
      this.nlBusy = false;
    }
  }

  private applyParsed(outcome: AIParseOutcome): void {
    let issuesText: string = '';
    for (let i = 0; i < outcome.issues.length && i < 2; i++) {
      if (issuesText !== '') {
        issuesText += '；';
      }
      issuesText += outcome.issues[i].message;
    }
    if (outcome.draft !== undefined) {
      const draft: CreateReminderInput = outcome.draft;
      if (draft.content.trim() !== '') {
        this.titleInput = draft.content;
      }
      this.typeSel = draft.triggerType;
      if (draft.triggerTime !== undefined) {
        this.selectedTimeMs = draft.triggerTime;
      }
      if (draft.sceneName !== undefined && draft.sceneName !== '') {
        this.sceneInput = draft.sceneName;
      }
      this.selectedSceneId = draft.sceneId === undefined ? '' : draft.sceneId;
      this.sourceFromAi = true;
      this.saveError = '';
    }
    // 发布构建是规则式解析，文案不提 AI；调试构建带 AI 显式标识
    const aiPrefix: string = (BUILD_MODE_NAME as string) === 'release' ? '' : 'AI ';
    if (outcome.status === AIParseStatus.READY) {
      this.nlMessage = `${aiPrefix}已生成解析结果，请核对下面的内容、提醒方式` +
        (this.timeRelevant() ? '、时间' : '') + (this.placeRelevant() ? '、地点' : '');
      this.nlRetryable = false;
    } else if (outcome.status === AIParseStatus.NEEDS_CONFIRMATION) {
      this.nlMessage = issuesText === '' ? `${aiPrefix}已生成部分结果，请补充确认` : `${aiPrefix}结果需要确认：${issuesText}`;
      this.nlRetryable = true;
    } else {
      this.nlMessage = issuesText === '' ? `${aiPrefix}没能理解这句话，换个说法再试试` : issuesText;
      this.nlRetryable = true;
    }
  }

  private triggerType(): string {
    return this.typeSel;
  }

  private triggerTypeText(): string {
    const t: string = this.triggerType();
    if (t === TriggerType.LOCATION) {
      return '地点提醒';
    }
    if (t === TriggerType.BOTH) {
      return '时间 + 地点';
    }
    return '时间提醒';
  }

  private timeRelevant(): boolean {
    return this.typeSel !== TriggerType.LOCATION;
  }

  private dateLabel(): string {
    const d: Date = new Date(this.selectedTimeMs);
    const y: number = d.getFullYear();
    const thisYear: number = new Date().getFullYear();
    return y === thisYear
      ? `${d.getMonth() + 1}月${d.getDate()}日`
      : `${y}年${d.getMonth() + 1}月${d.getDate()}日`;
  }

  private timeLabel(): string {
    const d: Date = new Date(this.selectedTimeMs);
    const h: number = d.getHours();
    const m: number = d.getMinutes();
    const hText: string = h < 10 ? `0${h}` : `${h}`;
    const mText: string = m < 10 ? `0${m}` : `${m}`;
    return `${hText}:${mText}`;
  }

  private isPastSelected(): boolean {
    return this.selectedTimeMs < Date.now();
  }

  private pickDate(): void {
    const current: Date = new Date(this.selectedTimeMs);
    this.getUIContext().showDatePickerDialog({
      start: new Date(2000, 0, 1),
      end: new Date(2100, 11, 31),
      selected: current,
      onDateAccept: (value: Date) => {
        const next: Date = new Date(
          value.getFullYear(), value.getMonth(), value.getDate(),
          current.getHours(), current.getMinutes(), 0, 0
        );
        this.selectedTimeMs = next.getTime();
        if (next.getTime() < Date.now()) {
          this.getUIContext().getPromptAction().showToast({ message: '这个时间已经过去，保存前请调整' });
        }
      }
    });
  }

  private pickTime(): void {
    const current: Date = new Date(this.selectedTimeMs);
    this.getUIContext().showTimePickerDialog({
      selected: current,
      format: TimePickerFormat.HOUR_MINUTE,
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult) => {
        const next: Date = new Date(
          current.getFullYear(), current.getMonth(), current.getDate(),
          value.hour, value.minute, 0, 0
        );
        this.selectedTimeMs = next.getTime();
        if (next.getTime() < Date.now()) {
          this.getUIContext().getPromptAction().showToast({ message: '这个时间已经过去，保存前请调整' });
        }
      }
    });
  }

  private leadLabel(): string {
    return this.leadMinutes <= 0 ? '准时提醒' : formatLeadMinutes(this.leadMinutes);
  }

  /** 实际弹窗时刻（事项时间 - 提前量），用来消除“提前”到底提前到几点的歧义 */
  private leadAlertLabel(): string {
    if (this.leadMinutes <= 0 || this.selectedTimeMs <= 0) {
      return '';
    }
    const fire: Date = new Date(this.selectedTimeMs - this.leadMinutes * 60000);
    const h: string = fire.getHours() < 10 ? `0${fire.getHours()}` : `${fire.getHours()}`;
    const m: string = fire.getMinutes() < 10 ? `0${fire.getMinutes()}` : `${fire.getMinutes()}`;
    return `将在 ${h}:${m} 弹出提醒`;
  }

  /** 用时间选择器的两列（时/分）精确选择提前量，而不是固定几档 */
  private pickLeadTime(): void {
    const total: number = Math.max(0, Math.min(1439, this.leadMinutes));
    this.getUIContext().showTimePickerDialog({
      selected: new Date(2000, 0, 1, Math.floor(total / 60), total % 60, 0),
      format: TimePickerFormat.HOUR_MINUTE,
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult) => {
        this.leadMinutes = value.hour * 60 + value.minute;
      }
    });
  }

  private showParseError(message: string): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '无法识别时间',
      message: message,
      buttons: [
        { text: '知道了', color: $r('app.color.detail_ink') }
      ]
    }).then(() => {
    }).catch(() => {
    });
  }

  private applyManualInput(): void {
    const result: TimeParseResult = parseTimeInput(this.manualInput, Date.now());
    if (!result.ok) {
      this.showParseError(result.message);
      return;
    }
    let message: string;
    if (result.dateShifted) {
      message = `「${this.manualInput.trim()}」在今天已经过去，将改为 ${result.label}（次日凌晨），是否确认？`;
    } else if (result.isPast) {
      message = `将改为 ${result.label}。该时间已经过去，仍要使用吗？`;
    } else {
      message = `将改为 ${result.label}，是否确认？`;
    }
    this.getUIContext().getPromptAction().showDialog({
      title: '确认修改时间',
      message: message,
      buttons: [
        { text: '取消', color: $r('app.color.text_secondary') },
        { text: '确认修改', color: $r('app.color.detail_ink') }
      ]
    }).then((res: promptAction.ShowDialogSuccessResponse) => {
      if (res.index === 1) {
        this.selectedTimeMs = result.timestamp;
        this.manualInput = '';
      }
    }).catch(() => {
    });
  }

  private save(): void {
    const content: string = this.titleInput.trim();
    this.saveErrorCode = '';
    this.saveWarning = '';
    this.saveWarningCodes = [];
    this.saved = false;
    this.contentError = '';
    if (content === '') {
      this.contentError = '请填写提醒内容';
      this.saveError = '请填写提醒内容';
      // 底部按钮离内容区很远，用 toast + 就地提示双重提醒
      this.getUIContext().getPromptAction().showToast({ message: '请先填写提醒内容', duration: 3000 });
      return;
    }
    if (this.typeSel !== TriggerType.TIME && this.selectedSceneId === '') {
      this.saveError = this.sceneInput.trim() === ''
        ? '请选择一个地点，或用当前位置新增'
        : `「${this.sceneInput.trim()}」还没有保存为地点，可以点下面的“用当前位置新增”`;
      this.getUIContext().getPromptAction().showToast({ message: this.saveError, duration: 3000 });
      return;
    }
    const input: CreateReminderInput = {
      content: content,
      triggerType: this.typeSel,
      triggerTime: this.timeRelevant() ? this.selectedTimeMs : undefined,
      leadMinutes: this.typeSel === TriggerType.TIME && this.leadMinutes > 0 ? this.leadMinutes : undefined,
      sceneId: this.typeSel === TriggerType.TIME ? undefined : this.selectedSceneId,
      sceneName: this.typeSel === TriggerType.TIME ? undefined : this.sceneInput.trim(),
      source: this.sourceFromAi ? ReminderSource.AI : this.originalSource
    };
    if (this.typeSel === TriggerType.TIME && this.leadMinutes > 0 &&
      this.selectedTimeMs > Date.now() &&
      this.selectedTimeMs - this.leadMinutes * 60000 <= Date.now()) {
      // 事项时间还没到，但提前后的弹窗时刻已经过去：系统不会再排期，必须当场拦下
      this.saveError = '提前后的提醒时间已经过去，请缩短提前量或调整时间';
      this.getUIContext().getPromptAction().showToast({ message: this.saveError, duration: 3000 });
      return;
    }
    if (this.timeRelevant() && this.isPastSelected()) {
      // 2026-11-15 起允许记录过去的时间：只提醒，不拦截
      this.confirmPastSave(input);
      return;
    }
    this.submit(input);
  }

  /** 过去时间保存前的确认：允许记录已经发生/错过的事 */
  private confirmPastSave(input: CreateReminderInput): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '时间已经过去',
      message: '所选时间早于当前时间。仍然保存这条提醒吗？它会出现在逾期列表里。',
      buttons: [
        { text: '取消', color: $r('app.color.text_secondary') },
        { text: '仍然保存', color: $r('app.color.detail_ink') }
      ]
    }).then((res: promptAction.ShowDialogSuccessResponse) => {
      if (res.index === 1) {
        this.submit(input);
      }
    }).catch(() => {
    });
  }

  /**
   * 时间类提醒保存前尝试系统通知授权：弹窗且允许就直接保存；
   * 拒绝/不再询问就跳应用通知设置，**保存照常执行**，由投递 warning 和回前台对账兜底。
   */
  private async ensureNotificationBeforeSave(): Promise<void> {
    if (notificationManager.isNotificationEnabledSync()) {
      return;
    }
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const enabled: boolean = await ensureNotificationEnabled(context);
    if (enabled) {
      return;
    }
    this.getUIContext().getPromptAction().showToast({ message: '已打开系统通知设置，开启后回来自动生效' });
  }

  private warningText(warnings: OperationError[] | undefined): string {
    if (warnings === undefined) {
      return '';
    }
    let text: string = '';
    for (let i = 0; i < warnings.length && i < 2; i++) {
      if (text !== '') {
        text += '；';
      }
      text += warnings[i].message;
    }
    return text;
  }

  private hasLocationWarning(): boolean {
    for (let i = 0; i < this.saveWarningCodes.length; i++) {
      const code: string = this.saveWarningCodes[i];
      if (code === 'LOCATION_PERMISSION_DENIED' || code === 'LOCATION_SWITCH_OFF') {
        return true;
      }
    }
    return false;
  }

  private locationWarningIsSwitchOff(): boolean {
    for (let i = 0; i < this.saveWarningCodes.length; i++) {
      if (this.saveWarningCodes[i] === 'LOCATION_SWITCH_OFF') {
        return true;
      }
    }
    return false;
  }

  private hasTimeWarning(): boolean {
    for (let i = 0; i < this.saveWarningCodes.length; i++) {
      if (this.saveWarningCodes[i] === 'TIME_SCHEDULE_FAILED') {
        return true;
      }
    }
    return false;
  }

  private async openNotificationForSaved(): Promise<void> {
    if (notificationManager.isNotificationEnabledSync()) {
      reconcileOnAppForeground();
      this.getUIContext().getPromptAction().showToast({ message: '通知已开启，正在恢复' });
      return;
    }
    await this.ensureNotificationBeforeSave();
    if (notificationManager.isNotificationEnabledSync()) {
      reconcileOnAppForeground();
      this.getUIContext().getPromptAction().showToast({ message: '通知已开启，正在恢复' });
    }
  }

  /** 新建 / 更新统一走 ReminderService；id、状态与时间戳由服务生成或保留 */
  private async submit(input: CreateReminderInput): Promise<void> {
    if (this.typeSel !== TriggerType.LOCATION && NotifyPref.enabled()) {
      // 只尝试授权，不阻断保存：创建与投递分离，注册失败由 warning + 回前台对账兜底
      await this.ensureNotificationBeforeSave();
    }
    const services = getAppServices();
    const result = this.originalId === ''
      ? await services.reminderService.create(input)
      : await services.reminderService.update(this.originalId, input);
    if (!result.success) {
      this.saveErrorCode = result.error === undefined ? '' : result.error.code;
      if (result.error === undefined) {
        this.saveError = '保存失败';
      } else if (result.error.code === 'MISSING_SCENE_ID') {
        // 地点提醒必须指向一个已保存的场景
        this.saveError = '请先选择一个已保存的地点';
      } else if (result.error.code === 'LOCATION_PERMISSION_DENIED') {
        this.saveError = '还没有允许 ContextCue 使用位置，请到系统设置中允许后再保存';
      } else if (result.error.code === 'LOCATION_SWITCH_OFF') {
        this.saveError = '系统定位开关没有打开，请打开后再保存';
      } else if (result.error.code === 'LOCATION_WGS84_FENCE_UNSUPPORTED') {
        this.saveError = '这台设备不支持地点提醒，可以先改用时间提醒';
      } else {
        this.saveError = result.error.message;
      }
      return;
    }
    // 带 warning 时页面会停留；后续编辑按同一条提醒更新，避免重复创建
    hapticTap();
    if (result.data !== undefined) {
      this.originalId = result.data.id;
      this.originalSource = result.data.source;
    }
    DraftStore.clear(getContext(this), this.draftKey());
    RefreshSignal.bump();
    const warning: string = this.warningText(result.warnings);
    if (warning !== '') {
      const codes: string[] = [];
      if (result.warnings !== undefined) {
        for (let i = 0; i < result.warnings.length; i++) {
          codes.push(result.warnings[i].code);
        }
      }
      this.saveWarning = warning;
      this.saveWarningCodes = codes;
      this.saved = true;
      this.saveError = '';
      this.saveErrorCode = '';
      this.pageOverline = '已保存';
      // 返回时不再提示“未保存”
      this.initialTitle = this.titleInput;
      this.initialTimeMs = this.selectedTimeMs;
      this.getUIContext().getPromptAction().showToast({ message: warning, duration: 4000 });
      return;
    }
    this.pathStack.pop();
  }

  /** 保存被定位权限挡住时的动作：先申请，再按实际状态给出下一步 */
  private async askLocationForSave(): Promise<void> {
    const service: LocationSceneService | undefined = this.sceneService();
    if (service === undefined) {
      return;
    }
    try {
      await service.requestPermission();
    } catch (_) {
    }
    const state: SceneLocationState = await service.state();
    if (state === SceneLocationState.READY) {
      if (this.saved) {
        // 提醒已入库；权限恢复后立刻触发对账，把围栏补注册上
        reconcileOnAppForeground();
        this.getUIContext().getPromptAction().showToast({ message: '已允许定位，正在自动恢复' });
      } else {
        this.saveError = '已允许定位，可以重新保存';
        this.saveErrorCode = '';
      }
    } else if (state === SceneLocationState.LOCATION_OFF) {
      const message: string = '系统定位开关没有打开，请打开后再保存';
      if (this.saved) {
        this.getUIContext().getPromptAction().showToast({ message: message });
      } else {
        this.saveError = message;
      }
    } else {
      const message: string = '还没有允许位置信息，请到系统设置里允许后再保存';
      if (this.saved) {
        this.getUIContext().getPromptAction().showToast({ message: message });
      } else {
        this.saveError = message;
      }
    }
  }

  build() {
    NavDestination() {
      Column() {
        TopBar({
          title: '编辑台',
          showBack: true,
          onBack: () => {
            this.requestExit();
          }
        })
        Scroll() {
          Column() {
            this.MastheadBlock()
            this.NlSection()
            this.ContentSection()
            this.TriggerSection()
            // 时间/地点按提醒方式自动显隐；编号跟着可见区块顺延
            if (this.timeRelevant()) {
              this.TimeSection()
            }
            if (this.placeRelevant()) {
              this.PlaceSection()
            }
            this.SaveBlock()
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding({
            left: StyleConstants.PAGE_PADDING_H,
            right: StyleConstants.PAGE_PADDING_H,
            top: StyleConstants.SPACE_LG,
            bottom: StyleConstants.SPACE_XXL
          })
          .backgroundColor(Theme.surface(this.uiMode))
          .borderRadius({
            topLeft: 0,
            topRight: 18,
            bottomLeft: 0,
            bottomRight: 0
          })
        }
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 14, right: 14, top: 7, bottom: 12 })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Theme.bg(this.uiMode))
    }
    .hideTitleBar(true)
    .backgroundColor(Theme.bg(this.uiMode))
    .onBackPressed(() => {
      this.requestExit();
      return true;
    })
  }

  @Builder
  MastheadBlock() {
    Row({ space: 6 }) {
      Text(this.pageTitle)
        .fontSize(30)
        .fontWeight(900)
        .fontColor(Theme.text(this.uiMode))
        .layoutWeight(1)
      Text(this.pageOverline)
        .fontSize(12)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.archive_ink'))
        .padding({ left: 11, right: 11, top: 7, bottom: 7 })
        .backgroundImage(this.uiMode === UiMode.JOURNAL ? $r('app.media.ticket_coral') : undefined)
        .backgroundImageSize({ width: '100%', height: '100%' })
        .rotate({ angle: this.uiMode === UiMode.JOURNAL ? -3 : 0 })
    }
    .width('100%')
    .padding({ bottom: 9 })
    .border({ width: { bottom: 2 }, color: Theme.rule(this.uiMode) })
    .alignItems(VerticalAlign.Center)
  }

  /** 悬挂大编号：编号和颜色都在 builder 内按 kind 计算，切换提醒方式时不会残留旧值 */
  @Builder
  SectionNumber(kind: string) {
    Text(this.sectionNo(kind))
      .fontSize(StyleConstants.FONT_DISPLAY)
      .fontWeight(900)
      .fontColor(this.sectionColor(kind))
      .opacity(0.30)
      .width(48)
  }

  /** 栏目标题 + 中粗线 */
  @Builder
  SectionHead(title: string, kind: string) {
    Column({ space: StyleConstants.SPACE_XS }) {
      Row({ space: StyleConstants.SPACE_SM }) {
        Text(title)
          .fontSize(StyleConstants.FONT_TITLE_LG)
          .fontWeight(900)
          .fontColor(Theme.text(this.uiMode))
        Blank()
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Column()
        .width('100%')
        .height(StyleConstants.RULE_MEDIUM)
        .backgroundColor(Theme.text(this.uiMode))
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  /** 每行可容纳的宽度（以 em 计），用于估算换行与高亮宽度 */
  private lineCapacity: number = 10.2;

  private charWidth(ch: string): number {
    return ch.charCodeAt(0) > 127 ? 1.0 : 0.55;
  }

  /** 按字数拆行：高亮条与整体高度都从这里派生 */
  private highlightLines(): string[] {
    const text: string = this.titleInput;
    const lines: string[] = [];
    if (text === '') {
      return lines;
    }
    let cur: string = '';
    let w: number = 0;
    for (let i = 0; i < text.length; i++) {
      const ch: string = text.charAt(i);
      if (ch.charCodeAt(0) === 10) {
        lines.push(cur);
        cur = '';
        w = 0;
        continue;
      }
      const cw: number = this.charWidth(ch);
      if (cur !== '' && w + cw > this.lineCapacity) {
        lines.push(cur);
        cur = '';
        w = 0;
      }
      cur += ch;
      w += cw;
    }
    lines.push(cur);
    return lines;
  }


  private inputHeight(): number {
    const n: number = Math.max(1, this.highlightLines().length);
    return n * 30 + StyleConstants.SPACE_MD * 2;
  }

  @Builder
  NlSection() {
    Row({ space: StyleConstants.SPACE_MD }) {
      this.SectionNumber('nl')
      Column({ space: StyleConstants.SPACE_XS }) {
        Row({ space: StyleConstants.SPACE_MD }) {
          this.SectionHead('智能解析', 'nl')
          if ((BUILD_MODE_NAME as string) !== 'release') {
            // AI 生成内容显式标识：按《人工智能生成合成内容标识办法》要求明示来源。
            // 发布构建走规则式解析，无 AI 参与，不显示该标识。
            Text('AI 生成')
              .fontSize(StyleConstants.FONT_SECTION_INDEX)
              .fontWeight(FontWeight.Bold)
              .fontColor(Theme.accent(this.uiMode))
              .borderColor(Theme.accent(this.uiMode))
              .borderRadius(4)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .margin({ top: 2 })
          }
        }
        .alignItems(VerticalAlign.Top)
        .width('100%')

        TextArea({
          placeholder: '例如：明天下午五点去图书馆还书',
          text: this.nlText
        })
          .onChange((value: string) => {
            this.nlText = value;
          })
          .fontSize(StyleConstants.FONT_BODY)
          .fontWeight(FontWeight.Regular)
          .fontColor(Theme.text(this.uiMode))
          .placeholderColor(Theme.sub(this.uiMode))
          .backgroundColor(Color.Transparent)
          .padding({
            left: 8,
            right: 8,
            top: StyleConstants.SPACE_SM,
            bottom: StyleConstants.SPACE_SM
          })
          .lineHeight(26)
          .height(84)
          .width('100%')
          .border({ width: { bottom: 1 }, color: Theme.rule(this.uiMode) })

        Row({ space: 10 }) {
          Text(this.nlBusy ? '解析中…' : '解析')
            .fontSize(StyleConstants.FONT_SECTION_INDEX)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.nlBusy ? Theme.sub(this.uiMode) : Theme.text(this.uiMode))
            .decoration({ type: TextDecorationType.Underline })
            .height(StyleConstants.TOUCH_TARGET_MIN)
            .padding({ left: 8, right: 8 })
            .textAlign(TextAlign.Center)
            .onClick(() => {
              if (!this.nlBusy) {
                this.parseNaturalLanguage();
              }
            })
          Text(this.nlMessage !== ''
            ? this.nlMessage
            : ((BUILD_MODE_NAME as string) === 'release'
              ? '把一句话解析成时间、地点和事件，结果可以在下面微调（离线可用）'
              : '由 AI 生成解析结果：把一句话解析成时间、地点和事件，结果可以在下面微调'))
            .fontSize(10)
            .fontColor(this.nlRetryable ? Theme.alert(this.uiMode) : Theme.sub(this.uiMode))
            .layoutWeight(1)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({ top: StyleConstants.SPACE_SECTION })
  }

  @Builder
  ContentSection() {
    Row({ space: StyleConstants.SPACE_MD }) {
      this.SectionNumber('content')
      Column({ space: StyleConstants.SPACE_XS }) {
        this.SectionHead('提醒内容', 'content')

        TextArea({
          placeholder: '输入提醒内容',
          text: this.titleInput
        })
          .onChange((value: string) => {
            this.titleInput = value;
            this.saveError = '';
            this.contentError = '';
          })
          .fontSize(StyleConstants.FONT_BODY + 2)
          .fontWeight(FontWeight.Regular)
          .fontColor(Theme.text(this.uiMode))
          .placeholderColor(Theme.sub(this.uiMode))
          .backgroundColor(Color.Transparent)
          .padding({
            left: 8,
            right: 8,
            top: StyleConstants.SPACE_SM,
            bottom: StyleConstants.SPACE_SM
          })
          .lineHeight(32)
          .height(this.inputHeight())
          .width('100%')
          .border({
            width: { bottom: this.contentError !== '' ? 2 : 1 },
            color: this.contentError !== '' ? Theme.alert(this.uiMode) : Theme.rule(this.uiMode)
          })
        if (this.contentError !== '') {
          Text(this.contentError)
            .fontSize(StyleConstants.FONT_SECTION_INDEX)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.alert(this.uiMode))
            .width('100%')
            .padding({ top: 2 })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({ top: StyleConstants.SPACE_SECTION })
  }

  @Builder
  TimeSection() {
    Row({ space: StyleConstants.SPACE_MD }) {
      this.SectionNumber('time')
      Column({ space: StyleConstants.SPACE_XS }) {
        this.SectionHead('日期与时间', 'time')
        FormItem({
          label: '日期',
          value: this.dateLabel(),
          placeholder: '',
          onTap: () => {
            this.pickDate();
          }
        })
        FormItem({
          label: '时间',
          value: this.timeLabel(),
          placeholder: '',
          highlightValue: true,
          onTap: () => {
            this.pickTime();
          }
        })
        if (this.typeSel === TriggerType.TIME) {
          FormItem({
            label: '提前提醒',
            value: this.leadLabel(),
            placeholder: '',
            onTap: () => {
              this.pickLeadTime();
            }
          })
          if (this.leadMinutes > 0) {
            Text(this.leadAlertLabel())
              .fontSize(StyleConstants.FONT_SECTION_INDEX)
              .fontColor(Theme.sub(this.uiMode))
              .width('100%')
          }
        }
        if (this.isPastSelected()) {
          Text('所选时间已过去，请重新选择')
            .fontSize(StyleConstants.FONT_SECTION_INDEX)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.text(this.uiMode))
            .margin({ top: StyleConstants.SPACE_XS })
        }
        this.ManualTimeRow()
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({ top: StyleConstants.SPACE_SECTION })
  }

  @Builder
  ManualTimeRow() {
    Column({ space: StyleConstants.SPACE_XS }) {
      Row({ space: StyleConstants.SPACE_SM }) {
        TextInput({
          placeholder: '手动输入，如：明天下午3点半',
          text: this.manualInput
        })
          .onChange((value: string) => {
            this.manualInput = value;
          })
          .fontSize(StyleConstants.FONT_BODY_SM)
          .fontColor(Theme.text(this.uiMode))
          .placeholderColor(Theme.sub(this.uiMode))
          .backgroundColor(Color.Transparent)
          .padding({ left: 0, right: 0 })
          .height(48)
          .layoutWeight(1)

        Text('解析')
          .fontSize(StyleConstants.FONT_SECTION_INDEX)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.text(this.uiMode))
          .decoration({ type: TextDecorationType.Underline })
          .textAlign(TextAlign.Center)
          .height(StyleConstants.TOUCH_TARGET_MIN)
          .padding({
            left: StyleConstants.SPACE_SM,
            right: StyleConstants.SPACE_SM
          })
          .onClick(() => {
            this.applyManualInput();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .border({
        width: { bottom: StyleConstants.HAIRLINE_HEIGHT },
        color: Theme.rule(this.uiMode)
      })

      Text('支持 15:30、下午3点半、明天、2027年3月5日、10月20日 15:30 等写法')
        .fontSize(StyleConstants.FONT_SECTION_INDEX)
        .fontColor(Theme.sub(this.uiMode))
        .opacity(0.85)
        .maxLines(2)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .margin({ top: StyleConstants.SPACE_SM })
  }

  @Builder
  TriggerSection() {
    Row({ space: StyleConstants.SPACE_MD }) {
      this.SectionNumber('trigger')
      Column({ space: StyleConstants.SPACE_XS }) {
        this.SectionHead('提醒方式', 'trigger')

        Row({ space: 8 }) {
          this.TypeChip('时间', TriggerType.TIME)
          this.TypeChip('地点', TriggerType.LOCATION)
          this.TypeChip('时间 + 地点', TriggerType.BOTH)
        }
        .width('100%')
        .margin({ top: 4 })

        if (this.typeSel === TriggerType.BOTH) {
          // V2：BOTH 不再在到点由系统时间代理弹出，改为进入地点且时间已过时触发
          Text('时间 + 地点：到点后需进入所选地点才会提醒。')
            .fontSize(10)
            .fontColor(Theme.sub(this.uiMode))
            .maxLines(2)
            .width('100%')
            .margin({ top: 2 })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({ top: StyleConstants.SPACE_SECTION })
  }

  @Builder
  TypeChip(label: string, type: TriggerType) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.typeSel === type ? 900 : FontWeight.Medium)
      .fontColor(this.typeSel === type ? $r('app.color.archive_paper') : Theme.text(this.uiMode))
      .height(34)
      .padding({ left: 12, right: 12 })
      .textAlign(TextAlign.Center)
      .backgroundColor(this.typeSel === type ? Theme.text(this.uiMode) : Color.Transparent)
      .border({
        width: this.typeSel === type ? 0 : 1,
        color: Theme.rule(this.uiMode)
      })
      .borderRadius({
        topLeft: 0,
        topRight: 8,
        bottomLeft: 0,
        bottomRight: 8
      })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.93 })
      .onClick(() => {
        if (this.typeSel === type) {
          return;
        }
        // 切换会改变时间区块的内容高度；动画过渡，避免整页猛地上下弹
        this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseInOut }, () => {
          this.typeSel = type;
          this.saveError = '';
        });
      })
  }

  /** 已选场景的半径标签；没有选中时返回空串 */
  private selectedSceneRadiusLabel(): string {
    for (let i = 0; i < this.scenes.length; i++) {
      if (this.scenes[i].id === this.selectedSceneId) {
        return `${this.scenes[i].radius} 米`;
      }
    }
    return '';
  }

  private beginSceneCreate(): void {
    this.showSceneCreator = true;
    this.sceneEditingId = '';
    this.sceneNameInput = this.sceneInput.trim();
    this.sceneRadiusInput = '200';
    this.sceneError = '';
  }

  private selectedScene(): Scene | undefined {
    for (let i = 0; i < this.scenes.length; i++) {
      if (this.scenes[i].id === this.selectedSceneId) {
        return this.scenes[i];
      }
    }
    return undefined;
  }

  private beginSceneEdit(): void {
    const scene: Scene | undefined = this.selectedScene();
    if (scene === undefined) {
      return;
    }
    this.showSceneCreator = true;
    this.sceneEditingId = scene.id;
    this.sceneNameInput = scene.name;
    this.sceneRadiusInput = `${scene.radius}`;
    this.sceneError = '';
  }

  private closeSceneEditor(): void {
    this.showSceneCreator = false;
    this.sceneEditingId = '';
    this.sceneError = '';
  }

  /** 新增/修改共用一个面板；只有新增会检查同名 */
  private submitScene(): void {
    const name: string = this.sceneNameInput.trim();
    if (name === '') {
      this.sceneError = '先给这个地点起个名字';
      return;
    }
    const radius: number = Number.parseInt(this.sceneRadiusInput, 10);
    if (!Number.isFinite(radius) || radius < SCENE_MIN_RADIUS_METERS || radius > SCENE_MAX_RADIUS_METERS) {
      this.sceneError = `范围需要 ${SCENE_MIN_RADIUS_METERS}–${SCENE_MAX_RADIUS_METERS} 米`;
      return;
    }
    if (this.sceneEditingId !== '') {
      this.saveSceneEdit(name, radius);
      return;
    }
    let duplicate: boolean = false;
    for (let i = 0; i < this.scenes.length; i++) {
      if (this.scenes[i].name.trim() === name) {
        duplicate = true;
        break;
      }
    }
    if (!duplicate) {
      this.saveScene(name, radius);
      return;
    }
    this.getUIContext().getPromptAction().showDialog({
      title: '已有同名地点',
      message: `已经有一个叫「${name}」的地点。保存后两个地点会同时存在，列表里需要按范围区分。仍要新建吗？`,
      buttons: [
        { text: '取消', color: $r('app.color.text_secondary') },
        { text: '仍然新建', color: $r('app.color.detail_ink') }
      ]
    }).then((res: promptAction.ShowDialogSuccessResponse) => {
      if (res.index === 1) {
        this.saveScene(name, radius);
      }
    }).catch(() => {
    });
  }

  private async saveScene(name: string, radius: number): Promise<void> {
    const service: LocationSceneService | undefined = this.sceneService();
    if (service === undefined) {
      this.sceneError = '当前运行模式不支持地点提醒';
      return;
    }
    this.sceneBusy = true;
    this.sceneError = '';
    try {
      const scene: Scene = await service.createHere(name, radius);
      try {
        this.scenes = await service.list();
      } catch (_) {
      }
      this.selectedSceneId = scene.id;
      this.sceneInput = scene.name;
      this.closeSceneEditor();
      this.saveError = '';
      this.getUIContext().getPromptAction().showToast({ message: `已保存地点「${scene.name}」` });
    } catch (error) {
      this.sceneError = this.sceneErrorMessage(error);
    } finally {
      this.sceneBusy = false;
    }
  }

  private async saveSceneEdit(name: string, radius: number): Promise<void> {
    const service: LocationSceneService | undefined = this.sceneService();
    if (service === undefined) {
      this.sceneError = '当前运行模式不支持地点提醒';
      return;
    }
    this.sceneBusy = true;
    this.sceneError = '';
    try {
      // 改名级联由 LocationSceneService 的 renameCascade 在服务层完成；
      // 这里只消费几何同步的结果，避免再遍历一次并重复注册围栏。
      const outcome: SceneUpdateResult = await service.updateScene(this.sceneEditingId, name, radius);
      const scene: Scene = outcome.scene;
      try {
        this.scenes = await service.list();
      } catch (_) {
      }
      if (this.selectedSceneId === scene.id) {
        this.sceneInput = scene.name;
      }
      this.closeSceneEditor();
      this.saveError = '';
      this.getUIContext().getPromptAction().showToast({
        message: outcome.remindersSynced ? '已修改地点' : '地点已更新，部分提醒未能同步'
      });
    } catch (error) {
      this.sceneError = this.sceneMutationErrorMessage(error);
    } finally {
      this.sceneBusy = false;
    }
  }

  private confirmDeleteScene(): void {
    const scene: Scene | undefined = this.selectedScene();
    if (scene === undefined) {
      return;
    }
    this.getUIContext().getPromptAction().showDialog({
      title: '删除地点',
      message: `删除「${scene.name}」后不能再用于地点提醒；仍被提醒使用的地点不能删除。`,
      buttons: [
        { text: '取消', color: $r('app.color.text_secondary') },
        { text: '删除', color: $r('app.color.detail_ink') }
      ]
    }).then((res: promptAction.ShowDialogSuccessResponse) => {
      if (res.index === 1) {
        this.deleteScene(scene);
      }
    }).catch(() => {
    });
  }

  private async deleteScene(scene: Scene): Promise<void> {
    const service: LocationSceneService | undefined = this.sceneService();
    if (service === undefined) {
      return;
    }
    try {
      await service.deleteScene(scene.id);
      try {
        this.scenes = await service.list();
      } catch (_) {
      }
      if (this.selectedSceneId === scene.id) {
        this.selectedSceneId = '';
        this.sceneInput = '';
      }
      this.saveError = '';
      this.getUIContext().getPromptAction().showToast({ message: '已删除地点' });
    } catch (error) {
      this.getUIContext().getPromptAction().showToast({ message: this.sceneMutationErrorMessage(error) });
    }
  }

  private sceneMutationErrorMessage(error: Object | undefined): string {
    const code: string = error === undefined
      ? ''
      : (error instanceof Error ? error.message : String(error)).trim();
    if (code === 'SCENE_IN_USE') {
      return '这个地点还被提醒使用，先修改或删除相关提醒后再试';
    }
    if (code === 'SCENE_NOT_FOUND') {
      return '地点已不存在，列表已刷新';
    }
    if (code === 'SCENE_INVALID_NAME') {
      return '地点名称不能为空，最多 100 个字';
    }
    if (code === 'LOCATION_INVALID_RADIUS') {
      return `范围需要 ${SCENE_MIN_RADIUS_METERS}–${SCENE_MAX_RADIUS_METERS} 米`;
    }
    if (code === 'SCENE_STORAGE_WRITE_FAILED' || code === 'SCENE_STORAGE_REQUIRES_RECOVERY' ||
      code === 'SCENE_STORAGE_OPEN_FAILED' || code === 'SCENE_STORAGE_INVALID') {
      return '本地地点记录写入失败，请重启应用后重试';
    }
    return '操作失败，请稍后重试';
  }

  private sceneErrorMessage(error: Object | undefined): string {
    const code: string = error === undefined
      ? ''
      : (error instanceof Error ? error.message : String(error)).trim();
    if (code === 'LOCATION_PERMISSION_DENIED') {
      return '还没有允许 ContextCue 使用位置。请到系统设置里允许“位置信息”，再回来重试';
    }
    if (code === 'LOCATION_SWITCH_OFF') {
      return '系统定位开关没有打开，请打开后再试';
    }
    if (code === 'SCENE_INVALID_NAME') {
      return '地点名称不能为空，最多 100 个字';
    }
    if (code === 'LOCATION_INVALID_RADIUS') {
      return `范围需要 ${SCENE_MIN_RADIUS_METERS}–${SCENE_MAX_RADIUS_METERS} 米`;
    }
    if (code === 'LOCATION_FIX_UNUSABLE') {
      return '当前位置精度不够，或范围设得太小；请把范围调大一些，或到室外再试';
    }
    if (code === 'LOCATION_INVALID_COORDINATES') {
      return '当前位置不可用，请稍后重试';
    }
    return '没能获取当前位置，请稍后重试';
  }

  /** 地点区块：编号跟着"时间是否可见"顺延（有时间为 04，否则为 03） */
  @Builder
  PlaceSection() {
    Row({ space: StyleConstants.SPACE_MD }) {
      this.SectionNumber('place')
      Column({ space: StyleConstants.SPACE_XS }) {
        this.SectionHead('地点', 'place')

        if (this.sceneService() === undefined) {
          Text('当前运行模式不支持地点提醒')
            .fontSize(StyleConstants.FONT_SECTION_INDEX)
            .fontColor(Theme.sub(this.uiMode))
        } else {
          this.SelectedSceneLine()

          if (!this.showSceneCreator) {
            if (this.selectedSceneId !== '') {
              Row({ space: StyleConstants.SPACE_LG }) {
                Text('改名')
                  .fontSize(StyleConstants.FONT_SECTION_INDEX)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Theme.ink(this.uiMode))
                  .decoration({ type: TextDecorationType.Underline })
                  .height(32)
                  .onClick(() => {
                    this.beginSceneEdit();
                  })
                Text('删除')
                  .fontSize(StyleConstants.FONT_SECTION_INDEX)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Theme.alert(this.uiMode))
                  .decoration({ type: TextDecorationType.Underline })
                  .height(32)
                  .onClick(() => {
                    this.confirmDeleteScene();
                  })
                Blank()
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
            this.SceneList()
            Row() {
              Text('＋ 用当前位置新增地点')
                .fontSize(StyleConstants.FONT_BODY_SM)
                .fontWeight(FontWeight.Bold)
                .fontColor(Theme.accent(this.uiMode))
                .decoration({ type: TextDecorationType.Underline })
            }
            .width('100%')
            .height(StyleConstants.TOUCH_TARGET_MIN)
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              this.beginSceneCreate();
            })
            if (this.scenes.length > 50) {
              Text(`已保存 ${this.scenes.length} 个地点，建议整理不常用的地点`)
                .fontSize(9)
                .fontColor(Theme.sub(this.uiMode))
                .maxLines(2)
                .width('100%')
            }
          } else {
            this.SceneCreator()
          }

          Text('地点提醒需要位置权限；到达所选地点时由系统提醒。')
            .fontSize(9)
            .fontColor(Theme.sub(this.uiMode))
            .opacity(0.8)
            .maxLines(3)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({ top: StyleConstants.SPACE_SECTION })
  }

  @Builder
  SelectedSceneLine() {
    if (this.selectedSceneId !== '') {
      Row({ space: 8 }) {
        Text('✓')
          .fontSize(13)
          .fontWeight(900)
          .fontColor(this.sectionColor('place'))
        Text(this.sceneInput)
          .fontSize(15)
          .fontWeight(900)
          .fontColor(Theme.text(this.uiMode))
          .maxLines(1)
          .layoutWeight(1)
        Text(this.selectedSceneRadiusLabel())
          .fontSize(10)
          .fontColor(Theme.sub(this.uiMode))
      }
      .width('100%')
      .padding({ top: 4, bottom: 4 })
      .alignItems(VerticalAlign.Center)
    } else if (this.sceneInput.trim() !== '') {
      Text(`「${this.sceneInput.trim()}」还没有保存为地点，可以点下面的“用当前位置新增”。`)
        .fontSize(10)
        .fontWeight(FontWeight.Bold)
        .fontColor(Theme.alert(this.uiMode))
        .width('100%')
        .maxLines(2)
    } else {
      Text('选择一个已保存的地点，或用当前位置新增。')
        .fontSize(10)
        .fontColor(Theme.sub(this.uiMode))
        .width('100%')
    }
  }

  @Builder
  SceneList() {
    Column() {
      if (this.scenes.length === 0) {
        Text('还没有保存过地点')
          .fontSize(10)
          .fontColor(Theme.sub(this.uiMode))
          .padding({ top: 8, bottom: 8 })
      } else {
        ForEach(this.scenes, (scene: Scene) => {
          this.SceneRow(scene)
        }, (scene: Scene) => `${scene.id}-${scene.name}-${scene.radius}`)
      }
    }
    .width('100%')
    .margin({ top: 2 })
  }

  /** 选中态在 builder 内读取 this，避免 ForEach 复用旧值 */
  @Builder
  SceneRow(scene: Scene) {
    Row({ space: 8 }) {
      Column()
        .width(6)
        .height(6)
        .backgroundColor(this.selectedSceneId === scene.id
          ? this.sectionColor('place')
          : Theme.rule(this.uiMode))
      Text(scene.name)
        .fontSize(14)
        .fontWeight(this.selectedSceneId === scene.id ? 900 : FontWeight.Medium)
        .fontColor(Theme.text(this.uiMode))
        .maxLines(1)
        .layoutWeight(1)
      Text(`${scene.radius} 米`)
        .fontSize(10)
        .fontColor(Theme.sub(this.uiMode))
      if (this.selectedSceneId === scene.id) {
        Text('已选')
          .fontSize(9)
          .fontWeight(900)
          .fontColor(this.sectionColor('place'))
      }
    }
    .width('100%')
    .height(40)
    .alignItems(VerticalAlign.Center)
    .border({ width: { bottom: StyleConstants.HAIRLINE_HEIGHT }, color: Theme.rule(this.uiMode) })
    .onClick(() => {
      this.selectedSceneId = scene.id;
      this.sceneInput = scene.name;
      this.saveError = '';
    })
  }

  @Builder
  SceneCreator() {
    Column({ space: StyleConstants.SPACE_XS }) {
      Text(this.sceneEditingId === '' ? '以当前位置为中心新增' : '修改名称或范围')
        .fontSize(10)
        .fontColor(Theme.sub(this.uiMode))
        .width('100%')

      TextInput({
        placeholder: '地点名称，例如 实验室',
        text: this.sceneNameInput
      })
        .onChange((value: string) => {
          this.sceneNameInput = value;
          this.sceneError = '';
        })
        .fontSize(StyleConstants.FONT_BODY_SM)
        .fontColor(Theme.text(this.uiMode))
        .placeholderColor(Theme.sub(this.uiMode))
        .backgroundColor(Color.Transparent)
        .padding({ left: 0, right: 0 })
        .height(44)
        .width('100%')
      Column()
        .width('100%')
        .height(StyleConstants.HAIRLINE_HEIGHT)
        .backgroundColor(Theme.rule(this.uiMode))

      Row({ space: StyleConstants.SPACE_SM }) {
        TextInput({
          placeholder: '200',
          text: this.sceneRadiusInput
        })
          .type(InputType.Number)
          .onChange((value: string) => {
            this.sceneRadiusInput = value;
            this.sceneError = '';
          })
          .fontSize(StyleConstants.FONT_BODY_SM)
          .fontColor(Theme.text(this.uiMode))
          .placeholderColor(Theme.sub(this.uiMode))
          .backgroundColor(Color.Transparent)
          .padding({ left: 0, right: 0 })
          .height(44)
          .width(72)
        Text('米')
          .fontSize(12)
          .fontColor(Theme.sub(this.uiMode))
        Text(`范围 ${SCENE_MIN_RADIUS_METERS}–${SCENE_MAX_RADIUS_METERS} 米`)
          .fontSize(10)
          .fontColor(Theme.sub(this.uiMode))
          .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .border({ width: { bottom: StyleConstants.HAIRLINE_HEIGHT }, color: Theme.rule(this.uiMode) })

      if (this.sceneError !== '') {
        Text(this.sceneError)
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.alert(this.uiMode))
          .maxLines(3)
          .width('100%')
      }

      Row({ space: StyleConstants.SPACE_LG }) {
        Text('取消')
          .fontSize(StyleConstants.FONT_SECTION_INDEX)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.sub(this.uiMode))
          .height(StyleConstants.TOUCH_TARGET_MIN)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.closeSceneEditor();
          })
        Text(this.sceneBusy
          ? (this.sceneEditingId === '' ? '正在定位…' : '保存中…')
          : (this.sceneEditingId === '' ? '定位并保存' : '保存修改'))
          .fontSize(StyleConstants.FONT_SECTION_INDEX)
          .fontWeight(900)
          .fontColor(this.sceneBusy ? Theme.sub(this.uiMode) : Theme.text(this.uiMode))
          .decoration({ type: TextDecorationType.Underline })
          .height(StyleConstants.TOUCH_TARGET_MIN)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            if (!this.sceneBusy) {
              this.submitScene();
            }
          })
        Blank()
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ top: 6, bottom: 6 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  SaveBlock() {
    Column({ space: StyleConstants.SPACE_SM }) {
      if (this.saveWarning !== '') {
        // 非阻断提示：提醒已保存，只是投递（通知/围栏）暂未生效
        Text(this.saveWarning)
          .fontSize(StyleConstants.FONT_SECTION_INDEX)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.alert(this.uiMode))
          .maxLines(3)
          .width('100%')
          .padding({ left: 8, right: 8, top: 8, bottom: 8 })
          .backgroundColor(Theme.subtleBg(this.uiMode))
          .border({ width: { left: 3 }, color: Theme.alert(this.uiMode) })
      }
      if (this.saved && this.hasTimeWarning() && !notificationManager.isNotificationEnabledSync()) {
        Text('去开通知设置 ›')
          .fontSize(StyleConstants.FONT_SECTION_INDEX)
          .fontWeight(900)
          .fontColor(Theme.accent(this.uiMode))
          .height(StyleConstants.TOUCH_TARGET_MIN)
          .width('100%')
          .onClick(() => {
            this.openNotificationForSaved();
          })
      }
      if (this.saved && this.hasLocationWarning()) {
        // 地点 warning 的闭环入口：授权/开关恢复后立刻对账补注册围栏
        Text(this.locationWarningIsSwitchOff() ? '检查定位开关 ›' : '去开定位权限 ›')
          .fontSize(StyleConstants.FONT_SECTION_INDEX)
          .fontWeight(900)
          .fontColor(Theme.accent(this.uiMode))
          .height(StyleConstants.TOUCH_TARGET_MIN)
          .width('100%')
          .onClick(() => {
            this.askLocationForSave();
          })
      }
      if (this.saveError !== '') {
        Text(this.saveError)
          .fontSize(StyleConstants.FONT_BODY_SM)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.alert(this.uiMode))
          .maxLines(2)
          .width('100%')
      }
      if (this.saveError !== '' &&
        (this.saveErrorCode === 'LOCATION_PERMISSION_DENIED' ||
          this.saveErrorCode === 'LOCATION_SWITCH_OFF')) {
        Text(this.saveErrorCode === 'LOCATION_SWITCH_OFF' ? '检查定位开关 ›' : '允许定位权限 ›')
          .fontSize(StyleConstants.FONT_SECTION_INDEX)
          .fontWeight(900)
          .fontColor(Theme.accent(this.uiMode))
          .height(StyleConstants.TOUCH_TARGET_MIN)
          .width('100%')
          .onClick(() => {
            this.askLocationForSave();
          })
      }
      if (!this.saved) {
        Text('存草稿')
          .fontSize(StyleConstants.FONT_BODY_SM)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.sub(this.uiMode))
          .decoration({ type: TextDecorationType.Underline })
          .height(StyleConstants.TOUCH_TARGET_MIN)
          .width('100%')
          .textAlign(TextAlign.Center)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick(() => {
            this.saveDraftInPlace();
          })

        Row() {
          Text('保存提醒')
            .fontSize(StyleConstants.FONT_BODY)
            .fontWeight(900)
            .fontColor($r('app.color.archive_paper'))
          Blank()
          Text('→')
            .fontSize(StyleConstants.FONT_BODY)
            .fontWeight(900)
            .fontColor($r('app.color.archive_paper'))
        }
        .width('100%')
        .height(52)
        .padding({
          left: StyleConstants.SPACE_LG,
          right: StyleConstants.SPACE_LG
        })
        .backgroundColor($r('app.color.archive_ink'))
        .clickEffect({ level: ClickEffectLevel.MIDDLE, scale: 0.97 })
        .onClick(() => {
          this.save();
        })
      } else {
        Row() {
          Text('返回')
            .fontSize(StyleConstants.FONT_BODY)
            .fontWeight(900)
            .fontColor($r('app.color.archive_paper'))
          Blank()
          Text('→')
            .fontSize(StyleConstants.FONT_BODY)
            .fontWeight(900)
            .fontColor($r('app.color.archive_paper'))
        }
        .width('100%')
        .height(52)
        .padding({
          left: StyleConstants.SPACE_LG,
          right: StyleConstants.SPACE_LG
        })
        .backgroundColor($r('app.color.archive_ink'))
        .clickEffect({ level: ClickEffectLevel.MIDDLE, scale: 0.97 })
        .onClick(() => {
          this.pathStack.pop();
        })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .margin({ top: StyleConstants.SPACE_SECTION })
  }
}
