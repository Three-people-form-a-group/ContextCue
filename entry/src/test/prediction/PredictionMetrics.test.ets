import { describe, it, expect } from '@ohos/hypium';
import { PredictionLogEntry, PredictionLogAction } from '../../main/ets/prediction/model/PredictionTypes';
import { computePredictionMetrics } from '../../main/ets/prediction/PredictionMetrics';

function log(time: number, action: PredictionLogAction): PredictionLogEntry {
  const entry: PredictionLogEntry = { time: time, suggestionId: 'sug-1', action: action };
  return entry;
}

export default function predictionMetricsTest() {
  describe('predictionMetricsTest', () => {
    it('computes acceptance/ignore/rejection rates per the confirmed definitions', 0, async () => {
      const metrics = computePredictionMetrics([
        log(1000, PredictionLogAction.SHOWN),
        log(1001, PredictionLogAction.SHOWN),
        log(1002, PredictionLogAction.SHOWN),
        log(1003, PredictionLogAction.SHOWN),
        log(1004, PredictionLogAction.ACCEPTED),
        log(1005, PredictionLogAction.MODIFIED),
        log(1006, PredictionLogAction.IGNORED),
        log(1007, PredictionLogAction.DISMISSED)
      ]);
      expect(metrics.shown).assertEqual(4);
      expect(metrics.accepted).assertEqual(2);
      expect(metrics.ignored).assertEqual(1);
      expect(metrics.dismissed).assertEqual(1);
      expect(metrics.acceptanceRate).assertEqual(0.5);
      expect(metrics.ignoreRate).assertEqual(0.25);
      expect(metrics.rejectionRate).assertEqual(0.25);
    });

    it('returns undefined rates when nothing has been shown', 0, async () => {
      const metrics = computePredictionMetrics([log(1000, PredictionLogAction.ACCEPTED)]);
      expect(metrics.shown).assertEqual(0);
      expect(metrics.acceptanceRate === undefined).assertTrue();
      expect(metrics.ignoreRate === undefined).assertTrue();
      expect(metrics.rejectionRate === undefined).assertTrue();
    });
  });
}
