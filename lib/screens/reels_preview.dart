import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../l10n/app_strings.dart';
import '../services/facebook_reels.dart';

/// Read visible reel links progressively, before Facebook recycles older rows.
/// Never pass page HTML, cookies, or JavaScript messages to the downloader.
class ReelsPreview extends StatefulWidget {
  final String page;
  const ReelsPreview({super.key, required this.page});

  @override
  State<ReelsPreview> createState() => _ReelsPreviewState();
}

class _ReelsPreviewState extends State<ReelsPreview> {
  final _reels = FacebookReels();
  InAppWebViewController? _browser;
  Timer? _timer;
  bool _scanning = true;
  bool _reading = false;
  int _idle = 0;

  static const _collect = r'''
(() => {
  const root = document.querySelector('[role="main"]') || document.body;
  const links = Array.from(root.querySelectorAll('a[href*="/reel/"]'), a => [
    a.href, (a.getAttribute('aria-label') || a.title ||
             a.querySelector('img')?.alt || a.innerText || '').slice(0, 240)
  ]);
  const before = window.scrollY;
  window.scrollBy(0, Math.max(300, window.innerHeight * 0.85));
  return JSON.stringify({links, moved: before !== window.scrollY});
})()
''';

  void _start() {
    _timer?.cancel();
    setState(() {
      _idle = 0;
      _scanning = true;
    });
    _timer = Timer.periodic(const Duration(milliseconds: 1500), (_) => _read());
  }

  void _stop() {
    _timer?.cancel();
    setState(() => _scanning = false);
  }

  Future<void> _read() async {
    final browser = _browser;
    if (_reading || browser == null || !_scanning) return;
    _reading = true;
    try {
      final uri = await browser.getUrl();
      if (!mounted || !_scanning) return;
      if (uri == null ||
          FacebookReels.pageUrl(uri.toString())?.toLowerCase() !=
              widget.page.toLowerCase()) {
        _stop();
        return;
      }
      final raw = await browser.evaluateJavascript(source: _collect);
      if (!mounted || !_scanning) return;
      final result = (raw is String ? jsonDecode(raw) : raw) as Map;
      final before = _reels.length;
      for (final link in result['links'] as List) {
        _reels.add(link[0] as String, link[1] as String);
      }
      _idle =
          before == _reels.length && result['moved'] != true ? _idle + 1 : 0;
      if (_idle >= 5) {
        _stop();
      } else if (before != _reels.length) {
        setState(() {});
      }
    } catch (_) {
      if (mounted) _stop();
    } finally {
      _reading = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ar = AppStrings.of(context).isAr;
    final count = _reels.length;
    return Scaffold(
      appBar: AppBar(title: Text(ar ? 'ريلز فيسبوك' : 'Facebook Reels')),
      body: SafeArea(
          child: Column(children: [
        if (_scanning) const LinearProgressIndicator(),
        Expanded(
            child: InAppWebView(
          initialUrlRequest: URLRequest(url: WebUri(widget.page)),
          initialSettings: InAppWebViewSettings(
            useShouldOverrideUrlLoading: true,
            mediaPlaybackRequiresUserGesture: true,
            allowFileAccess: false,
            allowContentAccess: false,
            incognito: true,
          ),
          shouldOverrideUrlLoading: (_, action) async {
            final url = action.request.url;
            if (url == null ||
                url.scheme != 'https' ||
                !(url.host == 'facebook.com' ||
                    url.host.endsWith('.facebook.com'))) {
              return NavigationActionPolicy.CANCEL;
            }
            return NavigationActionPolicy.ALLOW;
          },
          onWebViewCreated: (controller) => _browser = controller,
          onLoadStop: (_, __) {
            if (mounted && _scanning) _start();
          },
          onReceivedError: (_, request, __) {
            if (mounted && request.isForMainFrame == true) _stop();
          },
        )),
        Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              Text(
                  _scanning
                      ? (ar
                          ? 'بنجمّع روابط الريلز الظاهرة أثناء التمرير…'
                          : 'Collecting visible reels while scrolling…')
                      : (ar
                          ? 'راجع النتائج أو كمّل التمرير لو فيه ريلز تانية.'
                          : 'Review the results or keep scrolling to find more.'),
                  textAlign: TextAlign.center),
              Wrap(spacing: 8, alignment: WrapAlignment.center, children: [
                TextButton(
                    onPressed: _scanning ? _stop : _start,
                    child: Text(_scanning
                        ? (ar ? 'إيقاف' : 'Pause')
                        : (ar ? 'متابعة' : 'Continue'))),
                FilledButton(
                    onPressed: count == 0
                        ? null
                        : () => Navigator.pop(context, _reels),
                    child: Text(ar ? 'مراجعة ($count)' : 'Review ($count)')),
                if (!_scanning && count == 0)
                  TextButton(
                      onPressed: () => Navigator.pop(context, FacebookReels()),
                      child: Text(ar
                          ? 'جرّب قراءة الصفحة مباشرة'
                          : 'Try direct page lookup')),
              ])
            ])),
      ])),
    );
  }
}
