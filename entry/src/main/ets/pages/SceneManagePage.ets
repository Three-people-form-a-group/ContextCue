import { promptAction } from '@kit.ArkUI';
import { StyleConstants } from '../common/StyleConstants';
import { UiMode } from '../common/UiMode';
import { Theme } from '../common/Theme';
import { TopBar } from '../components/TopBar';
import { getAppServices } from '../app/AppServiceRegistry';
import { Scene } from '../model/Scene';
import {
  LocationSceneService,
  SceneLocationState,
  SceneUpdateResult
} from '../location/scene/LocationSceneService';
import { SCENE_MAX_RADIUS_METERS, SCENE_MIN_RADIUS_METERS } from '../location/scene/SceneCatalog';

/**
 * 地点管理：不依赖创建提醒，提前用当前位置保存常去地点。
 *
 * 新建提醒时在编辑台直接选择；这里负责新增、改名、删除和定位权限状态。
 * 删除被提醒引用的地点会被 SceneCatalog 拒绝，页面给出可理解的原因。
 */
@Component
export struct SceneManagePage {
  pathStack: NavPathStack = new NavPathStack();
  @StorageLink('uiMode') uiMode: string = UiMode.JOURNAL;
  @State scenes: Scene[] = [];
  @State loadError: string = '';
  @State locationState: SceneLocationState = SceneLocationState.PERMISSION_DENIED;
  @State showCreator: boolean = false;
  @State editingId: string = '';
  @State nameInput: string = '';
  @State radiusInput: string = '200';
  @State busy: boolean = false;
  @State errorText: string = '';

  aboutToAppear(): void {
    this.load();
  }

  private sceneService(): LocationSceneService | undefined {
    try {
      return getAppServices().sceneService;
    } catch (_) {
      return undefined;
    }
  }

  private async load(): Promise<void> {
    const service = this.sceneService();
    if (service === undefined) {
      this.loadError = '当前运行模式不支持地点提醒';
      return;
    }
    try {
      this.scenes = await service.list();
      this.locationState = await service.state();
      this.loadError = '';
    } catch (_) {
      this.loadError = '读取地点失败，请稍后重试';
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

  private locationStateDesc(): string {
    if (this.locationState === SceneLocationState.READY) {
      return '可以用当前位置新增地点';
    }
    if (this.locationState === SceneLocationState.LOCATION_OFF) {
      return '系统定位开关没开，点这里去处理';
    }
    return '新增地点前需要允许精确位置，点这里去开启';
  }

  private async askPermission(): Promise<void> {
    const service = this.sceneService();
    if (service === undefined) {
      return;
    }
    try {
      await service.requestPermission();
    } catch (_) {
    }
    await this.load();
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

  private beginCreate(): void {
    this.showCreator = true;
    this.editingId = '';
    this.nameInput = '';
    this.radiusInput = '200';
    this.errorText = '';
  }

  private beginEdit(scene: Scene): void {
    this.showCreator = true;
    this.editingId = scene.id;
    this.nameInput = scene.name;
    this.radiusInput = `${scene.radius}`;
    this.errorText = '';
  }

  private closeCreator(): void {
    this.showCreator = false;
    this.editingId = '';
    this.errorText = '';
  }

  private submit(): void {
    const name: string = this.nameInput.trim();
    if (name === '') {
      this.errorText = '先给这个地点起个名字';
      return;
    }
    const radius: number = Number.parseInt(this.radiusInput, 10);
    if (!Number.isFinite(radius) || radius < SCENE_MIN_RADIUS_METERS || radius > SCENE_MAX_RADIUS_METERS) {
      this.errorText = `范围需要 ${SCENE_MIN_RADIUS_METERS}–${SCENE_MAX_RADIUS_METERS} 米`;
      return;
    }
    if (this.editingId !== '') {
      this.saveEdit(name, radius);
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
      this.saveNew(name, radius);
      return;
    }
    this.getUIContext().getPromptAction().showDialog({
      title: '已有同名地点',
      message: `已经有一个叫「${name}」的地点。保存后两个地点会同时存在，编辑提醒时需要按范围区分。仍要新建吗？`,
      buttons: [
        { text: '取消', color: $r('app.color.text_secondary') },
        { text: '仍然新建', color: $r('app.color.detail_ink') }
      ]
    }).then((res: promptAction.ShowDialogSuccessResponse) => {
      if (res.index === 1) {
        this.saveNew(name, radius);
      }
    }).catch(() => {
    });
  }

  private async saveNew(name: string, radius: number): Promise<void> {
    const service = this.sceneService();
    if (service === undefined) {
      this.errorText = '当前运行模式不支持地点提醒';
      return;
    }
    this.busy = true;
    this.errorText = '';
    try {
      const scene: Scene = await service.createHere(name, radius);
      await this.load();
      this.closeCreator();
      this.getUIContext().getPromptAction().showToast({ message: `已保存地点「${scene.name}」` });
    } catch (error) {
      this.errorText = this.sceneErrorMessage(error);
    } finally {
      this.busy = false;
    }
  }

  private async saveEdit(name: string, radius: number): Promise<void> {
    const service = this.sceneService();
    if (service === undefined) {
      this.errorText = '当前运行模式不支持地点提醒';
      return;
    }
    this.busy = true;
    this.errorText = '';
    try {
      const outcome: SceneUpdateResult = await service.updateScene(this.editingId, name, radius);
      await this.load();
      this.closeCreator();
      this.getUIContext().getPromptAction().showToast({
        message: outcome.remindersSynced ? '已修改地点' : '地点已更新，部分提醒未能同步'
      });
    } catch (error) {
      this.errorText = this.mutationErrorMessage(error);
    } finally {
      this.busy = false;
    }
  }

  private confirmDelete(scene: Scene): void {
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
    const service = this.sceneService();
    if (service === undefined) {
      return;
    }
    try {
      await service.deleteScene(scene.id);
      await this.load();
      this.getUIContext().getPromptAction().showToast({ message: '已删除地点' });
    } catch (error) {
      this.getUIContext().getPromptAction().showToast({ message: this.mutationErrorMessage(error) });
    }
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

  private mutationErrorMessage(error: Object | undefined): string {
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

  build() {
    NavDestination() {
      Column() {
        TopBar({
          title: '地点管理',
          showBack: true,
          onBack: () => {
            this.pathStack.pop();
          }
        })
        Scroll() {
          Column() {
            this.MastheadBlock()
            this.PermissionBlock()
            this.ListBlock()
            if (this.showCreator) {
              this.CreatorBlock()
            } else {
              this.AddBlock()
            }
            Text('地点提醒需要 ContextCue 保持运行；应用被彻底关闭后，进入地点不会弹出提醒。')
              .fontSize(9)
              .fontColor(Theme.sub(this.uiMode))
              .opacity(0.8)
              .maxLines(3)
              .width('100%')
              .margin({ top: StyleConstants.SPACE_MD })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({
            left: StyleConstants.PAGE_PADDING_H,
            right: StyleConstants.PAGE_PADDING_H,
            top: StyleConstants.SPACE_LG,
            bottom: StyleConstants.SPACE_XXL
          })
        }
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .layoutWeight(1)
        .width('100%')
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Theme.bg(this.uiMode))
    }
    .hideTitleBar(true)
    .onVisibleAreaChange([0.0, 1.0], (isVisible: boolean) => {
      if (isVisible) {
        this.load();
      }
    })
  }

  @Builder
  MastheadBlock() {
    Column({ space: 6 }) {
      Row({ space: 10 }) {
        Column()
          .width(8)
          .height(30)
          .backgroundColor(this.uiMode === UiMode.JOURNAL ? $r('app.color.accent_sage') : Theme.text(this.uiMode))
        Text('地点')
          .fontSize(30)
          .fontWeight(900)
          .fontColor(Theme.text(this.uiMode))
        Blank()
        Text(`${this.scenes.length} 个`)
          .fontSize(11)
          .fontColor(Theme.sub(this.uiMode))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Column()
        .width('100%')
        .height(StyleConstants.RULE_HEAVY)
        .backgroundColor(Theme.text(this.uiMode))
    }
    .width('100%')
  }

  @Builder
  PermissionBlock() {
    Row({ space: StyleConstants.SPACE_MD }) {
      Column({ space: 2 }) {
        Text('定位权限')
          .fontSize(StyleConstants.FONT_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Text(this.locationStateDesc())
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
    .border({ width: { bottom: StyleConstants.HAIRLINE_HEIGHT }, color: Theme.rule(this.uiMode) })
    .margin({ top: StyleConstants.SPACE_MD })
    .onClick(() => {
      this.askPermission();
    })
  }

  @Builder
  ListBlock() {
    Column() {
      Row({ space: StyleConstants.SPACE_SM }) {
        Text('已保存地点')
          .fontSize(StyleConstants.FONT_SECTION_INDEX)
          .fontWeight(900)
          .fontColor(Theme.text(this.uiMode))
          .letterSpacing(1)
        Blank()
        Text('站在地点上新增，才能取到坐标')
          .fontSize(9)
          .fontColor(Theme.sub(this.uiMode))
      }
      .width('100%')
      .padding({ top: StyleConstants.SPACE_LG, bottom: StyleConstants.SPACE_SM })
      .alignItems(VerticalAlign.Center)

      if (this.loadError !== '') {
        Text(this.loadError)
          .fontSize(StyleConstants.FONT_SECTION_INDEX)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.alert(this.uiMode))
          .width('100%')
          .padding({ bottom: StyleConstants.SPACE_SM })
      }

      if (this.scenes.length === 0) {
        Text('还没有保存地点。站在要提醒的位置，点下面的按钮新增。')
          .fontSize(StyleConstants.FONT_BODY_SM)
          .fontColor(Theme.sub(this.uiMode))
          .width('100%')
          .padding({ top: StyleConstants.SPACE_MD, bottom: StyleConstants.SPACE_MD })
      } else {
        ForEach(this.scenes, (scene: Scene) => {
          this.SceneRow(scene)
        }, (scene: Scene) => `${scene.id}-${scene.name}-${scene.radius}`)
      }
    }
    .width('100%')
  }

  @Builder
  SceneRow(scene: Scene) {
    Row({ space: StyleConstants.SPACE_SM }) {
      Column({ space: 2 }) {
        Text(scene.name)
          .fontSize(16)
          .fontWeight(900)
          .fontColor(Theme.text(this.uiMode))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${scene.radius} 米`)
          .fontSize(10)
          .fontColor(Theme.sub(this.uiMode))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Text('改名')
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor(Theme.ink(this.uiMode))
        .decoration({ type: TextDecorationType.Underline })
        .height(32)
        .padding({ left: 6, right: 6 })
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.beginEdit(scene);
        })
      Text('删除')
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor(Theme.alert(this.uiMode))
        .decoration({ type: TextDecorationType.Underline })
        .height(32)
        .padding({ left: 6, right: 6 })
        .textAlign(TextAlign.Center)
        .onClick(() => {
          this.confirmDelete(scene);
        })
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Center)
    .border({ width: { bottom: StyleConstants.HAIRLINE_HEIGHT }, color: Theme.rule(this.uiMode) })
  }

  @Builder
  AddBlock() {
    Row() {
      Text('＋ 用当前位置新增地点')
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
    .margin({ top: StyleConstants.SPACE_LG })
    .alignItems(VerticalAlign.Center)
    .onClick(() => {
      this.beginCreate();
    })
  }

  @Builder
  CreatorBlock() {
    Column({ space: StyleConstants.SPACE_XS }) {
      Text(this.editingId === '' ? '新增地点' : '修改地点')
        .fontSize(10)
        .fontColor(Theme.sub(this.uiMode))
        .width('100%')

      TextInput({
        placeholder: '地点名称，例如 实验室',
        text: this.nameInput
      })
        .onChange((value: string) => {
          this.nameInput = value;
          this.errorText = '';
        })
        .fontSize(StyleConstants.FONT_BODY)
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
          text: this.radiusInput
        })
          .type(InputType.Number)
          .onChange((value: string) => {
            this.radiusInput = value;
            this.errorText = '';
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

      if (this.errorText !== '') {
        Text(this.errorText)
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
            this.closeCreator();
          })
        Text(this.busy
          ? (this.editingId === '' ? '正在定位…' : '保存中…')
          : (this.editingId === '' ? '定位并保存' : '保存修改'))
          .fontSize(StyleConstants.FONT_SECTION_INDEX)
          .fontWeight(900)
          .fontColor(this.busy ? Theme.sub(this.uiMode) : Theme.text(this.uiMode))
          .decoration({ type: TextDecorationType.Underline })
          .height(StyleConstants.TOUCH_TARGET_MIN)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            if (!this.busy) {
              this.submit();
            }
          })
        Blank()
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ top: StyleConstants.SPACE_LG, bottom: StyleConstants.SPACE_LG })
    .alignItems(HorizontalAlign.Start)
  }
}
