import { StyleConstants } from '../common/StyleConstants';
import { RouterConstants, ReminderDetailNavParam } from '../common/RouterConstants';
import { UiMode } from '../common/UiMode';
import { PaperStore } from '../common/PaperStore';
import { DraftStore } from '../common/DraftStore';
import { RefreshSignal } from '../common/RefreshSignal';
import { NotifyPref } from '../common/NotifyPref';
import { getAppServices } from '../app/AppServiceRegistry';
import { notificationManager } from '@kit.NotificationKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { Theme } from '../common/Theme';
import { TodayDashboard } from '../components/TodayDashboard';
import { ReminderListPage } from './ReminderListPage';
import { SettingsPage } from './SettingsPage';
import { ReminderDetailPage } from './ReminderDetailPage';
import { ReminderEditPage } from './ReminderEditPage';
import { DraftListPage } from './DraftListPage';
import { SceneManagePage } from './SceneManagePage';

/**
 * 应用唯一 @Entry 根页面：
 * Navigation + NavPathStack 组件导航体系（详情/编辑/设置为 NavDestination 子页，由 pageMap 注册）；
 * 主界面为三 Tab（今日/日程/设置）。日程页内含 列表/日历/课表 三种视图。
 *
 * TabBar 背景使用 Tabs 自带 barBackgroundColor。
 * 修复说明：原实现在 Stack 中于 Tabs 之上叠加了一个等高的不透明渐变块，
 * 它会遮住 TabBar 文字；现已移除，改由 Tabs 自身绘制底色。
 */
@Entry
@Component
struct Index {
  pathStack: NavPathStack = new NavPathStack();
  @State currentTabIndex: number = 0;

  @StorageLink('uiMode') uiMode: string = UiMode.JOURNAL;
  /** 点击提醒通知时由 EntryAbility 写入；消费后清空 */
  @StorageLink('ccPendingReminderId') @Watch('onPendingReminder') pendingReminderId: string = '';
  /** 防止启动/回前台连续触发补排 */
  private ensuringTimetable: boolean = false;

  aboutToAppear(): void {
    // 读回上次选择的界面模式（极简 / 手账）
    UiMode.init(getContext(this));
    PaperStore.init(getContext(this));
    DraftStore.init(getContext(this));
    RefreshSignal.ensure();
    NotifyPref.load(getContext(this));
    // 冷启动时 @Watch 不会触发，这里补一次；等 Navigation 完成首次挂载再跳
    setTimeout(() => {
      this.openPendingReminder();
    }, 0);
  }

  onPageShow(): void {
    // 课程表提醒是滚动窗口；启动/回前台补排本周和下周，台账持久化后重复调用安全
    this.ensureTimetableReminders();
    // 通知授权必须在页面真正显示后再请求（API 要求 loadContent 之后）；
    // 放在 aboutToAppear 里会早于窗口完成，可能让系统状态库停在错误状态。
    setTimeout(() => {
      this.ensureNotificationPermission();
    }, 0);
  }

  private async ensureTimetableReminders(): Promise<void> {
    if (this.ensuringTimetable) {
      return;
    }
    this.ensuringTimetable = true;
    try {
      const result = await getAppServices().timetableService.ensureUpcomingReminders();
      if (result.success && result.data !== undefined && result.data.createdCount > 0) {
        RefreshSignal.bump();
      }
    } catch (_) {
    } finally {
      this.ensuringTimetable = false;
    }
  }

  private onPendingReminder(): void {
    this.openPendingReminder();
  }

  private openPendingReminder(): void {
    const reminderId: string = this.pendingReminderId;
    if (reminderId === '') {
      return;
    }
    this.pendingReminderId = '';
    const param: ReminderDetailNavParam = new ReminderDetailNavParam(reminderId);
    const names: string[] = this.pathStack.getAllPathName();
    if (names.length > 0 && names[names.length - 1] === RouterConstants.PAGE_REMINDER_DETAIL) {
      this.pathStack.replacePathByName(RouterConstants.PAGE_REMINDER_DETAIL, param);
    } else {
      this.pathStack.pushPathByName(RouterConstants.PAGE_REMINDER_DETAIL, param);
    }
  }

  /**
   * 暖纸色导航：与画布同色，像同一张档案纸的页脚。
   * 选中 = 墨蓝绿文字 + 砖红小标记；未选中 = 次级灰文字。
   */
  @Builder
  tabItem(index: number, label: string) {
    Column({ space: 4 }) {
      Text(label)
        .fontSize(this.currentTabIndex === index ? 16 : 14)
        .fontWeight(this.currentTabIndex === index ? 900 : FontWeight.Medium)
        .fontColor(this.currentTabIndex === index
          ? Theme.text(this.uiMode)
          : Theme.sub(this.uiMode))
        .opacity(this.currentTabIndex === index ? 1 : 0.75)
      Column()
        .width(18)
        .height(3)
        .borderRadius(2)
        .backgroundColor(this.currentTabIndex === index
          ? Theme.accent(this.uiMode)
          : Color.Transparent)
    }
    .justifyContent(FlexAlign.Center)
    .width('100%')
    .height(StyleConstants.TAB_BAR_HEIGHT)
    // 三个 Tab 各自的顶边合成一条连续的暖灰细线，给导航一个轻边界
    .border({
      width: { top: StyleConstants.HAIRLINE_HEIGHT },
      color: Theme.rule(this.uiMode)
    })
  }

  @Builder
  pageMap(name: string) {
    if (name === RouterConstants.PAGE_REMINDER_DETAIL) {
      ReminderDetailPage({ pathStack: this.pathStack })
    } else if (name === RouterConstants.PAGE_REMINDER_EDIT) {
      ReminderEditPage({ pathStack: this.pathStack })
    } else if (name === RouterConstants.PAGE_DRAFT_LIST) {
      DraftListPage({ pathStack: this.pathStack })
    } else if (name === RouterConstants.PAGE_SCENE_MANAGE) {
      SceneManagePage({ pathStack: this.pathStack })
    } else if (name === RouterConstants.PAGE_SETTINGS) {
      NavDestination() {
        SettingsPage({ pathStack: this.pathStack })
      }
      .hideTitleBar(true)
    }
  }

  /** 首次启动时引导开启通知（只问一次）；提醒靠系统通知展示，关闭就收不到 */
  private async ensureNotificationPermission(): Promise<void> {
    try {
      if (notificationManager.isNotificationEnabledSync()) {
        return;
      }
      const prefs = await preferences.getPreferences(getContext(this), 'contextcue_ui');
      const asked = await prefs.get('notifyAsked', false) as boolean;
      if (asked) {
        return;
      }
      await prefs.put('notifyAsked', true);
      await prefs.flush();
      await notificationManager.requestEnableNotification(getContext(this) as common.UIAbilityContext);
    } catch (_) {
    }
  }

  build() {
    Navigation(this.pathStack) {
      Tabs({ index: this.currentTabIndex, barPosition: BarPosition.End }) {
        TabContent() {
          TodayDashboard({ pathStack: this.pathStack })
        }
        .tabBar(this.tabItem(0, '今日'))

        TabContent() {
          ReminderListPage({ pathStack: this.pathStack })
        }
        .tabBar(this.tabItem(1, '日程'))

        TabContent() {
          SettingsPage({ pathStack: this.pathStack, showBack: false })
        }
        .tabBar(this.tabItem(2, '设置'))
      }
      .barHeight(StyleConstants.TAB_BAR_HEIGHT)
      .barMode(BarMode.Fixed)
      // 左右滑不再切 Tab：日程页的课表要用左右滑翻周/翻日，
      // 而且斜向的竖向滚动会被 Tabs 误判成换页，直接跳到设置
      .scrollable(false)
      .barBackgroundColor(Theme.bg(this.uiMode))
      .onChange((index: number) => {
        this.currentTabIndex = index;
      })
      .width('100%')
      .height('100%')
    }
    .navDestination(this.pageMap)
    .mode(NavigationMode.Stack)
    .hideTitleBar(true)
    .backgroundColor(Theme.bg(this.uiMode))
  }
}
