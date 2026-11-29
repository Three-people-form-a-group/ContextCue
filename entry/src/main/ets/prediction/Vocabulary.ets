/**
 * 语义归并 P2 版（确认稿 §4.2）："带电脑"和"带笔记本"算同一件东西——
 * 先用一张小的关键词对照表归并，P3 接入模型后由模型做归并。
 * 表由组长维护，硬编码，不联网更新。
 */

interface KeywordEntry {
  item: string;
  aliases: string[];
}

const KEYWORDS: KeywordEntry[] = [
  { item: '电脑', aliases: ['电脑', '笔记本', 'notebook'] },
  { item: '实验记录本', aliases: ['实验记录本', '记录本'] },
  { item: '门禁卡', aliases: ['门禁卡', '工卡'] },
  { item: '毛巾', aliases: ['毛巾'] },
  { item: '水杯', aliases: ['水杯', '杯子'] },
  { item: '借书证', aliases: ['借书证', '图书证'] },
  { item: '充电宝', aliases: ['充电宝'] },
  { item: '身份证', aliases: ['身份证'] },
  { item: '取件码', aliases: ['取件码'] }
];

function entryFor(item: string): KeywordEntry | undefined {
  for (let i = 0; i < KEYWORDS.length; i++) {
    if (KEYWORDS[i].item === item) {
      return KEYWORDS[i];
    }
  }
  return undefined;
}

/** 物品（或其任一别名）是否出现在文本里——清单/历史/重复检查共用的判定口径。 */
export function itemContainedIn(item: string, text: string): boolean {
  const entry = entryFor(item);
  const aliases = entry === undefined ? [item] : entry.aliases;
  for (let i = 0; i < aliases.length; i++) {
    if (text.indexOf(aliases[i]) >= 0) {
      return true;
    }
  }
  return false;
}

/** 已知物品词表：历史统计的扫描词库（确认稿 §4.2 的确定性口径）。 */
export function allKnownItems(): string[] {
  const items: string[] = [];
  for (let i = 0; i < KEYWORDS.length; i++) {
    items.push(KEYWORDS[i].item);
  }
  return items;
}
