// 全部步驟的註冊入口；bdd_test.dart 與 test/bdd_dry_run_test.dart 都從這裡拿。
import '../support/step_registry.dart';
import 'account_steps.dart';
import 'ask_steps.dart';
import 'common_steps.dart';
import 'handover_steps.dart';
import 'manager_steps.dart';
import 'pool_steps.dart';
import 'push_steps.dart';
import 'repair_steps.dart';
import 'system_steps.dart';
import 'taskexecution_steps.dart';
import 'today_steps.dart';

StepRegistry buildStepRegistry() {
  final r = StepRegistry();
  registerCommonSteps(r);
  registerPoolSteps(r);
  registerSystemSteps(r);
  registerPushSteps(r);
  registerAccountSteps(r);
  registerTodaySteps(r);
  registerAskSteps(r);
  registerHandoverSteps(r);
  registerTaskExecutionSteps(r);
  registerManagerSteps(r);
  registerRepairSteps(r);
  return r;
}
