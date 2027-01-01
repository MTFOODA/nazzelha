import 'download_paths.dart';

/// Only canonical public Facebook links leave the preview. Tracking parameters
/// and WebView state are deliberately excluded from the saved playlist.
class FacebookReels {
  static Uri? _facebook(String input) {
    if (!DownloadPaths.urlMatchesPlatform(input, 'facebook')) return null;
    final uri = Uri.parse(input.trim());
    if (uri.host != 'facebook.com' && !uri.host.endsWith('.facebook.com')) {
      return null;
    }
    return uri;
  }

  static String? pageUrl(String input) {
    final uri = _facebook(input);
    if (uri == null) return null;
    if (uri.path == '/profile.php') {
      final id = uri.queryParameters['id'] ?? '';
      if (!RegExp(r'^\d+$').hasMatch(id)) return null;
      return 'https://www.facebook.com/profile.php?id=$id&sk=reels_tab';
    }
    final match = RegExp(r'^/([\w.-]+)(?:/reels)?/?$').firstMatch(uri.path);
    final name = match?[1];
    if (name == null ||
        const {
          '.',
          '..',
          'www',
          'watch',
          'reel',
          'reels',
          'share',
          'groups',
          'login',
          'videos',
          'video.php',
          'profile.php',
          'story.php',
          'permalink.php'
        }.contains(name.toLowerCase())) {
      return null;
    }
    return 'https://www.facebook.com/$name/reels/';
  }

  final _items = <String, String>{};
  int get length => _items.length;

  bool add(String link, [String? title]) {
    final uri = _facebook(link);
    if (uri == null) return false;
    final id = RegExp(r'^/reel/(\d+)/?$').firstMatch(uri.path)?[1];
    if (id == null) return false;
    final cleaned = title?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
    _items.putIfAbsent(
        id,
        () => cleaned.isEmpty
            ? 'Reel $id'
            : String.fromCharCodes(cleaned.runes.take(180)));
    return true;
  }

  static FacebookReels? fromLinks(String input) {
    final reels = FacebookReels();
    for (final link in input.trim().split(RegExp(r'\s+'))) {
      if (!reels.add(link)) return null;
    }
    return reels.length > 0 ? reels : null;
  }

  Map<String, dynamic> result(String? page) {
    var index = 0;
    final uri = page == null ? null : Uri.parse(page);
    return {
      'title': uri == null
          ? 'Facebook Reels'
          : '${uri.queryParameters['id'] ?? uri.pathSegments.first} - Reels',
      'platform': 'facebook',
      'partial': page != null,
      'entries': [
        for (final item in _items.entries)
          {
            'id': item.key,
            'index': ++index,
            'url': 'https://www.facebook.com/reel/${item.key}/',
            'title': item.value,
          }
      ]
    };
  }
}
