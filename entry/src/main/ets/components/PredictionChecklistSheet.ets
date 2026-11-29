import { Scene } from '../model/Scene';
import { getAppServices } from '../app/AppServiceRegistry';
import { PredictionService } from '../prediction/PredictionService';
import { StyleConstants } from '../common/StyleConstants';
import { Theme } from '../common/Theme';
import { UiMode } from '../common/UiMode';

/**
 * 准备清单编辑弹层（确认稿 §4.1）：按场景维护"去这儿常带什么"。
 * 物品一行一个；保存时 trim、去空、去重（由 ChecklistStore 统一规范化）。
 * 只依赖 PredictionService 门面，挂载点在设置页。
 */
@Component
export struct PredictionChecklistSheet {
  scenes: Scene[] = [];
  onClose: () => void = () => {};
  @StorageLink('uiMode') uiMode: string = UiMode.JOURNAL;
  @State private selectedSceneId: string = '';
  @State private itemsText: string = '';
  @State private saved: boolean = false;

  private service(): PredictionService | undefined {
    try {
      return getAppServices().predictionService;
    } catch (_) {
      return undefined;
    }
  }

  aboutToAppear(): void {
    if (this.scenes.length > 0) {
      this.selectScene(this.scenes[0].id);
    }
  }

  private async selectScene(sceneId: string): Promise<void> {
    this.selectedSceneId = sceneId;
    const items = await this.service()?.getChecklist(sceneId) ?? [];
    this.itemsText = items.join('\n');
    this.saved = false;
  }

  private async saveCurrent(): Promise<void> {
    const service = this.service();
    if (service === undefined || this.selectedSceneId === '') {
      return;
    }
    const items: string[] = this.itemsText.split('\n');
    await service.saveChecklist(this.selectedSceneId, items);
    this.saved = true;
  }

  private sceneName(sceneId: string): string {
    for (let i = 0; i < this.scenes.length; i++) {
      if (this.scenes[i].id === sceneId) {
        return this.scenes[i].name;
      }
    }
    return sceneId;
  }

  build() {
    Column({ space: StyleConstants.SPACE_MD }) {
      Row({ space: StyleConstants.SPACE_MD }) {
        Text('准备清单')
          .fontSize(StyleConstants.FONT_TITLE_LG)
          .fontWeight(900)
          .fontColor($r('app.color.text_primary'))
        Blank()
        Text('✕')
          .fontSize(StyleConstants.FONT_TITLE_LG)
          .fontWeight(900)
          .fontColor($r('app.color.text_primary'))
          .height(StyleConstants.TOUCH_TARGET_MIN)
          .onClick(() => {
            this.onClose();
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text('每个地点维护一份"去这儿常带什么"，创建地点提醒时应用会据此建议。一行一个物品。')
        .fontSize(StyleConstants.FONT_SECTION_INDEX)
        .fontColor(Theme.sub(this.uiMode))
        .width('100%')

      if (this.scenes.length === 0) {
        Text('还没有保存过地点：先在编辑台用当前位置新增一个地点。')
          .fontSize(StyleConstants.FONT_BODY)
          .fontColor(Theme.sub(this.uiMode))
          .width('100%')
      } else {
        Scroll() {
          Row({ space: StyleConstants.SPACE_SM }) {
            ForEach(this.scenes, (scene: Scene) => {
              Text(scene.name)
                .fontSize(StyleConstants.FONT_BODY_SM)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.selectedSceneId === scene.id
                  ? Theme.bg(this.uiMode)
                  : Theme.text(this.uiMode))
                .padding({
                  left: StyleConstants.SPACE_MD,
                  right: StyleConstants.SPACE_MD,
                  top: StyleConstants.SPACE_XS,
                  bottom: StyleConstants.SPACE_XS
                })
                .backgroundColor(this.selectedSceneId === scene.id
                  ? Theme.text(this.uiMode)
                  : Theme.surface(this.uiMode))
                .borderRadius(10)
                .onClick(() => {
                  this.selectScene(scene.id);
                })
            }, (scene: Scene) => scene.id)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')

        Text(this.selectedSceneId === '' ? '' : this.sceneName(this.selectedSceneId))
          .fontSize(StyleConstants.FONT_BODY)
          .fontWeight(900)
          .fontColor($r('app.color.text_primary'))

        TextArea({ text: this.itemsText, placeholder: '一行一个物品，例如：\n电脑\n实验记录本' })
          .fontSize(StyleConstants.FONT_BODY)
          .fontColor($r('app.color.text_primary'))
          .backgroundColor(Theme.surface(this.uiMode))
          .borderRadius(10)
          .height(140)
          .width('100%')
          .onChange((value: string) => {
            this.itemsText = value;
            this.saved = false;
          })

        Row({ space: StyleConstants.SPACE_MD }) {
          Text(this.saved ? '已保存 ✓' : '')
            .fontSize(StyleConstants.FONT_BODY_SM)
            .fontWeight(900)
            .fontColor(Theme.accent(this.uiMode))
          Blank()
          Text('保存清单')
            .fontSize(StyleConstants.FONT_BODY)
            .fontWeight(900)
            .fontColor($r('app.color.archive_paper'))
            .padding({
              left: StyleConstants.SPACE_LG,
              right: StyleConstants.SPACE_LG,
              top: StyleConstants.SPACE_XS,
              bottom: StyleConstants.SPACE_XS
            })
            .backgroundColor($r('app.color.archive_ink'))
            .borderRadius(10)
            .onClick(() => {
              this.saveCurrent();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
    }
    .padding({
      left: StyleConstants.PAGE_PADDING_H,
      right: StyleConstants.PAGE_PADDING_H,
      top: StyleConstants.SPACE_LG,
      bottom: StyleConstants.SPACE_LG
    })
    .backgroundColor(Theme.bg(this.uiMode))
    .width('100%')
    .height('100%')
  }
}
