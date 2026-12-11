import { StyleConstants } from '../common/StyleConstants';
import { UiMode } from '../common/UiMode';
import { Theme } from '../common/Theme';
import { RouterConstants, SceneManageNavParam } from '../common/RouterConstants';
import { BUILD_MODE_NAME } from '../../../../build/default/generated/profile/default/BuildProfile';
import { TopBar } from '../components/TopBar';
import { getAppServices } from '../app/AppServiceRegistry';
import { notificationManager } from '@kit.NotificationKit';
import { common } from '@kit.AbilityKit';
import { ensureNotificationEnabled } from '../common/NotificationPermission';
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { NotifyPref } from '../common/NotifyPref';
import { fileIo as fs } from '@kit.CoreFileKit';
import { LOCAL_AI_CONFIG_FILENAME } from '../ai/provider/LocalAIConfigReader';
import { AiConfigSheet } from '../components/AiConfigSheet';
import { ReminderStatus, TriggerType } from '../model/ReminderEnums';
import { CreateReminderInput } from '../model/CreateReminderInput';
import { LocationSceneService, SceneLocationState } from '../location/scene/LocationSceneService';

/**
 * 设置页 —— 整份报纸的「出版说明」（COLOPHON）。
 *
 * 不再使用纸片容器：层级完全由「悬挂大编号 + 栏目标题 + 粗细线 + 悬挂行」构成。
 * 编号以低不透明度压在左边距，正文行与标题对齐，形成真正的编辑式两栏结构。
 */

@Component
struct SettingToggleRow {
  @Prop label: string = '';
  @Prop desc: string = '';
  @Prop initialOn: boolean = false;
  @State isOn: boolean = false;
  @StorageLink('uiMode') uiMode: string = UiMode.JOURNAL;

  aboutToAppear(): void {
    this.isOn = this.initialOn;
  }

  build() {
    Row({ space: StyleConstants.SPACE_MD }) {
      Column({ space: 2 }) {
        Text(this.label)
          .fontSize(StyleConstants.FONT_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
        if (this.desc !== '') {
          Text(this.desc)
            .fontSize(StyleConstants.FONT_SECTION_INDEX)
            .fontColor(Theme.sub(this.uiMode))
            .maxLines(2)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Toggle({ type: ToggleType.Switch, isOn: this.isOn })
        .onChange((value: boolean) => {
          this.isOn = value;
        })
    }
    .width('100%')
    .padding({
      top: StyleConstants.SPACE_MD,
      bottom: StyleConstants.SPACE_MD
    })
    .alignItems(VerticalAlign.Center)
  }
}

@Component
struct SettingValueRow {
  @StorageLink('uiMode') uiMode: string = UiMode.JOURNAL;
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop desc: string = '';

  build() {
    Row({ space: StyleConstants.SPACE_MD }) {
      Column({ space: 2 }) {
        Text(this.label)
          .fontSize(StyleConstants.FONT_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
        if (this.desc !== '') {
          Text(this.desc)
            .fontSize(StyleConstants.FONT_SECTION_INDEX)
            .fontColor(Theme.sub(this.uiMode))
            .maxLines(2)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.value)
        .fontSize(StyleConstants.FONT_BODY)
        .fontWeight(900)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
    }
    .width('100%')
    .padding({
      top: StyleConstants.SPACE_MD,
      bottom: StyleConstants.SPACE_MD
    })
    .alignItems(VerticalAlign.Center)
  }
}

@Component
export struct SettingsPage {
  pathStack: NavPathStack = new NavPathStack();
  /** 作为底部 Tab 使用时隐藏返回按钮 */
  @Prop showBack: boolean = true;
  @StorageLink('uiMode') uiMode: string = UiMode.JOURNAL;
  /** 系统通知是否已开启（提醒代理发布的前提） */
  @State notificationEnabled: boolean = true;
  /** 应用内「时间提醒」总开关；只管系统时间代理，不影响地点围栏 */
  @State notifyOn: boolean = true;
  /** AI 配置弹层与当前是否已配置 */
  @State showAiConfig: boolean = false;
  @State aiConfigured: boolean = false;
  /** 当前进程实际注入的是否为真实模型（Fake 样例不算） */
  @State aiRunning: boolean = false;
  /** 定位权限/开关状态与已保存的场景数 */
  @State locationState: SceneLocationState = SceneLocationState.PERMISSION_DENIED;
  @State sceneCount: number = 0;
  /** 同时激活的地点/时间+地点提醒数量，用于围栏上限提示 */
  @State activeLocationCount: number = 0;

  aboutToAppear(): void {
    this.notificationEnabled = notificationManager.isNotificationEnabledSync();
    this.notifyOn = NotifyPref.enabled();
    this.aiConfigured = this.aiConfigExists();
    this.aiRunning = this.aiRuntimeConfigured();
    this.refreshLocation();
  }

  private sceneService(): LocationSceneService | undefined {
    try {
      return getAppServices().sceneService;
    } catch (_) {
      return undefined;
    }
  }

  /** 从系统设置回来后重新读一次，避免状态一直停在“未允许” */
  private async refreshLocation(): Promise<void> {
    const service: LocationSceneService | undefined = this.sceneService();
    if (service === undefined) {
      return;
    }
    try {
      this.locationState = await service.state();
      this.sceneCount = (await service.list()).length;
      const all = await getAppServices().reminderService.findAll();
      if (all.success && all.data !== undefined) {
        let active: number = 0;
        for (let i = 0; i < all.data.length; i++) {
          const reminder = all.data[i];
          if (reminder.status === ReminderStatus.ACTIVE &&
            (reminder.triggerType === TriggerType.LOCATION || reminder.triggerType === TriggerType.BOTH)) {
            active++;
          }
        }
        this.activeLocationCount = active;
      }
    } catch (_) {
    }
  }

  private locationStateLabel(): string {
    if (this.locationState === SceneLocationState.READY) {
      return '已允许';
    }
    if (this.locationState === SceneLocationState.LOCATION_OFF) {
      return '定位已关闭';
    }
    return '未允许';
  }

  private async askLocation(): Promise<void> {
    const service: LocationSceneService | undefined = this.sceneService();
    if (service === undefined) {
      this.getUIContext().getPromptAction().showToast({ message: '当前运行模式不支持地点提醒' });
      return;
    }
    try {
      await service.requestPermission();
    } catch (_) {
    }
    await this.refreshLocation();
    if (this.locationState === SceneLocationState.READY) {
      this.getUIContext().getPromptAction().showToast({ message: '已允许定位' });
      return;
    }
    this.getUIContext().getPromptAction().showToast({
      message: this.locationState === SceneLocationState.LOCATION_OFF
        ? '请打开系统定位开关'
        : '请到系统设置里允许 ContextCue 的位置信息'
    });
  }

  private aiConfigExists(): boolean {
    try {
      return fs.accessSync(`${getContext(this).filesDir}/${LOCAL_AI_CONFIG_FILENAME}`);
    } catch (_) {
      return false;
    }
  }

  private aiRuntimeConfigured(): boolean {
    try {
      return getAppServices().aiConfigured;
    } catch (_) {
      return false;
    }
  }

  /** 开关切换：关掉时清掉已排期的系统提醒；打开时补排现有待办 */
  private async toggleNotify(on: boolean): Promise<void> {
    if (!on) {
      this.notifyOn = false;
      await NotifyPref.save(getContext(this), false);
      try {
        await reminderAgentManager.cancelAllReminders();
      } catch (_) {
      }
      this.getUIContext().getPromptAction().showToast({ message: '已关闭时间提醒' });
      return;
    }
    // 打开前先确认系统通知权限
    this.notificationEnabled = notificationManager.isNotificationEnabledSync();
    if (!this.notificationEnabled) {
      await this.askNotification();
      this.notificationEnabled = notificationManager.isNotificationEnabledSync();
      if (!this.notificationEnabled) {
        this.notifyOn = false;
        this.getUIContext().getPromptAction().showToast({ message: '需要先允许 ContextCue 的通知' });
        return;
      }
    }
    this.notifyOn = true;
    await NotifyPref.save(getContext(this), true);
    await this.rescheduleActive();
    this.getUIContext().getPromptAction().showToast({ message: '已开启时间提醒' });
  }

  /** 重新把当前待办排进系统提醒代理（只排未来的时间提醒） */
  private async rescheduleActive(): Promise<void> {
    const services = getAppServices();
    const result = await services.reminderService.findAll();
    if (result.success && result.data !== undefined) {
      for (let i = 0; i < result.data.length; i++) {
        const r = result.data[i];
        // 总开关只管时间提醒；地点围栏由每条提醒自己的启用/禁用管理
        if (r.status !== ReminderStatus.ACTIVE || r.triggerType !== TriggerType.TIME ||
          r.triggerTime === undefined || r.triggerTime <= Date.now()) {
          continue;
        }
        const input: CreateReminderInput = {
          content: r.content,
          triggerType: r.triggerType,
          triggerTime: r.triggerTime,
          leadMinutes: r.leadMinutes,
          sceneId: r.sceneId,
          sceneName: r.sceneName,
          locationTriggerMode: r.locationTriggerMode,
          source: r.source
        };
        await services.reminderService.update(r.id, input);
      }
    }
    await services.timetableService.ensureUpcomingReminders();
  }

  /** 设置页的「系统通知」入口：未开启先尝试授权，已开启直接跳到系统通知设置 */
  private async openNotificationSettingsPage(): Promise<void> {
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.notificationEnabled = notificationManager.isNotificationEnabledSync();
    if (this.notificationEnabled) {
      try {
        await notificationManager.openNotificationSettings(context);
      } catch (_) {
      }
      return;
    }
    const enabled: boolean = await ensureNotificationEnabled(context);
    this.notificationEnabled = notificationManager.isNotificationEnabledSync();
    if (enabled) {
      this.getUIContext().getPromptAction().showToast({ message: '已开启通知' });
      return;
    }
    this.getUIContext().getPromptAction().showToast({ message: '请在系统设置中允许 ContextCue 的通知' });
  }

  /** 打开系统通知授权；回到设置页时再同步一次状态 */
  private async askNotification(): Promise<void> {
    if (this.notificationEnabled) {
      return;
    }
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const enabled: boolean = await ensureNotificationEnabled(context);
    this.notificationEnabled = notificationManager.isNotificationEnabledSync();
    if (enabled) {
      this.getUIContext().getPromptAction().showToast({ message: '已开启通知' });
      return;
    }
    this.getUIContext().getPromptAction().showToast({ message: '请在系统设置中允许 ContextCue 的通知' });
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
    Column() {
      TopBar({
        title: '设置',
        showBack: this.showBack,
        onBack: () => {
          this.pathStack.pop();
        }
      })
      Scroll() {
        Column() {
          this.MastheadBlock()
          this.ModeSection()
          this.ReminderSection()
          this.ContextSection()
          this.AiSection()
          this.AboutSection()
          this.FooterBlock()
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding({
          left: StyleConstants.PAGE_PADDING_H,
          right: StyleConstants.PAGE_PADDING_H,
          top: StyleConstants.SPACE_LG,
          bottom: StyleConstants.SPACE_XXXL
        })
      }
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.bg(this.uiMode))
    .onVisibleAreaChange([0.0, 1.0], (isVisible: boolean) => {
      if (isVisible) {
        this.refreshLocation();
        this.notificationEnabled = notificationManager.isNotificationEnabledSync();
      }
    })

      if (this.showAiConfig) {
        AiConfigSheet({
          onClose: () => {
            this.showAiConfig = false;
            this.aiConfigured = this.aiConfigExists();
            this.aiRunning = this.aiRuntimeConfigured();
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  /** 界面模式：极简 / 手账 */
  @Builder
  ModeSection() {
    Column({ space: 8 }) {
      Row() {
        Text('界面模式')
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.text(this.uiMode))
        Blank()
        Text(this.uiMode === UiMode.MINIMAL ? '极简' : '手账')
          .fontSize(11)
          .fontColor(Theme.sub(this.uiMode))
      }
      .width('100%')

      Row({ space: 8 }) {
        this.ModeOption('极简', UiMode.MINIMAL)
        this.ModeOption('手账', UiMode.JOURNAL)
      }
      .width('100%')
    }
    .width('100%')
    .margin({ top: StyleConstants.SPACE_SECTION })
  }

  @Builder
  ModeOption(label: string, mode: string) {
    Column() {
      Text(label)
        .fontSize(14)
        .fontWeight(900)
        .fontColor(this.uiMode === mode ? Theme.bg(this.uiMode) : Theme.text(this.uiMode))
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
    .justifyContent(FlexAlign.Center)
    .padding({ left: 12, right: 12, top: 12, bottom: 12 })
    .backgroundColor(this.uiMode === mode ? Theme.text(this.uiMode) : Theme.surface(this.uiMode))
    .borderRadius({
      topLeft: 0,
      topRight: 10,
      bottomLeft: 0,
      bottomRight: 10
    })
    .border({
      width: this.uiMode === mode ? 0 : 1,
      color: Theme.rule(this.uiMode)
    })
    .onClick(() => {
      UiMode.setMode(getContext(this), mode);
    })
  }

  @Builder
  MastheadBlock() {
    Column({ space: 6 }) {
      Row({ space: 10 }) {
        Column()
          .width(8)
          .height(30)
          .backgroundColor(this.uiMode === UiMode.JOURNAL
            ? $r('app.color.accent_mint')
            : Theme.text(this.uiMode))
        Text('设置')
          .fontSize(30)
          .fontWeight(900)
          .fontColor(Theme.text(this.uiMode))
        Blank()
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Column()
        .width('100%')
        .height(StyleConstants.RULE_HEAVY)
        .backgroundColor(Theme.text(this.uiMode))
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  /** 悬挂大编号 + 栏目标题 + 中粗线；行内容与标题左对齐 */
  @Builder
  SectionHeader(no: string, title: string) {
    Row({ space: StyleConstants.SPACE_MD }) {
      Text(no)
        .fontSize(StyleConstants.FONT_DISPLAY)
        .fontWeight(900)
        .fontColor($r('app.color.text_primary'))
        .opacity(0.18)
        .width(48)
      Column({ space: StyleConstants.SPACE_XS }) {
        Text(title)
          .fontSize(StyleConstants.FONT_TITLE_LG)
          .fontWeight(900)
          .fontColor($r('app.color.text_primary'))
        Column()
          .width('100%')
          .height(StyleConstants.RULE_MEDIUM)
          .backgroundColor($r('app.color.text_primary'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({
      top: StyleConstants.SPACE_SECTION,
      bottom: StyleConstants.SPACE_XS
    })
  }

  @Builder
  Rule() {
    Column()
      .width('100%')
      .height(StyleConstants.HAIRLINE_HEIGHT)
      .backgroundColor($r('app.color.border_subtle'))
  }

  @Builder
  ReminderSection() {
    Column() {
      this.SectionHeader('01', '提醒偏好')
      Column() {
        Row({ space: StyleConstants.SPACE_MD }) {
          Column({ space: 2 }) {
            Text('时间提醒')
              .fontSize(StyleConstants.FONT_BODY)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text(this.notifyOn
              ? (this.notificationEnabled
                ? '到点由系统弹出通知'
                : '系统通知未开启：点这里去开启')
              : '已关闭：时间提醒不再排入系统；地点提醒不受影响')
              .fontSize(StyleConstants.FONT_SECTION_INDEX)
              .fontColor(!this.notifyOn || this.notificationEnabled
                ? Theme.sub(this.uiMode)
                : Theme.alert(this.uiMode))
              .maxLines(2)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Toggle({ type: ToggleType.Switch, isOn: this.notifyOn })
            .selectedColor(Theme.accent(this.uiMode))
            .onChange((isOn: boolean) => {
              this.toggleNotify(isOn);
            })
        }
        .width('100%')
        .padding({
          top: StyleConstants.SPACE_MD,
          bottom: StyleConstants.SPACE_MD
        })
        .alignItems(VerticalAlign.Center)

        Row({ space: StyleConstants.SPACE_MD }) {
          Column({ space: 2 }) {
            Text('系统通知')
              .fontSize(StyleConstants.FONT_BODY)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text(this.notificationEnabled
              ? '已开启，点这里可调整横幅、声音等'
              : '未开启：到点提醒不会弹出，点这里去开启')
              .fontSize(StyleConstants.FONT_SECTION_INDEX)
              .fontColor(this.notificationEnabled ? Theme.sub(this.uiMode) : Theme.alert(this.uiMode))
              .maxLines(2)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text(this.notificationEnabled ? '已开启' : '去开启 ›')
            .fontSize(StyleConstants.FONT_BODY_SM)
            .fontWeight(900)
            .fontColor(this.notificationEnabled ? Theme.accent(this.uiMode) : Theme.alert(this.uiMode))
            .maxLines(1)
        }
        .width('100%')
        .padding({
          top: StyleConstants.SPACE_MD,
          bottom: StyleConstants.SPACE_MD
        })
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.openNotificationSettingsPage();
        })
        this.Rule()
        // 免打扰由系统统一管理，这里不再放一个不起作用的假设置
      }
      .width('100%')
      .padding({ left: 60 })
    }
    .width('100%')
  }

  @Builder
  ContextSection() {
    Column() {
      this.SectionHeader('02', '情境与权限')
      Column() {
        Row({ space: StyleConstants.SPACE_MD }) {
          Column({ space: 2 }) {
            Text('地点权限')
              .fontSize(StyleConstants.FONT_BODY)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text(this.locationState === SceneLocationState.READY
              ? '地点提醒会用精确位置判断是否到达'
              : '地点提醒需要精确位置：点这里去开启')
              .fontSize(StyleConstants.FONT_SECTION_INDEX)
              .fontColor(this.locationState === SceneLocationState.READY
                ? Theme.sub(this.uiMode)
                : Theme.alert(this.uiMode))
              .maxLines(2)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text(this.locationStateLabel())
            .fontSize(StyleConstants.FONT_BODY_SM)
            .fontWeight(900)
            .fontColor(this.locationState === SceneLocationState.READY
              ? Theme.accent(this.uiMode)
              : Theme.alert(this.uiMode))
            .maxLines(1)
        }
        .width('100%')
        .padding({
          top: StyleConstants.SPACE_MD,
          bottom: StyleConstants.SPACE_MD
        })
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.askLocation();
        })
        this.Rule()

        Row({ space: StyleConstants.SPACE_MD }) {
          Column({ space: 2 }) {
            Text('地点管理')
              .fontSize(StyleConstants.FONT_BODY)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text(this.sceneCount === 0
              ? '提前用当前位置保存常去地点，新建提醒时直接选择'
              : `已保存 ${this.sceneCount} 个地点` +
                (this.activeLocationCount > 0 ? `，同时激活 ${this.activeLocationCount} 条` : ''))
              .fontSize(StyleConstants.FONT_SECTION_INDEX)
              .fontColor(Theme.sub(this.uiMode))
              .maxLines(2)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text('去管理 ›')
            .fontSize(StyleConstants.FONT_BODY_SM)
            .fontWeight(900)
            .fontColor(Theme.accent(this.uiMode))
            .maxLines(1)
        }
        .width('100%')
        .padding({
          top: StyleConstants.SPACE_MD,
          bottom: StyleConstants.SPACE_MD
        })
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.pathStack.pushPathByName(RouterConstants.PAGE_SCENE_MANAGE,
            new SceneManageNavParam('settings'));
        })

        if (this.activeLocationCount >= 90) {
          Text('同时激活的地点提醒接近系统围栏上限（约 100 条），建议暂停不用的地点提醒。')
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor(Theme.alert(this.uiMode))
            .maxLines(3)
            .width('100%')
            .padding({ bottom: StyleConstants.SPACE_XS })
        }

        Text('到达保存过的地点时由系统提醒；地点与界面设置会保存在本机。')
          .fontSize(10)
          .fontColor(Theme.sub(this.uiMode))
          .maxLines(3)
          .padding({ bottom: StyleConstants.SPACE_MD })
      }
      .width('100%')
      .padding({ left: 60 })
    }
    .width('100%')
  }

  @Builder
  AiSection() {
    Column() {
      // 发布构建不激活大模型解析：整个 AI 配置区块隐藏（智能解析离线可用，无需配置）
      if ((BUILD_MODE_NAME as string) !== 'release') {
      this.SectionHeader('03', 'AI 与辅助')
      Column() {
        Row({ space: StyleConstants.SPACE_MD }) {
          Column({ space: 2 }) {
            Text('AI 配置')
              .fontSize(StyleConstants.FONT_BODY)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text(this.aiRunning
              ? '已配置真实模型'
              : this.aiConfigured
                ? '已保存配置，重启应用后生效'
                : '未配置：自然语言解析不可用，可手动填写')
              .fontSize(StyleConstants.FONT_SECTION_INDEX)
              .fontColor(Theme.sub(this.uiMode))
              .maxLines(2)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text(this.aiConfigured ? '修改 ›' : '去配置 ›')
            .fontSize(StyleConstants.FONT_BODY)
            .fontWeight(900)
            .fontColor(Theme.accent(this.uiMode))
            .maxLines(1)
        }
        .width('100%')
        .padding({
          top: StyleConstants.SPACE_MD,
          bottom: StyleConstants.SPACE_MD
        })
        .alignItems(VerticalAlign.Center)
        .onClick(() => {
          this.showAiConfig = true;
        })

        // AI 生成内容显式标识：说明自然语言解析的结果由 AI 生成，须经用户确认
        Text('本功能的解析结果由第三方大模型（AI）生成，仅供预填参考，须经您确认后才会创建提醒。')
          .fontSize(StyleConstants.FONT_SECTION_INDEX)
          .fontColor(Theme.sub(this.uiMode))
          .maxLines(3)
          .width('100%')
          .padding({ bottom: StyleConstants.SPACE_MD })
      }
      .width('100%')
      .padding({ left: 60 })
      }
    }
    .width('100%')
  }

  /** AI 区块仅在调试构建显示：发布构建的「关于」编号跟着顺延，不能写死 */
  private aboutSectionNumber(): string {
    return (BUILD_MODE_NAME as string) === 'release' ? '03' : '04';
  }

  @Builder
  AboutSection() {
    Column() {
      this.SectionHeader(this.aboutSectionNumber(), '关于 ContextCue')
      Column() {
        SettingValueRow({
          label: '版本',
          desc: '',
          value: '0.1.0'
        })
        SettingValueRow({
          label: '数据保存',
          desc: '提醒、课表、界面、地点与 AI 配置都会保留',
          value: '本机'
        })
      }
      .width('100%')
      .padding({ left: 60 })
    }
    .width('100%')
  }

  @Builder
  FooterBlock() {
    Column({ space: StyleConstants.SPACE_XS }) {
      Column()
        .width('100%')
        .height(StyleConstants.RULE_MEDIUM)
        .backgroundColor($r('app.color.text_primary'))
        .margin({ bottom: StyleConstants.SPACE_MD })

      Text('界面与地点设置保存在本机')
        .fontSize(StyleConstants.FONT_SECTION_INDEX)
        .fontColor($r('app.color.text_secondary'))
        .opacity(0.8)
        .textAlign(TextAlign.Center)
    }
    .alignItems(HorizontalAlign.Center)
    .width('100%')
    .margin({ top: StyleConstants.SPACE_SECTION })
  }
}
