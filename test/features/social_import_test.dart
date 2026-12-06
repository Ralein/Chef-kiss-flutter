import 'dart:convert';

import 'package:app_contracts/app_contracts.dart';
import 'package:chefs_kiss/core/ai/claude_client.dart';
import 'package:chefs_kiss/features/imports/services/ai_recipe_service.dart';
import 'package:chefs_kiss/features/imports/services/smart_recipe_extractor.dart';
import 'package:chefs_kiss/features/imports/services/social_links.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:recipe_domain/recipe_domain.dart';
import 'package:test/test.dart';

/// The meta tags Instagram serves an app for a post (trimmed).
String _instagramPage(String caption) {
  final escaped = const HtmlEscape(HtmlEscapeMode.attribute).convert(caption);
  return '<html><head>'
      '<meta name="description" content="1,204 likes, 31 comments - pastaqueen on March 3, 2026: &quot;$escaped&quot;. " />'
      '<meta property="og:title" content="Pasta Queen on Instagram: &quot;$escaped&quot;" />'
      '<meta property="og:description" content="1,204 likes, 31 comments - pastaqueen on March 3, 2026: &quot;$escaped&quot;. " />'
      '</head><body><div>Log in to see more</div></body></html>';
}

const _recipeCaption = 'Creamy garlic pasta 🍝\n\n'
    'Ingredients:\n- 200 g spaghetti\n- 3 cloves garlic, minced\n- 120 ml cream\n- 40 g parmesan\n\n'
    'Boil the pasta. Fry the garlic in butter, add cream and parmesan, toss with pasta. '
    '#pasta #dinner @pastaqueen';

const _html = {'content-type': 'text/html; charset=utf-8'};

Map<String, dynamic> _aiRecipe({bool isRecipe = true}) => {
      'is_recipe': isRecipe,
      'title': 'Creamy Garlic Pasta',
      'summary': '',
      'servings': 2,
      'total_minutes': 20,
      'difficulty': 'easy',
      'cuisine': 'Italian',
      'ingredients': isRecipe
          ? [
              {'quantity': 200, 'unit': 'g', 'name': 'spaghetti', 'note': '', 'optional': false},
            ]
          : [],
      'steps': isRecipe
          ? [
              {'instruction': 'Boil the pasta.', 'detail': '', 'action': 'boil', 'timer_minutes': 10, 'temperature_c': 0},
            ]
          : [],
      'chef_tip': '',
      'tags': <String>[],
      'warnings': <String>[],
    };

class _Ai {
  int calls = 0;
  String? lastPrompt;
  final Map<String, dynamic> json;
  _Ai(this.json);

  AiRecipeService service() => AiRecipeService(ClaudeClient(
        ClaudeConfig(baseUri: ClaudeConfig.anthropicApi, apiKey: 'k'),
        httpClient: MockClient((req) async {
          calls++;
          lastPrompt = req.body;
          return http.Response(
            jsonEncode({
              'stop_reason': 'end_turn',
              'content': [
                {'type': 'text', 'text': jsonEncode(json)},
              ],
              'usage': {'input_tokens': 1, 'output_tokens': 1},
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
        sleep: (_) async {},
      ));
}

ImportSource _url(String url) => ImportSource(
      id: 's',
      kind: ImportSourceKind.url,
      sourceUrl: url,
      sha256Checksum: 'x',
      byteSize: 0,
      createdAt: 0,
    );

void main() {
  group('SocialLinks', () {
    test('recognises video and chat links', () {
      SocialPlatform? p(String u) => SocialLinks.platformOf(Uri.parse(u));
      expect(p('https://www.instagram.com/reel/C9xYz12AbCd/?igsh=MTd2'), SocialPlatform.instagram);
      expect(p('https://instagram.com/p/C9xYz12AbCd/'), SocialPlatform.instagram);
      expect(p('https://vm.tiktok.com/ZMabc123/'), SocialPlatform.tiktok);
      expect(p('https://youtu.be/dQw4w9WgXcQ?si=abc'), SocialPlatform.youtube);
      expect(p('https://m.youtube.com/shorts/dQw4w9WgXcQ'), SocialPlatform.youtube);
      expect(p('https://chatgpt.com/share/abc'), SocialPlatform.aiChat);
      expect(p('https://www.seriouseats.com/pasta'), isNull);
    });

    test('reads captions from the right address', () {
      Uri c(String u) {
        final url = Uri.parse(u);
        return SocialLinks.captionUrl(url, SocialLinks.platformOf(url)!);
      }

      expect(c('https://youtu.be/dQw4w9WgXcQ?si=x').toString(), 'https://www.youtube.com/watch?v=dQw4w9WgXcQ');
      expect(c('https://www.youtube.com/shorts/dQw4w9WgXcQ').toString(), 'https://www.youtube.com/watch?v=dQw4w9WgXcQ');
      expect(c('https://www.instagram.com/reel/C9xYz12AbCd/?igsh=MTd2').toString(), 'https://www.instagram.com/reel/C9xYz12AbCd/');
      final tiktok = c('https://www.tiktok.com/@cook/video/123');
      expect(tiktok.path, '/oembed');
      expect(tiktok.queryParameters['url'], 'https://www.tiktok.com/@cook/video/123');
    });

    test('pulls the Instagram caption out of the preview tags', () {
      final caption = SocialLinks.instagramCaption(_instagramPage(_recipeCaption));
      expect(caption, _recipeCaption);
    });

    test('pulls the YouTube description from the player data', () {
      const page = '<meta name="title" content="Garlic Pasta in 10 Minutes">'
          '<script>var x = {"videoDetails":{"shortDescription":"Ingredients:\\n- 200 g spaghetti\\n- \\"good\\" butter","isLive":false}};</script>';
      expect(SocialLinks.youtubeDescription(page), 'Garlic Pasta in 10 Minutes\n\nIngredients:\n- 200 g spaghetti\n- "good" butter');
    });

    test('reads the TikTok caption from oEmbed', () {
      expect(SocialLinks.tiktokCaption(jsonEncode({'title': 'One-pot pasta! Recipe: ...', 'author_name': 'x'})),
          'One-pot pasta! Recipe: ...');
      expect(SocialLinks.tiktokCaption('<html>blocked</html>'), isNull);
    });

    test('a caption without a recipe has no substance', () {
      expect(SocialLinks.hasSubstance('Comment RECIPE 👇 and I’ll DM you! #pasta #reels #foodie @me'), isFalse);
      expect(SocialLinks.hasSubstance(_recipeCaption), isTrue);
    });
  });

  group('SharedImport', () {
    test('a shared Reel link imports the post', () {
      final s = SharedImport.from('https://www.instagram.com/reel/C9xYz12AbCd/?igsh=MTd2')!;
      expect(s.url?.host, 'www.instagram.com');
    });

    test('a YouTube share with its title still imports the video', () {
      final s = SharedImport.from('Garlic Pasta in 10 Minutes — the easiest weeknight dinner you will ever make\n'
          'https://youtu.be/dQw4w9WgXcQ?si=abc')!;
      expect(s.url?.host, 'youtu.be');
    });

    test('a copied AI answer is imported as text, even with a link in it', () {
      const answer = 'Here is a simple garlic pasta recipe.\n\nIngredients:\n- 200 g spaghetti\n- 3 cloves garlic\n\n'
          'Steps:\n1. Boil the pasta.\n2. Fry the garlic.\n\nSource idea: https://example.com/garlic-pasta';
      final s = SharedImport.from(answer)!;
      expect(s.url, isNull);
      expect(s.text, answer);
    });

    test('a bare recipe-site link imports the page', () {
      expect(SharedImport.from('Look! https://www.seriouseats.com/garlic-pasta.')!.url.toString(),
          'https://www.seriouseats.com/garlic-pasta');
      expect(SharedImport.from('   '), isNull);
    });
  });

  group('SmartRecipeExtractor with social links', () {
    test('turns an Instagram Reel caption into a recipe, crediting the post', () async {
      final ai = _Ai(_aiRecipe());
      final requests = <http.Request>[];
      final extractor = SmartRecipeExtractor(
        ai: ai.service,
        fetcher: WebPageFetcher(MockClient((req) async {
          requests.add(req);
          return http.Response(_instagramPage(_recipeCaption), 200, headers: _html);
        })),
      );
      final res = await extractor.extractDetailed(
        source: _url('https://www.instagram.com/reel/C9xYz12AbCd/?igsh=MTd2'),
        profileId: 'p',
      );
      expect(res.isSuccess, isTrue, reason: res.error?.message);
      final x = res.orNull!;
      expect(x.engine, 'ai');
      expect(x.notes.first, contains('caption'));
      expect(x.recipe.notes.map((n) => n.body), contains('Source: https://www.instagram.com/reel/C9xYz12AbCd/'));
      expect(ai.lastPrompt, contains('200 g spaghetti'));
      expect(requests.single.url.toString(), 'https://www.instagram.com/reel/C9xYz12AbCd/');
      // Instagram only hands the caption to a non-browser client.
      expect(requests.single.headers['user-agent'], contains('ChefsKiss'));
      expect(requests.single.headers['user-agent'], isNot(contains('Chrome')));
    });

    test('says so when the caption has no recipe, without asking the AI', () async {
      final ai = _Ai(_aiRecipe());
      final extractor = SmartRecipeExtractor(
        ai: ai.service,
        fetcher: WebPageFetcher(MockClient(
            (_) async => http.Response(_instagramPage('Comment RECIPE 👇 #pasta #reels'), 200, headers: _html))),
      );
      final res = await extractor.extractDetailed(source: _url('https://www.instagram.com/reel/abc/'), profileId: 'p');
      expect(res.error?.message, contains("caption doesn't include the recipe"));
      expect(res.error?.recoveryAction, contains('Scan a recipe'));
      expect(ai.calls, 0);
    });

    test('maps the AI finding no recipe to the same advice', () async {
      final extractor = SmartRecipeExtractor(
        ai: _Ai(_aiRecipe(isRecipe: false)).service,
        fetcher: WebPageFetcher(
            MockClient((_) async => http.Response(_instagramPage(_recipeCaption), 200, headers: _html))),
      );
      final res = await extractor.extractDetailed(source: _url('https://www.instagram.com/p/abc/'), profileId: 'p');
      expect(res.error?.message, contains("caption doesn't include the recipe"));
    });

    test('a private or removed post explains what to do', () async {
      final extractor = SmartRecipeExtractor(
        ai: _Ai(_aiRecipe()).service,
        fetcher: WebPageFetcher(MockClient((_) async => http.Response('nope', 404))),
      );
      final res = await extractor.extractDetailed(source: _url('https://www.instagram.com/reel/gone/'), profileId: 'p');
      expect(res.error?.message, contains('private or removed'));
    });

    test('YouTube Shorts are read from the watch page', () async {
      Uri? asked;
      final extractor = SmartRecipeExtractor(
        ai: _Ai(_aiRecipe()).service,
        fetcher: WebPageFetcher(MockClient((req) async {
          asked = req.url;
          return http.Response(
            '<meta name="title" content="Garlic pasta"><script>{"shortDescription":"${jsonEncode(_recipeCaption).replaceAll('"', '')}"}</script>',
            200,
            headers: _html,
          );
        })),
      );
      final res = await extractor.extractDetailed(source: _url('https://youtube.com/shorts/dQw4w9WgXcQ?si=x'), profileId: 'p');
      expect(res.isSuccess, isTrue, reason: res.error?.message);
      expect(asked.toString(), 'https://www.youtube.com/watch?v=dQw4w9WgXcQ');
      expect(res.orNull!.recipe.notes.map((n) => n.body), contains('Source: https://youtube.com/shorts/dQw4w9WgXcQ'));
    });

    test('TikTok captions come from oEmbed', () async {
      Uri? asked;
      final extractor = SmartRecipeExtractor(
        ai: _Ai(_aiRecipe()).service,
        fetcher: WebPageFetcher(MockClient((req) async {
          asked = req.url;
          return http.Response(jsonEncode({'title': _recipeCaption}), 200, headers: {'content-type': 'application/json'});
        })),
      );
      final res = await extractor.extractDetailed(source: _url('https://www.tiktok.com/@cook/video/123'), profileId: 'p');
      expect(res.isSuccess, isTrue, reason: res.error?.message);
      expect(asked?.path, '/oembed');
    });

    test('without AI, a recipe caption is parsed offline', () async {
      final extractor = SmartRecipeExtractor(
        ai: () => null,
        fetcher: WebPageFetcher(
            MockClient((_) async => http.Response(_instagramPage(_recipeCaption), 200, headers: _html))),
      );
      final res = await extractor.extractDetailed(source: _url('https://www.instagram.com/reel/abc/'), profileId: 'p');
      expect(res.isSuccess, isTrue, reason: res.error?.message);
      expect(res.orNull!.engine, 'heuristic');
      expect(res.orNull!.recipe.ingredients, isNotEmpty);
    });

    test('a chat link that only loads in a browser asks for the text instead', () async {
      final ai = _Ai(_aiRecipe());
      final extractor = SmartRecipeExtractor(
        ai: ai.service,
        fetcher: WebPageFetcher(MockClient(
            (_) async => http.Response('<html><body><div id="root">Loading…</div></body></html>', 200, headers: _html))),
      );
      final res = await extractor.extractDetailed(source: _url('https://chatgpt.com/share/abc'), profileId: 'p');
      expect(res.error?.message, contains('shared chat'));
      expect(res.error?.recoveryAction, contains('Paste recipe text'));
      expect(ai.calls, 0);
    });
  });
}
