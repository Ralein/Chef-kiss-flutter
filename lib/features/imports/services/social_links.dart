import 'dart:convert';

import 'json_ld_recipe_parser.dart';

/// Where a shared link comes from, when it isn't an ordinary recipe page.
enum SocialPlatform { instagram, tiktok, youtube, aiChat }

/// Reading recipes from social video posts and AI chat links.
///
/// Video posts carry the recipe (when they carry it at all) in the caption or
/// description, which each platform exposes for link previews: Instagram in
/// the page's meta tags, YouTube in the page's player data, TikTok through its
/// public oEmbed endpoint. The video itself is never downloaded.
abstract final class SocialLinks {
  static const _aiChatHosts = {
    'chatgpt.com',
    'chat.openai.com',
    'gemini.google.com',
    'g.co',
    'claude.ai',
    'perplexity.ai',
    'copilot.microsoft.com',
  };

  static SocialPlatform? platformOf(Uri url) {
    final host = url.host.toLowerCase().replaceFirst(RegExp(r'^(www|m|vm|vt)\.'), '');
    if (host == 'instagram.com' || host == 'instagr.am') return SocialPlatform.instagram;
    if (host == 'tiktok.com') return SocialPlatform.tiktok;
    if (host == 'youtube.com' || host == 'youtu.be' || host == 'music.youtube.com') return SocialPlatform.youtube;
    if (_aiChatHosts.contains(host)) return SocialPlatform.aiChat;
    return null;
  }

  /// The address to read the caption from: YouTube's Shorts and short links
  /// become the watch page (they redirect, and the watch page holds the full
  /// description); TikTok goes through oEmbed.
  static Uri captionUrl(Uri url, SocialPlatform platform) {
    switch (platform) {
      case SocialPlatform.youtube:
        final id = youtubeId(url);
        return id == null ? url : Uri.https('www.youtube.com', '/watch', {'v': id});
      case SocialPlatform.tiktok:
        return Uri.https('www.tiktok.com', '/oembed', {'url': url.toString()});
      case SocialPlatform.instagram:
        // Drop share tracking (?igsh=…); the post path is all that matters.
        return Uri.https('www.instagram.com', url.path);
      case SocialPlatform.aiChat:
        return url;
    }
  }

  static String? youtubeId(Uri url) {
    final host = url.host.toLowerCase();
    final segments = url.pathSegments.where((s) => s.isNotEmpty).toList();
    if (host.endsWith('youtu.be')) return segments.isEmpty ? null : segments.first;
    final v = url.queryParameters['v'];
    if (v != null && v.isNotEmpty) return v;
    if (segments.length >= 2 && const {'shorts', 'live', 'embed'}.contains(segments.first)) return segments[1];
    return null;
  }

  /// The caption text of a fetched post, or null when there is none.
  static String? caption(SocialPlatform platform, String body) {
    switch (platform) {
      case SocialPlatform.instagram:
        return instagramCaption(body);
      case SocialPlatform.youtube:
        return youtubeDescription(body);
      case SocialPlatform.tiktok:
        return tiktokCaption(body);
      case SocialPlatform.aiChat:
        return null;
    }
  }

  /// Instagram puts the caption in its link-preview meta tags, as
  /// `N likes, M comments - handle on Date: "caption".` (description) and
  /// `Name on Instagram: "caption"` (og:title).
  static String? instagramCaption(String html) {
    String? best;
    for (final name in const ['og:description', 'description', 'og:title', 'twitter:title']) {
      final raw = _meta(html, name);
      if (raw == null) continue;
      final text = _unquoteCaption(raw);
      if (text.isNotEmpty && (best == null || text.length > best.length)) best = text;
    }
    return best;
  }

  static String _unquoteCaption(String s) {
    final m = RegExp(r'^[^"]{0,240}?:\s*"([\s\S]*)"\.?\s*$').firstMatch(s.trim());
    return (m?.group(1) ?? s).trim();
  }

  /// YouTube's watch page embeds the full description in its player data.
  static String? youtubeDescription(String html) {
    final title = _meta(html, 'title') ?? _meta(html, 'og:title');
    String? description;
    final m = RegExp(r'"shortDescription":"((?:[^"\\]|\\.)*)"').firstMatch(html);
    if (m != null) {
      try {
        description = jsonDecode('"${m.group(1)}"') as String;
      } on FormatException {
        description = null;
      }
    }
    description ??= _meta(html, 'og:description');
    final parts = [?title?.trim(), ?description?.trim()].where((s) => s.isNotEmpty).toList();
    return parts.isEmpty ? null : parts.join('\n\n');
  }

  /// TikTok's oEmbed answer: the caption is its `title`.
  static String? tiktokCaption(String json) {
    try {
      final map = jsonDecode(json);
      if (map is! Map) return null;
      final title = map['title'];
      return title is String && title.trim().isNotEmpty ? title.trim() : null;
    } on FormatException {
      return null;
    }
  }

  /// Whether a caption could hold a recipe at all, once hashtags, mentions
  /// and links are set aside. "Comment RECIPE and I'll DM you" can't.
  static bool hasSubstance(String caption) {
    final words = caption
        .replaceAll(RegExp(r'https?://\S+'), ' ')
        .replaceAll(RegExp(r'[#@][\w.]+'), ' ')
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
        .trim();
    return words.length >= 60;
  }

  static String? _meta(String html, String name) {
    final tag = RegExp('<meta\\s[^>]*(?:property|name)="${RegExp.escape(name)}"[^>]*>', caseSensitive: false).firstMatch(html);
    if (tag == null) return null;
    final content = RegExp(r'content="([^"]*)"').firstMatch(tag.group(0)!);
    if (content == null) return null;
    final value = JsonLdRecipeParser.decodeEntities(content.group(1)!).trim();
    return value.isEmpty ? null : value;
  }

  /// The first web address in [text].
  static Uri? firstUrl(String text) {
    final raw = _firstUrlText(text);
    final uri = raw == null ? null : Uri.tryParse(raw);
    return uri == null || uri.host.isEmpty ? null : uri;
  }

  static String? _firstUrlText(String text) =>
      RegExp(r'https?://[^\s<>"]+').firstMatch(text)?.group(0)!.replaceFirst(RegExp(r'[).,!?\]]+$'), '');
}

/// What to import from text another app shared to Chef's Kiss.
class SharedImport {
  /// Set for a link import; otherwise [text] is imported as recipe text.
  final Uri? url;
  final String text;
  const SharedImport._(this.url, this.text);

  /// A shared Reel, TikTok or YouTube link imports the post even with share
  /// blurb around it; any other link only when it is (nearly) all that was
  /// shared. Anything longer, such as a copied AI answer, is recipe text.
  static SharedImport? from(String shared) {
    final text = shared.trim();
    if (text.isEmpty) return null;
    final url = SocialLinks.firstUrl(text);
    if (url != null) {
      final platform = SocialLinks.platformOf(url);
      final rest = text.replaceFirst(SocialLinks._firstUrlText(text)!, '').trim();
      if ((platform != null && platform != SocialPlatform.aiChat) || rest.length < 60) {
        return SharedImport._(url, text);
      }
    }
    return SharedImport._(null, text);
  }
}
