import { describe, it, expect } from '@ohos/hypium';
import { Reminder } from '../../main/ets/model/Reminder';
import { LocationTriggerMode, ReminderSource, ReminderStatus, TriggerType } from '../../main/ets/model/ReminderEnums';
import { PredictionService } from '../../main/ets/prediction/PredictionService';
import { PredictionLogAction, ReasonType } from '../../main/ets/prediction/model/PredictionTypes';
import { InMemoryPredictionStorage } from './InMemoryPredictionStorage';

const NOW: number = 1799992800000;
const SCENE: string = 'lab-1';

function sceneReminder(id: string, content: string): Reminder {
  const r: Reminder = {
    id: id, content: content, triggerType: TriggerType.LOCATION,
    sceneId: SCENE, sceneName: '实验室', locationTriggerMode: LocationTriggerMode.ENTER,
    status: ReminderStatus.ACTIVE, source: ReminderSource.MANUAL, createdAt: NOW - 1000
  };
  return r;
}

function timeReminder(id: string, content: string): Reminder {
  const r: Reminder = {
    id: id, content: content, triggerType: TriggerType.TIME,
    triggerTime: NOW + 600000, status: ReminderStatus.ACTIVE,
    source: ReminderSource.MANUAL, createdAt: NOW - 1000
  };
  return r;
}

function serviceWith(reminders: Reminder[]): PredictionService {
  return new PredictionService({
    baseDir: `test-pred-${(idSeq++)}`,
    remindersProvider: async (): Promise<Reminder[]> => reminders,
    newId: (): string => `ps-${(idSeq++)}`,
    now: (): number => NOW,
    storageFactory: (path: string): InMemoryPredictionStorage => new InMemoryPredictionStorage(path)
  });
}

let idSeq: number = 0;

export default function predictionServiceTest() {
  describe('predictionServiceTest', () => {
    it('onReminderCreated produces PROPOSED suggestions and SHOWN logs when enabled', 0, async () => {
      const service = serviceWith(historyRemindersForChecklist());
      await service.setEnabled(true);
      await service.saveChecklist(SCENE, ['电脑']);
      const outcome = await service.onReminderCreated(sceneReminder('new-1', '去实验室做实验'));
      if (outcome === undefined) {
        expect().assertFail();
        return;
      }
      expect(outcome.shown.length).assertEqual(1);
      expect(outcome.shown[0].itemText).assertEqual('电脑');
      expect(outcome.shown[0].reasonType).assertEqual(ReasonType.CHECKLIST);
    });

    it('onReminderCreated is a no-op for reminders without a scene', 0, async () => {
      const service = serviceWith([]);
      await service.setEnabled(true);
      const outcome = await service.onReminderCreated(timeReminder('new-2', '明天交报告'));
      expect(outcome === undefined).assertTrue();
      expect((await service.proposedSuggestions()).length).assertEqual(0);
    });

    it('stays silent while the master switch is off, resumes after setEnabled', 0, async () => {
      const service = serviceWith(historyRemindersForChecklist());
      await service.setEnabled(false);
      await service.saveChecklist(SCENE, ['电脑']);
      const before = await service.onReminderCreated(sceneReminder('new-3', '去实验室做实验'));
      expect(before === undefined).assertTrue();
      expect((await service.proposedSuggestions()).length).assertEqual(0);
      await service.setEnabled(true);
      const after = await service.onReminderCreated(sceneReminder('new-4', '去实验室做实验'));
      expect(after !== undefined).assertTrue();
      expect((await service.proposedSuggestions()).length).assertLarger(0);
    });

    it('proposedSuggestions only exposes PROPOSED records', 0, async () => {
      const service = serviceWith(historyRemindersForChecklist());
      await service.setEnabled(true);
      await service.saveChecklist(SCENE, ['电脑']);
      await service.onReminderCreated(sceneReminder('new-5', '去实验室做实验'));
      const proposed = await service.proposedSuggestions();
      expect(proposed.length).assertEqual(1);
      await service.recordDecision(proposed[0].id, PredictionLogAction.DISMISSED);
      expect((await service.proposedSuggestions()).length).assertEqual(0);
    });

    it('recordDecision updates status and logs for the metrics pipeline', 0, async () => {
      const service = serviceWith(historyRemindersForChecklist());
      await service.setEnabled(true);
      await service.saveChecklist(SCENE, ['电脑']);
      await service.onReminderCreated(sceneReminder('new-6', '去实验室做实验'));
      const proposed = await service.proposedSuggestions();
      await service.recordDecision(proposed[0].id, PredictionLogAction.ACCEPTED);
      const metrics = await service.metrics();
      expect(metrics.shown).assertEqual(1);
      expect(metrics.accepted).assertEqual(1);
      expect(metrics.acceptanceRate).assertEqual(1);
    });

    it('onReminderCompleted evaluates with the completed reminder as context', 0, async () => {
      const service = serviceWith(historyRemindersForChecklist());
      await service.setEnabled(true);
      await service.saveChecklist(SCENE, ['电脑']);
      const completed = sceneReminder('done-1', '去实验室交实验报告');
      const outcome = await service.onReminderCompleted(completed);
      expect(outcome !== undefined).assertTrue();
      const shownItemText = (await service.proposedSuggestions())[0].itemText;
      expect(shownItemText).assertEqual('电脑');
    });

    it('checklist passthrough manages per-scene preparation lists', 0, async () => {
      const service = serviceWith([]);
      await service.saveChecklist(SCENE, ['电脑', '门禁卡']);
      expect(await service.getChecklist(SCENE).then((items) => items.join(',')))
        .assertEqual('电脑,门禁卡');
      await service.removeChecklist(SCENE);
      expect((await service.getChecklist(SCENE)).length).assertEqual(0);
    });

    it('clearAllData wipes suggestions, logs and checklists', 0, async () => {
      const service = serviceWith(historyRemindersForChecklist());
      await service.setEnabled(true);
      await service.saveChecklist(SCENE, ['电脑']);
      await service.onReminderCreated(sceneReminder('new-7', '去实验室做实验'));
      await service.clearAllData();
      expect((await service.proposedSuggestions()).length).assertEqual(0);
      expect((await service.metrics()).shown).assertEqual(0);
      expect((await service.getChecklist(SCENE)).length).assertEqual(0);
    });

    it('computes undefined rates before any real display data exists', 0, async () => {
      const service = serviceWith([]);
      const metrics = await service.metrics();
      expect(metrics.shown).assertEqual(0);
      expect(metrics.acceptanceRate === undefined).assertTrue();
      expect(metrics.rejectionRate === undefined).assertTrue();
    });
  });
}

function historyRemindersForChecklist(): Reminder[] {
  const contents: string[] = ['带电脑', '带实验记录本', '交实验报告', '带电脑和记录本', '检查电脑数据'];
  const list: Reminder[] = [];
  for (let i = 0; i < contents.length; i++) {
    const r: Reminder = {
      id: `h-${i}`, content: contents[i], triggerType: TriggerType.LOCATION,
      sceneId: SCENE, sceneName: '实验室', locationTriggerMode: LocationTriggerMode.ENTER,
      status: ReminderStatus.TRIGGERED, source: ReminderSource.MANUAL, createdAt: NOW - 5 * 86400000
    };
    list.push(r);
  }
  return list;
}
