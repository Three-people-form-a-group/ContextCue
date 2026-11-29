/**
 * 通用模板表（确认稿 §4.3）：新用户或无历史时的兜底建议。
 * 先只做 5 个场景，硬编码，由组长维护，不联网更新。
 * 理由文案必须带"通用建议"标注——与个人历史永不在文案里混淆。
 */

interface SceneTemplate {
  keywords: string[];
  items: string[];
}

const TEMPLATES: SceneTemplate[] = [
  { keywords: ['实验室'], items: ['电脑'] },
  { keywords: ['健身房'], items: ['毛巾', '水杯'] },
  { keywords: ['图书馆'], items: ['借书证', '要还的书'] },
  { keywords: ['快递站', '快递柜'], items: ['取件码'] },
  { keywords: ['机场', '车站'], items: ['身份证', '充电宝'] }
];

export interface TemplateMatch {
  keyword: string;
  items: string[];
}

/** 按场景名匹配模板：场景名包含任一关键词即命中，返回第一个命中的模板。 */
export function matchTemplate(sceneName: string): TemplateMatch | undefined {
  for (let i = 0; i < TEMPLATES.length; i++) {
    for (let k = 0; k < TEMPLATES[i].keywords.length; k++) {
      if (sceneName.indexOf(TEMPLATES[i].keywords[k]) >= 0) {
        return { keyword: TEMPLATES[i].keywords[k], items: TEMPLATES[i].items };
      }
    }
  }
  return undefined;
}
