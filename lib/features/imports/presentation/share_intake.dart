import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:recipe_domain/recipe_domain.dart';

import '../services/social_links.dart';
import 'import_flows.dart';

/// Opens the import review for links and recipes shared to Chef's Kiss from
/// other apps (Android's share sheet). Lives under the router, inside the
/// app shell, so a share waits for the splash and the welcome tour.
class ShareIntake extends ConsumerStatefulWidget {
  final Widget child;
  const ShareIntake({super.key, required this.child});

  static const channel = MethodChannel('chefskiss/share');

  @override
  ConsumerState<ShareIntake> createState() => _ShareIntakeState();
}

class _ShareIntakeState extends ConsumerState<ShareIntake> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    ShareIntake.channel.setMethodCallHandler((call) async {
      if (call.method == 'shared') unawaited(_take());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _take());
  }

  @override
  void dispose() {
    ShareIntake.channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _take() async {
    if (_busy || !mounted) return;
    _busy = true;
    try {
      final String? shared;
      try {
        shared = await ShareIntake.channel.invokeMethod<String>('takeShared');
      } on MissingPluginException {
        return; // No share sheet here (web, iOS, tests).
      } on PlatformException {
        return;
      }
      final share = shared == null ? null : SharedImport.from(shared);
      if (share == null || !mounted) return;
      final url = share.url;
      await startImport(
        context,
        ref,
        url != null
            ? buildSource(ImportSourceKind.url, url: url.toString())
            : buildSource(ImportSourceKind.text, text: share.text),
      );
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
