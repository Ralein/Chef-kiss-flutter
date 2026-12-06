// The Play Store pop-ups: "A new update is available" (once a day at most,
// only when Play has one) and the rating prompt (after a few days of use and
// a few good moments; "Maybe later" waits a week; rating or "No thanks" ends
// it; never two pop-ups in one session).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chefs_kiss/core/store_prompts/store_prompts.dart';

class _Memory implements StorePromptsMemory {
  final Map<String, Object> m = {};
  @override
  Future<int?> getInt(String key) async => m[key] as int?;
  @override
  Future<void> setInt(String key, int value) async => m[key] = value;
  @override
  Future<bool> getBool(String key) async => m[key] as bool? ?? false;
  @override
  Future<void> setBool(String key, bool value) async => m[key] = value;
}

void main() {
  late _Memory memory;
  late DateTime now;
  late bool updateAvailable;
  late int storeOpens;

  StorePrompts prompts() => StorePrompts(
    const StorePromptsConfig(appName: 'TestApp', androidPackage: 'com.test'),
    memory: memory,
    updateCheck: () async => updateAvailable,
    openStore: (_) async => storeOpens++,
    clock: () => now,
  );

  setUp(() {
    memory = _Memory();
    now = DateTime(2026, 3, 1, 10);
    updateAvailable = false;
    storeOpens = 0;
  });

  /// Pumps a plain screen and returns its context.
  Future<BuildContext> screen(WidgetTester tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox();
          },
        ),
      ),
    );
    return ctx;
  }

  /// Runs [action] to its end when it shows nothing.
  Future<T> withContext<T>(
    WidgetTester tester,
    Future<T> Function(BuildContext c) action,
  ) async => action(await screen(tester));

  Future<void> tapButton(WidgetTester tester, String label) async {
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('no update: nothing shows', (tester) async {
    final p = prompts();
    final shown = await withContext(tester, (c) => p.onAppOpen(c));
    expect(shown, isFalse);
    expect(find.text('A new update is available!'), findsNothing);
  });

  testWidgets('update: shows once a day, Update now opens the store', (
    tester,
  ) async {
    updateAvailable = true;
    final p = prompts();
    late Future<bool> f;
    f = p.onAppOpen(await screen(tester));
    await tapButton(tester, 'Update now');
    expect(await f, isTrue);
    expect(storeOpens, 1);
    // Same day, a new session: not again.
    final again = prompts();
    expect(await withContext(tester, (c) => again.onAppOpen(c)), isFalse);
    // Next day: again.
    now = now.add(const Duration(days: 1));
    final tomorrow = prompts();
    late Future<bool> g;
    g = tomorrow.onAppOpen(await screen(tester));
    await tapButton(tester, 'Later');
    expect(await g, isTrue);
    expect(storeOpens, 1);
  });

  testWidgets('rating waits for days of use and good moments', (tester) async {
    final p = prompts();
    await withContext(tester, (c) => p.onAppOpen(c));
    // Day 0: good moments, but too early.
    expect(await withContext(tester, (c) => p.happyMoment(c)), isFalse);
    expect(await withContext(tester, (c) => p.happyMoment(c)), isFalse);
    now = now.add(const Duration(days: 3));
    final later = prompts();
    late Future<bool> f;
    f = later.happyMoment(await screen(tester));
    await tester.pumpAndSettle();
    expect(find.text('Hope you\'re enjoying TestApp!'), findsOneWidget);
    await tapButton(tester, 'Rate on Play Store');
    expect(await f, isTrue);
    expect(storeOpens, 1);
    // Rated: never again.
    now = now.add(const Duration(days: 30));
    expect(await prompts().ratingDue(), isFalse);
  });

  testWidgets('Maybe later waits a week; No thanks ends it', (tester) async {
    memory.m[StorePrompts.firstOpenKey] = 0;
    memory.m[StorePrompts.happyKey] = 5;
    final p = prompts();
    late Future<bool> f;
    f = p.happyMoment(await screen(tester));
    await tapButton(tester, 'Maybe later');
    expect(await f, isTrue);
    now = now.add(const Duration(days: 6));
    expect(await prompts().ratingDue(), isFalse);
    now = now.add(const Duration(days: 1));
    expect(await prompts().ratingDue(), isTrue);
    final p2 = prompts();
    late Future<bool> g;
    g = p2.happyMoment(await screen(tester));
    await tapButton(tester, 'No thanks');
    expect(await g, isTrue);
    expect(storeOpens, 0);
    now = now.add(const Duration(days: 60));
    expect(await prompts().ratingDue(), isFalse);
  });

  testWidgets('never two pop-ups in one session', (tester) async {
    memory.m[StorePrompts.firstOpenKey] = 0;
    memory.m[StorePrompts.happyKey] = 5;
    updateAvailable = true;
    final p = prompts();
    late Future<bool> f;
    f = p.onAppOpen(await screen(tester));
    await tapButton(tester, 'Later');
    expect(await f, isTrue);
    expect(await withContext(tester, (c) => p.happyMoment(c)), isFalse);
  });
}
