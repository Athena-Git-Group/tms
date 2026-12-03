// 「工務單」模組的步驟。每一句對應 specs/truth/features/ios-app/工務單/dsl.md 的一列，
// 語意以那一列的「App 實作語意」為準。句數多，依 Given／When／Then 分成三支檔，
// 共用的 helper 在 repair_support.dart。
import '../support/step_registry.dart';
import 'repair_given_steps.dart';
import 'repair_then_steps.dart';
import 'repair_when_steps.dart';

void registerRepairSteps(StepRegistry r) {
  registerRepairGivenSteps(r);
  registerRepairWhenSteps(r);
  registerRepairThenSteps(r);
}
