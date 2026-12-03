import 'package:flutter/foundation.dart';

import '../../core/api_client.dart';

class ManagerQueuesStore extends ValueNotifier<ManagerQueues?> {
  ManagerQueuesStore() : super(null);

  Future<void> refresh() async {
    final ManagerQueues queues;
    try {
      queues = await ApiClient.instance.getManagerQueues();
    } catch (_) {
      return;
    }
    // 等後端回來的這段時間，主管首頁可能已經離開（登出、換頁），這個 store 也跟著釋放了。
    if (_disposed) {
      return;
    }
    value = queues;
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  int? countOf(String queue) {
    final counts = value?.counts;
    if (counts == null) {
      return null;
    }
    return queue == 'inspection' ? counts.inspection : counts.verify;
  }
}
