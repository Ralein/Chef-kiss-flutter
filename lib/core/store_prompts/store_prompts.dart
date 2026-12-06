// Store prompts: the two Play Store pop-ups every app shares.
//
//  * "A new update is available": on opening the app, when Google Play has a
//    newer version (Play's own update check, so it only shows for a real
//    update). [Update now] opens the app's Play Store page; [Later] asks
//    again the next day at the earliest.
//  * "Hope you're enjoying (the app)": after a good moment (the app calls
//    [StorePrompts.happyMoment]), once the person has used the app for a few
//    days. [Rate on Play Store] opens the store page; [Maybe later] asks
//    again in a week; rating or [No thanks] ends it for good.
//
// Google Play's rules shape the rating prompt: it asks everyone the same
// neutral way (no "do you like the app?" first, which would be review
// gating), never mentions stars and never offers anything for a review.
//
// The module is self-contained (shared_preferences, url_launcher and
// in_app_update only), so the same files serve every app; each app passes
// its own [StorePromptsConfig] and look ([StorePromptStyle]).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'store_prompt_dialog.dart';

export 'store_prompt_dialog.dart' show StorePromptStyle;

/// What an app tells the prompts about itself.
@immutable
class StorePromptsConfig {
  const StorePromptsConfig({
    required this.appName,
    required this.androidPackage,
    this.style = const StorePromptStyle(),
    this.styleOf,
    this.minDaysBeforeRating = 3,
    this.happyMomentsBeforeRating = 2,
    this.laterDays = 7,
  });

  /// The name shown in the pop-ups ("Hope you're enjoying VinR!").
  final String appName;

  /// The Play Store id (Android applicationId), e.g. com.vinr.vinr.
  final String androidPackage;

  /// Colours and the optional picture of the pop-ups.
  final StorePromptStyle style;

  /// Builds the style when a pop-up opens instead (for an app whose colours
  /// follow its light or dark theme). A top-level function, so the config
  /// stays const.
  final StorePromptStyle Function()? styleOf;

  /// The style to show now.
  StorePromptStyle get currentStyle => styleOf?.call() ?? style;

  /// No rating prompt in the first days of use.
  final int minDaysBeforeRating;

  /// Good moments (finished a session, saved a recipe…) before asking.
  final int happyMomentsBeforeRating;

  /// "Maybe later" waits this many days before asking again.
  final int laterDays;
}

/// What the prompts remember on the phone (replaced in tests).
abstract class StorePromptsMemory {
  Future<int?> getInt(String key);
  Future<void> setInt(String key, int value);
  Future<bool> getBool(String key);
  Future<void> setBool(String key, bool value);
}

class _PrefsMemory implements StorePromptsMemory {
  Future<SharedPreferences> get _p => SharedPreferences.getInstance();

  @override
  Future<int?> getInt(String key) async => (await _p).getInt(key);

  @override
  Future<void> setInt(String key, int value) async =>
      (await _p).setInt(key, value);

  @override
  Future<bool> getBool(String key) async => (await _p).getBool(key) ?? false;

  @override
  Future<void> setBool(String key, bool value) async =>
      (await _p).setBool(key, value);
}

/// Whether Google Play has a newer version (Android only; false anywhere it
/// cannot tell, e.g. an app not installed from Play).
typedef UpdateCheck = Future<bool> Function();

/// Opens the app's store page.
typedef StoreOpener = Future<void> Function(String androidPackage);

Future<bool> _playUpdateAvailable() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    final info = await InAppUpdate.checkForUpdate();
    return info.updateAvailability == UpdateAvailability.updateAvailable;
  } catch (_) {
    // Not installed from Play (debug builds, side-loads) or no Play Store.
    return false;
  }
}

Future<void> _openPlayStore(String androidPackage) async {
  final market = Uri.parse('market://details?id=$androidPackage');
  final web = Uri.parse(
    'https://play.google.com/store/apps/details?id=$androidPackage',
  );
  try {
    if (await launchUrl(market, mode: LaunchMode.externalApplication)) return;
  } catch (_) {}
  try {
    await launchUrl(web, mode: LaunchMode.externalApplication);
  } catch (_) {}
}

/// The Play Store pop-ups of one app. Create one at start-up
/// ([StorePrompts.instance]), call [onAppOpen] once the first screen is up
/// and [happyMoment] after a good moment.
class StorePrompts {
  StorePrompts(
    this.config, {
    StorePromptsMemory? memory,
    UpdateCheck? updateCheck,
    StoreOpener? openStore,
    DateTime Function()? clock,
  }) : _memory = memory ?? _PrefsMemory(),
       _updateCheck = updateCheck ?? _playUpdateAvailable,
       _openStore = openStore ?? _openPlayStore,
       _clock = clock ?? DateTime.now;

  /// The app's prompts (set once in main).
  static StorePrompts? instance;

  final StorePromptsConfig config;
  final StorePromptsMemory _memory;
  final UpdateCheck _updateCheck;
  final StoreOpener _openStore;
  final DateTime Function() _clock;

  static const String firstOpenKey = 'store_prompts_first_open_v1';
  static const String updateAskedKey = 'store_prompts_update_day_v1';
  static const String happyKey = 'store_prompts_happy_v1';
  static const String ratingAskedKey = 'store_prompts_rating_asked_v1';
  static const String ratingDoneKey = 'store_prompts_rating_done_v1';

  /// One pop-up per session at most (an update prompt and a rating prompt
  /// never follow each other).
  bool _shownThisSession = false;
  bool _checkedUpdate = false;

  int get _today {
    final n = _clock();
    return DateTime(n.year, n.month, n.day).millisecondsSinceEpoch ~/ 86400000;
  }

  /// The app's root navigator, so [checkOnOpen] and [happy] can show the
  /// pop-ups from anywhere (set once in main).
  GlobalKey<NavigatorState>? navigatorKey;

  /// [onAppOpen] on the root navigator, [delay] after the first screen.
  Future<bool> checkOnOpen({
    Duration delay = const Duration(seconds: 2),
  }) async {
    await Future<void>.delayed(delay);
    final c = navigatorKey?.currentContext;
    if (c == null || !c.mounted) return false;
    return onAppOpen(c);
  }

  /// [happyMoment] on the root navigator, [delay] after the moment (so a
  /// screen that is closing has gone first).
  Future<bool> happy({
    Duration delay = const Duration(milliseconds: 900),
  }) async {
    await Future<void>.delayed(delay);
    final c = navigatorKey?.currentContext;
    if (c == null || !c.mounted) return false;
    return happyMoment(c);
  }

  /// Opens the app's Play Store page (Settings' "Rate us" row too).
  Future<void> openStore() => _openStore(config.androidPackage);

  /// Call once the app's first screen is up: remembers the first day of use
  /// and shows "A new update is available" when Google Play has one (at most
  /// once a day). Returns whether it showed the pop-up.
  Future<bool> onAppOpen(BuildContext context) async {
    if (await _memory.getInt(firstOpenKey) == null) {
      await _memory.setInt(firstOpenKey, _today);
    }
    if (_checkedUpdate) return false;
    _checkedUpdate = true;
    if (await _memory.getInt(updateAskedKey) == _today) return false;
    if (!await _updateCheck()) return false;
    if (!context.mounted || _shownThisSession) return false;
    _shownThisSession = true;
    unawaited(_memory.setInt(updateAskedKey, _today));
    final choice = await showStorePrompt(
      context,
      style: config.currentStyle,
      title: 'A new update is available!',
      body: 'Get the latest features and fixes for ${config.appName}.',
      primary: 'Update now',
      secondary: 'Later',
    );
    if (choice == StorePromptChoice.primary) await openStore();
    return true;
  }

  /// Whether the rating prompt may show now (see [happyMoment]).
  Future<bool> ratingDue() async {
    if (await _memory.getBool(ratingDoneKey)) return false;
    final first = await _memory.getInt(firstOpenKey);
    if (first == null || _today - first < config.minDaysBeforeRating) {
      return false;
    }
    if ((await _memory.getInt(happyKey) ?? 0) <
        config.happyMomentsBeforeRating) {
      return false;
    }
    final asked = await _memory.getInt(ratingAskedKey);
    return asked == null || _today - asked >= config.laterDays;
  }

  /// Call after a good moment (a finished session, a saved recipe, a
  /// completed day). After a few days of use and a few such moments it shows
  /// "Hope you're enjoying (the app)!". Returns whether it showed the pop-up.
  Future<bool> happyMoment(BuildContext context) async {
    final n = (await _memory.getInt(happyKey) ?? 0) + 1;
    await _memory.setInt(happyKey, n);
    if (_shownThisSession || !await ratingDue()) return false;
    if (!context.mounted) return false;
    _shownThisSession = true;
    unawaited(_memory.setInt(ratingAskedKey, _today));
    final choice = await showStorePrompt(
      context,
      style: config.currentStyle,
      title: 'Hope you\'re enjoying ${config.appName}!',
      body:
          'Your rating on the Play Store helps us grow and helps others '
          'find us.',
      primary: 'Rate on Play Store',
      secondary: 'Maybe later',
      tertiary: 'No thanks',
    );
    switch (choice) {
      case StorePromptChoice.primary:
        await _memory.setBool(ratingDoneKey, true);
        await openStore();
      case StorePromptChoice.tertiary:
        await _memory.setBool(ratingDoneKey, true);
      case StorePromptChoice.secondary:
      case null:
        // Maybe later (or dismissed): asks again after [laterDays].
        break;
    }
    return true;
  }
}
