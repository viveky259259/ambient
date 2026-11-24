// End to end against a real relay and phone/tool/fake-mac.swift (Ambient's own Swift crypto). Skipped unless
// AMBIENT_PAIRING holds the fake Mac's pairing text:
//
//   AMBIENT_PAIRING='ambient-pair:v1?…' flutter test test/e2e_fake_mac_test.dart
@Tags(['e2e'])
library;

import 'dart:async';
import 'dart:io';

import 'package:ambient_review/link/device_store.dart';
import 'package:ambient_review/link/relay_link.dart';
import 'package:ambient_review/link/review_link.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> until(
  bool Function() done, {
  Duration limit = const Duration(seconds: 20),
}) async {
  final deadline = DateTime.now().add(limit);
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('condition not met');
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

Future<Outcome> settled(ValueListenable<Outcome> outcome) async {
  await until(() => !outcome.value.isPending);
  return outcome.value;
}

void main() {
  final pairing = Platform.environment['AMBIENT_PAIRING'];

  test(
    'pairs with the fake Mac, sees its state, answers and reviews',
    () async {
      final link = RelayLink(store: MemoryDeviceStore());
      addTearDown(link.dispose);

      expect(await link.pair(pairing!), isNull);
      await until(() => link.status == LinkStatus.online);
      expect(link.macName, 'Fake Mac');
      expect(link.state.asks.single.hint, 'swift test --filter TaskStoreTests');
      expect(link.state.reviews.single.checks.failing, hasLength(2));

      final answered = await settled(
        link.answer(link.state.asks.single, allow: true),
      );
      expect(answered.ok, isTrue);
      await until(() => link.state.asks.isEmpty);

      final review = link.state.reviews.single;
      final sentBack = await settled(
        link.sendBack(review, 'Fix the failing tests'),
      );
      expect(sentBack.ok, isFalse);
      expect(sentBack.message, contains("isn't available yet"));

      final reviewed = await settled(link.markReviewed(review));
      expect(reviewed.ok, isTrue);
      await until(() => link.state.reviews.isEmpty);
    },
    skip: pairing == null
        ? 'set AMBIENT_PAIRING to run against a fake Mac'
        : false,
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
