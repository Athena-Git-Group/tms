import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:tms_staff_app/core/api_client.dart';
import 'package:tms_staff_app/features/manager/manager_queues_store.dart';

void main() {
  tearDown(() {
    ApiClient.instance = ApiClient();
  });

  test('向後端取資料的途中 store 被釋放，回來之後不再通知畫面', () async {
    final fake = _SlowApiClient();
    ApiClient.instance = fake;
    final store = ManagerQueuesStore();

    final refreshing = store.refresh();
    store.dispose();
    fake.respond();

    // 釋放後還去改值的話，除錯建置會在這裡丟出「used after being disposed」。
    await expectLater(refreshing, completes);
  });

  test('沒有被釋放時，取回來的資料照常放進 store', () async {
    final fake = _SlowApiClient();
    ApiClient.instance = fake;
    final store = ManagerQueuesStore();
    addTearDown(store.dispose);

    final refreshing = store.refresh();
    fake.respond();
    await refreshing;

    expect(store.value, isNotNull);
  });
}

class _SlowApiClient extends ApiClient {
  final Completer<ManagerQueues> _pending = Completer<ManagerQueues>();

  void respond() => _pending.complete(ManagerQueues.fromJson(const <String, dynamic>{}));

  @override
  Future<ManagerQueues> getManagerQueues() => _pending.future;
}
