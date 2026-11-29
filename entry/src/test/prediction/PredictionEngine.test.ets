import { describe, it, expect } from '@ohos/hypium';
import { Reminder } from '../../main/ets/model/Reminder';
import { LocationTriggerMode, ReminderSource, ReminderStatus, TriggerType } from '../../main/ets/model/ReminderEnums';
import { PredictionEngine } from '../../main/ets/prediction/engine/PredictionEngine';
import { PredictionGateName } from '../../main/ets/prediction/engine/PredictionGates';
import { PredictionSuggestionStore } from '../../main/ets/prediction/repository/PredictionSuggestionStore';
import { PredictionChecklistStore } from '../../main/ets/prediction/repository/PredictionChecklistStore';
import { InMemoryPredictionStorage } from './InMemoryPredictionStorage';
import { PredictionLogAction, Suggestion, SuggestionStatus, ReasonType } from '../../main/ets/prediction/model/PredictionTypes';
import { PredictionContext } from '../../main/ets/prediction/contract/PredictionSource';
import { ChecklistSource } from '../../main/ets/prediction/engine/ChecklistSource';
import { TemplateSource } from '../../main/ets/prediction/engine/TemplateSource';

const DAY: number = 86400000;
const NOW: number = 1799992800000;
const SCENE: string = 'lab-1';

/** 确认稿 §4.2 算例（⑤修正为含"电脑"，使 3/5=60% 成立）：去实验室的历史提醒 */
function historyReminders(status: ReminderStatus): Reminder[] {
  const contents: string[] = ['带电脑', '带实验记录本', '交实验报告', '带电脑和记录本', '检查电脑数据'];
  const list: Reminder[] = [];
  for (let i = 0; i < contents.length; i++) {
    const r: Reminder = {
      id: `h-${i}`, content: contents[i], triggerType: TriggerType.LOCATION,
      sceneId: SCENE, sceneName: '实验室', locationTriggerMode: LocationTriggerMode.ENTER,
      status: status, source: ReminderSource.MANUAL, createdAt: NOW - 5 * DAY
    };
    list.push(r);
  }
  return list;
}

interface HarnessOptions {
  enabled?: boolean;
  reminders?: Reminder[];
}

interface Harness {
  engine: PredictionEngine;
  store: PredictionSuggestionStore;
  checklist: PredictionChecklistStore;
}

let harnessSeq: number = 0;
let idSeq: number = 0;

function harness(opts: HarnessOptions): Harness {
  harnessSeq++;
  const name: string = `pred-${harnessSeq}`;
  const store = new PredictionSuggestionStore(new InMemoryPredictionStorage(`${name}-sug.json`));
  const checklist = new PredictionChecklistStore(new InMemoryPredictionStorage(`${name}-chk.json`));
  const reminders = opts.reminders === undefined ? [] : opts.reminders;
  const enabled = opts.enabled === undefined ? true : opts.enabled;
  const engine = new PredictionEngine({
    store: store,
    checklist: checklist,
    remindersProvider: async (): Promise<Reminder[]> => reminders,
    newId: (): string => `${name}-${(idSeq++)}`,
    enabled: (): boolean => enabled
  });
  return { engine: engine, store: store, checklist: checklist };
}

function contextFor(content: string): PredictionContext {
  const ctx: PredictionContext = {
    sceneId: SCENE, sceneName: '实验室', reminderContent: content,
    sourceReminderId: 'new-1', now: NOW
  };
  return ctx;
}

function suggestionOf(id: string, itemText: string, status: SuggestionStatus, createdAt: number): Suggestion {
  const s: Suggestion = {
    id: id, sceneId: SCENE, sceneName: '实验室', itemText: itemText,
    reasonType: ReasonType.HISTORY, reasonDetail: '测试', status: status, createdAt: createdAt
  };
  return s;
}

export default function predictionEngineTest() {
  describe('predictionEngineTest', () => {
    // ---------- 回放场景 1-4：来源与优先级 ----------
    it('replay 1: history-rich scene suggests the qualifying item with history reason', 0, async () => {
      const h = harness({ reminders: historyReminders(ReminderStatus.TRIGGERED) });
      const outcome = await h.engine.evaluate(contextFor('去实验室做实验'));
      expect(outcome.enabled).assertTrue();
      expect(outcome.shown.length).assertEqual(1);
      expect(outcome.shown[0].itemText).assertEqual('电脑');
      expect(outcome.shown[0].reasonType).assertEqual(ReasonType.HISTORY);
      expect(outcome.shown[0].reasonDetail).assertContain('近5次');
      expect(outcome.shown[0].reasonDetail).assertContain('3次包含');
      expect(outcome.blocked.length).assertEqual(0);
    });

    it('replay 2: below the 60% rate threshold no history candidate is generated', 0, async () => {
      // 用没有模板命中的场景（会议室）单测历史阈值：4 条样本里"电脑"只出现 2 次（50% < 60%）
      const contents: string[] = ['带电脑', '交实验报告', '带电脑和记录本', '检查数据'];
      const reminders: Reminder[] = [];
      for (let i = 0; i < contents.length; i++) {
        const r: Reminder = {
          id: `r-${i}`, content: contents[i], triggerType: TriggerType.LOCATION,
          sceneId: 'room-1', sceneName: '会议室', locationTriggerMode: LocationTriggerMode.ENTER,
          status: ReminderStatus.TRIGGERED, source: ReminderSource.MANUAL, createdAt: NOW - 5 * DAY
        };
        reminders.push(r);
      }
      const h = harness({ reminders: reminders });
      const ctx: PredictionContext = {
        sceneId: 'room-1', sceneName: '会议室', reminderContent: '去会议室开会',
        sourceReminderId: 'new-1', now: NOW
      };
      const outcome = await h.engine.evaluate(ctx);
      expect(outcome.shown.length).assertEqual(0);
      expect(outcome.blocked.length).assertEqual(0);
    });

    it('replay 3: a new user gets a generic template suggestion, clearly labeled', 0, async () => {
      const h = harness({ reminders: [] });
      const outcome = await h.engine.evaluate(contextFor('去实验室做实验'));
      expect(outcome.shown.length).assertEqual(1);
      expect(outcome.shown[0].itemText).assertEqual('电脑');
      expect(outcome.shown[0].reasonType).assertEqual(ReasonType.GENERIC);
      expect(outcome.shown[0].reasonDetail).assertContain('通用建议');
    });

    it('replay 4: checklist outranks history for the same item', 0, async () => {
      const h = harness({ reminders: historyReminders(ReminderStatus.TRIGGERED) });
      await h.checklist.put(SCENE, ['电脑']);
      const outcome = await h.engine.evaluate(contextFor('去实验室做实验'));
      expect(outcome.shown.length).assertEqual(1);
      expect(outcome.shown[0].itemText).assertEqual('电脑');
      expect(outcome.shown[0].reasonType).assertEqual(ReasonType.CHECKLIST);
    });

    // ---------- 回放场景 5-8：闸门 ----------
    it('replay 5: an ACTIVE reminder already containing the item blocks the suggestion', 0, async () => {
      const h = harness({ reminders: historyReminders(ReminderStatus.ACTIVE) });
      const outcome = await h.engine.evaluate(contextFor('去实验室做实验'));
      expect(outcome.shown.length).assertEqual(0);
      expect(outcome.blocked.length).assertEqual(1);
      expect(outcome.blocked[0].gate).assertEqual(PredictionGateName.DUPLICATE);
    });

    it('replay 6: an ignored combination stays silent for 7 days', 0, async () => {
      const h = harness({ reminders: historyReminders(ReminderStatus.TRIGGERED) });
      await h.store.put(suggestionOf('sug-ign', '电脑', SuggestionStatus.IGNORED, NOW - 2 * DAY));
      await h.store.appendLog({ time: NOW - 2 * DAY, suggestionId: 'sug-ign', action: PredictionLogAction.IGNORED });
      const outcome = await h.engine.evaluate(contextFor('去实验室做实验'));
      expect(outcome.shown.length).assertEqual(0);
      expect(outcome.blocked.length).assertEqual(1);
      expect(outcome.blocked[0].gate).assertEqual(PredictionGateName.COOLDOWN);
    });

    it('replay 7: after three shown suggestions today, the fourth hits the daily limit', 0, async () => {
      const h = harness({ reminders: historyReminders(ReminderStatus.TRIGGERED) });
      for (let i = 0; i < 3; i++) {
        await h.store.put(suggestionOf(`other-${i}`, `物品${i}`, SuggestionStatus.PROPOSED, NOW));
        await h.store.appendLog({ time: NOW, suggestionId: `other-${i}`, action: PredictionLogAction.SHOWN });
      }
      const outcome = await h.engine.evaluate(contextFor('去实验室做实验'));
      expect(outcome.shown.length).assertEqual(0);
      expect(outcome.blocked.length).assertEqual(1);
      expect(outcome.blocked[0].gate).assertEqual(PredictionGateName.DAILY_LIMIT);
    });

    it('replay 8: a dismissed combination is rejected permanently', 0, async () => {
      const h = harness({ reminders: historyReminders(ReminderStatus.TRIGGERED) });
      await h.store.put(suggestionOf('sug-dis', '电脑', SuggestionStatus.DISMISSED, NOW - 10 * DAY));
      const outcome = await h.engine.evaluate(contextFor('去实验室做实验'));
      expect(outcome.shown.length).assertEqual(0);
      expect(outcome.blocked.length).assertEqual(1);
      expect(outcome.blocked[0].gate).assertEqual(PredictionGateName.REJECTED_LIST);
    });

    it('replay 9: expired unseen suggestions are purged, not counted as ignored', 0, async () => {
      const h = harness({ reminders: [] });
      await h.store.put(suggestionOf('sug-old', '门禁卡', SuggestionStatus.PROPOSED, NOW - 49 * 3600000));
      const outcome = await h.engine.evaluate(contextFor('去实验室做实验'));
      const list = await h.store.list();
      let found = false;
      for (let i = 0; i < list.length; i++) {
        if (list[i].id === 'sug-old') {
          found = true;
        }
      }
      expect(found).assertFalse();
      expect((await h.store.logs()).length).assertEqual(outcome.shown.length);
    });

    it('replay 10: with the switch off nothing is computed or recorded', 0, async () => {
      const h = harness({ enabled: false, reminders: historyReminders(ReminderStatus.TRIGGERED) });
      const outcome = await h.engine.evaluate(contextFor('去实验室做实验'));
      expect(outcome.enabled).assertFalse();
      expect(outcome.shown.length).assertEqual(0);
      expect((await h.store.list()).length).assertEqual(0);
      expect((await h.store.logs()).length).assertEqual(0);
    });

    // ---------- 来源单测与裁决 ----------
    it('checklist source skips items already contained in the reminder content', 0, async () => {
      const store = new PredictionChecklistStore(new InMemoryPredictionStorage('chk-src.json'));
      await store.put(SCENE, ['电脑', '门禁卡']);
      const source = new ChecklistSource(store);
      const ctx: PredictionContext = {
        sceneId: SCENE, sceneName: '实验室', reminderContent: '明天带电脑去实验室',
        sourceReminderId: 'new-1', now: NOW
      };
      const candidates = await source.collect(ctx);
      expect(candidates.length).assertEqual(1);
      expect(candidates[0].itemText).assertEqual('门禁卡');
    });

    it('template source matches by scene name keywords and labels generic reason', 0, async () => {
      const source = new TemplateSource();
      const ctx: PredictionContext = {
        sceneId: 'gym-1', sceneName: '公司旁边的健身房', reminderContent: '去健身房练腿',
        sourceReminderId: undefined, now: NOW
      };
      const candidates = await source.collect(ctx);
      expect(candidates.length).assertEqual(2);
      expect(candidates[0].itemText).assertEqual('毛巾');
      expect(candidates[0].reasonDetail).assertContain('非你的个人历史');
    });

    it('recordDecision updates status and appends the matching log entry', 0, async () => {
      const h = harness({ reminders: [] });
      await h.store.put(suggestionOf('sug-1', '电脑', SuggestionStatus.PROPOSED, NOW));
      expect(await h.engine.recordDecision('sug-1', PredictionLogAction.ACCEPTED, NOW + 1000)).assertTrue();
      const list = await h.store.list();
      expect(list[0].status).assertEqual(SuggestionStatus.ACCEPTED);
      const logs = await h.store.logs();
      expect(logs.length).assertEqual(1);
      expect(logs[0].action).assertEqual(PredictionLogAction.ACCEPTED);
      expect(await h.engine.recordDecision('missing', PredictionLogAction.IGNORED, NOW + 1000)).assertFalse();
    });
  });
}
