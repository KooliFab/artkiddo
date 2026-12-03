// G-05: the parent sees that another member put artworks of this
// device in the trash, and until when their originals can be saved.
@Tags(['data-safety'])
library;

import 'package:artkiddo_core/artkiddo_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app() => const ProviderScope(
  child: MaterialApp(
    locale: Locale('fr'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: RemoteTrashBanner()),
  ),
);

void main() {
  testWidgets('nothing is shown when nothing was trashed by another member', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('remote-trash-banner')), findsNothing);
  });

  testWidgets('the warning names the count and the last day to restore, and '
      'goes away once understood', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(
      () => RemoteTrashNoticeStore().add(3, DateTime(2026, 12, 3, 10)),
    );
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('remote-trash-banner')), findsOneWidget);
    expect(find.textContaining('3 œuvres de cet appareil'), findsOneWidget);
    expect(find.textContaining('2 janvier 2027'), findsOneWidget);

    await tester.tap(find.text("J'ai compris"));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('remote-trash-banner')), findsNothing);
    expect(await RemoteTrashNoticeStore().read(), isNull);
  });
}
