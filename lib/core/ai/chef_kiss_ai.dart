import 'package:app_contracts/app_contracts.dart';
import 'package:http/http.dart' as http;

import 'ai_client.dart';
import 'ai_usage.dart';
import 'claude_client.dart';
import 'gateway_client.dart';

/// One keyless, OpenAI-compatible gateway in Chef's Kiss AI's chain.
class FreeGateway {
  /// Stable key for rests, e.g. `kilo`.
  final String id;
  final Uri baseUri;

  /// Models for text, best first.
  final List<String> textModels;

  /// Models that read photos and follow a JSON format, best first. Empty
  /// when the gateway's photo support is unverified: photos then skip it.
  final List<String> visionModels;

  /// Sent with every request (e.g. thinking off, where understood: strict
  /// gateways reject unknown parameters).
  final Map<String, Object?> extraBody;

  /// Requests here count against the hourly free allowance shown in
  /// Settings (Kilo's per-address limit).
  final bool metered;

  const FreeGateway({
    required this.id,
    required this.baseUri,
    required this.textModels,
    this.visionModels = const [],
    this.extraBody = const {},
    this.metered = false,
  });
}

/// Chef's Kiss AI: free, shared models through public AI gateways — no
/// account or key needed. Kilo's gateway is tried first (it allows each
/// internet address a set number of free requests an hour; every request to
/// it is counted on [meter]), then GrexLabs, then BlockRun. Each has its own
/// limits, so one running dry doesn't stop the others.
///
/// Each request goes to the first model that isn't resting; a model that is
/// busy (429), failing (5xx), gone (404), slow or answers in the wrong shape
/// rests for a while and the next one is tried. A gateway whose free
/// allowance is used up rests as a whole, and so does one that can't be
/// reached while another can. Photos go only to models that can see.
/// Thinking is switched off where the gateway understands the switch.
class ChefKissAi implements AiClient {
  static final gateway = Uri.parse('https://ai-gateway.kilo.ai/api');

  /// Kilo models that read photos and follow a JSON format, best first.
  static const visionModels = [
    'nvidia/nemotron-3.5-super-vl:free',
    'stealth/crouton-alpha',
  ];

  /// Kilo models for text, best first; the photo models can do text too.
  static const textModels = [
    'nvidia/nemotron-3.5-super-vl:free',
    'cohere/north-mini-code:free',
    'reflection/beam-free',
    'nvidia/nemotron-3.5-lightning:free',
  ];

  /// Every gateway, in the order they are tried.
  static final gateways = <FreeGateway>[
    FreeGateway(
      id: 'kilo',
      baseUri: gateway,
      textModels: textModels,
      visionModels: visionModels,
      extraBody: const {
        'reasoning': {'enabled': false},
      },
      metered: true,
    ),
    // Says "unlimited" for :free models; the whole reply arrives at once.
    FreeGateway(
      id: 'grexlabs',
      baseUri: Uri.parse('https://api.grexlabs.in'),
      textModels: const ['moonshotai/kimi-k4:free', 'deepseek/deepseek-v4:free', 'zhipu/glm-5.3:free'],
    ),
    // Shared free capacity; thinks before answering even when asked not to.
    FreeGateway(
      id: 'blockrun',
      baseUri: Uri.parse('https://blockrun.ai/api'),
      textModels: const ['nvidia/nemotron-3-super-120b'],
      extraBody: const {
        'reasoning': {'enabled': false},
      },
    ),
  ];

  static const _restAfterBusy = Duration(minutes: 2);
  static const _restAfterFailure = Duration(minutes: 1);

  /// A gateway out of free requests rests this long (unless it says longer).
  static const _restAfterQuota = Duration(minutes: 10);

  /// A gateway that can't be reached while another can rests this long.
  static const _restUnreachable = Duration(minutes: 2);

  final AiUsageMeter? meter;
  final http.Client _http;
  final DateTime Function() _clock;
  final AppLogger? _logger;
  final Duration _timeout;
  final List<FreeGateway> _gateways;

  /// Models resting until a time, after being busy or failing; keyed by
  /// `gateway|model`.
  final _resting = <String, DateTime>{};

  /// Whole gateways resting until a time.
  final _gatewayResting = <String, DateTime>{};

  ChefKissAi({
    this.meter,
    http.Client? httpClient,
    DateTime Function()? clock,
    AppLogger? logger,
    Duration timeout = const Duration(seconds: 90),
    List<FreeGateway>? gateways,
  }) : _http = httpClient ?? http.Client(),
       _clock = clock ?? DateTime.now,
       _logger = logger,
       _timeout = timeout,
       _gateways = gateways ?? ChefKissAi.gateways;

  @override
  void close() => _http.close();

  GatewayClient _client(FreeGateway g, String model) => GatewayClient(
    GatewayConfig(baseUri: g.baseUri, model: model, timeout: _timeout, maxRetries: 0, extraBody: g.extraBody),
    // Shared: these per-model clients are never closed themselves.
    httpClient: _http,
    logger: _logger,
  );

  static String _key(FreeGateway g, String model) => '${g.id}|$model';

  bool _isResting(Map<String, DateTime> rests, String key) => rests[key]?.isAfter(_clock()) ?? false;

  /// Reachable if any gateway lists its models.
  @override
  Future<Result<void, AppFailure>> checkAccess() async {
    AppFailure last = const NetworkUnavailableFailure(message: 'Chef’s Kiss AI is out of reach.');
    for (final g in _gateways) {
      final res = await _client(g, g.textModels.first).listModels();
      if (res.isSuccess) return const Result.ok(null);
      last = res.error!;
    }
    return Result.err(last);
  }

  @override
  Future<Result<ClaudeJsonResponse, AppFailure>> createStructured({
    required String system,
    required List<ClaudeContent> content,
    required Map<String, dynamic> schema,
    String effort = 'medium',
    int maxTokens = 16000,
    String feature = 'ai',
  }) async {
    final hasImages = content.any((c) => c is ClaudeImage);
    final unreachable = <String>{};
    var anyReached = false;

    for (final g in _gateways) {
      final models = hasImages ? g.visionModels : g.textModels;
      if (models.isEmpty || _isResting(_gatewayResting, g.id)) continue;
      for (final model in models) {
        if (_isResting(_resting, _key(g, model))) continue;
        // Every try on a metered gateway counts against the hourly allowance.
        if (g.metered) meter?.noteRequest();
        final res = await _client(g, model).createStructured(
          system: system,
          content: content,
          schema: schema,
          effort: effort,
          maxTokens: maxTokens,
          feature: feature,
        );
        if (res.isSuccess) {
          meter?.record(200, const {});
          _rest(unreachable, _restUnreachable);
          return res;
        }
        final failure = res.error!;
        // A request that's wrong for every model gains nothing from another.
        if (failure is ValidationFailure || failure is ContentRefusedFailure) return res;
        // Can't reach this gateway: try the next one, leaving its models ready.
        if (failure is NetworkUnavailableFailure) {
          unreachable.add(g.id);
          break;
        }
        anyReached = true;
        // Out of free requests: every model here would say the same.
        if (failure is GatewayQuotaFailure) {
          final asked = Duration(seconds: failure.retryAfterSeconds ?? 0);
          _gatewayResting[g.id] = _clock().add(asked > _restAfterQuota ? asked : _restAfterQuota);
          _logger?.warning(
            'Free gateway allowance used up, trying the next',
            feature: feature,
            metadata: {'gateway': g.id},
          );
          break;
        }
        _resting[_key(g, model)] = _clock().add(failure is RateLimitedFailure ? _restAfterBusy : _restAfterFailure);
        _logger?.warning(
          'Free model unavailable, trying the next',
          feature: feature,
          metadata: {'gateway': g.id, 'model': model},
        );
      }
    }

    // Offline isn't the models' fault: leave every model and gateway ready.
    if (!anyReached && unreachable.isNotEmpty) {
      return const Result.err(
        NetworkUnavailableFailure(
          message: 'Chef’s Kiss AI is out of reach.',
          recoveryAction: 'Check your internet connection and try again.',
        ),
      );
    }
    // Online (another gateway answered), so the unreachable ones are down.
    _rest(unreachable, _restUnreachable);

    // Everything is resting: say when the first model is back.
    final wait = _soonestBack(hasImages)?.difference(_clock());
    meter?.record(429, {if (wait != null && !wait.isNegative) 'retry-after': '${wait.inSeconds}'});
    return Result.err(
      RateLimitedFailure(
        message: 'Chef’s Kiss AI is busy right now.',
        retryAfterSeconds: wait == null || wait.isNegative ? null : wait.inSeconds,
        recoveryAction: 'It’s free and shared: try again in a minute or two.',
      ),
    );
  }

  void _rest(Set<String> gatewayIds, Duration rest) {
    final until = _clock().add(rest);
    for (final id in gatewayIds) {
      _gatewayResting[id] = until;
    }
  }

  /// When the first model that could take this kind of request is back.
  DateTime? _soonestBack(bool hasImages) {
    DateTime? soonest;
    for (final g in _gateways) {
      final models = hasImages ? g.visionModels : g.textModels;
      final gatewayBack = _gatewayResting[g.id];
      for (final m in models) {
        final modelBack = _resting[_key(g, m)];
        final back = (gatewayBack != null && (modelBack == null || gatewayBack.isAfter(modelBack)))
            ? gatewayBack
            : modelBack;
        if (back == null) continue;
        if (soonest == null || back.isBefore(soonest)) soonest = back;
      }
    }
    return soonest;
  }
}
